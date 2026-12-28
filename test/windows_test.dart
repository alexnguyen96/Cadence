import 'dart:async';

import 'package:cadence/ui/book_page.dart';
import 'package:cadence/ui/home.dart';
import 'package:cadence/ui/library_page.dart';
import 'package:cadence/ui/player.dart';
import 'package:cadence/ui/eink.dart';
import 'package:cadence/ui/episode_lists.dart';
import 'package:cadence/ui/podcast_pages.dart';
import 'package:cadence/ui/search_page.dart';
import 'package:cadence/ui/settings_page.dart';
import 'package:cadence/ui/theme.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

void main() {
  quietSystem();

  for (final (label, size) in const [
    ('desk', Size(1440, 900)),
    ('huge', Size(1920, 1080)),
    ('half', Size(900, 760)),
    ('lying', Size(844, 390)),
    ('narrow', Size(420, 800)),
  ]) {
    testWidgets('a window, $label', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await start(t, size: size);
        await visit(t);
        final room = Room.of(size);
        for (final e in fresh.reversed) {
          app.podcasts.queue(e, 'next');
        }
        await t.runAsync(() => app.player.playEpisode(fresh.first));
        await settle(t);
        await shoot(t, '$label-1-now');
        // Keys, from wherever one is.
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await settle(t, 2);
        expect(app.player.playing, isFalse);
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await settle(t, 2);
        expect(app.player.playing, isTrue);
        for (final (i, tab) in ['books', 'audiobooks', 'podcasts'].indexed) {
          await t.sendKeyEvent(
            [
              LogicalKeyboardKey.digit2,
              LogicalKeyboardKey.digit3,
              LogicalKeyboardKey.digit4,
            ][i],
          );
          await settle(t);
          await shoot(t, '$label-2-$tab');
        }
        await t.tap(find.text('Up Next').first);
        await settle(t);
        expect(find.byType(UpNextPage), findsOneWidget);
        await shoot(t, '$label-3-upnext');
        if (room == Room.sidebar) {
          await t.tap(find.text('New Releases').first);
          await settle(t);
          expect(find.byType(UpNextPage), findsNothing);
          expect(find.byType(NewReleases), findsOneWidget);
          await t.tap(find.text('On the train').first);
          await settle(t);
          expect(find.byType(ShelfPage), findsOneWidget);
          await shoot(t, '$label-3-shelf');
        }
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t);
        expect(find.byType(UpNextPage), findsNothing);
        expect(find.byType(ShelfPage), findsNothing);
        Home.open(ShowScreen(app.podcasts.shows.first));
        await settle(t);
        await shoot(t, '$label-4-show');
        Home.open(BookPage(bookOf('li1')));
        await settle(t);
        await shoot(t, '$label-4-book');
        Home.open(EpisodePage(fresh.first));
        await settle(t);
        await shoot(t, '$label-4-episode');
        await t.sendKeyEvent(LogicalKeyboardKey.keyP);
        await settle(t, 10);
        expect(find.byType(PlayerScreen), findsOneWidget);
        await shoot(t, '$label-5-player');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t, 10);
        expect(find.byType(PlayerScreen), findsNothing);
        await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '/');
        await settle(t);
        await t.enterText(find.byType(CupertinoSearchTextField), 'pride');
        await settle(t);
        await shoot(t, '$label-6-search');
        // Now a space is only a space.
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await settle(t, 2);
        expect(app.player.playing, isTrue);
        await end(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('on paper', (t) async {
    await start(t);
    app.settings.paper = true;
    await visit(t);
    await shoot(t, 'paper-1-now');
    final list = find.byType(ListPages);
    double at() => Scrollable.of(
      t.element(
        find.descendant(of: list, matching: find.text('Reading Now')).last,
      ),
    ).position.pixels;

    // A swipe turns to the next page at once, and moves nothing on its way.
    final hand = await t.startGesture(const Offset(200, 600));
    await hand.moveBy(const Offset(0, -60));
    await hand.moveBy(const Offset(0, -60));
    await t.pump();
    expect(at(), 0);
    await hand.up();
    await t.pump();
    final page = at();
    expect(page, greaterThan(200));
    await shoot(t, 'paper-2-next');

    // The volume buttons do the same, but only while nothing plays.
    await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
    await t.pump();
    expect(at(), page, reason: 'not asked for');
    app.settings.volumeKeys = true;
    await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
    await t.pump();
    expect(at(), 0);
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    await t.pump();
    expect(at(), 0);
    await t.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await t.pump();
    expect(at(), greaterThan(200));

    for (final tab in ['Books', 'Podcasts', 'Search']) {
      await t.tap(find.text(tab).last, warnIfMissed: false);
      await settle(t);
      await shoot(t, 'paper-3-${tab.toLowerCase()}');
    }
    unawaited(openPlayer(t.element(find.byType(SearchPage))));
    await settle(t);
    await shoot(t, 'paper-4-player');
    await t.tap(find.bySemanticsLabel('Sleep timer'));
    await settle(t);
    expect(find.text('End of Episode'), findsOneWidget);
    await shoot(t, 'paper-5-menu');
    await t.tapAt(const Offset(20, 60));
    await settle(t);
    // Pulled down, a sheet goes at once.
    await t.drag(find.byType(PlayerScreen), const Offset(0, 200));
    await t.pump();
    await t.pump();
    expect(find.byType(PlayerScreen), findsNothing);

    await visit(t, ShowScreen(app.podcasts.shows.first));
    await shoot(t, 'paper-6-show');
    unawaited(openSettings(t.element(find.byType(ShowScreen))));
    await settle(t);
    await shoot(t, 'paper-7-settings');
    await t.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(t);
    await shoot(t, 'paper-8-settings');
    await end(t);
  });
}
