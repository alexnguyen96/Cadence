import '../core/models.dart';
import '../data/store.dart';
import 'integration_exception.dart';

class CalendarInfo {
  const CalendarInfo({
    required this.id,
    required this.name,
    required this.color,
    this.account = '',
    this.writable = true,
  });
  final String id;
  final String name;
  final int color;
  final String account;
  final bool writable;
}

class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.calendarId,
    required this.title,
    required this.start,
    required this.end,
    this.allDay = false,
    this.color = 0xFF9A9AA0,
    this.notes = '',
    this.place = '',
    this.isRepeating = false,
    this.writable = true,
    this.key,
    this.handle,
  });

  final String id;
  final String calendarId;
  final String title;

  /// Local time. For all-day events [end] is the last day, inclusive.
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final int color;
  final String notes;
  final String place;
  final bool isRepeating;
  final bool writable;

  /// Where the app keeps it, for events that were brought in.
  final String? key;

  EventDraft get draft =>
      (title: title, start: start, end: end, allDay: allDay, notes: notes);

  /// Every day it touches, at most a year. An event that ends at midnight
  /// does not touch the next day.
  Iterable<DateTime> get days sync* {
    var day = dateOnly(start);
    final last = allDay
        ? dateOnly(end)
        : dateOnly(end.subtract(const Duration(seconds: 1)));
    for (var i = 0; i < 366 && (i == 0 || !day.isAfter(last)); i++) {
      yield day;
      day = addDays(day, 1);
    }
  }

  /// The backend's own object, needed for updates.
  final Object? handle;
}

typedef EventDraft = ({
  String title,
  DateTime start,
  DateTime end,
  bool allDay,
  String notes,
});

/// A calendar Cadence can read from and write to.
abstract interface class CalendarBackend {
  String get id;
  Future<List<CalendarInfo>> calendars();
  Future<List<CalendarEvent>> events(
    DateTime from,
    DateTime to,
    Iterable<String> calendarIds,
  );
  Future<String> createCalendar(String name);
  Future<String> create(String calendarId, EventDraft draft);

  /// Writes `title`, `notes` and `time`, or only those named in [only].
  Future<void> update(
    CalendarEvent event,
    EventDraft draft, {
    Set<String>? only,
  });
  Future<void> delete(CalendarEvent event);
}

/// What changed in a calendar since the last time.
typedef EventPull = ({
  List<CalendarEvent> events,

  /// Ids of events that were deleted. One without the part behind its `#`
  /// means all repeats of that event that are not in [events].
  Set<String> gone,

  /// Whether [events] is everything between [from] and [to].
  bool isFull,
  DateTime? from,
  DateTime? to,

  /// Passed back next time.
  String? cursor,
});

/// A calendar whose events can be brought into the app.
abstract interface class ImportBackend implements CalendarBackend {
  Future<EventPull> pull(String calendar, String? cursor, DateTime now);
}

/// The event was deleted in the calendar meanwhile.
class EventGone implements Exception {
  const EventGone();
  @override
  String toString() => 'This is gone from the service';
}

class BridgeResult {
  const BridgeResult({this.sent = 0, this.received = 0, this.removed = 0});
  final int sent;
  final int received;
  final int removed;
  bool get isEmpty => sent + received + removed == 0;
}

/// Mirrors scheduled tasks into one dedicated calendar, both ways.
///
/// Each link remembers what both sides looked like after the last run, which
/// tells an edit in the calendar from an edit in Todoist. When both changed,
/// the task wins. Other calendars are never written to.
class CalendarBridge {
  CalendarBridge(this.store, this.backend);

  final AppStore store;
  final CalendarBackend backend;

  static const _past = 7;
  static const _future = 180;

  String get _module => 'bridge_${backend.id}';
  Json get _state => store.module(_module);
  String? get targetCalendar => _state['calendar'] as String?;
  set targetCalendar(String? id) =>
      store.saveModule(_module, {'calendar': id, 'links': <String, dynamic>{}});

  /// Whether only the time is written and not what the task is about.
  bool get _masked => store.setting<bool>('mask_calendar') == true;
  static const _mask = 'Busy';

  String _taskPrint(Task t, {bool orEmpty = false}) {
    if (t.due == null && orEmpty) return '';
    final due = t.due!;
    return [
      _masked ? '' : t.title,
      due.hasTime ? isoDateTime(due.date) : isoDate(due.date),
      if (due.hasTime) t.durationMinutes ?? 30,
    ].join('|');
  }

  static String _eventPrint(CalendarEvent e) => [
    e.title,
    e.allDay ? isoDate(e.start) : isoDateTime(e.start),
    if (!e.allDay) e.end.difference(e.start).inMinutes,
  ].join('|');

  EventDraft _draft(Task t) => (
    title: _masked ? _mask : t.title,
    start: t.due!.date,
    end: t.due!.hasTime ? t.end! : t.due!.day,
    allDay: !t.due!.hasTime,
    notes: [
      if (t.description.isNotEmpty && !_masked) t.description,
      'todoist://task?id=${t.id}',
    ].join('\n\n'),
  );

