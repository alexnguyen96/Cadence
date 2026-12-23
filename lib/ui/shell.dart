import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../data/store.dart';
import '../data/todoist_api.dart';
import 'common/app_scope.dart';
import 'tasks/browse_screen.dart';
import 'calendar/calendar_view.dart';
import 'calendar/event_sheet.dart';
import 'focus/focus_screen.dart';
import 'common/format.dart';
import 'focus/habits_screen.dart';
import 'common/kit.dart';
import 'tasks/quick_add.dart';
import 'tasks/task_actions.dart';
import 'common/theme.dart';
import 'tasks/today_screen.dart';
import 'settings/settings_screen.dart';
import 'tasks/search_screen.dart';

/// Four tabs around one capture button, or beside it where there is room. Each
/// tab keeps its own history.
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  final _keys = List.generate(4, (_) => GlobalKey<NavigatorState>());
  final _visited = {0};
  late final ValueNotifier<String?> _opened;

  /// Whether a sheet above the pages opened the keyboard. The pages behind it
  /// then stay as they are, also while both slide away.
  bool _sheetTypes = false;
  bool _typing = false;
  Timer? _sheetGone;

  /// From this width on, the tabs stand at the side.
  static const _wide = 720.0;

  static const _tabs = [
    ('Today', LucideIcons.calendarCheck),
    ('Calendar', LucideIcons.calendarDays),
    ('Focus', LucideIcons.timer),
    ('Browse', LucideIcons.layoutGrid),
  ];

  @override
  void initState() {
    super.initState();
    _opened = context.app.opened..addListener(_openNotice);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openNotice());
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final covered = ModalRoute.isCurrentOf(context) == false;
    if (typing != _typing) {
      _typing = typing;
      _sheetTypes = typing && covered;
    }
    _sheetGone?.cancel();
    if (!_sheetTypes || covered) return;
    // A keyboard that is still there after this belongs to the page.
    _sheetGone = Timer(
      const Duration(milliseconds: 500),
      () => setState(() => _sheetTypes = false),
    );
  }

  @override
  void dispose() {
    _sheetGone?.cancel();
    _opened.removeListener(_openNotice);
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  void _openNotice() {
    final payload = _opened.value;
    if (payload == null || !mounted) return;
    _opened.value = null;
    if (payload == 'focus') {
      _select(2);
    } else if (payload.startsWith('task:')) {
      unawaited(TaskActions.open(context, payload.substring(5)));
    } else if (payload.startsWith('event:')) {
      _select(1);
      final event = context.app.events.remindedEvent(payload.substring(6));
      if (event != null) unawaited(showEvent(context, event));
    } else if (payload == 'habits') {
      _select(3);
      // The tab may be built for the first time in this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final inner = _keys[3].currentState;
        inner?.push(
          MaterialPageRoute<void>(builder: (_) => const HabitsScreen()),
        );
      });
    } else {
      _select(0);
    }
  }

  /// Android's back button: through the open pages, then to Today, then out.
  Future<void> _back() async {
    if (await _keys[_tab].currentState?.maybePop() ?? false) return;
    if (_tab != 0) return _select(0);
    await SystemNavigator.pop();
  }

  void _select(int tab) {
    if (tab == _tab) {
      _keys[tab].currentState?.popUntil((r) => r.isFirst);
      return;
    }
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
  }

  /// Todoist's own keys where they exist: Q adds a task and / searches.
  bool _key(KeyEvent event) {
    if (event is! KeyDownEvent ||
        context.app.lock.isLocked ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    final command = keys.isMetaPressed || keys.isControlPressed;
    final focused = FocusManager.instance.primaryFocus?.context;
    final typing =
        focused?.widget is EditableText ||
        focused?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (typing && !command) return false;

    final VoidCallback? run = switch (event.logicalKey) {
      LogicalKeyboardKey.keyQ when !command => _add,
      LogicalKeyboardKey.keyN when command => _add,
      LogicalKeyboardKey.slash when !command => () => _show(
        const SearchScreen(),
      ),
      LogicalKeyboardKey.keyF when command => () => _show(const SearchScreen()),
      LogicalKeyboardKey.comma when command => () => _show(
        const SettingsScreen(),
      ),
      LogicalKeyboardKey.digit1 when command => () => _select(0),
      LogicalKeyboardKey.digit2 when command => () => _select(1),
      LogicalKeyboardKey.digit3 when command => () => _select(2),
      LogicalKeyboardKey.digit4 when command => () => _select(3),
      _ => null,
    };
    run?.call();
    return run != null;
  }

  void _show(Widget page) => _keys[_tab].currentState?.push(
    MaterialPageRoute<void>(builder: (_) => page),
  );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: !_sheetTypes
          ? media
          : media.copyWith(
              viewInsets: media.viewInsets.copyWith(bottom: 0),
              // The keyboard also takes the space of the home bar.
              padding: media.padding.copyWith(bottom: media.viewPadding.bottom),
            ),
      child: Builder(builder: _pages),
    );
  }

  Widget _pages(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final wide = MediaQuery.sizeOf(context).width >= _wide;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_back());
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: _beside(
          wide ? _rail(context) : null,
          Column(
            children: [
              const SyncBanner(),
              Expanded(
                // The banner already covers the status bar area.
                child: Builder(
                  // This context already knows about the tab bar.
                  builder: (context) => MediaQuery.removePadding(
                    context: context,
                    removeTop: SyncBanner.isNeeded(context.store),
                    child: IndexedStack(
                      index: _tab,
                      children: [
                        for (var i = 0; i < 4; i++)
                          !_visited.contains(i)
                              ? const SizedBox()
                              : TickerMode(
                                  enabled: i == _tab,
                                  child: Navigator(
                                    key: _keys[i],
                                    onGenerateRoute: (_) =>
                                        MaterialPageRoute<void>(
                                          builder: (_) => switch (i) {
                                            0 => const TodayScreen(),
                                            1 => const CalendarScreen(),
                                            2 => const FocusScreen(),
                                            _ => const BrowseScreen(),
                                          },
                                        ),
                                  ),
                                ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_tab != 2) MiniFocus(onOpen: () => _select(2)),
            ],
          ),
        ),
        bottomNavigationBar: keyboard || wide ? null : _bar(context),
      ),
    );
  }

  /// The same tree with and without [rail], so turning a tablet keeps the
  /// open pages.
  static Widget _beside(Widget? rail, Widget body) => Row(
    children: [
      SizedBox(width: rail == null ? 0 : 208, child: rail),
      Expanded(child: body),
    ],
  );

  Widget _rail(BuildContext context) {
    final c = context.ink;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(right: BorderSide(color: c.line)),
      ),
      child: SafeArea(
        right: false,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            BlockButton('Add task', icon: LucideIcons.plus, onPressed: _add),
            const Gap(16),
            for (final (i, (label, icon)) in _tabs.indexed)
              Semantics(
                button: true,
                selected: i == _tab,
                child: InkWell(
                  borderRadius: Corners.small,
                  onTap: () => _select(i),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 46),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: i == _tab ? c.ink : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(icon, size: 20, color: i == _tab ? c.ink : c.body),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            label,
                            style: context.type.titleSmall?.copyWith(
                              color: i == _tab ? c.ink : c.body,
                            ),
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
    );
  }

  Widget _bar(BuildContext context) {
    final c = context.ink;
    Widget item(int i) {
      final (label, icon) = _tabs[i];
      final active = i == _tab;
      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          label: label,
          excludeSemantics: true,
          child: InkResponse(
            onTap: () => _select(i),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 55),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    // The symbols leave one pixel free at their top.
                    height: BarEdge.line + BarEdge.space - 1,
                    child: Align(
                      alignment: const Alignment(0, .1),
                      child: AnimatedContainer(
                        duration: Motion.of(context, Motion.state),
                        height: 2.5,
                        width: active ? 18 : 0,
                        color: c.ink,
                      ),
                    ),
                  ),
                  Icon(icon, size: 21, color: active ? c.ink : c.body),
                  const Gap(3),
                  Text(
                    label,
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.3),
                    style: context.type.labelSmall?.copyWith(
                      color: active ? c.ink : c.body,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return CustomPaint(
      painter: BarEdge(fill: c.surface, color: c.line),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            item(0),
            item(1),
            Padding(
              padding: const EdgeInsets.only(top: BarEdge.buttonTop),
              child: Semantics(
                button: true,
                label: 'Add task',
                onTap: _add,
                excludeSemantics: true,
                child: PressBox(
                  fill: c.ink,
                  pressed: c.onInk.withValues(alpha: .18),
                  shape: const CircleBorder(),
                  elevation: 3,
                  onTap: _add,
                  child: SizedBox.square(
                    dimension: BarEdge.button,
                    child: Icon(LucideIcons.plus, color: c.onInk, size: 24),
                  ),
                ),
              ),
            ),
            item(2),
            item(3),
          ],
        ),
      ),
    );
  }

  void _add() => showQuickAdd(
    context,
    // On Today a new task is for today unless the text says otherwise.
    day: _tab == 0 ? context.app.store.today : null,
  );
}

