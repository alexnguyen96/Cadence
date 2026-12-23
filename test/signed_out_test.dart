import 'package:cadence/core/date_parser.dart';
import 'package:cadence/core/models.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/data/todoist_api.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_todoist.dart';

void main() {
  late FakeTodoist server;
  late MemoryStorage storage;
  late AppStore store;
  late DateTime now;

  AppStore open() => AppStore(
    storage: storage,
    clock: () => now,
    autoSync: false,
    saveDelay: Duration.zero,
  );

  Future<void> signIn([FakeTodoist? other]) =>
      store.signIn(TodoistApi('t', client: (other ?? server).client));

  /// Past the time in which a completion can be undone.
  Future<void> settle() async {
    now = now.add(const Duration(seconds: 10));
    await store.sync();
  }

  DateMatch date(String text) => DateParser(now: now).parse(text)!;
  Task named(String title) => store.tasks.firstWhere((t) => t.title == title);
  Set<String> titles() => {for (final t in store.tasks) t.title};
  Set<Object?> open_() => {
    for (final i in server.entities['items']!.values)
      if (i['checked'] != true && i['is_deleted'] != true) i['content'],
  };

  setUp(() async {
    now = DateTime(2026, 12, 23, 10);
    server = FakeTodoist();
    storage = MemoryStorage();
    store = open();
    await store.load();
    await signIn();
    final work = store.addProject(name: 'Work');
    final report = store.addTask(content: 'Report', projectId: work);
    store.addTask(content: 'Numbers', parentId: report);
    store.addTask(content: 'Water', date: date('every day'));
    store.addTask(content: 'Milk', labels: ['shop']);
    store.completeTask(store.addTask(content: 'Old'));
    await settle();
    await settle();
    server.log.clear();
  });

  group('signing out', () {
    test('keeps everything, also after a restart', () async {
      store.setLocal(named('Milk').id, {'estimate': 2});
      await store.signOut();
      store = open();
      await store.load();
      expect(store.isSignedOut, isTrue);
      expect(titles(), {'Report', 'Numbers', 'Water', 'Milk'});
      expect(store.project(named('Report').projectId)!.name, 'Work');
      expect(named('Numbers').parentId, named('Report').id);
      expect(named('Milk').estimate, 2);
      expect(store.isCompleted(server.item('Old')['id'] as String), isTrue);
      expect(store.inboxId, 'inbox');
      store.addTask(content: 'Mine');
      expect(named('Mine').projectId, 'inbox');
      await store.sync();
      expect(server.log, isEmpty);
    });

    test('and in again changes nothing by itself', () async {
      await store.signOut();
      await signIn();
      await settle();
      expect(server.log, isEmpty);
      expect(titles(), {'Report', 'Numbers', 'Water', 'Milk'});
      expect(store.projects, hasLength(2));
      expect(store.labels, hasLength(1));
    });

    test('and in again sends what happened in between', () async {
      await store.signOut();
      final report = named('Report').id;
      final milk = named('Milk').id;
      store.updateTask(milk, {'content': 'Oat milk', 'priority': 1});
      store.updateTask(milk, {'due': date('friday')});
      store.completeTask(named('Water').id);
      now = now.add(const Duration(days: 1));
      store.completeTask(named('Water').id);
      now = now.add(const Duration(days: 1));
      store.completeTask(named('Water').id);
      final water = named('Water').due!.date;
      store.moveTask(named('Numbers').id, projectId: 'inbox');
      store.addTask(content: 'Slides', parentId: report);
      final home = store.addProject(name: 'Home');
      store.addTask(content: 'Paint', projectId: home, labels: ['shop']);
      store.moveTask(milk, projectId: home);

      await signIn();
      await settle();
      expect(open_(), {
        'Report',
        'Numbers',
        'Water',
        'Oat milk',
        'Slides',
        'Paint',
      });
      expect(store.tasks, hasLength(6));
      final oat = server.item('Oat milk');
      expect(oat['id'], milk);
      expect(oat['priority'], 4);
      expect((oat['due'] as Map)['date'], '2026-12-25');
      expect(oat['project_id'], server.item('Paint')['project_id']);
      expect(server.item('Slides')['parent_id'], report);
      expect(server.item('Numbers')['parent_id'], isNull);
      expect(server.item('Numbers')['project_id'], 'inbox');
      // Finished three times, but Todoist only needs the date it is at now.
      expect(server.log.where((c) => c['type'] == 'item_close'), isEmpty);
      expect((server.item('Water')['due'] as Map)['date'], isoDate(water));
      expect((server.item('Water')['due'] as Map)['is_recurring'], isTrue);
      expect(store.labels, hasLength(1));
    });

    test('and in again finishes and deletes in Todoist too', () async {
      await store.signOut();
      final milk = named('Milk').id;
      store.completeTask(milk);
      store.deleteTask(named('Water').id);
      store.completeTask(named('Report').id);
      final old = server.item('Old')['id'] as String;
      store.uncompleteTask(old);
      await signIn();
      await settle();
      expect(server.entities['items']![milk]!['checked'], isTrue);
      expect(open_(), {'Old'});
      expect(titles(), {'Old'});
      expect(store.isCompleted(milk), isTrue);
    });

    test('an undone completion is not sent', () async {
      await store.signOut();
      store.undo(store.completeTask(named('Milk').id)!);
      store.undo(store.deleteTask(named('Report').id));
      await signIn();
      await settle();
      expect(open_(), {'Report', 'Numbers', 'Water', 'Milk'});
      expect(titles(), hasLength(4));
    });

    test('changes not sent before are not lost', () async {
      server.offline = true;
      store.updateTask(named('Milk').id, {'content': 'Soy milk'});
      store.completeTask(named('Report').id);
      store.addTask(content: 'Typed offline');
      await store.sync();
      await store.signOut();
      expect(titles(), {'Water', 'Soy milk', 'Typed offline'});
      expect(store.phase, SyncPhase.idle);
      server.offline = false;
      await signIn();
      await settle();
      expect(open_(), {'Water', 'Soy milk', 'Typed offline'});
      expect(server.item('Report')['checked'], isTrue);
      expect(store.tasks, hasLength(3));
    });

    test('changes made in Todoist meanwhile arrive', () async {
      await store.signOut();
      final milk = named('Milk').id;
      final report = named('Report');
      store.updateTask(milk, {'priority': 2});
      store.addTask(content: 'New here', projectId: report.projectId);
      server.put('items', {...server.item('Milk'), 'content': 'Rice milk'});
      server.put('items', {...server.item('Water'), 'is_deleted': true});
      // With its tasks, and with one that was only just added here.
      for (final name in ['Report', 'Numbers']) {
        server.put('items', {...server.item(name), 'is_deleted': true});
      }
      server.put('projects', {
        ...server.entities['projects']![report.projectId]!,
        'is_deleted': true,
      });
      await signIn();
      await settle();
      expect(titles(), {'Rice milk', 'New here'});
      expect(store.task(milk)!.priority, 2);
      expect(named('New here').projectId, 'inbox');
      expect(open_(), {'Rice milk', 'New here'});
    });

    test('what the plan does not store stays on the device', () async {
      await store.signOut();
      store.updateTask(named('Milk').id, {
        'deadline': DateTime(2027, 1, 5),
        'duration': 25,
      });
      await signIn();
      await settle();
      expect(named('Milk').deadline, DateTime(2027, 1, 5));
      expect(named('Milk').durationMinutes, 25);
      expect(store.issues, isEmpty);
    });

    test('a second time works like the first', () async {
      await store.signOut();
      final id = store.addTask(content: 'Mine');
      await signIn();
      await settle();
      await store.signOut();
      expect(store.todoistTaskCount, 5);
      store.updateTask(id, {'content': 'Ours'});
      await signIn();
      await settle();
      expect(open_(), contains('Ours'));
      expect(store.tasks, hasLength(5));
    });

    test('during a sync takes the answer along', () async {
      store.addTask(content: 'Just now');
      final running = store.sync();
      await Future<void>.delayed(Duration.zero);
      await store.signOut();
      await running;
      expect(store.phase, SyncPhase.idle);
      await signIn();
      await settle();
      expect(
        server.entities['items']!.values.where(
          (i) => i['content'] == 'Just now',
        ),
        hasLength(1),
      );
      expect(store.tasks, hasLength(5));
    });
  });

  group('removing what came from Todoist', () {
    test('keeps what was added since', () async {
      await store.signOut();
      final report = named('Report');
      store.addTask(content: 'Slides', parentId: report.id);
      store.addTask(content: 'Mine', labels: ['shop']);
      store.setLocal(named('Milk').id, {'estimate': 2});
      store.addComment(taskId: named('Milk').id, content: 'Two');
      expect(store.hasTodoistData, isTrue);
      expect(store.todoistTaskCount, 4);

      expect(store.removeTodoist(), hasLength(4));
      expect(titles(), {'Slides', 'Mine'});
      expect(named('Slides').parentId, isNull);
      expect(store.project(named('Slides').projectId)!.name, 'Work');
      expect(store.labels.single.name, 'shop');
      expect(store.commentCounts, isEmpty);
      expect(store.isCompleted(server.item('Old')['id'] as String), isFalse);
      expect(store.hasTodoistData, isFalse);
      await store.saveNow();
      expect(storage.files['state'], isNot(contains('Milk')));
      expect(server.log, isEmpty);
    });

    test('deletes nothing in Todoist, and signing in brings it back', () async {
      await store.signOut();
      final work = named('Report').projectId!;
      store.deleteTask(named('Milk').id);
      store.addTask(content: 'Slides', projectId: work);
      store.removeTodoist();
      await signIn();
      await settle();
      expect(open_(), {'Report', 'Numbers', 'Water', 'Milk', 'Slides'});
      expect(titles(), open_());
      expect(server.item('Slides')['project_id'], work);
      expect(store.projects, hasLength(2));
    });

    test('nothing is offered without an account before', () async {
      await store.clear();
      store.startLocal();
      store.addTask(content: 'Mine');
      expect(store.isSignedOut, isFalse);
      expect(store.hasTodoistData, isFalse);
      expect(store.removeTodoist(), isEmpty);
      expect(titles(), {'Mine'});
    });
  });

  group('another account', () {
    late FakeTodoist other;
    setUp(() => other = FakeTodoist()..userId = '2');

    test('does not get the tasks by accident', () async {
      await store.signOut();
      await expectLater(signIn(other), throwsA(isA<TodoistFailure>()));
      expect(store.isSignedOut, isTrue);
      expect(store.tasks, hasLength(4));
    });

    test('gets the own tasks once the others are removed', () async {
      await store.signOut();
      store.addTask(content: 'Slides', projectId: named('Report').projectId);
      store.removeTodoist();
      await signIn(other);
      await settle();
      final slides = other.item('Slides');
      expect(other.entities['items'], hasLength(1));
      expect(
        other.entities['projects']![slides['project_id']]!['name'],
        'Work',
      );
    });
  });

  group('a backup from the time without Todoist', () {
    test('does not double tasks in the account', () async {
      await store.signOut();
      store.addTask(content: 'Mine');
      final backup = store.exportLocal();
      await signIn();
      await settle();
      store.importLocal(backup);
      await settle();
      expect(store.tasks, hasLength(5));
      expect(open_(), hasLength(5));
    });

    test('can be restored without the account', () async {
      await store.signOut();
      final backup = store.exportLocal();
      await store.clear();
      store.startLocal();
      store.importLocal(backup);
      expect(titles(), {'Report', 'Numbers', 'Water', 'Milk'});
      expect(store.hasTodoistData, isTrue);
    });
  });
}
