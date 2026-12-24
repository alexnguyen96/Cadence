import '../core/ical.dart';
import '../core/models.dart';
import '../core/repeat_dates.dart';
import '../data/store.dart' show newUuid;
import 'calendar_bridge.dart';

/// One time an event takes place.
typedef Occurrence = ({
  /// The part of the file that describes it.
  ICal event,

  /// Which repeat it is. Null for an event that takes place once.
  String? stamp,
  DateTime start,

  /// The last day, inclusive, when it takes all day.
  DateTime end,
  bool allDay,
});

/// An event the way a calendar server keeps it: a file with the event, those
/// of its repeats that were changed, and the time zones it names.
class EventFile {
  EventFile(this.file);

  /// Null when the text is no calendar file.
  static EventFile? parse(String text) {
    try {
      return EventFile(ICal.parse(text));
    } on FormatException {
      return null;
    }
  }

  static EventFile create(EventDraft draft) {
    final event = ICal('VEVENT')
      ..set('UID', newUuid().toUpperCase())
      ..set('CREATED', icalUtc(DateTime.now()));
    return EventFile(
      ICal('VCALENDAR')
        ..set('VERSION', '2.0')
        ..set('PRODID', '-//Cadence//Cadence//EN')
        ..children.add(event),
    ).._write(event, draft, null);
  }

  final ICal file;

  String get uid => _events.first['UID']!.value;

  Iterable<ICal> get _events => file.children.where((c) => c.name == 'VEVENT');

  /// The event itself. Missing when the user was only invited to some of its
  /// repeats.
  ICal? get _main =>
      _events.where((e) => e['RECURRENCE-ID'] == null).firstOrNull;

  static bool _repeats(ICal event) =>
      event['RRULE'] != null || event['RDATE'] != null;

  static bool _isCancelled(ICal event) =>
      event['STATUS']?.value.trim().toUpperCase() == 'CANCELLED';

  // ----------------------------------------------------------------- times

  late final Map<String, ICalZone> _zones = {
    for (final zone in file.children)
      if (zone.name == 'VTIMEZONE')
        if (zone['TZID'] case final name?) name.value: _FileZone(zone),
  };

  /// The file can describe zones of its own, which is how Outlook names them.
  ICalZone? _zoneOf(String name) => ICalZone.named(name) ?? _zones[name];

  ICalTime? _time(ICalProp? prop) => prop == null ? null : _times(prop).first;

  List<ICalTime?> _times(ICalProp prop) => [
    for (final value in prop.value.split(','))
      ICalTime.parse(
        // Of a period only its start counts.
        value.split('/').first,
        zoneName: prop.param('TZID'),
        zoneOf: _zoneOf,
      ),
  ];

  Iterable<ICalTime> _listed(ICal event, String name) => [
    for (final prop in event.props)
      if (prop.name == name)
        for (final time in _times(prop)) ?time,
  ];

  static final _length = RegExp(
    r'^\+?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
  );

  /// How long an event takes, in days when it takes all day.
  Duration _duration(ICal event, ICalTime start) {
    final end = _time(event['DTEND']);
    if (end != null) {
      return start.timed
          ? end.at.difference(start.at)
          : end.wall.difference(start.wall);
    }
    final m = _length.firstMatch(event['DURATION']?.value.trim() ?? '');
    if (m == null) return Duration(days: start.timed ? 0 : 1);
    int n(int group) => int.parse(m[group] ?? '0');
    return Duration(
      days: n(1) * 7 + n(2),
      hours: n(3),
      minutes: n(4),
      seconds: n(5),
    );
  }

  Occurrence _at(ICal event, ICalTime start, Duration length, String? stamp) {
    final days = length.inDays < 1 ? 1 : length.inDays;
    return (
      event: event,
      stamp: stamp,
      start: start.at,
      end: start.timed
          ? (length.isNegative ? start.at : start.at.add(length))
          : addDays(start.at, days - 1),
      allDay: !start.timed,
    );
  }

  // --------------------------------------------------------------- reading

