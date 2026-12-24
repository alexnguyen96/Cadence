import 'dart:convert';

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'date_parser.dart';
import 'models.dart';
import 'recurrence.dart';

/// One line of an iCalendar file. [params] keeps its original spelling.
class ICalProp {
  ICalProp(this.name, this.value, [this.params = '']);
  final String name;
  final String params;
  String value;

  String? param(String key) => RegExp(
    '(?:^|;)$key="?([^;"]*)"?',
    caseSensitive: false,
  ).firstMatch(params)?[1];

  String get text => value.replaceAllMapped(
    RegExp(r'\\([\\;,nN])'),
    (m) => m[1]!.toLowerCase() == 'n' ? '\n' : m[1]!,
  );

  static String escape(String text) => text
      .replaceAll('\\', '\\\\')
      .replaceAll(';', '\\;')
      .replaceAll(',', '\\,')
      .replaceAll('\r\n', '\n')
      .replaceAll('\n', '\\n');
}

/// A component such as VCALENDAR or VTODO. Everything this app does not know
/// is kept as it is, so other apps lose nothing when a task is written back.
class ICal {
  ICal(this.name);
  final String name;
  final props = <ICalProp>[];
  final children = <ICal>[];

  static ICal parse(String source) {
    final lines = source
        .replaceAll('\r\n', '\n')
        .replaceAll(RegExp(r'\n[ \t]'), '')
        .split('\n');
    final stack = <ICal>[];
    ICal? root;
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final m = RegExp(r'^([A-Za-z0-9-]+)((?:;(?:[^":]|"[^"]*")*)?):(.*)$')
          .firstMatch(line);
      if (m == null) continue;
      final key = m[1]!.toUpperCase();
      if (key == 'BEGIN') {
        final next = ICal(m[3]!.trim().toUpperCase());
        stack.isEmpty ? root ??= next : stack.last.children.add(next);
        stack.add(next);
      } else if (key == 'END') {
        if (stack.isNotEmpty) stack.removeLast();
      } else if (stack.isNotEmpty) {
        final params = m[2]!;
        stack.last.props.add(
          ICalProp(key, m[3]!, params.isEmpty ? '' : params.substring(1)),
        );
      }
    }
    if (root == null) throw const FormatException('Not an iCalendar file');
    return root;
  }

  ICalProp? operator [](String key) {
    for (final p in props) {
      if (p.name == key) return p;
    }
    return null;
  }

  /// Replaces a property, or removes it when [value] is null.
  void set(String key, String? value, [String params = '']) {
    final at = props.indexWhere((p) => p.name == key);
    props.removeWhere((p) => p.name == key);
    if (value == null) return;
    props.insert(at < 0 ? props.length : at, ICalProp(key, value, params));
  }

  /// The task itself, not one of its changed repeats.
  ICal? get todo {
    for (final c in children) {
      if (c.name == 'VTODO' && c['RECURRENCE-ID'] == null) return c;
    }
    return null;
  }

  @override
  String toString() {
    final out = StringBuffer();
    _write(out);
    return out.toString();
  }

  void _write(StringBuffer out) {
    void line(String text) {
      // Lines are folded at 75 bytes, never inside a character.
      var width = 0;
      for (final rune in text.runes) {
        final char = String.fromCharCode(rune);
        final size = utf8.encode(char).length;
        if (width + size > 74) {
          out.write('\r\n ');
          width = 1;
        }
        out.write(char);
        width += size;
      }
      out.write('\r\n');
    }

    line('BEGIN:$name');
    for (final p in props) {
      line('${p.name}${p.params.isEmpty ? '' : ';${p.params}'}:${p.value}');
    }
    for (final c in children) {
      c._write(out);
    }
    line('END:$name');
  }
}

/// The clock of one place. Times on it are carried in UTC dates, because those
/// have every hour of every day.
abstract class ICalZone {
  const ICalZone();

  /// The moment at which this clock shows [wall].
  DateTime moment(DateTime wall);

