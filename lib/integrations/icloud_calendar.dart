import 'package:http/http.dart' as http;

import '../core/ical.dart';
import '../core/models.dart';
import 'calendar_bridge.dart';
import 'dav_client.dart';
import 'event_file.dart';
import 'integration_exception.dart';

/// The calendars of an Apple Account, read from iCloud itself. That works on
/// every device, not only where the system is signed in to it.
///
/// Apple offers other apps CalDAV and a password made for each of them.
class ICloudCalendar implements ImportBackend {
  ICloudCalendar(CalDavAccount account, {http.Client? client})
    : _dav = DavClient(
        account,
        client: client,
        refused:
            'iCloud does not accept this. It needs the email of your Apple '
            'Account and an app-specific password, not your normal password.',
      );

  static CalDavAccount account(String email, String password) => CalDavAccount(
    url: 'https://caldav.icloud.com/',
    user: email.trim(),
    password: password.trim(),
    name: 'iCloud',
  );

  final DavClient _dav;
  static const _kind = 'VEVENT';

  @override
  String get id => 'icloud';

  void close() => _dav.close();

  // ------------------------------------------------------------- calendars

  final _colors = <String, int>{};

  /// Calendars are known by their path. The host can change, because Apple
  /// spreads its users over many.
  @override
  Future<List<CalendarInfo>> calendars() async {
    final found = await _dav.lists(_kind);
    found.sort((a, b) => a.order.compareTo(b.order));
    return [
      for (final list in found)
        CalendarInfo(
          id: list.uri.path,
          name: list.name,
          color: _colors[list.uri.path] = _color(list.color),
          account: 'iCloud',
          writable: list.writable,
        ),
    ];
  }

  static int _color(String? text) {
    final hex = RegExp('^#([0-9A-Fa-f]{6})').firstMatch(text ?? '')?[1];
    return 0xFF000000 | int.parse(hex ?? '9A9AA0', radix: 16);
  }

  Future<Uri> _uri(String calendar) async =>
      (await _dav.home()).resolve(calendar);

  @override
  Future<String> createCalendar(String name) async {
    final uri = await _dav.createList(name, _kind);
    if (uri == null) {
      throw IntegrationException(
        'iCloud did not make a new calendar. Add one named $name in the '
        'Calendar app and try again.',
      );
    }
    return uri.path;
  }

  // --------------------------------------------------------------- reading

  static String _name(Uri file) => file.pathSegments.last;

  CalendarEvent _event(String calendar, String file, Occurrence o) =>
      CalendarEvent(
        // No file name has a "#", so the event is easy to tell from its repeat.
        id: o.stamp == null ? file : '$file#${o.stamp}',
        calendarId: calendar,
        title: switch (o.event['SUMMARY']?.text) {
          final title? when title.trim().isNotEmpty => title,
          _ => '(No title)',
        },
        start: o.start,
        end: o.end,
        allDay: o.allDay,
        color: _colors[calendar] ?? _color(null),
        notes: o.event['DESCRIPTION']?.text ?? '',
        place: o.event['LOCATION']?.text ?? '',
        isRepeating: o.stamp != null,
        writable: _isMine(o.event),
      );

  /// Only the one who invited others may change such an event.
  bool _isMine(ICal event) {
    final organizer = event['ORGANIZER'];
    if (organizer == null || _dav.addresses.isEmpty) return true;
    return _dav.addresses.contains(organizer.value.trim().toLowerCase()) ||
        _dav.addresses.contains(
          'mailto:${organizer.param('EMAIL')?.toLowerCase()}',
        );
  }

  /// What was read of calendars that are only shown, or hold the tasks.
  final _held = <String, _Held>{};

  /// Reads a whole calendar once and then only what changed. iCloud can also be
  /// asked for a range, but leaves out repeating events there.
  @override
  Future<List<CalendarEvent>> events(
    DateTime from,
    DateTime to,
    Iterable<String> calendarIds,
  ) async {
    if (_colors.isEmpty) await calendars();
    final out = <CalendarEvent>[];
    for (final calendar in calendarIds) {
      final list = await _uri(calendar);
      final held = _held[calendar] ?? _Held();
      DavChanges changes;
      try {
        changes = await _dav.changes(list, _kind, held.token);
      } on RequestRefused {
        if (held.token == null) rethrow;
        held.token = null;
        changes = await _dav.changes(list, _kind, null);
      }
      if (held.token == null) {
        final all = {for (final uri in changes.changed.keys) _name(uri)};
        held.files.removeWhere((name, _) => !all.contains(name));
      }
      for (final file in await _dav.files(list, [
        for (final MapEntry(key: uri, value: etag) in changes.changed.entries)
          if (held.files[_name(uri)]?.$1 != etag) uri,
      ])) {
        held.files[_name(file.uri)] = (file.etag, EventFile.parse(file.data));
      }
      for (final uri in changes.gone) {
        held.files.remove(_name(uri));
      }
      held.token = changes.token;
      _held[calendar] = held;
      for (final MapEntry(key: name, value: (_, file)) in held.files.entries) {
        for (final o in file?.until(to) ?? const <Occurrence>[]) {
          final last = o.allDay ? addDays(o.end, 1) : o.end;
          if (last.isAfter(from) || !o.start.isBefore(from)) {
            out.add(_event(calendar, name, o));
          }
        }
      }
    }
    return out;
  }

