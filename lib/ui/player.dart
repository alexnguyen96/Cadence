import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/settings.dart';
import '../device/device.dart';
import '../player/player.dart';
import '../player/video.dart';
import '../podcasts/models.dart' show Episode;
import 'chapters.dart';
import 'book_edit.dart';
import 'book_page.dart';
import 'book_views.dart' show download;
import 'home.dart';
import 'library_page.dart' show ShelfPage;
import 'paint.dart';
import 'player_sheets.dart';
import 'episodes.dart';
import 'flight.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

part 'player_bar.dart';

/// [from] and [speed] are of the finger that pulled it out of the bar.
Future<void> openPlayer(
  BuildContext context, {
  double from = 0,
  double speed = 0,
}) {
  final window = MediaQuery.sizeOf(
    Navigator.of(context, rootNavigator: true).context,
  );
  return showSheet<void>(
    context,
    (_) => const PlayerScreen(),
    card: CardStart(spot: MiniPlayer.spot, from: from, speed: speed),
    color: const Color(0x00000000),
    // With the chapters beside it, or a phone on its side.
    large: onDesk && (window.width >= 910 || window.height < 500)
        ? const Size(1160, 820)
        : const Size(560, 760),
  );
}

IconData skipIcon(int seconds, {required bool back}) => switch (seconds) {
  10 => back ? CupertinoIcons.gobackward_10 : CupertinoIcons.goforward_10,
  30 => back ? CupertinoIcons.gobackward_30 : CupertinoIcons.goforward_30,
  45 => back ? CupertinoIcons.gobackward_45 : CupertinoIcons.goforward_45,
  60 => back ? CupertinoIcons.gobackward_60 : CupertinoIcons.goforward_60,
  15 => back ? CupertinoIcons.gobackward_15 : CupertinoIcons.goforward_15,
  _ => back ? CupertinoIcons.gobackward : CupertinoIcons.goforward,
};

/// The button that goes back or forward by as much as the settings say.
class SkipTap extends StatelessWidget {
  const SkipTap(
    this.player, {
    super.key,
    required this.back,
    required this.color,
    this.size = 24,
    this.room = 44,
    this.onTap,
  });
  final Player player;
  final bool back;
  final Color color;
  final double size;
  final double room;

  /// Instead of only skipping.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = player.settings, seconds = back ? s.back : s.forward;
    return IconTap(
      skipIcon(seconds, back: back),
      // There is no icon with a five in it.
      number: const [10, 15, 30, 45, 60].contains(seconds) ? null : seconds,
      label: '${back ? 'Back' : 'Forward'} $seconds seconds',
      size: size,
      room: room,
      color: color,
      onTap: onTap ?? () => player.skip(back ? -seconds : seconds),
    );
  }
}

/// Play and pause.
class PlayTap extends StatelessWidget {
  const PlayTap(
    this.player, {
    super.key,
    required this.color,
    this.size = 26,
    this.room = 44,
    this.onTap,
  });
  final Player player;
  final Color color;
  final double size;
  final double room;

  /// Instead of only that.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => IconTap(
    player.playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
    label: player.playing ? 'Pause' : 'Play',
    size: size,
    room: room,
    color: color,
    onTap: onTap ?? player.toggle,
  );
}

class PlayerScreen extends StatelessWidget {
  const PlayerScreen({super.key, this.held = false});

