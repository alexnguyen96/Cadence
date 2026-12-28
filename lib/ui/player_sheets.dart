import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/text.dart';
import '../player/player.dart';
import '../podcasts/ads/sponsor.dart' show Cue;
import '../podcasts/choices.dart';
import '../podcasts/models.dart';
import '../podcasts/podcasts.dart';
import 'chapters.dart';
import 'episode_lists.dart' show lineMenu;
import 'episodes.dart';
import 'paint.dart';
import 'podcast_pages.dart';
import 'show_settings.dart' show effectRows;
import 'theme.dart';
import 'widgets.dart';

/// A sheet in the player's own two colours. Menus and fields inside take after
/// the player, not after the app.
Future<void> showPlayerSheet(
  BuildContext context,
  Player p,
  Widget Function(BuildContext, PlayerColors) builder, {
  double height = .8,
}) => showSheet<void>(
  context,
  (_) => _InPlayer(p, builder),
  height: height,
  color: const Color(0x00000000),
);

class _InPlayer extends StatelessWidget {
  const _InPlayer(this.player, this.builder, {this.ground = true});
  final Player player;
  final Widget Function(BuildContext, PlayerColors) builder;
  final bool ground;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([player, app.library, app.podcasts]),
      builder: (context, _) => PlayerPaint(
        cover: player.cover,
        builder: (context, c) => CupertinoTheme(
          data: themeOf(
            c.dark ? Brightness.dark : Brightness.light,
            eink: c.eink,
          ),
          child: ColoredBox(
            color: ground ? c.ground : const Color(0x00000000),
            child: Builder(builder: (context) => builder(context, c)),
          ),
        ),
      ),
    );
  }
}

/// What plays next, the notes and what is said, or a book's bookmarks. The
/// [chapters] only where they do not lie beneath the player.
Future<void> openContents(
  BuildContext context,
  Player p, {
  String? tab,
  bool chapters = true,
}) {
  final shown = ValueNotifier(tab);
  return showPlayerSheet(
    context,
    p,
    (context, c) => ValueListenableBuilder(
      valueListenable: shown,
      builder: (context, _, _) => _Contents(p, c, shown, chapters: chapters),
    ),
  );
}

/// The same, standing beside the player in a wide window.
class ContentsBeside extends StatefulWidget {
  const ContentsBeside(this.player, {super.key});
  final Player player;
  @override
  State<ContentsBeside> createState() => _ContentsBesideState();
}

class _ContentsBesideState extends State<ContentsBeside> {
  final _shown = ValueNotifier<String?>(null);

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _InPlayer(
    widget.player,
    (context, c) => ValueListenableBuilder(
      valueListenable: _shown,
      builder: (context, _, _) =>
          _Contents(widget.player, c, _shown, closes: false),
    ),
    ground: false,
  );
}

class _Contents extends StatelessWidget {
  const _Contents(
    this.player,
    this.c,
    this.shown, {
    this.closes = true,
    this.chapters = true,
  });
  final Player player;
  final PlayerColors c;
  final ValueNotifier<String?> shown;

  /// It lies on a sheet of its own.
  final bool closes;
  final bool chapters;