  static const _pastYears = 10;

  /// The whole calendar the first time, then only what changed.
  @override
  Future<EventPull> pull(String calendar, String? cursor, DateTime now) async {
    if (_colors.isEmpty) await calendars();
    // Repeating events have no end, so the future has to be cut off. The
    // limit moves along when it comes closer than a year.
    final space = cursor?.indexOf(' ') ?? -1;
    final limit = space < 0
        ? null
        : DateTime.tryParse(cursor!.substring(0, space));
    final fresh = limit == null || limit.isBefore(addDays(now, 365));
    final to = fresh ? DateTime(now.year + 2, now.month, now.day) : limit;
    final first = DateTime(now.year - _pastYears);
    final list = await _uri(calendar);
    final DavChanges changes;
    try {
      changes = await _dav.changes(
        list,
        _kind,
        fresh ? null : cursor!.substring(space + 1),
      );
    } on RequestRefused {
      // iCloud forgot the token, so everything is read again.
      if (fresh) rethrow;
      return pull(calendar, null, now);
    }
    final events = <CalendarEvent>[];
    for (final (i, file) in (await _dav.files(
      list,
      changes.changed.keys,
    )).indexed) {
      // The screen gets its turn in between.
      if (i % 25 == 24) await Future<void>.delayed(Duration.zero);
      for (final o
          in EventFile.parse(file.data)?.until(to) ?? const <Occurrence>[]) {
        if (o.stamp == null || !o.start.isBefore(first)) {
          events.add(_event(calendar, _name(file.uri), o));
        }
      }
    }
    return (
      events: events,
      // Also the repeats that a changed event does not have any more.
      gone: {
        for (final uri in changes.changed.keys) _name(uri),
        for (final uri in changes.gone) _name(uri),
      },
      isFull: fresh,
      from: null,
      to: to,
      cursor: changes.token == null ? null : '${isoDate(to)} ${changes.token}',
    );
  }

  // --------------------------------------------------------------- writing

  static (String, String?) _address(CalendarEvent e) {
    final at = e.id.indexOf('#');
    return at < 0
        ? (e.id, null)
        : (e.id.substring(0, at), e.id.substring(at + 1));
  }

  Future<Uri> _fileUri(String calendar, String name) async =>
      (await _uri(calendar)).resolve(Uri.encodeComponent(name));

  @override
  Future<String> create(String calendarId, EventDraft draft) async {
    final event = EventFile.create(draft);
    final name = '${event.uid}.ics';
    await _dav.write(await _fileUri(calendarId, name), '${event.file}', const {
      'If-None-Match': '*',
    });
    return name;
  }

  /// Reads the event as it is now, changes it and writes it back. [change]
  /// returns false when there is nothing to change any more.
  Future<void> _edit(
    Uri uri,
    bool Function(EventFile file) change, {
    bool isRemoval = false,
  }) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final now = await _dav.read(uri);
      final file = now == null ? null : EventFile.parse(now.data);
      if (file == null || !change(file)) throw const EventGone();
      // A server refuses an event that never takes place.
      if (isRemoval && file.isEmpty) return _dav.delete(uri);
      final version = await _dav.write(uri, '${file.file}', {
        if (now!.etag.isNotEmpty) 'If-Match': now.etag,
      });
      if (version != null) return;
    }
    throw const IntegrationException(
      'This event is being changed elsewhere. Cadence tries again later.',
    );
  }

  @override
  Future<void> update(
    CalendarEvent event,
    EventDraft draft, {
    Set<String>? only,
  }) async {
    final (name, stamp) = _address(event);
    await _edit(
      await _fileUri(event.calendarId, name),
      (file) => file.write(draft, stamp: stamp, only: only),
    );
  }

  @override
  Future<void> delete(CalendarEvent event) async {
    final (name, stamp) = _address(event);
    final uri = await _fileUri(event.calendarId, name);
    if (stamp == null) return _dav.delete(uri);
    try {
      await _edit(uri, (file) => file.removeRepeat(stamp), isRemoval: true);
    } on EventGone {
      // Already deleted, which is what was asked for.
    }
  }
}

class _Held {
  String? token;
  final files = <String, (String, EventFile?)>{};
}
