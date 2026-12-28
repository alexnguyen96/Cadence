import 'dart:async';

import 'package:cadence/data/settings.dart';
import 'package:cadence/podcasts/ads/sponsor.dart' show Cue;
import 'package:cadence/ui/book_edit.dart';
import 'package:cadence/ui/book_page.dart';
import 'package:cadence/ui/library_page.dart';
import 'package:cadence/ui/player.dart';
import 'package:cadence/ui/player_sheets.dart';
import 'package:cadence/ui/reading_now.dart';
import 'package:cadence/ui/settings_page.dart';
import 'package:cadence/ui/widgets.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens.dart';

void main() {
  quietSystem();

  testWidgets('a book’s menu, and what it opens', (t) async {
    await start(t);
    await visit(t, const LibraryPage());
    await t.tap(find.bySemanticsLabel('Servers, connected'));
    await settle(t);
    expect(find.textContaining('Connected, 7 books'), findsOneWidget);
    await shoot(t, 'sheet-1-servers');
    await t.tapAt(const Offset(20, 700));
    await settle(t);
    await visit(t, BookPage(bookOf('li1')));
    await t.tap(find.bySemanticsLabel('More').hitTestable().first);
    await settle(t);
    await shoot(t, 'sheet-2-menu');
    await t.tap(find.text('Status…'));
    await settle(t);
    await shoot(t, 'sheet-3-status');
    await t.tap(find.text('Did Not Finish'));
    await settle(t);
    final at = t.element(find.byType(BookPage));
    unawaited(showPages(at, EditSheet(bookOf('li1'))));
    await settle(t, 10);
    await shoot(t, 'sheet-4-edit');
    // Without the server's HTML.
    expect(find.textContaining('It is a truth universally'), findsWidgets);
    expect(find.textContaining('<p>'), findsNothing);
    await t.tap(find.text('Cancel').last);
    await settle(t, 10);
    unawaited(showPages(at, ChapterSheet(bookOf('li1'))));
    await settle(t, 10);
    await shoot(t, 'sheet-5-chapters');
    await end(t);
  });

  testWidgets('the player on an iPhone, with a transcript', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await start(t);
      app.settings
        ..back = 5
        ..forward = 5
        ..look = PlayerLook.cover;
      await visit(t);
      await t.runAsync(() => app.player.playEpisode(fresh.first));
      await settle(t);
      await shoot(t, 'ios-1-mini');
      unawaited(openPlayer(t.element(find.byType(ReadingNow))));
      await settle(t, 10);
      await shoot(t, 'ios-2-player');
      await t.tap(find.bySemanticsLabel('More').last);
      await settle(t);
      await shoot(t, 'ios-3-menu');
      await t.tapAt(const Offset(20, 60));
      await settle(t);
      app.player.cues = [
        for (var i = 0; i < 30; i++)
          Cue(
            i * 8,
            i * 8 + 8,
            'It was late when the lamp was lit, and nobody had thought to ask '
            'what it saw. That was the ${i + 1}th evening.',
            speaker: i.isEven ? 'Ada' : 'Ben',
          ),
      ];
      await t.runAsync(() => app.player.seek(17));
      unawaited(openContents(t.element(find.byType(PlayerScreen)), app.player));
      await settle(t);
      await t.tap(find.text('Transcript'));
      await settle(t);
      await shoot(t, 'ios-4-transcript');
      await end(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('settings for ads', (t) async {
    await start(t);
    await visit(t);
    unawaited(openSettings(t.element(find.byType(ReadingNow))));
    await settle(t);
    await t.tap(find.text('Ads and Sponsors'));
    await settle(t);
    await shoot(t, 'ads-1');
    await t.drag(find.text('Sponsors'), const Offset(0, -500));
    await settle(t);
    await shoot(t, 'ads-2');
    await t.tap(find.text('Find More Episodes'));
    await settle(t);
    await shoot(t, 'ads-3-keys');
    await end(t);
  });
}
