import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/choices.dart';
import '../podcasts/models.dart';
import '../podcasts/pocketcasts.dart';
import '../podcasts/podcasts.dart';
import 'eink.dart';
import 'book_page.dart' show LongText;
import 'episodes.dart';
import 'home.dart';
import 'show_settings.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> openLink(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

/// Follows a show, or stops, without leaving the list it is in.
class FollowTap extends StatefulWidget {
  const FollowTap(this.show, {super.key});
  final Show show;
  @override
  State<FollowTap> createState() => _FollowTapState();
}

class _FollowTapState extends State<FollowTap> {
  bool _busy = false;

  Future<void> _press(Podcasts pods, bool follows) async {
    setState(() => _busy = true);
    await follow(context, widget.show, !follows);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    return ListenableBuilder(
      listenable: pods,
      builder: (context, _) {
        final on = pods.followsShow(widget.show);
        return _busy
            ? const SizedBox(width: 44, child: Spinner())
            : IconTap(
                on ? CupertinoIcons.checkmark : CupertinoIcons.plus_circle,
                label: on
                    ? 'Stop following ${widget.show.title}'
                    : 'Follow ${widget.show.title}',
                size: on ? 18 : 23,
                color: on ? context.colors.dim : null,
                onTap: () => _press(pods, on),
              );
      },
    );
  }
}

Future<void> follow(BuildContext context, Show show, bool on) async {
  final pods = App.of(context).podcasts;
  if (!on) {
    final mine = pods.shows
        .where((s) => s.id == show.id || s.feed != null && s.feed == show.feed)
        .firstOrNull;
    if (mine == null) return;
    if (await confirm(
      context,
      'Stop following ${mine.title}?',
      'Its settings are forgotten. Downloads and what you heard stay.',
      'Unfollow',
    )) {
      pods.unfollow(mine);
    }
    return;
  }
  try {
    await pods.follow(show);
  } catch (e) {
    if (context.mounted) say(context, '$e');
  }
}

/// A show in a list.
class ShowRow extends StatelessWidget {
  const ShowRow(this.show, {super.key, this.rank, this.follow = true});
  final Show show;
  final int? rank;

  /// Off among the shows that are followed anyway.
  final bool follow;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    final waiting = follow ? 0 : pods.badge(show);
    return Tap(
      onTap: () => push(context, ShowScreen(show)),
      onLongPress: follow
          ? null
          : () => showMenuAt(context, showMenu(context, show)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: CoverView(
                pods.art(show),
                title: show.title,
                square: true,
                shadow: false,
              ),
            ),
            if (rank != null)
              SizedBox(
                width: 40,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: context.section.copyWith(fontSize: 19),
                ),
              )
            else
              const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    show.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(fontSize: 16),
                  ),
                  Text(
                    show.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.note,
                  ),
                ],
              ),
            ),
            if (follow)
              FollowTap(show)
            else ...[
              if (waiting > 0) Badge(waiting),
              const SizedBox(width: 8),
              Icon(
                CupertinoIcons.chevron_right,
                size: 15,
                color: context.colors.dim,
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }
}

/// How many episodes wait; a dot when only the newest counts.
class Badge extends StatelessWidget {
  const Badge(this.count, {super.key});
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dot = App.of(context).settings.badges == Badges.latest;
    return Container(
      height: dot ? 13 : 20,
      constraints: BoxConstraints(minWidth: dot ? 13 : 20),
      padding: EdgeInsets.symmetric(horizontal: dot ? 0 : 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.ink,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.paper, width: 1.5),
      ),
      child: dot
          ? null
          : Text(
              count > 999 ? '999+' : '$count',
              style: context.note.copyWith(
                fontSize: 11,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: c.paper,
              ),
            ),
    );
  }
}

