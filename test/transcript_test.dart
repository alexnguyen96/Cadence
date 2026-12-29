import 'dart:async';

import 'package:cadence/podcasts/ads/sponsor.dart' show Cue;
import 'package:cadence/podcasts/lines.dart';
import 'package:cadence/ui/awake.dart';
import 'package:cadence/ui/player.dart';
import 'package:cadence/ui/player_sheets.dart';
import 'package:cadence/ui/reading_now.dart';
import 'package:cadence/ui/transcript.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

/// Lines of six to nine seconds and of different lengths, by two people.
final _talk = [
  for (var i = 0; i < 80; i++)
    Cue(
      i * 8,
      i * 8 + 7,
      'Line ${i + 1} begins. ${'It was late when the lamp was lit, and nobody '
          'had thought to ask what it saw. '.substring(0, 20 + i * 37 % 58).trim()}.',
      speaker: i % 5 < 3 ? 'Ada' : 'Ben',
    ),
];

Finder _line(int n) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      (w.data ?? w.textSpan!.toPlainText()).startsWith('Line $n begins'),
);

/// Where the page begins, below the field to search in.
double _page(WidgetTester t) => t
    .getTopLeft(
      find.descendant(
        of: find.byType(TranscriptView),
        matching: find.byType(CustomScrollView),
      ),
    )
    .dy;

double _topOf(WidgetTester t, int n) => t.getTopLeft(_line(n)).dy - _page(t);

/// The first line, below its speaker's name if it has one.
final _atTop = inInclusiveRange(20, 62);

Future<void> _open(WidgetTester t, double at, {List<Cue>? cues}) async {
  await visit(t);
  await t.runAsync(() => app.player.playEpisode(fresh.first));
  await settle(t);
  app.player.cues = cues ?? _talk;
  await t.runAsync(() => app.player.seek(at));
  unawaited(openContents(t.element(find.byType(ReadingNow)), app.player));
  await settle(t);
  await t.ensureVisible(find.text('Transcript'));
  await t.pump();
  await t.tap(find.text('Transcript'));
  await t.pump();
}

/// The player gets there by playing.
void _play(double at) {
  engine.position += at - app.player.position.value;
  app.player.tick();
}

Future<void> _until(WidgetTester t, double at) async {
  _play(at);
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
  await settle(t, 2);
}