  @override
  Widget build(BuildContext context) {
    final p = player;
    final tabs = p.isPodcast
        ? {
            'next': 'Up Next',
            if (chapters && p.chapters.isNotEmpty) 'chapters': 'Chapters',
            'notes': 'Notes',
            if (p.cues.isNotEmpty) 'words': 'Transcript',
          }
        : {
            if (chapters) 'chapters': 'Chapters',
            'marks': 'Bookmarks',
            'before': 'History',
          };
    final tab = tabs.containsKey(shown.value) ? shown.value! : tabs.keys.first;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 14, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(left: 20),
                  child: Row(
                    children: [
                      for (final MapEntry(key: k, value: text) in tabs.entries)
                        Semantics(
                          selected: k == tab,
                          child: Tap(
                            padding: const EdgeInsets.only(right: 18),
                            minSize: 40,
                            onTap: () => shown.value = k,
                            child: Text(
                              text,
                              style: context.strong.copyWith(
                                color: k == tab
                                    ? c.ink
                                    : c.ink.withValues(alpha: .4),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              IconTap(
                closes ? CupertinoIcons.xmark : CupertinoIcons.chevron_down,
                label: 'Close',
                size: 19,
                color: c.ink,
                onTap: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        Container(height: .5, color: c.faint),
        Expanded(
          child: switch (tab) {
            'chapters' => ChapterList(p, c),
            'marks' => _Marks(p, c),
            'before' => _Before(p, c),
            'words' => TranscriptView(p, c),
            'notes' => _Notes(p, c),
            _ => _UpNext(p, c),
          },
        ),
      ],
    );
  }
}

/// Puts a bookmark where the player is, and lets the user name it.
Future<void> markHere(BuildContext context, Player p) async {
  final at = p.position.value;
  final text = await ask(
    context,
    'Bookmark at ${clock(at)}',
    text: p.chapter?.title ?? '',
    hint: 'Name',
  );
  if (text == null) return;
  await p.addBookmark(title: text.isEmpty ? null : text, at: at);
}

/// Speed, silence and volume, for every show or only for this one.
Future<void> openEffects(BuildContext context, Player p) =>
    showPlayerSheet(context, p, (context, c) => _Effects(p, c), height: .56);

class _Effects extends StatelessWidget {
  const _Effects(this.player, this.c);
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final p = player, now = p.now;
    if (now is! PlayingEpisode) return const SizedBox();
    final pods = App.of(context).podcasts, show = now.episode.show;
    final fx = pods.effects(show), own = pods.prefs(show).ownEffects;
    return Column(
      children: [
        const SheetBar('Playback'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(top: 6, bottom: 30),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                child: Choice<bool>(
                  value: own,
                  options: const {false: 'All Podcasts', true: 'This Show'},
                  onChanged: (v) {
                    if (v) {
                      // It begins with what is heard now.
                      pods
                        ..choose(show, Pref.speed, fx.speed)
                        ..choose(show, Pref.trim, fx.trim.index)
                        ..choose(show, Pref.boost, fx.boost);
                    }
                    pods.choose(show, Pref.ownEffects, v);
                  },
                ),
              ),
              Group(
                footer: p.canShape || fx.trim == Trim.off && !fx.boost
                    ? null
                    : 'Silence and volume need the episode downloaded, as an '
                          'MP3.',
                children: effectRows(
                  speed: fx.speed,
                  trim: fx.trim,
                  boost: fx.boost,
                  onSpeed: p.setSpeed,
                  onTrim: (v) => p.setEffects(trim: v),
                  onBoost: (v) => p.setEffects(boost: v),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// When to stop, as Pocket Casts asks for it: some times, and the end of so many
/// episodes or chapters.
Future<void> openSleep(BuildContext context, Player p) =>
    showPlayerSheet(context, p, (context, c) => _Sleep(p, c), height: .62);

class _Sleep extends StatefulWidget {
  const _Sleep(this.player, this.c);
  final Player player;
  final PlayerColors c;
  @override
  State<_Sleep> createState() => _SleepState();
}

class _SleepState extends State<_Sleep> {
  static const _most = 20, _fixed = [5, 15, 30, 60];

  /// The wheel is up, and stands at this.
  Duration? _wheel;
  late int _episodes = _now(widget.player.sleep?.episodes);
  late int _chapters = _now(widget.player.sleep?.chapters);

  /// As many as are left of those that were asked for.
  int _now(int? n) => (n ?? 0) > 0 ? math.max(1, widget.player.sleepIn) : 1;

  @override
  Widget build(BuildContext context) {
    final p = widget.player, on = p.sleep;
    final left = p.chapters.length - math.max<int>(0, p.chapterIndex);
    void start(SleepTimer t) {
      p.setSleep(t);
      Navigator.pop(context);
    }

    final own = (on?.minutes ?? 0) > 0 && !_fixed.contains(on!.minutes);
    return AnimatedSwitcher(
      duration: Duration(milliseconds: widget.c.eink ? 0 : 220),
      child: _wheel == null ? _list(on, own, left, start) : _turn(start),
    );
  }

  /// Any time at all, on a wheel. Paper is too slow for one, and asks.
  Future<void> _custom(void Function(SleepTimer) start) async {
    final s = widget.player.settings;
    if (!widget.c.eink) {
      return setState(() => _wheel = Duration(minutes: s.sleepFor));
    }
    final n = int.tryParse(
      await ask(
            context,
            'Minutes',
            text: '${s.sleepFor}',
            action: 'Start',
            number: true,
          ) ??
          '',
    );
    if (n == null || n < 1 || n >= 24 * 60 || !mounted) return;
    start(SleepTimer.minutes(s.sleepFor = n));
  }

  Widget _turn(void Function(SleepTimer) start) {
    final c = widget.c, wheel = _wheel!, minutes = wheel.inMinutes;
    return Column(
      key: const ValueKey('wheel'),
      children: [
        SheetBar(
          'Custom',
          leading: IconTap(
            CupertinoIcons.chevron_back,
            label: 'Back',
            color: c.ink,
            onTap: () => setState(() => _wheel = null),
          ),
        ),
        const Spacer(),
        CupertinoTheme(
          data: CupertinoTheme.of(context).copyWith(
            textTheme: CupertinoTheme.of(context).textTheme.copyWith(
              pickerTextStyle: context.body.copyWith(
                fontSize: 21,
                color: c.ink,
              ),
            ),
          ),
          child: CupertinoTimerPicker(
            mode: CupertinoTimerPickerMode.hm,
            initialTimerDuration: wheel,
            onTimerDurationChanged: (d) => setState(() => _wheel = d),
          ),
        ),
        const Spacer(),
        Text(
          minutes == 0
              ? ' '
              : 'Stops at ${timeOfDay(DateTime.now().add(wheel), long: MediaQuery.alwaysUse24HourFormatOf(context))}',
          style: context.small.copyWith(color: c.dim),
        ),
        SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: PillButton(
              'Start',
              wide: true,
              onTap: minutes == 0
                  ? null
                  : () => start(
                      SleepTimer.minutes(
                        widget.player.settings.sleepFor = minutes,
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _list(
    SleepTimer? on,
    bool own,
    int left,
    void Function(SleepTimer) start,
  ) {
    final p = widget.player;
    return Column(
      key: const ValueKey('list'),
      children: [
        SheetBar(
          'Sleep Timer',
          leading: on == null
              ? null
              : Tap(
                  minSize: 44,
                  onTap: () {
                    p.setSleep(null);
                    Navigator.pop(context);
                  },
                  child: Text('Turn Off', style: context.label),
                ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 30),
            children: [
              for (final m in _fixed)
                _row(
                  m == 60 ? '1 hour' : '$m minutes',
                  on?.minutes == m,
                  () => start(SleepTimer.minutes(m)),
                  trailing: on?.minutes == m ? _time() : null,
                ),
              _row(
                own ? 'Custom, ${span(on!.minutes * 60)}' : 'Custom…',
                own,
                () => unawaited(_custom(start)),
                trailing: own
                    ? _time()
                    : Icon(
                        CupertinoIcons.chevron_forward,
                        size: 17,
                        color: widget.c.dim,
                      ),
              ),
              if (p.isPodcast)
                _count(
                  'episodes',
                  _episodes,
                  _most,
                  (on?.episodes ?? 0) > 0,
                  SleepTimer.episodes,
                  (n) => _episodes = n,
                  start,
                )
              else
                _row(
                  'End of Book',
                  (on?.episodes ?? 0) > 0,
                  () => start(const SleepTimer.episodes(1)),
                ),
              if (p.chapters.length > 1)
                _count(
                  'chapters',
                  math.min(_chapters, left),
                  left,
                  (on?.chapters ?? 0) > 0,
                  SleepTimer.chapters,
                  (n) => _chapters = n,
                  start,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _time() => ValueListenableBuilder(
    valueListenable: widget.player.shown,
    builder: (context, _, _) => Text(
      clock((widget.player.sleepLeft?.inSeconds ?? 0).toDouble()),
      style: context.small.copyWith(
        color: widget.c.dim,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );

  Widget _count(
    String what,
    int n,
    int most,
    bool on,
    SleepTimer Function(int) timer,
    void Function(int) keep,
    void Function(SleepTimer) start,
  ) {
    void set(int to) {
      setState(() => keep(to));
      if (on) widget.player.setSleep(timer(to));
    }

    Widget step(IconData icon, String label, VoidCallback? act) => IconTap(
      icon,
      label: '$label $what',
      size: 28,
      color: act == null ? widget.c.ink.withValues(alpha: .3) : widget.c.ink,
      // Beside the row's own tap, which starts it.
      onTap: act ?? () {},
    );
    return _row(
      timer(n).label,
      on,
      () => start(timer(n)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          step(
            CupertinoIcons.minus_circle,
            'Fewer',
            n > 1 ? () => set(n - 1) : null,
          ),
          const SizedBox(width: 6),
          step(
            CupertinoIcons.plus_circle,
            'More',
            n < most ? () => set(n + 1) : null,
          ),
        ],
      ),
    );
  }

  Widget _row(String title, bool on, VoidCallback onTap, {Widget? trailing}) =>
      Tap(
        onTap: onTap,
        child: Container(
          height: 58,
          margin: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: widget.c.faint, width: .5),
            ),
          ),
          child: Row(
            children: [
              Text(title, style: context.label.copyWith(color: widget.c.ink)),
              if (on) ...[
                const SizedBox(width: 8),
                Icon(CupertinoIcons.checkmark, size: 17, color: widget.c.ink),
              ],
              const Spacer(),
              ?trailing,
            ],
          ),
        ),
      );
}

/// A row of a list in the player.
class PlayerLine extends StatelessWidget {
  const PlayerLine(
    this.c, {
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.side = 20,
    this.start,
  });
  final double side;

  /// The left edge, where the row does not leave the same as at the right.
  final double? start;
  final PlayerColors c;
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap,
    onLongPress: onLongPress,
    child: Container(
      padding: EdgeInsets.fromLTRB(start ?? side, 13, side, 13),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.faint, width: .5)),
      ),
      child: child,
    ),
  );
}

/// A place in what plays, with when it was made or left.
class _PlaceRow extends StatelessWidget {
  const _PlaceRow(
    this.player,
    this.c, {
    required this.title,
    required this.at,
    required this.when,
    this.menu,
  });
  final Player player;
  final PlayerColors c;
  final String title;
  final double at;
  final String when;
  final List<MenuItem> Function()? menu;

  @override
  Widget build(BuildContext context) => PlayerLine(
    c,
    onTap: () => player.seek(at),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.label.copyWith(color: c.ink)),
              Text(
                '${clock(at)}, $when',
                style: context.note.copyWith(color: c.dim),
              ),
            ],
          ),
        ),
        if (menu != null) MoreButton(color: c.dim, items: menu!),
      ],
    ),
  );
}

/// Where one was before each jump, to get back after a slip.
class _Before extends StatelessWidget {
  const _Before(this.player, this.c);
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final p = player;
    if (p.jumps.isEmpty) {
      return NothingHere(
        c,
        'After a jump, the place you left is listed here, to get back to it.',
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        for (final (at, left) in p.jumps)
          _PlaceRow(
            p,
            c,
            title: p.chapterAt(at)?.title ?? p.now?.title ?? '',
            at: at,
            when: 'left ${ago(left)}',
          ),
      ],
    );
  }
}

/// A book's bookmarks.
class _Marks extends StatelessWidget {
  const _Marks(this.player, this.c);
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final rows = switch (player.now) {
      PlayingBook(:final book) => [
        for (final m in [
          for (final m in lib.marks(book.id))
            if (m.isAudio) m,
        ]..sort((a, b) => a.seconds!.compareTo(b.seconds!)))
          _PlaceRow(
            player,
            c,
            title: m.text.isEmpty ? 'Bookmark' : m.text,
            at: m.seconds!,
            when: day(m.created),
            menu: () => [
              MenuItem(
                'Delete',
                () => lib.removeMark(book, m),
                icon: CupertinoIcons.trash,
                destructive: true,
              ),
            ],
          ),
      ],
      _ => const <Widget>[],
    };
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        PlayerLine(
          c,
          onTap: () => markHere(context, player),
          child: Row(
            children: [
              Icon(CupertinoIcons.plus, size: 19, color: c.ink),
              const SizedBox(width: 10),
              Text(
                'Add a bookmark here',
                style: context.label.copyWith(color: c.ink),
              ),
            ],
          ),
        ),
        ...rows,
      ],
    );
  }
}

/// The notes of the episode, whose times lead to their place.
class _Notes extends StatefulWidget {
  const _Notes(this.player, this.c);
  final Player player;
  final PlayerColors c;
  @override
  State<_Notes> createState() => _NotesState();
}

class _NotesState extends State<_Notes> {
  String? _of;
  String? _text;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _find();
  }

  @override
  void didUpdateWidget(_Notes oldWidget) {
    super.didUpdateWidget(oldWidget);
    _find();
  }

  void _find() {
    if (widget.player.now case PlayingEpisode(:final episode)
        when episode.id != _of) {
      _of = episode.id;
      _text = null;
      unawaited(
        App.of(context).podcasts.full(episode).then((e) {
          if (mounted && _of == e.id) setState(() => _text = plain(e.notes));
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _text, c = widget.c;
    if (text == null) return const Waiting();
    if (text.isEmpty) return NothingHere(c, 'This episode has no notes.');
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 60),
      child: SizedBox(
        width: double.infinity,
        child: NotesText(
          text,
          color: c.ink,
          weight: FontWeight.w500,
          onTime: widget.player.seek,
        ),
      ),
    );
  }
}

class _UpNext extends StatefulWidget {
  const _UpNext(this.player, this.c);
  final Player player;
  final PlayerColors c;
  @override
  State<_UpNext> createState() => _UpNextState();
}

class _UpNextState extends State<_UpNext> {
  final _selection = Selection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts, c = widget.c;
    final line = NextSliver.lineOf(pods, widget.player);
    if (line.isEmpty) {
      return NothingHere(c, 'Episodes you add play after this one.');
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  linesOf(pods, line),
                  style: context.note.copyWith(color: c.dim),
                ),
              ),
              MoreButton(
                color: c.ink,
                items: () => lineMenu(context, selection: _selection),
              ),
            ],
          ),
        ),
        Expanded(
          child: CustomScrollView(
            slivers: [
              NextSliver(widget.player, c, selection: _selection),
              const SliverPadding(padding: EdgeInsets.only(bottom: 40)),
            ],
          ),
        ),
        NextBar(_selection, line, c),
      ],
    );
  }
}

