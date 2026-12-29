import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../podcasts/models.dart' show Episode;
import '../servers/server.dart' show CoverSource;
import 'book_page.dart';
import 'book_views.dart';
import 'covers.dart';
import 'eink.dart';
import 'episodes.dart';
import 'home.dart';
import 'library_page.dart';
import 'player.dart';
import 'podcast_pages.dart';
import 'reader.dart';
import 'servers.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// What to go on with, and what to read next.
class ReadingNow extends StatelessWidget {
  const ReadingNow({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return WhileSeen(
      listenable: Listenable.merge([lib, app.settings, app.podcasts]),
      builder: (context) {
        const lens = Lens();
        Book? first(Section s) => lib.sections.books(s, lens).firstOrNull;
        // What to go on with: the next episode, and the last book of each kind.
        final next = app.podcasts.upNext.firstOrNull;
        final heard = first(Section.listening), read = first(Section.reading);
        final current = [
          if (next != null) _Current.episode(app, next),
          if (heard != null) _Current.book(app, heard),
          if (read != null) _Current.book(app, read),
        ];
        return LargePage(
          title: 'Home',
          back: false,
          onRefresh: app.refresh,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ServerSign(),
              IconTap(
                CupertinoIcons.person_crop_circle,
                label: 'Settings',
                size: 28,
                onTap: () => openSettings(context),
              ),
            ],
          ),
          slivers: [
            SliverList.list(
              children: [
                if (current.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 7),
                    child: Text('Current', style: context.section),
                  ),
                  _strip(context, current),
                ] else if (lib.length == 0 && lib.syncing.isNotEmpty)
                  const Padding(padding: EdgeInsets.all(60), child: Spinner())
                else if (lib.length == 0 && !lib.hasServer) ...[
                  Empty(
                    'Welcome to Cadence',
                    'Books, audiobooks and podcasts in one place. Connect '
                        'your Audiobookshelf or BookOrbit server, or open '
                        'files from this device.',
                    icon: CupertinoIcons.book,
                    action: 'Connect a Server',
                    onAction: () => openSignIn(context),
                  ),
                  Center(
                    child: PillButton(
                      'Open Files…',
                      quiet: true,
                      onTap: () => addFiles(context),
                    ),
                  ),
                ] else
                  Empty(
                    'What will you read next?',
                    'The book you open appears here.',
                    icon: CupertinoIcons.book,
                    action: 'Go to Books',
                    onAction: () => Home.show(HomeTab.books),
                  ),
                for (final x in app.settings.arranged(
                  'now',
                  Section.forReading,
                ))
                  SectionRow(
                    x,
                    lens,
                    page: 'now',
                    // The first two rows end clear of the small player.
                    above: 20,
                    // The ones above are not worth a card of their own.
                    but: switch (x) {
                      Section.reading => read,
                      Section.listening => heard,
                      _ => null,
                    },
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// One after the other, with the edge of the next one looking out.
Widget _strip(BuildContext context, List<_Current> cards) {
  final room = MediaQuery.sizeOf(context).width - 40;
  final wide = math.min(560.0, cards.length > 1 ? room - 24 : room);
  return CardStrip(
    height: _Current.height(context),
    count: cards.length,
    step: wide + CardStrip.gap,
    card: (_, i) => SizedBox(width: wide, child: cards[i]),
  );
}

/// Something to go on with. Its cover fills the card from top to bottom,
/// whatever shape it has, and the rest keeps to that height.
class _Current extends StatelessWidget {
  const _Current({
    required this.cover,
    required this.title,
    required this.about,
    required this.square,
    required this.far,
    required this.left,
    required this.onCover,
    required this.onTitle,
    required this.onAbout,
    required this.menu,
    required this.buttons,
  });

  factory _Current.book(Services app, Book book) {
    final p = app.library.place(book.id), both = book.audio && book.opens;
    return _Current(
      cover: app.library.cover(book),
      title: book.title,
      about: book.author,
      square: book.audio && !book.readable,
      far: p != null && p.started ? p.fraction : null,
      left: p != null && p.started ? percentOf(p) : '',
      onCover: (context) => openBook(context, book),
      onTitle: (context) => push(context, BookPage(book)),
      onAbout: (context) => openAuthor(context, book),
      menu: (context) => bookMenu(context, book),
      buttons: [
        if (book.opens)
          _Go(
            'Read',
            CupertinoIcons.book_fill,
            (context) => openReader(context, book),
          ),
        if (book.audio)
          _Go(
            'Listen',
            CupertinoIcons.headphones,
            (context) => listen(context, book),
            quiet: both,
          ),
      ],
    );
  }

  factory _Current.episode(Services app, Episode e) {
    final pods = app.podcasts, p = app.player, show = pods.show(e.show);
    final at = pods.state(e.id).seconds;
    void play(BuildContext context) {
      if (!p.isNow(e.id) || !p.playing) unawaited(p.playEpisode(e));
      unawaited(openPlayer(context));
    }

    return _Current(
      cover: pods.art(show, e),
      title: e.title,
      about: show?.title ?? '',
      square: true,
      far: at > 0 && e.duration > 0 ? at / e.duration : null,
      left: episodeLine(pods, e).split(', ').last,
      onCover: play,
      onTitle: (context) => push(context, EpisodePage(e)),
      onAbout: (context) {
        if (show != null) push(context, ShowScreen(show));
      },
      menu: (context) => episodeMenu(context, e),
      buttons: [_Go('Play', CupertinoIcons.play_fill, play)],
    );
  }

  final CoverSource? cover;
  final String title;

  /// The author, or the podcast.
  final String about;
  final bool square;

  /// From 0 to 1, null when it is not begun.
  final double? far;

  /// The same in words.
  final String left;
  final void Function(BuildContext) onCover;
  final void Function(BuildContext) onTitle;
  final void Function(BuildContext) onAbout;
  final List<MenuItem> Function(BuildContext) menu;
  final List<_Go> buttons;

  static const _cover = 152.0;

  /// Larger letters need more room than the cover has.
  static double height(BuildContext context) =>
      28 +
      math.max(
        _cover,
        MediaQuery.textScalerOf(context).scale(16) / 16 * 98 + 52,
      );

  @override
  Widget build(BuildContext context) {
    final ink = HazeCard.ink(context);
    return HazeCard(
      cover,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Builder(
              builder: (context) => Tap(
                label: 'Open $title',
                onTap: () => onCover(context),
                onLongPress: () => showMenuAt(context, menu(context)),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _cover),
                  child: CoverView(
                    cover,
                    title: title,
                    author: about,
                    square: square,
                    snug: true,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tap(
                    onTap: () => onTitle(context),
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.strong.copyWith(
                        fontSize: 18,
                        height: 1.2,
                        color: ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (about.isNotEmpty)
                    Builder(
                      builder: (context) => Tap(
                        onTap: () => onAbout(context),
                        child: Text(
                          about,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.small.copyWith(
                            fontSize: 14,
                            color: ink.withValues(alpha: .86),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  _Far(far, left, ink),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (final (i, b) in buttons.indexed) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(child: b),
                      ],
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

/// How far it is, as a line and in words.
class _Far extends StatelessWidget {
  const _Far(this.far, this.left, this.ink);
  final double? far;
  final String left;
  final Color ink;
  static const _least = 100;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Row(
      children: [
        // The smallest phones only have room for the words.
        if (far case final far? when box.maxWidth > _least) ...[
          Expanded(
            child: Container(
              height: 4,
              clipBehavior: Clip.antiAlias,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: ink.withValues(alpha: context.isEink ? 0 : .3),
                border: context.isEink
                    ? Border.all(color: ink, width: .5)
                    : null,
                borderRadius: BorderRadius.circular(2),
              ),
              child: FractionallySizedBox(
                widthFactor: far.clamp(.03, 1),
                heightFactor: 1,
                child: ColoredBox(color: ink),
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: box.maxWidth - (box.maxWidth > _least ? 10 : 0),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(left, style: context.note.copyWith(color: ink)),
          ),
        ),
      ],
    ),
  );
}

/// A button on the card, in white or in glass.
class _Go extends StatelessWidget {
  const _Go(this.text, this.icon, this.onTap, {this.quiet = false});
  final String text;
  final IconData icon;
  final void Function(BuildContext) onTap;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, on = HazeCard.ink(context);
    final ink = quiet
        ? on
        : c.eink
        ? c.paper
        : const Color(0xff000000);
    return Tap(
      onTap: () => onTap(context),
      child: Container(
        height: 36,
        width: double.infinity,
        decoration: BoxDecoration(
          color: !quiet
              ? on
              : c.eink
              ? null
              : on.withValues(alpha: .24),
          border: c.edge,
          borderRadius: BorderRadius.circular(18),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: ink),
                const SizedBox(width: 6),
                Text(
                  text,
                  style: context.label.copyWith(fontSize: 14, color: ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
