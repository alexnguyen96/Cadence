import 'dart:async';

import 'package:cadence/data/settings.dart';
import 'package:cadence/data/storage.dart';
import 'package:cadence/ui/episodes.dart' show Handle;
import 'package:cadence/ui/home.dart';
import 'package:cadence/ui/settings_page.dart' show openSettings;
import 'package:cadence/ui/widgets.dart' show BoldIcon;
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart'
    show
        Brightness,
        Column,
        CustomScrollView,
        SizedBox,
        Offset,
        Rect,
        Scrollable,
        ScrollableState,
        Size;
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

/// The names of the tabs in the bar, from left to right.
List<String> bar(WidgetTester t) {
  final on = <(double, String)>[];
  for (final tab in HomeTab.values) {
    for (final icon in {tab.icon, tab.open}) {
      final f = find.byWidgetPredicate((w) => w is BoldIcon && w.icon == icon);
      for (final e in f.hitTestable().evaluate()) {
        final at = t.getCenter(find.byElementPredicate((x) => x == e));
        if (at.dy > t.view.physicalSize.height / 2 - 100) {
          on.add((at.dx, tab.label));
        }
      }
    }
  }
  on.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, name) in on) name];
}

/// Scrolls the settings to where the tabs are chosen.
Future<void> toTabs(WidgetTester t) async {
  await t.dragUntilVisible(
    find.text('Tabs'),
    find.byType(Scrollable).last,
    const Offset(0, -200),
  );
  await Scrollable.ensureVisible(t.element(find.text('Tabs')), alignment: .5);
  await settle(t);
}