  /// It is not a sheet yet, but on its way with a finger.
  final bool held;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), p = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([p, app.podcasts]),
      builder: (context, _) {
        final now = p.now;
        if (now == null) {
          if (held) return const SizedBox();
          // It was closed, or came to its end.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) unawaited(Navigator.of(context).maybePop());
          });
          return const SizedBox();
        }
        return PlayerPaint(
          cover: p.cover,
          builder: (context, c) => PlayerGround(
            colors: c,
            cover: p.cover,
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                Positioned.fill(
                  child: Leaves(
                    to: .4,
                    builder: (context, _) =>
                        ColoredBox(color: MiniPlayer.ground(context, c)),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: LayoutBuilder(
                    builder: (context, box) => box.maxWidth < 860
                        ? _Face(player: p, now: now, c: c)
                        : Row(
                            children: [
                              Expanded(
                                flex: 6,
                                child: _Face(
                                  player: p,
                                  now: now,
                                  c: c,
                                  beside: true,
                                ),
                              ),
                              Container(width: .5, color: c.faint),
                              Expanded(flex: 5, child: ContentsBeside(p)),
                            ],
                          ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  child: Leaves(
                    to: .25,
                    builder: (context, spot) => Container(
                      width: spot.bar.width,
                      height: spot.bar.height,
                      margin: EdgeInsets.only(left: spot.bar.left),
                      child: _MiniRow(p, now, c, rest: true),
                    ),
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

/// What is seen first. Beneath it are the chapters: they come up with the
/// finger, as Up Next once did in Music.
class _Face extends StatefulWidget {
  const _Face({
    required this.player,
    required this.now,
    required this.c,
    this.beside = false,
  });
  final Player player;
  final Playing now;
  final PlayerColors c;

  /// The chapters and the rest stand beside it already.
  final bool beside;

  @override
  State<_Face> createState() => _FaceState();
}

class _FaceState extends State<_Face> {
  SheetScroll? _scroll;
  double _tall = 0;

  /// The names, the time and the buttons, which the bar at the top takes over
  /// one after the other as they pass beneath it.
  final _page = GlobalKey();
  final _parts = [GlobalKey(), GlobalKey(), GlobalKey()];
  late final _choice = ChapterChoice(widget.player);

  /// The chapters came up, and are not only looking out.
  bool get _down => _scroll!.hasClients && _scroll!.offset > 60;

  int get _passed {
    final page = _page.currentContext?.findRenderObject();
    // Not laid out yet, as when the chapters have just come, all of them seem
    // to lie at the top.
    if (page == null || !_scroll!.hasClients || _scroll!.offset <= 0) return 0;
    final edge = _scroll!.offset + _Top.height;
    return _parts.where((part) {
      final box = part.currentContext?.findRenderObject();
      return box is RenderBox &&
          box.hasSize &&
          box
                  .localToGlobal(
                    box.size.bottomLeft(Offset.zero),
                    ancestor: page,
                  )
                  .dy <
              edge;
    }).length;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll ??= SheetScroll(context);
  }

  @override
  void dispose() {
    _scroll?.dispose();
    _choice.dispose();
    super.dispose();
  }

  void _go(double to) {
    final at = _scroll!.position;
    final end = to.clamp(0.0, at.maxScrollExtent);
    widget.player.settings.paper
        ? at.jumpTo(end)
        : unawaited(
            at.animateTo(
              end,
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
            ),
          );
  }

  /// To the chapter that plays, with a few before it.
  void _toChapters() {
    final before = widget.player.chapterIndex - 2;
    _go(_tall - _Top.height + math.max(0, before) * ChapterRow.height);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _choice,
    builder: (context, _) => LayoutBuilder(builder: _build),
  );

  Widget _build(BuildContext context, BoxConstraints box) {
    final p = widget.player, c = widget.c;
    final side = box.maxWidth > 480 ? 48.0 : 28.0;
    final more = p.chapters.length > 1;
    final lying = box.maxHeight < 440 && box.maxWidth > 520;
    if (widget.beside || !more) return _first(box, side, null);
    final app = App.of(context);
    final low = box.maxHeight < 620;
    // The top of the list looks out, and tells that there is one.
    final peek = lying ? 0.0 : (low ? 34.0 : 44.0);
    _tall = box.maxHeight - peek;
    final origin = switch (widget.now) {
      PlayingBook(:final book) => app.library.origin(book),
      _ => '',
    };
    final skipped = [
      for (var i = 0; i < p.chapters.length; i++)
        if (!p.wantsChapter(i)) i,
    ].length;
    return Stack(
      children: [
        CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(
                key: _page,
                height: _tall,
                child: _first(
                  box.copyWith(maxHeight: _tall),
                  side,
                  _toChapters,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Tap(
                onTap: _toChapters,
                child: ListenableBuilder(
                  listenable: _scroll!,
                  builder: (context, _) =>
                      ChapterHead(_choice, c, ready: _down, side: side),
                ),
              ),
            ),
            SliverFixedExtentList.builder(
              itemExtent: ChapterRow.height,
              itemCount: p.chapters.length,
              itemBuilder: (context, i) =>
                  ChapterRow(_choice, c, i, side: side),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  side,
                  18,
                  side,
                  _choice.on ? 40 + ChapterBar.height : 40,
                ),
                child: Text(
                  [
                    [
                      '${p.chapters.length} chapters',
                      if (skipped > 0) '$skipped skipped',
                      span(p.duration),
                    ].join(', '),
                    if (origin.isNotEmpty) 'From $origin',
                  ].join('\n'),
                  style: context.note.copyWith(color: c.dim),
                ),
              ),
            ),
          ],
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: ListenableBuilder(
            listenable: _scroll!,
            builder: (context, _) {
              final steps = _passed;
              return Arrives(
                child: _Shown(
                  steps > 0,
                  c,
                  child: _Top(
                    player: p,
                    now: widget.now,
                    c: c,
                    steps: steps,
                    onTap: () => _go(0),
                  ),
                ),
              );
            },
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ListenableBuilder(
            listenable: _scroll!,
            builder: (context, _) => ChapterBar(_choice, c, ready: _down),
          ),
        ),
      ],
    );
  }

  Widget _first(BoxConstraints box, double side, VoidCallback? toChapters) =>
      _First(
        player: widget.player,
        now: widget.now,
        c: widget.c,
        box: box,
        side: side,
        beside: widget.beside,
        parts: _parts,
        toChapters: toChapters,
      );
}

/// Fades in and out, and is not there while it cannot be seen.
class _Shown extends StatelessWidget {
  const _Shown(this.on, this.c, {required this.child});
  final bool on;
  final PlayerColors c;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !on,
    child: ExcludeSemantics(
      excluding: !on,
      child: AnimatedOpacity(
        opacity: on ? 1 : 0,
        duration: Duration(milliseconds: c.eink ? 0 : 180),
        child: child,
      ),
    ),
  );
}

void _bookmark(BuildContext context, Player p) {
  unawaited(p.addBookmark());
  say(context, 'Bookmark at ${clock(p.position.value)}');
}

/// The episode, and the place it is at.
List<MenuItem> _shares(BuildContext context, Player p, Episode e) {
  final pods = App.of(context).podcasts, at = p.position.value;
  final address = addressOf(pods, e), here = addressOf(pods, e, at);
  return [
    if (address != null)
      MenuItem(
        'Share Episode…',
        () => shareText(context, '${e.title}\n$address'),
        icon: CupertinoIcons.share,
      ),
    if (here != null && here != address)
      MenuItem(
        'Share from ${clock(at)}…',
        () => shareText(context, '${e.title}\n$here'),
        icon: CupertinoIcons.clock,
      ),
  ];
}

/// What plays, small above the chapters: its names first, then the time that is
/// left, and play last.
class _Top extends StatelessWidget {
  const _Top({
    required this.player,
    required this.now,
    required this.c,
    required this.steps,
    required this.onTap,
  });
  final int steps;
  final Player player;
  final Playing now;
  final PlayerColors c;
  final VoidCallback onTap;
  static const height = 64.0;

  @override
  Widget build(BuildContext context) {
    final p = player;
    return Tap(
      label: 'Back to the player',
      onTap: onTap,
      child: Container(
        height: height,
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
        decoration: BoxDecoration(
          color: c.ground,
          border: Border(bottom: BorderSide(color: c.faint, width: .5)),
        ),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 42,
              child: CoverView(
                p.cover,
                title: now.title,
                square: true,
                shadow: false,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    now.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(
                      color: c.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  AnimatedSize(
                    duration: Duration(milliseconds: c.eink ? 0 : 180),
                    curve: Curves.easeOut,
                    alignment: Alignment.topLeft,
                    child: steps < 2
                        ? const SizedBox(width: double.infinity)
                        : ValueListenableBuilder(
                            valueListenable: p.shown,
                            builder: (context, at, _) => Text(
                              '${span((p.duration - at) / p.speed)} left',
                              maxLines: 1,
                              style: context.note.copyWith(color: c.dim),
                            ),
                          ),
                  ),
                ],
              ),
            ),
            _Shown(steps > 2, c, child: PlayTap(p, color: c.ink)),
          ],
        ),
      ),
    );
  }
}

class _First extends StatelessWidget {
  const _First({
    required this.player,
    required this.now,
    required this.c,
    required this.box,
    required this.side,
    required this.beside,
    required this.parts,
    this.toChapters,
  });
  final Player player;
  final Playing now;
  final PlayerColors c;
  final BoxConstraints box;
  final double side;
  final bool beside;

  /// Names, time and buttons.
  final List<GlobalKey> parts;
  final VoidCallback? toChapters;

  @override
  Widget build(BuildContext context) {
    final low = box.maxHeight < 620;
    // A phone on its side has room beside the cover, and none beneath.
    final lying = box.maxHeight < 440 && box.maxWidth > 520;
    final p = player, scale = p.playing || p.settings.paper ? 1.0 : .88;
    final grip = Container(
      width: 36,
      height: 5,
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: c.ink.withValues(alpha: .3),
        borderRadius: BorderRadius.circular(3),
      ),
    );
    final cover = Stack(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(vertical: low ? 12 : 20),
          child: Flies(
            from: (bar) => bar.cover,
            scale: (bar, own) => bar.cover.width / own.shortestSide / scale,
            child: AnimatedScale(
              scale: scale,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              child: _Picture(player: p, child: _Art(p, now, c)),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: low ? 20 : 34,
          child: Arrives(
            child: SkippedPill(player: p, c: c),
          ),
        ),
      ],
    );
    final controls = [
      KeyedSubtree(
        key: parts[0],
        child: _Title(player: p, now: now, c: c),
      ),
      SizedBox(height: low ? 0 : 4),
      KeyedSubtree(
        key: parts[1],
        child: _Scrubber(player: p, c: c, onChapter: toChapters),
      ),
      SizedBox(height: low ? 2 : 10),
      KeyedSubtree(
        key: parts[2],
        child: _Buttons(player: p, c: c),
      ),
      SizedBox(height: low ? 2 : 12),
      if (!lying) _Volume(player: p, c: c),
      SizedBox(height: low ? 0 : 4),
      _Tools(player: p, c: c, list: !beside),
      SizedBox(height: low ? 4 : 10),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: side),
      child: Column(
        children: [
          if (!beside) Arrives(child: grip),
          if (lying)
            Expanded(
              child: Row(
                children: [
                  Expanded(flex: 2, child: cover),
                  const SizedBox(width: 28),
                  Expanded(
                    flex: 3,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: controls,
                    ),
                  ),
                ],
              ),
            )
          else ...[
            Expanded(child: cover),
            ...controls,
          ],
        ],
      ),
    );
  }
}

