import 'package:cadence/core/models.dart';
import 'package:cadence/data/storage.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/focus/focus_controller.dart';
import 'package:cadence/focus/habits.dart';
import 'package:cadence/services/demo.dart';
import 'package:cadence/services/notice_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;
  late AppStore store;
  late FocusController focus;

  setUp(() {
    now = DateTime(2026, 3, 4, 10);
    store = AppStore(
      storage: MemoryStorage(),
      clock: () => now,
      autoSync: false,
      saveDelay: Duration.zero,
    )..startDemo({...demoSeed(now), 'modules': <String, dynamic>{}});
    focus = FocusController(store);
  });
  tearDown(() => focus.dispose());

  void wait(int minutes) {
    now = now.add(Duration(minutes: minutes));
    focus.tick();
  }

  test('a pause does not count towards the interval', () {
    focus.start(taskId: 'd1');
    wait(10);
    focus.pause();
    wait(30);
    focus.resume();
    wait(5);
    expect(focus.active!.remaining(now), 10 * 60);
    expect(focus.active!.endsAt, DateTime(2026, 3, 4, 10, 55));
  });

  test('finishing records the time on the task and starts the break', () {
    final t = store.task('d1')!;
    final before = (focusSeconds: t.focusSeconds, focusCount: t.focusCount);
    focus.start(taskId: 'd1');
    wait(25);
    final after = store.task('d1')!;
    expect(after.focusSeconds - before.focusSeconds, 1500);
    expect(after.focusCount - before.focusCount, 1);
    expect(focus.active!.phase, FocusPhase.shortBreak);
    expect(focus.active!.isRunning, isTrue);
    expect(focus.sessions.single.completed, isTrue);
  });

  test('intervals that ran out while the app was closed are settled', () {
    focus.start(taskId: 'd1');
    now = now.add(const Duration(hours: 3));
    // A new controller stands for a fresh launch.
    final relaunched = FocusController(store);
    addTearDown(relaunched.dispose);
    expect(relaunched.sessions.single.seconds, 1500);
    expect(relaunched.active!.phase, FocusPhase.work);
    expect(relaunched.active!.round, 2);
    expect(relaunched.active!.isWaiting, isTrue);
  });

  test('the fourth round leads to a long break and a new cycle', () {
    for (var round = 1; round <= 4; round++) {
      expect(focus.active?.round ?? 1, round);
      focus.start();
      wait(25);
      expect(
        focus.active!.phase,
        round == 4 ? FocusPhase.longBreak : FocusPhase.shortBreak,
      );
      wait(round == 4 ? 15 : 5);
    }
    expect(focus.active!.round, 1);
  });

  test('strict presets refuse pausing and skipping', () {
    focus.savePreset(
      const FocusPreset(
        id: 'x',
        name: 'Strict',
        work: 20,
        short: 5,
        long: 10,
        strict: true,
      ),
    );
    focus.start();
    wait(5);
    focus
      ..pause()
      ..skip();
    expect(focus.active!.isRunning, isTrue);
    expect(focus.active!.plannedSeconds, 1200);
  });

  test('stopping early keeps the time but not a completed round', () {
    final before = store.task('d1')!.focusCount;
    focus.start(taskId: 'd1');
    wait(7);
    focus.stop();
    expect(focus.active, isNull);
    expect(focus.sessions.single.seconds, 420);
    expect(store.task('d1')!.focusCount, before);
  });

  test('upcoming ends follow automatic breaks', () {
    focus.start();
    expect(focus.upcoming().map((e) => (e.at, e.phase)), [
      (DateTime(2026, 3, 4, 10, 25), FocusPhase.work),
      (DateTime(2026, 3, 4, 10, 30), FocusPhase.shortBreak),
    ]);
  });

  group('habits', () {
    test('a streak skips days off and survives an unfinished today', () {
      // 4 March 2026 is a Wednesday.
      final habit = Habit(
        id: 'h',
        name: 'Gym',
        days: const {1, 3, 5},
        checks: {'2026-03-02': 1, '2026-02-27': 1, '2026-02-25': 1},
      );
      expect(habit.streak(now), 3);
      expect(
        habit.copyWith(checks: {...habit.checks, '2026-03-04': 1}).streak(now),
        4,
      );
      expect(habit.copyWith(checks: {'2026-02-27': 1}).streak(now), 0);
    });

    test('checking past the target clears the day', () {
      store.saveHabit(const Habit(id: 'h', name: 'Water', target: 2));
      store.checkHabit(store.habits.single, now);
      expect(store.habits.single.isDone(now), isFalse);
      store.checkHabit(store.habits.single, now);
      expect(store.habits.single.isDone(now), isTrue);
      store.checkHabit(store.habits.single, now);
      expect(store.habits.single.countOn(now), 0);
    });
  });

  group('notifications', () {
    test('cover focus, timed tasks and habits, soonest first', () {
      store.saveHabit(const Habit(id: 'h', name: 'Read', reminder: 20 * 60));
      focus.start(taskId: 'd1');
      final plan = planNotices(store, focus);
      expect(plan.first.title, 'Focus complete');
      expect(plan.first.at, DateTime(2026, 3, 4, 10, 25));
      expect(
        plan.any(
          (n) => n.title == 'Design review' && n.at == DateTime(2026, 3, 4, 13),
        ),
        isTrue,
      );
      expect(plan.where((n) => n.payload == 'habits'), hasLength(7));
      expect(plan.every((n) => n.at.isAfter(now)), isTrue);
      final times = [for (final n in plan) n.at];
      expect(times, [...times]..sort());
      expect({for (final n in plan) n.id}, hasLength(plan.length));
    });

    test('stay below the iOS limit and honour settings', () {
      for (var i = 0; i < 100; i++) {
        final id = store.addTask(content: 'T$i');
        store.reschedule(id, addDays(now, i + 1), withTime: true);
      }
      expect(planNotices(store, focus), hasLength(maxNotices));
      store.setSetting('auto_reminder', -1);
      expect(planNotices(store, focus), isEmpty);
    });
  });
}
