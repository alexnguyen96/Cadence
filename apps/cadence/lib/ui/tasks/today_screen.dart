import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../common/app_scope.dart';
import '../common/art.dart';
import '../calendar/calendar_items.dart';
import '../calendar/calendar_view.dart' show EventRow, rescheduleAll;
import '../common/format.dart';
import '../common/kit.dart';
import 'quick_add.dart';
import 'search_screen.dart';
import 'task_list.dart';
import 'task_row.dart';
import '../common/theme.dart';

class TodayScreen extends StatefulWidget {
  const TodayScreen({super.key});
  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  final _selection = Selection();
  bool _showDone = false;

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final hub = context.app.calendars;
    final today = store.today;
    final overdue = store.overdueTasks;
    final tasks = store.tasksOn(today);
    final done = [
      for (final t in store.recentlyCompleted)
        if (t.completedAt != null && dateOnly(t.completedAt!) == today) t,
    ];
    final finished = store.completedOn(today);
    final minutes = tasks.fold(0, (sum, t) => sum + (t.durationMinutes ?? 0));
    final empty = overdue.isEmpty && tasks.isEmpty;

    return ListenableBuilder(
      listenable: _selection,
      builder: (context, _) => Screen(
        title: TwoTone('Today’s', 'work'),
        subtitle:
            '${weekdayNames[today.weekday - 1]} ${shortDate(today)}'
            '${tasks.isEmpty ? '' : ', ${plural(tasks.length, 'task')}'}'
            '${minutes == 0 ? '' : ', ${duration(minutes)} planned'}',
        onRefresh: store.isSignedIn ? store.sync : null,
        actions: [
          QuietIcon(
            LucideIcons.search,
            label: 'Search',
            onPressed: () => push(context, const SearchScreen()),
          ),
          QuietIcon(
            LucideIcons.listChecks,
            label: 'Select tasks',
            selected: _selection.isActive,
            onPressed: tasks.isEmpty && overdue.isEmpty
                ? null
                : () => _selection.isActive
                      ? _selection.clear()
                      : _selection.begin((overdue + tasks).first.id),
          ),
        ],
        bottom: SelectionBar(
          _selection,
          all: () => (overdue + tasks).map((t) => t.id),
        ),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Screen.side),
            sliver: SliverToBoxAdapter(
              child: _DayCard(
                done: finished,
                goal: store.dailyGoal,
                left: tasks.length + overdue.length,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: ListenableBuilder(
              listenable: hub,
              builder: (context, _) {
                final events = CalendarItems(store, hub).eventsOn(today);
                return Padding(
                  padding: const EdgeInsets.only(left: 8, top: 8),
                  child: Column(
                    children: [for (final e in events) EventRow(e)],
                  ),
                );
              },
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.only(left: 8, right: 12),
            sliver: TaskSliver(
              selection: _selection,
              showDay: false,
              onDrop: (id, block, order, index) {
                if (block == 'overdue') return;
                // A task dropped from Overdue becomes one for today.
                if (store.task(id)?.due?.day != today) {
                  store.reschedule(id, today);
                }
                store.reorderToday(order, index);
              },
              blocks: [
                if (overdue.isNotEmpty)
                  TaskBlock(
                    id: 'overdue',
                    tasks: overdue,
                    header: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Heading(
                        'Over',
                        'due',
                        trailing: PlusAction(
                          'Reschedule',
                          icon: LucideIcons.calendarClock,
                          onPressed: () => rescheduleAll(context, overdue),
                        ),
                      ),
                    ),
                  ),
                TaskBlock(
                  id: 'today',
                  tasks: tasks,
                  header: overdue.isEmpty || tasks.isEmpty
                      ? const SizedBox(height: 8)
                      : const Padding(
                          padding: EdgeInsets.only(left: 12),
                          child: Heading('For', 'today'),
                        ),
                ),
              ],
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Screen.side),
            sliver: SliverList.list(
              children: [
                if (empty)
                  EmptyState(
                    art: finished > 0 ? 'garden' : 'sitting',
                    first: finished > 0 ? 'All' : 'A clear',
                    second: finished > 0 ? 'done' : 'day',
                    body: finished > 0
                        ? 'You finished ${plural(finished, 'task')} today. Enjoy the rest.'
                        : 'Nothing is planned for today.',
                    action: 'Add task',
                    onAction: () => showQuickAdd(context, day: today),
                  )
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PlusAction(
                      'Add task',
                      onPressed: () => showQuickAdd(context, day: today),
                    ),
                  ),
                if (done.isNotEmpty)
                  Heading(
                    'Done',
                    'today',
                    count: done.length,
                    trailing: QuietIcon(
                      _showDone
                          ? LucideIcons.chevronUp
                          : LucideIcons.chevronDown,
                      label: _showDone
                          ? 'Hide completed tasks'
                          : 'Show completed tasks',
                      onPressed: () => setState(() => _showDone = !_showDone),
                    ),
                  ),
                if (_showDone)
                  for (final t in done) DoneRow(t, key: ValueKey(t.id)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A finished task with a way to bring it back.
class DoneRow extends StatelessWidget {
  const DoneRow(this.task, {super.key});
  final Task task;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    // Repeating tasks leave a record under their own id; the task itself
    // is still open at its next date.
    final repeats = task.raw['task_id'] != null;
    return Line(
      title: plain(task.title),
      subtitle: [
        store.project(task.projectId)?.name ?? 'Inbox',
        if (task.completedAt != null) context.time(task.completedAt!),
      ].join(', '),
      icon: LucideIcons.circleCheck,
      iconColor: context.ink.body,
      trailing: repeats
          ? null
          : QuietIcon(
              LucideIcons.undo2,
              label: 'Reopen task',
              color: context.ink.body,
              onPressed: () => store.uncompleteTask(task.id, item: task.raw),
            ),
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({required this.done, required this.goal, required this.left});
  final int done;
  final int goal;
  final int left;

  @override
  Widget build(BuildContext context) {
    final focus = context.app.focus;
    return LineCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          Expanded(
            child: ListenableBuilder(
              listenable: focus,
              builder: (context, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Fact(LucideIcons.check, '$done of $goal done'),
                  const Gap(6),
                  _Fact(LucideIcons.circle, '$left to go'),
                  const Gap(6),
                  _Fact(
                    LucideIcons.timer,
                    '${duration(focus.secondsOn(context.store.today) ~/ 60)} focused',
                  ),
                ],
              ),
            ),
          ),
          const Art('sitting', height: 104),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 15, color: context.ink.accent),
      const SizedBox(width: 9),
      Flexible(child: Text(text, style: context.type.bodySmall)),
    ],
  );
}
