import 'dart:math';

/// The times an RRULE of RFC 5545 names, from [start] on, in order, and none
/// after [last]. [until] replaces the end the rule itself has. All of them are
/// what a clock shows, carried in UTC dates.
Iterable<DateTime> repeatDates(
  String rule,
  DateTime start,
  DateTime last, {
  DateTime? until,
}) sync* {
  final r = _Rule(rule);
  final end = until != null && until.isBefore(last) ? until : last;
  var left = r.count ?? _most;
  for (var i = 0; ; i += r.interval) {
    final period = r.period(start, i);
    if (period.first.isAfter(end)) return;
    for (final time in r._picked(period.times)) {
      if (time.isBefore(start)) continue;
      if (time.isAfter(end) || left-- <= 0) return;
      yield time;
    }
  }
}

/// A rule that names more is a mistake, such as one for every second.
const _most = 20000;

typedef _Period = ({DateTime first, List<DateTime> times});

class _Rule {
  _Rule(String rule) {
    for (final part in rule.toUpperCase().split(';')) {
      final at = part.indexOf('=');
      if (at > 0) _parts[part.substring(0, at).trim()] = part.substring(at + 1);
    }
  }

  final _parts = <String, String>{};

  static const _names = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

  List<int> _numbers(String key) => [
    for (final n in _parts[key]?.split(',') ?? const <String>[])
      ?int.tryParse(n.trim()),
  ];

  int get interval => max(1, int.tryParse(_parts['INTERVAL'] ?? '') ?? 1);
  int? get count => int.tryParse(_parts['COUNT'] ?? '');

  late final _months = _numbers('BYMONTH');
  late final _weeks = _numbers('BYWEEKNO');
  late final _yearDays = _numbers('BYYEARDAY');
  late final _monthDays = _numbers('BYMONTHDAY');
  late final _hours = _numbers('BYHOUR');
  late final _minutes = _numbers('BYMINUTE');
  late final _seconds = _numbers('BYSECOND');
  late final _positions = _numbers('BYSETPOS');
  late final _weekStart = _names.indexOf(_parts['WKST'] ?? 'MO') + 1;

  /// Weekdays, each with which one of the period it is. 0 means all of them.
  late final _weekdays = [
    for (final m in RegExp(
      r'([+-]?\d+)?(MO|TU|WE|TH|FR|SA|SU)',
    ).allMatches(_parts['BYDAY'] ?? ''))
      (int.parse(m[1] ?? '0'), _names.indexOf(m[2]!) + 1),
  ];

  static DateTime _day(int year, int month, int day) =>
      DateTime.utc(year, month, day);

  /// The [i]th day, month, year or whatever the rule counts in.
  _Period period(DateTime start, int i) {
    final (y, m, d) = (start.year, start.month, start.day);
    _Period days(DateTime first, Iterable<DateTime> days) =>
        (first: first, times: _timesOn(days, start));
    switch (_parts['FREQ']) {
      case 'YEARLY':
        return days(_day(y + i, 1, 1), _inYear(y + i, start));
      case 'MONTHLY':
        final first = _day(y, m + i, 1);
        return days(first, _fitsMonth(first) ? _inMonth(first, d) : const []);
      case 'WEEKLY':
        final first = _day(y, m, d - (start.weekday - _weekStart) % 7 + i * 7);
        return days(first, [
          for (final day in _span(first, 7))
            if (_fitsMonth(day) &&
                (_weekdays.isEmpty
                    ? day.weekday == start.weekday
                    : _isNamed(day)))
              day,
        ]);
      case 'DAILY':
        final day = _day(y, m, d + i);
        return days(day, [if (_fits(day)) day]);
      case final unit:
        final time = start.add(switch (unit) {
          'HOURLY' => Duration(hours: i),
          'MINUTELY' => Duration(minutes: i),
          'SECONDLY' => Duration(seconds: i),
          // Not a rule. The event takes place once.
          _ => Duration(days: i * 400000),
        });
        final fits =
            _fits(time) &&
            (_hours.isEmpty || _hours.contains(time.hour)) &&
            (unit == 'HOURLY' ||
                _minutes.isEmpty ||
                _minutes.contains(time.minute));
        return (
          first: time.subtract(Duration(minutes: time.minute)),
          times: !fits
              ? const []
              : unit != 'HOURLY' || _minutes.isEmpty
              ? [time]
              : [
                  for (final minute in _minutes)
                    time.add(Duration(minutes: minute - time.minute)),
                ],
        );
    }
  }

