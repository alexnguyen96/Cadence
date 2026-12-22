import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../integrations/calendar_bridge.dart';
import '../common/app_scope.dart';
import '../common/art.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../common/theme.dart';
import '../tasks/quick_add.dart';
import '../tasks/task_actions.dart';
import '../tasks/task_row.dart';
import 'calendar_items.dart';
import 'event_sheet.dart';

/// Every day as one long list, below a strip of days. Whichever of the two is
/// moved takes the other along: the first day of the strip is the day at the
/// top of the list.
class Agenda extends StatefulWidget {
  const Agenda({
    super.key,
    required this.initialDay,
    required this.items,
    required this.onDay,
    this.projectId,
  });
  final DateTime initialDay;
  final CalendarItems items;
  final String? projectId;

  /// Called with each day that reaches the top.
  final ValueChanged<DateTime> onDay;

  @override
  State<Agenda> createState() => AgendaState();
}

class AgendaState extends State<Agenda> {
  static final _epoch = DateTime(2000);
  static const _days = 40000;

  /// The number of days a glide passes through; anything further is a jump.
  static const _near = 14;

  static DateTime _dateOf(int index) => addDays(_epoch, index);

  late final ValueNotifier<int> _top;
  late final PageController _strip;
  final _list = ScrollController(keepScrollOffset: false);

  /// The day at offset zero. The list grows from it in both directions, so a
  /// distant day opens without building the days before it.
  late int _anchor;
  final _center = GlobalKey();

  /// The days that are built at the moment.
  final _sections = <int, BuildContext>{};

  /// The anchor has changed, but the list has not been laid out since.
  bool _stale = false;

  /// One of the two is being moved by this class, not by the user.
  bool _guard = false;

  /// The strip slides to a whole day while the list stays.
  bool _settling = false;
  int _settles = 0;
  Timer? _quiet;

  _Gap? _stripGap;
  _Gap? _listGap;

  @override
  void initState() {
    super.initState();
    _anchor = daysBetween(_epoch, widget.initialDay);
    _top = ValueNotifier(_anchor);
    _strip = PageController(
      initialPage: _anchor,
      viewportFraction: 1 / 7,
      keepPage: false,
    )..addListener(_stripMoved);
    _list.addListener(_listMoved);
  }

  @override
  void dispose() {
    _quiet?.cancel();
    _strip.dispose();
    _list.dispose();
    _top.dispose();
    super.dispose();
  }

  /// Brings [day] to the top.
  void show(DateTime day) {
    if (!_strip.hasClients) return;
    _settling = false;
    final page = daysBetween(_epoch, day);
    final time = Motion.of(context, Motion.move);
    final way = (page - _strip.page!).abs();
    if (way < .01) {
      // The strip is there already, but the list may be further down the day.
      final top = _placeOf(page.toDouble());
      if (top == null) return;
      time == Duration.zero
          ? _list.jumpTo(top)
          : go(_list.animateTo(top, duration: time, curve: Motion.curve));
    } else if (way > _near || time == Duration.zero) {
      _strip.jumpToPage(page);
    } else {
      go(_strip.animateToPage(page, duration: time, curve: Motion.curve));
      // Less than a day of way has to be enough to end at the very top.
      _stripGap = _gapAt(_strip.page!, min(1, way));
    }
  }

  // ------------------------------------------------------------- linking

  void _guarded(VoidCallback move) {
    final before = _guard;
    _guard = true;
    move();
    _guard = before;
  }

