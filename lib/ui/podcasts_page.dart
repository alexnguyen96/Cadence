import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/choices.dart';
import '../podcasts/feed.dart';
import '../podcasts/models.dart';
import '../podcasts/podcasts.dart';
import 'eink.dart';
import 'discover_page.dart';
import 'episode_lists.dart';
import 'folder_pages.dart';
import 'podcast_pages.dart';
import 'servers.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// The line, what is new, and the shows that are followed.
class PodcastsPage extends StatefulWidget {
  const PodcastsPage({super.key});
  @override
  State<PodcastsPage> createState() => _PodcastsPageState();
}

class _PodcastsPageState extends State<PodcastsPage> {
  final _words = TextEditingController(), _shows = GlobalKey();
  late final _focus = FocusNode()..addListener(_up);

  @override
  void dispose() {
    _words.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Brings the shows to the top, or the keyboard would lie over them.
  Future<void> _up() async {
    setState(() {});
    // Once more when the keyboard is there, as it moves the page as well.
    for (final wait in const [0, 400]) {
      await Future<void>.delayed(Duration(milliseconds: wait));
      final shows = _shows.currentContext;
      if (!mounted || !_focus.hasFocus || shows == null || !shows.mounted) {
        return;
      }
      unawaited(
        Scrollable.ensureVisible(
          shows,
          duration: Duration(milliseconds: context.isEink ? 0 : 280),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  /// What the words fit, in folders too.
  List<Object> _found(Podcasts pods, String words) => [
    for (final f in pods.folders)
      if (matches(words, f.name)) f,
    for (final s in pods.shows)
      if (matches(words, '${s.title} ${s.author}')) s,
  ];

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, s = app.settings;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads, s]),
      builder: (context, _) {
        final c = context.colors, words = _words.text.trim();
        final shown = words.isEmpty ? pods.home : _found(pods, words);
        return LargePage(
          title: 'Podcasts',
          back: false,
          onRefresh: pods.refresh,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ServerSign(podcasts: true),
              MoreButton(round: true, items: () => _menu(context)),
            ],
          ),
          slivers: [
            if (pods.step case final step?)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
                  child: Text(step, style: context.note),
                ),
              ),
            if (pods.shows.isEmpty)
              SliverToBoxAdapter(
                child: Empty(
                  'Follow a podcast',
                  'Search for shows, bring an OPML file along, or sign in to '
                      'Pocket Casts to have yours here.',
                  icon: CupertinoIcons.antenna_radiowaves_left_right,
                  action: 'Discover',
                  onAction: () => push(context, const DiscoverPage()),
                ),
              ),
            // The sidebar has all of these.
            if (context.room != Room.sidebar)
              SliverList.list(
                children: [
                  NavRow(
                    'Up Next',
                    CupertinoIcons.text_insert,
                    () => push(context, const UpNextPage()),
                    count: pods.upNext.length,
                  ),
                  NavRow(
                    'New Releases',
                    CupertinoIcons.sparkles,
                    () => push(context, const NewReleases()),
                    count: pods.fresh.length,
                  ),
                  NavRow(
                    'In Progress',
                    CupertinoIcons.play_circle,
                    () => push(context, const InProgress()),
                    count: pods.begun.length,
                  ),
                  NavRow(
                    'Your Episodes',
                    CupertinoIcons.tray_full,
                    () => push(context, const YourEpisodes()),
                  ),
                  NavRow(
                    'Discover',
                    CupertinoIcons.compass,
                    () => push(context, const DiscoverPage()),
                  ),
                ],
              ),
            if (pods.shows.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SectionTitle(
                  key: _shows,
                  'Shows',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (pods.refreshing) Spinner(color: c.dim),
                      const SizedBox(width: 8),
                      Builder(
                        builder: (context) => IconTap(
                          s.showList
                              ? CupertinoIcons.list_bullet
                              : CupertinoIcons.square_grid_2x2,
                          label: 'How shows are listed',
                          size: 20,
                          room: 36,
                          onTap: () => showMenuAt(context, _layout(context)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: SearchField(
                    _words,
                    'Search Shows',
                    focus: _focus,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
              if (shown.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      'None of your shows match.',
                      style: context.note,
                    ),
                  ),
                ),
              ShowsSliver(shown),
              // Few matches do not pull the page down again.
              if (_focus.hasFocus || words.isNotEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(height: MediaQuery.sizeOf(context).height),
                ),
            ],
          ],
        );
      },
    );
  }