/// What holding a followed show offers.
List<MenuItem> showMenu(BuildContext context, Show show) {
  final pods = App.of(context).podcasts;
  List<Episode> waiting() => [
    for (final e in pods.pageNow(show.id)?.episodes ?? const <Episode>[])
      if (!pods.state(e.id).played && !pods.state(e.id).archived) e,
  ];
  return [
    MenuItem('Play Newest', () {
      final e = pods.pageNow(show.id)?.episodes.firstOrNull;
      if (e != null) {
        unawaited(
          App.of(context).player.playEpisode(e, from: 'show:${show.id}'),
        );
      }
    }, icon: CupertinoIcons.play),
    MenuItem(
      'Mark All as Played',
      () => markPlayed(context, waiting(), true),
      icon: CupertinoIcons.checkmark_circle,
    ),
    if (show.source == ShowSource.pocketcasts || show.link.isNotEmpty)
      MenuItem(
        'Share…',
        () => shareText(
          context,
          show.source == ShowSource.pocketcasts
              ? PocketCasts.linkTo(show)
              : show.link,
        ),
        icon: CupertinoIcons.share,
      ),
    MenuItem(
      'Settings…',
      () => showPages(context, ShowSettings(show)),
      icon: CupertinoIcons.gear,
      apart: true,
    ),
    if (show.source != ShowSource.server)
      MenuItem(
        'Unfollow…',
        () => follow(context, show, false),
        icon: CupertinoIcons.minus_circle,
        destructive: true,
      ),
  ];
}

/// A show and its episodes.
class ShowScreen extends StatefulWidget {
  const ShowScreen(this.show, {super.key});
  final Show show;
  @override
  State<ShowScreen> createState() => _ShowScreenState();
}

