import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/models.dart';
import 'discover_page.dart';
import 'episode_lists.dart';
import 'library_page.dart';
import 'player.dart';
import 'podcasts_page.dart';
import 'reading_now.dart';
import 'search_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

typedef _Tab = ({String title, IconData icon, IconData open, Widget page});

const List<_Tab> _tabs = [
  (
    title: 'Home',
    icon: CupertinoIcons.square_stack,
    open: CupertinoIcons.square_stack_fill,
    page: ReadingNow(),
  ),
  (
    title: 'Books',
    icon: CupertinoIcons.book,
    open: CupertinoIcons.book_fill,
    page: LibraryPage(),
  ),
  (
    title: 'Audiobooks',
    icon: CupertinoIcons.headphones,
    open: CupertinoIcons.headphones,
    page: LibraryPage(audio: true),
  ),
  (
    title: 'Podcasts',
    icon: CupertinoIcons.antenna_radiowaves_left_right,
    open: CupertinoIcons.antenna_radiowaves_left_right,
    page: PodcastsPage(),
  ),
  (
    title: 'Search',
    icon: CupertinoIcons.search,
    open: CupertinoIcons.search,
    page: SearchPage(),
  ),
];

const _Tab _settings = (
  title: 'Settings',
  icon: CupertinoIcons.gear,
  open: CupertinoIcons.gear,
  page: SizedBox(),
);

/// The tabs, each with its own way back, and the player above them.
class Home extends StatefulWidget {
  const Home({super.key});

  static final _key = GlobalKey<_HomeState>();
  static Widget create() => Home(key: _key);

  /// Opens a page in the tab that is showing.
  static void open(Widget page) {
    final s = _key.currentState;
    final navigator = s?._navigators[s._tab].currentState;
    if (navigator != null) unawaited(push(navigator.context, page));
  }

  /// Opens a page on top of the tabs, whatever was there. False while the tabs
  /// are not on the screen yet.
  static bool openOver(Widget page) {
    final context = _key.currentContext;
    if (context == null) return false;
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    open(page);
    return true;
  }

  static void show(int tab) => _key.currentState?._show(tab);

  /// Where the tabs are, once they are on the screen.
  static BuildContext? get context => _key.currentContext;

  /// Goes back one page. False when there is none to go back to.
  static bool back() => _key.currentState?._back() ?? false;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _tab = 0;
  final _seen = {0};
  final _navigators = [for (final _ in _tabs) GlobalKey<NavigatorState>()];
  final _firsts = [for (final _ in _tabs) GlobalKey()];

