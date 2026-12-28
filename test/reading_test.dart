import 'dart:async';

import 'package:cadence/data/settings.dart';
import 'package:cadence/ui/reader.dart';
import 'package:cadence/reader/blocks.dart';
import 'package:cadence/reader/layout.dart';
import 'package:cadence/ui/reader_fonts.dart';
import 'package:cadence/ui/reader_sheets.dart';
import 'package:cadence/ui/theme.dart';
import 'package:cadence/ui/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color, ThemeMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

/// The fonts are read when the sheet first opens, and kept. A test that ends
/// before they are there would leave the next one waiting for them.
Future<void> openText(WidgetTester t) async {
  await t.tap(find.text('AA'));
  var there = false;
  final fonts = Future.wait([for (final f in ReaderFont.all) f.load()]);
  unawaited(fonts.then((_) => there = true));
  for (var i = 0; i < 200 && !there; i++) {
    await settle(t, 1);
  }
  expect(there, isTrue);
}

void main() {
  quietSystem();

  for (final (label, size) in [('phone', phone), ('mac', mac)]) {
    testWidgets('reading, $label', (t) async {
      await start(t, size: size);
      final book = bookOf('li4');
      await t.runAsync(() => app.library.textFile(book));
      await visit(t, ReaderScreen(book));
      await settle(t, 20);
      final state = t.state<ReaderScreenState>(find.byType(ReaderScreen));
      expect(state.session, isNotNull);
      await shoot(t, 'read-$label-1');
      final first = state.number;

      // A finger carries the page over.
      final g = await t.startGesture(Offset(size.width * .9, size.height * .8));
      await g.moveBy(const Offset(-30, 0));
      await g.moveBy(Offset(-size.width * .35, -20));
      await t.pump();
      await shoot(t, 'read-$label-2-turning');
      await g.moveBy(Offset(-size.width * .2, 0));
      await t.pump(const Duration(milliseconds: 200));
      await g.up();
      await settle(t, 10);
      expect(state.number, greaterThan(first));

      // Back with a tap on the left edge.
      await t.tapAt(Offset(12, size.height * .7));
      await settle(t, 10);
      expect(state.number, first);

      await t.tapAt(Offset(size.width / 2 + 40, size.height * .93));
      await settle(t);
      await shoot(t, 'read-$label-3-bars');

      await openText(t);
      await settle(t);
      await shoot(t, 'read-$label-4-text');
      expect(find.byType(TextSheet), findsOneWidget);
      app.settings
        ..page = ReaderTheme.sepia
        ..textSize = 23;
      await settle(t);
      await t.tap(find.text('Done'));
      await settle(t);
      await t.tapAt(Offset(size.width / 2 + 40, size.height * .5));
      await settle(t);

      // Hold a word, then colour it.
      final h = await t.startGesture(Offset(size.width * .2, size.height * .4));
      await t.pump(const Duration(milliseconds: 600));
      await h.moveBy(const Offset(60, 50));
      await t.pump();
      await h.up();
      await settle(t);
      await shoot(t, 'read-$label-5-select');
      expect(find.text('Copy'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Highlight in green'));
      await settle(t);
      final marks = app.library.marks(book.id).where((m) => m.isHighlight);
      expect(marks.single.color, 'green');
      expect(marks.single.cfi, startsWith('epubcfi('));
      await shoot(t, 'read-$label-6-highlight');

      app.settings.turn = PageTurn.scroll;
      await settle(t);
      await t.dragFrom(
        Offset(size.width / 2, size.height * .7),
        const Offset(0, -400),
      );
      await settle(t);
      await shoot(t, 'read-$label-7-scroll');
      await end(t);
      expect(app.library.place(book.id)?.cfi, startsWith('epubcfi('));
    });
  }

  testWidgets('white pages at night, and what lies over them', (t) async {
    await start(t);
    app.settings
      ..theme = ThemeMode.dark
      ..pageFollows = false
      ..page = ReaderTheme.white;
    final book = bookOf('li4');
    await t.runAsync(() => app.library.textFile(book));
    await visit(t, ReaderScreen(book));
    await settle(t, 20);
    await t.tapAt(const Offset(235, 785));
    await settle(t);
    // How far it is, but not how much is left of the chapter.
    expect(find.textContaining(' of '), findsWidgets);
    expect(find.textContaining('left in chapter'), findsNothing);
    await openText(t);
    await settle(t);
    Color? behind() {
      final box = t.widget<Container>(
        find
            .ancestor(
              of: find.byType(TextSheet),
              matching: find.byWidgetPredicate(
                (w) => w is Container && w.clipBehavior == Clip.antiAlias,
              ),
            )
            .first,
      );
      return (box.decoration! as BoxDecoration).color;
    }

    Color? ink() => t.widget<Text>(find.text('Justify text')).style!.color;
    await shoot(t, 'night-white-1');
    expect(contrast(ink()!, behind()!), greaterThan(12));
    expect(behind(), Palette.light.card);
    // The sheet goes dark along with the page beneath it.
    app.settings.pageFollows = true;
    await settle(t);
    await shoot(t, 'night-white-2-follows');
    expect(behind(), Palette.night.card);
    expect(contrast(ink()!, behind()!), greaterThan(12));
    await end(t);
  });

  testWidgets('a phone that is dark, and the pages someone picks', (t) async {
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await start(t);
    expect(app.settings.theme, ThemeMode.system);
    final book = bookOf('li4');
    await t.runAsync(() => app.library.textFile(book));
    await visit(t, ReaderScreen(book));
    await settle(t, 20);
    final state = t.state<ReaderScreenState>(find.byType(ReaderScreen));
    Color page() => state.paper.ground;
    expect(page(), papers[ReaderTheme.black]!.ground);
    await t.tapAt(const Offset(235, 785));
    await settle(t);
    await openText(t);
    await settle(t);
    // Whatever is tapped is what the pages turn to, in any order.
    for (final colour in [
      ReaderTheme.black,
      ReaderTheme.white,
      ReaderTheme.sepia,
      ReaderTheme.gray,
      ReaderTheme.white,
    ]) {
      await t.tap(find.bySemanticsLabel('${colour.name} pages'));
      await settle(t);
      expect(page(), papers[colour]!.ground, reason: colour.name);
    }
    await shoot(t, 'dark-phone-white-page');
    // By day it is as it was, and at night it is what was picked at night.
    app.settings.page = ReaderTheme.sepia;
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await settle(t);
    expect(page(), papers[ReaderTheme.sepia]!.ground);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await settle(t);
    expect(page(), papers[ReaderTheme.white]!.ground);
    app.settings.pageFollows = false;
    await settle(t);
    expect(page(), papers[ReaderTheme.sepia]!.ground);
    await end(t);
  });

  testWidgets('a font is there before the pages are set in it', (t) async {
    await start(t);
    final book = bookOf('li4');
    await t.runAsync(() => app.library.textFile(book));
    await visit(t, ReaderScreen(book));
    await settle(t, 20);
    await t.tapAt(const Offset(235, 785));
    await settle(t);
    await openText(t);
    await settle(t, 12);
    await t.tap(find.bySemanticsLabel('Bitter'));
    await settle(t, 12);
    expect(app.settings.font, 'Bitter');
    await shoot(t, 'font-1-bitter');
    final list = find.descendant(
      of: find.ancestor(
        of: find.bySemanticsLabel('Bitter'),
        matching: find.byType(Sideways),
      ),
      matching: find.byType(ListView),
    );
    await t.drag(list, const Offset(-420, 0));
    await settle(t);
    await shoot(t, 'font-2-more');
    await t.tap(find.text('Done'));
    await settle(t);
    await shoot(t, 'font-3-page');
    // The next time, the one in use is in sight.
    app.settings.font = 'OpenDyslexic';
    await openText(t);
    await settle(t, 12);
    expect(find.bySemanticsLabel('OpenDyslexic').hitTestable(), findsOneWidget);
    await end(t);
  });

  test('San Francisco has no serif behind it', () {
    PageStyle style(String family) => PageStyle(
      width: 300,
      height: 500,
      family: family,
      size: 18,
      lineHeight: 1.4,
      justify: false,
      bold: false,
      ink: const Color(0xff000000),
      faint: const Color(0xff888888),
      accent: const Color(0xff0000ff),
      bookFonts: const {},
    );
    expect(style(systemFont).letters(const Look()).fontFamilyFallback, null);
    expect(
      style('Georgia').letters(const Look()).fontFamilyFallback,
      contains('Source Serif'),
    );
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      debugDefaultTargetPlatformOverride = platform;
      final names = [for (final f in ReaderFont.all) f.name];
      debugDefaultTargetPlatformOverride = null;
      expect(names.toSet(), hasLength(names.length));
      expect(names.contains('San Francisco'), platform == TargetPlatform.iOS);
      expect(names, containsAll(['Literata', 'OpenDyslexic', 'Source Serif']));
      expect(ReaderFont.of('Gone').name, 'Source Serif');
    }
  });
}
