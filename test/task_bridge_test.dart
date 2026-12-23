import 'package:cadence/core/quick_add.dart';
import 'package:cadence/core/vault.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/data/todoist_api.dart';
import 'package:cadence/integrations/caldav.dart';
import 'package:cadence/integrations/integration_exception.dart';
import 'package:cadence/integrations/task_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fake_todoist.dart';

/// A task service held in memory.
class FakeService implements TaskBackend {
  FakeService({
    this.takesAll = true,
    this.canCreateLists = true,
    this.hasTime = true,
    this.hasRepeat = true,
  });

  final stored = <String, Map<String, RemoteTask>>{};
  final names = <String, String>{};
  var _next = 0;
  bool canCreateLists;
  int deleted = 0;
  Future<void> Function()? onRead;
  int written = 0;

  @override
  final bool takesAll;
  @override
  String get id => 'caldav';
  @override
  final bool hasTime;
  @override
  final bool hasRepeat;
  @override
  bool get hasPriority => true;
  @override
  bool get hasLabels => true;

  String addList(String name) {
    final id = 'list${_next++}';
    stored[id] = {};
    names[id] = name;
    return id;
  }

  RemoteTask put(String list, TaskFields f, {String? id, String? taskId}) {
    id ??= 'r${_next++}';
    return stored[list]![id] = RemoteTask(
      id: id,
      uid: id,
      version: '${_next++}',
      fields: f,
      taskId: taskId,
    );
  }

  Iterable<RemoteTask> get all => stored.values.expand((l) => l.values);
  RemoteTask named(String title) =>
      all.firstWhere((t) => t.fields.title == title);

  @override
  Future<List<RemoteList>> lists() async => [
    for (final e in names.entries) RemoteList(e.key, e.value),
  ];
  @override
  Future<RemoteList?> createList(String name) async =>
      canCreateLists ? RemoteList(addList(name), name) : null;
  @override
  Future<void> renameList(String list, String name) async => names[list] = name;
  @override
  Future<RemoteChanges> changes(
    String list,
    Map<String, String> known,
    String? cursor,
  ) async {
    await onRead?.call();
    return (
      changed: [
        for (final t in stored[list]!.values)
          if (known[t.id] != t.version) t,
      ],
      present: stored[list]!.keys.toSet(),
      cursor: null,
    );
  }

  @override
  Future<RemoteTask?> read(String list, String id) async => stored[list]![id];
  @override
  Future<RemoteTask> create(String list, TaskFields f, String taskId) async {
    written++;
    return put(list, f, taskId: taskId);
  }

  @override
  Future<RemoteTask> update(
    String list,
    RemoteTask t,
    TaskFields f,
    Set<String> changed,
  ) async {
    written++;
    return put(list, f, id: t.id, taskId: t.taskId);
  }

  @override
  Future<RemoteTask> move(String from, String to, RemoteTask t) async {
    stored[from]!.remove(t.id);
    return stored[to]![t.id] = t;
  }

  @override
  Future<void> delete(String list, String id) async {
    deleted++;
    stored[list]!.remove(id);
  }
}

