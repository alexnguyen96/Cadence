import 'package:cadence/core/models.dart';
import 'package:cadence/core/vault.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/data/todoist_api.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/event_store.dart';
import 'package:cadence/integrations/integration_exception.dart';
import 'package:cadence/integrations/notion.dart';
import 'package:cadence/integrations/steady.dart';
import 'package:cadence/integrations/task_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_notion.dart';
import 'support/fake_todoist.dart';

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

  test('removing Todoist tasks finishes nothing in Notion', () async {
    final server = FakeTodoist();
    await store.signIn(TodoistApi('t', client: server.client));
    store.addTask(content: 'Report');
    await store.sync();
    await bridge.connect(const NotionSource('ds', 'Tasks'));
    await bridge.run();
    await store.signOut();
    store.addTask(content: 'Mine');
    await bridge.run();
    expect(notion.pages, hasLength(2));

    TaskBridge.release(store, store.removeTodoist());
    expect(await bridge.run(), (sent: 0, received: 0));
    expect(notion.prop('page0', 'Done')['checkbox'], isFalse);
    expect(store.tasks.single.title, 'Mine');

    // Back in Todoist, the row belongs to the task again.
    await store.signIn(TodoistApi('t', client: server.client));
    await store.sync();
    await bridge.run();
    expect(notion.pages, hasLength(2));
    store.completeTask(store.tasks.firstWhere((t) => t.title == 'Report').id);
    await bridge.run();
    expect(notion.prop('page0', 'Done')['checkbox'], isTrue);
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

  test('a lost connection neither stops a sync nor doubles rows', () async {
    // Asleep in the background: the reading fails first, then the writing.
    notion.cuts = 2;
    for (final arrives in [true, false]) {
      for (var i = 0; i < 9; i++) {
        store.addTask(content: 'Task $arrives $i');
      }
      notion.arrives = arrives;
      await bridge.run(
        onProgress: (done, _) {
          if (done == 3) notion.cuts = 2;
        },
      );
      expect(notion.cuts, 0);
    }
    expect(notion.pages, hasLength(18));
    expect({for (final p in notion.pages.keys) notion.title(p)}, hasLength(18));
  });

  test('gives up when there is no connection at all', () async {
    store.addTask(content: 'A');
    notion.cuts = 100;
    await expectLater(bridge.run(), throwsA(predicate(connectionLost)));
    notion.cuts = 0;
    await bridge.run();
    expect(notion.pages, hasLength(1));
  });

  test('connecting again finds the rows of tasks that are here', () async {
    store.addTask(content: 'From Cadence');
    notion.pages['mine'] = {
      'id': 'mine',
      'properties': {
        'Name': {
          'title': [
            {'plain_text': 'From Notion'},
          ],
        },
      },
    };
    await bridge.run();
    bridge.disconnect();
    await bridge.connect(const NotionSource('ds', 'Tasks'));
    expect(await bridge.run(), (sent: 0, received: 0));
    expect(store.tasks, hasLength(2));
    expect(notion.pages, hasLength(2));
  });

  test('a row Notion refuses does not hold up the others', () async {
    notion.refused.add('Bad');
    for (final title in ['A', 'Bad', 'B', 'C', 'D']) {
      store.addTask(content: title);
    }
    await expectLater(bridge.run(), throwsA(isA<RequestRefused>()));
    expect(notion.pages, hasLength(4));
    notion.refused.clear();
    await bridge.run();
    expect(notion.pages, hasLength(5));
  });

  test('stops when it is disconnected during a run', () async {
    for (var i = 0; i < 30; i++) {
      store.addTask(content: 'Task $i');
    }
    await expectLater(
      bridge.run(
        onProgress: (_, _) {
          bridge
            ..stop()
            ..disconnect();
        },
      ),
      throwsA(isA<SyncStopped>()),
    );
    expect(notion.pages.length, lessThan(5));
    expect(store.module('notion'), isEmpty);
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

    test('are left out when that is switched off', () async {
      bring([event('a', 'Dentist', DateTime(2026, 3, 5, 9))]);
      NotionBridge.setSyncsEvents(store, false);
      store.addTask(content: 'Report');
      await bridge.run();
      expect(notion.pages, hasLength(1));

      NotionBridge.setSyncsEvents(store, true);
      await bridge.run();
      final page = notion.named('Dentist');

      // Nothing is read or written while it is off, also after connecting
      // again, and the same row is used once it is on.
      NotionBridge.setSyncsEvents(store, false);
      bridge.disconnect();
      await bridge.connect(const NotionSource('ds', 'Tasks'));
      events.edit(events.all.single.key!, (
        title: 'Dentist at noon',
        start: DateTime(2026, 3, 5, 12),
        end: DateTime(2026, 3, 5, 13),
        allDay: false,
        notes: '',
      ));
      await bridge.run();
      expect(notion.title(page), 'Dentist');
      expect(store.tasks, hasLength(1));
      NotionBridge.setSyncsEvents(store, true);
      await bridge.run();
      expect(notion.pages, hasLength(2));
    });

    test('a row of the kind Event becomes an event', () async {
      final asked = <String>[];
      bridge = NotionBridge(
        store,
        NotionApi('t', client: notion.client, pause: Duration.zero),
        events: events,
        addEvent: (draft, name) async {
          asked.add(name);
          bring([event('new', draft.title, draft.start)]);
          return 'google/me/new';
        },
      );
      void type(String id, Map<String, dynamic>? date) => notion.pages[id] = {
        'id': id,
        'properties': <String, dynamic>{
          'Name': {
            'title': [
              {'plain_text': 'Dinner'},
            ],
          },
          'Kind': {
            'select': {'name': 'Event'},
          },
          'Project': {
            'rich_text': [
              {'plain_text': 'Mine'},
            ],
          },
          'Due': {'date': date},
        },
      };
      type('row', null);
      await bridge.run();
      expect(events.all, isEmpty, reason: 'an event needs a date');

      type('row', {
        'start': DateTime(2026, 3, 7, 19).toUtc().toIso8601String(),
      });
      notion.recent.add('row');
      await bridge.run();
      expect(events.all.single.start, DateTime(2026, 3, 7, 19));
      expect(asked, ['Mine']);
      expect(store.tasks, isEmpty);
      expect('${notion.prop('row', 'Todoist ID')}', contains('event:google'));
      expect(await bridge.run(), (sent: 0, received: 0));
      expect(notion.pages, hasLength(1));
    });

    test('an event keeps its times when its date is cleared', () async {
      bring([event('a', 'Dentist', DateTime(2026, 3, 5, 9))]);
      await bridge.run();
      final page = notion.named('Dentist');
      notion.prop(page, 'Due')['date'] = null;
      await bridge.run();
      await bridge.run();
      expect(events.all.single.allDay, isFalse);
      expect(notion.prop(page, 'Due')['date'], isNotNull);
    });

    test('events that come back find their old rows', () async {
      bring([event('a', 'Dentist', DateTime(2026, 3, 5, 9))]);
      await bridge.run();
      NotionBridge.forgetEvents(store, events.erase('google'));
      await bridge.run();
      expect(notion.pages, hasLength(1));
      bring([event('a', 'Dentist', DateTime(2026, 3, 5, 9))]);
      await bridge.run();
      expect(notion.pages, hasLength(1));
      final reads = notion.fullReads;
      bring([event('b', 'Lunch', DateTime(2026, 3, 6, 12))]);
      await bridge.run();
      expect(notion.fullReads, reads);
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
