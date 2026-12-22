import 'models.dart';

enum RepeatKind {
  minutes,
  hours,
  days,
  weeks,
  months,
  years,

  /// One or more weekdays, every [Recurrence.interval] weeks.
  weekdays,

  /// Days of the month; -1 is the last day.
  monthDays,

  /// "3rd friday", "last monday", optionally limited to some months.
  nthWeekday,

  /// First or last working day of the month.
  workday,

  /// Fixed dates each year ("jan 27").
  yearDates,
}

typedef NthWeekday = ({int nth, int weekday, int? month});
typedef MonthDay = ({int month, int day});

/// A repeat rule, evaluated on the device so recurring tasks advance while
/// offline. Todoist remains the authority and overwrites the result on sync.
class Recurrence {
  const Recurrence({
    required this.kind,
    this.interval = 1,
    this.weekdays = const {},
    this.monthDays = const [],
    this.nth = const [],
    this.yearDates = const [],
    this.fromCompletion = false,
    this.start,
    this.end,
    this.hasTime = false,
  });

  final RepeatKind kind;
  final int interval;
  final Set<int> weekdays;
  final List<int> monthDays;
  final List<NthWeekday> nth;
  final List<MonthDay> yearDates;

  /// `every!` counts from the day the task was completed.
  final bool fromCompletion;
  final DateTime? start;
  final DateTime? end;
  final bool hasTime;

  bool get _isInterval => const {
    RepeatKind.minutes,
    RepeatKind.hours,
    RepeatKind.days,
    RepeatKind.weeks,
    RepeatKind.months,
    RepeatKind.years,
  }.contains(kind);

  bool get _clockBased =>
      kind == RepeatKind.hours || kind == RepeatKind.minutes;

  Recurrence copyWith({DateTime? start, DateTime? end, bool? hasTime}) =>
      Recurrence(
        kind: kind,
        interval: interval,
        weekdays: weekdays,
        monthDays: monthDays,
        nth: nth,
        yearDates: yearDates,
        fromCompletion: fromCompletion,
        start: start ?? this.start,
        end: end ?? this.end,
        hasTime: hasTime ?? this.hasTime,
      );

  /// The first occurrence at or after [from]. Interval rules start on [from].
  DateTime first(DateTime from) => switch (kind) {
    RepeatKind.minutes ||
    RepeatKind.hours ||
    RepeatKind.days ||
    RepeatKind.weeks ||
    RepeatKind.months ||
    RepeatKind.years => from,
    // The interval only applies between occurrences, not before the first.
    RepeatKind.weekdays => Iterable.generate(
      7,
      (i) => addDays(from, i),
    ).firstWhere(_matches, orElse: () => from),
    _ => _matches(from) ? from : _step(from),
  };

  /// The occurrence that follows completing one due on [due] at [now], or null
  /// when the rule has ended.
  DateTime? advance(DateTime due, DateTime now) {
    DateTime next;
    if (fromCompletion) {
      final base = _clockBased
          ? now
          : DateTime(now.year, now.month, now.day, due.hour, due.minute);
      next = _step(base);
    } else {
      next = _step(due);
      if (_isInterval && _isPast(next, now)) {
        // Todoist restarts a lapsed interval from today instead of catching up.
        next = _step(
          _clockBased
              ? now
              : DateTime(now.year, now.month, now.day, due.hour, due.minute),
        );
      }
      var guard = 0;
      while (_isPast(next, now) && guard++ < 2000) {
        next = _step(next);
      }
    }
    final limit = end;
    return limit != null && dateOnly(next).isAfter(dateOnly(limit))
        ? null
        : next;
  }

  /// Upcoming occurrences after [due], for the calendar's projected repeats.
  Iterable<DateTime> occurrences(DateTime due, DateTime until) sync* {
    if (_clockBased || fromCompletion) return;
    var next = _step(due);
    var guard = 0;
    while (!next.isAfter(until) && guard++ < 400) {
      final limit = end;
      if (limit != null && dateOnly(next).isAfter(dateOnly(limit))) return;
      yield next;
      next = _step(next);
    }
  }

  bool _isPast(DateTime value, DateTime now) => hasTime || _clockBased
      ? !value.isAfter(now)
      : !dateOnly(value).isAfter(dateOnly(now));

  bool _matches(DateTime d) => switch (kind) {
    RepeatKind.weekdays => weekdays.contains(d.weekday),
    RepeatKind.monthDays => monthDays.any(
      (m) => d.day == _resolveMonthDay(d.year, d.month, m),
    ),
    RepeatKind.nthWeekday => nth.any(
      (n) =>
          (n.month == null || n.month == d.month) &&
          _nthWeekday(d.year, d.month, n.nth, n.weekday) == d.day,
    ),
    RepeatKind.workday => d.day == _workday(d.year, d.month, interval),
    RepeatKind.yearDates => yearDates.any(
      (y) => y.month == d.month && y.day == d.day,
    ),
    _ => true,
  };

  DateTime _step(DateTime d) {
    switch (kind) {
      case RepeatKind.minutes:
        return d.add(Duration(minutes: interval));
      case RepeatKind.hours:
        return d.add(Duration(hours: interval));
      case RepeatKind.days:
        return addDays(d, interval);
      case RepeatKind.weeks:
        return addDays(d, 7 * interval);
      case RepeatKind.months:
        return _addMonths(d, interval);
      case RepeatKind.years:
        return _addMonths(d, 12 * interval);
      case RepeatKind.weekdays:
        // Later days in the same week first, then skip whole weeks.
        for (var i = 1; i <= 7; i++) {
          final candidate = addDays(d, i);
          if (!weekdays.contains(candidate.weekday)) continue;
          final wraps = candidate.weekday <= d.weekday;
          return wraps ? addDays(candidate, 7 * (interval - 1)) : candidate;
        }
        return addDays(d, 7);
      case RepeatKind.monthDays:
      case RepeatKind.nthWeekday:
      case RepeatKind.workday:
      case RepeatKind.yearDates:
        for (var i = 1; i <= 366 * 8; i++) {
          final candidate = addDays(d, i);
          if (_matches(candidate)) return candidate;
        }
        return addDays(d, 366);
    }
  }

  DateTime _addMonths(DateTime d, int months) {
    final total = d.month - 1 + months;
    final year = d.year + total ~/ 12;
    final month = total % 12 + 1;
    // A rule anchored on the 31st returns to the 31st after a short month.
    final anchor = start?.day ?? d.day;
    final last = DateTime(year, month + 1, 0).day;
    return DateTime(
      year,
      month,
      anchor > last ? last : anchor,
      d.hour,
      d.minute,
    );
  }

  static int _resolveMonthDay(int year, int month, int day) {
    final last = DateTime(year, month + 1, 0).day;
    return day < 0 || day > last ? last : day;
  }

  static int? _nthWeekday(int year, int month, int nth, int weekday) {
    final last = DateTime(year, month + 1, 0).day;
    if (nth < 0) {
      final lastWeekday = DateTime(year, month, last).weekday;
      return last - (lastWeekday - weekday + 7) % 7;
    }
    final firstWeekday = DateTime(year, month, 1).weekday;
    final day = 1 + (weekday - firstWeekday + 7) % 7 + 7 * (nth - 1);
    return day > last ? null : day;
  }

  static int _workday(int year, int month, int which) {
    var day = which < 0 ? DateTime(year, month + 1, 0).day : 1;
    while (DateTime(year, month, day).weekday > 5) {
      day += which < 0 ? -1 : 1;
    }
    return day;
  }
}
