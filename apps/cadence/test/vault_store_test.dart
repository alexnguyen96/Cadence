import 'dart:convert';

import 'package:cadence/core/quick_add.dart';
import 'package:cadence/core/vault.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/data/todoist_api.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_todoist.dart';

void main() {
  late FakeTodoist server;
  late AppStore store;
  late DateTime now;
  final key = Vault.create();

  AppStore open({Vault? vault}) => AppStore(
    storage: MemoryStorage(),
    clock: () => now,
    autoSync: false,
    saveDelay: Duration.zero,
  )..vault = vault;

  Future<AppStore> signedIn({Vault? vault}) async {
    final s = open(vault: vault);
    await s.load();
    await s.signIn(TodoistApi('t', client: server.client));
    return s;
  }

  setUp(() async {
    now = DateTime(2026, 12, 22, 9);
    server = FakeTodoist();
    store = await signedIn(vault: key);
  });

  String everything() => jsonEncode(server.entities);

  test('with the lock on Todoist only receives locked text', () async {
    await store.setVaultOn(true);
    final project = store.addProject(name: 'Divorce');
    final section = store.addSection(project, 'Lawyers');
    final task = store.addTask(
      content: 'Call Miriam',
      description: 'about the house',
      projectId: project,
      sectionId: section,
      labels: ['calls'],
      priority: 1,
    );
    store.addComment(taskId: task, content: 'She is back on Monday');
    await store.sync();

    final sent = everything() + jsonEncode(server.log);
    for (final secret in ['Divorce', 'Lawyers', 'Miriam', 'house', 'Monday']) {
      expect(sent, isNot(contains(secret)), reason: secret);
    }
    // What Todoist needs for its own work stays readable.
    final item = server.entities['items']!.values.single;
    expect(item['labels'], ['calls']);
    expect(item['priority'], 4);

    final t = store.task(task)!;
    expect(t.title, 'Call Miriam');
    expect(t.description, 'about the house');
    expect(store.project(t.projectId)!.name, 'Divorce');
    expect(
      store.commentsOf(taskId: t.id).single.content,
      'She is back on Monday',
    );
  });

  test('another device needs the key to read it', () async {
    await store.setVaultOn(true);
    store.addTask(content: 'Call Miriam');
    await store.sync();

    final other = await signedIn(vault: key);
    expect(other.tasks.single.title, 'Call Miriam');
    expect(other.shutCount, 0);

    final stranger = await signedIn();
    expect(stranger.tasks.single.title, StoreVault.shutText);
    expect(stranger.tasks.single.isShut, isTrue);
    expect(stranger.shutCount, 1);

    await stranger.useVault(key);
    expect(stranger.tasks.single.title, 'Call Miriam');
    expect(stranger.shutCount, 0);
  });

  test('turning the lock on covers what is already there', () async {
    server.put('items', {
      'id': 'old',
      'content': 'Old secret',
      'project_id': 'inbox',
      'checked': false,
    });
    await store.sync();
    expect(store.vaultCounts, (sealed: 0, plain: 1, shared: 0));

    await store.setVaultOn(true);
    expect(server.entities['items']!['old']!['content'], startsWith('🔒'));
    expect(store.task('old')!.title, 'Old secret');
    expect(store.vaultCounts, (sealed: 1, plain: 0, shared: 0));
    expect(store.pendingCount, 0);

    // A task typed in Todoist's own app is locked on the next sync.
    server.put('items', {
      'id': 'web',
      'content': 'From the web',
      'project_id': 'inbox',
      'checked': false,
    });
    await store.sync();
    expect(everything(), isNot(contains('From the web')));
    expect(store.task('web')!.title, 'From the web');
  });

  test('turning the lock off makes everything readable again', () async {
    await store.setVaultOn(true);
    final id = store.addTask(content: 'Buy milk', description: 'two');
    await store.sync();
    await store.setVaultOn(false);
    final item = server.entities['items']![store.resolve(id)]!;
    expect(item['content'], 'Buy milk');
    expect(item['description'], 'two');
    expect(store.vaultCounts.sealed, 0);
  });

  test('a device with the lock off does not unlock what others lock', () async {
    await store.setVaultOn(true);
    final id = store.addTask(content: 'Buy milk');
    await store.sync();

    final other = await signedIn(vault: key);
    other.updateTask(store.resolve(id), {'content': 'Buy oat milk'});
    await other.sync();
    expect(everything(), isNot(contains('milk')));
    await store.sync();
    expect(store.task(id)!.title, 'Buy oat milk');
  });

  test('shared projects stay readable for the people in them', () async {
    await store.setVaultOn(true);
    final project = store.addProject(name: 'Trip');
    store.addTask(content: 'Book hotel', projectId: project);
    await store.sync();
    expect(everything(), isNot(contains('Book hotel')));

    final id = store.resolve(project);
    server.put('projects', {
      ...server.entities['projects']![id]!,
      'is_shared': true,
    });
    await store.sync();
    expect(server.entities['projects']![id]!['name'], 'Trip');
    expect(server.item('Book hotel')['project_id'], id);

    store.addTask(content: 'Rent a car', projectId: project);
    await store.sync();
    expect(server.item('Rent a car'), isNotNull);

    // Moved out of the shared project, a task is locked again.
    final task = store.tasks.firstWhere((t) => t.title == 'Rent a car');
    store.moveTask(task.id, projectId: 'inbox');
    await store.sync();
    expect(everything(), isNot(contains('Rent a car')));
  });

  test('text too long to lock is kept here, never sent readable', () async {
    await store.setVaultOn(true);
    final long = 'secret ' * 400;
    store.addTask(content: long);
    await store.sync();
    expect(everything(), isNot(contains('secret')));
    expect(jsonEncode(server.log), isNot(contains('secret')));
    expect(store.tasks.single.content, long);
    expect(store.tasks.single.isLocalOnly, isTrue);
    expect(store.issues.single.message, contains('too long to lock'));
  });

  test('completed tasks and the activity log are opened too', () async {
    await store.setVaultOn(true);
    final sealed = key.seal('Old task', 'items.content');
    store.rememberCompleted([
      {'id': 'c', 'content': sealed, 'completed_at': '2026-12-20T10:00:00Z'},
    ]);
    expect(store.recentlyCompleted.single.title, 'Old task');
    expect(store.openText(sealed), 'Old task');
    expect(store.openText('Plain'), 'Plain');
  });

  group('without an account', () {
    setUp(() async {
      store = open();
      await store.load();
      store.startLocal();
    });

    test('typed phrases, repeats and Pro fields all work', () {
      final r =
          QuickAddParser(
            dates: store.dates,
            projects: store.projects,
            sections: store.allSections,
          ).parse(
            'Water plants every monday 9am for 20min #Home @garden p2 {jan 15}',
          );
      store.addFromQuickAdd(r);
      final t = store.tasks.single;
      expect(t.title, 'Water plants');
      expect(t.due!.isRecurring, isTrue);
      expect(t.durationMinutes, 20);
      expect(t.deadline, isNotNull);
      expect(store.project(t.projectId)!.name, 'Home');
      expect(store.pendingCount, 0);

      store.completeTask(t.id);
      expect(store.tasks.single.due!.date.isAfter(t.due!.date), isTrue);
      expect(store.exportLocal()['items'], hasLength(1));
    });

    test('signing in to Todoist takes the tasks along', () async {
      final project = store.addProject(name: 'Home');
      final section = store.addSection(project, 'Garden');
      final parent = store.addTask(
        content: 'Plants',
        projectId: project,
        sectionId: section,
        durationMinutes: 15,
      );
      store.addTask(content: 'Water', parentId: parent);
      store.addTask(content: 'Loose', labels: ['x']);
      store.addComment(taskId: parent, content: 'Not too much');

      await store.signIn(TodoistApi('t', client: server.client));
      await store.sync();
      final plants = server.item('Plants');
      expect(
        server.entities['projects']![plants['project_id']]!['name'],
        'Home',
      );
      expect(plants['section_id'], isNotNull);
      expect(server.item('Water')['parent_id'], plants['id']);
      expect(server.item('Loose')['project_id'], 'inbox');
      expect(server.entities['notes'], hasLength(1));
      expect(store.tasks, hasLength(3));
      // The free plan does not store lengths, so it stays on the device.
      expect(store.task(parent)!.durationMinutes, 15);
    });
  });
}
