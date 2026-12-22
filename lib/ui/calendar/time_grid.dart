import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/day_layout.dart';
import '../../core/models.dart';
import '../../integrations/calendar_bridge.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../tasks/task_actions.dart';
import '../common/theme.dart';
import 'calendar_items.dart';
import 'event_sheet.dart';
import '../common/paper.dart';

/// The vertical position shared by all pages of the grid.
class TimeScroll {
  double? offset;
}

typedef AddAt = void Function(DateTime at, bool timed);

/// One to seven days against the hours. Tasks move by holding and dragging,
/// and change length by their lower edge.
class TimeGrid extends StatefulWidget {
  const TimeGrid({
    super.key,
    required this.first,
    required this.span,
    required this.items,
    required this.scroll,
    required this.hourHeight,
    required this.onOpenDay,
    required this.onAdd,
  });
  final DateTime first;
  final int span;
  final CalendarItems items;
  final TimeScroll scroll;
  final double hourHeight;
  final ValueChanged<DateTime> onOpenDay;
  final AddAt onAdd;

  static const gutter = 46.0;

  @override
  State<TimeGrid> createState() => _TimeGridState();
}

class _TimeGridState extends State<TimeGrid> {
  final _gridKey = GlobalKey();
  final _viewKey = GlobalKey();
  late final ScrollController _scroll;
  Timer? _clock;
  Timer? _autoScroll;
  double _velocity = 0;
  Offset? _last;

  /// Where the dragged task would land.
  ({Task task, DateTime at, int minutes})? _ghost;

  double get _hour => widget.hourHeight;
  List<DateTime> get _days => [
    for (var i = 0; i < widget.span; i++) addDays(widget.first, i),
  ];

  @override
  void initState() {
    super.initState();
    final now = widget.items.store.clock();
    _scroll = ScrollController(
      initialScrollOffset:
          widget.scroll.offset ?? max(0, (now.hour - 2) * _hour),
    )..addListener(() => widget.scroll.offset = _scroll.offset);
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _autoScroll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ dragging

  void _over(Task task, Offset global) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    _last = global;
    final local = box.globalToLocal(global);
    final width = (box.size.width - TimeGrid.gutter) / widget.span;
    final column = ((local.dx - TimeGrid.gutter + width / 2) / width)
        .floor()
        .clamp(0, widget.span - 1);
    final minutes = task.durationMinutes ?? 30;
    final start = snapMinutes(local.dy / _hour * 60, length: minutes);
    final day = _days[column];
    final at = DateTime(day.year, day.month, day.day, start ~/ 60, start % 60);
    if (_ghost?.at != at || _ghost?.task.id != task.id) {
      if (_ghost != null) HapticFeedback.selectionClick();
      setState(() => _ghost = (task: task, at: at, minutes: minutes));
    }
    _edge(task, global.dy);
  }