  /// Every time the event takes place that begins before [to].
  Iterable<Occurrence> until(DateTime to) sync* {
    final changed = {
      for (final e in _events)
        if (_time(e['RECURRENCE-ID']) case final time?) time.stamp: e,
    };
    for (final MapEntry(key: stamp, value: event) in changed.entries) {
      final start = _time(event['DTSTART']);
      if (start == null || _isCancelled(event) || !start.at.isBefore(to)) {
        continue;
      }
      yield _at(event, start, _duration(event, start), stamp);
    }

    final event = _main;
    final start = _time(event?['DTSTART']);
    if (event == null || start == null || _isCancelled(event)) return;
    final length = _duration(event, start);
    if (!_repeats(event)) {
      if (start.at.isBefore(to)) yield _at(event, start, length, null);
      return;
    }
    final out = {
      ...changed.keys,
      for (final time in _listed(event, 'EXDATE')) time.stamp,
    };
    // Some calendars name only the day of a repeat that is left out.
    final hasDays = out.any((stamp) => stamp.length == 8);
    final done = <DateTime>{};
    for (final time in _repeatsOf(event, start, to)) {
      if (!done.add(time.at) ||
          !time.at.isBefore(to) ||
          out.contains(time.stamp) ||
          hasDays && out.contains(icalDate(time.wall))) {
        continue;
      }
      yield _at(event, time, length, time.stamp);
    }
  }

  Iterable<ICalTime> _repeatsOf(ICal event, ICalTime start, DateTime to) sync* {
    yield start;
    yield* _listed(event, 'RDATE');
    final last = start.zone.wall(to);
    for (final prop in event.props) {
      if (prop.name != 'RRULE') continue;
      final until = RegExp(
        'UNTIL=([^;]+)',
        caseSensitive: false,
      ).firstMatch(prop.value)?[1];
      final end = until == null ? null : ICalTime.parse(until);
      yield* repeatDates(
        prop.value,
        start.wall,
        last,
        until: end == null
            ? null
            : !end.timed || !start.timed
            // The whole day counts.
            ? DateTime.utc(end.wall.year, end.wall.month, end.wall.day, 23, 59)
            : end.zone == ICalZone.here
            ? end.wall
            : start.zone.wall(end.zone.moment(end.wall)),
      ).map(start.on);
    }
  }

  // --------------------------------------------------------------- writing

  /// Writes [draft] into the event, or into the one repeat [stamp] names, and
  /// leaves everything else as it is. False when there is no such event.
  bool write(EventDraft draft, {String? stamp, Set<String>? only}) {
    final event = _part(stamp);
    if (event == null) return false;
    _write(event, draft, only);
    return true;
  }

  /// Takes out one repeat. False when there is no such repeat. When it was the
  /// last one, the event [isEmpty].
  bool removeRepeat(String stamp) {
    final event = _part(stamp);
    if (event == null) return false;
    file.children.remove(event);
    final main = _main;
    if (main != null) {
      final id = _time(event['RECURRENCE-ID'])!;
      main.props.add(id.prop('EXDATE'));
      _touch(main, moved: true);
    }
    return true;
  }

  bool get isEmpty => until(DateTime(2200)).isEmpty;

  /// The part that describes the event or one repeat of it. A repeat that was
  /// like all others gets a part of its own.
  ICal? _part(String? stamp) {
    final main = _main;
    if (stamp == null) return main == null || _repeats(main) ? null : main;
    for (final e in _events) {
      if (_time(e['RECURRENCE-ID'])?.stamp == stamp) return e;
    }
    final start = _time(main?['DTSTART']);
    final time = ICalTime.parse(stamp);
    if (main == null || start == null || time == null) return null;
    final isThere = until(addDays(time.at, 1))
        .any((o) => o.stamp == stamp && o.event == main);
    if (!isThere) return null;
    final own = start.on(
      time.timed && time.zone != ICalZone.here
          ? start.zone.wall(time.zone.moment(time.wall))
          : time.wall,
    );
    final part = ICal('VEVENT')
      ..children.addAll(main.children)
      ..props.addAll([
        for (final p in main.props)
          if (!const {'RRULE', 'RDATE', 'EXDATE', 'EXRULE'}.contains(p.name))
            p.name == 'DTSTART'
                ? own.prop('DTSTART')
                : p.name == 'DTEND'
                ? _shifted(p, own, start)
                : ICalProp(p.name, p.value, p.params),
        own.prop('RECURRENCE-ID'),
      ]);
    file.children.insert(file.children.indexOf(main) + 1, part);
    return part;
  }