/// What plays after this one, which can be put in order.
class NextSliver extends StatelessWidget {
  const NextSliver(this.player, this.c, {super.key, required this.selection});
  final Player player;
  final PlayerColors c;
  final Selection selection;

  /// Up Next without what plays, which stands at its top.
  static List<Episode> lineOf(Podcasts pods, Player player) => [
    for (final e in pods.upNext)
      if (!player.isNow(e.id)) e,
  ];

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads, selection]),
      builder: (context, _) {
        final line = lineOf(pods, player);
        final before = pods.upNext.length - line.length;
        NextRow row(BuildContext _, int i) => NextRow(
          player,
          c,
          line,
          i,
          key: ValueKey(line[i].id),
          selection: selection,
        );
        return SliverReorderableList(
          itemCount: line.length,
          onReorderItem: (a, b) => pods.move(a + before, b + before),
          proxyDecorator: (child, _, _) =>
              ColoredBox(color: c.ground, child: child),
          itemBuilder: row,
        );
      },
    );
  }
}

/// What can be done with the picked ones, in the player's colours.
class NextBar extends StatelessWidget {
  const NextBar(this.selection, this.line, this.c, {super.key});
  final Selection selection;
  final List<Episode> line;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) => Rising(
      selection.on
          ? Tinted(c.palette, child: SelectionBar(selection, line, line: true))
          : null,
    ),
  );
}

