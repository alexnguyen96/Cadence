import 'package:cadence/core/reports.dart';
import 'package:test/test.dart';

void main() {
  test('without estimates there is no productivity to claim', () {
    const v = Valuation(plannedMinutes: 0, focusedMinutes: 90);
    expect(v.percent, isNull);
    expect(v.stars, 0);
  });

  test('productivity compares focus with the plan and stops at 100', () {
    const half = Valuation(plannedMinutes: 100, focusedMinutes: 50);
    expect((half.percent, half.stars), (50, 3));
    const over = Valuation(plannedMinutes: 50, focusedMinutes: 80);
    expect((over.percent, over.stars), (100, 5));
    const none = Valuation(plannedMinutes: 50, focusedMinutes: 0);
    expect((none.percent, none.stars), (0, 0));
  });

  test('achievements unlock exactly at their target', () {
    List<String> unlocked(int rounds) => [
      for (final a in achievements(
        rounds: rounds,
        focusMinutes: 0,
        completedTasks: 0,
        taskStreak: 0,
        bestHabitStreak: 0,
        bestDayMinutes: 0,
      ))
        if (a.isUnlocked) a.title,
    ];
    expect(unlocked(0), isEmpty);
    expect(unlocked(1), ['First round']);
    expect(unlocked(24), ['First round']);
    expect(unlocked(25), ['First round', 'Warmed up']);
  });

  test('the axis always reaches at least the largest value', () {
    for (var v = 0; v < 1500; v++) {
      expect(niceCeiling(v), greaterThanOrEqualTo(v));
    }
    expect(niceCeiling(0), 60);
    expect(niceCeiling(61), 90);
    expect(niceCeiling(601), 720);
  });
}
