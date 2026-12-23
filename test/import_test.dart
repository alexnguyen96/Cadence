import 'package:cadence/core/models.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/calendar_hub.dart';
import 'package:cadence/integrations/event_store.dart';
import 'package:cadence/integrations/notion.dart';
import 'package:cadence/services/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_google.dart';
import 'support/fake_notion.dart';

void main() {
  const client = '1-a.apps.googleusercontent.com';
  final now = DateTime(2026, 12, 22, 9);
  late FakeGoogle google;
  late AppStore store;
  late EventStore events;
  late MemoryStorage storage;
  late CalendarHub hub;

  setUp(() async {
    google = FakeGoogle()
      ..putEvent('trip', 'Trip', '2024-05-01', '2024-05-04')
      ..putEvent('call', 'Call', '2026-12-22T10:00:00', '2026-12-22T10:30:00');
    storage = MemoryStorage();
    store = AppStore(
      storage: storage,
      clock: () => now,
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await store.load();
    store.startLocal();
    events = EventStore(storage, saveDelay: Duration.zero);
    hub = CalendarHub(
      store,
      MemorySecrets(),
      events: events,
      openAuth: google.allow,
      client: google.client,
    );
  });

  CalendarEvent named(String title) =>
      events.all.firstWhere((e) => e.title == title);
  void edit(String title, {String? to, DateTime? start}) {
    final e = named(title);
    final at = start ?? e.start;
    events.edit(e.key!, (
      title: to ?? e.title,
      start: at,
      end: at.add(e.end.difference(e.start)),
      allDay: e.allDay,
      notes: e.notes,
    ));
  }

  test('signing in brings in every event, old ones included', () async {
    google.putTask('t', 'Pay rent', due: '2027-01-02');
    await hub.connectGoogle(client);
    expect(hub.errorOf('google'), isNull);
    expect(events.all.map((e) => e.title).toSet(), {'Trip', 'Call'});
    expect(hub.eventsOn(DateTime(2024, 5, 3)).single.title, 'Trip');
    expect(hub.eventsOn(DateTime(2024, 5, 4)), isEmpty);

    // Google Tasks become tasks, in a project named after their list.
    final rent = store.tasks.single;
    expect(rent.title, 'Pay rent');
    expect(rent.due!.day, DateTime(2027, 1, 2));
    expect(store.project(rent.projectId)!.name, 'My Tasks');

    // Only changes are read after that, and events are kept across launches.
    await hub.sync();
    expect(google.fullReads, 1);
    await events.save();
    final again = EventStore(storage);
    await again.load();
    expect(again.all, hasLength(2));
  });

  test('changes travel both ways while connected', () async {
    await hub.connectGoogle(client);
    google.putEvent(
      'call',
      'Call Sam',
      '2026-12-22T11:00:00',
      '2026-12-22T11:30:00',
    );
    google.cancelEvent('trip');
    google.putEvent('new', 'New', '2026-12-24', '2026-12-25');
    await hub.sync();
    expect(events.all.map((e) => e.title).toSet(), {'Call Sam', 'New'});
    expect(named('Call Sam').start, DateTime(2026, 12, 22, 11));

    edit('Call Sam', to: 'Call Alex');
    await hub.sync();
    expect(google.events['me']!['call']!['summary'], 'Call Alex');
    final patch = google.requests.lastWhere((r) => r.method == 'PATCH');
    // Only what changed is written, so nothing else can be lost.
    expect(patch.body, '{"summary":"Call Alex"}');

    events.remove(named('New').key!);
    expect(events.all.map((e) => e.title), ['Call Alex']);
    await hub.sync();
    expect(google.alive().map((e) => e['summary']), ['Call Alex']);
  });

  test('one way: the calendar never hears about changes made here', () async {
    await hub.connectGoogle(client);
    // Still waiting when the switch is flipped.
    events.remove(named('Trip').key!);
    hub.setOneWay('google', true);
    google.putEvent('gym', 'Gym', '2026-12-23', '2026-12-24');
    await hub.sync();
    events.remove(named('Gym').key!);
    edit('Call', to: 'Call Alex');
    final before = google.requests.length;
    await hub.sync();
    expect(events.all.map((e) => e.title), ['Call Alex']);
    expect(hub.dataOf('google').events, 1);

    // The calendar goes on, and only what was edited here stays.
    google
      ..putEvent('call', 'Call', '2026-12-22T15:00:00', '2026-12-22T16:00:00')
      ..putEvent('gym', 'Gym, late', '2026-12-23', '2026-12-24')
      ..forgetsTokens = true;
    await hub.sync();
    expect(named('Call Alex').start, DateTime(2026, 12, 22, 15));
    expect(events.all, hasLength(1));

    // Going back to both ways does not send what was done before, also after
    // a restart.
    await events.save();
    hub.setOneWay('google', false);
    await hub.sync();
    expect(
      google.requests.skip(before).where((r) => r.method != 'GET'),
      isEmpty,
    );
    expect(google.alive(), hasLength(3));
    expect(events.hiddenCount('google'), 2);
    events.bringBack('google');
    expect(events.all.map((e) => e.title).toSet(), {
      'Call Alex',
      'Gym, late',
      'Trip',
    });
    events.remove(named('Trip').key!);
    await hub.sync();
    expect(google.alive(), hasLength(2));
  });

  test('one way: deleted in the calendar is deleted here', () async {
    await hub.connectGoogle(client);
    hub.setOneWay('google', true);
    events.remove(named('Trip').key!);
    google
      ..cancelEvent('trip')
      ..cancelEvent('call');
    await hub.sync();
    expect(events.all, isEmpty);
    expect(events.hiddenCount('google'), 0);
  });

  test('one way: a new event stays in the app', () async {
    await hub.connectGoogle(client);
    hub.setOneWay('google', true);
    final key = await hub.addEvent((
      title: 'Dinner',
      start: DateTime(2026, 12, 23, 18),
      end: DateTime(2026, 12, 23, 19),
      allDay: false,
      notes: '',
    ));
    google.forgetsTokens = true;
    await hub.sync();
    expect(google.alive(), hasLength(2));
    // Editing it later, both ways, does not lose it either.
    hub.setOneWay('google', false);
    edit('Dinner', to: 'Supper');
    await hub.sync();
    expect(events.event(key)!.title, 'Supper');
    await hub.setShown('google', 'me', false);
    expect(events.all.single.title, 'Supper');
    await hub.deleteData('google');
    expect(events.all, isEmpty);
  });

  test('tasks with a date appear in Google, and only once here', () async {
    await hub.connectGoogle(client);
    final id = store.addTask(content: 'Report');
    store.reschedule(id, DateTime(2026, 12, 23, 9), withTime: true);
    await hub.sync();
    expect(google.alive('new').single['summary'], 'Report');
    await hub.sync();
    expect(hub.eventsOn(DateTime(2026, 12, 23)), isEmpty);
    expect(store.tasks, hasLength(1));
  });

  test('disconnecting keeps everything, deleting is up to the user', () async {
    google.putTask('t', 'Pay rent');
    await hub.connectGoogle(client);
    await hub.disconnect('google');
    expect(events.all, hasLength(2));
    expect(store.tasks, hasLength(1));
    expect(hub.eventsOn(DateTime(2026, 12, 22)).single.title, 'Call');
    expect(google.requests.last.url.path, '/revoke');
    expect(hub.dataOf('google'), (events: 2, tasks: 1));

    // Still editable, and Google does not notice.
    edit('Call', to: 'Call later');
    final sent = google.requests.length;
    await hub.sync();
    expect(google.requests, hasLength(sent));

    // Connected again, the edit goes out and nothing doubles.
    await hub.connectGoogle(client);
    expect(google.events['me']!['call']!['summary'], 'Call later');
    expect(events.all, hasLength(2));
    expect(store.tasks, hasLength(1));

    final keys = await hub.deleteData('google');
    expect(keys, hasLength(2));
    expect(events.all, isEmpty);
    expect(store.tasks, isEmpty);
    expect(store.projects.map((p) => p.name), ['Inbox']);
    expect(hub.isConnected('google'), isFalse);
    // Google still has all of it.
    await hub.sync();
    expect(google.alive(), hasLength(2));
    expect(google.tasks['t']!['title'], 'Pay rent');
  });

  test('an edit Google refuses is undone and explained', () async {
    await hub.connectGoogle(client);
    google.refusesEdits = true;
    edit('Call', to: 'Mine now');
    await hub.sync();
    expect(hub.errorOf('google'), contains('not allowed'));
    expect(events.all.map((e) => e.title), contains('Call'));
    google.refusesEdits = false;
    await hub.sync();
    expect(hub.errorOf('google'), isNull);
  });

  test('a forgotten sync token reads everything again', () async {
    await hub.connectGoogle(client);
    google
      ..forgetsTokens = true
      ..cancelEvent('trip');
    await hub.sync();
    expect(google.fullReads, 2);
    expect(events.all.map((e) => e.title), ['Call']);
  });

  test('leaving out one calendar removes only its events', () async {
    google
      ..calendars['work'] = 'Work'
      ..events['work'] = {}
      ..putEvent('m', 'Meeting', '2026-12-22', '2026-12-23', calendar: 'work');
    await hub.connectGoogle(client);
    expect(events.all, hasLength(3));
    await hub.setShown('google', 'work', false);
    expect(events.all.map((e) => e.title).toSet(), {'Trip', 'Call'});
    expect(google.alive('work'), hasLength(1));
    await hub.setShown('google', 'work', true);
    expect(events.all, hasLength(3));
  });

  test('without the tasks permission the calendar still works', () async {
    google.allowsTasks = false;
    await hub.connectGoogle(client);
    expect(hub.errorOf('google'), isNull);
    expect(hub.tasksNote, contains('sign in again'));
    expect(events.all, hasLength(2));
  });

  test('a new event goes to the named calendar, or the chosen one', () async {
    google.calendars['work'] = 'Work';
    google.events['work'] = {};
    await hub.connectGoogle(client);
    expect(hub.onlyShown, isEmpty);
    expect(hub.homes.map((h) => h.calendar.name), ['Mine', 'Work']);
    Future<void> add(String title, [String name = '']) => hub.addEvent((
      title: title,
      start: DateTime(2026, 12, 23, 18),
      end: DateTime(2026, 12, 23, 19),
      allDay: false,
      notes: '',
    ), name: name);

    await add('Dinner');
    await add('Standup', 'work');
    hub.setHome(hub.homes.last);
    await add('Review');
    expect(google.alive().map((e) => e['summary']), contains('Dinner'));
    expect(google.alive('work').map((e) => e['summary']), [
      'Standup',
      'Review',
    ]);
    // The calendar reports them back, and they stay one event each.
    await hub.sync();
    expect(events.all, hasLength(5));
    expect(events.calendarName(named('Review').key!), 'Work');
  });

  test(
    'calendars that are only shown come along when Notion wants events',
    () async {
      await hub.connectGoogle(client);
      await hub.setImport('google', false);
      expect(events.all, isEmpty);
      expect(hub.onlyShown, ['google']);
      expect(hub.home, isNull);
      final notion = NotionLink(store, MemorySecrets(), events, hub);
      await notion.setSyncsEvents(true);
      expect(events.all, hasLength(2));
      expect(hub.onlyShown, isEmpty);
    },
  );

  test('a Notion connection made during a run starts over', () async {
    final fake = FakeNotion();
    final notion = NotionLink(
      store,
      MemorySecrets(),
      events,
      hub,
      open: (token) =>
          NotionApi(token, client: fake.client, pause: Duration.zero),
    );
    for (var i = 0; i < 20; i++) {
      store.addTask(content: 'Task $i');
    }
    Future<void> settled() async {
      while (notion.isBusy) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    await notion.connect('t');
    await notion.choose(const NotionSource('ds', 'Tasks'));
    while (fake.pages.length < 5) {
      await Future<void>.delayed(Duration.zero);
    }
    await notion.disconnect();
    await notion.connect('t');
    await notion.choose(const NotionSource('ds', 'Tasks'));
    await settled();
    expect(notion.error, isNull);
    expect(fake.pages, hasLength(20));
    expect(store.tasks, hasLength(20));

    // An error is gone as soon as the next run is under way.
    fake.cuts = 100;
    await notion.sync();
    expect(notion.error, 'No connection');
    fake.cuts = 0;
    final run = notion.sync();
    expect(notion.error, isNull);
    await run;
    expect(notion.error, isNull);
  });

  test('a dead connection is replaced without an error', () async {
    await hub.connectGoogle(client);
    google.cuts = 1;
    await hub.sync();
    expect(hub.errorOf('google'), isNull);
    expect(google.cuts, 0);
  });

  test('hidden titles never reach the calendar', () async {
    store.setSetting('mask_calendar', true);
    await hub.connectGoogle(client);
    final id = store.addTask(content: 'Doctor', description: 'results');
    store.reschedule(id, DateTime(2026, 12, 23, 9), withTime: true);
    await hub.sync();
    await hub.sync();
    final event = google.alive('new').single;
    expect(event['summary'], 'Busy');
    expect('$event', isNot(contains('results')));
    expect(store.task(id)!.title, 'Doctor');
    store.setSetting('mask_calendar', false);
    await hub.sync();
    expect(google.alive('new').single['summary'], 'Doctor');
  });

  test('signing out while events are read stores nothing new', () async {
    await hub.connectGoogle(client);
    final running = hub.sync();
    await store.signOut();
    events.clear();
    await running;
    expect(events.all, isEmpty);
    expect(store.module('import_google'), isEmpty);
  });

  test('days of an event', () {
    CalendarEvent at(DateTime a, DateTime b, {bool allDay = false}) =>
        CalendarEvent(
          id: 'x',
          calendarId: 'c',
          title: 't',
          start: a,
          end: b,
          allDay: allDay,
        );
    expect(
      at(DateTime(2026, 3, 1, 22), DateTime(2026, 3, 2)).days.map(isoDate),
      ['2026-03-01'],
    );
    expect(
      at(DateTime(2026, 3, 1), DateTime(2026, 3, 3), allDay: true).days,
      hasLength(3),
    );
  });
}
