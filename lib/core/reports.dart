/// Numbers behind the Reports screen, without any interface.
library;

import 'dart:math';

/// How well focus time matched the plan, as the "Your valuation" card shows it.
class Valuation {
  const Valuation({required this.plannedMinutes, required this.focusedMinutes});

  /// Estimated rounds times the round length.
  final int plannedMinutes;
  final int focusedMinutes;

  /// Null without a plan: a percentage of nothing would be made up.
  int? get percent => plannedMinutes == 0
      ? null
      : min(100, (focusedMinutes / plannedMinutes * 100).round());

  int get stars => percent == null ? 0 : (percent! / 20).round();
}

class Achievement {
  const Achievement(this.title, this.detail, this.progress, this.target);
  final String title;
  final String detail;
  final int progress;
  final int target;
  bool get isUnlocked => progress >= target;
  double get ratio => (progress / target).clamp(0, 1).toDouble();
}

List<Achievement> achievements({
  required int rounds,
  required int focusMinutes,
  required int completedTasks,
  required int taskStreak,
  required int bestHabitStreak,
  required int bestDayMinutes,
}) => [
  Achievement('First round', 'Finish one focus round', rounds, 1),
  Achievement('Warmed up', 'Finish 25 rounds', rounds, 25),
  Achievement('Hundred rounds', 'Finish 100 rounds', rounds, 100),
  Achievement('Deep day', 'Focus 4 hours in one day', bestDayMinutes, 240),
  Achievement('Ten hours', 'Focus for 10 hours', focusMinutes, 600),
  Achievement('Hundred hours', 'Focus for 100 hours', focusMinutes, 6000),
  Achievement('Getting going', 'Complete 10 tasks', completedTasks, 10),
  Achievement('Clear desk', 'Complete 250 tasks', completedTasks, 250),
  Achievement('Thousand done', 'Complete 1,000 tasks', completedTasks, 1000),
  Achievement(
    'On a roll',
    'Reach the daily goal 7 days in a row',
    taskStreak,
    7,
  ),
  Achievement(
    'Unstoppable',
    'Reach the daily goal 30 days in a row',
    taskStreak,
    30,
  ),
  Achievement('Rooted', 'Keep a habit for 21 days', bestHabitStreak, 21),
];

/// A clean upper end for an axis with values up to [value].
int niceCeiling(int value) {
  if (value <= 0) return 60;
  for (final step in const [15, 30, 60, 90, 120, 180, 240, 360, 480, 600]) {
    if (value <= step) return step;
  }
  return (value / 120).ceil() * 120;
}
