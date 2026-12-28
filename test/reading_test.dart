import 'package:cadence/data/settings.dart';
import 'package:cadence/ui/reader.dart';
import 'package:cadence/ui/reader_sheets.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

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

      await t.tap(find.text('AA'));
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
}