  static final _marker = RegExp(r'todoist://task\?id=([\w-]+)');

  Future<BridgeResult> run() async {
    final calendar = targetCalendar;
    if (calendar == null || store.shutCount > 0) return const BridgeResult();
    final generation = store.generation;
    void check() {
      if (store.generation != generation) throw const SyncStopped();
    }

    final from = addDays(store.today, -_past);
    final to = addDays(store.today, _future);
    final events = {
      for (final e in await backend.events(from, to, [calendar])) e.id: e,
    };
    final links = {
      for (final e in ((_state['links'] as Map?) ?? const {}).entries)
        store.resolve('${e.key}'): Map<String, dynamic>.from(e.value as Map),
    };
    check();
    var sent = 0;
    var received = 0;
    var removed = 0;

    // Every mirrored event names its task. That finds it again after a
    // reinstall, or when iCloud gives the event a new id.
    for (final event in events.values) {
      final marked = _marker.firstMatch(event.notes)?.group(1);
      if (marked == null) continue;
      final id = store.resolve(marked);
      final link = links[id];
      if (link == null) {
        if (store.task(id) != null) {
          links[id] = {
            'event': event.id,
            'task': _taskPrint(store.task(id)!, orEmpty: true),
            'remote': null,
          };
        }
      } else if (link['event'] != null && !events.containsKey(link['event'])) {
        link['event'] = event.id;
      }
    }

    // Ids can change while a request is under way.
    bool isLinked(String id) =>
        links.containsKey(id) || links.keys.any((k) => store.resolve(k) == id);

    bool eligible(Task? t) =>
        t != null &&
        t.due != null &&
        !t.due!.day.isBefore(from) &&
        t.due!.day.isBefore(to);

    void save() {
      if (store.generation != generation) return;
      store.saveModule(_module, {..._state, 'links': links});
    }

    try {
      for (final entry in links.entries.toList()) {
        check();
        final t = store.task(entry.key);
        final event = events[entry.value['event']];
        if (!eligible(t)) {
          if (event != null) {
            await backend.delete(event);
            removed++;
          }
          links.remove(entry.key);
          continue;
        }
        final print = _taskPrint(t!);
        if (event == null) {
          // Deleted in the calendar. Leave the task alone and do not bring the
          // event back until the task is rescheduled.
          entry.value['event'] = null;
          if (print != entry.value['task']) {
            entry.value
              ..['event'] = await backend.create(calendar, _draft(t))
              ..['task'] = print
              ..['remote'] = null;
            sent++;
          }
          continue;
        }
        final remote = _eventPrint(event);
        // The first look at a new event records how the calendar stores it.
        entry.value['remote'] ??= remote;
        if (print != entry.value['task']) {
          await backend.update(event, _draft(t));
          entry.value
            ..['task'] = print
            ..['remote'] = null;
          sent++;
        } else if (remote != entry.value['remote']) {
          if (!_masked &&
              event.title != t.title &&
              event.title.trim().isNotEmpty) {
            store.updateTask(t.id, {
              'content': t.isUncompletable ? '* ${event.title}' : event.title,
            });
          }
          store.reschedule(
            t.id,
            event.start,
            withTime: !event.allDay,
            minutes: event.allDay
                ? null
                : event.end.difference(event.start).inMinutes,
          );
          entry.value
            ..['task'] = _taskPrint(store.task(t.id)!)
            ..['remote'] = remote;
          received++;
        }
      }

      // Events typed into this calendar by hand become tasks.
      final linkedEvents = {for (final l in links.values) l['event']};
      for (final event in events.values) {
        if (linkedEvents.contains(event.id) ||
            event.isRepeating ||
            event.title.trim().isEmpty ||
            _marker.hasMatch(event.notes) ||
            event.end.isBefore(store.today)) {
          continue;
        }
        final id = store.addTask(content: event.title.trim());
        store.reschedule(
          id,
          event.start,
          withTime: !event.allDay,
          minutes: event.allDay
              ? null
              : event.end.difference(event.start).inMinutes,
        );
        final task = store.task(id)!;
        links[task.id] = {
          'event': event.id,
          'task': _taskPrint(task),
          'remote': null,
        };
        await backend.update(event, _draft(task));
        received++;
      }

      for (final t in store.tasks.toList()) {
        check();
        if (!eligible(t) || isLinked(t.id)) continue;
        links[t.id] = {
          'event': await backend.create(calendar, _draft(t)),
          'task': _taskPrint(t),
          'remote': null,
        };
        sent++;
      }
    } finally {
      // Links made before a failure must be kept, or events would double.
      save();
    }
    return BridgeResult(sent: sent, received: received, removed: removed);
  }

  /// Stops mirroring. Events already in the calendar stay there.
  void disconnect() => store.saveModule(_module, <String, dynamic>{});
}
