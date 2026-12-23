import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/day_layout.dart';
import '../../core/models.dart';
import '../../data/store.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../tasks/quick_add.dart';
import '../common/theme.dart';
import 'agenda.dart';
import 'calendar_items.dart';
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
  final _list = GlobalKey<AgendaState>();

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
    if (_mode == CalendarMode.agenda) return _list.currentState?.show(_day);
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

  /// The list passes many days at once. Only the title and the button for today
  /// depend on them.
  void _listMoved(DateTime day) {
    final before = _day;
    final today = _store.today;
    _day = day;
    if (before.year != day.year ||
        before.month != day.month ||
        (before == today) != (day == today)) {
      setState(() {});
    }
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
        page: page,
        pager: _pager!,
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

  Widget _agenda(CalendarItems items) => Agenda(
    key: _list,
    initialDay: _day,
    items: items,
    projectId: widget.projectId,
    onDay: _listMoved,
  );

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