class _ShowScreenState extends State<ShowScreen> {
  Show? _show;
  String? _problem;
  bool _asked = false, _busy = false;
  (double, int)? _rating;
  final _text = TextEditingController();
  final _selection = Selection();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
    unawaited(_rate());
    unawaited(App.of(context).podcasts.sharpen(widget.show));
  }

  @override
  void dispose() {
    _text.dispose();
    _selection.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final pods = App.of(context).podcasts;
    try {
      final p = await pods.page(widget.show);
      if (mounted) setState(() => _show = p.show);
      // What was kept shows at once; what is new follows.
      final fresh = await pods.page(widget.show, fresh: true);
      if (mounted) setState(() => _show = fresh.show);
    } catch (e) {
      if (mounted && _show == null) setState(() => _problem = '$e');
    }
  }

  Future<void> _rate() async {
    if (widget.show.source != ShowSource.pocketcasts) return;
    try {
      final r = await App.of(context).podcasts.pocketCasts
          .rating(widget.show.id);
      if (mounted && r.$2 > 0) setState(() => _rating = r);
    } catch (_) {
      // It is only a number.
    }
  }

  Future<void> _follow(Show show, bool follows) async {
    setState(() => _busy = true);
    await follow(context, show, !follows);
    if (mounted) setState(() => _busy = false);
  }

  /// Headings, as text, with the episodes under each.
  List<Object> _grouped(Podcasts pods, List<Episode> list, Grouping by) {
    String of(Episode e) {
      final s = pods.state(e.id);
      return switch (by) {
        Grouping.downloaded =>
          pods.isDownloaded(e.id) ? 'Downloaded' : 'Not Downloaded',
        Grouping.unplayed =>
          s.played
              ? 'Played'
              : s.isPartly
              ? 'In Progress'
              : 'Unplayed',
        Grouping.season => e.season > 0 ? 'Season ${e.season}' : 'No Season',
        Grouping.starred => s.starred ? 'Starred' : 'Not Starred',
        Grouping.none => '',
      };
    }

    const first = ['Downloaded', 'In Progress', 'Unplayed', 'Starred'];
    final groups = {for (final n in first) n: <Episode>[]};
    for (final e in list) {
      (groups[of(e)] ??= []).add(e);
    }
    return [
      for (final g in groups.entries)
        if (g.value.isNotEmpty) ...[if (g.key.isNotEmpty) g.key, ...g.value],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads, _selection]),
      builder: (context, _) {
        final show = _show ?? widget.show, c = context.colors;
        final wide = onDesk && context.isWide, gutter = gutterOf(context);
        final follows = pods.followsShow(show), prefs = pods.prefs(show.id);
        final all = pods.pageNow(show.id)?.episodes ?? const <Episode>[];
        final q = _text.text.trim();
        final list = q.isEmpty
            ? pods.shown(show.id)
            : Podcasts.sorted([
                for (final e in all)
                  if (matches(q, e.title)) e,
              ], prefs.order);
        final rows = q.isEmpty
            ? _grouped(pods, list, prefs.group)
            : list.cast<Object>();
        final away = prefs.showArchived || q.isNotEmpty
            ? 0
            : all.length - list.length;
        return CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            previousPageTitle: 'Back',
            automaticBackgroundVisibility: true,
            transitionBetweenRoutes: false,
            backgroundColor: c.paper.withValues(alpha: .9),
            border: null,
            trailing: MoreButton(
              round: true,
              items: () => _menu(pods, show, list, all),
            ),
          ),
          child: WithFooter(
            footer: _selection.on ? SelectionBar(_selection, list) : null,
            child: CustomScrollView(
              primary: onDesk ? true : null,
              slivers: guttered(gutter, [
                SliverSafeArea(
                  bottom: false,
                  sliver: SliverList.list(
                    children: [
                      const SizedBox(height: 14),
                      if (wide)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 0, 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox.square(
                                dimension: 216,
                                child: CoverView(
                                  pods.art(show, null, true),
                                  title: show.title,
                                  square: true,
                                  radius: 8,
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _head(show, follows, wide: true),
                                    if (show.about.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 8),
                                        child: LongText(
                                          plain(show.about),
                                          lines: 3,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else ...[
                        SizedBox(
                          height: 200,
                          child: CoverView(
                            pods.art(show, null, true),
                            title: show.title,
                            square: true,
                            radius: 8,
                          ),
                        ),
                        _head(show, follows),
                        if (show.about.isNotEmpty)
                          LongText(plain(show.about), lines: 3),
                      ],
                      if (all.length > 20)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                          child: SearchField(
                            _text,
                            'Search Episodes',
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      SectionTitle(
                        q.isEmpty
                            ? 'Episodes'
                            : plural(list.length, 'match', 'matches'),
                        top: 18,
                        trailing: all.length < 2
                            ? null
                            : Builder(
                                builder: (context) => Tap(
                                  label: 'Order',
                                  minSize: 32,
                                  onTap: () => showMenuAt(
                                    context,
                                    _orders(pods, show.id, prefs),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        prefs.order.label,
                                        style: context.note,
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        CupertinoIcons.arrow_up_arrow_down,
                                        size: 13,
                                        color: c.dim,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                      if (all.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(36),
                          child: Center(
                            child: _problem == null && _show == null
                                ? const Spinner()
                                : Text(
                                    _problem ?? 'No episodes yet.',
                                    textAlign: TextAlign.center,
                                    style: context.small.copyWith(color: c.dim),
                                  ),
                          ),
                        ),
                    ],
                  ),
                ),
                SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) => switch (rows[i]) {
                    final Episode e => EpisodeTile(
                      e,
                      key: ValueKey(e.id),
                      art: false,
                      from: 'show:${show.id}',
                      selection: _selection,
                    ),
                    final title => Padding(
                      padding: EdgeInsets.fromLTRB(20, i == 0 ? 0 : 22, 20, 6),
                      child: Text(
                        '$title',
                        style: context.note.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  },
                ),
                if (away > 0)
                  SliverToBoxAdapter(
                    child: Tap(
                      padding: const EdgeInsets.all(18),
                      onTap: () =>
                          pods.choose(show.id, Pref.showArchived, true),
                      child: Text(
                        'Show $away archived',
                        style: context.small.copyWith(color: c.dim),
                      ),
                    ),
                  ),
                const SliverSafeArea(
                  top: false,
                  sliver: SliverPadding(padding: EdgeInsets.only(bottom: 24)),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _head(Show show, bool follows, {bool wide = false}) {
    final align = wide ? TextAlign.left : TextAlign.center;
    final c = context.colors;
    final about = [
      if (show.category.isNotEmpty) show.category,
      if (_rating case final r?)
        '★ ${r.$1.toStringAsFixed(1)} (${thousands(r.$2)})',
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(28, wide ? 2 : 20, 28, 16),
      child: Column(
        crossAxisAlignment: wide
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Text(
            show.title,
            textAlign: align,
            style: context.headline.copyWith(fontSize: wide ? 30 : 25),
          ),
          const SizedBox(height: 3),
          Text(
            show.author,
            textAlign: align,
            style: context.small.copyWith(color: c.dim),
          ),
          if (about.isNotEmpty)
            Tap(
              padding: const EdgeInsets.only(top: 5),
              onTap: _rating == null
                  ? null
                  : () => showSheet<void>(
                      context,
                      (_) => RateSheet(show),
                      height: .42,
                    ),
              child: Text(about.join('  '), style: context.note),
            ),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (show.source != ShowSource.server)
                PillButton(
                  follows ? 'Following' : 'Follow',
                  icon: follows
                      ? CupertinoIcons.checkmark
                      : CupertinoIcons.plus,
                  quiet: follows,
                  busy: _busy,
                  onTap: () => _follow(show, follows),
                ),
              if (follows) ...[
                const SizedBox(width: 10),
                Tap(
                  label: 'Settings for this show',
                  onTap: () => showPages(context, ShowSettings(show)),
                  child: Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: c.fill,
                      border: c.edge,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(CupertinoIcons.gear, size: 21, color: c.ink),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  List<MenuItem> _orders(Podcasts pods, String id, ShowPrefs prefs) => [
    for (final o in EpisodeOrder.shown)
      MenuItem(
        o.label,
        () => pods.choose(id, Pref.order, o.index),
        checked: prefs.order == o,
      ),
    for (final g in Grouping.values)
      MenuItem(
        g == Grouping.none ? 'No Groups' : 'Group by ${g.label}',
        () => pods.choose(id, Pref.group, g.index),
        checked: prefs.group == g,
        apart: g == Grouping.none,
      ),
  ];

  List<MenuItem> _menu(
    Podcasts pods,
    Show show,
    List<Episode> list,
    List<Episode> all,
  ) {
    final prefs = pods.prefs(show.id);
    final played = [
      for (final e in list)
        if (pods.state(e.id).played && !pods.state(e.id).archived) e,
    ];
    final unplayed = [
      for (final e in list)
        if (!pods.state(e.id).played) e,
    ];
    return [
      if (list.isNotEmpty)
        MenuItem(
          'Select Episodes',
          _selection.start,
          icon: CupertinoIcons.checkmark_circle,
        ),
      if (unplayed.isNotEmpty)
        MenuItem('Mark All as Played', () async {
          if (await confirm(
                context,
                'Mark ${plural(unplayed.length, 'episode')} as played?',
                'All of ${show.title} that is listed here.',
                'Mark as Played',
              ) &&
              mounted) {
            markPlayed(context, unplayed, true);
          }
        }, icon: CupertinoIcons.checkmark_alt),
      if (played.isNotEmpty)
        MenuItem(
          'Archive All Played',
          () => pods.archive(played, true),
          icon: CupertinoIcons.archivebox,
        ),
      if (all.any((e) => pods.state(e.id).archived))
        MenuItem(
          prefs.showArchived ? 'Hide Archived' : 'Show Archived',
          () => pods.choose(show.id, Pref.showArchived, !prefs.showArchived),
          icon: prefs.showArchived
              ? CupertinoIcons.eye_slash
              : CupertinoIcons.eye,
        ),
      if (show.source == ShowSource.pocketcasts || show.link.isNotEmpty)
        MenuItem(
          'Share…',
          () => shareText(
            context,
            show.source == ShowSource.pocketcasts
                ? PocketCasts.linkTo(show)
                : show.link,
          ),
          icon: CupertinoIcons.share,
          apart: true,
        ),
      if (show.link.isNotEmpty)
        MenuItem(
          'Open Website',
          () => openLink(show.link),
          icon: CupertinoIcons.globe,
        ),
      if (show.support.isNotEmpty)
        MenuItem(
          'Support the Show',
          () => openLink(show.support),
          icon: CupertinoIcons.heart,
        ),
      if (pods.followsShow(show))
        MenuItem(
          'Settings…',
          () => showPages(context, ShowSettings(show)),
          icon: CupertinoIcons.gear,
          apart: true,
        ),
    ];
  }
}

/// Stars for a show, given on Pocket Casts.
class RateSheet extends StatefulWidget {
  const RateSheet(this.show, {super.key});
  final Show show;
  @override
  State<RateSheet> createState() => _RateSheetState();
}

class _RateSheetState extends State<RateSheet> {
  int _stars = 0;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = App.of(context).podcasts.pocketCasts;
    if (_asked || !p.isSignedIn) return;
    _asked = true;
    unawaited(
      p.myRating(widget.show.id).then((n) {
        if (mounted && _stars == 0) setState(() => _stars = n);
      }, onError: (_) {}),
    );
  }

  Future<void> _give(int n) async {
    final before = _stars;
    setState(() => _stars = n);
    try {
      await App.of(context).podcasts.pocketCasts.rate(widget.show.id, n);
    } catch (e) {
      if (!mounted) return;
      setState(() => _stars = before);
      say(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = App.of(context).podcasts.pocketCasts.isSignedIn;
    return Column(
      children: [
        const SheetBar('Rate This Show'),
        const SizedBox(height: 18),
        Text(
          widget.show.title,
          textAlign: TextAlign.center,
          style: context.section,
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 1; i <= 5; i++)
              IconTap(
                i <= _stars ? CupertinoIcons.star_fill : CupertinoIcons.star,
                label: plural(i, 'star'),
                size: 32,
                room: 52,
                onTap: signedIn ? () => _give(i) : null,
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(40, 16, 40, 0),
          child: Text(
            signedIn
                ? 'Goes to Pocket Casts, which takes ratings once you have '
                      'heard a little of the show.'
                : 'Sign in to Pocket Casts in Settings to rate it too.',
            textAlign: TextAlign.center,
            style: context.note.copyWith(height: 1.4),
          ),
        ),
      ],
    );
  }
}

/// An episode with its notes.
class EpisodePage extends StatelessWidget {
  const EpisodePage(this.episode, {super.key, this.from});
  final Episode episode;

  /// The list to go on with, see Podcasts.listOf.
  final String? from;

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    navigationBar: CupertinoNavigationBar(
      previousPageTitle: 'Back',
      automaticBackgroundVisibility: true,
      transitionBetweenRoutes: false,
      backgroundColor: context.colors.paper.withValues(alpha: .9),
      border: null,
      trailing: MoreButton(
        round: true,
        items: () => episodeMenu(context, episode),
      ),
    ),
    child: Builder(
      builder: (context) => _EpisodeBody(
        episode,
        from: from,
        primary: onDesk ? true : null,
        padding: EdgeInsets.fromLTRB(
          20 + gutterOf(context, most: 800),
          MediaQuery.paddingOf(context).top + 58,
          20 + gutterOf(context, most: 800),
          MediaQuery.paddingOf(context).bottom + 32,
        ),
      ),
    ),
  );
}

/// The same on a sheet, for the lists inside the player.
Future<void> showEpisode(BuildContext context, Episode e) => showSheet<void>(
  context,
  (context) => Column(
    children: [
      SheetBar(
        'Episode',
        leading: MoreButton(round: true, items: () => episodeMenu(context, e)),
      ),
      Expanded(
        child: _EpisodeBody(
          e,
          onSheet: true,
          padding: EdgeInsets.fromLTRB(
            20,
            8,
            20,
            MediaQuery.paddingOf(context).bottom + 32,
          ),
        ),
      ),
    ],
  ),
);

/// What an episode is about, and what can be done with it.
class _EpisodeBody extends StatefulWidget {
  const _EpisodeBody(
    this.episode, {
    this.from,
    this.onSheet = false,
    this.primary,
    required this.padding,
  });
  final Episode episode;
  final String? from;

  /// It lies on top of the player.
  final bool onSheet;
  final bool? primary;
  final EdgeInsets padding;
  @override
  State<_EpisodeBody> createState() => _EpisodeBodyState();
}

class _EpisodeBodyState extends State<_EpisodeBody> {
  late Episode _e = widget.episode;
  bool _asked = false, _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(
      App.of(context).podcasts.full(_e).then((e) {
        if (mounted) {
          setState(() {
            _e = e;
            _ready = true;
          });
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, p = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads, p]),
      builder: (context, _) {
        final c = context.colors, show = pods.show(_e.show);
        final s = pods.state(_e.id), now = p.isNow(_e.id);
        final key = 'episode:${_e.id}';
        final kept = app.downloads.has(key), on = app.downloads.progress(key);
        final report = pods.report(_e.id), step = pods.steps[_e.id];
        final notes = plain(_e.notes);
        final needed = app.settings.findsAds;
        final facts = [
          episodeLine(pods, _e),
          if (_e.season > 0 && _e.number > 0)
            'Season ${_e.season}, episode ${_e.number}'
          else if (_e.number > 0)
            'Episode ${_e.number}',
          if (_e.size > 0) bytes(_e.size),
        ];
        return ListView(
          primary: widget.primary,
          padding: widget.padding,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 92,
                  height: 92,
                  child: CoverView(
                    pods.art(show, _e),
                    title: show?.title ?? _e.title,
                    square: true,
                    radius: 6,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final f in facts) Text(f, style: context.note),
                      if (show != null)
                        Tap(
                          onTap: () => widget.onSheet
                              ? Home.openOver(ShowScreen(show))
                              : push(context, ShowScreen(show)),
                          child: Text(
                            show.title,
                            maxLines: 2,
                            style: context.strong,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(_e.title, style: context.headline.copyWith(fontSize: 25)),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: PillButton(
                    now && p.playing
                        ? 'Pause'
                        : s.isPartly
                        ? 'Continue'
                        : 'Play',
                    icon: now && p.playing
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    wide: true,
                    onTap: () {
                      if (now) return unawaited(p.toggle());
                      // The player beneath is what to see next.
                      if (widget.onSheet) Navigator.pop(context);
                      unawaited(p.playEpisode(_e, from: widget.from));
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: PillButton(
                    on != null
                        ? step != null || on >= 1
                              ? 'Checking'
                              : '${(on * 100).round()}%'
                        : kept
                        ? 'Downloaded'
                        : 'Download',
                    icon: kept
                        ? CupertinoIcons.checkmark
                        : CupertinoIcons.cloud_download,
                    sign: on == null
                        ? null
                        : FetchRing(
                            on,
                            busy: on >= 1 || step != null,
                            size: 21,
                          ),
                    quiet: true,
                    wide: true,
                    onTap: on != null
                        ? () => app.downloads.stop(key)
                        : kept
                        ? () => showSheet<void>(
                            context,
                            (_) => AdSheet(_e),
                            height: .7,
                          )
                        : () => fetchEpisode(context, _e),
                  ),
                ),
              ],
            ),
            if (!now) _InLine(_e),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconTap(
                    s.starred ? CupertinoIcons.star_fill : CupertinoIcons.star,
                    label: s.starred ? 'Remove star' : 'Star',
                    size: 22,
                    onTap: () => pods.star(_e, !s.starred),
                  ),
                  IconTap(
                    s.played
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.checkmark_circle,
                    label: s.played ? 'Mark as unplayed' : 'Mark as played',
                    size: 22,
                    onTap: () => markPlayed(context, [_e], !s.played),
                  ),
                  IconTap(
                    s.archived
                        ? CupertinoIcons.archivebox_fill
                        : CupertinoIcons.archivebox,
                    label: s.archived ? 'Unarchive' : 'Archive',
                    size: 22,
                    onTap: () => archive(context, [_e], !s.archived),
                  ),
                  if (addressOf(pods, _e) case final address?)
                    Builder(
                      builder: (context) => IconTap(
                        CupertinoIcons.share,
                        label: 'Share',
                        size: 22,
                        onTap: () =>
                            shareText(context, '${_e.title}\n$address'),
                      ),
                    ),
                ],
              ),
            ),
            if (report != null || step != null || needed && !kept && on == null)
              Tap(
                onTap: () => report == null && step == null
                    ? fetchEpisode(context, _e)
                    : showSheet<void>(context, (_) => AdSheet(_e), height: .7),
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      Icon(CupertinoIcons.scissors, size: 17, color: c.dim),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          step ?? report?.summary ?? pods.downloadLabel,
                          style: context.small.copyWith(color: c.dim),
                        ),
                      ),
                      Icon(
                        CupertinoIcons.chevron_right,
                        size: 14,
                        color: c.dim,
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 22),
            if (notes.isNotEmpty)
              NotesText(notes, onTime: (t) => p.playEpisode(_e, at: t))
            else if (!_ready)
              const Spinner()
            else
              Text('This episode has no notes.', style: context.note),
          ],
        );
      },
    );
  }
}

/// Where an episode is in Up Next, and where it could be.
class _InLine extends StatelessWidget {
  const _InLine(this.episode);
  final Episode episode;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, e = episode;
    final line = [
      for (final n in pods.upNext)
        if (!app.player.isNow(n.id)) n.id,
    ];
    final at = line.indexOf(e.id);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (final (i, b)
                  in (at < 0
                          ? [
                              _Place(
                                CupertinoIcons.text_insert,
                                'Play Next',
                                () => pods.queue(e, 'next'),
                              ),
                              _Place(
                                CupertinoIcons.text_append,
                                'Play Last',
                                () => pods.queue(e, 'last'),
                              ),
                            ]
                          : [
                              _Place(
                                CupertinoIcons.arrow_up_to_line,
                                'To Top',
                                at == 0
                                    ? null
                                    : () => pods.toEnd([e], top: true),
                              ),
                              _Place(
                                CupertinoIcons.arrow_down_to_line,
                                'To Bottom',
                                at == line.length - 1
                                    ? null
                                    : () => pods.toEnd([e], top: false),
                              ),
                              _Place(
                                CupertinoIcons.minus_circle,
                                'Remove',
                                () => pods.unqueue(e),
                                label: 'Remove from Up Next',
                              ),
                            ])
                      .indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: b),
              ],
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              at < 0
                  ? 'Not in Up Next'
                  : 'Number ${at + 1} of ${line.length} in Up Next',
              textAlign: TextAlign.center,
              style: context.note,
            ),
          ),
        ],
      ),
    );
  }
}

/// A button with its name under the icon.
class _Place extends StatelessWidget {
  const _Place(this.icon, this.text, this.onTap, {this.label});
  final IconData icon;
  final String text;
  final String? label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, ink = onTap == null ? c.dim : c.ink;
    return Tap(
      label: label ?? text,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Container(
          height: 58,
          width: double.infinity,
          decoration: BoxDecoration(
            color: c.fill,
            border: c.edge,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: ink),
              const SizedBox(height: 4),
              Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.note.copyWith(fontSize: 12, color: ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Notes whose addresses open, and whose times play from there.
class NotesText extends StatefulWidget {
  const NotesText(
    this.text, {
    super.key,
    required this.onTime,
    this.color,
    this.weight,
  });
  final String text;
  final ValueChanged<double> onTime;
  final Color? color;
  final FontWeight? weight;
  @override
  State<NotesText> createState() => _NotesTextState();
}

class _NotesTextState extends State<NotesText> {
  static final _links = RegExp(
    r'(https?://[^\s<>()]+[^\s<>().,;:!?])|(?<![\d:])(\d{1,2}(?::\d\d){1,2})(?![\d:])',
  );
  final _taps = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in _links.allMatches(widget.text)) {
      spans.add(TextSpan(text: widget.text.substring(at, m.start)));
      at = m.end;
      final tap = TapGestureRecognizer();
      _taps.add(tap);
      tap.onTap = () {
        if (m[1] case final url?) {
          unawaited(openLink(url));
        } else {
          widget.onTime(
            m[2]!.split(':').fold(0, (n, p) => n * 60 + int.parse(p)),
          );
        }
      };
      spans.add(
        TextSpan(
          text: m[0],
          recognizer: tap,
          style: const TextStyle(decoration: TextDecoration.underline),
        ),
      );
    }
    spans.add(TextSpan(text: widget.text.substring(at)));
    return Text.rich(
      TextSpan(children: spans),
      style: context.body.copyWith(
        fontSize: 16,
        height: 1.45,
        color: widget.color,
        fontWeight: widget.weight,
      ),
    );
  }
}

/// What the check for ads found, stretch by stretch.
class AdSheet extends StatelessWidget {
  const AdSheet(this.episode, {super.key});
  final Episode episode;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, p = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads]),
      builder: (context, _) {
        final own = pods.report(episode.id), step = pods.steps[episode.id];
        final r = own ?? pods.streamed[episode.id];
        final kept = app.downloads.has('episode:${episode.id}');
        final skips = [
          for (final s in r?.skips ?? const <Skip>[])
            if (s.kind != 'slot') s,
        ];
        return Column(
          children: [
            const SheetBar('Ads in This Episode'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(top: 8, bottom: 40),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
                    child: Text(
                      step ??
                          (r == null
                              ? 'This episode was not checked.'
                              : own == null
                              ? '${r.sponsors} while streaming. To skip '
                                    'inserted ads too, download the full '
                                    'episode first.'
                              : '${r.summary}. Nothing is cut from the file, '
                                    'so tap a stretch to hear it.'),
                      style: context.small.copyWith(
                        color: context.colors.dim,
                        height: 1.4,
                      ),
                    ),
                  ),
                  if (skips.isNotEmpty)
                    Group(
                      children: [
                        for (final s in skips)
                          GroupRow(
                            s.piece.one,
                            about: s.why,
                            value: '${clock(s.from)}–${clock(s.to)}',
                            chevron: false,
                            onTap: () => p.playEpisode(episode, at: s.from),
                          ),
                      ],
                    ),
                  if (r != null && r.sources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
                      child: Text(
                        'Checked with: ${r.sources.join(', ')}.',
                        style: context.note.copyWith(height: 1.4),
                      ),
                    ),
                  if (!kept)
                    Group(
                      children: [
                        GroupRow(
                          pods.downloadLabel,
                          chevron: false,
                          onTap: () => fetchEpisode(context, episode),
                        ),
                      ],
                    )
                  else
                    Group(
                      children: [
                        GroupRow(
                          'Check Again',
                          chevron: false,
                          onTap: step != null
                              ? null
                              : () => pods.checkAgain(episode).catchError((
                                  Object e,
                                ) {
                                  if (context.mounted) say(context, '$e');
                                }),
                        ),
                        GroupRow(
                          'Remove Download',
                          destructive: true,
                          onTap: () {
                            unawaited(pods.removeDownload(episode));
                            Navigator.pop(context);
                          },
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
