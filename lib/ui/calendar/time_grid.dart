import 'dart:async';
import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/day_layout.dart';
import '../../core/models.dart';
import '../../integrations/calendar_bridge.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../tasks/task_actions.dart';
import '../tasks/task_row.dart';
import '../common/theme.dart';
import 'calendar_items.dart';
import 'event_sheet.dart';
import '../common/paper.dart';

/// The vertical position shared by all pages of the grid: how far midnight is
/// above the line below the days.
class TimeScroll {
  double? offset;
}

const _chipHeight = 22.0;
const _rule = 1.5;
const _hairline = 1.0;

/// How high the all-day row is when its fullest day has [items], from the thin
/// line above it to the rule that closes it. Without any only the rule is left,
/// between the days and the hours.
double allDayHeight(int items) => items == 0
    ? _rule
    : min(104, _hairline + 3 + (_chipHeight + 1.5) * items + 1.5 + _rule);

/// Its height while the pages are at [page], which is between two of them
/// during a swipe. So the row opens and closes along with the finger.
double allDayHeightAt(double page, int Function(int page) itemsOn) {
  final left = page.floor();
  final height = allDayHeight(itemsOn(left));
  return page == left
      ? height
      : lerpDouble(height, allDayHeight(itemsOn(left + 1)), page - left)!;
}

/// Where an event from [start] to [end], in minutes after midnight, ends once
/// its edge was pulled by [by] minutes. It moves in quarters of an hour, so an
/// uneven end stays as it is until then.
int pulledEnd(int start, int end, double by) =>
    (end + (by / 15).round() * 15).clamp(min(end, start + 15), 1440);

/// Tasks side by side need this much width each to show a word.
const _taskWidth = 36.0;

typedef AddAt = void Function(DateTime at, bool timed);

/// One to seven days against the hours. Tasks move by holding and dragging, and
/// events change length by their lower edge.
class TimeGrid extends StatefulWidget {
  const TimeGrid({
    super.key,
    required this.first,
    required this.span,
    required this.page,
    required this.pager,
    required this.items,
    required this.scroll,
    required this.hourHeight,
    required this.onOpenDay,
    required this.onAdd,
  });
  final DateTime first;
  final int span;

  /// Which page of [pager] this is.
  final int page;
  final PageController pager;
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
  final _hours = UniqueKey();

  /// Made in the first build, because its start depends on the all-day row.
  late final ScrollController _scroll = _openScroll();
  Timer? _clock;
  Timer? _autoScroll;
  double _velocity = 0;
  Offset? _last;

  /// Where the dragged task would land.
  ({Task task, DateTime at, int minutes})? _ghost;

  /// Whether a task is held over this page. A page without an all-day row then
  /// gets one to drop it on, which lies over the hours so they stay in place.
  bool _held = false;

  double get _hour => widget.hourHeight;
  List<DateTime> get _days => [
    for (var i = 0; i < widget.span; i++) addDays(widget.first, i),
  ];