void main() {
  quietSystem();

  test('scraps become lines', () {
    final lines = linesOf(const [
      Cue(0, 2, 'It was late when'),
      Cue(2, 4, 'the lamp was lit, and nobody asked.'),
      Cue(4, 6, 'Why not?', speaker: ''),
      Cue(6, 8, 'I was asleep.', speaker: 'Ben'),
      Cue(20, 21, 'And then?', speaker: 'Ben'),
    ]);
    expect(
      [for (final l in lines) l.text],
      [
        'It was late when the lamp was lit, and nobody asked.',
        'Why not?',
        'I was asleep.',
        'And then?',
      ],
    );
    expect((lines.first.from, lines.first.to), (0, 4));
  });

  test('words are said one after the other', () {
    final line = linesOf(const [
      Cue(10, 12, 'It was late when'),
      Cue(12, 20, 'the lamp was lit'),
    ]).single;
    String by(double at) => line.text.substring(0, line.saidBy(at));
    expect(by(9), '');
    expect(by(10), 'It');
    expect(by(11), 'It was late');
    expect(by(11.9), 'It was late when');
    // The second scrap has a time of its own.
    expect(by(12), 'It was late when the');
    // It is not stretched over the silence that follows.
    expect(by(13.7), 'It was late when the lamp was lit');
    expect(by(99), line.text);
    var last = 0;
    for (var at = 9.0; at < 21; at += .1) {
      expect(line.saidBy(at), greaterThanOrEqualTo(last));
      last = line.saidBy(at);
    }
  });

  test('a whole paragraph is taken apart', () {
    const s = 'Nobody had thought to ask what the lamp saw that evening.';
    final text = List.filled(12, s).join(' ');
    final lines = linesOf([Cue(0, 60, text), Cue(60, 60, 'So.')]);
    expect(lines.map((l) => l.text).join(' '), '$text So.');
    for (final (i, l) in lines.indexed) {
      expect(l.text.length, lessThanOrEqualTo(170));
      if (i > 0) expect(l.from, closeTo(lines[i - 1].to, .001));
    }
    // Nobody knows when each word was said, so all of it lights up.
    expect(lines.first.saidBy(.1), s.length);
    // Without a full stop anywhere, too.
    final long = List.filled(90, 'lamp').join(' ');
    final parts = linesOf([Cue(0, 9, long)]);
    expect(parts.map((l) => l.text).join(' '), long);
    expect(parts.length, greaterThan(2));
    // One without an end lasts until the next.
    final open = linesOf(const [Cue(5, 5, 'One two'), Cue(6, 6, 'three')]);
    expect(open.single.saidBy(5), 3);
    expect(open.single.saidBy(5.8), 7);
  });

  testWidgets('the line that is spoken is at the top', (t) async {
    await start(t);
    // It opens there, before anything has moved.
    await _open(t, 8 * 39 + 1);
    expect(_topOf(t, 40), _atTop);
    await settle(t);
    expect(_topOf(t, 40), _atTop);
    await shoot(t, 'follow-1');

    // It glides on, line by line, and does not jump.
    for (var n = 41; n < 46; n++) {
      final was = _topOf(t, n);
      _play(8.0 * (n - 1));
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      await t.pump(const Duration(milliseconds: 240));
      expect(_topOf(t, n), lessThan(was));
      expect(_topOf(t, n), greaterThan(62));
      await t.pump(const Duration(milliseconds: 500));
      expect(_topOf(t, n), _atTop, reason: 'line $n');
    }
    await shoot(t, 'follow-2');

    // Back and ahead, near and far.
    for (final n in [44, 41, 47, 3, 1, 78, 80, 20]) {
      await _until(t, 8.0 * (n - 1) + 3);
      expect(_topOf(t, n), _atTop, reason: 'line $n');
      if (n == 80 || n == 1) await shoot(t, 'follow-3-line-$n');
    }

    // The screen stays on while someone speaks, and no longer.
    expect(Awake.isKept, isTrue);
    await t.runAsync(app.player.toggle);
    await settle(t);
    expect(app.player.playing, isFalse);
    expect(Awake.isKept, isFalse);
    await t.runAsync(app.player.toggle);
    await settle(t);
    expect(Awake.isKept, isTrue);

    // Half of the words are said by now.
    final span = t.widget<Text>(_line(20)).textSpan! as TextSpan;
    final said = span.children!.cast<TextSpan>().map((s) => s.style!.color);
    expect(said.toSet(), hasLength(2));
    Navigator.pop(t.element(find.byType(TranscriptView)));
    await settle(t, 10);
    expect(Awake.isKept, isFalse);
    await end(t);
  });

  testWidgets('someone who scrolls is left alone', (t) async {
    await start(t);
    await _open(t, 8 * 39 + 1);
    await settle(t);
    final page = find.byType(TranscriptView);
    final back = find.text('Back to Now');

    // A nudge springs back.
    await t.drag(page, const Offset(0, 80));
    await t.pump(const Duration(milliseconds: 300));
    expect(_topOf(t, 40), greaterThan(62));
    expect(back, findsNothing);
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 600));
    expect(_topOf(t, 40), _atTop);

    // Further away it stays, whatever is said.
    await t.drag(page, const Offset(0, -900));
    await settle(t, 10);
    expect(back, findsOneWidget);
    await shoot(t, 'follow-4-away');
    final list = t.state<ScrollableState>(
      find
          .descendant(
            of: find.descendant(
              of: page,
              matching: find.byType(CustomScrollView),
            ),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final at = list.position.pixels;
    await _until(t, 8.0 * 40 + 1);
    await t.pump(const Duration(seconds: 9));
    expect(list.position.pixels, at);

    // Until it is asked for.
    await t.tap(back);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(back, findsNothing);
    expect(_topOf(t, 41), _atTop);

    // Or until the talk gets to where they are.
    await t.drag(page, const Offset(0, -400));
    await settle(t, 10);
    expect(back, findsOneWidget);
    for (var n = 42; n < 52 && back.evaluate().isNotEmpty; n++) {
      await _until(t, 8.0 * (n - 1) + 1);
    }
    expect(back, findsNothing);
    await _until(t, 8.0 * 51 + 1);
    expect(_topOf(t, 52), _atTop);

    // A line that is tapped is played, and followed.
    await t.drag(page, const Offset(0, 700));
    await settle(t, 10);
    expect(back, findsOneWidget);
    final some = [
      for (var n = 30; n < 52; n++)
        if (_line(n).hitTestable().evaluate().isNotEmpty) n,
    ][1];
    await t.tap(_line(some));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await settle(t);
    await t.pump(const Duration(milliseconds: 600));
    expect(app.player.position.value, closeTo(8.0 * (some - 1), 1));
    expect(back, findsNothing);
    expect(_topOf(t, some), _atTop);

    // The wheel of a mouse is no different.
    await t.sendEventToBinding(
      PointerScrollEvent(
        position: t.getCenter(page),
        scrollDelta: const Offset(0, 500),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(back, findsOneWidget);

    // What is searched for begins at the top, and then it follows again.
    await t.enterText(find.byType(EditableText), 'Line 7');
    await settle(t);
    expect(find.textContaining('Line 7'), findsWidgets);
    expect(back, findsNothing);
    await shoot(t, 'follow-5-search');
    // Short ones begin where the others do.
    final found = find
        .descendant(
          of: find.descendant(of: page, matching: find.byType(ListView)),
          matching: find.textContaining('Line '),
        )
        .evaluate();
    expect(found.length, greaterThan(3));
    expect(
      {for (final e in found) t.getTopLeft(find.byWidget(e.widget)).dx},
      {20.0},
    );
    await t.enterText(find.byType(EditableText), '');
    await settle(t);
    expect(_topOf(t, some), _atTop);
    await end(t);
  });

  testWidgets('e-ink turns the page once the line is not on it', (t) async {
    await start(t);
    app.settings.paper = true;
    await _open(t, 8 * 39 + 1);
    await settle(t);
    expect(_topOf(t, 40), _atTop);
    await shoot(t, 'follow-6-paper');
    final was = _topOf(t, 40);
    await _until(t, 8.0 * 40 + 1);
    expect(_topOf(t, 40), was);
    var turned = 0;
    for (var n = 42; n < 54; n++) {
      final before = _topOf(t, n - 1);
      await _until(t, 8.0 * (n - 1) + 1);
      expect(_line(n).hitTestable(), findsOneWidget);
      if (_topOf(t, n) < before) {
        expect(_topOf(t, n), _atTop);
        turned++;
      }
    }
    expect(turned, inInclusiveRange(1, 4));
    await end(t);
  });

  for (final (label, size, dark) in [
    ('small', small, false),
    ('dark', phone, true),
    ('mac', mac, false),
  ]) {
    testWidgets('following along, $label', (t) async {
      if (dark) {
        t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      }
      await start(t, size: size);
      await _open(t, 8 * 39 + 4);
      await settle(t);
      expect(_topOf(t, 40), _atTop);
      await shoot(t, 'follow-$label');
      // Larger letters.
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await settle(t);
      t.takeException();
      await _until(t, 8.0 * 40 + 4);
      t.takeException();
      expect(_topOf(t, 41), inInclusiveRange(20, 90));
      await shoot(t, 'follow-$label-large');
      await end(t);
    });
  }

  testWidgets('beside the player in a wide window', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await start(t, size: const Size(1440, 900));
      await visit(t);
      await t.runAsync(() => app.player.playEpisode(fresh.first));
      await settle(t);
      app.player.cues = _talk;
      await t.runAsync(() => app.player.seek(8 * 39 + 4));
      unawaited(openPlayer(t.element(find.byType(ReadingNow))));
      await settle(t, 10);
      await t.tap(find.text('Transcript').last);
      await settle(t);
      expect(_topOf(t, 40), _atTop);
      await _until(t, 8.0 * 40 + 4);
      expect(_topOf(t, 41), _atTop);
      await shoot(t, 'follow-wide');
      await end(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