  RenderBox? _boxOf(BuildContext? section) {
    final box = section?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  double _topOf(RenderBox box) =>
      RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;

  /// The list's offset for a place on the strip. Null when that day is not
  /// built.
  double? _placeOf(double page) {
    final index = page.floor();
    final box = _stale ? null : _boxOf(_sections[index]);
    if (box == null) return null;
    return _topOf(box) + (page - index) * box.size.height;
  }

  /// The place on the strip for an offset of the list.
  double? _pageOf(double offset) {
    if (_stale) return null;
    for (final MapEntry(key: index, value: section) in _sections.entries) {
      final box = _boxOf(section);
      if (box == null) continue;
      final into = offset - _topOf(box);
      if (into > -.5 && into < box.size.height - .5) {
        return index + handover(into, box.size.height);
      }
    }
    return null;
  }

  /// How far the list is from where the strip would put it.
  _Gap? _gapAt(double page, double over) {
    final place = _placeOf(page);
    return place == null ? null : _Gap(_list.offset - place, page, over);
  }

  void _stripMoved() {
    if (_guard || _settling || !_list.hasClients) return;
    final page = _strip.page!;
    _setTop(page.round());
    if (_stale) return;
    final place = _placeOf(page);
    if (place != null) {
      final target = place + (_stripGap?.at(page) ?? 0);
      return _guarded(() => _list.jumpTo(target));
    }
    // Too far away to have been built: the list starts anew from that day.
    setState(() {
      _stale = true;
      _anchor = page.floor();
    });
    _guarded(() => _list.jumpTo(0));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _stale = false;
      _stripMoved();
    });
  }

  void _listMoved() {
    if (_guard || !_strip.hasClients) return;
    _quiet?.cancel();
    final offset = _list.offset;
    var page = _pageOf(offset);
    if (page == null) return;
    page = Motion.of(context, Motion.move) == Duration.zero
        ? page.roundToDouble()
        : page + (_listGap?.at(offset) ?? 0);
    _setTop(page.round());
    final position = _strip.position;
    final day = position.viewportDimension / 7;
    _guarded(() => _strip.jumpTo(page! * day));
  }

  void _setTop(int index) {
    if (_top.value == index) return;
    _top.value = index;
    widget.onDay(_dateOf(index));
  }

  bool _stripNews(ScrollNotification n) {
    if (_guard || n.depth != 0) return false;
    if (n is ScrollStartNotification) {
      _quiet?.cancel();
      _settling = false;
      _stripGap = _gapAt(_strip.page!, 1);
    } else if (n is ScrollEndNotification) {
      _stripGap = null;
    }
    return false;
  }

  bool _listNews(ScrollNotification n) {
    if (_guard || n.depth != 0) return false;
    if (n is ScrollStartNotification) {
      _quiet?.cancel();
      final page = _pageOf(_list.offset);
      _listGap = page == null
          ? null
          : _Gap(_strip.page! - page, _list.offset, handoverReach);
    } else if (n is ScrollEndNotification) {
      _listGap = null;
      _rest();
    }
    return false;
  }

  /// A finger on one of the two also stops the other.
  void _stop(ScrollController other) {
    _quiet?.cancel();
    _settling = false;
    other == _list ? _listGap = null : _stripGap = null;
    if (!other.hasClients || !other.position.isScrollingNotifier.value) return;
    _guarded(() => other.jumpTo(other.offset));
  }

  /// Once the list has come to rest, the strip slides to the nearest day.
  void _rest() {
    _quiet?.cancel();
    _quiet = Timer(Motion.press, () {
      if (!mounted ||
          !_strip.hasClients ||
          !_list.hasClients ||
          _list.position.isScrollingNotifier.value ||
          _strip.position.isScrollingNotifier.value) {
        return;
      }
      final page = _strip.page!;
      if ((page - page.round()).abs() < .001) return;
      final time = Motion.of(context, Motion.state);
      if (time == Duration.zero) {
        return _guarded(() => _strip.jumpToPage(page.round()));
      }
      final settle = ++_settles;
      _settling = true;
      _guarded(
        () => go(
          _strip
              .animateToPage(page.round(), duration: time, curve: Motion.curve)
              .whenComplete(() {
                if (settle == _settles) _settling = false;
              }),
        ),
      );
    });
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Listener(
        onPointerDown: (_) => _stop(_list),
        onPointerSignal: (_) => _stop(_list),
        child: NotificationListener<ScrollNotification>(
          onNotification: _stripNews,
          child: _dayStrip(context),
        ),
      ),
      Expanded(
        child: Listener(
          onPointerDown: (_) => _stop(_strip),
          onPointerSignal: (_) => _stop(_strip),
          onPointerUp: (_) => _rest(),
          onPointerCancel: (_) => _rest(),
          child: NotificationListener<ScrollNotification>(
            onNotification: _listNews,
            // A scroll bar would span a hundred years.
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: CustomScrollView(
                controller: _list,
                center: _center,
                slivers: [
                  _sliver(null, _anchor, (i) => _anchor - 1 - i),
                  _sliver(_center, _days - _anchor, (i) => _anchor + i),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _sliver(Key? key, int count, int Function(int) indexOf) =>
      SliverPadding(
        key: key,
        padding: const EdgeInsets.only(left: 8, right: 12),
        sliver: SliverList(
          delegate: SliverChildBuilderDelegate(
            childCount: count,
            addAutomaticKeepAlives: false,
            (context, i) {
              final index = indexOf(i);
              return _Section(
                key: ValueKey(index),
                index: index,
                sections: _sections,
                child: _day(context, _dateOf(index)),
              );
            },
          ),
        ),
      );

  Widget _day(BuildContext context, DateTime day) {
    final content = AgendaDay(
      day: day,
      items: widget.items,
      projectId: widget.projectId,
    );
    if (day != widget.items.today) return content;
    final overdue = widget.items.overdue;
    if (overdue.isEmpty) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Heading(
            'Over',
            'due',
            count: overdue.length,
            trailing: PlusAction(
              'Reschedule',
              icon: LucideIcons.calendarClock,
              onPressed: () => rescheduleAll(context, overdue),
            ),
          ),
        ),
        for (final t in overdue) TaskRow(t, key: ValueKey(t.id)),
        content,
      ],
    );
  }

  Widget _dayStrip(BuildContext context) {
    final c = context.ink;
    final letter = context.type.labelSmall!;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    final line = scaler.scale(letter.fontSize!) * letter.height!;
    return Container(
      // The letter, the number, the dot and the space between them.
      height: line.ceilToDouble() + 56,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.line)),
      ),
      child: PageView.builder(
        controller: _strip,
        padEnds: false,
        pageSnapping: false,
        physics: DaySnap(held: () => _guard),
        itemCount: _days,
        itemBuilder: (context, index) {
          final d = _dateOf(index);
          final count = widget.items.tasksOn(d).length;
          return ValueListenableBuilder(
            valueListenable: _top,
            builder: (context, top, _) => Semantics(
              button: true,
              selected: index == top,
              label:
                  '${weekdayNames[d.weekday - 1]} ${shortDate(d)}, '
                  '${plural(count, 'task')}',
              excludeSemantics: true,
              child: InkWell(
                onTap: () => show(d),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(weekdayShort(d)[0], textScaler: scaler, style: letter),
                    const Gap(2),
                    DayNumber(
                      d.day,
                      today: d == widget.items.today,
                      selected: index == top,
                    ),
                    const Gap(3),
                    Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: count > 0 ? c.accent : Colors.transparent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Over this many pixels at the end of a day, the strip moves on to the next.
const handoverReach = 64.0;

/// How far the strip has moved on, from 0 to 1, when the list is [into] a day
/// of this [height]. It stays on a long day until the next one comes close.
double handover(double into, double height) {
  final reach = min(handoverReach, height);
  return clampDouble(1 - (height - into) / reach, 0, 1);
}

/// How far apart strip and list were when one of them started to move. This
/// fades over the first stretch, so the other never jumps.
class _Gap {
  const _Gap(this.size, this.from, this.over);
  final double size;
  final double from;
  final double over;

  double at(double x) => size * max(0, 1 - (x - from).abs() / over);
}

/// Lets the strip glide as far as it was pushed, but stop at a whole day.
class DaySnap extends ScrollPhysics {
  const DaySnap({required this.held, super.parent});

  /// True while the list moves the strip. It must not settle by itself then.
  final bool Function() held;

  @override
  DaySnap applyTo(ScrollPhysics? ancestor) =>
      DaySnap(held: held, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (held()) return null;
    final natural = super.createBallisticSimulation(position, velocity);
    if (position is! PageMetrics || position.outOfRange) return natural;
    final day = position.viewportDimension * position.viewportFraction;
    final end = natural?.x(double.infinity) ?? position.pixels;
    final target = clampDouble(
      (end / day).roundToDouble() * day,
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final way = target - position.pixels;
    final tolerance = toleranceFor(position);
    final slow = velocity.abs() <= tolerance.velocity;
    if (slow && way.abs() < tolerance.distance) return null;
    if (!slow && way.sign == velocity.sign && way.abs() > day / 2) {
      return FrictionSimulation.through(
        position.pixels,
        target,
        velocity,
        tolerance.velocity * velocity.sign,
      );
    }
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }
}

/// Reports a day while it is built, so its place can be measured.
class _Section extends StatefulWidget {
  const _Section({
    super.key,
    required this.index,
    required this.sections,
    required this.child,
  });
  final int index;
  final Map<int, BuildContext> sections;
  final Widget child;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  @override
  void initState() {
    super.initState();
    widget.sections[widget.index] = context;
  }

  @override
  void dispose() {
    // The same day may already have been built again at another place.
    if (identical(widget.sections[widget.index], context)) {
      widget.sections.remove(widget.index);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Moves every task in [tasks] to one chosen day, keeping times and repeats.
Future<void> rescheduleAll(BuildContext context, List<Task> tasks) async {
  final store = context.app.store;
  final messenger = ScaffoldMessenger.of(context);
  final day = await pickDay(context, title: 'Move all', second: 'to');
  if (day == null) return;
  for (final t in tasks) {
    store.reschedule(t.id, day);
  }
  toastOn(
    messenger,
    'Moved ${plural(tasks.length, 'task')} to ${friendlyDay(day, store.today)}',
  );
}

/// A day's events and tasks as a readable list.
class AgendaDay extends StatelessWidget {
  const AgendaDay({
    super.key,
    required this.day,
    required this.items,
    this.projectId,
    this.showEmpty = false,
  });
  final DateTime day;
  final CalendarItems items;
  final String? projectId;
  final bool showEmpty;

  @override
  Widget build(BuildContext context) {
    final near = daysBetween(items.today, day).abs() < 2;
    final tasks = items.tasksOn(day);
    final events = items.eventsOn(day);
    final repeats = items.repeatsOn(day);
    final minutes = tasks.fold(0, (sum, t) => sum + (t.durationMinutes ?? 0));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 12, top: 14),
          child: Row(
            children: [
              Expanded(
                child: TwoTone(
                  near
                      ? friendlyDay(day, items.today)
                      : weekdayNames[day.weekday - 1],
                  shortDate(day, thisYear: items.today.year),
                  style: context.type.titleMedium,
                ),
              ),
              if (minutes > 0)
                Text(
                  '${duration(minutes)} planned',
                  style: context.type.labelMedium,
                ),
              QuietIcon(
                LucideIcons.plus,
                label: 'Add a task on ${shortDate(day)}',
                size: 18,
                color: context.ink.accent,
                onPressed: () =>
                    showQuickAdd(context, day: day, projectId: projectId),
              ),
            ],
          ),
        ),
        for (final e in events) EventRow(e),
        for (final t in tasks)
          TaskRow(
            t,
            key: ValueKey(t.id),
            showDay: false,
            showProject: projectId == null,
          ),
        for (final t in repeats)
          Opacity(
            opacity: .6,
            child: Line(
              title: plain(t.title),
              subtitle: 'Repeats ${t.due!.string}',
              indent: 12,
              icon: LucideIcons.repeat,
              onTap: () => TaskActions.open(context, t.id),
            ),
          ),
        if (showEmpty && events.isEmpty && tasks.isEmpty && repeats.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Column(
              children: [
                const Art('garden', height: 96),
                const Gap(8),
                Text('Nothing planned', style: context.type.bodySmall),
              ],
            ),
          ),
      ],
    );
  }
}

class EventRow extends StatelessWidget {
  const EventRow(this.event, {super.key});
  final CalendarEvent event;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => showEvent(context, event),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Container(width: 3, height: 34, color: shade(event.color)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(event.title, style: context.type.bodyMedium),
                Text(eventTime(context, event), style: context.type.bodySmall),
              ],
            ),
          ),
          Icon(LucideIcons.calendar, size: 15, color: context.ink.faint),
        ],
      ),
    ),
  );
}
