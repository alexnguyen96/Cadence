import '../core/models.dart';
import '../data/store.dart';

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
    this.isRepeating = false,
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
  final bool isRepeating;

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
  Future<void> update(CalendarEvent event, EventDraft draft);
  Future<void> delete(CalendarEvent event);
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

  static String _taskPrint(Task t, {bool orEmpty = false}) {
    if (t.due == null && orEmpty) return '';
    final due = t.due!;
    return [
      t.title,
      due.hasTime ? isoDateTime(due.date) : isoDate(due.date),
      if (due.hasTime) t.durationMinutes ?? 30,
    ].join('|');
  }

  static String _eventPrint(CalendarEvent e) => [
    e.title,
    e.allDay ? isoDate(e.start) : isoDateTime(e.start),
    if (!e.allDay) e.end.difference(e.start).inMinutes,
  ].join('|');

  static EventDraft _draft(Task t) => (
    title: t.title,
    start: t.due!.date,
    end: t.due!.hasTime ? t.end! : t.due!.day,
    allDay: !t.due!.hasTime,
    notes: [
      if (t.description.isNotEmpty) t.description,
      'todoist://task?id=${t.id}',
    ].join('\n\n'),
  );

  static final _marker = RegExp(r'todoist://task\?id=([\w-]+)');

  Future<BridgeResult> run() async {
    final calendar = targetCalendar;
    if (calendar == null) return const BridgeResult();
    final from = addDays(store.today, -_past);
    final to = addDays(store.today, _future);
    final events = {
      for (final e in await backend.events(from, to, [calendar])) e.id: e,
    };
    final links = {
      for (final e in ((_state['links'] as Map?) ?? const {}).entries)
        store.resolve('${e.key}'): Map<String, dynamic>.from(e.value as Map),
    };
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

    void save() => store.saveModule(_module, {..._state, 'links': links});

    try {
      for (final entry in links.entries.toList()) {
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
          if (event.title != t.title && event.title.trim().isNotEmpty) {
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
