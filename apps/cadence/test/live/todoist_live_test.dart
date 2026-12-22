@Tags(['live'])
library;

import 'dart:io';

import 'package:cadence/core/models.dart';
import 'package:cadence/core/quick_add.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/data/todoist_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// Round trip against a real account. It only touches tasks it creates and
/// deletes them at the end.
///
///   TODOIST_TOKEN_FILE=/path/to/token flutter test test/live
void main() {
  final path = Platform.environment['TODOIST_TOKEN_FILE'];

  test(
    'a full round trip with Todoist',
    () async {
      HttpOverrides.global = null;
      final token = File(path!).readAsStringSync().trim();
      var now = DateTime.now();
      AppStore open() => AppStore(
        storage: MemoryStorage(),
        clock: () => now,
        autoSync: false,
        saveDelay: Duration.zero,
      );
      final phone = open();
      await phone.load();
      await phone.signIn(TodoistApi(token));
      final other = open();
      await other.load();
      await other.signIn(TodoistApi(token));

      final tag = 'cadence-live-${now.millisecondsSinceEpoch}';
      Iterable<Task> mine(AppStore s) =>
          s.tasks.where((t) => t.content.contains(tag));
      final baseline = phone.tasks.length;
      Future<void> settle() async {
        now = now.add(const Duration(seconds: 10));
        await phone.sync();
        await other.sync();
      }

      try {
        final parser = QuickAddParser(
          dates: phone.dates,
          projects: phone.projects,
        );
        final a = phone.addFromQuickAdd(
          parser.parse(
            '$tag a tomorrow 4pm for 45min {dec 31} p1 !10 min before',
          ),
        );
        final b = phone.addFromQuickAdd(
          parser.parse('$tag b every 3rd friday at 5pm'),
        );
        final child = phone.addTask(content: '$tag child', parentId: a);
        phone.addComment(taskId: a, content: 'note');
        final expected = phone.task(b)!.due!.date;
        await settle();

        expect(phone.pendingCount, 0);
        expect(phone.issues.map((i) => i.message), isEmpty);
        expect(mine(other), hasLength(3), reason: 'the other device sees them');
        expect(phone.task(a)!.priority, 1);
        expect(phone.task(a)!.durationMinutes, 45);
        expect(phone.task(a)!.deadline!.day, 31);
        expect(phone.remindersOf(a), hasLength(1));
        expect(phone.task(child)!.parentId, phone.task(a)!.id);
        expect(phone.task(b)!.due!.date, expected, reason: 'parsers agree');
        final onOther = mine(other).firstWhere((t) => t.content == '$tag a');
        expect(other.commentsOf(taskId: onOther.id).single.content, 'note');

        phone.completeTask(b);
        final predicted = phone.task(b)!.due!.date;
        other.updateTask(onOther.id, {'content': '$tag a2'});
        await settle();
        await settle();
        expect(phone.task(b)!.due!.date, predicted, reason: 'same next date');
        expect(phone.task(a)!.content, '$tag a2');

        phone.reschedule(b, addDays(predicted, 3));
        await settle();
        expect(phone.task(b)!.due!.isRecurring, isTrue);
        expect(
          dateOnly(phone.task(b)!.due!.date),
          dateOnly(addDays(predicted, 3)),
        );

        final undo = phone.completeTask(a)!;
        await settle();
        expect(mine(other).where((t) => t.content == '$tag a2'), isEmpty);
        phone.undo(undo);
        await settle();
        expect(mine(other).where((t) => t.content == '$tag a2'), hasLength(1));
      } finally {
        for (final t in mine(phone).toList()) {
          if (phone.task(t.id) != null) phone.deleteTask(t.id);
        }
        await settle();
        await settle();
        expect(mine(phone), isEmpty);
        expect(mine(other), isEmpty);
        expect(phone.tasks.length, baseline);
      }
    },
    skip: path == null ? 'Set TODOIST_TOKEN_FILE to run' : false,
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
