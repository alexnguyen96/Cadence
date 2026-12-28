import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/models.dart';
import '../podcasts/pocketcasts.dart';
import '../podcasts/podcasts.dart';
import 'eink.dart';
import 'home.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

/// `Today, 42 min left`.
String episodeLine(Podcasts pods, Episode e) {
  final s = pods.state(e.id);
  final length = pods.report(e.id)?.length ?? e.duration;
  final long = length <= 0
      ? ''
      : s.seconds > 0 && s.seconds < length
      ? '${span(length - s.seconds)} left'
      : span(length);
  return [
    if (e.published.year > 1970) day(e.published),
    if (long.isNotEmpty) long,
  ].join(', ');
}

/// `Downloading, 40%`, or what is being done with its file or went wrong. Null
/// when there is nothing to tell.
String? fetching(Services app, Episode e) {
  final key = 'episode:${e.id}', on = app.downloads.progress(key);
  return app.podcasts.steps[e.id] ??
      (on == null
          ? app.downloads.problem(key)
          : on == 0
          ? 'Waiting to download'
          : 'Downloading, ${(on * 100).round()}%');
}

/// `12 episodes, 5 hr 3 min left`.
String linesOf(Podcasts pods, List<Episode> list) {
  final left = list.fold(0.0, (n, e) {
    final s = pods.state(e.id);
    return n + (e.duration - (s.played ? 0 : s.seconds)).clamp(0, e.duration);
  });
  return [
    plural(list.length, 'episode'),
    if (left >= 60) '${span(left)} left',
  ].join(', ');
}

/// Where an episode can be found by others; null for what is only here.
String? addressOf(Podcasts pods, Episode e, [double? at]) {
  if (e.show == PocketCasts.filesShow) return null;
  final source = pods.show(e.show)?.source ?? ShowSource.pocketcasts;
  if (source == ShowSource.pocketcasts) return PocketCasts.link(e, at);
  if (e.link.isNotEmpty) return e.link;
  return e.url.startsWith('http') ? e.url : null;
}

Future<void> shareText(BuildContext context, String text) async {
  final box = context.findRenderObject() as RenderBox?;
  await SharePlus.instance.share(
    ShareParams(
      text: text,
      sharePositionOrigin: box != null && box.hasSize
          ? box.localToGlobal(Offset.zero) & const Size(40, 40)
          : const Rect.fromLTWH(100, 100, 10, 10),
    ),
  );
}

Future<void> fetchEpisode(BuildContext context, Episode e) async {
  final app = App.of(context);
  if (await app.podcasts.download(e) || !context.mounted) return;
  final problem = app.downloads.problem('episode:${e.id}');
  if (problem != null) say(context, problem);
}

/// Fetches many, and asks first when it is a lot.
Future<void> downloadEpisodes(BuildContext context, List<Episode> list) async {
  final pods = App.of(context).podcasts;
  final some = [
    for (final e in list)
      if (!pods.isDownloaded(e.id)) e,
  ];
  final size = some.fold(0, (n, e) => n + e.size);
  if (some.length > 5 &&
      !await confirm(
        context,
        'Download ${plural(some.length, 'episode')}?',
        size > 0 ? 'About ${bytes(size)}.' : 'This can take a while.',
        'Download',
      )) {
    return;
  }
  for (final e in some) {
    unawaited(pods.download(e));
  }
}

/// Plays a list from its start, with the rest behind in Up Next.
Future<void> playAll(
  BuildContext context,
  List<Episode> list, {
  String? from,
}) async {
  if (list.isEmpty) return;
  final app = App.of(context), pods = app.podcasts;
  final line = pods.upNext;
  if (line.length > 1 &&
      !await confirm(
        context,
        'Replace Up Next?',
        '${plural(line.length, 'episode')} in it make way for '
            '${plural(list.length, 'episode')}.',
        'Replace',
      )) {
    return;
  }
  final some = list.take(200).toList();
  pods.setLine(some);
  await app.player.playEpisode(some.first, from: from);
}