/// The tab bar and the line above it. The line rises over the add button in
/// one curve, and keeps as far from it as from the symbols of the tabs. The
/// rise lies above the bar's own area, so the page keeps its height.
class BarEdge extends CustomPainter {
  const BarEdge({required this.fill, required this.color});
  final Color fill;
  final Color color;

  static const line = 1.0;
  static const space = 12.0;
  static const button = 50.0;
  static const buttonTop = 3.0;

  /// The radius with which the line leaves the straight part.
  static const _bend = 28.0;

  /// The middle of the line, from left to right.
  static Path path(double width) {
    const y = line / 2;
    const radius = button / 2 + space + y;
    const centre = buttonTop + button / 2;
    const reach = radius + _bend;
    const drop = centre - y + _bend;
    final side = sqrt(reach * reach - drop * drop);
    // Where the bend passes into the arc around the button.
    final joint = Offset(side, -drop) * (radius / reach);
    final x = width / 2;
    return Path()
      ..moveTo(0, y)
      ..lineTo(x - side, y)
      ..arcToPoint(
        Offset(x - joint.dx, centre + joint.dy),
        radius: const Radius.circular(_bend),
        clockwise: false,
      )
      ..arcToPoint(
        Offset(x + joint.dx, centre + joint.dy),
        radius: const Radius.circular(radius),
      )
      ..arcToPoint(
        Offset(x + side, y),
        radius: const Radius.circular(_bend),
        clockwise: false,
      )
      ..lineTo(width, y);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final edge = path(size.width);
    canvas
      ..drawPath(
        Path.from(edge)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
        Paint()..color = fill,
      )
      ..drawPath(
        edge,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = line,
      );
  }

