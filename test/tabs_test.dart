import 'package:cadence/ui/widgets.dart' show BoldIcon;
import 'package:flutter/widgets.dart'
    show
        Column,
        CustomScrollView,
        Offset,
        Rect,
        Scrollable,
        ScrollableState,
        Size;
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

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
}
