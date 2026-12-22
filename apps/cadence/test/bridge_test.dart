import 'package:cadence/core/models.dart';
import 'package:cadence/data/storage.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeCalendar implements CalendarBackend {
  final stored = <String, CalendarEvent>{};
  var _next = 0;
  int? failAfter;
  int writes = 0;

  void _write() {
    if (failAfter != null && writes >= failAfter!) throw Exception('offline');
    writes++;
  }

  void put(
    String id,
    String title,
    DateTime start,
    DateTime end, {
    bool allDay = false,
    String notes = '',
    bool repeating = false,
  }) => stored[id] = CalendarEvent(
    id: id,
    calendarId: 'c',
    title: title,
    start: start,
    end: end,
    allDay: allDay,
    notes: notes,
    isRepeating: repeating,
  );

  void edit(String id, {String? title, DateTime? start, DateTime? end}) {
    final e = stored[id]!;
    put(
      id,
      title ?? e.title,
      start ?? e.start,
      end ?? e.end,
      allDay: e.allDay,
      notes: e.notes,
    );
  }

  @override
  String get id => 'fake';
  @override
  Future<List<CalendarInfo>> calendars() async => const [];
  @override
  Future<String> createCalendar(String name) async => 'c';
  @override
  Future<List<CalendarEvent>> events(
    DateTime from,
    DateTime to,
    Iterable<String> calendarIds,
  ) async => stored.values
      .where((e) => !e.start.isBefore(from) && e.start.isBefore(to))
      .toList();
  @override
  Future<String> create(String calendarId, EventDraft d) async {
    _write();
    final id = 'e${_next++}';
    put(id, d.title, d.start, d.end, allDay: d.allDay, notes: d.notes);
    return id;
  }

  @override
  Future<void> update(
    CalendarEvent event,
    EventDraft d, {
    Set<String>? only,
  }) async {
    _write();
    put(event.id, d.title, d.start, d.end, allDay: d.allDay, notes: d.notes);
  }

  @override
  Future<void> delete(CalendarEvent event) async {
    _write();
    stored.remove(event.id);
  }
}

void main() {
  final now = DateTime(2026, 3, 4, 10);
  late AppStore store;
  late FakeCalendar calendar;
  late CalendarBridge bridge;

  setUp(() {
    store =
        AppStore(
          storage: MemoryStorage(),
          clock: () => now,
          autoSync: false,
          saveDelay: Duration.zero,
        )..startDemo({
          'user': {'id': 'u', 'inbox_project_id': 'inbox'},
          'projects': {
            'inbox': {'id': 'inbox', 'inbox_project': true},
          },
        });
    calendar = FakeCalendar();
    bridge = CalendarBridge(store, calendar)..targetCalendar = 'c';
  });

  String add(String title, DateTime at, {int? minutes}) {
    final id = store.addTask(content: title);
    store.reschedule(id, at, withTime: true, minutes: minutes);
    return id;
  }

  test('mirrors scheduled tasks once', () async {
    add('Report', DateTime(2026, 3, 5, 9), minutes: 45);
    store.addTask(content: 'No date');
    expect((await bridge.run()).sent, 1);
    expect((await bridge.run()).isEmpty, isTrue);
    final event = calendar.stored.values.single;
    expect(event.title, 'Report');
    expect(event.end, DateTime(2026, 3, 5, 9, 45));
  });

  test('an edit in the calendar changes the task', () async {
    final id = add('Report', DateTime(2026, 3, 5, 9), minutes: 45);
    await bridge.run();
    await bridge.run();
    calendar.edit(
      'e0',
      title: 'Report v2',
      start: DateTime(2026, 3, 6, 14),
      end: DateTime(2026, 3, 6, 15),
    );
    expect((await bridge.run()).received, 1);
    final t = store.task(id)!;
    expect(t.title, 'Report v2');
    expect(t.due!.date, DateTime(2026, 3, 6, 14));
    expect(t.durationMinutes, 60);
    expect((await bridge.run()).isEmpty, isTrue);
  });

  test('the task wins when both sides changed', () async {
    final id = add('Report', DateTime(2026, 3, 5, 9), minutes: 30);
    await bridge.run();
    await bridge.run();
    calendar.edit('e0', title: 'From calendar');
    store.updateTask(id, {'content': 'From Todoist'});
    await bridge.run();
    expect(calendar.stored['e0']!.title, 'From Todoist');
    expect(store.task(id)!.title, 'From Todoist');
  });

  test('completing removes the event', () async {
    final id = add('Report', DateTime(2026, 3, 5, 9));
    await bridge.run();
    store.completeTask(id);
    expect((await bridge.run()).removed, 1);
    expect(calendar.stored, isEmpty);
  });

  test('a deleted event stays away until the task is rescheduled', () async {
    final id = add('Report', DateTime(2026, 3, 5, 9));
    await bridge.run();
    calendar.stored.clear();
    expect((await bridge.run()).isEmpty, isTrue);
    expect(store.task(id), isNotNull);
    store.reschedule(id, DateTime(2026, 3, 7, 9));
    expect((await bridge.run()).sent, 1);
  });

  test('a new event id after an iCloud sync does not create a copy', () async {
    final id = add('Report', DateTime(2026, 3, 5, 9));
    await bridge.run();
    final event = calendar.stored.remove('e0')!;
    calendar.put(
      'renamed',
      event.title,
      event.start,
      event.end,
      notes: event.notes,
    );
    await bridge.run();
    store.reschedule(id, DateTime(2026, 3, 5, 11), withTime: true);
    await bridge.run();
    expect(calendar.stored.keys, ['renamed']);
    expect(calendar.stored['renamed']!.start, DateTime(2026, 3, 5, 11));
  });

  test('links are recovered after a reinstall', () async {
    add('Report', DateTime(2026, 3, 5, 9));
    await bridge.run();
    bridge.targetCalendar = 'c';
    await bridge.run();
    expect(calendar.stored, hasLength(1));
  });

  test('a failure half way does not duplicate events', () async {
    for (var i = 0; i < 4; i++) {
      add('T$i', DateTime(2026, 3, 5, 9 + i));
    }
    calendar.failAfter = 2;
    await expectLater(bridge.run(), throwsException);
    calendar.failAfter = null;
    await bridge.run();
    expect(calendar.stored.values.map((e) => e.title).toList()..sort(), [
      'T0',
      'T1',
      'T2',
      'T3',
    ]);
  });

  test('typed events become tasks, repeating and old ones do not', () async {
    calendar
      ..put('a', 'Lunch', DateTime(2026, 3, 5, 12), DateTime(2026, 3, 5, 13))
      ..put(
        'b',
        'Standup',
        DateTime(2026, 3, 5, 9),
        DateTime(2026, 3, 5, 9, 15),
        repeating: true,
      )
      ..put('c', 'Past', DateTime(2026, 3, 1, 9), DateTime(2026, 3, 1, 10));
    expect((await bridge.run()).received, 1);
    expect(store.tasks.single.title, 'Lunch');
    expect(store.tasks.single.durationMinutes, 60);
    expect((await bridge.run()).isEmpty, isTrue);
    expect(calendar.stored, hasLength(3));
  });

  test('all-day tasks become all-day events', () async {
    final id = store.addTask(content: 'Holiday');
    store.reschedule(id, DateTime(2026, 3, 8), withTime: false);
    await bridge.run();
    final e = calendar.stored.values.single;
    expect(
      (e.allDay, isoDate(e.start), isoDate(e.end)),
      (true, '2026-03-08', '2026-03-08'),
    );
  });
}
