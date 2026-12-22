import 'dart:ui';

import 'package:eventide/eventide.dart';

import '../core/models.dart';
import 'calendar_bridge.dart';

/// iOS calendars through EventKit: iCloud, plus any Google, Outlook or CalDAV
/// account added in the iOS Settings app.
class AppleCalendar implements CalendarBackend {
  const AppleCalendar();
  static const _api = Eventide();

  @override
  String get id => 'apple';

  @override
  Future<List<CalendarInfo>> calendars() async => [
    for (final c in await _api.retrieveCalendars(onlyWritableCalendars: false))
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
        final start = e.startDate.toLocal();
        final end = e.endDate.toLocal();
        final lastDay = dateOnly(end.subtract(const Duration(seconds: 1)));
        out.add(
          CalendarEvent(
            id: e.id,
            calendarId: id,
            title: e.title,
            start: e.isAllDay ? dateOnly(start) : start,
            // EventKit ends an all-day event at 23:59:59 or the next midnight.
            end: !e.isAllDay
                ? end
                : lastDay.isBefore(dateOnly(start))
                ? dateOnly(start)
                : lastDay,
            allDay: e.isAllDay,
            color: colors[id]!,
            notes: e.description ?? '',
            isRepeating: e.recurrenceRule != null,
            handle: e,
          ),
        );
      }
    }
    return out;
  }

  @override
  Future<String> createCalendar(String name) async =>
      (await _api.createCalendar(
        title: name,
        color: const Color(0xFF25262B),
      )).id;

  // The next midnight would stretch an all-day event over a second day.
  static DateTime _end(EventDraft d) => d.allDay
      ? DateTime(d.end.year, d.end.month, d.end.day, 23, 59, 59)
      : d.end;

  @override
  Future<String> create(String calendarId, EventDraft d) async =>
      (await _api.createEvent(
        calendarId: calendarId,
        title: d.title,
        startDate: d.start,
        endDate: _end(d),
        isAllDay: d.allDay,
        description: d.notes,
      )).id;

  @override
  Future<void> update(CalendarEvent event, EventDraft d) async {
    await _api.updateEvent(
      event.handle! as ETEvent,
      title: d.title,
      startDate: d.start,
      endDate: _end(d),
      isAllDay: d.allDay,
      description: d.notes,
    );
  }

  @override
  Future<void> delete(CalendarEvent event) =>
      _api.deleteEvent(eventId: event.id);
}
