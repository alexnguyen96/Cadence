import 'package:cadence/ui/player.dart';
import 'package:cadence/ui/covers.dart';

import 'dart:async';

import 'package:cadence/core/models.dart';
import 'package:cadence/data/sections.dart';
import 'package:cadence/data/settings.dart';
import 'package:cadence/ui/book_page.dart';
import 'package:cadence/ui/episodes.dart' show Handle;
import 'package:cadence/ui/library_page.dart';
import 'package:cadence/ui/discover_page.dart';
import 'package:cadence/ui/podcast_pages.dart';
import 'package:cadence/ui/reading_now.dart';
import 'package:cadence/ui/search_page.dart';
import 'package:cadence/ui/settings_page.dart';
import 'package:cadence/ui/theme.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

void main() {
  quietSystem();

  testWidgets('pages for books and podcasts', (t) async {
    await start(t);
    await visit(t, BookPage(bookOf('li1')));
    expect(find.text('About This Book'), findsOneWidget);
    await shoot(t, 'page-book');
    await visit(t, const LibraryPage());
    // The ways to look through them stay, without collections made by hand.
    for (final name in ['Series', 'Authors', 'Genres']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.textContaining('ollection'), findsNothing);
    await shoot(t, 'page-books');
    await visit(t, const LibraryPage(audio: true));
    await shoot(t, 'page-audiobooks');
    final show = app.podcasts.shows.first;
    await visit(t, ShowScreen(show));
    expect(find.text('Following'), findsOneWidget);
    await shoot(t, 'page-show');
    await visit(t, EpisodePage(fresh.first));
    expect(find.textContaining('Tonight'), findsOneWidget);
    await shoot(t, 'page-episode');
    await visit(t, const DiscoverPage());
    expect(find.text('Trending'), findsOneWidget);
    expect(find.text('Paid For'), findsNothing);
    await shoot(t, 'page-discover');
    await t.tap(find.text('Trending'));
    await settle(t, 10);
    expect(find.text('Shows to end the day with.'), findsOneWidget);
    await shoot(t, 'page-ranks');
    Navigator.pop(t.element(find.byType(ShowListPage)));
    await settle(t);
    app.settings.list = true;
    await visit(t, const LibraryPage());
    await shoot(t, 'page-list');
    await visit(t, const SearchPage());
    await t.enterText(find.byType(CupertinoSearchTextField), 'doyle');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(find.text('A Study in Scarlet'), findsOneWidget);
    await shoot(t, 'page-search');
    await end(t);
  });

  testWidgets('what to go on with, one card after the other', (t) async {
    await start(t);
    app.podcasts.queueAll(fresh.take(3).toList(), 'last');
    await visit(t);
    final lib = app.library, next = app.podcasts.upNext.first;
    final heard = lib.sections.books(Section.listening, const Lens()).first;
    final read = lib.sections.books(Section.reading, const Lens()).first;
    final strip = find.byType(CardStrip).first;
    Finder open(String title) => find
        .descendant(of: strip, matching: find.bySemanticsLabel('Open $title'))
        .hitTestable();
    double left(String title) => t.getTopLeft(open(title)).dx;
    // First the episode, with the edge of the next card beside it.
    expect(left(next.title), 34);
    await shoot(t, 'current-1');
    // A flick goes one card on, and no further.
    await t.fling(strip, const Offset(-60, 0), 900);
    await settle(t, 12);
    expect(left(heard.title), closeTo(34, .5));
    await shoot(t, 'current-2');
    await t.fling(strip, const Offset(-60, 0), 900);
    await settle(t, 12);
    expect(left(read.title), inInclusiveRange(34, 60));
    await shoot(t, 'current-3');
    // What is there has no card of its own below.
    expect(find.bySemanticsLabel('Open ${read.title}'), findsOneWidget);
    await t.fling(strip, const Offset(60, 0), 900);
    await settle(t, 12);
    await t.fling(strip, const Offset(60, 0), 900);
    await settle(t, 12);
    // Playing it opens the player.
    await t.tap(find.text('Play').hitTestable().first);
    await settle(t, 12);
    expect(app.player.isNow(next.id), isTrue);
    expect(find.byType(PlayerScreen), findsOneWidget);
    await end(t);
  });

  testWidgets('both rows to go on with fit above the small player', (t) async {
    await start(t);
    app.podcasts.queueAll(fresh.take(3).toList(), 'last');
    await t.runAsync(
      () => app.library.setStatus(bookOf('li6'), ReadStatus.reading),
    );
    await visit(t);
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await settle(t);
    final cards = find.byType(ContinueCard);
    double foot(String row) => t
        .getBottomLeft(
          find
              .descendant(
                of: find.ancestor(
                  of: find.text(row),
                  matching: find.byType(SectionRow),
                ),
                matching: cards,
              )
              .first,
        )
        .dy;
    final bar = t.getTopLeft(find.byType(MiniPlayer)).dy;
    expect(foot('Continue Reading'), lessThan(foot('Continue Listening')));
    expect(bar - foot('Continue Listening'), inInclusiveRange(14, 30));
    await shoot(t, 'current-4-mini');
    await end(t);
  });

  testWidgets('sections are chosen in the settings', (t) async {
    await start(t);
    await visit(t);
    unawaited(openSettings(t.element(find.byType(ReadingNow))));
    await settle(t);
    await Scrollable.ensureVisible(t.element(find.text('Sections')));
    await settle(t);
    await shoot(t, 'settings-sections');
    for (final (title, first) in [
      ('Books', 'Continue Reading'),
      ('Audiobooks', 'Continue Listening'),
    ]) {
      await t.tap(find.text(title).hitTestable());
      await settle(t);
      expect(find.text(first).hitTestable(), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Back').hitTestable());
      await settle(t);
    }
    await t.tap(find.text('Reading Now').hitTestable());
    await settle(t);
    await shoot(t, 'page-now-sections');

    // The eye hides one, and its handle takes it elsewhere.
    final s = app.settings, all = Section.forReading;
    List<Section> rows() => s.arranged('now', all);
    expect(rows(), all);
    await t.tap(find.bySemanticsLabel('Hide Up Next in Series'));
    await settle(t);
    expect(s.hiddenRows, {'now:next'});
    await t.timedDrag(
      find.byType(Handle).at(4),
      const Offset(0, -52.0 * 4 - 20),
      const Duration(milliseconds: 600),
    );
    await settle(t);
    await shoot(t, 'page-now-arranged');
    expect(rows().take(3), [Section.added, Section.reading, Section.listening]);
    expect(rows().toSet(), all.toSet());
    expect(rows(), hasLength(all.length));
    await t.tap(find.text('Done'));
    await settle(t, 10);
    t.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await settle(t);
    double top(String name) => t.getTopLeft(find.text(name)).dy;
    expect(top('Recently Added'), lessThan(top('Continue Listening')));
    expect(find.text('Up Next in Series'), findsNothing);
    await shoot(t, 'page-now-in-order');

    // A section that comes with an update has its place after the one before.
    s.arrange('x', [Section.added, Section.listening]);
    expect(
      s.arranged('x', const [
        Section.reading,
        Section.listening,
        Section.next,
        Section.added,
      ]),
      [Section.reading, Section.added, Section.listening, Section.next],
    );
    await end(t);
  });

  testWidgets('settings and signing in', (t) async {
    await start(t);
    await visit(t);
    final at = t.element(find.byType(ReadingNow));
    unawaited(openSettings(at));
    await settle(t);
    await shoot(t, 'settings-1');

    // All of it turns dark, the settings too, and fades from one to the other.
    await t.drag(find.text('Player Colour'), const Offset(0, -400));
    await settle(t);
    final sheet = t.element(find.text('Paper Mode'));
    final old = find.byType(RawImage);
    final images = old.evaluate().length;
    expect(sheet.colors.dark, isFalse);
    await t.tap(find.text('Appearance').last);
    await settle(t);
    await t.tap(find.text('Dark'));
    await t.pump();
    expect(sheet.colors.dark, isTrue);
    expect(at.colors.dark, isTrue);
    expect(old, findsNWidgets(images + 1));
    await t.pump(const Duration(milliseconds: 200));
    await shoot(t, 'settings-1-turning');
    await settle(t);
    expect(old, findsNWidgets(images));
    await shoot(t, 'settings-1-dark');
    await t.tap(find.text('Appearance').last);
    await settle(t);
    await t.tap(find.text('Automatic').last);
    await settle(t);
    expect(sheet.colors.dark, isFalse);
    await t.drag(find.text('Paper Mode'), const Offset(0, 500));
    await settle(t);

    await t.tap(find.text('Player Colour'));
    await settle(t);
    await t.tap(find.text('Black'));
    await settle(t);
    expect(app.settings.look, PlayerLook.black);
    await shoot(t, 'settings-2-look');
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(t);
    await t.tap(find.text('Pocket Casts'));
    await settle(t);
    expect(find.text('Create an Account'), findsOneWidget);
    await shoot(t, 'settings-4-pocketcasts');
    await t.tap(find.text('Done').last);
    await settle(t);
    unawaited(openSignIn(t.element(find.byType(ReadingNow))));
    await settle(t);
    await shoot(t, 'settings-3-signin');
    await end(t);
  });
}
