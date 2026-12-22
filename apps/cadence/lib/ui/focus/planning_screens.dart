import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../common/app_scope.dart';
import '../tasks/board.dart';
import '../calendar/calendar_items.dart' show DragCard;
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../tasks/task_actions.dart';
import '../tasks/task_detail.dart' show taskStatuses;
import '../common/theme.dart';
import '../common/paper.dart';

PreferredSizeWidget _bar(BuildContext context, String first, String second) =>
    AppBar(
      toolbarHeight: 52,
      titleSpacing: 0,
      leading: QuietIcon(
        LucideIcons.chevronLeft,
        label: 'Back',
        size: 24,
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      title: TwoTone(first, second, style: context.type.titleLarge),
    );

/// To do, Doing, Waiting. The status is kept on this device.
class StatusBoardScreen extends StatelessWidget {
  const StatusBoardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final tasks = store.tasks.where((t) => !t.isUncompletable).toList()
      ..sort(store.compareDay);
    return Scaffold(
      appBar: _bar(context, 'Status', 'board'),
      body: Board(
        columns: [
          for (final s in taskStatuses.entries)
            BoardColumn(
              id: s.key,
              title: s.value,
              // Everything starts as "To do", so that column stays short.
              tasks: tasks
                  .where((t) => t.status == s.key)
                  .where(
                    (t) =>
                        s.key != 'todo' ||
                        t.due != null &&
                            !t.due!.day.isAfter(addDays(store.today, 7)),
                  )
                  .take(100)
                  .toList(),
              onDrop: (id) => store.setLocal(id, {'status': s.key}),
            ),
        ],
      ),
    );
  }
}

/// Four quadrants for the four priorities.
class MatrixScreen extends StatelessWidget {
  const MatrixScreen({super.key});

  static const _names = {
    1: ('Do', 'first'),
    2: ('Plan', 'it'),
    3: ('Hand', 'over'),
    4: ('Do', 'later'),
  };

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final all = store.tasks.where((t) => !t.isUncompletable).toList()
      ..sort(store.compareDay);
    Widget cell(int p) => Expanded(
      child: _Quadrant(
        priority: p,
        first: _names[p]!.$1,
        second: _names[p]!.$2,
        tasks: all.where((t) => t.priority == p).toList(),
      ),
    );
    return Scaffold(
      appBar: _bar(context, 'Priority', 'matrix'),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Column(
            children: [
              Expanded(child: Row(children: [cell(1), const Gap(8), cell(2)])),
              const Gap(8),
              Expanded(child: Row(children: [cell(3), const Gap(8), cell(4)])),
            ],
          ),
        ),
      ),
    );
  }
}