List<MenuItem> episodeMenu(
  BuildContext context,
  Episode e, {
  Selection? selection,
  List<MenuItem> more = const [],
}) {
  final app = App.of(context), pods = app.podcasts;
  final s = pods.state(e.id), queued = pods.isQueued(e.id);
  final kept = pods.isDownloaded(e.id);
  final show = pods.show(e.show);
  final address = addressOf(pods, e);
  return [
    if (app.player.isNow(e.id)) ...[
      // It has the first place, and keeps it.
    ] else if (queued) ...[
      MenuItem(
        'Move to Top',
        () => pods.toEnd([e], top: true),
        icon: CupertinoIcons.arrow_up_to_line,
      ),
      MenuItem(
        'Move to Bottom',
        () => pods.toEnd([e], top: false),
        icon: CupertinoIcons.arrow_down_to_line,
      ),
      MenuItem(
        'Remove from Up Next',
        () => pods.unqueue(e),
        icon: CupertinoIcons.minus_circle,
      ),
    ] else ...[
      MenuItem('Play Next', () {
        pods.queue(e, 'next');
        say(context, 'Plays next');
      }, icon: CupertinoIcons.text_insert),
      MenuItem('Play Last', () {
        pods.queue(e, 'last');
        say(context, 'Added to Up Next');
      }, icon: CupertinoIcons.text_append),
    ],
    MenuItem(
      s.starred ? 'Remove Star' : 'Star',
      () => pods.star(e, !s.starred),
      icon: s.starred ? CupertinoIcons.star_slash : CupertinoIcons.star,
      apart: true,
    ),
    MenuItem(
      s.played ? 'Mark as Unplayed' : 'Mark as Played',
      () => markPlayed(context, [e], !s.played),
      icon: s.played
          ? CupertinoIcons.arrow_counterclockwise
          : CupertinoIcons.checkmark_circle,
    ),
    MenuItem(
      s.archived ? 'Unarchive' : 'Archive',
      () => archive(context, [e], !s.archived),
      icon: s.archived
          ? CupertinoIcons.tray_arrow_up
          : CupertinoIcons.archivebox,
    ),
    if (show != null && show.id != PocketCasts.filesShow)
      MenuItem(
        'Go to Show',
        () => Home.openOver(ShowScreen(show)),
        icon: CupertinoIcons.antenna_radiowaves_left_right,
        apart: true,
      ),
    if (address != null)
      MenuItem(
        'Share…',
        () => shareText(context, '${e.title}\n$address'),
        icon: CupertinoIcons.share,
      ),
    if (selection != null)
      MenuItem(
        'Select…',
        () => selection.start(e),
        icon: CupertinoIcons.checkmark_circle,
      ),
    ...more,
    kept
        ? MenuItem(
            'Remove Download',
            () => pods.removeDownload(e),
            icon: CupertinoIcons.trash,
            destructive: true,
            apart: true,
          )
        : MenuItem(
            'Download',
            () => fetchEpisode(context, e),
            icon: CupertinoIcons.cloud_download,
            apart: true,
          ),
  ];
}

/// Archives, and stops what plays when it is among them.
void archive(BuildContext context, List<Episode> list, bool on) {
  final app = App.of(context);
  app.podcasts.archive(list, on);
  if (on && list.any((e) => app.player.isNow(e.id))) {
    unawaited(app.player.close());
  }
}

void markPlayed(BuildContext context, List<Episode> list, bool played) {
  final app = App.of(context);
  final now = list.where((e) => app.player.isNow(e.id)).firstOrNull;
  app.podcasts.setAllPlayed([
    for (final e in list)
      if (!played || e != now) e,
  ], played);
  // The player says goodbye by itself.
  if (played && now != null) unawaited(app.player.markPlayed());
}

/// Several episodes picked at once.
class Selection extends ChangeNotifier {
  final _ids = <String>{};
  bool _on = false;
  bool get on => _on;
  int get count => _ids.length;
  bool has(Episode e) => _ids.contains(e.id);

  void start([Episode? e]) {
    _on = true;
    if (e != null) _ids.add(e.id);
    notifyListeners();
  }

  void toggle(Episode e) {
    if (!_ids.remove(e.id)) _ids.add(e.id);
    notifyListeners();
  }

  void add(Iterable<Episode> some) {
    _ids.addAll([for (final e in some) e.id]);
    notifyListeners();
  }

  /// All of [list], or none when all were picked.
  void all(List<Episode> list) {
    final ids = {for (final e in list) e.id};
    _ids.containsAll(ids) ? _ids.removeAll(ids) : _ids.addAll(ids);
    notifyListeners();
  }

  void stop() {
    _on = false;
    _ids.clear();
    notifyListeners();
  }

  List<Episode> of(List<Episode> list) => [
    for (final e in list)
      if (_ids.contains(e.id)) e,
  ];
}

/// What can be done with the picked ones, at the bottom of the page.
class SelectionBar extends StatelessWidget {
  const SelectionBar(this.selection, this.list, {super.key, this.line = false});
  final Selection selection;
  final List<Episode> list;

