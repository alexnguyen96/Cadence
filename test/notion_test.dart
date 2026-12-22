import 'package:cadence/core/models.dart';
import 'package:cadence/core/vault.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/event_store.dart';
import 'package:cadence/integrations/integration_exception.dart';
import 'package:cadence/integrations/notion.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_notion.dart';

void main() {
  final now = DateTime(2026, 3, 4, 10);
  late AppStore store;
  late EventStore events;
  late FakeNotion notion;
  late NotionBridge bridge;
  setUp(() async {
    store = AppStore(
      storage: MemoryStorage(),
      clock: () => now,
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await store.load();
    store.startLocal();
    events = EventStore(MemoryStorage(), saveDelay: Duration.zero);
    notion = FakeNotion();
    bridge = NotionBridge(
      store,
      NotionApi('t', client: notion.client, pause: Duration.zero),
      events: events,
    );
    await bridge.connect(const NotionSource('ds', 'Tasks'));
  });

  test('adds missing columns and refuses a wrong type', () async {
    expect(
      notion.columns.keys,
      containsAll(['Name', 'Due', 'Priority', 'Done', 'Todoist ID']),
    );
    notion.columns['Due'] = {'type': 'number'};
    await expectLater(
      bridge.connect(const NotionSource('ds', 'Tasks')),
      throwsA(isA<IntegrationException>()),
    );
  });

  test('sends tasks once and brings edits back', () async {
    final id = store.addTask(content: 'Report', priority: 2);
    store.reschedule(id, DateTime(2026, 3, 5, 9), withTime: true, minutes: 30);
    expect((await bridge.run()).sent, 1);
    expect(await bridge.run(), (sent: 0, received: 0));

    notion.prop('page0', 'Name')['title'] = [
      {'plain_text': 'Report v2'},
    ];
    notion.prop('page0', 'Priority')['select'] = {'name': 'P1'};
    expect((await bridge.run()).received, 1);
    expect(store.task(id)!.title, 'Report v2');
    expect(store.task(id)!.priority, 1);
    expect(store.task(id)!.due!.date, DateTime(2026, 3, 5, 9));
    expect(await bridge.run(), (sent: 0, received: 0));
  });

  test('done works both ways', () async {
    final a = store.addTask(content: 'A');
    final b = store.addTask(content: 'B');
    await bridge.run();
    final pageOf = {
      for (final p in notion.pages.keys)
        ((notion.prop(p, 'Name')['title'] as List).first as Map)['plain_text']:
            p,
    };
    notion.prop(pageOf['A']!, 'Done')['checkbox'] = true;
    store.completeTask(b);
    await bridge.run();
    expect(store.task(a), isNull);
    expect(notion.prop(pageOf['B']!, 'Done')['checkbox'], isTrue);
  });

  test('a new row becomes one task', () async {
    notion.pages['mine'] = {
      'id': 'mine',
      'properties': {
        'Name': {
          'title': [
            {'plain_text': 'From Notion'},
          ],
        },
        'Due': {
          'date': {'start': '2026-03-09'},
        },
      },
    };
    expect((await bridge.run()).received, 1);
    expect(store.tasks.single.due!.date, DateTime(2026, 3, 9));
    await bridge.run();
    expect(store.tasks, hasLength(1));
    expect(notion.pages, hasLength(1));
  });

  test('a removed row is not made again', () async {
    final id = store.addTask(content: 'A');
    await bridge.run();
    notion.pages.clear();
    store.updateTask(id, {'content': 'B'});
    await bridge.run();
    await bridge.run();
    expect(notion.pages, isEmpty);
    expect(store.task(id)!.title, 'B');
  });

  group('locked', () {
    setUp(() {
      store
        ..vault = Vault.create()
        ..setSetting('lock_notion', true);
    });

    test('Notion cannot read titles, projects or labels', () async {
      final project = store.addProject(name: 'Divorce');
      store.addTask(
        content: 'Call Miriam',
        projectId: project,
        labels: ['lawyer'],
        priority: 1,
      );
      await bridge.run();
      final all = '${notion.pages}';
      for (final secret in ['Divorce', 'Miriam', 'lawyer']) {
        expect(all, isNot(contains(secret)), reason: secret);
      }
      final page = notion.pages.keys.single;
      expect(notion.prop(page, 'Priority')['select'], {'name': 'P1'});
      expect(await bridge.run(), (sent: 0, received: 0));
      expect(store.tasks.single.labels, ['lawyer']);
    });

    test('dates and Done still work from there', () async {
      final id = store.addTask(content: 'Secret');
      await bridge.run();
      final page = notion.pages.keys.single;
      notion.prop(page, 'Due')['date'] = {'start': '2026-03-09'};
      await bridge.run();
      expect(store.task(id)!.due!.day, DateTime(2026, 3, 9));
      expect(store.task(id)!.title, 'Secret');
      notion.prop(page, 'Done')['checkbox'] = true;
      await bridge.run();
      expect(store.tasks, isEmpty);
    });

    test('a title typed there is taken over and locked', () async {
      final id = store.addTask(content: 'Secret');
      await bridge.run();
      final page = notion.pages.keys.single;
      notion.prop(page, 'Name')['title'] = [
        {'plain_text': 'Typed in Notion'},
      ];
      await bridge.run();
      expect(store.task(id)!.title, 'Typed in Notion');
      await bridge.run();
      expect(Vault.isSealed(notion.title(page)), isTrue);
      expect(await bridge.run(), (sent: 0, received: 0));
    });

    test('switching it off or on rewrites every row', () async {
      store.addTask(content: 'Secret');
      await bridge.run();
      store.setSetting('lock_notion', false);
      await bridge.run();
      expect(notion.named('Secret'), isNotNull);
      store.setSetting('lock_notion', true);
      await bridge.run();
      expect('${notion.pages}', isNot(contains('Secret')));
    });

    test('without the key nothing is touched', () async {
      final id = store.addTask(content: 'Secret');
      await bridge.run();
      final page = notion.pages.keys.single;
      final before = notion.title(page);
      store.vault = null;
      notion.recent.add(page);
      await bridge.run();
      expect(store.task(id)!.title, 'Secret');
      // Without a key the lock is off, so the row becomes readable again.
      expect(notion.title(page), isNot(before));
    });
  });

  group('events', () {
    const calendar = CalendarInfo(id: 'me', name: 'Mine', color: 1);
    CalendarEvent event(
      String id,
      String title,
      DateTime start, {
      bool repeating = false,
      int hours = 1,
    }) => CalendarEvent(
      id: id,
      calendarId: 'me',
      title: title,
      start: start,
      end: start.add(Duration(hours: hours)),
      isRepeating: repeating,
    );
    void bring(List<CalendarEvent> list, {Set<String> gone = const {}}) =>
        events.merge('google', calendar, (
          events: list,
          gone: gone,
          isFull: false,
          from: null,
          to: null,
          cursor: null,
        ));

    test('get rows and sync both ways', () async {
      bring([event('a', 'Dentist', DateTime(2026, 3, 5, 9))]);
      store.addTask(content: 'Report');
      await bridge.run();
      final page = notion.named('Dentist');
      expect(notion.prop(page, 'Kind')['select'], {'name': 'Event'});
      expect(notion.prop(notion.named('Report'), 'Kind')['select'], {
        'name': 'Task',
      });
      expect(await bridge.run(), (sent: 0, received: 0));
      expect(store.tasks, hasLength(1));

      final to = DateTime(2026, 3, 6, 14);
      notion.prop(page, 'Due')['date'] = {
        'start': to.toUtc().toIso8601String(),
        'end': to.add(const Duration(hours: 2)).toUtc().toIso8601String(),
      };
      await bridge.run();
      expect(events.all.single.start, to);
      expect(events.all.single.end, to.add(const Duration(hours: 2)));
      // The calendar still has to hear about it.
      expect(events.waiting('google', 'me').single.changed, {'time'});

      events.edit(events.all.single.key!, (
        title: 'Dentist, upper left',
        start: to,
        end: to.add(const Duration(hours: 2)),
        allDay: false,
        notes: '',
      ));
      await bridge.run();
      expect(notion.title(page), 'Dentist, upper left');
    });

    test('deleted events lose their row, deleted data does not', () async {
      bring([
        event('a', 'One', DateTime(2026, 3, 5, 9)),
        event('b', 'Two', DateTime(2020, 3, 5, 9)),
      ]);
      await bridge.run();
      expect(notion.pages, hasLength(2));
      bring(const [], gone: {'a'});
      await bridge.run();
      expect(notion.pages.keys.map(notion.title), ['Two']);

      NotionBridge.forgetEvents(store, events.erase('google'));
      await bridge.run();
      expect(notion.pages.keys.map(notion.title), ['Two']);
      expect(store.tasks, isEmpty);
    });

    test('a repeating event only gets rows for the coming weeks', () async {
      bring([
        for (var i = 0; i < 40; i++)
          event(
            's$i',
            'Standup',
            addDays(DateTime(2026, 1, 1, 9), i * 7),
            repeating: true,
          ),
      ]);
      await bridge.run();
      expect(notion.pages.length, inInclusiveRange(10, 15));
    });

    test('locked like everything else', () async {
      store
        ..vault = Vault.create()
        ..setSetting('lock_notion', true);
      bring([event('a', 'Dentist', DateTime(2026, 3, 5, 9))]);
      await bridge.run();
      expect('${notion.pages}', isNot(contains('Dentist')));
      expect('${notion.pages}', isNot(contains('Mine')));
      expect(await bridge.run(), (sent: 0, received: 0));
    });
  });
}
