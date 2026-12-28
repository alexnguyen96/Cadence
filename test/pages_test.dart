import 'package:cadence/ui/player.dart';
import 'package:cadence/ui/covers.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cadence/core/models.dart';
import 'package:cadence/data/covers.dart';
import 'package:cadence/data/downloads.dart' show Kept;
import 'package:cadence/data/files_base.dart' show MemoryFiles;
import 'package:cadence/data/sections.dart';
import 'package:cadence/data/settings.dart';
import 'package:cadence/servers/server.dart' show CoverSource;
import 'package:cadence/ui/book_page.dart';
import 'package:cadence/ui/book_views.dart';
import 'package:cadence/ui/episodes.dart' show Handle;
import 'package:cadence/ui/library_page.dart';
import 'package:cadence/ui/discover_page.dart';
import 'package:cadence/ui/podcast_pages.dart';
import 'package:cadence/ui/reader.dart';
import 'package:cadence/ui/reading_now.dart';
import 'package:cadence/ui/search_page.dart';
import 'package:cadence/ui/settings_page.dart';
import 'package:cadence/ui/theme.dart';
import 'package:cadence/ui/widgets.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart' hide Skip;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';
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
    // Among the books and the audiobooks, and further down on its server.
    expect(find.text('A Study in Scarlet'), findsNWidgets(2));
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
    await t.tap(find.text('Home').hitTestable());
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

  testWidgets('every place to search in, and what to search by', (t) async {
    await start(t);
    await visit(t, const SearchPage());
    await shoot(t, 'search-1-shelf');
    final server = app.library.nameOf(app.library.accounts.first);
    await t.enterText(find.byType(CupertinoSearchTextField), 'doyle');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    await shoot(t, 'search-2-words');
    for (final title in ['Books', 'Audiobooks', 'Podcasts']) {
      expect(
        find.widgetWithText(SectionTitle, title, skipOffstage: false),
        findsOneWidget,
      );
    }
    await t.drag(find.byType(CustomScrollView).first, const Offset(0, -900));
    await settle(t);
    expect(find.widgetWithText(SectionTitle, server), findsOneWidget);
    await shoot(t, 'search-2-words-end');
    await t.drag(find.byType(CustomScrollView).first, const Offset(0, 2000));
    await settle(t);

    // The words come along to the page of one place.
    await t.tap(find.widgetWithText(SectionTitle, 'Books'));
    await settle(t, 10);
    final page = find.byType(ScopePage);
    Finder pill(String text) => find.descendant(
      of: find.descendant(of: page, matching: find.byType(Chips<SearchBy>)),
      matching: find.text(text, skipOffstage: false),
    );
    await shoot(t, 'search-3-books');
    for (final name in ['All', 'Titles', 'Authors', 'Series', 'Genres']) {
      expect(pill(name), findsOneWidget);
    }
    expect(pill('Narrators'), findsNothing);
    expect(pill('Episodes'), findsNothing);
    expect(
      find.descendant(of: page, matching: find.byType(BookRow)),
      findsNWidgets(2),
    );
    await t.tap(pill('Titles'));
    await settle(t);
    expect(
      find.descendant(of: page, matching: find.byType(BookRow)),
      findsNothing,
    );
    expect(find.text('Nothing found'), findsOneWidget);
    await t.tap(pill('Authors'));
    await settle(t);
    await shoot(t, 'search-4-authors');
    expect(
      find.descendant(
        of: find.byType(BundleRow),
        matching: find.text('Arthur Conan Doyle'),
      ),
      findsOneWidget,
    );
    Navigator.pop(t.element(page));
    await settle(t, 10);

    // Those who read aloud are only asked for among the audiobooks.
    await visit(t, const ScopePage(SearchScope.audiobooks()));
    expect(pill('Narrators'), findsOneWidget);
    await shoot(t, 'search-5-audiobooks');

    await visit(t, const ScopePage(SearchScope.podcasts(), words: 'night'));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    await shoot(t, 'search-6-podcasts');
    expect(pill('Titles'), findsNothing);
    await t.tap(pill('Episodes'));
    await settle(t);
    expect(find.byType(ShowRow), findsNothing);
    await shoot(t, 'search-7-episodes');
    await visit(t, ScopePage(SearchScope.server(app.library.accounts.first)));
    await shoot(t, 'search-8-server');
    expect(find.text(server), findsWidgets);
    await end(t);
  });

  testWidgets('authors with any number of books', (t) async {
    await start(t);
    final all = app.library.books.toList();
    final read = [
      for (final b in all)
        if (b.readable) b,
    ];
    final heard = [
      for (final b in all)
        if (b.audio && !b.readable) b,
    ];
    List<Book> some(List<Book> of, int n) => [
      for (var i = 0; i < n; i++) of[i % of.length],
    ];
    var opened = 0;
    Widget strip(List<Book> of, bool flat, List<(String, int)> authors) =>
        CardStrip(
          height: AuthorCard.height(flat),
          count: authors.length,
          card: (_, i) => AuthorCard(
            authors[i].$1,
            some(of, authors[i].$2),
            flat: flat,
            onTap: () => opened++,
          ),
        );
    const many = [
      ('Arthur Conan Doyle', 9),
      ('Jane Austen', 7),
      ('Ursula K. Le Guin', 5),
      ('Fyodor Mikhailovich Dostoyevsky', 4),
      ('H. G. Wells', 3),
      ('Mary Wollstonecraft Shelley', 2),
      ('Plato', 1),
    ];
    for (final (name, theme) in [
      ('light', ThemeMode.light),
      ('dark', ThemeMode.dark),
      ('paper', null),
    ]) {
      if (theme == null) {
        app.settings.paper = true;
      } else {
        app.settings.theme = theme;
      }
      t.view.physicalSize = const Size(2560, 844) * 2;
      await visit(
        t,
        CupertinoPageScaffold(
          child: Column(
            children: [
              const SizedBox(height: 60),
              strip(read, false, many),
              const SizedBox(height: 20),
              strip(heard, true, many),
            ],
          ),
        ),
      );
      await settle(t);
      await shoot(t, 'authors-$name');
    }
    await t.tap(find.bySemanticsLabel('Plato, 1 book').first);
    expect(opened, 1);
    await end(t);
  });

  testWidgets('the next in a series shows its page first', (t) async {
    await start(t);
    await t.runAsync(
      () => app.library.setStatus(bookOf('li4'), ReadStatus.read),
    );
    await visit(t, const LibraryPage());
    final card = find.byType(NextCard);
    await t.scrollUntilVisible(
      card,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(t);
    await shoot(t, 'next-1');
    for (final b in ['li5', 'li4']) {
      final book = bookOf(b);
      await t.tap(
        find
            .descendant(
              of: card,
              matching: find.bySemanticsLabel('${book.title}, ${book.author}'),
            )
            .first,
      );
      await settle(t, 10);
      expect(find.byType(ReaderScreen), findsNothing);
      expect(t.widget<BookPage>(find.byType(BookPage)).book.id, book.id);
      Navigator.pop(t.element(find.byType(BookPage)));
      await settle(t, 10);
    }
    await end(t);
  });

  testWidgets('clearing podcasts leaves audiobooks, and the other way', (
    t,
  ) async {
    await start(t);
    final d = app.downloads;
    await t.runAsync(() async {
      await app.files.put('covers/x', Uint8List(5000));
      for (final key in [
        for (final e in fresh.take(2)) 'episode:${e.id}',
        'audio:${bookOf('li1').id}',
        'text:${bookOf('li4').id}',
      ]) {
        await d.add(key, (_, _) async => Kept([key], 40 * 1000 * 1000));
      }
    });
    int of(String kind) => d.keys.where((k) => k.startsWith('$kind:')).length;
    expect((of('episode'), of('audio'), of('text')), (2, 1, 1));
    // What plays keeps its file.
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await visit(t);
    unawaited(openSettings(t.element(find.byType(ReadingNow))));
    await settle(t);
    await t.dragUntilVisible(
      find.text('Downloads and Caches'),
      find.byType(Scrollable).last,
      const Offset(0, -200),
    );
    await settle(t);
    await t.tap(find.text('Downloads and Caches'));
    await settle(t);
    await shoot(t, 'storage-1');
    Future<void> clear(String what) async {
      await t.tap(find.text('Clear $what…'));
      await settle(t);
      await shoot(t, 'storage-2-ask');
      await t.tap(find.text('Clear').last);
      await settle(t);
    }

    await clear('Podcasts');
    expect((of('episode'), of('audio'), of('text')), (1, 1, 1));
    expect(app.podcasts.isDownloaded(fresh.first.id), isTrue);
    await t.runAsync(app.player.close);
    await clear('Podcasts');
    await clear('Audiobooks');
    expect((of('episode'), of('audio'), of('text')), (0, 0, 1));
    await t.tap(find.text('Clear Covers'));
    await settle(t);
    expect(await app.files.has('covers/x'), isFalse);
    await shoot(t, 'storage-3-cleared');
    await end(t);
  });

  for (final (what, bad) in [
    ('a busy server', () => http.Response('', 500)),
    ('no connection', () => throw http.ClientException('closed')),
    ('an old sign-in', () => http.Response('', 401)),
    ('a page instead', () => http.Response('<html>${'Hello ' * 40}', 200)),
  ]) {
    testWidgets('covers come after all: $what', (t) async {
      await start(t);
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      var well = false;
      net.on(
        'GET',
        'https://abs.example/api/items/(\\w+)/cover',
        (_, m) => well ? covers[m[1]]! : bad(),
      );
      await visit(t);
      await settle(t, 10);
      final standIns = find.byWidgetPredicate(
        (w) => '${w.runtimeType}' == '_Cloth',
      );
      expect(standIns, findsWidgets);
      well = true;
      // Nobody touches anything.
      await t.pump(const Duration(seconds: 12));
      await settle(t, 10);
      expect(standIns, findsNothing);
      await shoot(t, 'covers-after-all');
      await end(t);
    });
  }

  testWidgets('no cover is asked for while nobody looks', (t) async {
    await start(t);
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    var well = false;
    net.on(
      'GET',
      'https://abs.example/api/items/(\\w+)/cover',
      (_, m) => well ? covers[m[1]]! : http.Response('', 500),
    );
    await visit(t);
    await settle(t);
    final standIns = find.byWidgetPredicate(
      (w) => '${w.runtimeType}' == '_Cloth',
    );
    expect(standIns, findsWidgets);
    void become(AppLifecycleState s) =>
        t.binding.handleAppLifecycleStateChanged(s);
    become(AppLifecycleState.inactive);
    become(AppLifecycleState.hidden);
    become(AppLifecycleState.paused);
    await settle(t);
    net.requests.clear();
    await t.pump(const Duration(minutes: 5));
    await settle(t);
    expect(net.to('GET', '/cover'), isEmpty);
    well = true;
    become(AppLifecycleState.hidden);
    become(AppLifecycleState.inactive);
    become(AppLifecycleState.resumed);
    await settle(t, 10);
    expect(standIns, findsNothing);
    await end(t);
  });

  test('covers are asked for a few at a time', () async {
    var now = 0, most = 0, asked = 0;
    final some = Covers(
      MockClient((r) async {
        most = math.max(most, ++now);
        asked++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        now--;
        if (r.url.path == '/3') throw http.ClientException('closed');
        return http.Response.bytes(Uint8List(100), 200);
      }),
      MemoryFiles(),
    );
    final all = await Future.wait([
      for (var i = 0; i < 40; i++)
        some
            .bytes(CoverSource('$i', 'https://abs.example/$i'))
            .then((b) => b?.length, onError: (_) => -1),
    ]);
    expect(most, 6);
    expect(asked, 40);
    // One that fails keeps none of the others waiting.
    expect(all.where((n) => n == 100), hasLength(39));
  });

  test('half a cover is shown, but not kept', () async {
    Uint8List jpeg(List<int> end) => Uint8List.fromList([
      0xff, 0xd8, ...List.filled(200, 1), ...end, //
    ]);
    var sent = jpeg([]);
    final files = MemoryFiles();
    final some = Covers(
      MockClient((_) async => http.Response.bytes(sent, 200)),
      files,
    );
    const source = CoverSource('a', 'https://abs.example/a');
    expect(await some.bytes(source), sent);
    expect(await files.has(Covers.nameOf(source)), isFalse);
    sent = jpeg([0xff, 0xd9]);
    expect(await some.bytes(source), sent);
    expect(await files.has(Covers.nameOf(source)), isTrue);
  });
}
