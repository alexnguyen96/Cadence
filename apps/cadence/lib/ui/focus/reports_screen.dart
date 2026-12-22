import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../core/reports.dart';
import '../../focus/habits.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../tasks/history_screen.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../common/theme.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  bool _week = true;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final focus = context.app.focus;
    return ListenableBuilder(
      listenable: focus,
      builder: (context, _) {
        final today = store.today;
        final from = _week ? addDays(today, -6) : today;
        final sessions = focus.between(from, addDays(today, 1)).toList();
        final focused = sessions.fold(0, (sum, s) => sum + s.seconds) ~/ 60;
        // Estimates of what was worked on, plus what is still planned.
        final ids = {
          for (final s in sessions) ?s.taskId,
          for (final t in store.overdueTasks + store.tasksOn(today)) t.id,
        };
        final planned = ids.fold(
          0,
          (sum, id) =>
              sum + (store.task(id)?.estimate ?? 0) * focus.preset.work,
        );
        final value = Valuation(
          plannedMinutes: planned,
          focusedMinutes: focused,
        );
        final done = [
          for (var i = 0; i <= daysBetween(from, today); i++)
            store.completedOn(addDays(from, i)),
        ].fold(0, (a, b) => a + b);
        final byProject = <String?, int>{};
        for (final s in sessions) {
          byProject[s.projectId] = (byProject[s.projectId] ?? 0) + s.seconds;
        }
        final projects = byProject.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final top = projects.isEmpty ? 1 : projects.first.value;
        final distractions = sessions.fold(0, (sum, s) => sum + s.distractions);
        final prizes = _achievements(context);
        final next = prizes.where((a) => !a.isUnlocked).toList()
          ..sort((a, b) => b.ratio.compareTo(a.ratio));

        return Screen(
          title: const TwoTone('Productive', 'days'),
          children: [
            Segments<bool>(
              value: _week,
              options: const {false: 'Today', true: 'Last 7 days'},
              onChanged: (v) => setState(() => _week = v),
            ),
            const Gap(16),
            LineCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TwoTone(
                    'Your',
                    'valuation',
                    style: context.type.headlineMedium,
                  ),
                  const Gap(12),
                  _Row(LucideIcons.check, 'Completed', plural(done, 'task')),
                  _Row(LucideIcons.clock, 'Focused time', duration(focused)),
                  _Row(
                    LucideIcons.hourglass,
                    'Planned time',
                    planned == 0 ? 'No estimates' : duration(planned),
                  ),
                  if (distractions > 0)
                    _Row(LucideIcons.zap, 'Distractions', '$distractions'),
                  const Gap(10),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        value.percent == null
                            ? 'Productivity: add estimates to see it'
                            : 'Productivity: ${value.percent}%',
                        style: context.type.titleMedium,
                      ),
                      if (value.percent != null) Stars(value.stars),
                    ],
                  ),
                ],
              ),
            ),
            const Heading('Focus this', 'week'),
            WeekBars(
              days: [
                for (var i = 6; i >= 0; i--)
                  (
                    day: addDays(today, -i),
                    minutes: focus.secondsOn(addDays(today, -i)) ~/ 60,
                  ),
              ],
            ),
            if (projects.isNotEmpty) const Heading('Time by', 'project'),
            for (final e in projects)
              _ProjectBar(
                project: store.project(e.key),
                name: e.key == null
                    ? 'No task'
                    : store.project(e.key)?.name ?? 'Deleted project',
                minutes: max(1, e.value ~/ 60),
                share: e.value / top,
              ),
            const Heading('Your', 'goals'),
            _Goal('Today', store.completedOn(today), store.dailyGoal),
            _Goal('Last 7 days', _lastSeven(context), store.weeklyGoal),
            if (store.isSignedIn && store.user['karma'] != null)
              Line(
                title: 'Todoist karma',
                icon: LucideIcons.gauge,
                trailing: Text(
                  '${(store.user['karma'] as num).round()}',
                  style: context.type.titleSmall,
                ),
              ),
            if (next.isNotEmpty) ...[
              const Heading('Next', 'achievement'),
              _Prize(next.first),
            ],
            PlusAction(
              'All achievements (${prizes.where((a) => a.isUnlocked).length} of ${prizes.length})',
              icon: LucideIcons.trophy,
              onPressed: () => showSheet<void>(
                context,
                (_) => SheetBody(
                  title: 'Your',
                  second: 'achievements',
                  children: [for (final a in prizes) _Prize(a)],
                ),
                tall: true,
              ),
            ),
            PlusAction(
              'Completed tasks',
              icon: LucideIcons.history,
              onPressed: () => push(context, const HistoryScreen()),
            ),
          ],
        );
      },
    );
  }

  static int _lastSeven(BuildContext context) {
    final store = context.store;
    var sum = 0;
    for (var i = 0; i < 7; i++) {
      sum += store.completedOn(addDays(store.today, -i));
    }
    return sum;
  }

  static List<Achievement> _achievements(BuildContext context) {
    final store = context.store;
    final focus = context.app.focus;
    final perDay = <DateTime, int>{};
    for (final s in focus.sessions) {
      final day = dateOnly(s.start);
      perDay[day] = (perDay[day] ?? 0) + s.seconds;
    }
    var streak = 0;
    for (var i = 0; i < 60; i++) {
      final reached =
          store.completedOn(addDays(store.today, -i)) >= store.dailyGoal;
      if (reached) {
        streak++;
      } else if (i > 0) {
        break;
      }
    }
    final remote =
        ((store.stats['goals'] as Map?)?['current_daily_streak']
            as Map?)?['count'];
    return achievements(
      rounds: focus.sessions.where((s) => s.completed).length,
      focusMinutes: perDay.values.fold(0, (a, b) => a + b) ~/ 60,
      completedTasks:
          (store.stats['completed_count'] as num?)?.toInt() ??
          store.recentlyCompleted.length,
      taskStreak: max(streak, (remote as num?)?.toInt() ?? 0),
      bestHabitStreak: store.habits.fold(
        0,
        (best, h) => max(best, h.streak(store.today)),
      ),
      bestDayMinutes: perDay.values.fold(0, max) ~/ 60,
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.icon, this.label, this.value);
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 15, color: context.ink.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: context.type.bodySmall)),
          Text(
            value,
            style: context.type.bodySmall?.copyWith(color: context.ink.ink),
          ),
        ],
      ),
    ),
  );
}

