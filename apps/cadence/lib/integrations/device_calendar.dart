import 'dart:ui';

import 'package:eventide/eventide.dart';

import '../core/device.dart';
import '../core/models.dart';
import 'calendar_bridge.dart';

/// The system's calendars. On iOS through EventKit: iCloud, plus any Google,
/// Outlook or CalDAV account added in the Settings app. On Android through its
/// calendar storage, which Google, Outlook or DAVx5 keep in sync.
class DeviceCalendar implements ImportBackend {
  const DeviceCalendar({this.id = 'apple', this.account});
  static const _api = Eventide();

  @override
  final String id;

  /// Limits it to one account, such as the phone's Google account.
  final String? account;

  /// The accounts the system knows, by name.
  static Future<List<String>> accounts() async => {
    for (final c in await _api.retrieveCalendars(onlyWritableCalendars: false))
      c.account.name,
  }.toList();

  @override
  Future<List<CalendarInfo>> calendars() async => [
    for (final c in await _api.retrieveCalendars(onlyWritableCalendars: false))
      if (account == null || c.account.name == account)
        CalendarInfo(
          id: c.id,
          name: c.title,
          color: c.color.toARGB32(),
          account: c.account.name,
          writable: c.isWritable,
        ),
  ];

  @override
  Future<List<CalendarEvent>> events(
    DateTime from,
    DateTime to,
    Iterable<String> calendarIds,
  ) async {
    final colors = {
      for (final c in await _api.retrieveCalendars(
        onlyWritableCalendars: false,
      ))
        c.id: c.color.toARGB32(),
    };
    final out = <CalendarEvent>[];
    for (final id in calendarIds) {
      if (!colors.containsKey(id)) continue;
      for (final e in await _api.retrieveEvents(
        calendarId: id,
        startDate: from,
        endDate: to,
      )) {
        final start = e.isAllDay ? dayOf(e.startDate) : e.startDate.toLocal();
        final end = e.isAllDay
            ? dayOf(e.endDate.subtract(const Duration(seconds: 1)))
            : e.endDate.toLocal();
        out.add(
          CalendarEvent(
            // Every occurrence of a repeating event has the same id.
            id: e.originalInstanceDate == null
                ? e.id
                : '${e.id}@${e.originalInstanceDate!.millisecondsSinceEpoch}',
            calendarId: id,
            title: e.title,
            start: start,
            // All-day events end at 23:59:59 or the next midnight.
            end: end.isBefore(start) ? start : end,
            allDay: e.isAllDay,
            color: colors[id]!,
            notes: e.description ?? '',
            place: e.location ?? '',
            isRepeating:
                e.recurrenceRule != null || e.originalInstanceDate != null,
            handle: e,
          ),
        );
      }
    }
    return out;
  }

  /// The day an all-day event falls on. Android keeps it as midnight in UTC,
  /// which is another day in half of the world.
  static DateTime dayOf(DateTime time) {
    final t = Device.isAndroid ? time.toUtc() : time.toLocal();
    return DateTime(t.year, t.month, t.day);
  }

  static const _pastYears = 10;

  /// Everything once a day, and only the weeks around today in between.
  @override
  Future<EventPull> pull(String calendar, String? cursor, DateTime now) async {
    final today = isoDate(now);
    if (cursor == today) {
      final from = addDays(dateOnly(now), -30);
      final to = addDays(dateOnly(now), 120);
      return (
        events: await _started(from, to, calendar),
        gone: const <String>{},
        isFull: true,
        from: from,
        to: to,
        cursor: today,
      );
    }
    // EventKit cuts a request off after four years.
    final first = DateTime(now.year - _pastYears);
    final out = <CalendarEvent>[];
    var from = first;
    final end = DateTime(now.year + 2, now.month, now.day);
    while (from.isBefore(end)) {
      var to = DateTime(from.year + 3);
      if (to.isAfter(end)) to = end;
      out.addAll(await _started(from, to, calendar));
      from = to;
    }
    return (
      events: out,
      gone: const <String>{},
      isFull: true,
      from: first,
      to: end,
      cursor: today,
    );
  }

  /// Events that begin in the range, so neighbouring ranges do not overlap.
  Future<List<CalendarEvent>> _started(
    DateTime from,
    DateTime to,
    String calendar,
  ) async => [
    for (final e in await events(from, to, [calendar]))
      if (!e.start.isBefore(from) && e.start.isBefore(to)) e,
  ];

  @override
  Future<String> createCalendar(String name) async {
    ETAccount? home;
    if (account != null) {
      for (final a in await _api.retrieveAccounts()) {
        if (a.name == account) home = a;
      }
    }
    return (await _api.createCalendar(
      title: name,
      color: const Color(0xFF25262B),
      account: home,
    )).id;
  }

  static DateTime startOf(EventDraft d) => d.allDay && Device.isAndroid
      ? DateTime.utc(d.start.year, d.start.month, d.start.day)
      : d.start;

  /// On iOS the next midnight would stretch an all-day event over a second day.
  /// Android asks for exactly that midnight.
  static DateTime endOf(EventDraft d) => !d.allDay
      ? d.end
      : Device.isAndroid
      ? DateTime.utc(d.end.year, d.end.month, d.end.day + 1)
      : DateTime(d.end.year, d.end.month, d.end.day, 23, 59, 59);

  @override
  Future<String> create(String calendarId, EventDraft d) async =>
      (await _api.createEvent(
        calendarId: calendarId,
        title: d.title,
        startDate: startOf(d),
        endDate: endOf(d),
        isAllDay: d.allDay,
        description: d.notes,
      )).id;

  /// The event's own id, and which occurrence of it is meant.
  static (String, DateTime?) _address(CalendarEvent e) {
    final at = e.id.lastIndexOf('@');
    final time = at < 0 ? null : int.tryParse(e.id.substring(at + 1));
    return time == null
        ? (e.id, null)
        : (e.id.substring(0, at), DateTime.fromMillisecondsSinceEpoch(time));
  }

  @override
  Future<void> update(
    CalendarEvent event,
    EventDraft d, {
    Set<String>? only,
  }) async {
    bool has(String field) => only == null || only.contains(field);
    var handle = event.handle as ETEvent?;
    if (handle == null) {
      // Kept in the app without the system's object, which has details the
      // app does not store. The day may have changed, so look around it.
      final (id, _) = _address(event);
      for (final e in await _api.retrieveEvents(
        calendarId: event.calendarId,
        startDate: DateTime(event.start.year - 1, event.start.month),
        endDate: DateTime(event.start.year + 2, event.start.month),
      )) {
        if (e.id == id) handle = e;
      }
      if (handle == null) throw const EventGone();
    }
    final (_, occurrence) = _address(event);
    await _api.updateEvent(
      handle,
      title: has('title') ? d.title : null,
      startDate: has('time')
          ? startOf(d)
          : occurrence == null
          ? null
          : event.start,
      endDate: has('time') || occurrence != null ? endOf(d) : null,
      isAllDay: has('time') ? d.allDay : null,
      description: has('notes') ? d.notes : null,
      originalInstanceDate: occurrence,
    );
  }

  @override
  Future<void> delete(CalendarEvent event) async {
    final (id, occurrence) = _address(event);
    try {
      await _api.deleteEvent(eventId: id, originalInstanceDate: occurrence);
    } on ETNotFoundException {
      throw const EventGone();
    }
  }
}
