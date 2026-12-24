import 'dart:convert';

import 'package:cadence/core/models.dart';
import 'package:cadence/core/quick_add.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/data/todoist_api.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_todoist.dart';

void main() {
  late FakeTodoist server;
  late MemoryStorage storage;
  late AppStore store;
  var now = DateTime(2026, 12, 22, 10);

  Future<AppStore> open({bool signIn = true}) async {
    final s = AppStore(
      storage: storage,
      clock: () => now,
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await s.load();
    final api = TodoistApi('t', client: server.client);
    signIn ? await s.signIn(api) : s.attach(api);
    return s;
  }

  Future<void> settle() async {
    now = now.add(const Duration(seconds: 10));
    await store.sync();
  }

  setUp(() async {
    now = DateTime(2026, 12, 22, 10);
    server = FakeTodoist();
    storage = MemoryStorage();
    store = await open();
  });

  String quick(String text) {
    final parser = QuickAddParser(
      dates: store.dates,
      projects: store.projects,
      sections: store.allSections,
    );
    return store.addFromQuickAdd(parser.parse(text));
  }

  test('signing in again keeps the account and its waiting changes', () async {
    store.addTask(content: 'Write');
    final waiting = store.pendingCount;
    final other = FakeTodoist()..userId = 'someone-else';
    await expectLater(
      store.signIn(TodoistApi('t', client: other.client)),
      throwsA(isA<TodoistFailure>()),
    );
    expect(store.pendingCount, waiting);
    await store.signIn(TodoistApi('new', client: server.client));
    expect(store.pendingCount, waiting);
    await settle();
    expect(server.item('Write'), isNotNull);
  });

  test('a task appears at once and gets its real id after syncing', () async {
    final id = store.addTask(content: 'Write');
    expect(store.task(id)!.content, 'Write');
    await settle();
    expect(store.pendingCount, 0);
    expect(server.item('Write')['id'], store.task(id)!.id);
    expect(store.tasks, hasLength(1));
  });

  test('fields the free plan refuses stay on the device', () async {
    final id = quick('Report tomorrow 9am for 45min {dec 30} p1');
    await settle();
    final sent = server.log.firstWhere((c) => c['type'] == 'item_add');
    expect((sent['args'] as Map).keys, isNot(contains('deadline')));
    expect((sent['args'] as Map).keys, isNot(contains('duration')));

    final t = store.task(id)!;
    expect(t.durationMinutes, 45);
    expect(t.deadline, DateTime(2026, 12, 30));
    expect(t.priority, 1);
    expect(t.deviceOnlyFields, ['deadline', 'duration']);
    expect(store.issues, isEmpty);

    await store.sync(full: true);
    expect(store.task(id)!.durationMinutes, 45, reason: 'survives full sync');
  });

  test('local values move to Todoist after an upgrade', () async {
    final id = quick('Report tomorrow 9am for 45min {dec 30} !20 min before');
    await settle();
    server.pro = true;
    await settle();
    await settle();
    final t = store.task(id)!;
    expect(server.item('Report')['deadline'], {'date': '2026-12-30'});
    expect(server.item('Report')['duration'], {'amount': 45, 'unit': 'minute'});
    expect(server.entities['reminders'], hasLength(1));
    expect(t.deviceOnlyFields, isEmpty);
    expect(store.remindersOf(id), hasLength(1));
  });

  test('reminders the plan refuses are kept, due-time ones are sent', () async {
    final id = quick('Call tomorrow 9am !30 min before');
    store.addReminder(id, const ReminderSpec.before(0));
    await settle();
    expect(server.entities['reminders'], hasLength(1));
    expect(store.remindersOf(id), hasLength(2));
    expect(store.issues, isEmpty);
  });

  test(
    'projects over the limit are local but their tasks reach Todoist',
    () async {
      server.maxProjects = 0;
      await settle();
      final id = quick('Seeds #Garden');
      await settle();
      final t = store.task(id)!;
      final garden = store.project(t.projectId)!;
      expect(garden.name, 'Garden');
      expect(garden.isLocalOnly, isTrue);
      expect(server.item('Seeds')['project_id'], 'inbox');
      expect(server.log.map((c) => c['type']), isNot(contains('project_add')));

      // Sections inside it, and moving in and out, also work.
      final section = store.addSection(garden.id, 'Beds');
      store.moveTask(id, sectionId: section);
      expect(store.task(id)!.sectionId, section);
      expect(store.task(id)!.projectId, garden.id);
      store.moveTask(id, projectId: 'inbox');
      await settle();
      expect(store.task(id)!.projectId, 'inbox');
      expect(store.issues, isEmpty);
    },
  );

  test('a limit discovered by the server loses nothing', () async {
    // The app believes there is room; the server disagrees.
    server.maxProjects = 1;
    store.addProject(name: 'One');
    store = await open();
    server.put('projects', {'id': 'p9', 'name': 'Made elsewhere'});
    final project = store.addProject(name: 'Two');
    final section = store.addSection(project, 'Part');
    final id = store.addTask(content: 'Inside', sectionId: section);
    store.addComment(taskId: id, content: 'hello');
    await settle();
    await settle();

    final t = store.task(id)!;
    expect(server.item('Inside')['id'], t.id);
    expect(store.project(t.projectId)!.name, 'Two');
    expect(store.sectionsById[t.sectionId]!.name, 'Part');
    expect(server.entities['notes']!.values.single['item_id'], t.id);
    expect(store.pendingCount, 0);
    expect(store.issues.single.message, contains('Kept on this device'));
  });

  test('a refused task is kept and explained', () async {
    final id = store.addTask(content: 'reject me');
    final child = store.addTask(content: 'child', parentId: id);
    await settle();
    await settle();
    expect(store.task(id)!.content, 'reject me');
    expect(store.task(id)!.isLocalOnly, isTrue);
    expect(server.item('child'), isNotNull);
    expect(store.task(child), isNotNull);
    expect(store.issues, hasLength(1));
    expect(store.pendingCount, 0);
  });

  test('a lost response does not create the task twice', () async {
    store.addTask(content: 'Once');
    server.dropNextResponse = true;
    await store.sync();
    expect(store.phase, SyncPhase.offline);
    expect(store.pendingCount, 1);
    await settle();
    expect(
      server.entities['items']!.values.where((i) => i['content'] == 'Once'),
      hasLength(1),
    );
    expect(store.tasks, hasLength(1));
    expect(store.pendingCount, 0);
  });

  test('edits made offline survive a restart and incoming changes', () async {
    final id = store.addTask(content: 'Draft');
    await settle();
    server.offline = true;
    store.updateTask(id, {'content': 'Final', 'priority': 1});
    await store.sync();
    await store.saveNow();

    store = await open(signIn: false);
    expect(store.task(id)!.content, 'Final');

    // Someone else edits another field meanwhile.
    server.put('items', {
      ...server.item('Draft'),
      'description': 'from the web',
    });
    server
      ..offline = false
      ..failNextWith = 503;
    await store.sync();
    expect(store.pendingCount, 1);
    await settle();
    final t = store.task(id)!;
    expect(
      (t.content, t.priority, t.description),
      ('Final', 1, 'from the web'),
    );
    expect(server.item('Final')['priority'], 4);
  });

  test('an edit made during a sync is not overwritten by its answer', () async {
    final id = store.addTask(content: 'A');
    await settle();
    store.updateTask(id, {'content': 'B'});
    final running = store.sync();
    store.updateTask(id, {'content': 'C'});
    await running;
    expect(store.task(id)!.content, 'C');
    await settle();
    expect(server.item('C')['id'], store.task(id)!.id);
  });

  test('completing can be undone before it is sent', () async {
    final id = quick('Stretch !tomorrow 8am');
    await settle();
    final token = store.completeTask(id)!;
    expect(store.task(id), isNull);
    await store.sync();
    expect(server.item('Stretch')['checked'], false, reason: 'still held');
    store.undo(token);
    expect(store.task(id)!.content, 'Stretch');
    expect(store.remindersOf(id), hasLength(1));
    await settle();
    expect(server.item('Stretch')['checked'], false);
  });

  test('completing can be undone after it is sent', () async {
    final id = store.addTask(content: 'Stretch');
    await settle();
    final token = store.completeTask(id)!;
    await settle();
    expect(server.item('Stretch')['checked'], true);
    expect(store.recentlyCompleted, hasLength(1));
    store.undo(token);
    expect(store.task(id), isNotNull);
    await settle();
    expect(server.item('Stretch')['checked'], false);
    expect(store.recentlyCompleted, isEmpty);
  });

  test('a task reopened right away is not completed after all', () async {
    final id = store.addTask(content: 'Stretch');
    final child = store.addTask(content: 'Neck', parentId: id);
    await settle();
    store.completeTask(id);
    // Another change is sent while the completion can still be undone.
    store.addTask(content: 'Other');
    await store.sync();
    store.uncompleteTask(id);
    for (var i = 0; i < 3; i++) {
      await store.sync();
      expect(store.task(id)?.content, 'Stretch');
      expect(store.task(child)?.content, 'Neck');
      await settle();
    }
    expect(server.item('Stretch')['checked'], false);
    expect(server.item('Neck')['checked'], false);
    expect(store.recentlyCompleted, isEmpty);
    expect(store.pendingCount, 0);
  });

  test('a sub-task reopened right away stays open', () async {
    final id = store.addTask(content: 'Stretch');
    final child = store.addTask(content: 'Neck', parentId: id);
    await settle();
    store.completeTask(id);
    store.uncompleteTask(child);
    await store.sync();
    expect(store.task(child)?.content, 'Neck');
    await settle();
    expect(store.task(child)?.content, 'Neck');
    expect(server.item('Neck')['checked'], false);
  });

  test(
    'a repeating task moved right after completing it stays there',
    () async {
      final id = quick('Review every 3rd friday');
      await settle();
      store.completeTask(id);
      store.reschedule(id, DateTime(2027, 3, 1));
      await store.sync();
      expect(store.task(id)!.due!.day, DateTime(2027, 3));
      await settle();
      expect(store.task(id)!.due!.day, DateTime(2027, 3));
      expect(server.item('Review')['due']['date'], '2027-03-01');
    },
  );

  test('a repeating task moves on instead of disappearing', () async {
    final id = quick('Review every 3rd friday');
    await settle();
    expect(store.task(id)!.due!.day, DateTime(2027, 1, 15));
    final token = store.completeTask(id)!;
    expect(store.task(id)!.due!.day, DateTime(2027, 2, 19));
    expect(token.next, 'Fri 19 Feb');
    expect(store.recentlyCompleted, hasLength(1));
    await settle();
    expect(store.task(id)!.due!.day, DateTime(2027, 2, 19));
    expect(store.pendingCount, 0);
  });

  test('changes and removals from other devices arrive', () async {
    server
      ..put('items', {'id': 'x', 'content': 'Remote', 'project_id': 'inbox'})
      ..put('items', {'id': 'y', 'content': 'Done', 'project_id': 'inbox'});
    await store.sync();
    expect(store.tasks, hasLength(2));
    server
      ..put('items', {'id': 'x', 'content': 'Remote', 'is_deleted': true})
      ..put('items', {'id': 'y', 'content': 'Done', 'checked': true});
    await store.sync();
    expect(store.tasks, isEmpty);
    expect(store.recentlyCompleted.single.content, 'Done');
  });

  test('new filters over the limit stay local', () async {
    for (var i = 0; i < 4; i++) {
      store.addFilter('F$i', 'p1');
    }
    await settle();
    expect(server.entities['filters'], hasLength(3));
    expect(store.filters.where((f) => f.isLocalOnly).single.name, 'F3');
  });

  test('the API token is never written with the data', () async {
    await store.saveNow();
    expect(storage.files['state'], isNot(contains('secret')));
  });

  test('a damaged file is set aside instead of crashing', () async {
    storage.files['state'] = '{"mode":';
    store = await open();
    expect(store.isLoaded, isTrue);
    expect(storage.files['state-damaged'], '{"mode":');
  });

  test('device-only data can be backed up and restored', () async {
    final id = quick('Report tomorrow {dec 30} 4p');
    await settle();
    final real = store.task(id)!.id;
    final backup = jsonDecode(jsonEncode(store.exportLocal())) as Json;
    storage = MemoryStorage();
    store = await open();
    expect(store.task(real)!.deadline, isNull);
    store.importLocal(backup);
    expect(store.task(real)!.deadline, DateTime(2026, 12, 30));
    expect(store.task(real)!.estimate, 4);
    expect(() => store.importLocal({'version': 7}), throwsFormatException);
  });

  test('sub-tasks go along with a selected parent', () async {
    final a = store.addTask(content: 'a');
    final b = store.addTask(content: 'b', parentId: a);
    final c = store.addTask(content: 'c', parentId: b);
    final d = store.addTask(content: 'd');
    await settle();
    final [ra, rb, rc, rd] = [
      for (final id in [a, b, c, d]) store.resolve(id),
    ];
    expect(store.topmost([a, c, d]), [ra, rd]);
    expect(store.topmost([c, b]), [rb]);
    expect(store.topmost([rc]), [rc]);
    expect(
      [
        for (final id in [a, b, c]) store.depthOf(id),
      ],
      [0, 1, 2],
    );
  });

  test('words typed into the title of a task change the task', () async {
    final parser = QuickAddParser(
      dates: store.dates,
      projects: store.projects,
      sections: store.allSections,
    );
    final id = store.addTask(content: 'Call Mum', labels: ['home']);
    void edit(String text) => store.editFromQuickAdd(
      id,
      parser.parse(text, projectId: store.task(id)!.projectId),
    );
    String due() {
      final d = store.task(id)!.due!;
      return d.hasTime ? isoDateTime(d.date) : isoDate(d.date);
    }

    edit('Call Mum friday 11am for 45min p2 @family // Ask about May');
    await settle();
    var t = store.task(id)!;
    expect(t.content, 'Call Mum');
    expect(due(), '2026-12-25T11:00:00');
    expect((t.priority, t.labels.join(' ')), (2, 'home family'));
    expect(t.durationMinutes, 45);
    expect(t.description, 'Ask about May');
    expect(server.item('Call Mum')['due']['date'], '2026-12-25T11:00:00');

    // A time on its own keeps the day, a day on its own has no time.
    edit('Call Mum and Dad 5pm');
    t = store.task(id)!;
    expect((t.content, due()), ('Call Mum and Dad', '2026-12-25T17:00:00'));
    expect(t.durationMinutes, 45);
    edit('Call Mum and Dad tomorrow');
    expect(due(), '2026-12-23');
    expect(store.task(id)!.durationMinutes, isNull);

    // It also keeps a repeat.
    edit('Call Mum and Dad every fri');
    edit('Call Mum and Dad 8am');
    expect(
      (store.task(id)!.due!.isRecurring, due()),
      (true, '2026-12-25T08:00:00'),
    );

    // Without other words the title stays.
    edit('p1 #Family /Calls');
    await settle();
    t = store.task(id)!;
    expect((t.content, t.priority), ('Call Mum and Dad', 1));
    expect(store.project(t.projectId)!.name, 'Family');
    expect(store.sectionsById[t.sectionId]!.name, 'Calls');
    expect(store.issues, isEmpty);
  });
}
