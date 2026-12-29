import 'dart:async';

import 'package:cadence/core/models.dart';
import 'package:cadence/data/downloads.dart';
import 'package:cadence/data/settings.dart';
import 'package:cadence/data/storage.dart';
import 'package:cadence/podcasts/ads/sponsor.dart' show Cue;
import 'package:cadence/podcasts/models.dart';
import 'package:cadence/ui/book_views.dart';
import 'package:cadence/ui/chapters.dart';
import 'package:cadence/ui/episodes.dart';
import 'package:cadence/ui/library_page.dart';
import 'package:cadence/ui/player.dart';
import 'package:cadence/ui/player_sheets.dart';
import 'package:cadence/ui/podcast_pages.dart';
import 'package:cadence/ui/reading_now.dart';
import 'package:cadence/ui/transcript.dart';
import 'package:cadence/ui/widgets.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoPicker;
import 'package:flutter/material.dart'
    show
        FadeTransition,
        FontWeight,
        Navigator,
        Rect,
        Scrollable,
        ScrollableState,
        Text,
        TextStyle,
        ThemeMode,
        ValueKey;
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

void main() {
  quietSystem();

  for (final (label, size) in [
    ('phone', phone),
    ('small', small),
    ('mac', mac),
  ]) {
    testWidgets('the player, $label', (t) async {
      await start(t, size: size);
      await visit(t);
      await t.runAsync(() => app.player.playBook(bookOf('li1')));
      await settle(t);
      expect(app.player.playing, isTrue);
      await shoot(t, '$label-3-mini');
      unawaited(openPlayer(t.element(find.byType(ReadingNow))));
      for (final look in PlayerLook.values) {
        app.settings.look = look;
        await settle(t, 10);
        await shoot(t, '$label-4-player-${look.name}');
      }
      // The small player says it as well.
      await t.tap(
        find
            .descendant(
              of: find.byType(PlayerScreen),
              matching: find.text('Chapter 8'),
            )
            .first,
      );
      await settle(t, 10);
      // They come up from beneath the player.
      expect(find.text('Chapter 9').hitTestable(), findsOneWidget);
      await shoot(t, '$label-5-chapters');
      await t.tap(find.bySemanticsLabel('Back to the player'));
      await settle(t, 10);
      expect(find.text('Chapter 9').hitTestable(), findsNothing);
      // Pulled a little at its top, the sheet comes along and goes back.
      await t.drag(find.byType(PlayerScreen), const Offset(0, 60));
      await settle(t, 10);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Bookmarks'));
      await settle(t, 10);
      expect(find.text('The first ball'), findsOneWidget);
      await t.tap(find.text('History'));
      await settle(t);
      await shoot(t, '$label-5-history');
      await t.tap(find.bySemanticsLabel('Close').last);
      await settle(t, 10);
      // Pulled far, it goes.
      await t.drag(find.byType(PlayerScreen), Offset(0, size.height * .6));
      await settle(t, 10);
      expect(find.byType(PlayerScreen), findsNothing);
      await end(t);
    });
  }

  testWidgets('the small player: two lines, and solid while held', (t) async {
    await start(t);
    await visit(t);
    final mini = find.byType(MiniPlayer);
    Finder says(String text) =>
        find.descendant(of: mini, matching: find.text(text));
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await settle(t);
    final show = app.podcasts.show(fresh.first.show)!.title;
    expect(says(fresh.first.title), findsOneWidget);
    expect(says(show), findsOneWidget);
    expect(
      t.getTopLeft(says(show)).dy,
      greaterThan(t.getTopLeft(says(fresh.first.title)).dy),
    );

    double solid() => t
        .widgetList<FadeTransition>(
          find.ancestor(
            of: says(show),
            matching: find.descendant(
              of: mini,
              matching: find.byType(FadeTransition),
            ),
          ),
        )
        .fold(1, (n, f) => n * f.opacity.value);
    final wide = t.getRect(find.byKey(MiniPlayer.bar)).width;
    final g = await t.startGesture(t.getCenter(says(show)));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    await shoot(t, 'held-mini');
    expect(solid(), 1);
    expect(t.getRect(find.byKey(MiniPlayer.bar)).width, closeTo(wide * .97, 1));
    await g.cancel();
    await settle(t);
    expect(t.getRect(find.byKey(MiniPlayer.bar)).width, wide);

    await t.runAsync(() => app.player.playBook(bookOf('li1')));
    await settle(t);
    expect(says('Pride and Prejudice'), findsOneWidget);
    expect(says('Chapter 8'), findsOneWidget);
    await end(t);
  });

  test('ten seconds back and thirty ahead, until someone chooses', () {
    final s = Settings(MemoryStorage());
    expect((s.back, s.forward), (10, 30));
    s
      ..back = 15
      ..forward = 45;
    expect((s.back, s.forward), (15, 45));
  });

  testWidgets('who speaks in a transcript, and what is said now', (t) async {
    await start(t);
    await visit(t);
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await settle(t);
    const said = 'Nobody had thought to ask what the lamp saw that evening.';
    Future<void> open(List<(String, String)> talk) async {
      app.player.cues = [
        for (final (i, (who, what)) in talk.indexed)
          Cue(i * 8, i * 8 + 8, what, speaker: who),
      ];
      await t.runAsync(() => app.player.seek(10));
      unawaited(openContents(t.element(find.byType(ReadingNow)), app.player));
      await settle(t);
      await t.tap(find.text('Transcript'));
      await settle(t);
    }

    Finder saying(String text) => find.byWidgetPredicate(
      (w) =>
          w is Text &&
          (w.data ?? w.textSpan!.toPlainText())
              .replaceAll('\n', ' ')
              .contains(text),
    );
    Rect at(String text) => t.getRect(saying(text).first);
    await open([
      ('Ada', 'Good evening.'),
      ('Ben', '$said $said'),
      ('Ada', 'Was it late?'),
      ('Ben', said),
      ('Ben', 'Very late. ${said * 5}'),
      ('Ada', 'I see.'),
    ]);
    await shoot(t, 'talk-1');
    // Ben says the most, so he is at the right, and nobody goes all across.
    expect(at('Good evening.').left, lessThan(50));
    expect(at('Good evening.').width, lessThan(140));
    expect(at('Very late.').right, greaterThan(340));
    expect(at('Very late.').width, lessThan(390 * .78));
    // Bold, and yet each line ends where it did.
    TextStyle now() => t.widget<Text>(saying(said).first).style!;
    expect(now().fontWeight, FontWeight.w700);
    final was = at(said);
    await t.runAsync(() => app.player.seek(18));
    await settle(t);
    expect(now().fontWeight, isNot(FontWeight.w700));
    expect(at(said).height, was.height);
    expect(at(said).width, closeTo(was.width, 1));
    app.settings.paper = true;
    await settle(t);
    await shoot(t, 'talk-2-paper');
    app.settings.paper = false;
    Navigator.pop(t.element(find.byType(TranscriptView)));
    await settle(t);

    // One voice alone has the whole width.
    await open([('Ada', said * 3), ('Ada', said * 4), ('Ada', 'No.')]);
    await shoot(t, 'talk-3-alone');
    expect(at(said).width, greaterThan(320));
    expect(at('No.').left, 20);
    await end(t);
  });

  testWidgets('the player goes where the finger goes', (t) async {
    await start(t);
    await visit(t);
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await settle(t);
    final mini = find.byType(MiniPlayer), card = find.byType(PlayerScreen);
    double top() => t.getTopLeft(card).dy;
    final bar = t.getTopLeft(mini).dy;
    Rect part(Type type, Finder of) =>
        t.getRect(find.descendant(of: find.byType(type), matching: of).first);
    final cover = part(MiniPlayer, find.byType(CoverView));
    final title = part(MiniPlayer, find.text(fresh.first.title));
    final tabs = t.getCenter(find.bySemanticsLabel('Podcasts').first).dy;
    // It floats, low over the tabs.
    expect(cover.left, 16);
    expect(tabs - cover.bottom, inInclusiveRange(20, 45));

    // Pulled out of the bar, it follows at once, and the app steps back.
    var g = await t.startGesture(t.getCenter(mini));
    await g.moveBy(const Offset(0, -30));
    await t.pump();
    // The cover and the title start where the bar has them.
    expect(StepsBack.at.value, lessThan(.06));
    Rect big() => part(PlayerScreen, find.byType(CoverView));
    expect(big().width, inInclusiveRange(cover.width, cover.width * 1.7));
    expect(big().center.dx, closeTo(cover.center.dx, 12));
    expect(big().top, greaterThan(bar - 60));
    Rect name() => part(PlayerScreen, find.text(fresh.first.title));
    expect(name().left, closeTo(title.left, 3));
    await shoot(t, 'pull-0-begun');
    await g.moveBy(const Offset(0, -100));
    await t.pump();
    await shoot(t, 'pull-0-fifth');
    // The title goes ahead of the cover, not across it.
    expect(name().top, greaterThan(big().bottom - 2));
    // All else comes up from below, with the card.
    double play() => part(PlayerScreen, find.byType(PlayTap)).top;
    final low = play();
    // The tabs sink.
    expect(
      t.getCenter(find.bySemanticsLabel('Podcasts').first).dy,
      greaterThan(tabs + 10),
    );
    final first = top();
    expect(first, lessThan(bar - 90));
    await g.moveBy(const Offset(0, -150));
    await t.pump();
    expect(top(), closeTo(first - 150, .5));
    expect(play(), closeTo(low - 150, .5));
    expect(StepsBack.at.value, greaterThan(.2));
    await shoot(t, 'pull-1-up');
    // Back down and let go, it is a bar again.
    await g.moveBy(const Offset(0, 180));
    await t.pump(const Duration(milliseconds: 100));
    await g.up();
    await settle(t, 10);
    expect(card, findsNothing);
    expect(StepsBack.at.value, 0);

    // Let go further up, it goes on from there.
    g = await t.startGesture(t.getCenter(mini));
    await g.moveBy(const Offset(0, -30));
    await g.moveBy(const Offset(0, -400));
    await t.pump(const Duration(milliseconds: 200));
    final before = top();
    await g.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    expect(card, findsOneWidget);
    expect(top(), inInclusiveRange(before - 60, before));
    await settle(t, 10);
    final open = top();
    expect(open, lessThan(70));
    expect(StepsBack.at.value, 1);
    await shoot(t, 'pull-2-open');

    // Down again, it moves as far as the finger, from the first pixel on.
    g = await t.startGesture(t.getCenter(card));
    await g.moveBy(const Offset(0, 30));
    await t.pump();
    final from = top();
    // Smaller steps than these begin a little late, against trembling.
    for (final far in [30, 50, 120]) {
      await g.moveBy(Offset(0, far.toDouble()));
      await t.pump();
    }
    expect(top(), closeTo(from + 200, .5));
    // Not far enough, and slowly: it goes back.
    await t.pump(const Duration(milliseconds: 200));
    await g.up();
    await settle(t, 10);
    expect(top(), closeTo(open, .5));

    // A short flick is enough.
    await t.fling(card, const Offset(0, 90), 1200);
    await settle(t, 10);
    expect(card, findsNothing);
    expect(StepsBack.at.value, 0);
    await t.fling(mini, const Offset(0, -60), 1200);
    await settle(t, 10);
    expect(top(), closeTo(open, .5));
    await end(t);
  });

  testWidgets('no bar at the top until the page is scrolled', (t) async {
    await start(t);
    await visit(t);
    // The player is there before the chapters are.
    final answer = Completer<void>();
    net.slow = answer.future;
    unawaited(listen(t.element(find.byType(ReadingNow)), bookOf('li1')));
    await settle(t, 10);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(app.player.chapters, isEmpty);
    answer.complete();
    final bar = find.bySemanticsLabel('Back to the player');
    var chapters = 0;
    for (var i = 0; i < 60; i++) {
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump(const Duration(milliseconds: 16));
      expect(bar, findsNothing, reason: 'step $i, $chapters chapters');
      chapters = app.player.chapters.length;
    }
    expect(chapters, greaterThan(1));
    await end(t);
  });

  testWidgets('the player at night, and a podcast in it', (t) async {
    await start(t);
    app.settings.theme = ThemeMode.dark;
    await visit(t);
    await shoot(t, 'night-1-now');
    for (final e in fresh.reversed) {
      app.podcasts.queue(e, 'next');
    }
    final e = fresh.first;
    await t.runAsync(() => app.player.playEpisode(e));
    await settle(t);
    unawaited(openPlayer(t.element(find.byType(ReadingNow))));
    await settle(t, 10);
    app.player.skipped.value = const Skip(10, 70, 'ad', 'test');
    await settle(t);
    expect(find.text('Hear it'), findsOneWidget);
    app.player.skipped.value = null;
    await t.runAsync(app.player.pause);
    app.player.offered.value = const Skip(10, 70, 'sponsor', 'test');
    await settle(t);
    expect(find.text('Sponsor, 1:00'), findsOneWidget);
    await shoot(t, 'night-2-player');

    await t.tap(find.bySemanticsLabel('Sleep timer'));
    await settle(t, 10);
    await shoot(t, 'night-3-sleep');
    // Fewer than one is no number, and does not start it either.
    await t.tap(find.bySemanticsLabel('Fewer episodes'));
    await settle(t, 10);
    expect(app.player.sleep, isNull);
    await t.tap(find.bySemanticsLabel('More episodes'));
    await settle(t, 10);
    await t.tap(find.text('After 2 Episodes'));
    await settle(t, 10);
    expect(app.player.sleep?.episodes, 2);
    expect(find.text('1 hour'), findsNothing);
    // One that runs can be changed, for another kind or not at all.
    await t.tap(find.bySemanticsLabel('Sleep timer'));
    await settle(t, 10);
    await t.tap(find.bySemanticsLabel('More episodes'));
    await settle(t, 10);
    expect(app.player.sleepIn, 3);
    await shoot(t, 'night-3-sleep-on');
    await t.tap(find.text('End of Chapter'));
    await settle(t, 10);
    expect(app.player.sleep?.chapters, 1);
    await t.tap(find.bySemanticsLabel('Sleep timer'));
    await settle(t, 10);
    await t.tap(find.text('15 minutes'));
    await settle(t, 10);
    expect(app.player.sleepLeft?.inMinutes, 14);

    // Any other time is turned to on a wheel, which knows the last one.
    Future<void> custom() async {
      await t.tap(find.bySemanticsLabel('Sleep timer'));
      await settle(t, 10);
      await t.tap(find.textContaining('Custom'));
      await settle(t, 10);
    }

    await custom();
    expect(find.textContaining('Stops at'), findsOneWidget);
    await shoot(t, 'night-3-sleep-wheel');
    await t.drag(
      find.byType(CupertinoPicker).last,
      const Offset(0, -32.0 * 5),
      warnIfMissed: false,
    );
    await settle(t, 10);
    await t.tap(find.text('Start'));
    await settle(t, 10);
    final own = app.player.sleep!.minutes;
    expect(own, greaterThan(45));
    expect(app.settings.sleepFor, own);
    await t.tap(find.bySemanticsLabel('Sleep timer'));
    await settle(t, 10);
    expect(find.text('Custom, $own min'), findsOneWidget);
    await shoot(t, 'night-3-sleep-minutes');
    await t.tap(find.text('Turn Off'));
    await settle(t, 10);
    expect(app.player.sleep, isNull);

    await t.tap(find.bySemanticsLabel('Speed'));
    await settle(t);
    await t.tap(find.text('Trim Silence and More…'));
    await settle(t);
    await t.tap(find.text('This Show'));
    await settle(t);
    expect(app.podcasts.prefs(e.show).ownEffects, isTrue);
    await shoot(t, 'night-4-effects');
    await t.tap(find.text('Done'));
    await settle(t);

    // The chapters lie beneath the player, so they are no tab here.
    final beneath = find.text('Chapters').evaluate().length;
    await t.tap(find.bySemanticsLabel('Up next, notes and transcript'));
    await settle(t);
    expect(find.text('Up Next'), findsOneWidget);
    expect(find.text('Chapters'), findsNWidgets(beneath));
    expect(find.text('Bookmarks'), findsNothing);
    for (final tab in ['Up Next', 'Notes']) {
      await t.tap(find.text(tab).last);
      await settle(t);
      await shoot(t, 'night-5-${tab.toLowerCase().replaceAll(' ', '')}');
    }
    expect(find.textContaining('Tonight'), findsOneWidget);
    await end(t);
  });

  testWidgets('the names lead on, and the chapters lie beneath', (t) async {
    await start(t);
    await visit(t);
    for (final e in fresh.reversed) {
      app.podcasts.queue(e, 'next');
    }
    final e = fresh.first, show = app.podcasts.show(fresh.first.show)!;
    await t.runAsync(() => app.player.playEpisode(e));
    await settle(t);
    final home = find.byType(ReadingNow);
    Future<void> open() async {
      unawaited(openPlayer(t.element(home.first)));
      await settle(t, 10);
    }

    await open();
    final player = find.byType(PlayerScreen);
    final star = find.bySemanticsLabel('Star');
    expect(star.hitTestable(), findsOneWidget);
    // The heading at the left edge, the count at the right one.
    final page = t.getRect(player);
    expect(
      t.getRect(find.text('Chapters')).left - page.left,
      moreOrLessEquals(page.right - t.getRect(find.text('1 of 3')).right),
    );
    await shoot(t, 'under-1-player');

    // Sharing and downloads are in the menu.
    Future<void> menu(String name) async {
      await t.tap(find.bySemanticsLabel('More').hitTestable().last);
      await settle(t);
      await shoot(t, name);
    }

    Future<void> away() async {
      await t.tapAt(const Offset(20, 60));
      await settle(t);
    }

    await menu('under-2-menu');
    for (final there in ['Share Episode…', 'Download to Skip Ads']) {
      expect(find.text(there).hitTestable(), findsOneWidget, reason: there);
    }
    for (final gone in ['Go to', 'Star', 'ookmark']) {
      expect(find.textContaining(gone), findsNothing, reason: gone);
    }
    await away();
    await t.tap(star.hitTestable());
    await settle(t);
    expect(app.podcasts.state(e.id).starred, isTrue);
    expect(find.bySemanticsLabel('Remove Star'), findsOneWidget);

    // A download on its way can be stopped where it was started.
    final key = 'episode:${e.id}', held = Completer<Kept>();
    unawaited(
      app.downloads.add(key, (progress, _) {
        progress(.4);
        return held.future;
      }),
    );
    await settle(t);
    await menu('under-3-downloading');
    expect(find.text('Stop the Download'), findsOneWidget);
    await away();
    held.complete(const Kept(['e.mp3'], 1));
    await settle(t);
    await menu('under-3-downloaded');
    expect(find.text('Remove Download'), findsOneWidget);
    await away();

    // Ticks are only there while the user chooses, and say what they do.
    final choose = find.text('Choose').hitTestable();
    expect(choose, findsNothing);
    await t.drag(player, const Offset(0, -500));
    await settle(t);
    await shoot(t, 'under-4-chapters');
    expect(find.text('1 of 3'), findsNothing);
    final ticks = find.byIcon(CupertinoIcons.checkmark_circle_fill);
    final hint = find.text('Tap the ones to skip').hitTestable();
    expect(hint, findsNothing);
    await t.tap(choose);
    await settle(t);
    await shoot(t, 'under-4-choosing');
    expect(hint, findsOneWidget);
    expect(ticks.hitTestable(), findsNWidgets(3));
    Set<int> without() => app.podcasts.state(e.id).without;
    Future<void> press(String text) async {
      await t.tap(find.text(text).hitTestable().last);
      await settle(t);
    }

    await press('None');
    expect(find.text('Nothing to play'), findsOneWidget);
    await press('Done');
    expect(find.text('Nothing to play'), findsOneWidget, reason: 'not yet');
    await press('All');
    await press('The first letter');
    expect(find.text('2 of 3 chapters play'), findsOneWidget);
    expect(find.text('Skips 12 min'), findsOneWidget);
    expect(without(), isEmpty, reason: 'only when it is done');
    await shoot(t, 'under-4-chosen');
    await press('Done');
    expect(without(), {1});
    expect(find.text('Skipped'), findsOneWidget);
    expect(find.textContaining('3 chapters, 1 skipped'), findsOneWidget);
    expect(hint, findsNothing);
    await shoot(t, 'under-4-done');

    // With nothing left to come, it goes back to the first instead of ending.
    await t.runAsync(() => app.player.seek(app.player.chapters[2].start + 5));
    await settle(t);
    await press('Choose');
    await press('An answer');
    expect(find.text('Begins with “The lamp is lit”'), findsOneWidget);
    await press('Done');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await settle(t);
    expect(app.player.chapterIndex, 0);
    expect(app.player.isNow(e.id), isTrue);
    await press('Choose');
    await press('All');
    await press('Done');
    expect(without(), isEmpty);

    // Holding a chapter leaves it out as well.
    final chapter = find.byType(ChapterRow).hitTestable().last;
    await t.longPress(chapter);
    await settle(t);
    await shoot(t, 'under-4-held');
    await t.tap(find.text('Skip This Chapter'));
    await settle(t);
    expect(app.podcasts.state(e.id).without, hasLength(1));
    expect(find.textContaining('Skipped'), findsOneWidget);
    await shoot(t, 'under-4-skipped');
    app.settings.paper = true;
    await settle(t);
    await shoot(t, 'under-4-paper');
    app.settings.paper = false;
    await settle(t);
    t
        .state<ScrollableState>(
          find.descendant(of: player, matching: find.byType(Scrollable)).first,
        )
        .position
        .jumpTo(0);
    await settle(t);

    // Without chapters nothing lies beneath.
    final r = app.player.recording!;
    app.player.recording = Recording(
      tracks: r.tracks,
      chapters: const [],
      duration: r.duration,
    );
    app.podcasts.star(e, true);
    await settle(t);
    expect(find.text('Chapters'), findsNothing);
    await shoot(t, 'under-5-plain');

    // What is done with its file stands where chapters do.
    final other = Completer<Kept>();
    void Function(double)? tell;
    await app.downloads.remove(key);
    engine.loading = true;
    unawaited(
      app.downloads.add(key, (progress, _) {
        tell = progress;
        return other.future;
      }),
    );
    tell!(.426);
    await settle(t);
    Finder inside(Finder f) => find.descendant(of: player, matching: f);
    expect(inside(find.text('Downloading, 43%')), findsOneWidget);
    expect(inside(find.byType(FetchRing)), findsNothing);
    await shoot(t, 'under-5-downloading');
    tell!(1);
    app.podcasts.steps[e.id] = 'Removing ads';
    app.podcasts.star(e, true);
    await settle(t);
    expect(inside(find.text('Removing ads')), findsOneWidget);
    await shoot(t, 'under-5-ads');
    app.podcasts.steps.remove(e.id);
    engine.loading = false;
    other.complete(const Kept(['e.mp3'], 1));
    await settle(t);

    // One name opens the episode, the other the podcast.
    final own = find.descendant(of: player, matching: find.text(e.title));
    await t.tap(own.hitTestable());
    await settle(t, 10);
    expect(player, findsNothing);
    expect(find.byType(EpisodePage), findsOneWidget);
    unawaited(openPlayer(t.element(find.byType(EpisodePage))));
    await settle(t, 10);
    await t.tap(
      find
          .descendant(of: player, matching: find.text(show.title))
          .hitTestable(),
    );
    await settle(t, 10);
    expect(player, findsNothing);
    expect(find.byType(ShowScreen), findsOneWidget);

    await t.runAsync(() => app.player.playBook(bookOf('li1')));
    await settle(t);
    unawaited(openPlayer(t.element(find.byType(ShowScreen))));
    await settle(t, 10);
    await shoot(t, 'under-6-book');
    await t.tap(find.bySemanticsLabel('Add Bookmark').hitTestable());
    await settle(t);
    expect(
      app.library.marks(bookOf('li1').id).where((m) => m.isAudio),
      hasLength(2),
    );

    // The bar at the top takes over what passes beneath it, and nothing before.
    final bar = find.bySemanticsLabel('Back to the player').hitTestable();
    final left = find.descendant(
      of: bar,
      matching: find.textContaining('left'),
    );
    final play = find.descendant(
      of: bar,
      matching: find.bySemanticsLabel(RegExp('^(Play|Pause)\$')),
    );
    final list = t.state<ScrollableState>(
      find.descendant(of: player, matching: find.byType(Scrollable)).first,
    );
    double low(Finder f) => t.getRect(f.first).bottom - page.top;
    Future<void> to(double at) async {
      list.position.jumpTo(at);
      await settle(t);
    }

    final names = low(
      find.descendant(of: player, matching: find.text('Jane Austen')),
    );
    final time = low(find.descendant(of: player, matching: find.text('8:20')));
    final buttons = low(find.bySemanticsLabel('Next chapter'));
    await to(names - 64 - 8);
    expect(bar, findsNothing);
    await to(names - 64 + 8);
    expect(bar, findsOneWidget);
    expect(left, findsNothing);
    expect(play.hitTestable(), findsNothing);
    await shoot(t, 'under-7-names');
    await to(time - 64 + 8);
    expect(left, findsOneWidget);
    expect(play.hitTestable(), findsNothing);
    await shoot(t, 'under-7-time');
    await to(buttons - 64 + 12);
    expect(play.hitTestable(), findsOneWidget);
    await shoot(t, 'under-7-play');
    await to(0);
    expect(bar, findsNothing);

    // The one author's books, without a menu before.
    await t.tap(find.text('Jane Austen').hitTestable().last);
    await settle(t, 10);
    expect(player, findsNothing);
    expect(find.byType(ShelfPage), findsOneWidget);
    await end(t);
  });

  /// An episode plays, and the others wait behind it.
  Future<List<Episode>> playFirst(WidgetTester t) async {
    await visit(t);
    for (final e in fresh.reversed) {
      app.podcasts.queue(e, 'next');
    }
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await settle(t);
    unawaited(openPlayer(t.element(find.byType(ReadingNow))));
    await settle(t, 10);
    return app.podcasts.upNext.skip(1).toList();
  }

  testWidgets('Up Next in the player is put in order and picked from', (
    t,
  ) async {
    await start(t);
    final line = await playFirst(t), pods = app.podcasts;
    List<String> ids(Iterable<Episode> list) => [for (final e in list) e.id];
    List<String> now() => ids(pods.upNext.skip(1));
    final row = find.byType(NextRow).hitTestable();
    Finder rowOf(Episode e) => find.byKey(ValueKey(e.id)).hitTestable();
    expect(row, findsNothing);
    await t.tap(find.bySemanticsLabel('Up next, notes and transcript'));
    await settle(t, 10);
    await shoot(t, 'line-1-rows');

    // By its handle, one place down.
    await t.timedDrag(
      find.descendant(of: row.at(0), matching: find.byType(Handle)),
      const Offset(0, 75),
      const Duration(milliseconds: 500),
    );
    await settle(t);
    expect(now().take(2), ids([line[1], line[0]]));

    // A swipe to the right goes to the top, however long or quick it is.
    for (final (i, far) in const [(2, 110.0), (3, 220.0), (2, 330.0)]) {
      i == 3
          ? await t.fling(rowOf(line[i]), Offset(far, 0), 2500)
          : await t.drag(rowOf(line[i]), Offset(far, 0));
      await settle(t);
      expect(now().first, line[i].id);
      expect(pods.upNext.first.id, app.player.now!.id);
      expect(find.text('Moved to the top of Up Next'), findsWidgets);
    }
    await t.drag(rowOf(line[1]), const Offset(-110, 0));
    await settle(t);
    expect(now(), isNot(contains(line[1].id)));

    // A tap shows what it is about, and what can be done with it.
    await t.tap(rowOf(line[3]));
    await settle(t, 10);
    await shoot(t, 'line-2-card');
    expect(app.player.isNow(line[3].id), isFalse);
    expect(find.text('Download to Skip Ads'), findsOneWidget);
    await t.tap(find.text('To Top'));
    await settle(t);
    expect(now().first, line[3].id);
    expect(find.textContaining('Number 1 of'), findsOneWidget);
    await t.tap(find.text('To Bottom'));
    await settle(t);
    expect(now().last, line[3].id);
    await t.tap(find.bySemanticsLabel('Remove from Up Next').hitTestable());
    await settle(t);
    expect(now(), isNot(contains(line[3].id)));
    await t.tap(find.text('Play Next'));
    await settle(t);
    expect(now().first, line[3].id);
    await t.tap(find.bySemanticsLabel('Mark as played').hitTestable());
    await settle(t);
    expect(pods.state(line[3].id).played, isTrue);
    expect(now(), isNot(contains(line[3].id)));
    await shoot(t, 'line-3-played');
    await t.tap(find.text('Done'));
    await settle(t);

    // Several at once.
    await t.tap(find.bySemanticsLabel('More').hitTestable().last);
    await settle(t);
    await shoot(t, 'line-4-menu');
    await t.tap(find.text('Select Episodes'));
    await settle(t);
    final some = [now()[1], now()[2]];
    for (final id in some) {
      await t.tap(find.byKey(ValueKey(id)).hitTestable());
      await settle(t);
    }
    await shoot(t, 'line-5-picked');
    await t.longPress(find.byKey(ValueKey(some.last)).hitTestable());
    await settle(t);
    await t.tap(find.text('Select All Below'));
    await settle(t);
    expect(find.text('${now().length - 1} selected'), findsOneWidget);
    for (final id in now().skip(3)) {
      await t.tap(find.byKey(ValueKey(id)).hitTestable());
      await settle(t);
    }
    await t.tap(find.bySemanticsLabel('Move to top'));
    await settle(t);
    expect(now().take(2), some);

    // Holding one plays it, or a tap with the setting of Pocket Casts.
    await t.longPress(rowOf(pods.upNext[2]));
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await settle(t);
    expect(app.player.isNow(some[1]), isTrue);
    app.settings.tapPlays = true;
    final last = pods.upNext[2];
    await t.tap(rowOf(last));
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await settle(t);
    expect(app.player.isNow(last.id), isTrue);
    await end(t);
  });
}