  /// The list is Up Next itself, which nobody wants to lose by a slip.
  final bool line;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: App.of(context).settings,
    builder: (context, _) => _bar(context),
  );

  Widget _bar(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, c = context.colors;
    final some = selection.of(list);
    final locked =
        line &&
        app.settings.guardsLine &&
        list.length > 1 &&
        some.length == list.length;
    final queued = some.isNotEmpty && some.every((e) => pods.isQueued(e.id));
    void act(VoidCallback what) {
      what();
      selection.stop();
    }

    Widget button(
      IconData icon,
      String label,
      VoidCallback what, {
      bool takes = false,
    }) {
      final off = some.isEmpty || takes && locked;
      return IconTap(
        icon,
        label: label,
        size: 23,
        color: off ? offInk(c) : c.ink,
        onTap: off ? null : () => act(what),
      );
    }

    return Container(
      padding: EdgeInsets.fromLTRB(
        12,
        4,
        12,
        4 + MediaQuery.paddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: c.paper,
        border: Border(top: BorderSide(color: c.hair, width: .5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Tap(
                minSize: 40,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                onTap: () => selection.all(list),
                child: Text(
                  some.length == list.length ? 'Select None' : 'Select All',
                  style: context.small,
                ),
              ),
              Expanded(
                child: Text(
                  some.isEmpty ? 'Tap episodes' : '${some.length} selected',
                  textAlign: TextAlign.center,
                  style: context.note,
                ),
              ),
              Tap(
                minSize: 40,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                onTap: selection.stop,
                child: Text(
                  'Done',
                  style: context.strong.copyWith(fontSize: 15),
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              if (queued) ...[
                button(
                  CupertinoIcons.arrow_up_to_line,
                  'Move to top',
                  () => pods.toEnd(some, top: true),
                ),
                button(
                  CupertinoIcons.arrow_down_to_line,
                  'Move to bottom',
                  () => pods.toEnd(some, top: false),
                ),
                button(
                  CupertinoIcons.minus_circle,
                  'Remove from Up Next',
                  () => some.forEach(pods.unqueue),
                  takes: true,
                ),
              ] else ...[
                button(
                  CupertinoIcons.text_insert,
                  'Play next',
                  () => pods.queueAll(some, 'next'),
                ),
                button(
                  CupertinoIcons.text_append,
                  'Play last',
                  () => pods.queueAll(some, 'last'),
                ),
              ],
              button(
                CupertinoIcons.cloud_download,
                'Download',
                () => downloadEpisodes(context, some),
              ),
              button(
                CupertinoIcons.checkmark_circle,
                'Mark as played',
                () => markPlayed(
                  context,
                  some,
                  some.any((e) => !pods.state(e.id).played),
                ),
                takes: true,
              ),
              if (!queued)
                button(CupertinoIcons.archivebox, 'Archive', () {
                  archive(
                    context,
                    some,
                    some.any((e) => !pods.state(e.id).archived),
                  );
                }),
              Builder(
                builder: (context) => IconTap(
                  CupertinoIcons.ellipsis_circle,
                  label: 'More',
                  size: 23,
                  color: some.isEmpty ? c.dim : c.ink,
                  onTap: some.isEmpty
                      ? null
                      : () => showMenuAt(
                          context,
                          _more(context, some, act, locked: locked),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<MenuItem> _more(
    BuildContext context,
    List<Episode> some,
    void Function(VoidCallback) act, {
    required bool locked,
  }) {
    final pods = App.of(context).podcasts;
    final star = some.any((e) => !pods.state(e.id).starred);
    return [
      MenuItem(
        star ? 'Star' : 'Remove Stars',
        () => act(() => pods.starAll(some, star)),
        icon: star ? CupertinoIcons.star : CupertinoIcons.star_slash,
      ),
      if (some.every((e) => pods.isQueued(e.id)))
        MenuItem(
          'Archive',
          locked ? null : () => act(() => archive(context, some, true)),
          icon: CupertinoIcons.archivebox,
        )
      else if (some.any((e) => pods.isQueued(e.id)))
        MenuItem(
          'Remove from Up Next',
          () => act(() => some.forEach(pods.unqueue)),
          icon: CupertinoIcons.minus_circle,
        ),
      if (some.any((e) => pods.isDownloaded(e.id)))
        MenuItem(
          'Remove Downloads',
          locked
              ? null
              : () => act(() {
                  for (final e in some) {
                    unawaited(pods.removeDownload(e));
                  }
                }),
          icon: CupertinoIcons.trash,
          destructive: true,
          apart: true,
        ),
    ];
  }
}

/// The round button that plays an episode and shows how far it is.
class PlayDot extends StatelessWidget {
  const PlayDot(this.episode, {super.key, this.size = 34, this.from});
  final Episode episode;
  final double size;
  final String? from;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), p = app.player, c = context.colors;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final now = p.isNow(episode.id);
        final s = app.podcasts.state(episode.id);
        return Tap(
          label: now && p.playing ? 'Pause' : 'Play ${episode.title}',
          minSize: 44,
          onTap: () =>
              now ? p.toggle() : unawaited(p.playEpisode(episode, from: from)),
          child: Ring(
            episode.duration > 0 ? s.seconds / episode.duration : 0,
            size: size,
            stroke: 2,
            child: now && p.loading
                ? Spinner(radius: size * .22, color: c.ink)
                : Icon(
                    now && p.playing
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    size: size * .46,
                    color: s.played ? c.dim : c.ink,
                  ),
          ),
        );
      },
    );
  }
}

/// An episode in a list.
class EpisodeTile extends StatelessWidget {
  const EpisodeTile(
    this.episode, {
    super.key,
    this.art = true,
    this.from,
    this.selection,
    this.handle,
    this.menu,
    this.under,
  });
  final Episode episode;

  /// Off on the page of its show, where all look the same.
  final bool art;

  /// The list to go on with, see Podcasts.listOf.
  final String? from;
  final Selection? selection;

  /// To drag it by.
  final Widget? handle;

  /// What this list adds to its menu.
  final List<MenuItem> Function(Episode)? menu;

  /// Instead of when it came out and how long it is.
  final String? under;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    final e = episode, s = pods.state(e.id);
    final picking = selection?.on ?? false;
    final tile = Tap(
      onTap: picking
          ? () => selection!.toggle(e)
          : () => handle != null && App.of(context).settings.tapPlays
                ? unawaited(App.of(context).player.playEpisode(e))
                : unawaited(push(context, EpisodePage(e, from: from))),
      onLongPress: picking ? null : () => showMenuAt(context, _menu(context)),
      child: _face(context, picking),
    );
    // It stays the same row while picking, so that its dot can slide in.
    if (handle != null) return LineSwipe(e, on: !picking, child: tile);
    final queued = pods.isQueued(e.id);
    return Swipe(
      right: picking
          ? const []
          : queued
          ? [
              SwipeAction(
                CupertinoIcons.minus_circle,
                'Remove from Up Next',
                () => pods.unqueue(e),
              ),
            ]
          : [
              SwipeAction(CupertinoIcons.text_insert, 'Play next', () {
                pods.queue(e, 'next');
                say(context, 'At the top of Up Next');
              }),
            ],
      left: [
        if (!picking) ...[
          SwipeAction(
            s.archived
                ? CupertinoIcons.tray_arrow_up
                : CupertinoIcons.archivebox,
            s.archived ? 'Unarchive' : 'Archive',
            () => archive(context, [e], !s.archived),
          ),
          SwipeAction(
            s.starred ? CupertinoIcons.star_slash : CupertinoIcons.star,
            s.starred ? 'Remove star' : 'Star',
            () => pods.star(e, !s.starred),
          ),
        ],
      ],
      child: tile,
    );
  }

  List<MenuItem> _menu(BuildContext context) => episodeMenu(
    context,
    episode,
    selection: selection,
    more: menu?.call(episode) ?? const [],
  );

  Widget _face(BuildContext context, bool picking) {
    final app = App.of(context), pods = app.podcasts;
    final e = episode, s = pods.state(e.id), c = context.colors;
    final show = pods.show(e.show);
    final key = 'episode:${e.id}';
    final report = pods.report(e.id);
    final line = under ?? episodeLine(pods, e);
    final spent = s.played || s.archived;
    final state = fetching(app, e) ?? (art ? line : report?.summary);
    final signs = [
      if (s.starred) CupertinoIcons.star_fill,
      if (app.downloads.has(key)) CupertinoIcons.arrow_down_circle_fill,
      if (pods.isQueued(e.id)) CupertinoIcons.text_append,
      if (e.isVideo) CupertinoIcons.videocam_fill,
      if (s.archived) CupertinoIcons.archivebox_fill,
      if (s.played) CupertinoIcons.checkmark_alt,
    ];
    return Container(
      padding: EdgeInsets.fromLTRB(0, 12, handle == null ? 10 : 4, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.hair, width: .5)),
      ),
      child: PickSlide(
        on: picking,
        picked: selection?.has(e) ?? false,
        leaves: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (context.isWide && onDesk) _Beside(e, menu: _menu),
            PlayDot(e, from: from),
            ?handle,
          ],
        ),
        child: Row(
          children: [
            if (art) ...[
              SizedBox(
                width: 56,
                height: 56,
                child: CoverView(
                  pods.art(show, e),
                  title: show?.title ?? e.title,
                  square: true,
                  shadow: false,
                ),
              ),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    art ? show?.title ?? line : line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.note,
                  ),
                  Text(
                    e.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(
                      fontSize: 15.5,
                      height: 1.25,
                      color: spent ? c.dim : c.ink,
                    ),
                  ),
                  if (state != null || signs.isNotEmpty)
                    Row(
                      children: [
                        if (state != null) ...[
                          Flexible(
                            child: Text(
                              state,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.note,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        for (final icon in signs)
                          Padding(
                            padding: const EdgeInsets.only(right: 5, top: 1),
                            child: Icon(icon, size: 13, color: c.dim),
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

/// A row of Up Next: to the right it goes to the top, however far it is pushed,
/// and to the left out of the line. To the bottom it goes by its menu.
class LineSwipe extends StatelessWidget {
  const LineSwipe(
    this.episode, {
    super.key,
    this.on = true,
    required this.child,
  });
  final Episode episode;
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    if (!on) return Swipe(child: child);
    return Swipe(
      right: [
        SwipeAction(CupertinoIcons.arrow_up_to_line, 'Move to Top', () {
          pods.toEnd([episode], top: true);
          // It may leave what is seen of the list.
          say(context, 'Moved to the top of Up Next');
        }),
      ],
      left: [
        SwipeAction(
          CupertinoIcons.minus_circle,
          'Remove from Up Next',
          () => pods.unqueue(episode),
        ),
      ],
      child: child,
    );
  }
}

/// What a finger finds by swiping, for a mouse.
class _Beside extends StatelessWidget {
  const _Beside(this.episode, {required this.menu});
  final Episode episode;
  final List<MenuItem> Function(BuildContext) menu;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts, c = context.colors;
    final e = episode, s = pods.state(e.id), queued = pods.isQueued(e.id);
    Widget tap(IconData icon, String label, VoidCallback onTap) => IconTap(
      icon,
      label: label,
      size: 19,
      room: 38,
      color: c.dim,
      onTap: onTap,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 12),
        queued
            ? tap(
                CupertinoIcons.minus_circle,
                'Remove from Up Next',
                () => pods.unqueue(e),
              )
            : tap(CupertinoIcons.text_insert, 'Add to Up Next', () {
                pods.queue(e, 'next');
                say(context, 'At the top of Up Next');
              }),
        tap(
          s.archived ? CupertinoIcons.tray_arrow_up : CupertinoIcons.archivebox,
          s.archived ? 'Unarchive' : 'Archive',
          () => archive(context, [e], !s.archived),
        ),
        MoreButton(color: c.dim, items: () => menu(context)),
        const SizedBox(width: 6),
      ],
    );
  }
}

/// The three lines to drag a row by.
class Handle extends StatelessWidget {
  const Handle(this.index, {super.key, this.color});
  final int index;
  final Color? color;

  @override
  Widget build(BuildContext context) => ReorderableDragStartListener(
    index: index,
    child: Semantics(
      label: 'Move',
      child: SizedBox(
        width: 40,
        height: 44,
        child: Icon(
          CupertinoIcons.line_horizontal_3,
          size: 21,
          color: color ?? context.colors.dim,
        ),
      ),
    ),
  );
}

/// Episodes one below the other; with [onMove] they can be put in order.
class EpisodeSliver extends StatelessWidget {
  const EpisodeSliver(
    this.list, {
    super.key,
    this.from,
    this.selection,
    this.art = true,
    this.onMove,
    this.menu,
    this.under,
  });
  final List<Episode> list;
  final String? from;
  final Selection? selection;
  final bool art;
  final void Function(int from, int to)? onMove;
  final List<MenuItem> Function(Episode)? menu;
  final String Function(Episode)? under;

  Widget _tile(int i, {bool handle = false}) => EpisodeTile(
    list[i],
    key: ValueKey(list[i].id),
    art: art,
    from: from,
    selection: selection,
    handle: handle ? Handle(i) : null,
    menu: menu,
    under: under?.call(list[i]),
  );

  @override
  Widget build(BuildContext context) => onMove == null
      ? SliverList.builder(
          itemCount: list.length,
          itemBuilder: (_, i) => _tile(i),
        )
      : SliverReorderableList(
          itemCount: list.length,
          onReorderItem: onMove!,
          proxyDecorator: (child, _, _) =>
              ColoredBox(color: context.colors.paper, child: child),
          itemBuilder: (_, i) => _tile(i, handle: true),
        );
}
