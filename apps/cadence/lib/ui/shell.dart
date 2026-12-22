import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../data/store.dart';
import '../data/todoist_api.dart';
import 'app_scope.dart';
import 'browse_screen.dart';
import 'calendar/calendar_view.dart';
import 'focus_screen.dart';
import 'format.dart';
import 'habits_screen.dart';
import 'kit.dart';
import 'quick_add.dart';
import 'task_actions.dart';
import 'theme.dart';
import 'today_screen.dart';

/// Four tabs around one capture button. Each tab keeps its own history.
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
  }

  @override
  void dispose() {
    _opened.removeListener(_openNotice);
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

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _keys[_tab].currentState?.maybePop();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Column(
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
        bottomNavigationBar: keyboard ? null : _bar(context),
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
              constraints: const BoxConstraints(minHeight: 54),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: Motion.of(context, Motion.state),
                    height: 2.5,
                    width: active ? 18 : 0,
                    color: c.ink,
                  ),
                  const Gap(5),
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

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            item(0),
            item(1),
            Semantics(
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
                  dimension: 50,
                  child: Icon(LucideIcons.plus, color: c.onInk, size: 24),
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