  /// Scrolls while the task is held near the top or bottom.
  void _edge(Task task, double y) {
    final view = _viewKey.currentContext?.findRenderObject() as RenderBox?;
    if (view == null) return;
    final top = view.localToGlobal(Offset.zero).dy;
    final bottom = top + view.size.height;
    _velocity = y < top + 24
        ? -7
        : y > bottom - 90
        ? 7
        : 0;
    if (_velocity == 0) {
      _autoScroll?.cancel();
      _autoScroll = null;
    } else {
      _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        if (!_scroll.hasClients || _last == null) return;
        final next = (_scroll.offset + _velocity).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        );
        if (next == _scroll.offset) return;
        _scroll.jumpTo(next);
        _over(task, _last!);
      });
    }
  }

  void _endDrag() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _last = null;
    if (_ghost != null && mounted) setState(() => _ghost = null);
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) => Column(
    children: [
      widget.span > 1 ? _header(context) : _dayHeader(context),
      _allDay(context),
      Expanded(
        child: SingleChildScrollView(
          key: _viewKey,
          controller: _scroll,
          padding: const EdgeInsets.only(bottom: 90),
          child: _grid(context),
        ),
      ),
    ],
  );

  /// The one day of the day view. It is part of the page, so a swipe moves it
  /// along.
  Widget _dayHeader(BuildContext context) {
    final day = widget.first;
    final today = widget.items.today;
    final near = daysBetween(today, day).abs() < 2;
    return Semantics(
      header: true,
      label: '${near ? '${friendlyDay(day, today)}, ' : ''}${fullDay(day)}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 6, Screen.side, 6),
        child: Row(
          children: [
            SizedBox(
              width: TimeGrid.gutter,
              child: Center(
                child: DayNumber(
                  day.day,
                  today: day == today,
                  selected: true,
                  size: 32,
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (near) ...[
              Text(friendlyDay(day, today), style: context.type.bodyMedium),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: TwoTone(
                weekdayNames[day.weekday - 1],
                '${day.day} ${monthNames[day.month - 1]}',
                align: TextAlign.right,
                style: context.type.titleMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: TimeGrid.gutter, top: 6),
    child: Row(
      children: [
        for (final d in _days)
          Expanded(
            child: Semantics(
              button: true,
              label: '${weekdayNames[d.weekday - 1]} ${shortDate(d)}',
              excludeSemantics: true,
              child: InkWell(
                onTap: () => widget.onOpenDay(d),
                child: Column(
                  children: [
                    Text(
                      widget.span > 3 ? weekdayShort(d)[0] : weekdayShort(d),
                      style: context.type.labelSmall,
                    ),
                    const Gap(2),
                    DayNumber(d.day, today: d == widget.items.today),
                    const Gap(4),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _allDay(BuildContext context) {
    final c = context.ink;
    return Container(
      constraints: const BoxConstraints(maxHeight: 104),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: c.line),
          bottom: BorderSide(color: c.ink, width: 1.5),
        ),
      ),
      child: SingleChildScrollView(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: TimeGrid.gutter,
              child: Padding(
                padding: const EdgeInsets.only(top: 7, left: 4, right: 4),
                child: Text(
                  'all day',
                  maxLines: 1,
                  textAlign: TextAlign.right,
                  textScaler: TextScaler.noScaling,
                  style: context.type.labelSmall,
                ),
              ),
            ),
            for (final d in _days)
              Expanded(
                child: DragTarget<Task>(
                  onWillAcceptWithDetails: (_) => true,
                  onAcceptWithDetails: (details) {
                    HapticFeedback.lightImpact();
                    context.app.store.reschedule(
                      details.data.id,
                      d,
                      withTime: false,
                    );
                  },
                  builder: (context, incoming, _) => Semantics(
                    label: 'All day, ${shortDate(d)}',
                    hint: 'Add a task',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onAdd(d, false),
                      child: Container(
                        // One task high, so nothing is left below a single
                        // one. Each task ends with 1.5 px of its own.
                        constraints: const BoxConstraints(minHeight: 28),
                        color: incoming.isEmpty
                            ? null
                            : c.accent.withValues(alpha: .12),
                        padding: const EdgeInsets.only(top: 3, bottom: 1.5),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final e in widget.items.eventsOn(d))
                              if (e.allDay)
                                EventChip(
                                  e,
                                  height: 22,
                                  fontSize: 11,
                                  onTap: () => showEvent(context, e),
                                ),
                            for (final t in widget.items.tasksOn(d))
                              if (!t.due!.hasTime)
                                TaskChip(
                                  t,
                                  height: 22,
                                  fontSize: 11,
                                  onTap: () => TaskActions.open(context, t.id),
                                ),
                            for (final t in widget.items.repeatsOn(d))
                              if (!t.due!.hasTime)
                                TaskChip(
                                  t,
                                  height: 22,
                                  fontSize: 11,
                                  repeat: true,
                                  onTap: () => TaskActions.open(context, t.id),
                                ),
                          ],
                        ),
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

  Widget _grid(BuildContext context) {
    final c = context.ink;
    final h24 = context.h24;
    final now = widget.items.store.clock();
    return DragTarget<Task>(
      onMove: (d) => _over(d.data, d.offset),
      onLeave: (_) => _endDrag(),
      onAcceptWithDetails: (d) {
        final ghost = _ghost;
        _endDrag();
        if (ghost == null) return;
        HapticFeedback.lightImpact();
        context.app.store.reschedule(d.data.id, ghost.at, withTime: true);
      },
      builder: (context, _, _) => SizedBox(
        key: _gridKey,
        height: _hour * 24,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _HourPainter(_hour, widget.span, c.line),
              ),
            ),
            for (var hour = 1; hour < 24; hour++)
              Positioned(
                top: hour * _hour - 7,
                left: 0,
                width: TimeGrid.gutter - 6,
                child: ExcludeSemantics(
                  child: Text(
                    h24
                        ? '$hour:00'
                        : '${hour % 12 == 0 ? 12 : hour % 12} ${hour < 12 ? 'am' : 'pm'}',
                    textAlign: TextAlign.right,
                    textScaler: TextScaler.noScaling,
                    style: context.type.labelSmall,
                  ),
                ),
              ),
            Positioned.fill(
              left: TimeGrid.gutter,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final d in _days)
                    Expanded(child: _column(context, d, now)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _column(BuildContext context, DateTime day, DateTime now) {
    final c = context.ink;
    final spans = <DaySpan<Object>>[
      // A task can start the evening before and run past midnight.
      for (final d in [addDays(day, -1), day])
        for (final t in widget.items.tasksOn(d))
          if (t.due!.hasTime) ?clipToDay<Object>(t, t.due!.date, t.end!, day),
      for (final e in widget.items.eventsOn(day))
        if (!e.allDay) ?clipToDay<Object>(e, e.start, e.end, day),
      for (final t in widget.items.repeatsOn(day))
        if (t.due!.hasTime)
          DaySpan<Object>(
            _Repeat(t),
            t.due!.date.hour * 60 + t.due!.date.minute,
            t.due!.date.hour * 60 +
                t.due!.date.minute +
                (t.durationMinutes ?? 30),
          ),
    ];
    final ghost = _ghost;
    return LayoutBuilder(
      builder: (context, box) => Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTapUp: (d) {
                final m = snapMinutes(
                  d.localPosition.dy / _hour * 60 - 15,
                  step: 30,
                );
                widget.onAdd(
                  DateTime(day.year, day.month, day.day, m ~/ 60, m % 60),
                  true,
                );
              },
            ),
          ),
          for (final p in layoutDay(spans))
            Positioned(
              top: p.start / 60 * _hour,
              height: (p.end - p.start) / 60 * _hour,
              left: box.maxWidth * p.lane / p.lanes,
              width: box.maxWidth / p.lanes,
              child: switch (p.item) {
                final Task t => _TaskBlock(
                  key: ValueKey(t.id),
                  task: t,
                  width: box.maxWidth / p.lanes,
                  height: (p.end - p.start) / 60 * _hour,
                  hour: _hour,
                  onDragEnd: _endDrag,
                ),
                final CalendarEvent e => _EventBlock(
                  e,
                  height: (p.end - p.start) / 60 * _hour,
                ),
                _Repeat(:final task) => _RepeatBlock(task),
                _ => const SizedBox(),
              },
            ),
          if (ghost != null && dateOnly(ghost.at) == day)
            Positioned(
              top: (ghost.at.hour * 60 + ghost.at.minute) / 60 * _hour,
              height: ghost.minutes / 60 * _hour,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.only(left: 4),
                  decoration: BoxDecoration(
                    color: c.accent.withValues(alpha: .14),
                    border: Border.all(color: c.accent, width: 1.5),
                  ),
                  child: Text(
                    context.time(ghost.at),
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    softWrap: false,
                    style: context.type.labelSmall?.copyWith(color: c.accent),
                  ),
                ),
              ),
            ),
          if (day == dateOnly(now))
            Positioned(
              top: (now.hour * 60 + now.minute) / 60 * _hour - 4,
              left: -4,
              right: 0,
              child: IgnorePointer(
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: c.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    Expanded(child: Container(height: 1.5, color: c.accent)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Repeat {
  const _Repeat(this.task);
  final Task task;
}

class _HourPainter extends CustomPainter {
  const _HourPainter(this.hour, this.span, this.color);
  final double hour;
  final int span;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var i = 1; i < 24; i++) {
      canvas.drawLine(
        Offset(TimeGrid.gutter, i * hour),
        Offset(size.width, i * hour),
        pen,
      );
    }
    final width = (size.width - TimeGrid.gutter) / span;
    for (var i = 0; i < span; i++) {
      final x = TimeGrid.gutter + i * width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
    }
  }

  @override
  bool shouldRepaint(_HourPainter old) =>
      old.hour != hour || old.span != span || old.color != color;
}

class _TaskBlock extends StatefulWidget {
  const _TaskBlock({
    super.key,
    required this.task,
    required this.width,
    required this.height,
    required this.hour,
    required this.onDragEnd,
  });
  final Task task;
  final double width;
  final double height;
  final double hour;
  final VoidCallback onDragEnd;

  @override
  State<_TaskBlock> createState() => _TaskBlockState();
}

class _TaskBlockState extends State<_TaskBlock> {
  double? _pull;

  int get _length => widget.task.durationMinutes ?? 30;
  int get _pulled =>
      max(15, ((_length + (_pull ?? 0) / widget.hour * 60) / 15).round() * 15);

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final height = _pull == null ? widget.height : _pulled / 60 * widget.hour;
    final card = _card(context, height);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: height,
          child: LongPressDraggable<Task>(
            data: t,
            delay: const Duration(milliseconds: 280),
            onDragEnd: (_) => widget.onDragEnd(),
            onDraggableCanceled: (_, _) => widget.onDragEnd(),
            feedback: DragCard(
              t,
              width: max(widget.width, 90),
              height: max(widget.height, 28),
            ),
            childWhenDragging: Opacity(opacity: .3, child: card),
            child: card,
          ),
        ),
        if (widget.height >= 26)
          Positioned(
            left: 0,
            right: 0,
            top: height - 12,
            height: 18,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onVerticalDragStart: (_) => setState(() => _pull = 0),
              onVerticalDragUpdate: (d) {
                final before = _pulled;
                setState(() => _pull = (_pull ?? 0) + d.delta.dy);
                if (_pulled != before) HapticFeedback.selectionClick();
              },
              onVerticalDragCancel: () => setState(() => _pull = null),
              onVerticalDragEnd: (_) {
                final minutes = _pulled;
                setState(() => _pull = null);
                if (minutes != t.durationMinutes) {
                  context.app.store.updateTask(t.id, {'duration': minutes});
                }
              },
              child: Center(
                child: Container(
                  width: 18,
                  height: 3,
                  decoration: BoxDecoration(
                    color: context.ink.ink.withValues(alpha: .35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _card(BuildContext context, double height) {
    final t = widget.task;
    final c = context.ink;
    final color = projectColor(context.store.project(t.projectId));
    final title = plain(t.title);
    final time = _pull == null ? context.timeText(t) : duration(_pulled);
    final edge = Paper.isOn ? BorderSide(color: color) : BorderSide.none;
    return Semantics(
      button: true,
      label: '$title, $time',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => TaskActions.open(context, t.id),
        child: Container(
          margin: const EdgeInsets.only(right: 1.5, bottom: 1.5),
          padding: const EdgeInsets.fromLTRB(5, 2, 3, 2),
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            // Solid below the tint, so hour lines do not cross the text.
            color: Color.alphaBlend(
              color.withValues(alpha: context.isDark ? .28 : .15),
              c.surface,
            ),
            border: Border(
              left: BorderSide(
                color: t.priority == 1 ? context.priorityColor(1) : color,
                width: Paper.isOn ? 5 : 3,
              ),
              // The pale fill is lost in the fast modes of e-ink.
              top: edge,
              right: edge,
              bottom: edge,
            ),
          ),
          child: Text.rich(
            TextSpan(
              text: title,
              children: [
                if (height > 34)
                  TextSpan(
                    text: '\n$time',
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 11,
                      color: c.body,
                    ),
                  ),
              ],
            ),
            maxLines: max(1, (height / 15).floor()),
            overflow: TextOverflow.clip,
            style: context.type.labelSmall?.copyWith(
              fontSize: 11.5,
              height: 1.2,
              color: c.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _EventBlock extends StatelessWidget {
  const _EventBlock(this.event, {required this.height});
  final CalendarEvent event;
  final double height;

  @override
  Widget build(BuildContext context) {
    final color = shade(event.color);
    return Semantics(
      button: true,
      label: 'Event, ${event.title}, ${eventTime(context, event)}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => showEvent(context, event),
        child: Container(
          margin: const EdgeInsets.only(right: 1.5, bottom: 1.5),
          padding: const EdgeInsets.fromLTRB(4, 2, 2, 0),
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: context.ink.surface,
            border: Border.all(
              color: Paper.isOn ? color : color.withValues(alpha: .7),
            ),
          ),
          child: Text(
            event.title,
            maxLines: max(1, (height / 14).floor()),
            overflow: TextOverflow.clip,
            style: context.type.labelSmall?.copyWith(height: 1.2),
          ),
        ),
      ),
    );
  }
}

class _RepeatBlock extends StatelessWidget {
  const _RepeatBlock(this.task);
  final Task task;

  @override
  Widget build(BuildContext context) {
    final color = projectColor(context.store.project(task.projectId));
    return Semantics(
      button: true,
      label: 'Future repeat of ${plain(task.title)}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => TaskActions.open(context, task.id),
        child: Container(
          margin: const EdgeInsets.only(right: 1.5, bottom: 1.5),
          padding: const EdgeInsets.fromLTRB(4, 2, 2, 0),
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: color.withValues(alpha: .5), width: 2),
            ),
          ),
          child: Text(
            plain(task.title),
            overflow: TextOverflow.clip,
            style: context.type.labelSmall,
          ),
        ),
      ),
    );
  }
}
