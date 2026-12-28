import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/models.dart';
import '../data/settings.dart';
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

/// The tabs, in the order they have from the start.
enum HomeTab {
  home(
    'Home',
    CupertinoIcons.square_stack,
    CupertinoIcons.square_stack_fill,
    ReadingNow(),
  ),
  books('Books', CupertinoIcons.book, CupertinoIcons.book_fill, LibraryPage()),
  audiobooks(
    'Audiobooks',
    CupertinoIcons.headphones,
    CupertinoIcons.headphones,
    LibraryPage(audio: true),
  ),
  podcasts(
    'Podcasts',
    CupertinoIcons.antenna_radiowaves_left_right,
    CupertinoIcons.antenna_radiowaves_left_right,
    PodcastsPage(),
  ),
  search('Search', CupertinoIcons.search, CupertinoIcons.search, SearchPage());

  const HomeTab(this.label, this.icon, this.open, this.page);
  final String label;
  final IconData icon, open;
  final Widget page;

  /// What their order and the hidden ones are kept under.
  static const key = 'tabs';

  /// The ones that are shown, in someone's own order. The settings cannot be
  /// opened from the search, so it is never left alone.
  static List<HomeTab> shown(Settings s) {
    final hidden = s.hiddenRows;
    final out = [
      for (final p in s.arranged(key, values))
        if (!hidden.contains('$key:${p.name}')) p,
    ];
    return out.any((p) => p != search) ? out : values;
  }
}

/// The tabs, each with its own way back, and the player above them.
class Home extends StatefulWidget {
  const Home({super.key});

  static final _key = GlobalKey<_HomeState>();
  static Widget create() => Home(key: _key);