/// An episode that plays after this one. A tap shows what it is about and holding
/// it plays it, or the other way round.
class NextRow extends StatelessWidget {
  const NextRow(
    this.player,
    this.c,
    this.line,
    this.at, {
    super.key,
    required this.selection,
  });
  final Player player;
  final PlayerColors c;

  /// The line, and the place in it.
  final List<Episode> line;
  final int at;
  final Selection selection;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), e = line[at], taps = app.settings;
    void play() => unawaited(player.playEpisode(e));
    void open() => unawaited(showEpisode(context, e));
    List<MenuItem> around() => [
      if (at > 0)
        MenuItem(
          'Select All Above',
          () => selection.add(line.take(at + 1)),
          icon: CupertinoIcons.arrow_up_to_line,
        ),
      if (at < line.length - 1)
        MenuItem(
          'Select All Below',
          () => selection.add(line.skip(at)),
          icon: CupertinoIcons.arrow_down_to_line,
        ),
    ];
    // It stays the same row while picking, so that its dot can slide in.
    return Tinted(
      c.palette,
      child: LineSwipe(
        e,
        on: !selection.on,
        child: Tap(
          onTap: () => selection.on
              ? selection.toggle(e)
              : taps.tapPlays
              ? play()
              : open(),
          // The other button of a mouse is for menus.
          onLongPress: selection.on
              ? () => showMenuAt(context, around())
              : onDesk
              ? () => showMenuAt(context, [
                  MenuItem('Play Now', play, icon: CupertinoIcons.play),
                  MenuItem(
                    'Episode Details',
                    open,
                    icon: CupertinoIcons.info_circle,
                  ),
                  ...episodeMenu(context, e, selection: selection),
                ])
              : () {
                  unawaited(HapticFeedback.mediumImpact());
                  taps.tapPlays ? open() : play();
                },
          child: _face(context, app, e),
        ),
      ),
    );
  }

  Widget _face(BuildContext context, Services app, Episode e) {
    final pods = app.podcasts, show = pods.show(e.show);
    final signs = [
      if (pods.state(e.id).starred) CupertinoIcons.star_fill,
      if (pods.isDownloaded(e.id)) CupertinoIcons.arrow_down_circle_fill,
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(0, 9, 9, 9),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.faint, width: .5)),
      ),
      child: PickSlide(
        on: selection.on,
        picked: selection.has(e),
        palette: c.palette,
        leaves: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // For a mouse, and for e-ink, where a swipe is hard to see.
            if (onDesk || c.eink)
              IconTap(
                CupertinoIcons.minus_circle,
                label: 'Remove from Up Next',
                size: 20,
                room: 36,
                color: c.dim,
                onTap: () => pods.unqueue(e),
              ),
            Handle(at, color: c.dim),
          ],
        ),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              height: 42,
              child: CoverView(
                pods.art(show, e),
                title: show?.title ?? e.title,
                square: true,
                shadow: false,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(
                      color: c.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          fetching(app, e) ?? episodeLine(pods, e),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.note.copyWith(
                            color: c.dim,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      for (final icon in signs)
                        Padding(
                          padding: const EdgeInsets.only(left: 5),
                          child: Icon(icon, size: 12, color: c.dim),
                        ),
                    ],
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

/// What a list in the player says while it is empty.
class NothingHere extends StatelessWidget {
  const NothingHere(this.c, this.text, {super.key});
  final PlayerColors c;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(40),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: context.body.copyWith(color: c.dim),
    ),
  );
}

