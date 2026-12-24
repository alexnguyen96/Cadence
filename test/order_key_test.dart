import 'package:cadence/core/order_key.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/data/todoist_api.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_todoist.dart';

void main() {
  test('order keys have the form Todoist asks for', () {
    // From the reference implementation of fractional indexing.
    for (final (before, after, key) in const [
      (null, null, 'a0'),
      (null, 'a0', 'Zz'),
      (null, 'Zz', 'Zy'),
      ('a0', null, 'a1'),
      ('a1', null, 'a2'),
      ('a0', 'a1', 'a0V'),
      ('a1', 'a2', 'a1V'),
      ('a0V', 'a1', 'a0l'),
      ('Zz', 'a0', 'ZzV'),
      ('Zz', 'a1', 'a0'),
      (null, 'Y00', 'Xzzz'),
      ('bzz', null, 'c000'),
      ('a0', 'a0V', 'a0G'),
      ('a0', 'a0G', 'a08'),
      ('b125', 'b129', 'b127'),
      ('a0', 'a1V', 'a1'),
      ('Zz', 'a01', 'a0'),
      (null, 'a0V', 'a0'),
      (null, 'b999', 'b99'),
    ]) {
      expect(orderKeyBetween(before, after), key, reason: '$before $after');
    }
    for (final bad in const [
      null,
      '',
      'V',
      'k',
      'a',
      '0',
      'a00',
      'a0-',
      'b1',
    ]) {
      expect(isOrderKey(bad), isFalse, reason: '$bad');
    }
  });

  test('order keys always fit between their neighbours', () {
    final keys = [orderKeyBetween(null, null)];
    for (var i = 0; i < 400; i++) {
      final at = (i * 7919) % (keys.length + 1);
      final before = at == 0 ? null : keys[at - 1];
      final after = at == keys.length ? null : keys[at];
      final key = orderKeyBetween(before, after);
      expect(isOrderKey(key), isTrue, reason: key);
      if (before != null) expect(before.compareTo(key), lessThan(0));
      if (after != null) expect(key.compareTo(after), lessThan(0));
      keys.insert(at, key);
    }
  });

  test('a list gets new keys only where its own cannot be used', () {
    expect(orderKeysFor(['a0', 'a5', 'a1'], 1), {1: 'a0V'});
    expect(orderKeysFor(['a5', 'a1'], 0), {0: 'a0'});
    expect(orderKeysFor([null], 0), {0: 'a0'});
    const all = {0: 'a0', 1: 'a1', 2: 'a2'};
    expect(orderKeysFor(['a0', 'a5', null], 1), all);
    expect(orderKeysFor(['V', 'a5', 'k'], 1), all);
    expect(orderKeysFor(['a3', 'a5', 'a1'], 1), all);
  });

  test(
    'Todoist accepts a new order of Today, also after refusing one',
    () async {
      final todoist = FakeTodoist();
      var now = DateTime(2026, 12, 23, 9);
      final store = AppStore(
        storage: MemoryStorage(),
        clock: () => now,
        autoSync: false,
        saveDelay: Duration.zero,
      );
      await store.load();
      await store.signIn(TodoistApi('t', client: todoist.client));
      for (final name in ['a', 'b', 'c']) {
        store.addTask(content: name, date: store.dates.parse('today'));
      }
      Future<void> sync() async {
        now = now.add(const Duration(minutes: 1));
        await store.sync();
      }

      List<String> names() => [
        for (final t in store.tasksOn(store.today)) t.content,
      ];
      List<String> ids(String order) => [
        for (final n in order.split(''))
          store.tasks.firstWhere((t) => t.content == n).id,
      ];

      // Not sent yet, so these are ids Todoist does not know.
      store.reorderToday(ids('cab'), 0);
      await sync();
      expect(store.issues, isEmpty);
      expect(names(), ['c', 'a', 'b']);
      expect(todoist.dayKeys, hasLength(3));

      todoist.log.clear();
      store.reorderToday(ids('acb'), 1);
      await sync();
      expect(todoist.log, hasLength(1), reason: 'one task moved');
      expect(names(), ['a', 'c', 'b']);

      // What versions before this one left behind.
      todoist.dayKeys.updateAll((_, _) => 'V');
      await store.sync(full: true);
      store.reorderToday(ids('bca'), 0);
      await sync();
      expect(store.issues, isEmpty);
      expect(names(), ['b', 'c', 'a']);

      // The order inside a project works the same way.
      store.reorderTasks(ids('cab'), 0);
      await sync();
      expect(store.issues, isEmpty);
      expect(store.projectTasks('inbox').map((t) => t.content), [
        'c',
        'a',
        'b',
      ]);
    },
  );

  test('projects get their place in Todoist, with what is inside', () async {
    final todoist = FakeTodoist(maxProjects: 9);
    var now = DateTime(2026, 12, 23, 9);
    final store = AppStore(
      storage: MemoryStorage(),
      clock: () => now,
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await store.load();
    await store.signIn(TodoistApi('t', client: todoist.client));
    final a = store.addProject(name: 'a');
    store.addProject(name: 'b', parentId: a);
    store.addProject(name: 'c');
    store.addProject(name: 'd');
    String id(String name) =>
        store.projects.firstWhere((p) => p.name == name).id;
    Future<String> tree() async {
      now = now.add(const Duration(minutes: 1));
      await store.sync();
      expect(store.issues, isEmpty);
      return [
        for (final (:project, :depth, isParent: _) in store.openProjectTree)
          '${'.' * depth}${project.name}',
      ].join(' ');
    }

    expect(await tree(), 'a .b c d');
    todoist.log.clear();
    store.placeProject(id('d'), after: id('a'));
    expect(await tree(), 'a .b d c');
    expect(todoist.log.map((c) => c['type']), ['project_update']);

    store.placeProject(id('a'), parent: id('c'));
    expect(await tree(), 'd c .a ..b');
    store.placeProject(id('d'), parent: id('c'), after: id('a'));
    expect(await tree(), 'c .a ..b .d');
    store.updateProject(id('a'), {'is_collapsed': true});
    expect(await tree(), 'c .a .d');
    store.placeProject(id('b'));
    expect(await tree(), 'b c .a .d');

    // The same after everything is fetched again.
    await store.sync(full: true);
    expect(await tree(), 'b c .a .d');
  });
}