  /// What this clock shows at [moment].
  DateTime wall(DateTime moment);

  /// Wherever the user is.
  static const ICalZone here = _Here();
  static const ICalZone utc = _Utc();

  static bool _isLoaded = false;

  /// Null for a name that is not in the time zone database.
  static ICalZone? named(String name) {
    if (!_isLoaded) {
      tzdata.initializeTimeZones();
      _isLoaded = true;
    }
    final location = tz.timeZoneDatabase.locations[name];
    return location == null ? null : _Place(location);
  }

  static DateTime _numbers(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day, d.hour, d.minute, d.second);
}

class _Here extends ICalZone {
  const _Here();
  @override
  DateTime moment(DateTime wall) => DateTime(
    wall.year,
    wall.month,
    wall.day,
    wall.hour,
    wall.minute,
    wall.second,
  );
  @override
  DateTime wall(DateTime moment) => ICalZone._numbers(moment.toLocal());
}

class _Utc extends ICalZone {
  const _Utc();
  @override
  DateTime moment(DateTime wall) => wall.toLocal();
  @override
  DateTime wall(DateTime moment) => ICalZone._numbers(moment.toUtc());
}

class _Place extends ICalZone {
  const _Place(this.location);
  final tz.Location location;
  @override
  DateTime moment(DateTime wall) => DateTime.fromMillisecondsSinceEpoch(
    tz.TZDateTime(
      location,
      wall.year,
      wall.month,
      wall.day,
      wall.hour,
      wall.minute,
      wall.second,
    ).millisecondsSinceEpoch,
  );
  @override
  DateTime wall(DateTime moment) =>
      ICalZone._numbers(tz.TZDateTime.from(moment, location));
}

/// A date, or a time on the clock of a zone.
class ICalTime {
  ICalTime(
    this.wall, {
    required this.timed,
    this.zone = ICalZone.here,
    this.zoneName,
  });

  final DateTime wall;
  final bool timed;
  final ICalZone zone;

  /// What the file calls the zone.
  final String? zoneName;

  late final _moment = zone.moment(wall);

  /// In local time, to the minute.
  late final DateTime at = timed
      ? DateTime(
          _moment.year,
          _moment.month,
          _moment.day,
          _moment.hour,
          _moment.minute,
        )
      : DateTime(wall.year, wall.month, wall.day);

  /// The same for one moment, whatever zone it is written in.
  late final stamp = !timed
      ? icalDate(wall)
      : zone == ICalZone.here
      ? icalFloating(wall)
      : icalUtc(_moment);

  /// Another time, written the way this one is.
  ICalTime on(DateTime wall) =>
      ICalTime(wall, timed: timed, zone: zone, zoneName: zoneName);

  ICalProp prop(String name) => !timed
      ? ICalProp(name, icalDate(wall), 'VALUE=DATE')
      : zone == ICalZone.utc
      ? ICalProp(name, '${icalFloating(wall)}Z')
      : ICalProp(
          name,
          icalFloating(wall),
          zoneName == null ? '' : 'TZID=$zoneName',
        );

  static ICalTime? parse(
    String value, {
    String? zoneName,
    ICalZone? Function(String name) zoneOf = ICalZone.named,
  }) {
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$')
        .firstMatch(value.trim());
    if (m == null) return null;
    int n(int group) => int.parse(m[group] ?? '0');
    final wall = DateTime.utc(n(1), n(2), n(3), n(4), n(5), n(6));
    if (m[4] == null) return ICalTime(wall, timed: false);
    if (m[7] != null) return ICalTime(wall, timed: true, zone: ICalZone.utc);
    return ICalTime(
      wall,
      timed: true,
      zone: zoneName == null
          ? ICalZone.here
          : zoneOf(zoneName) ?? ICalZone.here,
      zoneName: zoneName,
    );
  }
}

ICalTime? icalTime(ICalProp? prop) => prop == null
    ? null
    : ICalTime.parse(prop.value, zoneName: prop.param('TZID'));