  /// Opens a page in the tab that is showing.
  static void open(Widget page) {
    final s = _key.currentState;
    final navigator = s?._navigators[s._tab.index].currentState;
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

  static void show(HomeTab tab) => _key.currentState?._show(tab);

  /// Shows the tab at a place in the row. False when there are not as many.
  static bool showAt(int i) {
    final s = _key.currentState;
    if (s == null || i >= s._shown.length) return false;
    s._show(s._shown[i]);
    return true;
  }

  /// Where the tabs are, once they are on the screen.
  static BuildContext? get context => _key.currentContext;

  /// Goes back one page. False when there is none to go back to.
  static bool back() => _key.currentState?._back() ?? false;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  Settings? _settings;
  List<HomeTab> _shown = HomeTab.values;
  bool _names = true;
  HomeTab _tab = HomeTab.home;
  final _seen = <HomeTab>{};
  final _navigators = [
    for (final _ in HomeTab.values) GlobalKey<NavigatorState>(),
  ];
  final _firsts = [for (final _ in HomeTab.values) GlobalKey()];

  /// What each tab shows on top, by the names the sidebar gave.
  late final _tops = [
    for (final _ in HomeTab.values)
      _Top(
        () => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        }),
      ),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_settings != null) return;
    final s = _settings = App.of(context).settings..addListener(_arranged);
    _shown = HomeTab.shown(s);
    _names = s.tabNames;
    _open(_shown.first);
  }

  @override
  void dispose() {
    _settings?.removeListener(_arranged);
    super.dispose();
  }

  /// The tabs may have been put in order, or one of them hidden.
  void _arranged() {
    final now = HomeTab.shown(_settings!), names = _settings!.tabNames;
    if (listEquals(now, _shown) && names == _names) return;
    setState(() {
      if (_shown.contains(_tab) && !now.contains(_tab)) _open(now.first);
      _shown = now;
      _names = names;
    });
  }

  void _open(HomeTab tab) {
    _tab = tab;
    _seen.add(tab);
  }

  bool _back() {
    final navigator = _navigators[_tab.index].currentState;
    if (navigator == null || !navigator.canPop()) return false;
    unawaited(navigator.maybePop());
    return true;
  }

  /// Shows a page of the sidebar: in its tab, with nothing in between.
  void _go(HomeTab tab, String name, Widget page) {
    if (tab == _tab && _tops[tab.index].name == name) return;
    void open() {
      final navigator = _navigators[tab.index].currentState;
      if (navigator == null) return;
      navigator.popUntil((r) => r.isFirst);
      unawaited(push(navigator.context, page, name: name));
    }

    if (tab == _tab) return open();
    final seen = _seen.contains(tab);
    setState(() => _open(tab));
    if (seen) return open();
    WidgetsBinding.instance.addPostFrameCallback((_) => open());
  }

  void _show(HomeTab tab) {
    if (tab == _tab) {
      final navigator = _navigators[tab.index].currentState;
      return navigator?.canPop() ?? false
          ? navigator!.popUntil((r) => r.isFirst)
          : _toTop(tab);
    }
    unawaited(HapticFeedback.selectionClick());
    setState(() => _open(tab));
  }

  /// Back up to where the page of a tab begins.
  void _toTop(HomeTab tab) {
    final page = _firsts[tab.index].currentContext;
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
            for (final (i, t) in HomeTab.values.indexed)
              if (_seen.contains(t))
                Offstage(
                  offstage: t != _tab,
                  child: TickerMode(
                    enabled: t == _tab,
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
        final top = _tops[_tab.index].name;
        final nav = room == Room.rail
            ? _Rail(_shown, _tab, _show, names: _names)
            : _Sidebar(_shown, _tab, top, _show, _go);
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
        if (_tab != _shown.first) {
          return setState(() => _open(_shown.first));
        }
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
              child: _TabBar(
                _shown,
                _tab,
                _show,
                safe.bottom,
                over: mini,
                names: _names,
              ),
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
  const _TabBar(
    this.tabs,
    this.tab,
    this.onTap,
    this.safe, {
    required this.over,
    required this.names,
  });
  final List<HomeTab> tabs;
  final HomeTab tab;
  final ValueChanged<HomeTab> onTap;
  final double safe;
  final bool names;

  /// How high what floats over it reaches.
  final double over;
  static const height = 50.0;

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
        // As in Apple's own apps: every tab is as wide as the others, whatever
        // its name, and the icon lies in the middle of it.
        child: Row(
          children: [
            for (final t in tabs)
              Expanded(
                child: Semantics(
                  selected: t == tab,
                  child: Tap(
                    label: t.label,
                    onTap: () => onTap(t),
                    child: Padding(
                      padding: EdgeInsets.only(top: names ? 4 : 0),
                      child: _Face(
                        t.label,
                        t == tab ? t.open : t.icon,
                        on: t == tab,
                        size: names ? 24 : 27,
                        letters: 10,
                        named: names,
                        marked: true,
                      ),
                    ),
                  ),
                ),
              ),
          ],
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
  const _Face(
    this.name,
    this.icon, {
    required this.on,
    required this.named,
    this.marked = false,
    this.size = 22,
    this.letters = 10.5,
  });
  final String name;
  final IconData icon;
  final bool on;

  /// Whether the name is written below the icon.
  final bool named;

  /// Whether nothing around it says that it is open.
  final bool marked;
  final double size, letters;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, color = on ? c.ink : c.dim;
    final picture = BoldIcon(
      icon,
      size: size,
      color: color,
      by: on ? .032 : .014,
    );
    if (!named) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Center(child: picture),
          // On e-ink the others are not paler, and no name is there to tell.
          if (marked && on && c.eink)
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                width: 22,
                height: 2.5,
                margin: const EdgeInsets.only(bottom: 4),
                color: c.ink,
              ),
            ),
        ],
      );
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        picture,
        const SizedBox(height: 4),
        ExcludeSemantics(
          // The narrowest phones have no room for the longest name.
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                name,
                maxLines: 1,
                // The bar does not grow with the letters.
                textScaler: MediaQuery.textScalerOf(context)
                    .clamp(maxScaleFactor: 1.4),
                style: context.note.copyWith(
                  fontSize: letters,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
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
  const _Rail(this.tabs, this.tab, this.onTap, {required this.names});
  final List<HomeTab> tabs;
  final HomeTab tab;
  final ValueChanged<HomeTab> onTap;
  final bool names;
  static const width = 84.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget item(String name, IconData icon, VoidCallback onTap, bool on) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Semantics(
            selected: on,
            child: Tap(
              label: name,
              onTap: onTap,
              child: Container(
                width: double.infinity,
                height: 54,
                decoration: BoxDecoration(
                  color: on && !c.eink ? c.ink.withValues(alpha: .09) : null,
                  border: on ? c.edge : null,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: names
                    ? _Face(name, icon, on: on, named: true)
                    : Named(
                        name,
                        child: _Face(
                          name,
                          icon,
                          on: on,
                          size: 26,
                          named: false,
                        ),
                      ),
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
                  for (final t in tabs)
                    item(
                      t.label,
                      t == tab ? t.open : t.icon,
                      () => onTap(t),
                      t == tab,
                    ),
                ],
              ),
              SliverFillRemaining(
                hasScrollBody: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: item(
                      'Settings',
                      CupertinoIcons.gear,
                      () => openSettings(context),
                      false,
                    ),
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
  const _Sidebar(this.tabs, this.tab, this.top, this.onTab, this.onPage);
  final List<HomeTab> tabs;
  final HomeTab tab;

  /// The name of the page on top, if it was opened from here.
  final String? top;
  final ValueChanged<HomeTab> onTab;
  final void Function(HomeTab tab, String name, Widget page) onPage;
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
      HomeTab tab,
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
                    for (final t in tabs)
                      row(
                        t.label,
                        t == tab ? t.open : t.icon,
                        () => onTab(t),
                        t == tab && top == null,
                      ),
                    head('Podcasts'),
                    page(
                      HomeTab.podcasts,
                      'next',
                      'Up Next',
                      CupertinoIcons.text_insert,
                      const UpNextPage(),
                      count: pods.upNext.length,
                    ),
                    page(
                      HomeTab.podcasts,
                      'fresh',
                      'New Releases',
                      CupertinoIcons.sparkles,
                      const NewReleases(),
                      count: pods.fresh.length,
                    ),
                    page(
                      HomeTab.podcasts,
                      'begun',
                      'In Progress',
                      CupertinoIcons.play_circle,
                      const InProgress(),
                      count: pods.begun.length,
                    ),
                    page(
                      HomeTab.podcasts,
                      'yours',
                      'Your Episodes',
                      CupertinoIcons.tray_full,
                      const YourEpisodes(),
                    ),
                    page(
                      HomeTab.podcasts,
                      'discover',
                      'Discover',
                      CupertinoIcons.compass,
                      const DiscoverPage(),
                    ),
                    head('Books'),
                    page(
                      HomeTab.books,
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
                            HomeTab.books,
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