  ICalProp _shifted(ICalProp end, ICalTime own, ICalTime start) {
    final time = _time(end);
    if (time == null) return end;
    return time
        .on(
          time.timed
              ? time.zone.wall(own.at.add(time.at.difference(start.at)))
              : own.wall.add(time.wall.difference(start.wall)),
        )
        .prop('DTEND');
  }

  void _write(ICal event, EventDraft d, Set<String>? only) {
    bool has(String field) => only == null || only.contains(field);
    String? text(String value) => value.isEmpty ? null : ICalProp.escape(value);
    if (has('title')) event.set('SUMMARY', text(d.title));
    if (has('notes')) {
      // A formatted copy from another app would now be out of date.
      event
        ..set('DESCRIPTION', text(d.notes))
        ..set('X-ALT-DESC', null);
    }
    if (has('time')) {
      final old = _time(event['DTSTART']);
      final isKnown = old?.zone != ICalZone.here || old?.zoneName == null;
      // The zone stays, because a trip or a meeting has one for a reason.
      final form = d.allDay
          ? ICalTime(d.start, timed: false)
          : old != null && old.timed && isKnown
          ? old
          : ICalTime(d.start, timed: true, zone: ICalZone.utc);
      ICalProp at(String name, DateTime time) => form
          .on(
            d.allDay
                ? DateTime.utc(time.year, time.month, time.day)
                : form.zone.wall(time),
          )
          .prop(name);
      final start = at('DTSTART', d.start);
      final end = at('DTEND', d.allDay ? addDays(d.end, 1) : d.end);
      event
        ..set('DTSTART', start.value, start.params)
        ..set('DTEND', end.value, end.params)
        // DURATION and DTEND exclude each other.
        ..set('DURATION', null);
    }
    _touch(event, moved: has('time'));
  }

  static void _touch(ICal event, {required bool moved}) {
    final now = icalUtc(DateTime.now());
    final sequence = int.tryParse(event['SEQUENCE']?.value ?? '') ?? 0;
    event
      ..set('DTSTAMP', now)
      ..set('LAST-MODIFIED', now);
    if (moved) event.set('SEQUENCE', '${sequence + 1}');
  }
}

/// A time zone described in the file itself.
class _FileZone extends ICalZone {
  _FileZone(ICal zone) {
    for (final part in zone.children) {
      final start = ICalTime.parse(part['DTSTART']?.value ?? '')?.wall;
      final to = _offset(part['TZOFFSETTO']);
      if (start == null || to == null) continue;
      final from = _offset(part['TZOFFSETFROM']) ?? to;
      void add(DateTime wall) => _changes.add((wall, from, to));
      add(start);
      for (final p in part.props) {
        if (p.name == 'RDATE') {
          for (final value in p.value.split(',')) {
            if (ICalTime.parse(value) case final time?) add(time.wall);
          }
        } else if (p.name == 'RRULE') {
          final until = RegExp('UNTIL=([^;]+)').firstMatch(p.value)?[1];
          repeatDates(
            p.value,
            start,
            DateTime.utc(DateTime.now().year + 10),
            until: ICalTime.parse(until ?? '')?.wall.add(from),
          ).forEach(add);
        }
      }
    }
    _changes.sort((a, b) => a.$1.compareTo(b.$1));
  }

  /// When the clock was changed, as it showed before, and its distance to UTC
  /// before and after.
  final _changes = <(DateTime, Duration, Duration)>[];

  static Duration? _offset(ICalProp? prop) {
    final m = RegExp(r'^([+-])(\d{2})(\d{2})(\d{2})?$')
        .firstMatch(prop?.value.trim() ?? '');
    if (m == null) return null;
    final offset = Duration(
      hours: int.parse(m[2]!),
      minutes: int.parse(m[3]!),
      seconds: int.parse(m[4] ?? '0'),
    );
    return m[1] == '-' ? -offset : offset;
  }

  Duration _last(bool Function((DateTime, Duration, Duration)) isPast) {
    if (_changes.isEmpty) return Duration.zero;
    var offset = _changes.first.$2;
    for (final change in _changes) {
      if (!isPast(change)) break;
      offset = change.$3;
    }
    return offset;
  }

  @override
  DateTime moment(DateTime wall) =>
      wall.subtract(_last((c) => !c.$1.isAfter(wall))).toLocal();

  @override
  DateTime wall(DateTime moment) {
    final utc = ICalZone.utc.wall(moment);
    return utc.add(_last((c) => !c.$1.subtract(c.$2).isAfter(utc)));
  }
}
