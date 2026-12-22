import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/day_layout.dart';
import '../../core/models.dart';
import '../../data/store.dart';
import '../../integrations/calendar_bridge.dart';
import '../common/app_scope.dart';
import '../common/art.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../tasks/quick_add.dart';
import '../tasks/task_actions.dart';
import '../tasks/task_row.dart';
import '../common/theme.dart';
import 'calendar_items.dart';
import 'event_sheet.dart';
import 'month_grid.dart';
import 'time_grid.dart';

enum CalendarMode {
  month('Month'),
  week('Week'),
  three('3 days'),
  day('Day'),
  agenda('List');

  const CalendarMode(this.label);
  final String label;
}

class CalendarScreen extends StatelessWidget {
  const CalendarScreen({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: SafeArea(bottom: false, child: CalendarView(showHeader: true)),
  );
}

/// Month, week, day and list views over the same tasks. Used for the whole
/// account and, with [projectId], as a project's calendar layout.
class CalendarView extends StatefulWidget {
  const CalendarView({super.key, this.projectId, this.showHeader = false});
  final String? projectId;
  final bool showHeader;

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  static final _epoch = DateTime(2000);
  static const _pages = 40000;

  late AppStore _store;
  late CalendarMode _mode;
  late DateTime _day;
  PageController? _pager;
  bool _started = false;
  bool _tray = false;
  bool _wide = false;

  /// The page an animation is heading for; pages passed on the way are not
  /// chosen days.
  int? _heading;

  /// Kept across pages, so a new week opens at the same hour.
  final _scroll = TimeScroll();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = context.store;
    if (_started) return;
    _started = true;
    _day = _store.today;
    _mode =
        CalendarMode.values.asNameMap()[_store.setting<String>(
          'calendar_mode',
        )] ??
        CalendarMode.month;
    _pager = PageController(initialPage: _pageOf(_day));
  }

