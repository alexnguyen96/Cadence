import 'package:flutter/widgets.dart'
    show CustomScrollView, Scrollable, ScrollableState;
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
}