/// What is said, following along.
class TranscriptView extends StatefulWidget {
  const TranscriptView(this.player, this.c, {super.key});
  final Player player;
  final PlayerColors c;
  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends State<TranscriptView> {
  late final List<Cue> _lines = _join(widget.player.cues);
  final _scroll = ScrollController();
  final _keys = <int, GlobalKey>{};
  final _text = TextEditingController();
  int _now = -1;
  DateTime _touched = DateTime(2000);

  /// Who stands at the right, once two or more are talking: whoever says the
  /// most, which is the host as a rule. Null when nobody is told apart.
  late final String? _right = () {
    final said = <String, int>{};
    for (final c in _lines) {
      if (c.speaker.isEmpty) continue;
      said.update(
        c.speaker,
        (n) => n + c.text.length,
        ifAbsent: () => c.text.length,
      );
    }
    return said.length < 2
        ? null
        : said.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }();

  /// Captions come in scraps of a few words; sentences read better.
  static List<Cue> _join(List<Cue> cues) {
    final out = <Cue>[];
    for (final c in cues) {
      final last = out.lastOrNull;
      if (last != null &&
          c.speaker == last.speaker &&
          c.from - last.to < 1.5 &&
          last.text.length < 220 &&
          !(last.text.length > 60 && RegExp(r'[.?!]$').hasMatch(last.text))) {
        out.last = Cue(
          last.from,
          c.to,
          '${last.text} ${c.text}',
          speaker: c.speaker,
        );
      } else {
        out.add(c);
      }
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    widget.player.position.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  @override
  void dispose() {
    widget.player.position.removeListener(_follow);
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  void _follow() {
    final at = widget.player.position.value;
    final i = _lines.lastIndexWhere((c) => c.from <= at + .2);
    if (i == _now || !mounted) return;
    final first = _now < 0;
    setState(() => _now = i);
    // Someone reading ahead is left alone for a while.
    if (DateTime.now().difference(_touched).inSeconds < 6 ||
        i < 0 ||
        _text.text.isNotEmpty) {
      return;
    }
    if (_keys[i]?.currentContext case final c?) {
      unawaited(
        Scrollable.ensureVisible(
          c,
          alignment: .35,
          duration: Duration(milliseconds: first || widget.c.eink ? 0 : 300),
        ),
      );
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(
        (_scroll.position.maxScrollExtent * i / _lines.length).clamp(
          0,
          _scroll.position.maxScrollExtent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c, q = _text.text.trim();
    final found = [
      for (final (i, line) in _lines.indexed)
        if (q.isEmpty || matches(q, line.text)) i,
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
          child: SearchField(
            _text,
            'Search',
            ink: c.ink,
            ground: c.faint,
            onChanged: (_) => setState(_keys.clear),
            onClear: () => setState(() {
              _text.clear();
              _keys.clear();
            }),
          ),
        ),
        Expanded(
          child: Listener(
            onPointerMove: (_) => _touched = DateTime.now(),
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 60),
              itemCount: found.length,
              itemBuilder: (context, n) => _line(context, found[n], q),
            ),
          ),
        ),
      ],
    );
  }

  Widget _line(BuildContext context, int i, String q) {
    final c = widget.c, line = _lines[i];
    final now = i == _now && q.isEmpty, talk = _right != null && q.isEmpty;
    final first = i == 0 || _lines[i - 1].speaker != line.speaker;
    final last =
        i == _lines.length - 1 || _lines[i + 1].speaker != line.speaker;
    final plain = context.body.copyWith(
      fontSize: 16,
      height: talk ? 1.35 : 1.45,
      color: c.ink,
    );
    final words = _Words(line.text, plain, bold: now, snug: talk);
    final name = context.note.copyWith(
      color: c.dim,
      fontWeight: FontWeight.w600,
    );
    return Tap(
      key: _keys[i] ??= GlobalKey(),
      onTap: () => widget.player.seek(line.from),
      child: talk
          ? _bubble(line, words, name, now: now, first: first, last: last)
          : Container(
              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: now
                  ? BoxDecoration(
                      color: c.eink ? null : c.ink.withValues(alpha: .1),
                      border: c.eink ? Border.all(color: c.ink) : null,
                      borderRadius: BorderRadius.circular(8),
                    )
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (q.isNotEmpty)
                    Text(
                      clock(line.from),
                      style: context.note.copyWith(color: c.dim),
                    )
                  else if (first && line.speaker.isNotEmpty)
                    Text(line.speaker, style: name),
                  words,
                ],
              ),
            ),
    );
  }

  /// As in Messages: one at the right and the others at the left, each only as
  /// wide as their words, and never all the way across.
  Widget _bubble(
    Cue line,
    Widget words,
    TextStyle name, {
    required bool now,
    required bool first,
    required bool last,
  }) {
    final c = widget.c, right = line.speaker == _right;
    const round = Radius.circular(18), tight = Radius.circular(6);
    return LayoutBuilder(
      builder: (context, box) => Container(
        width: box.maxWidth,
        padding: EdgeInsets.fromLTRB(16, first ? 10 : 1.5, 16, 1.5),
        child: Column(
          crossAxisAlignment: right
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            if (first && line.speaker.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 0, 13, 3),
                child: Text(line.speaker, style: name),
              ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.min(560, box.maxWidth * .78),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.eink
                      ? null
                      : c.ink.withValues(
                          alpha: (right ? .15 : .07) + (now ? .11 : 0),
                        ),
                  border: c.eink
                      ? Border.all(color: c.ink, width: now ? 2.5 : 1)
                      : null,
                  // The corner by the speaker, where they have finished.
                  borderRadius: BorderRadius.only(
                    topLeft: round,
                    topRight: round,
                    bottomLeft: last && !right ? tight : round,
                    bottomRight: last && right ? tight : round,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(13, 7, 13, 8),
                  child: words,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Words that turn bold without moving. Bold letters are wider, so each line
/// ends where it did and is drawn together until it is as long as before.
class _Words extends StatelessWidget {
  const _Words(this.text, this.style, {required this.bold, required this.snug});
  final String text;
  final TextStyle style;
  final bool bold;

  /// No wider than the longest line.
  final bool snug;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final basis = snug ? TextWidthBasis.longestLine : TextWidthBasis.parent;
    return LayoutBuilder(
      builder: (context, box) {
        if (!bold) {
          return Text(text, style: style, textWidthBasis: basis);
        }
        final (span, width) = _bold(box.maxWidth, basis, scaler);
        return SizedBox(
          width: width,
          child: Text.rich(span, style: span.style),
        );
      },
    );
  }

  /// The bold words, and how wide they were before.
  (TextSpan, double) _bold(
    double room,
    TextWidthBasis basis,
    TextScaler scaler,
  ) {
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textWidthBasis: basis,
      textScaler: scaler,
    );
    double wide(String s, TextStyle style) {
      painter
        ..text = TextSpan(text: s, style: style)
        ..layout();
      return painter.width;
    }

    painter
      ..text = TextSpan(text: text, style: style)
      ..layout(maxWidth: room);
    final width = painter.width;
    final lines = <String>[];
    for (var at = 0; at < text.length;) {
      final end = painter.getLineBoundary(TextPosition(offset: at)).end;
      if (end <= at) break;
      lines.add(text.substring(at, end).trim());
      at = end;
      while (at < text.length && text[at].trim().isEmpty) {
        at++;
      }
    }
    final strong = style.copyWith(fontWeight: FontWeight.w700);
    final spans = <TextSpan>[
      for (final (i, line) in lines.indexed)
        TextSpan(
          text: i == lines.length - 1 ? line : '$line\n',
          style: strong.copyWith(
            letterSpacing:
                (style.letterSpacing ?? 0) -
                math.max(0, wide(line, strong) - wide(line, style) + .5) /
                    math.max(1, line.length),
          ),
        ),
    ];
    painter.dispose();
    return (TextSpan(children: spans, style: strong), width);
  }
}