/// Seven columns of focus minutes. Tap a day for its exact time.
class WeekBars extends StatefulWidget {
  const WeekBars({super.key, required this.days});
  final List<({DateTime day, int minutes})> days;
  @override
  State<WeekBars> createState() => _WeekBarsState();
}

class _WeekBarsState extends State<WeekBars> {
  int? _picked;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final days = widget.days;
    final top = niceCeiling(days.fold(0, (m, d) => max(m, d.minutes)));
    final total = days.fold(0, (sum, d) => sum + d.minutes);
    const plot = 130.0;
    final picked = _picked ?? days.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${friendlyDay(days[picked].day, days.last.day)}: '
          '${duration(days[picked].minutes)}. '
          'All week: ${duration(total)}.',
          style: context.type.bodySmall,
        ),
        const Gap(14),
        Stack(
          children: [
            // Hairlines at the top, the middle and the baseline.
            for (final f in const [0.0, .5, 1.0])
              Positioned(
                top: plot * f,
                left: 0,
                right: 44,
                child: Container(height: 1, color: c.line),
              ),
            for (final f in const [0.0, .5])
              Positioned(
                top: plot * f - 7,
                right: 0,
                width: 40,
                child: ExcludeSemantics(
                  child: Text(
                    top * (1 - f) >= 60 && top * (1 - f) % 60 == 0
                        ? '${top * (1 - f) ~/ 60} hr'
                        : '${(top * (1 - f)).round()} m',
                    textAlign: TextAlign.right,
                    textScaler: TextScaler.noScaling,
                    style: context.type.labelSmall,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 44),
              child: Row(
                children: [
                  for (final (i, d) in days.indexed)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == picked,
                        label:
                            '${weekdayNames[d.day.weekday - 1]}'
                            '${i == days.length - 1 ? ', today so far' : ''}, '
                            '${duration(d.minutes)}',
                        excludeSemantics: true,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _picked = i),
                          child: Column(
                            children: [
                              SizedBox(
                                height: plot,
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: AnimatedContainer(
                                    duration: Motion.of(context, Motion.move),
                                    curve: Motion.curve,
                                    width: 18,
                                    height: d.minutes == 0
                                        ? 0
                                        : max(3, plot * d.minutes / top),
                                    decoration: BoxDecoration(
                                      color: i == picked ? c.ink : c.faint,
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(4),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const Gap(6),
                              Text(
                                i == days.length - 1
                                    ? 'Today'
                                    : weekdayShort(d.day),
                                maxLines: 1,
                                textScaler: MediaQuery.textScalerOf(context)
                                    .clamp(maxScaleFactor: 1.2),
                                style: context.type.labelSmall?.copyWith(
                                  color: i == picked ? c.ink : c.body,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ProjectBar extends StatelessWidget {
  const _ProjectBar({
    required this.project,
    required this.name,
    required this.minutes,
    required this.share,
  });
  final Project? project;
  final String name;
  final int minutes;
  final double share;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Row(
            children: [
              Icon(LucideIcons.hash, size: 14, color: projectColor(project)),
              const SizedBox(width: 8),
              Expanded(child: Text(name, style: context.type.bodyMedium)),
              Text(duration(minutes), style: context.type.labelMedium),
            ],
          ),
          const Gap(6),
          LayoutBuilder(
            builder: (context, box) => Align(
              alignment: Alignment.centerLeft,
              child: Container(
                width: max(4, box.maxWidth * share),
                height: 8,
                decoration: BoxDecoration(
                  color: context.ink.ink,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(4),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Goal extends StatelessWidget {
  const _Goal(this.label, this.done, this.goal);
  final String label;
  final int done;
  final int goal;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: context.type.bodyMedium)),
              Text('$done of $goal', style: context.type.labelMedium),
              if (goal > 0 && done >= goal) ...[
                const SizedBox(width: 6),
                Icon(
                  LucideIcons.circleCheck,
                  size: 15,
                  color: context.ink.accent,
                  semanticLabel: 'Reached',
                ),
              ],
            ],
          ),
          const Gap(6),
          LinearProgressIndicator(
            value: goal <= 0 ? 0 : (done / goal).clamp(0, 1),
            minHeight: 5,
          ),
        ],
      ),
    ),
  );
}

class _Prize extends StatelessWidget {
  const _Prize(this.item);
  final Achievement item;

  @override
  Widget build(BuildContext context) => Line(
    leading: IconTile(
      item.isUnlocked ? LucideIcons.trophy : LucideIcons.lock,
      color: item.isUnlocked ? context.ink.accent : context.ink.body,
    ),
    title: item.title,
    subtitle: item.detail,
    trailing: Text(
      item.isUnlocked
          ? 'Done'
          : '${min(item.progress, item.target)}/${item.target}',
      style: context.type.labelMedium,
    ),
  );
}