String icalDate(DateTime d) => isoDate(d).replaceAll('-', '');
String icalFloating(DateTime d) =>
    isoDateTime(d).replaceAll(RegExp('[-:]'), '');
String icalUtc(DateTime d) => '${icalFloating(d.toUtc())}Z';

/// Translates repeat rules between Todoist's wording and RFC 5545.
abstract final class RepeatRule {
  static const _days = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
  static const _dayNames = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];
  static const _months = [
    'jan',
    'feb',
    'mar',
    'apr',
    'may',
    'jun',
    'jul',
    'aug',
    'sep',
    'oct',
    'nov',
    'dec',
  ];
  static const _order = [
    'FREQ',
    'INTERVAL',
    'BYMONTH',
    'BYMONTHDAY',
    'BYDAY',
    'BYSETPOS',
    'COUNT',
    'UNTIL',
  ];

  /// Null when RFC 5545 has no single rule for it.
  static String? of(Recurrence r) {
    final parts = <String, String>{};
    void every(String frequency) {
      parts['FREQ'] = frequency;
      if (r.interval != 1) parts['INTERVAL'] = '${r.interval}';
    }

    switch (r.kind) {
      case RepeatKind.minutes:
        every('MINUTELY');
      case RepeatKind.hours:
        every('HOURLY');
      case RepeatKind.days:
        every('DAILY');
      case RepeatKind.weeks:
        every('WEEKLY');
      case RepeatKind.months:
        every('MONTHLY');
      case RepeatKind.years:
        every('YEARLY');
      case RepeatKind.weekdays:
        every('WEEKLY');
        parts['BYDAY'] = [
          for (final d in [...r.weekdays]..sort()) _days[d - 1],
        ].join(',');
      case RepeatKind.monthDays:
        parts['FREQ'] = 'MONTHLY';
        parts['BYMONTHDAY'] = r.monthDays.join(',');
      case RepeatKind.nthWeekday:
        final months = {for (final n in r.nth) n.month};
        if (months.length != 1) return null;
        parts['FREQ'] = months.first == null ? 'MONTHLY' : 'YEARLY';
        if (months.first != null) parts['BYMONTH'] = '${months.first}';
        parts['BYDAY'] = [
          for (final n in r.nth) '${n.nth}${_days[n.weekday - 1]}',
        ].join(',');
      case RepeatKind.workday:
        parts['FREQ'] = 'MONTHLY';
        parts['BYDAY'] = 'MO,TU,WE,TH,FR';
        parts['BYSETPOS'] = r.interval < 0 ? '-1' : '1';
      case RepeatKind.yearDates:
        if (r.yearDates.length != 1) return null;
        parts['FREQ'] = 'YEARLY';
        parts['BYMONTH'] = '${r.yearDates.single.month}';
        parts['BYMONTHDAY'] = '${r.yearDates.single.day}';
    }
    if (r.end != null) parts['UNTIL'] = icalDate(r.end!);
    return _join(parts);
  }

  static String _join(Map<String, String> parts) => [
    for (final key in _order)
      if (parts[key] != null) '$key=${parts[key]}',
  ].join(';');

  static Map<String, String> _split(String rule) => {
    for (final part in rule.toUpperCase().split(';'))
      if (part.contains('='))
        part.split('=').first.trim(): part.split('=').last.trim(),
  };

  /// The same rule in one fixed spelling, so two apps can be compared.
  static String normal(String rule) {
    final parts = _split(rule)..remove('WKST');
    if (parts['INTERVAL'] == '1') parts.remove('INTERVAL');
    final until = parts['UNTIL'];
    if (until != null && until.length > 8) {
      parts['UNTIL'] = until.substring(0, 8);
    }
    final days = parts['BYDAY']?.split(',');
    if (days != null && days.every(_days.contains)) {
      days.sort((a, b) => _days.indexOf(a).compareTo(_days.indexOf(b)));
      parts['BYDAY'] = days.join(',');
    }
    final known = _join(parts);
    final other = [
      for (final e in parts.entries)
        if (!_order.contains(e.key)) '${e.key}=${e.value}',
    ];
    return [known, ...other].join(';');
  }

  static String _ordinal(int n) => n % 100 >= 11 && n % 100 <= 13
      ? '${n}th'
      : switch (n % 10) {
          1 => '${n}st',
          2 => '${n}nd',
          3 => '${n}rd',
          _ => '${n}th',
        };

  /// Wording for [rule] that [dates] reads back as the same rule, or null when
  /// Todoist's date language cannot say it.
  static String? phrase(String rule, DateParser dates, {DateTime? time}) {
    final parts = _split(normal(rule));
    if (!parts.keys.every(_order.contains)) return null;
    final n = int.tryParse(parts['INTERVAL'] ?? '1') ?? 1;
    String count(String unit) => n == 1 ? 'every $unit' : 'every $n ${unit}s';
    final byDay = parts['BYDAY']?.split(',');
    final byMonth = int.tryParse(parts['BYMONTH'] ?? '');
    final byMonthDay = parts['BYMONTHDAY']?.split(',').map(int.tryParse);

    String? nth(String code) {
      final m = RegExp(r'^(-?\d+)([A-Z]{2})$').firstMatch(code);
      final day = m == null ? -1 : _days.indexOf(m[2]!);
      if (day < 0) return null;
      final which = int.parse(m![1]!);
      return '${which == -1 ? 'last' : _ordinal(which)} ${_dayNames[day]}';
    }

    final String? base;
    switch (parts['FREQ']) {
      case 'MINUTELY':
        base = count('minute');
      case 'HOURLY':
        base = count('hour');
      case 'DAILY':
        base = count('day');
      case 'WEEKLY' when byDay == null:
        base = count('week');
      case 'WEEKLY':
        final names = [
          for (final d in byDay!)
            if (_days.contains(d)) _dayNames[_days.indexOf(d)],
        ].join(', ');
        base = switch (n) {
          1 =>
            byDay.join(',') == 'MO,TU,WE,TH,FR'
                ? 'every weekday'
                : 'every $names',
          2 => 'every other $names',
          _ => 'every ${_ordinal(n)} $names',
        };
      case 'MONTHLY' when parts['BYSETPOS'] != null:
        base = parts['BYSETPOS'] == '1'
            ? 'every first workday'
            : 'every last workday';
      case 'MONTHLY' when byDay != null:
        final names = byDay.map(nth);
        base = names.contains(null) ? null : 'every ${names.join(', ')}';
      case 'MONTHLY' when byMonthDay != null:
        base = byMonthDay.contains(null)
            ? null
            : 'every ${byMonthDay.map((d) => d == -1 ? 'last day' : _ordinal(d!)).join(', ')}';
      case 'MONTHLY':
        base = count('month');
      case 'YEARLY' when byMonth != null && byDay?.length == 1:
        final day = nth(byDay!.single);
        base = day == null ? null : 'every $day ${_months[byMonth - 1]}';
      case 'YEARLY' when byMonth != null && byMonthDay?.length == 1:
        base = 'every ${_months[byMonth - 1]} ${byMonthDay!.single}';
      case 'YEARLY':
        base = count('year');
      default:
        base = null;
    }
    if (base == null) return null;
    final until = icalTime(ICalProp('UNTIL', parts['UNTIL'] ?? ''));
    final text = [
      base,
      if (time != null)
        'at ${time.hour.toString().padLeft(2, '0')}:'
            '${time.minute.toString().padLeft(2, '0')}',
      if (until != null)
        'until ${until.at.day} ${_months[until.at.month - 1]} ${until.at.year}',
    ].join(' ');
    // Only wording that really means the same is used.
    final read = dates.parseExact(text)?.recurrence;
    return read != null && of(read) == _join(parts) ? text : null;
  }
}