  List<MenuItem> _layout(BuildContext context) {
    final app = App.of(context), s = app.settings;
    return [
      MenuItem('Grid', () => s.showList = false, checked: !s.showList),
      MenuItem('List', () => s.showList = true, checked: s.showList),
      for (final (i, o) in ShowOrder.values.indexed)
        MenuItem(
          o.label,
          () => o == ShowOrder.custom
              ? unawaited(arrangeShows(context))
              : s.showOrder = o,
          checked: s.showOrder == o,
          apart: i == 0,
        ),
      for (final (i, b) in Badges.values.indexed)
        MenuItem(
          switch (b) {
            Badges.off => 'No Badges',
            Badges.latest => 'Badge for the Latest',
            Badges.unplayed => 'Badges with Counts',
          },
          () => s.badges = b,
          checked: s.badges == b,
          apart: i == 0,
        ),
    ];
  }

  List<MenuItem> _menu(BuildContext context) {
    final pods = App.of(context).podcasts;
    return [
      if (pods.shows.isNotEmpty)
        MenuItem(
          'New Folder…',
          () => editFolder(context),
          icon: CupertinoIcons.folder_badge_plus,
        ),
      MenuItem(
        'Add by Address…',
        () async {
          final url = await ask(
            context,
            'Add a Podcast',
            hint: 'https://…/feed.xml',
            action: 'Find',
          );
          if (url == null || url.isEmpty) return;
          try {
            final show = await pods.fromFeed(url);
            if (context.mounted) await push(context, ShowScreen(show));
          } catch (e) {
            if (context.mounted) say(context, '$e');
          }
        },
        icon: CupertinoIcons.link,
        apart: true,
      ),
      MenuItem('Import OPML…', () async {
        final f = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: const ['opml', 'xml'],
        );
        if (f == null) return;
        try {
          final n = await pods.importOpml(
            utf8.decode(await f.readAsBytes(), allowMalformed: true),
          );
          if (context.mounted) say(context, '${plural(n, 'show')} added');
        } catch (e) {
          if (context.mounted) say(context, 'This is not an OPML file.');
        }
      }, icon: CupertinoIcons.square_arrow_down),
      if (pods.shows.isNotEmpty)
        MenuItem('Export OPML…', () async {
          await FilePicker.saveFile(
            fileName: 'Cadence Podcasts.opml',
            bytes: utf8.encode(writeOpml(pods.shows)),
            mimeType: 'text/x-opml',
          );
        }, icon: CupertinoIcons.square_arrow_up),
      MenuItem(
        'Look for New Episodes',
        () => pods.refresh(),
        icon: CupertinoIcons.refresh,
      ),
      MenuItem(
        'Settings',
        () => openSettings(context),
        icon: CupertinoIcons.gear,
        apart: true,
      ),
    ];
  }
}

/// A row that leads to a list.
class NavRow extends StatelessWidget {
  const NavRow(this.title, this.icon, this.onTap, {super.key, this.count});
  final String title;
  final IconData icon;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: 20),
        child: Container(
          padding: const EdgeInsets.fromLTRB(0, 12, 20, 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.hair, width: .5)),
          ),
          child: Row(
            children: [
              SizedBox(width: 34, child: Icon(icon, size: 21, color: c.ink)),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.label,
                ),
              ),
              if (count != null) Text('$count', style: context.note),
              const SizedBox(width: 8),
              Icon(CupertinoIcons.chevron_right, size: 15, color: c.dim),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows and folders, as a grid of their art or as a list.