void main() {
  late AppStore store;
  late FakeService service;
  var now = DateTime(2026, 12, 22, 9);

  AppStore blank() => AppStore(
    storage: MemoryStorage(),
    clock: () => now,
    autoSync: false,
    saveDelay: Duration.zero,
  );

  setUp(() async {
    now = DateTime(2026, 12, 22, 9);
    store = blank();
    await store.load();
    store.startLocal();
    service = FakeService();
  });

  Future<BridgeCount> sync() => TaskBridge(store, service).run();

  test('an unchanged pair writes nothing', () async {
    store.addTask(content: 'Buy milk', labels: ['shop', 'home']);
    service.put(
      service.addList('Work'),
      TaskFields(title: 'Report', due: DateTime(2027, 1, 5), priority: 2),
    );
    await sync();
    expect(store.tasks.map((t) => t.title), ['Buy milk', 'Report']);
    expect(service.all, hasLength(2));
    final before = service.written;
    final again = await sync();
    expect(service.written, before);
    expect((again.sent, again.received), (0, 0));
  });

  test('edits to different fields on both sides are both kept', () async {
    final id = store.addTask(content: 'Buy milk');
    await sync();
    final r = service.named('Buy milk');
    service.put(
      service.names.keys.first,
      TaskFields(title: 'Buy milk', due: DateTime(2027, 1, 5)),
      id: r.id,
    );
    store.updateTask(id, {'content': 'Buy oat milk'});
    await sync();
    expect(store.task(id)!.due!.day, DateTime(2027, 1, 5));
    expect(service.named('Buy oat milk').fields.due, DateTime(2027, 1, 5));
  });

  test('the same field changed twice: this device wins', () async {
    final id = store.addTask(content: 'Buy milk');
    await sync();
    service.put(
      service.names.keys.first,
      const TaskFields(title: 'Buy tea'),
      id: service.named('Buy milk').id,
    );
    store.updateTask(id, {'content': 'Buy coffee'});
    await sync();
    expect(service.all.single.fields.title, 'Buy coffee');
    expect(store.task(id)!.title, 'Buy coffee');
  });

  test('deleting on either side deletes on the other', () async {
    final a = store.addTask(content: 'A');
    store.addTask(content: 'B');
    await sync();
    store.deleteTask(a);
    service.stored.values.first.remove(service.named('B').id);
    await sync();
    expect(store.tasks, isEmpty);
    expect(service.all, isEmpty);
  });

  test('a server that lost its data cannot empty the app', () async {
    for (var i = 0; i < 15; i++) {
      store.addTask(content: 'Task $i');
    }
    await sync();
    for (final l in service.stored.values) {
      l.clear();
    }
    await expectLater(sync(), throwsA(isA<IntegrationException>()));
    expect(store.tasks, hasLength(15));
    await expectLater(sync(), throwsA(isA<IntegrationException>()));
    expect(store.tasks, hasLength(15));
  });

  test('signing out during a sync deletes nothing on the server', () async {
    store.addTask(content: 'A');
    await sync();
    service.onRead = store.clear;
    await expectLater(sync(), throwsA(isA<SyncStopped>()));
    expect(service.all, hasLength(1));
    expect(store.module('caldav'), isEmpty);
  });

  test('finished tasks stay finished after the app forgets them', () async {
    final id = store.addTask(content: 'Old');
    await sync();
    store.completeTask(id);
    await sync();
    expect(service.named('Old').fields.done, isTrue);
    // The store only keeps the latest completed tasks.
    store.rememberCompleted([
      for (var i = 0; i < 650; i++)
        {
          'id': 'c$i',
          'content': 'x',
          'completed_at':
              '2027-01-01T00:00:${(i % 60).toString().padLeft(2, '0')}Z',
        },
    ]);
    expect(store.isCompleted(id), isFalse);
    await sync();
    expect(service.deleted, 0);
    expect(service.named('Old').fields.done, isTrue);
  });

  test('a repeat finished elsewhere moves to its next date', () async {
    final id = store.addFromQuickAdd(
      QuickAddParser(
        dates: store.dates,
        projects: store.projects,
        sections: store.allSections,
      ).parse('Water plants every day at 9am'),
    );
    final due = store.task(id)!.due!.date;
    await sync();
    final r = service.named('Water plants');
    expect(r.fields.repeat, 'FREQ=DAILY');
    service.put(
      service.names.keys.first,
      TaskFields(
        title: 'Water plants',
        due: r.fields.due,
        timed: true,
        repeat: 'FREQ=DAILY',
        done: true,
      ),
      id: r.id,
    );
    now = DateTime(2026, 12, 23, 10);
    await sync();
    expect(store.task(id)!.due!.date.isAfter(due), isTrue);
    expect(service.named('Water plants').fields.done, isFalse);
    expect(service.named('Water plants').fields.due, store.task(id)!.due!.date);
  });

  test('a rule Todoist cannot word is never overwritten', () async {
    final list = service.addList('Work');
    final r = service.put(
      list,
      TaskFields(
        title: 'Odd',
        due: DateTime(2027, 1, 5),
        repeat: 'FREQ=DAILY;COUNT=5',
      ),
    );
    await sync();
    final t = store.tasks.single;
    expect(t.due!.isRecurring, isFalse);
    store.updateTask(t.id, {'priority': 1});
    await sync();
    expect(service.stored[list]![r.id]!.fields.repeat, '?FREQ=DAILY;COUNT=5');
    expect((await sync()).sent, 0);
  });

  test('deleting a project here leaves the list on the server', () async {
    final p = store.addProject(name: 'Work');
    store.addTask(content: 'Report', projectId: p);
    await sync();
    store.deleteProject(p);
    await sync();
    await sync();
    expect(service.named('Report'), isNotNull);
    expect(store.projects.any((p) => p.name == 'Work'), isFalse);
  });

  test('new names of projects and lists are followed', () async {
    final p = store.addProject(name: 'Work');
    await sync();
    store.updateProject(p, {'name': 'Office'});
    await sync();
    expect(service.names.values, contains('Office'));
    final list = service.names.entries.firstWhere((e) => e.value == 'Office');
    service.names[list.key] = 'Studio';
    await sync();
    expect(store.project(p)!.name, 'Studio');
  });

  test('without the right to create lists the rest still syncs', () async {
    service.canCreateLists = false;
    service.addList('Inbox');
    store.addTask(content: 'A');
    store.addProject(name: 'Work');
    final done = await sync();
    expect(service.named('A'), isNotNull);
    expect(done.notes.single, contains('Work'));
  });

  test('a service that only follows its own lists gets nothing else', () async {
    service = FakeService(takesAll: false, hasTime: false, hasRepeat: false);
    final list = service.addList('My Tasks');
    service.put(
      list,
      TaskFields(title: 'From Google', due: DateTime(2027, 1, 5)),
    );
    store.addTask(content: 'Private');
    await sync();
    expect(service.all, hasLength(1));

    // It only knows days, so the time set here must survive.
    final t = store.tasks.firstWhere((t) => t.title == 'From Google');
    store.reschedule(t.id, DateTime(2027, 1, 5, 14), withTime: true);
    await sync();
    service.put(
      list,
      TaskFields(title: 'From Google', due: DateTime(2027, 1, 8)),
      id: service.all.single.id,
    );
    await sync();
    expect(store.task(t.id)!.due!.date, DateTime(2027, 1, 8, 14));
  });

  test('locked tasks reach the server unreadable and come back', () async {
    store
      ..vault = Vault.create()
      ..setSetting('lock_caldav', true);
    final id = store.addTask(content: 'Secret', description: 'plan');
    await sync();
    final r = service.all.single;
    expect(Vault.isSealed(r.fields.title), isTrue);
    expect(Vault.isSealed(r.fields.notes), isTrue);
    expect((await sync()).sent, 0);

    // Readable text typed in another app is taken over and then locked.
    service.put(
      service.names.keys.first,
      const TaskFields(title: 'Typed elsewhere'),
      id: r.id,
    );
    await sync();
    expect(store.task(id)!.title, 'Typed elsewhere');
    expect(Vault.isSealed(service.all.single.fields.title), isTrue);

    store.setSetting('lock_caldav', false);
    await sync();
    expect(service.all.single.fields.title, 'Typed elsewhere');
  });

  test('ids Todoist assigns later do not double anything', () async {
    final server = FakeTodoist();
    store = blank();
    await store.load();
    await store.signIn(TodoistApi('t', client: server.client));
    service.put(service.addList('Work'), const TaskFields(title: 'Report'));
    await sync();
    await store.sync();
    store.addTask(content: 'New');
    await store.sync();
    await sync();
    await store.sync();
    await sync();
    expect(service.all, hasLength(2));
    expect(store.tasks, hasLength(2));
    expect(server.entities['items'], hasLength(2));
  });

  test('removing Todoist tasks leaves the server alone', () async {
    final server = FakeTodoist();
    store = blank();
    await store.load();
    await store.signIn(TodoistApi('t', client: server.client));
    final work = store.addProject(name: 'Work');
    store.addTask(content: 'Report', projectId: work);
    store.addTask(content: 'Milk');
    await store.sync();
    await sync();
    await store.signOut();
    store.addTask(content: 'Mine');
    await sync();
    expect(service.all, hasLength(3));

    TaskBridge.release(store, store.removeTodoist());
    await sync();
    await sync();
    expect(service.deleted, 0);
    expect(service.all, hasLength(3));
    expect(store.tasks.single.title, 'Mine');
    // Someone else edits a copy, which does not bring it back.
    final milk = service.named('Milk');
    service.put('list0', const TaskFields(title: 'Oat milk'), id: milk.id);
    await sync();
    expect(store.tasks.single.title, 'Mine');

    // Back in Todoist, all of it is followed as before.
    await store.signIn(TodoistApi('t', client: server.client));
    await store.sync();
    await sync();
    await sync();
    expect(service.all, hasLength(3));
    expect(store.tasks, hasLength(3));
    expect(store.tasks.map((t) => t.title), contains('Oat milk'));
    store.deleteTask(store.tasks.firstWhere((t) => t.title == 'Report').id);
    await sync();
    expect(service.deleted, 1);
  });

  group('addresses', () {
    test('a password never travels without encryption', () {
      Uri at(String text) => CalDavAccount.address(text);
      expect('${at('cloud.example.com')}', 'https://cloud.example.com/');
      expect(at('http://192.168.1.4:8080/x').port, 8080);
      expect(at('http://100.101.2.3').host, '100.101.2.3');
      expect(
        () => at('http://example.com'),
        throwsA(isA<IntegrationException>()),
      );
      expect(
        () => at('http://172.40.0.1'),
        throwsA(isA<IntegrationException>()),
      );
      expect(
        () => at('ftp://example.com'),
        throwsA(isA<IntegrationException>()),
      );
      expect(() => at(''), throwsA(isA<IntegrationException>()));
    });

    test('a redirect to another site does not get the password', () async {
      final asked = <String>[];
      final dav = CalDav(
        const CalDavAccount(
          url: 'https://cloud.example.com',
          user: 'u',
          password: 'p',
        ),
        client: MockClient((r) async {
          asked.add(r.url.host);
          return http.Response(
            '',
            301,
            headers: {'location': 'https://evil.test/dav'},
          );
        }),
      );
      await expectLater(dav.lists(), throwsA(isA<IntegrationException>()));
      expect(asked.toSet(), {'cloud.example.com'});
    });
  });

  test('Nextcloud hands out an app password after the sign-in', () async {
    var polls = 0;
    final login = await NextcloudLogin.start(
      'cloud.example.com/index.php/apps/tasks',
      client: MockClient((r) async {
        if (r.url.path == '/index.php/login/v2') {
          return http.Response(
            '{"poll":{"token":"t","endpoint":"https://cloud.example.com/poll"},'
            '"login":"https://cloud.example.com/login/v2/flow/x"}',
            200,
          );
        }
        expect(r.bodyFields, {'token': 't'});
        return ++polls < 3
            ? http.Response('[]', 404)
            : http.Response(
                '{"server":"https://cloud.example.com","loginName":"sam",'
                '"appPassword":"app"}',
                200,
              );
      }),
    );
    final account = (await login.finish(pause: Duration.zero))!;
    expect(account.url, 'https://cloud.example.com/remote.php/dav/');
    expect((account.user, account.password), ('sam', 'app'));
    expect(CalDavAccount.decode(account.encode()).user, 'sam');
  });
}
