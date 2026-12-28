import 'package:cadence/core/models.dart';
import 'package:cadence/data/sections.dart';
import 'package:cadence/data/settings.dart';
import 'package:cadence/ui/book_page.dart';
import 'package:cadence/ui/covers.dart';
import 'package:cadence/ui/library_page.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'fakes.dart' show moreBooks;
import 'screens.dart';

/// A library with something in every row: the first Holmes is read, and two
/// books have quotes.
Future<void> fill(WidgetTester t) => t.runAsync(() async {
  final lib = app.library;
  await lib.setFinished(bookOf('li4'), true);
  await lib.setStatus(bookOf('li6'), ReadStatus.want);
  for (final (i, (id, text)) in const [
    ('li1', 'I declare after all there is no enjoyment like reading!'),
    (
      'li2',
      'Whenever I find myself growing grim about the mouth; whenever it is a '
          'damp, drizzly November in my soul; then, I account it high time to '
          'get to sea as soon as I can.',
    ),
  ].indexed) {
    await lib.addMark(
      bookOf(id),
      Mark(
        id: 'q$i',
        book: bookOf(id).id,
        text: text,
        color: 'yellow',
        cfi: '/6/4!/4/2',
        created: DateTime(2026),
      ),
    );
  }
});

void main() {
  quietSystem();

  Finder title(String s) =>
      find.descendant(of: find.byType(BookTile), matching: find.text(s));
  Future<void> to(WidgetTester t, Finder f) async {
    for (var i = 0; i < 20 && f.hitTestable().evaluate().isEmpty; i++) {
      await t.drag(find.byType(Scrollable).first, const Offset(0, -250));
      await settle(t);
    }
  }

  for (final (label, size, audio, paper) in [
    ('phone', phone, false, false),
    ('phone', phone, true, false),
    ('small', small, false, false),
    ('paper', phone, false, true),
  ]) {
    final name = '$label-${audio ? 'audiobooks' : 'books'}';
    testWidgets('all of a tab, $name', (t) async {
      await start(t, size: size);
      app.settings.paper = paper;
      await fill(t);
      await visit(t, LibraryPage(audio: audio));
      for (var i = 1; i < 9; i++) {
        await shoot(t, 'all-$name-$i');
        await t.drag(
          find.byType(Scrollable).first,
          Offset(0, -size.height * .72),
          warnIfMissed: false,
        );
        await settle(t);
      }
      await end(t);
    });
  }

  testWidgets('names lead on, and the rest is on the cover', (t) async {
    await start(t);
    await fill(t);
    await visit(t, const AllBooks(Lens(audio: false)));
    await to(t, title('Moby-Dick'));
    // How far it is, is a line on the cover.
    expect(find.text('64%'), findsNothing);
    await t.tap(title('Moby-Dick').hitTestable().first);
    await settle(t, 10);
    expect(find.byType(BookPage), findsOneWidget);
    Navigator.pop(t.element(find.byType(BookPage)));
    await settle(t, 10);
    await t.tap(
      find
          .descendant(
            of: find.byType(BookTile),
            matching: find.text('Herman Melville'),
          )
          .hitTestable()
          .first,
    );
    await settle(t, 10);
    expect(find.byType(ShelfPage), findsOneWidget);
    await shoot(t, 'books-author');
    Navigator.pop(t.element(find.byType(ShelfPage)));
    await settle(t, 10);

    // Neither the server nor the status in the menu, but what can be done.
    await t.longPress(find.byType(BookTile).hitTestable().first);
    await settle(t);
    await shoot(t, 'books-menu');
    for (final gone in ['abs.example', 'Audiobookshelf', 'Reading, ', '%']) {
      expect(
        find.descendant(
          of: find.byType(CupertinoPopupSurface),
          matching: find.textContaining(gone),
        ),
        findsNothing,
        reason: gone,
      );
    }
    expect(find.text('Status…'), findsOneWidget);
    await end(t);
  });

  testWidgets('a series is one on the shelf, and opens as one', (t) async {
    await start(t);
    await visit(t, const AllBooks(Lens(audio: false)));
    final series = find.byType(SeriesTile);
    await to(t, series);
    expect(find.text('Sherlock Holmes'), findsWidgets);
    expect(find.text('2 books'), findsOneWidget);
    expect(title('A Study in Scarlet'), findsNothing);
    await t.tap(series);
    await settle(t, 10);
    expect(find.byType(ShelfPage), findsOneWidget);
    expect(title('A Study in Scarlet'), findsOneWidget);
    expect(title('The Sign of the Four'), findsOneWidget);
    await shoot(t, 'books-series');
    // Or not, if that is not wanted.
    Navigator.pop(t.element(find.byType(ShelfPage)));
    await settle(t, 10);
    await t.tap(find.bySemanticsLabel('Order'));
    await settle(t);
    await shoot(t, 'books-order');
    await t.tap(find.text('Group by Series'));
    await settle(t, 10);
    expect(series, findsNothing);
    expect(app.settings.bySeries, isFalse);
    await end(t);
  });

  testWidgets('a tab shows the first of all, in the same order', (t) async {
    moreBooks = 12;
    addTearDown(() => moreBooks = 0);
    await start(t);
    app.settings.bySeries = false;
    final all = app.library.sections.all(const Lens(audio: false));
    expect(all.length, greaterThan(LibraryPage.top));
    await visit(t, const LibraryPage());
    await to(t, find.text('Show All'));
    for (final sort in [BookSort.title, BookSort.author]) {
      app.settings.sort = sort;
      await settle(t);
      final shelf = t.widget<BookShelf>(find.byType(BookShelf));
      expect(
        shelf.items.map((g) => g.books.single.id),
        app.library.sorted(all).take(LibraryPage.top).map((b) => b.id),
      );
    }
    expect(find.bySemanticsLabel('Order'), findsNothing);
    await shoot(t, 'books-top');
    await t.tap(find.text('Show All'));
    await settle(t, 10);
    expect(find.byType(AllBooks), findsOneWidget);
    await shoot(t, 'books-all');
    final shelf = t.widget<BookShelf>(find.byType(BookShelf).last);
    expect(shelf.items, hasLength(all.length));
    await end(t);
  });

  testWidgets('what the rows of BookOrbit are made of', (t) async {
    await start(t);
    await fill(t);
    final s = app.library.sections;
    const books = Lens(audio: false), heard = Lens(audio: true);
    expect(s.books(Section.next, books).map((b) => b.remote), ['li5']);
    expect(s.quotes(books), hasLength(2));
    expect(s.row(Section.mySeries, books).map((g) => g.name), [
      'Sherlock Holmes',
    ]);
    final shelf = app.library.shelved(s.all(books));
    expect(shelf.where((g) => g.books.length > 1), hasLength(1));
    expect(shelf.fold(0, (n, g) => n + g.books.length), s.all(books).length);
    // One of the two can be heard, so there is no series to group.
    expect(
      app.library.shelved(s.all(heard)).every((g) => g.books.length == 1),
      isTrue,
    );
    await end(t);
  });
}