void main() {
  quietSystem();

  for (final (label, size) in [
    ('phone', phone),
    ('small', small),
    ('mac', mac),
  ]) {
    testWidgets('the tabs, $label', (t) async {
      await start(t, size: size);
      await visit(t);
      expect(find.text('Home'), findsWidgets);
      await shoot(t, '$label-1-now');
      final wide = size == mac;
      for (final tab in ['Books', 'Audiobooks', 'Podcasts', 'Search']) {
        final f = find.text(tab);
        await t.tap(wide ? f.first : f.last, warnIfMissed: false);
        await settle(t);
        await shoot(t, '$label-2-${tab.toLowerCase()}');
      }
      if (wide) return end(t);
      // The open tab once more leads back up.
      final tab = find.text('Home');
      await t.tap(tab.last);
      await settle(t);
      final list = find.byType(CustomScrollView).hitTestable().first;
      final at = t
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      await t.drag(list, const Offset(0, -300));
      await settle(t, 10);
      expect(at.pixels, greaterThan(200));
      await t.tap(tab.last);
      await settle(t, 10);
      expect(at.pixels, 0);
      await end(t);
    });
  }

  for (final size in [phone, small, const Size(375, 667)]) {
    testWidgets('tabs as in Apple Music, ${size.width}', (t) async {
      await start(t, size: size);
      await visit(t);
      const names = ['Home', 'Books', 'Audiobooks', 'Podcasts', 'Search'];
      Rect name(String n) => t.getRect(find.text(n).last);
      Rect icon(String n) => t.getRect(
        find
            .descendant(
              of: find
                  .ancestor(
                    of: find.text(n).last,
                    matching: find.byType(Column),
                  )
                  .first,
              matching: find.byType(BoldIcon),
            )
            .first,
      );
      void check() {
        for (final (i, n) in names.indexed) {
          // The middle of a fifth of the screen, whatever the name.
          final middle = size.width / 5 * (i + .5);
          expect(icon(n).center.dx, closeTo(middle, .1), reason: n);
          expect(name(n).center.dx, closeTo(middle, .1), reason: n);
          expect(name(n).top - icon(n).bottom, closeTo(4, .1), reason: n);
        }
      }

      check();
      await t.tap(find.text('Audiobooks').last);
      await settle(t);
      check();
      await shoot(t, 'tabs-${size.width.round()}');
      // The largest letters of the system.
      t.platformDispatcher.textScaleFactorTestValue = 3.1;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await settle(t);
      // Some cards on the pages have no room for them. This is about the tabs.
      t.takeException();
      expect(name('Audiobooks').width, lessThan(size.width / 5));
      expect(name('Audiobooks').bottom, lessThanOrEqualTo(size.height));
      await end(t);
    });
  }

  testWidgets('tabs in an order of their own', (t) async {
    await start(t);
    await visit(t);
    const all = ['Home', 'Books', 'Audiobooks', 'Podcasts', 'Search'];
    expect(bar(t), all);
    await t.tap(find.text('Books').last);
    await settle(t);

    unawaited(openSettings(Home.context!));
    await settle(t);
    await toTabs(t);
    await shoot(t, 'settings-tabs');
    await t.tap(find.text('Tabs').hitTestable());
    await settle(t);
    await shoot(t, 'tabs-page');

    // Podcasts come first.
    await t.timedDrag(
      find.byType(Handle).at(3),
      const Offset(0, -52.0 * 3 - 20),
      const Duration(milliseconds: 600),
    );
    await settle(t);
    // The tab that is open goes, and so does Home.
    await t.tap(find.bySemanticsLabel('Hide Books'));
    await settle(t);
    await t.tap(find.bySemanticsLabel('Hide Home'));
    await settle(t);
    expect(HomeTab.shown(app.settings), [
      HomeTab.podcasts,
      HomeTab.audiobooks,
      HomeTab.search,
    ]);
    await shoot(t, 'tabs-page-arranged');
    await t.tap(find.text('Done'));
    await settle(t, 10);
    expect(bar(t), ['Podcasts', 'Audiobooks', 'Search']);
    expect(find.byType(HomeTab.podcasts.page.runtimeType), findsOneWidget);
    // Each has a third of the screen.
    for (final (i, n) in bar(t).indexed) {
      expect(
        t.getCenter(find.text(n).last).dx,
        closeTo(phone.width / 3 * (i + .5), .1),
      );
    }
    await shoot(t, 'tabs-three');

    // The last one that leads to the settings has no eye.
    app.settings.hideRow('tabs:audiobooks', true);
    unawaited(openSettings(Home.context!));
    await settle(t);
    await toTabs(t);
    await t.tap(find.text('Tabs').hitTestable());
    await settle(t);
    expect(find.bySemanticsLabel('Hide Podcasts'), findsNothing);
    expect(find.bySemanticsLabel('Hide Search'), findsOneWidget);
    await shoot(t, 'tabs-page-last');

    // Only the icons.
    app.settings.hideRow('tabs:audiobooks', false);
    await settle(t);
    await t.tap(find.byType(CupertinoSwitch).hitTestable());
    await settle(t);
    expect(app.settings.tabNames, isFalse);
    await t.tap(find.text('Done'));
    await settle(t, 10);
    expect(bar(t), ['Podcasts', 'Audiobooks', 'Search']);
    expect(find.text('Audiobooks'), findsNothing);
    expect(find.bySemanticsLabel('Audiobooks'), findsWidgets);
    await shoot(t, 'tabs-icons-three');

    // The keys follow the row, and a hidden tab is still found.
    await t.sendKeyEvent(LogicalKeyboardKey.digit2);
    await settle(t);
    await shoot(t, 'tabs-icons-second');
    expect(find.text('Audiobooks').hitTestable(), findsWidgets);
    await t.sendKeyEvent(LogicalKeyboardKey.digit4);
    await settle(t);
    expect(find.text('Audiobooks').hitTestable(), findsWidgets);
    Home.show(HomeTab.books);
    await settle(t);
    expect(find.text('Books').hitTestable(), findsWidgets);
    expect(bar(t), ['Podcasts', 'Audiobooks', 'Search']);

    // They are the same after a new start, which begins with the first.
    await t.pumpWidget(const SizedBox());
    await visit(t);
    expect(bar(t), ['Podcasts', 'Audiobooks', 'Search']);
    expect(find.text('Podcasts').hitTestable(), findsWidgets);
    await end(t);
  });

  test('without a tab that leads to the settings, all are shown', () async {
    final s = Settings(MemoryStorage());
    for (final p in HomeTab.values) {
      if (p != HomeTab.search) s.hideRow('tabs:${p.name}', true);
    }
    expect(HomeTab.shown(s), HomeTab.values);
    s.hideRow('tabs:books', false);
    expect(HomeTab.shown(s), [HomeTab.books, HomeTab.search]);
  });

  for (final (label, size, paper, dark) in [
    ('phone', phone, false, false),
    ('dark', phone, false, true),
    ('paper', phone, true, false),
    ('small', small, false, false),
    ('rail', const Size(700, 900), false, false),
    ('rail-paper', const Size(700, 900), true, false),
    ('mac', mac, false, false),
  ]) {
    testWidgets('tabs with icons only, $label', (t) async {
      if (dark) {
        t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      }
      final rail = label.startsWith('rail');
      if (rail) debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await start(t, size: size);
      app.settings
        ..paper = paper
        ..tabNames = false;
      await visit(t);
      await shoot(t, 'icons-$label');
      Home.show(HomeTab.podcasts);
      await settle(t);
      await shoot(t, 'icons-$label-podcasts');
      if (size == phone || size == small) {
        final icons = find.byType(BoldIcon).hitTestable();
        for (var i = 0; i < 5; i++) {
          final f = icons.at(icons.evaluate().length - 5 + i);
          expect(t.getCenter(f).dx, closeTo(size.width / 5 * (i + .5), .1));
        }
        // All of the bar can be tapped, not only the icons.
        final icon = t.getCenter(icons.last);
        await t.tapAt(icon - const Offset(0, 22));
        await settle(t);
        expect(find.byType(HomeTab.search.page.runtimeType), findsOneWidget);
        await t.tapAt(Offset(size.width / 5 * 3 + 4, icon.dy + 22));
        await settle(t);
        expect(find.byType(HomeTab.podcasts.page.runtimeType), findsOneWidget);
      }
      app.settings.hideRow('tabs:audiobooks', true);
      app.settings.tabNames = true;
      await settle(t);
      await shoot(t, 'icons-$label-four');
      await end(t);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