/// The cover, whose corners stay as round as they are in the bar while it grows
/// out of there.
class _Art extends StatelessWidget {
  const _Art(this.player, this.now, this.c);
  final Player player;
  final Playing now;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final flight = CardFlight.of(context);
    if (flight == null) return _cover(1, 1);
    return LayoutBuilder(
      builder: (context, box) => AnimatedBuilder(
        animation: flight.at,
        builder: (context, _) {
          final t = flight.part(0, 1), from = flight.spot()?.cover.width;
          final small = (from ?? 1) / math.max(1, box.biggest.shortestSide);
          return _cover(t, from == null ? 1 : small + (1 - small) * t);
        },
      ),
    );
  }

  Widget _cover(double t, double scale) => CoverView(
    player.cover,
    title: now.title,
    author: now.author,
    square: true,
    radius: (7 + t) / scale,
    // It may have the colour of what it lies on.
    line: c.ink.withValues(alpha: c.eink ? 1 : .22 * t),
    before: MiniPlayer.cover,
    // A little darker than the cover, or a white one had none.
    glow: switch (c.cover) {
      final color? => Color.lerp(color, const Color(0xff000000), .15),
      _ => null,
    },
  );
}

/// The video of an episode that has one, in place of the cover.
class _Picture extends StatelessWidget {
  const _Picture({required this.player, required this.child});
  final Player player;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final engine = player.engine;
    if (engine is! SwitchingEngine) return child;
    return ValueListenableBuilder(
      valueListenable: engine.video.picture,
      builder: (context, video, _) => video == null
          ? child
          : Center(
              child: Tap(
                label: 'Fill the screen',
                onTap: () => _fillScreen(context, player, video),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: AspectRatio(
                    aspectRatio: video.value.aspectRatio,
                    child: VideoPlayer(video),
                  ),
                ),
              ),
            ),
    );
  }
}