class ShowsSliver extends StatelessWidget {
  const ShowsSliver(this.list, {super.key});
  final List<Object> list;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    if (app.settings.showList) {
      return SliverList.builder(
        itemCount: list.length,
        itemBuilder: (context, i) => switch (list[i]) {
          final Show s => ShowRow(s, follow: false),
          final x => _FolderRow(x as Folder),
        },
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      sliver: SliverLayoutBuilder(
        builder: (context, box) {
          final w = box.crossAxisExtent;
          final n = w < 560 ? 3 : (w / 150).floor();
          final tile = (w - 14 * (n - 1)) / n;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: n,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              mainAxisExtent: tile,
            ),
            itemCount: list.length,
            itemBuilder: (context, i) {
              final x = list[i];
              final waiting = x is Show
                  ? pods.badge(x)
                  : pods
                        .showsIn(x as Folder)
                        .fold(0, (n, s) => n + pods.badge(s));
              return Builder(
                builder: (context) => Tap(
                  label: [
                    x is Show ? x.title : 'Folder ${(x as Folder).name}',
                    if (waiting > 0) '$waiting unplayed',
                  ].join(', '),
                  onTap: () => push(
                    context,
                    x is Show ? ShowScreen(x) : FolderPage((x as Folder).id),
                  ),
                  onLongPress: () => showMenuAt(
                    context,
                    x is Show
                        ? showMenu(context, x)
                        : [
                            MenuItem(
                              'Edit…',
                              () => editFolder(context, x as Folder),
                              icon: CupertinoIcons.pencil,
                            ),
                          ],
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    fit: StackFit.expand,
                    children: [
                      x is Show
                          ? CoverView(
                              pods.art(x),
                              title: x.title,
                              square: true,
                              radius: 6,
                            )
                          : FolderFace(x as Folder),
                      if (waiting > 0)
                        Positioned(right: -6, top: -6, child: Badge(waiting)),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// The first four of a folder's shows, and its name.
class FolderFace extends StatelessWidget {
  const FolderFace(this.folder, {super.key, this.small = false});
  final Folder folder;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts, c = context.colors;
    final shows = pods.showsIn(folder);
    Widget cell(int i) => Expanded(
      child: Padding(
        padding: EdgeInsets.all(small ? 1 : 2),
        child: i < shows.length
            ? CoverView(
                pods.art(shows[i]),
                title: shows[i].title,
                square: true,
                shadow: false,
                radius: small ? 1 : 3,
              )
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: c.eink ? null : c.ink.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(small ? 1 : 3),
                ),
              ),
      ),
    );
    return Container(
      padding: EdgeInsets.fromLTRB(5, 5, 5, small ? 5 : 4),
      decoration: BoxDecoration(
        color: c.fill,
        border: c.edge,
        borderRadius: BorderRadius.circular(small ? 4 : 6),
      ),
      child: Column(
        children: [
          Expanded(
            child: AspectRatio(
              aspectRatio: 1,
              child: Column(
                children: [
                  Expanded(child: Row(children: [cell(0), cell(1)])),
                  Expanded(child: Row(children: [cell(2), cell(3)])),
                ],
              ),
            ),
          ),
          if (!small)
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text(
                folder.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.note.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow(this.folder);
  final Folder folder;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts, shows = pods.showsIn(folder);
    final waiting = shows.fold(0, (n, s) => n + pods.badge(s));
    return Tap(
      onTap: () => push(context, FolderPage(folder.id)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: FolderFace(folder, small: true),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(fontSize: 16),
                  ),
                  Text(plural(shows.length, 'show'), style: context.note),
                ],
              ),
            ),
            if (waiting > 0) Badge(waiting),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: context.colors.dim,
            ),
          ],
        ),
      ),
    );
  }
}