  @override
  void initState() {
    super.initState();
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
      setState(() {
        _ghost = (task: task, at: at, minutes: minutes);
        _held = true;
      });
    }
    _edge(task, global.dy);
  }

  /// Scrolls while the task is held near the top or bottom.
  void _edge(Task task, double y) {
    final view = _viewKey.currentContext?.findRenderObject() as RenderBox?;
    if (view == null) return;
    final start = view.localToGlobal(Offset.zero).dy;
    final top = start + max(_lap(context), allDayHeight(1));
    final bottom = start + view.size.height;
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
          _scroll.position.minScrollExtent,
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
    if ((_ghost == null && !_held) || !mounted) return;
    setState(() {
      _ghost = null;
      _held = false;
    });
  }

  // --------------------------------------------------------------- build

  /// The most items without a time on one day of a page.
  int _itemsOn(int page) {
    final first = addDays(widget.first, (page - widget.page) * widget.span);
    return [
      for (var i = 0; i < widget.span; i++)
        widget.items.allDayCount(addDays(first, i)),
    ].reduce(max);
  }

  double _allDayHeight(BuildContext context) {
    final pager = widget.pager;
    // The pager does not know its place yet while it builds the first page.
    var page = pager.hasClients && pager.position.hasContentDimensions
        ? pager.page!
        : widget.page.toDouble();
    if (Motion.of(context, Motion.move) == Duration.zero) {
      page = page.roundToDouble();
    }
    return allDayHeightAt(page, _itemsOn);
  }

  /// How far the all-day row covers the hours. It lies over them, so they stay
  /// where they are while it slides. On e-ink nothing slides, and turning a page
  /// must not leave hours hidden behind it, so there they begin [_below] it.
  double _lap(BuildContext context) => Paper.isOn ? 0 : _allDayHeight(context);
  double get _below => Paper.isOn ? allDayHeight(_itemsOn(widget.page)) : 0;

  /// The pages share the hour right below the days, so nothing moves up or down
  /// from one to the next.
  ScrollController _openScroll() {
    final now = widget.items.store.clock();
    final shared = widget.scroll.offset ??=
        max(0, (now.hour - 2) * _hour) - _allDayHeight(context);
    final scroll = ScrollController(
      // Midnight is at zero, and the space for the all-day row above that.
      initialScrollOffset: max(shared + _below, -_lap(context)),
    );
    return scroll
      ..addListener(() => widget.scroll.offset = scroll.offset - _below);
  }

  @override
  Widget build(BuildContext context) {
    final items = _itemsOn(widget.page);
    final one = allDayHeight(1);
    final row = _allDay(context);
    return Column(
      children: [
        widget.span > 1 ? _header(context) : _dayHeader(context),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                top: _below,
                child: CustomScrollView(
                  key: _viewKey,
                  controller: _scroll,
                  center: _hours,
                  slivers: [
                    SliverToBoxAdapter(
                      child: ListenableBuilder(
                        listenable: widget.pager,
                        builder: (context, _) => SizedBox(
                          height: _held
                              ? max(_lap(context), one)
                              : _lap(context),
                        ),
                      ),
                    ),
                    SliverPadding(
                      key: _hours,
                      padding: const EdgeInsets.only(bottom: 90),
                      sliver: SliverToBoxAdapter(child: _grid(context)),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: items == 0 && _held ? one : 0),
                  duration: Motion.of(context, Motion.state),
                  curve: Motion.curve,
                  builder: (context, held, _) => ListenableBuilder(
                    listenable: widget.pager,
                    builder: (context, _) => _AllDaySlot(
                      height: max(held, _allDayHeight(context)),
                      full: allDayHeight(max(items, 1)),
                      child: items == 0 && held == 0 ? null : row,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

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
    return SingleChildScrollView(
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
                onWillAcceptWithDetails: (_) {
                  setState(() => _held = true);
                  return true;
                },
                onLeave: (_) => _endDrag(),
                onAcceptWithDetails: (details) {
                  _endDrag();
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
                      constraints: BoxConstraints(
                        minHeight: allDayHeight(1) - _hairline - _rule,
                      ),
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
                                height: _chipHeight,
                                allDay: true,
                                onTap: () => showEvent(context, e),
                              ),
                          for (final t in widget.items.tasksOn(d))
                            if (!t.due!.hasTime)
                              TaskChip(
                                t,
                                height: _chipHeight,
                                allDay: true,
                                onTap: () => TaskActions.open(context, t.id),
                              ),
                          for (final t in widget.items.repeatsOn(d))
                            if (!t.due!.hasTime)
                              TaskChip(
                                t,
                                height: _chipHeight,
                                allDay: true,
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
          for (final p in stackDay(
            spans,
            room: max(1, box.maxWidth ~/ _taskWidth),
            canStack: (item) => item is! CalendarEvent,
          ))
            Positioned(
              top: p.start / 60 * _hour,
              height: (p.end - p.start) / 60 * _hour,
              left: box.maxWidth * p.lane / p.lanes,
              width: box.maxWidth / p.lanes,
              child: switch (p.item.length > 1 ? p.item : p.item.single) {
                final List<Object> several => _StackBlock(
                  several,
                  day: day,
                  width: box.maxWidth / p.lanes,
                  onOpenDay: widget.span > 1
                      ? () => widget.onOpenDay(day)
                      : null,
                ),
                final Task t => _TaskBlock(
                  key: ValueKey(t.id),
                  task: t,
                  width: box.maxWidth / p.lanes,
                  height: (p.end - p.start) / 60 * _hour,
                  onDragEnd: _endDrag,
                ),
                final CalendarEvent e => _EventBlock(
                  e,
                  key: ValueKey(e.key ?? e.id),
                  day: day,
                  height: (p.end - p.start) / 60 * _hour,
                  hour: _hour,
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

/// The all-day row, cut to [height] while a swipe opens or closes it. The rule
/// at its lower edge takes what is above along, up behind the days, and ends as
/// the line between them and the hours.
class _AllDaySlot extends StatelessWidget {
  const _AllDaySlot({
    required this.height,
    required this.full,
    required this.child,
  });
  final double height;

  /// What [child] needs with both lines.
  final double full;

  /// Null when this page has nothing to show.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    return SizedBox(
      height: height,
      child: ColoredBox(
        color: c.canvas,
        child: Stack(
          children: [
            if (child != null)
              Positioned(
                top: _hairline + min(0, height - full),
                left: 0,
                right: 0,
                height: full - _hairline - _rule,
                child: child!,
              ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: _hairline,
              child: ColoredBox(color: c.line),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: _rule,
              child: ColoredBox(color: c.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// A task among the hours: a bar as long as the task takes, and its words at
/// the middle of it. Nothing encloses them; the lines of the hours only stop at the words.
class _Floating extends StatelessWidget {
  const _Floating({required this.bar, required this.child});
  final BorderSide bar;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(right: 1.5, bottom: 1.5),
    // Leaves the line of the hour the task begins with.
    padding: const EdgeInsets.only(top: 1),
    clipBehavior: Clip.hardEdge,
    alignment: Alignment.centerLeft,
    decoration: BoxDecoration(border: Border(left: bar)),
    child: ColoredBox(
      color: context.ink.canvas,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(5, 1, 3, 1),
        child: child,
      ),
    ),
  );
}

class _Repeat {
  const _Repeat(this.task);
  final Task task;
}

/// Tasks that have no room side by side: one bar and how many they are. A tap
/// lists them.
class _StackBlock extends StatelessWidget {
  const _StackBlock(
    this.items, {
    required this.day,
    required this.width,
    required this.onOpenDay,
  });

  /// Each a [Task] or a [_Repeat].
  final List<Object> items;
  final DateTime day;
  final double width;

  /// Null in the day view.
  final VoidCallback? onOpenDay;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final store = context.store;
    final tasks = items.whereType<Task>().toList();
    final repeats = [for (final r in items.whereType<_Repeat>()) r.task];
    final all = [...tasks, ...repeats];
    // One color only when it is true for each of them.
    final colors = {
      for (final t in all) projectColor(store.project(t.projectId)),
    };
    final color = tasks.any((t) => t.priority == 1)
        ? context.priorityColor(1)
        : colors.length == 1
        ? colors.single
        : c.ink;
    final count = plural(all.length, 'task');
    return Semantics(
      button: true,
      label: '$count: ${[for (final t in all) plain(t.title)].join(', ')}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(context, tasks, repeats),
        child: _Floating(
          bar: BorderSide(
            color: tasks.isEmpty
                ? Color.alphaBlend(color.withValues(alpha: .5), c.canvas)
                : color,
            width: Paper.isOn && tasks.isNotEmpty ? 5 : barWidth,
          ),
          child: Text(
            width < 64 ? '${all.length}' : count,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: context.type.labelSmall?.copyWith(
              fontSize: width < 64 ? 14 : 11.5,
              height: 1.2,
              color: tasks.isEmpty ? c.body : c.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context, List<Task> tasks, List<Task> repeats) => go(
    showSheet<void>(context, (sheet) {
      // Read again, so a task that was finished or moved here is gone.
      final store = sheet.store;
      final left = [
        for (final t in tasks)
          if (store.task(t.id) case final Task now
              when now.due?.day == t.due!.day)
            now,
      ];
      return SheetBody(
        title: plural(left.length + repeats.length, 'task'),
        second: friendlyDay(day, store.today),
        footer: onOpenDay == null
            ? null
            : BlockButton(
                'Open this day',
                quiet: true,
                onPressed: () {
                  Navigator.of(sheet).pop();
                  onOpenDay!();
                },
              ),
        children: [
          for (final t in left) TaskRow(t, key: ValueKey(t.id)),
          for (final t in repeats)
            Line(
              title: plain(t.title),
              subtitle: 'Repeats ${t.due!.string}',
              icon: LucideIcons.repeat,
              quiet: true,
              onTap: () => TaskActions.open(sheet, t.id),
            ),
        ],
      );
    }),
  );
}

class _HourPainter extends CustomPainter {
  const _HourPainter(this.hour, this.span, this.color);
  final double hour;
  final int span;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Every line begins where a task or event at that place does.
    final pen = Paint()..color = color;
    final width = size.width - TimeGrid.gutter;
    for (var i = 1; i < 24; i++) {
      canvas.drawRect(Rect.fromLTWH(TimeGrid.gutter, i * hour, width, 1), pen);
    }
    for (var i = 0; i < span; i++) {
      final x = TimeGrid.gutter + i * width / span;
      canvas.drawRect(Rect.fromLTWH(x, 0, 1, size.height), pen);
    }
  }

  @override
  bool shouldRepaint(_HourPainter old) =>
      old.hour != hour || old.span != span || old.color != color;
}

class _TaskBlock extends StatelessWidget {
  const _TaskBlock({
    super.key,
    required this.task,
    required this.width,
    required this.height,
    required this.onDragEnd,
  });
  final Task task;
  final double width;
  final double height;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final card = _card(context);
    return LongPressDraggable<Task>(
      data: task,
      delay: const Duration(milliseconds: 280),
      onDragEnd: (_) => onDragEnd(),
      onDraggableCanceled: (_, _) => onDragEnd(),
      feedback: DragCard(task, width: max(width, 90), height: max(height, 28)),
      childWhenDragging: Opacity(opacity: .3, child: card),
      child: card,
    );
  }

  Widget _card(BuildContext context) {
    final t = task;
    final c = context.ink;
    final color = projectColor(context.store.project(t.projectId));
    final title = plain(t.title);
    final time = context.timeText(t);
    return Semantics(
      button: true,
      label: '$title, $time',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => TaskActions.open(context, t.id),
        child: _Floating(
          bar: BorderSide(
            color: t.priority == 1 ? context.priorityColor(1) : color,
            width: Paper.isOn ? 5 : barWidth,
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

class _EventBlock extends StatefulWidget {
  const _EventBlock(
    this.event, {
    super.key,
    required this.day,
    required this.height,
    required this.hour,
  });
  final CalendarEvent event;
  final DateTime day;
  final double height;
  final double hour;

  @override
  State<_EventBlock> createState() => _EventBlockState();
}

class _EventBlockState extends State<_EventBlock> {
  double? _pull;

  static int _minutes(DateTime d) => d.hour * 60 + d.minute;

  /// Where the event begins and ends on this day, in minutes after midnight.
  int get _start => widget.event.start.isBefore(widget.day)
      ? 0
      : _minutes(widget.event.start);
  int get _end => widget.event.end == addDays(widget.day, 1)
      ? 1440
      : _minutes(widget.event.end);

  int get _pulled => pulledEnd(_start, _end, (_pull ?? 0) / widget.hour * 60);

  /// Events that are only shown, and those of calendars that cannot be changed,
  /// keep their length. The end must be on this day.
  bool get _canPull =>
      widget.event.key != null &&
      widget.event.writable &&
      widget.height >= 26 &&
      !widget.event.end.isAfter(addDays(widget.day, 1));

  void _finish() {
    final end = _pulled;
    final day = widget.day;
    final event = widget.event;
    setState(() => _pull = null);
    if (end == _end) return;
    final app = context.app;
    app.events.edit(event.key!, (
      title: event.title,
      start: event.start,
      end: DateTime(day.year, day.month, day.day, 0, end),
      allDay: false,
      notes: event.notes,
    ));
    app.bridgeSoon();
  }

  @override
  Widget build(BuildContext context) {
    final height = _pull == null
        ? widget.height
        : max(20, _pulled - _start) / 60 * widget.hour;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: height,
          child: _card(context, height),
        ),
        if (_canPull)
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
              onVerticalDragEnd: (_) => _finish(),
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
    final event = widget.event;
    final c = context.ink;
    final color = shade(event.color);
    // The pale fill is lost in the fast modes of e-ink, so the thin edge has to
    // tell an event from a task there.
    final edge = Paper.isOn ? BorderSide(color: color) : BorderSide.none;
    return Semantics(
      button: true,
      label: 'Event, ${event.title}, ${eventTime(context, event)}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => showEvent(context, event),
        child: Container(
          margin: const EdgeInsets.only(right: 1.5, bottom: 1.5),
          padding: const EdgeInsets.fromLTRB(5, 2, 3, 0),
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: eventFill(context, color),
            border: Border(
              left: BorderSide(color: color, width: Paper.isOn ? 1 : barWidth),
              top: edge,
              right: edge,
              bottom: edge,
            ),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                // The new length, also where there is only room for one line.
                if (_pull != null)
                  TextSpan(
                    text: '${duration(_pulled - _start)}\n',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                TextSpan(text: event.title),
              ],
            ),
            maxLines: max(1, (height / 14).floor()),
            overflow: TextOverflow.clip,
            style: context.type.labelSmall?.copyWith(height: 1.2, color: c.ink),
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
        child: _Floating(
          // Solid, so the line of the day does not show through.
          bar: BorderSide(
            color: Color.alphaBlend(
              color.withValues(alpha: .5),
              context.ink.canvas,
            ),
            width: barWidth,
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