  /// What each tab shows on top, by the names the sidebar gave.
  late final _tops = [
    for (final _ in _tabs)
      _Top(
        () => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        }),
      ),
  ];

  bool _back() {
    final navigator = _navigators[_tab].currentState;
    if (navigator == null || !navigator.canPop()) return false;
    unawaited(navigator.maybePop());
    return true;
  }

  /// Shows a page of the sidebar: in its tab, with nothing in between.
  void _go(int tab, String name, Widget page) {
    if (tab == _tab && _tops[tab].name == name) return;
    void open() {
      final navigator = _navigators[tab].currentState;
      if (navigator == null) return;
      navigator.popUntil((r) => r.isFirst);
      unawaited(push(navigator.context, page, name: name));
    }

    if (tab == _tab) return open();
    final seen = _seen.contains(tab);
    setState(() {
      _tab = tab;
      _seen.add(tab);
    });
    if (seen) return open();
    WidgetsBinding.instance.addPostFrameCallback((_) => open());
  }

  void _show(int tab) {
    if (tab == _tab) {
      final navigator = _navigators[tab].currentState;
      return navigator?.canPop() ?? false
          ? navigator!.popUntil((r) => r.isFirst)
          : _toTop(tab);
    }
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _tab = tab;
      _seen.add(tab);
    });
  }

  /// Back up to where the page of a tab begins.
  void _toTop(int tab) {
    final page = _firsts[tab].currentContext;
    final list = page == null ? null : PrimaryScrollController.maybeOf(page);
    if (list == null || !list.hasClients) return;
    final at = list.positions.last;
    if (App.of(context).settings.paper) return at.jumpTo(0);
    // All of a long list would not be ready in time to be seen.
    final near = at.viewportDimension * 3;
    if (at.pixels > near) at.jumpTo(near);
    unawaited(
      at.animateTo(
        0,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// The pages, which only know of the room that is left for them.
  Widget _pages(Room room, Size size, EdgeInsets padding) => Shell(
    room: room,
    child: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(padding: padding, size: size),
        child: Stack(
          children: [
            for (final (i, t) in _tabs.indexed)
              if (_seen.contains(i))
                Offstage(
                  offstage: i != _tab,
                  child: TickerMode(
                    enabled: i == _tab,
                    child: HeroControllerScope.none(
                      child: Navigator(
                        key: _navigators[i],
                        observers: [_tops[i]],
                        onGenerateRoute: (_) => CupertinoPageRoute<void>(
                          builder: (_) =>
                              KeyedSubtree(key: _firsts[i], child: t.page),
                        ),
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    final safe = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context), room = Room.of(size);
    final home = ListenableBuilder(
      listenable: app.player,
      builder: (context, _) {
        final playing = app.player.isOpen;
        if (room == Room.tabs) {
          return _narrow(context, size, safe, playing: playing);
        }
        final side = room == Room.rail ? _Rail.width : _Sidebar.width;
        // The bar of a window takes its room; the one of a tablet floats.
        final under = playing && onDesk
            ? PlayerBar.heightIn(size) + safe.bottom
            : 0.0;
        final pages = _pages(
          room,
          Size(size.width - side - safe.left, size.height - under),
          safe.copyWith(
            left: 0,
            bottom: !playing
                ? safe.bottom
                : onDesk
                ? 0
                : safe.bottom + MiniPlayer.floating,
          ),
        );
        final top = _tops[_tab].name;
        final nav = room == Room.rail
            ? _Rail(_tab, _show)
            : _Sidebar(_tab, top, _show, _go);
        final line = Container(width: .5, color: context.colors.hair);
        return ColoredBox(
          color: context.colors.paper,
          child: onDesk
              ? Column(
                  children: [
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          nav,
                          line,
                          Expanded(child: pages),
                        ],
                      ),
                    ),
                    if (playing) const PlayerBar(),
                  ],
                )
              : Row(
                  children: [
                    nav,
                    line,
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(child: pages),
                          if (playing)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: safe.bottom,
                              child: const MiniPlayer(wide: true),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        );
      },
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (done, _) async {
        if (done || _back()) return;
        if (_tab != 0) return setState(() => _tab = 0);
        await SystemNavigator.pop();
      },
      // The web's back button comes as a pop of its own.
      child: kIsWeb || !onDesk
          ? home
          : Listener(
              onPointerDown: (e) {
                if (e.buttons == kBackMouseButton) _back();
              },
              child: home,
            ),
    );
  }

  Widget _narrow(
    BuildContext context,
    Size size,
    EdgeInsets safe, {
    required bool playing,
  }) {
    final mini = playing ? MiniPlayer.over(context) : 0.0;
    final under = _TabBar.height + safe.bottom;
    return StepsBack(
      child: Stack(
        children: [
          Positioned.fill(
            child: _pages(Room.tabs, size, safe.copyWith(bottom: under + mini)),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ValueListenableBuilder(
              valueListenable: StepsBack.at,
              child: _TabBar(_tab, _show, safe.bottom, over: mini),
              // Out of view as the player comes up, just ahead of its edge.
              builder: (context, at, child) => Transform.translate(
                offset: Offset(0, at * (under + mini - MiniPlayer.height)),
                child: child,
              ),
            ),
          ),
          if (playing)
            Positioned(
              left: 0,
              right: 0,
              bottom: under,
              child: const MiniPlayer(),
            ),
        ],
      ),
    );
  }
}

/// Keeps the name of the page on top.
class _Top extends NavigatorObserver {
  _Top(this.changed);
  final VoidCallback changed;
  String? name;

  void _set(Route<dynamic>? top) {
    final to = top == null || top.isFirst ? null : top.settings.name;
    if (to == name) return;
    name = to;
    changed();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Further pages belong to the one they were opened from.
    if (route.settings.name != null) _set(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name != null) _set(previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      didPop(route, previousRoute);
}

class _TabBar extends StatelessWidget {
  const _TabBar(this.tab, this.onTap, this.safe, {required this.over});
  final int tab;
  final ValueChanged<int> onTap;
  final double safe;

  /// How high what floats over it reaches.
  final double over;
  static const height = 50.0;

  /// The room of each tab, with the same space between each of them and the
  /// next. In tabs of one width, short names have holes around them.
  static List<double> _spread(BuildContext context, double room) {
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    );
    final names = [
      for (final t in _tabs)
        () {
          painter
            // Always as if it were open, or the others would move aside.
            ..text = TextSpan(text: t.title, style: _Face.name(context, true))
            ..layout();
          return math.max(24.0, painter.width);
        }(),
    ];
    painter.dispose();
    final space = (room - names.fold(0, (a, b) => a + b)) / names.length;
    // Large letters need all the room there is, and get smaller to fit.
    return space < 8
        ? [for (final _ in names) 1]
        : [for (final n in names) n + space];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors, floats = over > 0 && !c.eink;
    final bar = Frosted(
      color: c.paper.withValues(alpha: floats ? .92 : .86),
      child: Container(
        height: height + safe,
        padding: EdgeInsets.only(bottom: safe),
        decoration: BoxDecoration(
          border: floats
              ? null
              : Border(top: BorderSide(color: c.hair, width: .5)),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = _spread(context, box.maxWidth);
            return Row(
              children: [
                for (final (i, t) in _tabs.indexed)
                  Expanded(
                    flex: (wide[i] * 100).round(),
                    child: Semantics(
                      selected: i == tab,
                      child: Tap(
                        label: t.title,
                        onTap: () => onTap(i),
                        child: _Face(t, on: i == tab, size: 24, gap: 2),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
    if (!floats) return bar;
    // The page fades out beneath the player, and no line cuts it off.
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        IgnorePointer(
          child: Container(
            height: over + 14,
            margin: EdgeInsets.only(bottom: height + safe),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  c.paper.withValues(alpha: 0),
                  c.paper.withValues(alpha: .92),
                ],
              ),
            ),
          ),
        ),
        bar,
      ],
    );
  }
}

/// The icon and the name of a tab. The one that is open has heavier lines, as
/// not every icon has a filled one.
class _Face extends StatelessWidget {
  const _Face(this.tab, {required this.on, this.size = 22, this.gap = 4});
  final _Tab tab;
  final bool on;
  final double size;
  final double gap;

  static TextStyle name(BuildContext context, bool on) => context.note.copyWith(
    fontSize: 10.5,
    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors, color = on ? c.ink : c.dim;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        BoldIcon(
          on ? tab.open : tab.icon,
          size: size,
          color: color,
          by: on ? .032 : .014,
        ),
        SizedBox(height: gap),
        ExcludeSemantics(
          // The narrowest phones have no room for the longest name.
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                tab.title,
                maxLines: 1,
                style: name(context, on).copyWith(
                  color: color,
                  // There is nothing between this weight and the next.
                  shadows: on || c.eink
                      ? null
                      : [Shadow(color: color, offset: const Offset(.14, 0))],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The tabs at the side of a window that is not wide.
class _Rail extends StatelessWidget {
  const _Rail(this.tab, this.onTap);
  final int tab;
  final ValueChanged<int> onTap;
  static const width = 84.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget item(_Tab tab, VoidCallback onTap, bool on) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Semantics(
        selected: on,
        child: Tap(
          label: tab.title,
          onTap: onTap,
          child: Container(
            width: double.infinity,
            height: 54,
            decoration: BoxDecoration(
              color: on && !c.eink ? c.ink.withValues(alpha: .09) : null,
              border: on ? c.edge : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: _Face(tab, on: on),
          ),
        ),
      ),
    );
    return ColoredBox(
      color: c.fill.withValues(alpha: .5),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: width,
          child: CustomScrollView(
            slivers: [
              const SliverPadding(padding: EdgeInsets.only(top: _above)),
              SliverList.list(
                children: [
                  for (final (i, t) in _tabs.indexed)
                    item(t, () => onTap(i), i == tab),
                ],
              ),
              SliverFillRemaining(
                hasScrollBody: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: item(_settings, () => openSettings(context), false),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Mac's three round buttons lie over the corner of the window.
const _above = kIsWeb ? 12.0 : 40.0;

/// Everything there is to go to.
class _Sidebar extends StatelessWidget {
  const _Sidebar(this.tab, this.top, this.onTab, this.onPage);
  final int tab;

  /// The name of the page on top, if it was opened from here.
  final String? top;
  final ValueChanged<int> onTab;
  final void Function(int tab, String name, Widget page) onPage;
  static const width = 244.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, app = App.of(context);
    final lib = app.library, pods = app.podcasts;
    Widget row(
      String title,
      IconData icon,
      VoidCallback onTap,
      bool on, {
      int? count,
    }) => Builder(
      builder: (context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
        child: Semantics(
          selected: on,
          child: Tap(
            onTap: onTap,
            child: Container(
              height: onDesk ? 34 : 38,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: on && !c.eink ? c.ink.withValues(alpha: .09) : null,
                border: on ? c.edge : null,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: c.ink),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: on
                          ? context.strong.copyWith(fontSize: 15)
                          : context.label.copyWith(fontSize: 15),
                    ),
                  ),
                  if ((count ?? 0) > 0) Text('$count', style: context.note),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    Widget head(String title) => Container(
      height: 50,
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.fromLTRB(22, 0, 14, 10),
      child: Text(
        title,
        style: context.note.copyWith(fontWeight: FontWeight.w600),
      ),
    );
    Widget page(
      int tab,
      String name,
      String title,
      IconData icon,
      Widget page, {
      int? count,
    }) => row(
      title,
      icon,
      () => onPage(tab, name, page),
      this.tab == tab && top == name,
      count: count,
    );
    return Container(
      width: width + MediaQuery.paddingOf(context).left,
      color: c.fill.withValues(alpha: .5),
      child: SafeArea(
        right: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([lib, pods]),
          builder: (context, _) => Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(top: _above, bottom: 20),
                  children: [
                    for (final (i, t) in _tabs.indexed)
                      row(
                        t.title,
                        i == tab ? t.open : t.icon,
                        () => onTab(i),
                        i == tab && top == null,
                      ),
                    head('Podcasts'),
                    page(
                      3,
                      'next',
                      'Up Next',
                      CupertinoIcons.text_insert,
                      const UpNextPage(),
                      count: pods.upNext.length,
                    ),
                    page(
                      3,
                      'fresh',
                      'New Releases',
                      CupertinoIcons.sparkles,
                      const NewReleases(),
                      count: pods.fresh.length,
                    ),
                    page(
                      3,
                      'begun',
                      'In Progress',
                      CupertinoIcons.play_circle,
                      const InProgress(),
                      count: pods.begun.length,
                    ),
                    page(
                      3,
                      'yours',
                      'Your Episodes',
                      CupertinoIcons.tray_full,
                      const YourEpisodes(),
                    ),
                    page(
                      3,
                      'discover',
                      'Discover',
                      CupertinoIcons.compass,
                      const DiscoverPage(),
                    ),
                    head('Books'),
                    page(
                      1,
                      'want',
                      'Want to Read',
                      CupertinoIcons.arrow_right_circle,
                      ShelfPage.want,
                      count: lib.wanted.length,
                    ),
                    for (final kind in ShelfKind.values)
                      for (final s in lib.shelves)
                        if (s.kind == kind)
                          page(
                            1,
                            'shelf:${s.id}',
                            s.name,
                            iconOfShelf(s),
                            ShelfPage.of(s),
                          ),
                  ],
                ),
              ),
              row(
                'Settings',
                CupertinoIcons.gear,
                () => openSettings(context),
                false,
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