  @override
  bool shouldRepaint(BarEdge old) => old.fill != fill || old.color != color;
}

/// Quiet unless something needs attention.
class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key});

  static bool isNeeded(AppStore store) =>
      store.phase == SyncPhase.unauthorized ||
      store.phase == SyncPhase.offline ||
      store.issues.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final c = context.ink;
    final (String, String?, VoidCallback?)? message = switch (store) {
      _ when store.phase == SyncPhase.unauthorized => (
        'Todoist signed you out',
        'Sign in',
        () => signInAgain(context),
      ),
      _ when store.issues.isNotEmpty => (
        '${plural(store.issues.length, 'change')} not accepted by Todoist',
        'Review',
        () => showIssues(context),
      ),
      _ when store.phase == SyncPhase.offline => (
        store.pendingCount == 0
            ? 'Offline'
            : 'Offline, ${plural(store.pendingCount, 'change')} waiting',
        'Retry',
        () => unawaited(store.sync()),
      ),
      _ => null,
    };
    return AnimatedSize(
      duration: Motion.of(context, Motion.state),
      alignment: Alignment.topCenter,
      child: message == null
          ? const SizedBox(width: double.infinity)
          : Material(
              color: c.tint,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.only(left: Screen.side, right: 8),
                  child: Row(
                    children: [
                      const Icon(LucideIcons.cloudOff, size: 16),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          message.$1,
                          style: context.type.labelMedium,
                        ),
                      ),
                      if (message.$2 != null)
                        TextButton(
                          onPressed: message.$3,
                          child: Text(message.$2!),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

Future<void> showIssues(BuildContext context) => showSheet<void>(context, (
  sheet,
) {
  final store = sheet.store;
  return SheetBody(
    title: 'Not',
    second: 'accepted',
    footer: BlockButton(
      'Clear list',
      onPressed: () {
        Navigator.of(sheet).pop();
        store.clearIssues();
      },
    ),
    children: [
      Text(
        'Todoist refused these changes. What you entered is kept here so you '
        'can enter it again.',
        style: sheet.type.bodySmall,
      ),
      for (final SyncIssue issue in store.issues)
        Line(
          title: issue.message,
          subtitle: issue.detail,
          icon: LucideIcons.triangleAlert,
        ),
    ],
  );
});

Future<void> signInAgain(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await context.app.signIn();
  } catch (e) {
    final problem = signInError(e);
    if (problem != null) {
      toastOn(
        messenger,
        problem,
        action: 'Use a token',
        onAction: () {
          if (context.mounted) unawaited(signInWithToken(context));
        },
      );
    }
  }
}

/// Offers both ways into a Todoist account.
Future<void> chooseSignIn(BuildContext context) =>
    showActions(context, 'Sign in to Todoist', [
      SheetAction(
        'On Todoist’s own page',
        LucideIcons.logIn,
        () => unawaited(signInAgain(context)),
      ),
      SheetAction(
        'With an API token',
        LucideIcons.keyRound,
        () => unawaited(signInWithToken(context)),
      ),
    ]);

/// The way in when Todoist's login page does not work.
Future<void> signInWithToken(BuildContext context) async {
  final app = context.app;
  final messenger = ScaffoldMessenger.of(context);
  final token = await askText(
    context,
    title: 'API',
    second: 'token',
    note:
        'In Todoist, open Settings, Integrations, Developer and copy the '
        'token. It gives full access to your account.',
    hint: 'Paste the token',
    action: 'Sign in',
    obscure: true,
  );
  if (token == null) return;
  try {
    await app.signInWithToken(token);
  } catch (e) {
    toastOn(messenger, signInError(e)!);
  }
}

/// Null when the user closed the login page.
String? signInError(Object e) => switch (e) {
  PlatformException(code: 'CANCELED') => null,
  TodoistException(:final message) => message,
  _ => 'Sign-in failed: $e',
};

/// The running interval, on every tab but Focus.
class MiniFocus extends StatelessWidget {
  const MiniFocus({super.key, required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final focus = context.app.focus;
    final c = context.ink;
    return ListenableBuilder(
      listenable: focus,
      builder: (context, _) {
        final a = focus.active;
        if (a == null || a.isWaiting) return const SizedBox();
        final left = a.remaining(focus.now);
        return Material(
          color: c.surface,
          child: InkWell(
            onTap: onOpen,
            child: Column(
              children: [
                LinearProgressIndicator(
                  minHeight: 2.5,
                  value: 1 - left / a.plannedSeconds,
                  backgroundColor: c.line,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Screen.side, 2, 8, 2),
                  child: Row(
                    children: [
                      Text(
                        countdown(left),
                        style: context.type.titleMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          phaseName(a.phase) +
                              (focus.task == null
                                  ? ''
                                  : ' · ${plain(focus.task!.title)}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.type.bodySmall,
                        ),
                      ),
                      if (!(a.isRunning && focus.preset.strict))
                        QuietIcon(
                          a.isPaused ? LucideIcons.play : LucideIcons.pause,
                          label: a.isPaused ? 'Resume focus' : 'Pause focus',
                          onPressed: a.isPaused ? focus.resume : focus.pause,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
