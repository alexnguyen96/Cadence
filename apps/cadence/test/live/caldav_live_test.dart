@Tags(['live'])
library;

import 'dart:io';

import 'package:cadence/core/ical.dart';
import 'package:cadence/core/models.dart';
import 'package:cadence/core/quick_add.dart';
import 'package:cadence/core/vault.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/integrations/caldav.dart';
import 'package:cadence/integrations/task_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// Round trip against a real CalDAV server. Use an empty test account: the
/// lists it makes are not removed.
///
///   CALDAV_URL=http://127.0.0.1:5232 CALDAV_USER=a CALDAV_PASSWORD=b \
///     flutter test test/live/caldav_live_test.dart
void main() {
  final env = Platform.environment;
  final url = env['CALDAV_URL'];

  test(
    'two devices and another app share one server',
    () async {
      HttpOverrides.global = null;
      final account = CalDavAccount(
        url: url!,
        user: env['CALDAV_USER']!,
        password: env['CALDAV_PASSWORD']!,
      );
      final now = DateTime.now();
      Future<AppStore> device() async {
        final s = AppStore(
          storage: MemoryStorage(),
          autoSync: false,
          saveDelay: Duration.zero,
        );
        await s.load();
        return s..startLocal();
      }

      final phone = await device();
      final server = CalDav(account);
      Future<BridgeCount> sync(AppStore s) =>
          TaskBridge(s, CalDav(account)).run();
      void add(String text) => phone.addFromQuickAdd(
        QuickAddParser(
          dates: phone.dates,
          projects: phone.projects,
          sections: phone.allSections,
        ).parse(text),
      );
      Task find(AppStore s, String title) =>
          s.tasks.firstWhere((t) => t.title == title);

      add('Water plants every monday 9am #Garden @home p1');
      add('Buy milk');
      final parent = find(phone, 'Buy milk');
      phone.addTask(content: 'Oat milk', parentId: parent.id);
      add('Rent every 1st #Money');
      final first = await sync(phone);
      expect(first.sent, 4);
      expect(first.notes, isEmpty);
      final second = await sync(phone);
      expect((second.sent, second.received), (0, 0));

      // A second device starts empty and gets everything.
      final tablet = await device();
      await sync(tablet);
      expect(tablet.tasks, hasLength(4));
      final plants = find(tablet, 'Water plants');
      expect(plants.due!.isRecurring, isTrue);
      expect(plants.due!.hasTime, isTrue);
      expect(plants.priority, 1);
      expect(plants.labels, ['home']);
      expect(tablet.project(plants.projectId)!.name, 'Garden');
      expect(find(tablet, 'Rent').due!.isRecurring, isTrue);
      expect(find(tablet, 'Oat milk').parentId, find(tablet, 'Buy milk').id);
      expect((await sync(tablet)).sent, 0);

      // Different fields changed on both devices are both kept.
      final milk = find(phone, 'Buy milk').id;
      phone.updateTask(milk, {'content': 'Buy bread'});
      tablet.updateTask(find(tablet, 'Buy milk').id, {'priority': 2});
      await sync(phone);
      await sync(tablet);
      await sync(phone);
      for (final s in [phone, tablet]) {
        final t = find(s, 'Buy bread');
        expect(t.priority, 2, reason: '${identical(s, phone)}');
      }

      // Another app edits the same file and adds its own property.
      final lists = await server.lists();
      final inbox = lists.firstWhere((l) => l.name == 'Inbox');
      final raw = (await server.changes(
        inbox.id,
        const {},
        null,
      )).changed.firstWhere((t) => t.fields.title == 'Buy bread');
      (raw.handle! as ICal).todo!.set('X-OTHER-APP', 'kept');
      await server.update(
        inbox.id,
        raw,
        TaskFields(due: DateTime(now.year + 1, 3, 4), notes: 'From elsewhere'),
        {'due', 'notes'},
      );
      await sync(phone);
      expect(find(phone, 'Buy bread').due!.day, DateTime(now.year + 1, 3, 4));
      expect(find(phone, 'Buy bread').description, 'From elsewhere');
      phone.updateTask(milk, {'priority': 1});
      await sync(phone);
      final after = (await server.changes(
        inbox.id,
        const {},
        null,
      )).changed.firstWhere((t) => t.fields.title == 'Buy bread');
      expect((after.handle! as ICal).todo!['X-OTHER-APP']!.value, 'kept');

      // Moving, finishing, reopening, repeating and deleting.
      phone.moveTask(
        find(phone, 'Oat milk').id,
        projectId: phone.projects.firstWhere((p) => p.name == 'Money').id,
      );
      phone.completeTask(milk);
      phone.completeTask(find(phone, 'Water plants').id);
      await sync(phone);
      await sync(tablet);
      expect(tablet.tasks.any((t) => t.title == 'Buy bread'), isFalse);
      expect(tablet.recentlyCompleted.first.title, 'Buy bread');
      expect(tablet.project(find(tablet, 'Oat milk').projectId)!.name, 'Money');
      expect(
        find(tablet, 'Water plants').due!.date,
        find(phone, 'Water plants').due!.date,
      );
      tablet.deleteTask(find(tablet, 'Rent').id);
      await sync(tablet);
      await sync(phone);
      expect(phone.tasks.any((t) => t.title == 'Rent'), isFalse);
      expect((await sync(phone)).sent, 0);

      // Locked, the server only holds text it cannot read.
      final key = Vault.create();
      phone
        ..vault = key
        ..setSetting('lock_caldav', true);
      await sync(phone);
      final names = (await server.lists()).map((l) => l.name);
      expect(names.where((n) => n == 'Garden' || n == 'Money'), isEmpty);
      for (final l in await server.lists()) {
        for (final t in (await server.changes(l.id, const {}, null)).changed) {
          expect(Vault.isSealed(t.fields.title), isTrue);
        }
      }
      tablet.vault = key;
      phone.updateTask(find(phone, 'Oat milk').id, {'content': 'Soy milk'});
      await sync(phone);
      await sync(tablet);
      expect(find(tablet, 'Soy milk'), isNotNull);
      server.close();
    },
    skip: url == null ? 'Set CALDAV_URL to run this' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
