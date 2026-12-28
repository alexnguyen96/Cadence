import 'dart:async';

import 'package:cadence/podcasts/choices.dart';
import 'package:cadence/podcasts/models.dart';
import 'package:cadence/ui/episode_lists.dart';
import 'package:cadence/ui/episodes.dart';
import 'package:cadence/ui/folder_pages.dart';
import 'package:cadence/ui/player_sheets.dart';
import 'package:cadence/ui/podcast_pages.dart';
import 'package:cadence/ui/podcasts_page.dart';
import 'package:cadence/ui/widgets.dart';
import 'package:cadence/ui/reading_now.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

void main() {
  quietSystem();

  for (final (label, size) in [('phone', phone), ('mac', mac)]) {
    testWidgets('podcast pages, $label', (t) async {
      await start(t, size: size);
      final pods = app.podcasts, night = pods.shows[1];
      pods
        ..saveFolder(
          const Folder(id: 'f1', name: 'Evenings'),
          pods.shows.take(2).map((s) => s.id),
        )
        ..queueAll(fresh, 'last')
        ..star(fresh[1], true)
        ..setPlayed(fresh[2], true);
      await visit(t, const PodcastsPage());
      expect(find.text('New Releases'), findsOneWidget);
      await shoot(t, 'pod-$label-1-home');
      app.settings.showList = true;
      await visit(t, const FolderPage('f1'));
      expect(find.text('Evenings'), findsWidgets);
      await shoot(t, 'pod-$label-2-folder');
      await visit(t, const NewReleases());
      expect(find.text('Play All'), findsOneWidget);
      await shoot(t, 'pod-$label-3-new');
      await visit(t, const InProgress());
      expect(find.text('Nothing here'), findsOneWidget);
      await visit(t, const UpNextPage());
      await shoot(t, 'pod-$label-5-upnext');
      await visit(t, const YourEpisodes());
      await shoot(t, 'pod-$label-6-yours');
      // Podcasts have neither.
      expect(find.textContaining('ookmark'), findsNothing);
      expect(find.textContaining('laylist'), findsNothing);
      await visit(t, const DownloadsPage());
      expect(find.text('Nothing here'), findsOneWidget);
      await visit(t, const HistoryPage());
      await visit(t, const StarredPage());
      expect(find.byType(EpisodeTile), findsOneWidget);

      pods.choose(night.id, Pref.group, Grouping.unplayed.index);
      await visit(t, ShowScreen(night));
      await shoot(t, 'pod-$label-9-show');
      await t.tap(find.bySemanticsLabel('Settings for this show'));
      await settle(t);
      await t.tap(find.text('Own Speed and Effects'));
      await settle(t);
      await shoot(t, 'pod-$label-10-settings');
      await end(t);
    });
  }

  testWidgets('looking for a show', (t) async {
    await start(t);
    final pods = app.podcasts, wanted = pods.shows.last;
    pods.saveFolder(const Folder(id: 'f1', name: 'Evenings'), [wanted.id]);
    app.settings.showList = true;
    await visit(t, const PodcastsPage());
    final field = find.byType(SearchField);
    final before = t.getTopLeft(field).dy;
    await t.tap(field);
    await settle(t, 40);
    // Out of the way of the keyboard, right under the title of the page.
    expect(t.getTopLeft(field).dy, lessThan(before));
    expect(t.getTopLeft(find.text('Shows')).dy, inInclusiveRange(90, 150));
    // One that lies in a folder is found as well.
    await t.enterText(field, wanted.title.toUpperCase());
    await settle(t);
    expect(find.byType(ShowRow), findsOneWidget);
    expect(find.text(wanted.title), findsWidgets);
    await shoot(t, 'pod-search');
    await t.enterText(field, 'even');
    await settle(t);
    expect(find.text('Evenings'), findsOneWidget);
    await t.enterText(field, 'qqq');
    await settle(t);
    expect(find.text('None of your shows match.'), findsOneWidget);
    await t.enterText(field, '');
    await settle(t);
    expect(find.byType(ShowRow), findsNWidgets(pods.shows.length - 1));
    await end(t);
  });

  testWidgets('swiping and picking episodes', (t) async {
    await start(t);
    final pods = app.podcasts, list = [...fresh];
    await visit(t, const NewReleases());
    final tile = find.byType(EpisodeTile);
    // A short way to the right puts it next, further puts it last.
    await t.drag(tile.at(0), const Offset(100, 0));
    await settle(t);
    expect(pods.upNext.single.id, list[0].id);
    // It takes a long way, so that nobody ends up there by chance.
    await t.drag(tile.at(1), const Offset(260, 0));
    await settle(t);
    await t.drag(tile.at(3), const Offset(190, 0));
    await settle(t);
    expect(pods.upNext.map((e) => e.id), [list[0].id, list[3].id, list[1].id]);
    await t.drag(tile.at(2), const Offset(-100, 0));
    await settle(t);
    expect(pods.state(list[2].id).archived, isTrue);
    expect(pods.fresh, hasLength(list.length - 1));

    await t.tap(find.bySemanticsLabel('More'));
    await settle(t);
    await t.tap(find.text('Select Episodes'));
    await settle(t);
    await t.tap(find.text('Select All'));
    await settle(t);
    await shoot(t, 'page-select');
    await t.tap(find.bySemanticsLabel('Mark as played'));
    await settle(t);
    expect(pods.state(list[0].id).played, isTrue);
    expect(find.text('Nothing here'), findsOneWidget);
    await end(t);
  });

  testWidgets('picking episodes leaves the list where it is', (t) async {
    await start(t, size: const Size(390, 520));
    final pods = app.podcasts, all = [...fresh];
    pods.queueAll(all, 'last');
    final dots = find.byIcon(CupertinoIcons.circle);

    // With all of it picked, a slip cannot take Up Next away.
    Future<void> guarded(String name) async {
      final line = [for (final e in pods.upNext) e.id];
      Future<void> press(String label) async {
        await t.tap(find.bySemanticsLabel(label).hitTestable().last);
        await settle(t);
      }

      Future<void> tryAll() async {
        await press('Remove from Up Next');
        await press('Mark as played');
        await press('More');
        await shoot(t, 'select-$name-4-all');
        await t.tap(find.text('Archive'));
        await settle(t);
      }

      await t.tap(find.text('Select All'));
      await settle(t);
      await tryAll();
      expect(find.text('Archive'), findsOneWidget, reason: 'still open');
      expect([for (final e in pods.upNext) e.id], line);
      expect(all.where((e) => pods.state(e.id).archived), isEmpty);
      await t.tapAt(const Offset(5, 5));
      await settle(t);
      await t.tap(find.text('Select None'));
      await settle(t);
    }

    // [row] finds the rows of the list on the screen, [frame] what holds it.
    Future<void> check(String name, Finder row, Finder frame) async {
      final view = find.descendant(
        of: frame,
        matching: find.byType(Scrollable),
      );
      double at() => t.state<ScrollableState>(view.first).position.pixels;
      await t.drag(view.first, const Offset(0, -260));
      await settle(t);
      final before = at();
      expect(before, greaterThan(100), reason: name);
      Finder titleOf(Episode e) => find.descendant(
        of: find.byKey(ValueKey(e.id)),
        matching: find.text(e.title),
      );
      final seen = [
        for (final e in all)
          if (titleOf(e).hitTestable().evaluate().isNotEmpty) e,
      ][1];
      Offset now() => t.getTopLeft(titleOf(seen));
      final place = now();

      await t.tap(find.bySemanticsLabel('More').hitTestable().last);
      await settle(t);
      expect(find.textContaining('Clear'), findsNothing);
      await shoot(t, 'select-$name-1-menu');
      await t.tap(find.text('Select Episodes'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      // On their way, from beyond the left edge.
      final dx = t.getTopLeft(dots.hitTestable().first).dx;
      expect(dx, lessThan(20), reason: name);
      final aside = now().dx - place.dx;
      expect(aside, inExclusiveRange(0, 35), reason: name);
      await shoot(t, 'select-$name-2-sliding');
      await settle(t);
      expect(t.getTopLeft(dots.hitTestable().first).dx, moreOrLessEquals(20));
      expect(at(), before, reason: name);
      expect(now(), place + const Offset(35, 0), reason: name);
      await t.tap(row.hitTestable().at(1));
      await settle(t);
      expect(find.text('1 selected'), findsOneWidget);
      await shoot(t, 'select-$name-3-picked');
      if (name != 'new') await guarded(name);
      await t.tap(find.text('Done').hitTestable().last);
      await settle(t);
      expect(dots, findsNothing);
      expect(at(), before, reason: name);
      expect(now(), place, reason: name);
    }

    await visit(t, const UpNextPage());
    await check('page', find.byType(EpisodeTile), find.byType(UpNextPage));
    await visit(t, const NewReleases());
    await check('new', find.byType(EpisodeTile), find.byType(NewReleases));

    await visit(t);
    await t.runAsync(() => app.player.playEpisode(all.first));
    await settle(t);
    unawaited(
      openContents(t.element(find.byType(ReadingNow)), app.player, tab: 'next'),
    );
    await settle(t, 10);
    await check(
      'player',
      find.byType(NextRow),
      find.ancestor(
        of: find.byType(NextSliver),
        matching: find.byType(CustomScrollView),
      ),
    );

    // Switched off in the settings, it is as with any list.
    app.settings.guardsLine = false;
    await visit(t, const UpNextPage());
    await t.tap(find.bySemanticsLabel('More').hitTestable().last);
    await settle(t);
    await t.tap(find.text('Select Episodes'));
    await settle(t);
    await t.tap(find.text('Select All'));
    await settle(t);
    await t.tap(find.bySemanticsLabel('Remove from Up Next').hitTestable());
    await settle(t);
    expect(
      [for (final e in pods.upNext) e.id],
      [all.first.id],
      reason: 'plays',
    );
    await end(t);
  });
}