  @override
  void dispose() {
    _pager?.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------- paging

  DateTime get _weekEpoch => weekStartOf(_epoch, _store.weekStart);

  int _pageOf(DateTime d) => switch (_mode) {
    CalendarMode.month => (d.year - 2000) * 12 + d.month - 1,
    CalendarMode.week => daysBetween(_weekEpoch, d) ~/ 7,
    CalendarMode.three => daysBetween(_epoch, d) ~/ 3,
    _ => daysBetween(_epoch, d),
  };

  DateTime _dateOf(int page) => switch (_mode) {
    CalendarMode.month => DateTime(2000, page + 1),
    CalendarMode.week => addDays(_weekEpoch, page * 7),
    CalendarMode.three => addDays(_epoch, page * 3),
    _ => addDays(_epoch, page),
  };

  void _setMode(CalendarMode mode, [DateTime? day]) {
    if (mode == _mode && day == null) return;
    final old = _pager;
    setState(() {
      _mode = mode;
      if (day != null) _day = dateOnly(day);
      _pager = PageController(initialPage: _pageOf(_day));
    });
    // The old pager is still attached until this frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
    _store.setSetting('calendar_mode', mode.name);
  }

  void _goTo(DateTime day) {
    setState(() => _day = dateOnly(day));
    final pager = _pager!;
    if (!pager.hasClients) return;
    final page = _pageOf(_day);
    final near = (page - (pager.page ?? page)).abs() <= 2;
    final time = Motion.of(context, Motion.move);
    if (!near || time == Duration.zero) return pager.jumpToPage(page);
    _heading = page;
    go(
      pager
          .animateToPage(page, duration: time, curve: Motion.curve)
          .whenComplete(() => _heading = null),
    );
  }

  void _pageChanged(int page) {
    if (_heading != null && _heading != page) return;
    final start = _dateOf(page);
    final today = _store.today;
    final span = switch (_mode) {
      CalendarMode.month => DateTime(start.year, start.month + 1, 0).day,
      CalendarMode.week => 7,
      CalendarMode.three => 3,
      _ => 1,
    };
    final last = addDays(start, span - 1);
    if (!_day.isBefore(start) && !_day.isAfter(last)) return;
    setState(() {
      _day = !today.isBefore(start) && !today.isAfter(last) ? today : start;
    });
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final hub = context.app.calendars;
    final shown = store.setting<bool>('calendar_repeats') != false;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        hub.ensure(
          DateTime(_day.year, _day.month - 1),
          DateTime(_day.year, _day.month + 2),
        );
      }
    });

    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final items = CalendarItems(
          store,
          hub,
          projectId: widget.projectId,
          repeats: shown,
        );
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Screen.side, 6, 8, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      hint: 'Choose a date',
                      child: InkWell(
                        onTap: () async {
                          final d = await pickDay(
                            context,
                            title: 'Go to',
                            second: 'date',
                            value: _day,
                          );
                          if (d != null) _goTo(d);
                        },
                        child: TwoTone(
                          monthNames[_day.month - 1],
                          '${_day.year}',
                          style: widget.showHeader
                              ? context.type.headlineLarge
                              : context.type.headlineMedium,
                        ),
                      ),
                    ),
                  ),
                  _TodayTile(
                    day: store.today,
                    active: _day == store.today,
                    onTap: () => _goTo(store.today),
                  ),
                  QuietIcon(
                    LucideIcons.panelBottom,
                    label: _tray ? 'Hide unscheduled' : 'Show unscheduled',
                    selected: _tray,
                    onPressed: () => setState(() => _tray = !_tray),
                  ),
                  QuietIcon(
                    LucideIcons.slidersHorizontal,
                    label: 'Calendar options',
                    onPressed: () => _options(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Segments<CalendarMode>(
                value: _mode,
                options: {for (final m in CalendarMode.values) m: m.label},
                onChanged: _setMode,
              ),
            ),
            Expanded(
              child: switch (_mode) {
                CalendarMode.month => _month(items),
                CalendarMode.agenda => _agenda(items),
                _ => _grid(items),
              },
            ),
            AnimatedSize(
              duration: Motion.of(context, Motion.move),
              curve: Motion.curve,
              alignment: Alignment.topCenter,
              child: _tray
                  ? UnscheduledTray(
                      tasks: items.unscheduled,
                      onAdd: () =>
                          showQuickAdd(context, projectId: widget.projectId),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        );
      },
    );
  }

  Widget _month(CalendarItems items) {
    final c = context.ink;
    final store = _store;
    return Column(
      children: [
        WeekdayRow(weekStart: store.weekStart),
        Expanded(
          flex: _wide ? 1 : 58,
          child: PageView.builder(
            key: const ValueKey('month'),
            controller: _pager,
            itemCount: _pages,
            onPageChanged: _pageChanged,
            itemBuilder: (_, page) => MonthGrid(
              month: _dateOf(page),
              selected: _day,
              weekStart: store.weekStart,
              items: items,
              onSelect: (d) => setState(() => _day = d),
              onOpen: (d) => _setMode(CalendarMode.day, d),
              onAdd: (d) =>
                  showQuickAdd(context, day: d, projectId: widget.projectId),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: _wide ? 'Show the day below the month' : 'Show the full month',
          child: InkWell(
            onTap: () => setState(() => _wide = !_wide),
            child: Container(
              width: double.infinity,
              height: 28,
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.ink, width: 2.5)),
              ),
              child: Icon(
                _wide ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                size: 16,
                color: c.body,
              ),
            ),
          ),
        ),
        if (!_wide)
          Expanded(
            flex: 42,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(8, 0, 12, 96),
              children: [
                AgendaDay(
                  day: _day,
                  items: items,
                  projectId: widget.projectId,
                  showEmpty: true,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _grid(CalendarItems items) {
    final span = switch (_mode) {
      CalendarMode.week => 7,
      CalendarMode.three => 3,
      _ => 1,
    };
    return PageView.builder(
      key: ValueKey(_mode),
      controller: _pager,
      itemCount: _pages,
      onPageChanged: _pageChanged,
      itemBuilder: (_, page) => TimeGrid(
        first: _dateOf(page),
        span: span,
        items: items,
        scroll: _scroll,
        hourHeight: _store.setting<num>('calendar_hour')?.toDouble() ?? 56,
        onOpenDay: (d) => _setMode(CalendarMode.day, d),
        onAdd: (at, timed) => showQuickAdd(
          context,
          day: at,
          timed: timed,
          projectId: widget.projectId,
        ),
      ),
    );
  }

  Widget _agenda(CalendarItems items) {
    final overdue = _day == _store.today ? items.overdue : const <Task>[];
    return Column(
      children: [
        WeekStrip(
          selected: _day,
          weekStart: _store.weekStart,
          items: items,
          onSelect: (d) => setState(() => _day = d),
        ),
        Expanded(
          child: ListView.builder(
            key: ValueKey(_day),
            padding: const EdgeInsets.fromLTRB(8, 0, 12, 96),
            itemCount: 91,
            itemBuilder: (context, i) {
              if (i > 0) {
                return AgendaDay(
                  day: addDays(_day, i - 1),
                  items: items,
                  projectId: widget.projectId,
                );
              }
              if (overdue.isEmpty) return const SizedBox();
              return Column(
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
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _options(BuildContext context) {
    final store = _store;
    final repeats = store.setting<bool>('calendar_repeats') != false;
    final hour = store.setting<num>('calendar_hour')?.toInt() ?? 56;
    return showActions(context, 'Calendar', [
      SheetAction(
        'Show future repeats',
        LucideIcons.repeat,
        () => store.setSetting('calendar_repeats', !repeats),
        selected: repeats,
      ),
      for (final (label, value) in const [
        ('Compact hours', 40),
        ('Regular hours', 56),
        ('Tall hours', 84),
      ])
        SheetAction(
          label,
          LucideIcons.clock,
          () => store.setSetting('calendar_hour', value),
          selected: hour == value,
        ),
      SheetAction(
        'Refresh events',
        LucideIcons.refreshCw,
        () => go(context.app.calendars.reload()),
      ),
    ]);
  }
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

class _TodayTile extends StatelessWidget {
  const _TodayTile({
    required this.day,
    required this.active,
    required this.onTap,
  });
  final DateTime day;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Go to today',
    child: InkResponse(
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          // A tiny calendar page with today's number.
          child: Ink(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: context.ink.ink, width: 4),
                left: BorderSide(color: context.ink.ink, width: 1.5),
                right: BorderSide(color: context.ink.ink, width: 1.5),
                bottom: BorderSide(color: context.ink.ink, width: 1.5),
              ),
              color: active ? context.ink.tint : null,
            ),
            child: Center(
              child: MediaQuery.withNoTextScaling(
                child: Text(
                  '${day.day}',
                  semanticsLabel: 'Go to today, ${shortDate(day)}',
                  style: context.type.labelSmall?.copyWith(
                    color: context.ink.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// One week of days with dots for what is planned.
class WeekStrip extends StatelessWidget {
  const WeekStrip({
    super.key,
    required this.selected,
    required this.weekStart,
    required this.items,
    required this.onSelect,
  });
  final DateTime selected;
  final int weekStart;
  final CalendarItems items;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final start = weekStartOf(selected, weekStart);
    return GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v.abs() > 150) onSelect(addDays(selected, v < 0 ? 7 : -7));
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.line)),
        ),
        child: Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: () {
                  final d = addDays(start, i);
                  final count = items.tasksOn(d).length;
                  return Semantics(
                    button: true,
                    selected: d == selected,
                    label:
                        '${weekdayNames[d.weekday - 1]} ${d.day}, '
                        '${plural(count, 'task')}',
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: () => onSelect(d),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            Text(
                              weekdayShort(d)[0],
                              style: context.type.labelSmall,
                            ),
                            const Gap(2),
                            DayNumber(
                              d.day,
                              today: d == items.today,
                              selected: d == selected,
                            ),
                            const Gap(3),
                            Container(
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                color: count > 0
                                    ? c.accent
                                    : Colors.transparent,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }(),
              ),
          ],
        ),
      ),
    );
  }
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
