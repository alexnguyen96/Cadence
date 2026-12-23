import 'package:cadence/core/date_parser.dart';
import 'package:cadence/core/quick_add.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/data/todoist_api.dart';
import 'package:cadence/focus/focus_controller.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/services/app_lock.dart';
import 'package:cadence/services/notice_plan.dart';
import 'package:cadence/services/secrets.dart';
import 'package:cadence/services/services.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_google.dart';
import 'support/fake_todoist.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('App lock', () {
    late DateTime now;
    late AppStore store;
    late AppLock lock;
    var owner = true;
    var asked = 0;
    setUp(() async {
      now = DateTime(2026, 3, 4, 10);
      owner = true;
      asked = 0;
      store = AppStore(
        storage: MemoryStorage(),
        clock: () => now,
        autoSync: false,
        saveDelay: Duration.zero,
      );
      await store.load();
      store.startLocal();
      lock = AppLock(
        store,
        ask: (_) async {
          asked++;
          return owner;
        },
      );
    });

    void away(Duration time) {
      lock.left();
      now = now.add(time);
      lock.returned();
    }

    test('stays open until it is switched on', () async {
      lock.start();
      away(const Duration(days: 1));
      expect(lock.isLocked, isFalse);
      expect(await lock.setOn(true), isTrue);
      expect(lock.isLocked, isFalse);
      away(Duration.zero);
      expect(lock.isLocked, isTrue);
    });

    test('is closed after a launch and opens only for the owner', () async {
      await lock.setOn(true);
      lock.start();
      expect(lock.isLocked, isTrue);
      owner = false;
      expect(await lock.unlock(), isFalse);
      expect(lock.isLocked, isTrue);
      owner = true;
      expect(await lock.unlock(), isTrue);
      expect(lock.isLocked, isFalse);
    });

    test('waits for the chosen time', () async {
      await lock.setOn(true);
      store.setSetting('lock_after', 15);
      away(const Duration(minutes: 14));
      expect(lock.isLocked, isFalse);
      away(const Duration(minutes: 15));
      expect(lock.isLocked, isTrue);
    });

    test('nobody else can switch it off', () async {
      await lock.setOn(true);
      owner = false;
      expect(await lock.setOn(false), isFalse);
      expect(lock.isOn, isTrue);
      expect(asked, 2);
    });
  });

  group('Hidden notifications', () {
    test('contain no title', () async {
      final now = DateTime(2026, 3, 4, 10);
      final store = AppStore(
        storage: MemoryStorage(),
        clock: () => now,
        autoSync: false,
        saveDelay: Duration.zero,
      );
      await store.load();
      store.startLocal();
      final focus = FocusController(store);
      store.addTask(
        content: 'Clinic results',
        date: DateParser(now: now).parse('today 15:00'),
        reminders: const [ReminderSpec.before(30)],
      );
      expect('${planNotices(store, focus)}', contains('Clinic'));
      store.setSetting('hide_notices', true);
      final hidden = planNotices(store, focus);
      expect(hidden, isNotEmpty);
      expect('$hidden', isNot(contains('Clinic')));
    });
  });

  group('Leaving', () {
    late MemoryStorage storage;
    late MemorySecrets secrets;
    late Services app;
    setUp(() async {
      for (final name in [
        'xyz.luan/audioplayers.global',
        'xyz.luan/audioplayers',
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(name), (_) async => null);
      }
      storage = MemoryStorage();
      secrets = MemorySecrets();
      app = Services(storage: storage, secrets: secrets);
      await app.store.load();
      app.startLocal();
      app.store.addTask(content: 'Secret plan');
      app.events.merge(
        'google',
        const CalendarInfo(id: 'me', name: 'Mine', color: 1),
        (
          events: [
            CalendarEvent(
              id: 'a',
              calendarId: 'me',
              title: 'Dentist',
              start: DateTime(2026, 3, 5, 9),
              end: DateTime(2026, 3, 5, 10),
            ),
          ],
          gone: const <String>{},
          isFull: true,
          from: null,
          to: null,
          cursor: null,
        ),
      );
      await app.createVault();
      await storage.write('backup-3', app.exportBackup());
      await app.saveNow();
    });

    test('leaving keeps events, the key and the daily backups', () async {
      await app.leave();
      await app.saveNow();
      expect(app.store.mode, 'signed_out');
      expect(app.events.count('google'), 1);
      expect(await secrets.read(Secret.vault), isNotNull);
      expect(await app.backups(), hasLength(1));
      expect(storage.files['state'], isNot(contains('Secret plan')));
    });

    test('signing out of Todoist keeps the tasks but not the token', () async {
      final server = FakeTodoist();
      await app.store.signIn(TodoistApi('t', client: server.client));
      await app.store.sync();
      await secrets.write(Secret.todoist, 'token');
      await app.signOut();
      expect(app.store.tasks.single.title, 'Secret plan');
      expect(await secrets.read(Secret.todoist), isNull);
      expect(await secrets.read(Secret.vault), isNotNull);

      await app.removeTodoist();
      expect(app.store.tasks, isEmpty);
      expect(app.events.count('google'), 1);
      expect(storage.files['state'], isNot(contains('Secret plan')));
      expect(server.item('Secret plan')['is_deleted'], isNull);
    });

    test('erasing leaves nothing readable behind', () async {
      expect('${storage.files}', contains('Secret plan'));
      expect('${storage.files}', contains('Dentist'));
      await app.eraseAll();
      expect('${storage.files}', isNot(contains('Secret plan')));
      expect('${storage.files}', isNot(contains('Dentist')));
      for (final secret in Secret.values) {
        expect(await secrets.read(secret), isNull, reason: secret.name);
      }
      expect(app.store.vault, isNull);
    });
  });
}