  Iterable<DateTime> _inYear(int year, DateTime start) sync* {
    if (_yearDays.isNotEmpty) {
      for (final n in _yearDays) {
        final day = n > 0 ? _day(year, 1, n) : _day(year + 1, 1, 1 + n);
        if (day.year == year && _fits(day)) yield day;
      }
    } else if (_weeks.isNotEmpty) {
      for (final n in _weeks) {
        final first = n > 0
            ? _firstWeek(year).add(Duration(days: (n - 1) * 7))
            : _firstWeek(year + 1).add(Duration(days: n * 7));
        for (final day in _span(first, 7)) {
          final isNamed = _weekdays.isEmpty
              ? day.weekday == start.weekday
              : _isNamed(day);
          if (isNamed && _fitsMonth(day)) yield day;
        }
      }
    } else if (_monthDays.isEmpty && _weekdays.isNotEmpty && _months.isEmpty) {
      yield* _named(_day(year, 1, 1), _day(year + 1, 1, 1));
    } else {
      final all = _months.isNotEmpty
          ? _months
          : _monthDays.isNotEmpty
          ? [for (var m = 1; m <= 12; m++) m]
          : [start.month];
      for (final month in all) {
        yield* _inMonth(_day(year, month, 1), start.day);
      }
    }
  }

  Iterable<DateTime> _inMonth(DateTime first, int startDay) {
    final next = _day(first.year, first.month + 1, 1);
    if (_monthDays.isEmpty && _weekdays.isNotEmpty) return _named(first, next);
    return [
      for (final day in _span(first, next.difference(first).inDays))
        if (_monthDays.isEmpty ? day.day == startDay : _fits(day)) day,
    ];
  }

  /// The week with the first Thursday, if weeks start on Monday.
  DateTime _firstWeek(int year) {
    final day = _day(year, 1, 4);
    return day.subtract(Duration(days: (day.weekday - _weekStart) % 7));
  }

  /// The weekdays of the rule between two days, such as the last Friday.
  Iterable<DateTime> _named(DateTime from, DateTime to) sync* {
    final all = _span(from, to.difference(from).inDays);
    for (final (n, weekday) in _weekdays) {
      final days = [
        for (final day in all)
          if (day.weekday == weekday) day,
      ];
      if (n == 0) {
        yield* days;
      } else if (n.abs() <= days.length) {
        yield days[n > 0 ? n - 1 : days.length + n];
      }
    }
  }

  static List<DateTime> _span(DateTime first, int days) => [
    for (var i = 0; i < days; i++) first.add(Duration(days: i)),
  ];

  bool _isNamed(DateTime day) => _weekdays.any((w) => w.$2 == day.weekday);
  bool _fitsMonth(DateTime day) =>
      _months.isEmpty || _months.contains(day.month);

  /// Whether a day is left over by every part of the rule that narrows it.
  bool _fits(DateTime day) =>
      _fitsMonth(day) &&
      (_weekdays.isEmpty || _isNamed(day)) &&
      (_monthDays.isEmpty ||
          _monthDays.contains(day.day) ||
          _monthDays.contains(
            day.day - 1 - _day(day.year, day.month + 1, 0).day,
          ));

  List<DateTime> _timesOn(Iterable<DateTime> days, DateTime start) => [
    for (final day in days)
      for (final h in _hours.isEmpty ? [start.hour] : _hours)
        for (final m in _minutes.isEmpty ? [start.minute] : _minutes)
          for (final s in _seconds.isEmpty ? [start.second] : _seconds)
            day.add(Duration(hours: h, minutes: m, seconds: s)),
  ];

  /// In order and without doubles, and only the wanted ones, such as the last.
  Iterable<DateTime> _picked(List<DateTime> times) {
    final all = times.length < 2 ? times : ({...times}.toList()..sort());
    if (_positions.isEmpty) return all;
    final at = {for (final p in _positions) p > 0 ? p - 1 : all.length + p};
    return [
      for (final (i, time) in all.indexed)
        if (at.contains(i)) time,
    ];
  }
}