class _Quadrant extends StatelessWidget {
  const _Quadrant({
    required this.priority,
    required this.first,
    required this.second,
    required this.tasks,
  });
  final int priority;
  final String first;
  final String second;
  final List<Task> tasks;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final color = context.priorityColor(priority);
    return DragTarget<Task>(
      onWillAcceptWithDetails: (d) => d.data.priority != priority,
      onAcceptWithDetails: (d) {
        HapticFeedback.lightImpact();
        context.app.store.updateTask(d.data.id, {'priority': priority});
      },
      builder: (context, incoming, _) => LineCard(
        padding: const EdgeInsets.fromLTRB(10, 10, 6, 0),
        color: incoming.isEmpty ? c.surface : c.tint,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(LucideIcons.flag, size: 14, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: TwoTone(
                    first,
                    second,
                    style: context.type.titleMedium,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: CountText(tasks.length),
                ),
              ],
            ),
            const Gap(4),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.only(bottom: 12),
                itemCount: tasks.length,
                itemBuilder: (context, i) {
                  final t = tasks[i];
                  final late = t.isOverdue(context.store.clock());
                  final row = Semantics(
                    button: true,
                    child: InkWell(
                      onTap: () => TaskActions.open(context, t.id),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              plain(t.title),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.type.bodySmall?.copyWith(
                                color: c.ink,
                              ),
                            ),
                            if (t.due != null)
                              Text(
                                context.dueText(t),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.type.labelSmall?.copyWith(
                                  color: late ? c.danger : c.body,
                                  fontWeight: late && Paper.isOn
                                      ? FontWeight.w800
                                      : null,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                  return LongPressDraggable<Task>(
                    key: ValueKey(t.id),
                    data: t,
                    delay: const Duration(milliseconds: 280),
                    feedback: DragCard(t, width: 150, height: 44),
                    childWhenDragging: Opacity(opacity: .3, child: row),
                    child: row,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tasks as bars from their date to their deadline. Hold a bar to move it.
class TimelineScreen extends StatefulWidget {
  const TimelineScreen({super.key});
  @override
  State<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends State<TimelineScreen> {
  static const _dayWidth = 38.0;
  static const _before = 7;
  static const _days = 98;
  static const _rowHeight = 44.0;
  final _scroll = ScrollController(initialScrollOffset: _dayWidth * 5);
  String? _moving;
  int _shift = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final store = context.store;
    final first = addDays(store.today, -_before);
    final tasks = store.tasks.where((t) {
      final start = t.due?.day ?? t.deadline;
      if (start == null) return false;
      final end = t.deadline ?? start;
      return !end.isBefore(first) && start.isBefore(addDays(first, _days));
    }).toList();
    final rows = <Object>[
      for (final p in [
        ?store.project(store.inboxId),
        ...store.projectTree.map((e) => e.project),
      ])
        if (tasks.any((t) => t.projectId == p.id)) ...[
          p,
          ...tasks.where((t) => t.projectId == p.id).toList()..sort(
            (a, b) => (a.due?.day ?? a.deadline!).compareTo(
              b.due?.day ?? b.deadline!,
            ),
          ),
        ],
    ];
    return Scaffold(
      appBar: _bar(context, 'Time', 'line'),
      body: rows.isEmpty
          ? const SingleChildScrollView(
              child: EmptyState(
                first: 'Nothing',
                second: 'scheduled',
                body: 'Tasks with a date or a deadline appear here.',
              ),
            )
          : SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: _dayWidth * _days,
                child: Column(
                  children: [
                    _header(context, first),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _DayLines(
                                _dayWidth,
                                c.line,
                                c.accent,
                                _before,
                              ),
                            ),
                          ),
                          ListView.builder(
                            padding: const EdgeInsets.only(bottom: 60),
                            itemExtent: _rowHeight,
                            itemCount: rows.length,
                            itemBuilder: (context, i) => switch (rows[i]) {
                              final Project p => _projectRow(context, p),
                              final Task t => _taskRow(context, t, first),
                              _ => const SizedBox(),
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _header(BuildContext context, DateTime first) => SizedBox(
    height: 46,
    child: Row(
      children: [
        for (var i = 0; i < _days; i++)
          SizedBox(
            width: _dayWidth,
            child: () {
              final d = addDays(first, i);
              return MediaQuery.withNoTextScaling(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      d.day == 1 || i == 0 ? monthShort(d) : weekdayShort(d)[0],
                      style: context.type.labelSmall,
                    ),
                    Text(
                      '${d.day}',
                      style: context.type.labelMedium?.copyWith(
                        color: i == _before
                            ? context.ink.accent
                            : context.ink.ink,
                        fontWeight: i == _before ? FontWeight.w700 : null,
                      ),
                    ),
                    const Gap(4),
                  ],
                ),
              );
            }(),
          ),
      ],
    ),
  );

  /// Keeps the project name in view while scrolling sideways.
  Widget _projectRow(BuildContext context, Project p) => ListenableBuilder(
    listenable: _scroll,
    builder: (context, child) => Padding(
      padding: EdgeInsets.only(
        left: _scroll.hasClients ? max(0, _scroll.offset) + 12 : 12,
      ),
      child: child,
    ),
    child: Align(
      alignment: Alignment.bottomLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.hash, size: 13, color: projectColor(p)),
            const SizedBox(width: 6),
            Text(p.name, style: context.type.titleSmall),
          ],
        ),
      ),
    ),
  );

  Widget _taskRow(BuildContext context, Task t, DateTime first) {
    final c = context.ink;
    final moving = _moving == t.id;
    final start = t.due?.day ?? t.deadline!;
    final end = t.deadline == null || t.deadline!.isBefore(start)
        ? start
        : t.deadline!;
    final from = daysBetween(first, start) + (moving ? _shift : 0);
    final to = max(from, daysBetween(first, end));
    final left = max(0, from) * _dayWidth;
    final width = max(1, to - max(0, from) + 1) * _dayWidth - 4;
    final color = projectColor(context.store.project(t.projectId));
    return Stack(
      children: [
        Positioned(
          left: left + 2,
          top: 6,
          height: _rowHeight - 12,
          child: Semantics(
            button: true,
            label:
                '${plain(t.title)}, ${shortDate(start)}'
                '${end == start ? '' : ' to ${shortDate(end)}'}',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: () => TaskActions.open(context, t.id),
              onLongPressStart: t.due == null
                  ? null
                  : (_) {
                      HapticFeedback.mediumImpact();
                      setState(() {
                        _moving = t.id;
                        _shift = 0;
                      });
                    },
              onLongPressMoveUpdate: (d) {
                final shift = (d.offsetFromOrigin.dx / _dayWidth).round();
                if (shift != _shift) {
                  HapticFeedback.selectionClick();
                  setState(() => _shift = shift);
                }
              },
              onLongPressEnd: (_) {
                final shift = _shift;
                setState(() {
                  _moving = null;
                  _shift = 0;
                });
                if (shift != 0) {
                  context.app.store.reschedule(t.id, addDays(start, shift));
                }
              },
              child: Row(
                children: [
                  Container(
                    width: width,
                    decoration: BoxDecoration(
                      color: Color.alphaBlend(
                        color.withValues(alpha: .18),
                        c.surface,
                      ),
                      border: Border(
                        left: BorderSide(color: color, width: 3),
                        bottom: moving
                            ? BorderSide(color: c.ink, width: 2.5)
                            : BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Text(
                      plain(t.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.labelMedium?.copyWith(color: c.ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DayLines extends CustomPainter {
  const _DayLines(this.width, this.line, this.accent, this.today);
  final double width;
  final Color line;
  final Color accent;
  final int today;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..color = line;
    for (var x = 0.0; x <= size.width; x += width) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
    }
    canvas.drawRect(
      Rect.fromLTWH(today * width, 0, width, size.height),
      Paint()..color = accent.withValues(alpha: .07),
    );
  }

  @override
  bool shouldRepaint(_DayLines old) => old.line != line || old.accent != accent;
}
