import 'package:flutter/widgets.dart'
    show CustomScrollView, Offset, Rect, Scrollable, ScrollableState, Size;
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

  for (final size in [phone, small, const Size(430, 932)]) {
    testWidgets('as much space between all tabs, ${size.width}', (t) async {
      await start(t, size: size);
      await visit(t);
      const names = ['Home', 'Books', 'Audiobooks', 'Podcasts', 'Search'];
      List<Rect> places() => [
        for (final n in names) t.getRect(find.text(n).last),
      ];
      final at = places();
      final between = [
        for (var i = 1; i < at.length; i++) at[i].left - at[i - 1].right,
      ];
      for (final space in between) {
        expect(space, closeTo(between.first, 3), reason: '$between');
      }
      // At the edges there is half of it.
      expect(at.first.left, closeTo(between.first / 2, 2));
      expect(size.width - at.last.right, closeTo(between.first / 2, 2));
      // None of them moves when another one is opened.
      await t.tap(find.text('Podcasts').last);
      await settle(t);
      for (final (i, r) in places().indexed) {
        expect(r.center.dx, closeTo(at[i].center.dx, .5));
      }
      await end(t);
    });
  }
}