Future<void> _fillScreen(
  BuildContext context,
  Player player,
  VideoPlayerController video,
) => Navigator.of(context, rootNavigator: true).push(
  PageRouteBuilder<void>(
    transitionDuration: player.settings.paper
        ? Duration.zero
        : const Duration(milliseconds: 250),
    transitionsBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (context, _, _) => _FullVideo(player, video),
  ),
);

/// The video alone on black. A tap shows the controls, and hides them again.
class _FullVideo extends StatefulWidget {
  const _FullVideo(this.player, this.video);
  final Player player;
  final VideoPlayerController video;
  @override
  State<_FullVideo> createState() => _FullVideoState();
}

class _FullVideoState extends State<_FullVideo> {
  static const _c = PlayerColors.night;
  bool _controls = true;

  @override
  void initState() {
    super.initState();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive));
  }

  @override
  void dispose() {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    return ColoredBox(
      color: _c.ground,
      child: ListenableBuilder(
        listenable: p,
        builder: (context, _) => Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _controls = !_controls),
              child: Center(
                child: AspectRatio(
                  aspectRatio: widget.video.value.aspectRatio,
                  child: VideoPlayer(widget.video),
                ),
              ),
            ),
            if (_controls)
              SafeArea(
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.topLeft,
                      child: IconTap(
                        CupertinoIcons.xmark,
                        label: 'Close',
                        color: _c.ink,
                        onTap: () => Navigator.pop(context),
                      ),
                    ),
                    const Spacer(),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          children: [
                            _Buttons(player: p, c: _c),
                            _Scrubber(player: p, c: _c),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.player, required this.now, required this.c});
  final Player player;
  final Playing now;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    // As large as the title, and lighter, as in Music.
    final style = context.strong.copyWith(
      fontSize: 20,
      height: 1.2,
      letterSpacing: -.3,
      color: c.ink,
    );
    final about = now.author;
    // The one in the bar, as large as this is.
    final small = _MiniLines.title(context, c), by = 20 / small.fontSize!;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flies(
                from: (bar) => bar.title,
                scale: (_, _) => 1 / by,
                anchor: Alignment.topLeft,
                // Out of the way of the cover.
                curve: Curves.decelerate,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Arrives(
                      from: 0,
                      to: .35,
                      child: Tap(
                        onTap: () => _leaveFor(context, switch (now) {
                          PlayingBook(:final book) => BookPage(book),
                          PlayingEpisode(:final episode) => EpisodePage(
                            episode,
                          ),
                        }),
                        child: Text(
                          now.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      child: Leaves(
                        to: .35,
                        builder: (context, bar) => SizedBox(
                          width: bar.title.width * by,
                          child: Text(
                            now.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: small.copyWith(fontSize: 20),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (about.isNotEmpty)
                Builder(
                  builder: (context) => Tap(
                    onTap: () => _toAuthor(context),
                    child: Text(
                      about,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.copyWith(
                        fontWeight: FontWeight.w400,
                        color: c.dim,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        MoreButton(color: c.ink, round: true, items: () => _more(context)),
      ],
    );
  }

  static void _leaveFor(BuildContext context, Widget page) {
    Navigator.pop(context);
    Home.open(page);
  }

  /// To the podcast, or the books of the author. Only where a book has several
  /// is there a choice.
  void _toAuthor(BuildContext context) {
    switch (now) {
      case PlayingEpisode(:final show):
        if (show != null) _leaveFor(context, ShowScreen(show));
      case PlayingBook(:final book):
        void go(String name) =>
            _leaveFor(context, ShelfPage.of1(Facet.authors, name));
        final all = book.authors;
        all.length < 2
            ? go(all.firstOrNull ?? book.author)
            : unawaited(
                showMenuAt(context, [
                  for (final a in all) MenuItem(a, () => go(a)),
                ]),
              );
    }
  }

  List<MenuItem> _more(BuildContext context) {
    final app = App.of(context), p = player;
    final look = MenuItem(
      'Player Colour…',
      () => showSheet<void>(context, (_) => const LookSheet(), height: .5),
      icon: CupertinoIcons.circle_lefthalf_fill,
      apart: true,
    );
    final close = MenuItem('Stop Playing', p.close, icon: CupertinoIcons.xmark);
    switch (now) {
      case PlayingBook(:final book):
        return [
          if (book.account != Account.device.id)
            _download(
              app,
              'audio:${book.id}',
              fetch: () => download(context, book, audio: true),
              remove: () => app.library.removeDownloads(book),
            ),
          MenuItem(
            'Mark as Finished',
            p.markPlayed,
            icon: CupertinoIcons.checkmark_circle,
            apart: true,
          ),
          MenuItem(
            'Status…',
            () => showPages(context, StatusSheet(book)),
            icon: CupertinoIcons.flag,
          ),
          if (app.library.desk(book)?.known.edit ?? false) ...[
            MenuItem(
              'Edit Details…',
              () => showPages(context, EditSheet(book)),
              icon: CupertinoIcons.pencil,
              apart: true,
            ),
            MenuItem(
              'Edit Chapters…',
              () => showPages(context, ChapterSheet(book)),
              icon: CupertinoIcons.list_number,
            ),
          ],
          MenuItem(
            'Reset Progress…',
            () => resetProgress(context, book),
            icon: CupertinoIcons.gobackward,
          ),
          look,
          close,
        ];
      case PlayingEpisode(:final episode):
        return [
          ..._shares(context, p, episode),
          _download(
            app,
            'episode:${episode.id}',
            label: app.podcasts.downloadLabel,
            fetch: () => fetchEpisode(context, episode),
            remove: () => app.podcasts.removeDownload(episode),
          ),
          MenuItem(
            'Mark as Played',
            p.markPlayed,
            icon: CupertinoIcons.checkmark_circle,
            apart: true,
          ),
          MenuItem(
            'Archive',
            () => archive(context, [episode], true),
            icon: CupertinoIcons.archivebox,
          ),
          if (app.podcasts.report(episode.id) != null ||
              app.podcasts.streamed.containsKey(episode.id))
            MenuItem(
              'Ads and Sponsors…',
              () => showSheet<void>(context, (_) => AdSheet(episode)),
              icon: CupertinoIcons.scissors,
            ),
          look,
          close,
        ];
    }
  }
}

/// Fetches what plays, stops that, or removes it again.
MenuItem _download(
  Services app,
  String key, {
  String label = 'Download',
  required VoidCallback fetch,
  required VoidCallback remove,
}) => switch (app.downloads.progress(key)) {
  final at? => MenuItem(
    'Stop the Download',
    () => app.downloads.stop(key),
    child: FetchRing(at, busy: at == 1, size: 20),
  ),
  _ when app.downloads.has(key) => MenuItem(
    'Remove Download',
    remove,
    icon: CupertinoIcons.trash,
  ),
  _ => MenuItem(label, fetch, icon: CupertinoIcons.cloud_download),
};

class _Scrubber extends StatefulWidget {
  const _Scrubber({required this.player, required this.c, this.onChapter});
  final Player player;
  final PlayerColors c;

  /// The chapter's name was pressed.
  final VoidCallback? onChapter;
  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  double? _held;

  @override
  Widget build(BuildContext context) {
    final p = widget.player, c = widget.c;
    final (from, to) = p.stretch;
    final length = math.max(.001, to - from);
    final note = context.note.copyWith(
      color: c.dim,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return ValueListenableBuilder(
      valueListenable: p.shown,
      builder: (context, position, _) {
        final at = _held ?? ((position - from) / length).clamp(0.0, 1.0);
        final seconds = at * length;
        final all = p.duration;
        final left =
            (all - (_held == null ? position : from + seconds)) / p.speed;
        final chapter = p.chapter;
        final inChapter = chapter != null && !p.settings.whole;
        return Column(
          children: [
            _Line(player: p, c: c, chapter: chapter, onTap: widget.onChapter),
            Bar(
              value: at,
              ink: c.ink,
              thickness: 4,
              label: 'Place',
              shades: p.shadesIn(from, to),
              onChanged: (v) => setState(() => _held = v),
              onEnd: (v) {
                unawaited(p.seek(from + v * length));
                setState(() => _held = null);
              },
            ),
            Row(
              children: [
                SizedBox(width: 66, child: Text(clock(seconds), style: note)),
                Expanded(
                  child: Text(
                    inChapter && all > 0 ? '${span(left)} left' : '',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: note,
                  ),
                ),
                SizedBox(
                  width: 66,
                  child: Text(
                    '-${clock(length - seconds)}',
                    textAlign: TextAlign.right,
                    style: note,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// `Downloading, 40%` or `Removing ads`, while that is done with what plays.
String? _doing(BuildContext context, Player p) => switch (p.now) {
  PlayingEpisode(:final episode)
      when App.of(context).podcasts.isComing(episode.id) =>
    fetching(App.of(context), episode),
  _ => null,
};

/// The chapter over the bar, or what is being done with the episode. It has its room
/// also while there is nothing to say, so that the cover does not jump.
class _Line extends StatelessWidget {
  const _Line({
    required this.player,
    required this.c,
    required this.chapter,
    this.onTap,
  });
  final Player player;
  final PlayerColors c;
  final Chapter? chapter;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: App.of(context).downloads,
    builder: (context, _) {
      final p = player, name = chapter?.title ?? '';
      final doing = _doing(context, p), news = doing ?? p.problem ?? '';
      final text = news.isEmpty ? name : news;
      return ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: MediaQuery.textScalerOf(context).scale(26),
          minWidth: double.infinity,
        ),
        child: text.isEmpty
            ? null
            : Tap(
                onTap: news.isEmpty ? onTap : null,
                child: Text(
                  text,
                  maxLines: doing != null || p.problem == null ? 1 : 3,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: context.small.copyWith(
                    color: news.isEmpty ? c.ink : c.dim,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
      );
    },
  );
}

class _Buttons extends StatelessWidget {
  const _Buttons({required this.player, required this.c, this.small = false});
  final Player player;
  final PlayerColors c;

  /// For the bar at the bottom of a window.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final p = player, s = p.settings;
    final (chapter, skip, play) = small
        ? ((15.0, 36.0), (23.0, 42.0), (28.0, 44.0))
        : ((22.0, 52.0), (36.0, 68.0), (56.0, 76.0));
    void press(Future<void> Function() what) {
      unawaited(HapticFeedback.lightImpact());
      unawaited(what());
    }

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (p.chapters.length > 1)
            IconTap(
              CupertinoIcons.backward_end_fill,
              label: 'Chapter before',
              size: chapter.$1,
              room: chapter.$2,
              color: c.ink,
              onTap: () => press(p.previousChapter),
            ),
          SkipTap(
            p,
            back: true,
            size: skip.$1,
            room: skip.$2,
            color: c.ink,
            onTap: () => press(() => p.skip(-s.back)),
          ),
          SizedBox(
            width: small ? 56 : 96,
            height: play.$2,
            child: PlayTap(
              p,
              size: play.$1,
              room: play.$2,
              color: c.ink,
              onTap: () => press(p.toggle),
            ),
          ),
          SkipTap(
            p,
            back: false,
            size: skip.$1,
            room: skip.$2,
            color: c.ink,
            onTap: () => press(() => p.skip(s.forward)),
          ),
          if (p.chapters.length > 1)
            IconTap(
              CupertinoIcons.forward_end_fill,
              label: 'Next chapter',
              size: chapter.$1,
              room: chapter.$2,
              color: c.ink,
              onTap: () => press(p.nextChapter),
            ),
        ],
      ),
    );
  }
}

class _Volume extends StatefulWidget {
  const _Volume({required this.player, required this.c});
  final Player player;
  final PlayerColors c;
  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  Device? _device;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_device == null) (_device = App.of(context).device).showsVolume(true);
  }

  @override
  void dispose() {
    _device?.showsVolume(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c, device = _device!, own = widget.player.settings;
    Widget bar(double volume) => Bar(
      value: volume,
      ink: c.dim,
      thickness: 4,
      label: 'Volume',
      onChanged: (v) =>
          device.volume != null ? device.setVolume(v) : own.volume = v,
    );
    return Row(
      children: [
        Icon(CupertinoIcons.speaker_fill, size: 15, color: c.dim),
        const SizedBox(width: 8),
        Expanded(
          child: device.volume == null
              ? bar(own.volume)
              : ValueListenableBuilder(
                  valueListenable: device.volume!,
                  builder: (context, volume, _) => bar(volume),
                ),
        ),
        const SizedBox(width: 8),
        Icon(CupertinoIcons.speaker_3_fill, size: 17, color: c.dim),
      ],
    );
  }
}

class _Tools extends StatelessWidget {
  const _Tools({required this.player, required this.c, this.list = true});
  final Player player;
  final PlayerColors c;

  /// Offers the chapters and the rest.
  final bool list;

  @override
  Widget build(BuildContext context) {
    final p = player;
    Widget tool(Widget child) => Expanded(child: Center(child: child));
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          tool(_SpeedTap(player: p, c: c)),
          tool(_SleepTap(player: p, c: c)),
          tool(switch (p.now) {
            PlayingEpisode(:final episode) => _StarTap(episode, c),
            _ => IconTap(
              CupertinoIcons.bookmark,
              bold: true,
              label: 'Add Bookmark',
              size: 22,
              color: c.ink,
              onTap: () => _bookmark(context, p),
            ),
          }),
          if (list)
            tool(
              IconTap(
                CupertinoIcons.list_bullet,
                bold: true,
                label: p.isPodcast
                    ? 'Up next, notes and transcript'
                    : 'Bookmarks',
                color: c.ink,
                onTap: () => openContents(context, p, chapters: false),
              ),
            ),
        ],
      ),
    );
  }
}

class _StarTap extends StatelessWidget {
  const _StarTap(this.episode, this.c);
  final Episode episode;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    final on = pods.state(episode.id).starred;
    return IconTap(
      on ? CupertinoIcons.star_fill : CupertinoIcons.star,
      bold: !on,
      label: on ? 'Remove Star' : 'Star',
      color: c.ink,
      onTap: () => pods.star(episode, !on),
    );
  }
}

class _SleepTap extends StatelessWidget {
  const _SleepTap({required this.player, required this.c});
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final p = player;
    return Builder(
      builder: (context) => Named(
        'Sleep timer',
        child: Tap(
          label: 'Sleep timer',
          minSize: 44,
          onTap: () => openSleep(context, p),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BoldIcon(
                p.sleep == null
                    ? CupertinoIcons.moon
                    : CupertinoIcons.moon_fill,
                size: 22,
                color: c.ink,
              ),
              if (p.sleep != null)
                Padding(
                  padding: const EdgeInsets.only(left: 5),
                  child: ValueListenableBuilder(
                    valueListenable: p.shown,
                    builder: (context, _, _) => Text(
                      p.sleepLeft != null
                          ? clock(p.sleepLeft!.inSeconds.toDouble())
                          : p.sleepIn > 1
                          ? '${p.sleepIn}'
                          : 'End',
                      style: context.note.copyWith(
                        color: c.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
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

class _SpeedTap extends StatelessWidget {
  const _SpeedTap({required this.player, required this.c});
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) => Named(
      'Speed',
      child: Tap(
        label: 'Speed',
        minSize: 44,
        onTap: () => showMenuAt(context, _speeds(context)),
        child: Text(
          speedLabel(player.speed),
          style: context.strong.copyWith(
            color: c.ink,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );

  List<MenuItem> _speeds(BuildContext context) {
    final p = player;
    return [
      for (final v in const [.75, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0])
        MenuItem(
          speedLabel(v),
          () => p.setSpeed(v),
          checked: (p.speed - v).abs() < .01,
        ),
      MenuItem('Other…', () async {
        final t = await ask(
          context,
          'Speed',
          text: p.speed.toString(),
          hint: '1.35',
          action: 'Set',
        );
        final v = double.tryParse((t ?? '').replaceAll(',', '.'));
        if (v != null) p.setSpeed(v.clamp(.5, 5));
      }),
      p.isPodcast
          ? MenuItem(
              'Trim Silence and More…',
              () => openEffects(context, p),
              icon: CupertinoIcons.waveform,
              apart: true,
            )
          : MenuItem(
              'Use ${speedLabel(p.speed)} for All Books',
              () => p.settings.setUsualSpeed(p.speed, podcast: false),
              apart: true,
            ),
    ];
  }
}

/// Says for a moment what was passed over, and takes it back. Or offers to pass
/// over what plays now, where the settings say to ask.
class SkippedPill extends StatelessWidget {
  const SkippedPill({super.key, required this.player, required this.c});
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([player.skipped, player.offered]),
    builder: (context, _) {
      final done = player.skipped.value, now = player.offered.value;
      final s = now ?? done;
      return IgnorePointer(
        ignoring: s == null,
        child: AnimatedOpacity(
          opacity: s == null ? 0 : 1,
          duration: Duration(milliseconds: c.eink ? 0 : 200),
          child: Center(
            child: s == null
                ? const SizedBox(height: 36)
                : Tap(
                    onTap: now == null ? player.hearSkipped : player.passOver,
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: c.ink,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${now == null ? 'Skipped ${s.piece.a}' : s.piece.one}'
                            ', ${clock(s.length)}',
                            style: context.note.copyWith(
                              color: quiet(c.ground, c.ink),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            now == null ? 'Hear it' : 'Skip',
                            style: context.note.copyWith(
                              color: c.ground,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      );
    },
  );
}

/// What plays, on a small card that floats low over the tabs. On paper it is a
/// plain strip on top of them.
///
/// The player grows out of it, and follows the finger from the start.
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({super.key, this.wide = false});
  final bool wide;
  static const height = 56.0, _gap = 8.0, _low = 4.0;

  /// With the air beneath it.
  static const floating = height + _gap;

  /// The same where it lies over the tabs.
  static double over(BuildContext context) =>
      height + (context.isEink ? 0 : _low);

  /// How wide the cover in it is.
  static const cover = 40.0;

  static final bar = GlobalKey(), _cover = GlobalKey(), _title = GlobalKey();

  /// Where it lies, and what is in it. Null while there is none over the tabs.
  static BarSpot? spot() {
    final all = [bar, _cover, _title].map(StepsBack.placeOf).nonNulls.toList();
    return all.length < 3 ? null : BarSpot(all[0], all[1], all[2]);
  }

  /// In the app's own colours it is a card, not a hole in the page.
  static Color ground(BuildContext context, PlayerColors c) =>
      App.of(context).settings.look == PlayerLook.match && !c.eink
      ? context.colors.card
      : c.ground;

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _up = AnimationController(vsync: this)
    ..addListener(() {
      if (_card != null) StepsBack.at.value = _up.value;
    });
  OverlayEntry? _card;
  bool _held = false;
  double _travel = 1;

  @override
  void dispose() {
    if (_card != null) scheduleMicrotask(() => StepsBack.at.value = 0);
    _letGo();
    _up.dispose();
    super.dispose();
  }

  void _letGo() {
    _card?.remove();
    _card?.dispose();
    _card = null;
  }

  void _begin(DragStartDetails _) {
    if (widget.wide || context.isWide || App.of(context).settings.paper) return;
    _held = true;
    // Caught on its way back.
    if (_card != null) return _up.stop();
    final navigator = Navigator.of(context, rootNavigator: true);
    final media = MediaQuery.of(navigator.context);
    final theme = CupertinoTheme.of(context);
    const start = CardStart(spot: MiniPlayer.spot);
    _travel = start.travel(media);
    _up.value = 0;
    final card = _card = OverlayEntry(
      builder: (_) => CupertinoTheme(
        data: theme,
        child: HeldCard(
          _up,
          start,
          child: const ExcludeSemantics(child: PlayerScreen(held: true)),
        ),
      ),
    );
    navigator.overlay!.insert(card);
  }

  void _move(DragUpdateDetails d) {
    if (_held) _up.value -= d.delta.dy / _travel;
  }

  /// [v] is how fast the finger went down as it let go.
  void _end(double v) {
    if (!_held) {
      if (v < -200) unawaited(openPlayer(context));
      return;
    }
    _held = false;
    final speed = -v / _travel;
    if (v < -400 || v < 100 && _up.value > .3) {
      unawaited(openPlayer(context, from: _up.value, speed: speed));
      // The sheet is there from the next frame on, in the same place.
      WidgetsBinding.instance.addPostFrameCallback((_) => _letGo());
      return;
    }
    _up.animateBackWith(sheetSpring(_up.value, 0, speed)).whenCompleteOrCancel(
      () {
        if (mounted && !_held) _letGo();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = widget.wide;
    final p = App.of(context).player;
    return ListenableBuilder(
      listenable: Listenable.merge([p, p.settings]),
      builder: (context, _) {
        final now = p.now;
        if (now == null) return const SizedBox();
        return PlayerPaint(
          cover: p.cover,
          builder: (context, c) => Padding(
            padding: wide
                ? const EdgeInsets.fromLTRB(16, 0, 16, MiniPlayer._gap)
                : c.eink
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(8, 0, 8, MiniPlayer._low),
            child: GestureDetector(
              onVerticalDragStart: _begin,
              onVerticalDragUpdate: _move,
              onVerticalDragEnd: (d) => _end(d.primaryVelocity ?? 0),
              onVerticalDragCancel: () {
                if (_held) _end(0);
              },
              child: ValueListenableBuilder(
                valueListenable: StepsBack.at,
                // The player that grows out of it takes its place.
                builder: (context, at, child) =>
                    Opacity(opacity: at > 0 && !wide ? 0 : 1, child: child),
                child: Presses(
                  // The page beneath must not shine through it.
                  child: Tap(
                    label: 'Open the player',
                    fades: false,
                    onTap: () => openPlayer(context),
                    child: _bar(context, now, c),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _bar(BuildContext context, Playing now, PlayerColors c) {
    final wide = widget.wide, p = App.of(context).player;
    final flat = c.eink && !wide, app = context.colors;
    return Container(
      key: MiniPlayer.bar,
      height: MiniPlayer.height,
      decoration: BoxDecoration(
        color: MiniPlayer.ground(context, c),
        borderRadius: flat ? null : BorderRadius.circular(BarSpot.radius),
        border: flat
            ? Border(top: BorderSide(color: c.ink))
            : c.eink
            ? Border.all(color: c.ink)
            // Nobody sees a shadow at night.
            : app.dark
            ? Border.all(color: app.hair, width: .5)
            : null,
        boxShadow: c.eink ? null : FlightShadow.shadows,
      ),
      child: _MiniRow(p, now, c, wide: wide, flat: flat),
    );
  }
}

/// What is in the small player. The [rest] of it fades away on the big one as
/// that comes up: all but the cover and the title, which go to their places.
class _MiniRow extends StatelessWidget {
  const _MiniRow(
    this.player,
    this.now,
    this.c, {
    this.wide = false,
    this.flat = false,
    this.rest = false,
  });
  final Player player;
  final Playing now;
  final PlayerColors c;
  final bool wide;
  final bool flat;
  final bool rest;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(flat ? 16 : 8, 0, 4, 0),
    child: Row(
      children: [
        SizedBox.square(
          key: rest ? null : MiniPlayer._cover,
          dimension: MiniPlayer.cover,
          child: rest
              ? null
              : CoverView(
                  player.cover,
                  title: now.title,
                  square: true,
                  shadow: false,
                  radius: 7,
                ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _MiniLines(player: player, now: now, c: c, rest: rest),
        ),
        if (wide) SkipTap(player, back: true, color: c.ink),
        PlayTap(player, size: 25, color: c.ink),
        SkipTap(player, back: false, color: c.ink),
      ],
    ),
  );
}

/// What stands beneath the title where there is room for one line: the podcast
/// of an episode, and the chapter of a book.
String _beneath(Player p, Playing now) => switch (now) {
  PlayingEpisode() => now.author,
  PlayingBook() => p.chapter?.title ?? now.author,
};

/// The title, and beneath it where it is from. What wants to be told takes that
/// line for as long as it matters.
class _MiniLines extends StatelessWidget {
  const _MiniLines({
    required this.player,
    required this.now,
    required this.c,
    required this.rest,
  });
  final Player player;
  final Playing now;
  final PlayerColors c;
  final bool rest;

  static TextStyle title(BuildContext context, PlayerColors c) =>
      context.small.copyWith(color: c.ink, fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      player.skipped,
      player.offered,
      App.of(context).downloads,
    ]),
    builder: (context, _) {
      final done = player.skipped.value, offer = player.offered.value;
      final wrong = player.loading || player.problem != null
          ? _doing(context, player) ?? player.problem
          : null;
      final (news, act) = wrong != null
          ? (wrong, null)
          : offer != null
          ? ('Skip ${offer.piece.a}, ${clock(offer.length)}', player.passOver)
          : done != null
          ? (
              'Skipped ${done.piece.a}, ${clock(done.length)}. Hear it',
              player.hearSkipped,
            )
          : (null, null);
      final line = news ?? _beneath(player, now);
      final text = line.isEmpty
          ? null
          : Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.note.copyWith(
                color: act == null ? c.dim : c.ink,
                fontWeight: act == null ? null : FontWeight.w600,
              ),
            );
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            key: rest ? null : MiniPlayer._title,
            width: double.infinity,
            child: Text(
              rest ? '' : now.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: title(context, c),
            ),
          ),
          if (text != null) act == null ? text : Tap(onTap: act, child: text),
        ],
      );
    },
  );
}

/// How the player is painted, each shown as it will be.
class LookSheet extends StatelessWidget {
  const LookSheet({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    children: [
      SheetBar('Player Colour'),
      Expanded(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 32),
          child: LookChoice(),
        ),
      ),
    ],
  );
}

class LookChoice extends StatelessWidget {
  const LookChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), s = app.settings;
    return ListenableBuilder(
      listenable: Listenable.merge([s, app.player]),
      builder: (context, _) {
        final books = app.library.current;
        final cover =
            app.player.cover ??
            (books.isEmpty ? null : app.library.cover(books.first));
        return Column(
          children: [
            for (final look in PlayerLook.values)
              Tap(
                onTap: () => s.look = look,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      PlayerPaint(
                        cover: cover,
                        look: look,
                        builder: (context, c) => _Sample(c, cover == null),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(look.label, style: context.label),
                            Text(look.about, style: context.note),
                          ],
                        ),
                      ),
                      if (s.look == look)
                        Icon(
                          CupertinoIcons.checkmark,
                          size: 19,
                          color: context.colors.ink,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A player the size of a stamp.
class _Sample extends StatelessWidget {
  const _Sample(this.c, this.bare);
  final PlayerColors c;
  final bool bare;

  @override
  Widget build(BuildContext context) => Container(
    width: 74,
    height: 50,
    padding: const EdgeInsets.symmetric(horizontal: 9),
    decoration: BoxDecoration(
      color: c.ground,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: context.colors.hair),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(CupertinoIcons.play_fill, size: 17, color: c.ink),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(flex: 2, child: Container(height: 2.5, color: c.ink)),
            Expanded(flex: 3, child: Container(height: 2.5, color: c.faint)),
          ],
        ),
      ],
    ),
  );
}

/// How long an item runs, for lists.
String lengthOf(Book b) => b.duration > 0 ? span(b.duration) : '';
