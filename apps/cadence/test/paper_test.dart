import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/focus/focus_controller.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/device_calendar.dart';
import 'package:cadence/ui/common/format.dart';
import 'package:cadence/ui/common/paper.dart';
import 'package:cadence/ui/common/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;
  late AppStore store;
  late FocusController focus;
  setUp(() async {
    now = DateTime(2026, 3, 4, 10);
    store = AppStore(
      storage: MemoryStorage(),
      clock: () => now,
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await store.load();
    store.startLocal();
    focus = FocusController(store);
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    Paper.read(store, focus);
  });

  void run(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    Paper.read(store, focus);
  }

  group('E-ink mode', () {
    test('is only for Android, where it comes first', () {
      run(TargetPlatform.iOS);
      expect(Paper.isOn, isFalse);
      run(TargetPlatform.android);
      expect(Paper.isOn, isTrue);
      store.setSetting('screen', 'glass');
      run(TargetPlatform.android);
      expect(Paper.isOn, isFalse);
      store.setSetting('screen', 'eink');
      run(TargetPlatform.macOS);
      expect(Paper.isOn, isFalse);
    });

    test('needs no color, and its greys exist on the screen', () {
      const p = Palette.paper;
      for (final color in [
        p.canvas,
        p.surface,
        p.tint,
        p.ink,
        p.onInk,
        p.body,
        p.faint,
        p.line,
        p.accent,
        p.danger,
      ]) {
        final argb = color.toARGB32();
        final level = argb & 0xFF;
        expect([argb >> 16 & 0xFF, argb >> 8 & 0xFF], [level, level]);
        expect(level % 0x11, 0, reason: '16 levels of grey');
      }
      double contrast(Color a, Color b) =>
          (a.computeLuminance() + .05) / (b.computeLuminance() + .05);
      expect(contrast(p.canvas, p.body), greaterThan(15));
      expect(contrast(p.canvas, p.faint), greaterThan(7));
      expect(contrast(p.canvas, p.line), greaterThan(4.5));
      run(TargetPlatform.android);
      expect(shade(0xFFCF3F34), p.ink);
    });

    test('tells the time left once a minute', () {
      run(TargetPlatform.android);
      focus.start();
      var told = 0;
      focus.addListener(() => told++);
      focus.tick();
      told = 0;
      for (var i = 0; i < 120; i++) {
        now = now.add(const Duration(seconds: 1));
        focus.tick();
      }
      expect(told, 2);
      expect(countdown(24 * 60 + 1), '25 min');
      focus.stop();
    });

    test('tells it every second on glass', () {
      run(TargetPlatform.iOS);
      focus.start();
      var told = 0;
      focus.addListener(() => told++);
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(seconds: 1));
        focus.tick();
      }
      expect(told, 5);
      expect(countdown(24 * 60 + 1), '24:01');
      focus.stop();
    });
  });

  group('Turning pages', () {
    FixedScrollMetrics list(double pixels) => FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 1500,
      pixels: pixels,
      viewportDimension: 1000,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 2,
    );

    test('keeps a little of the last page', () {
      expect(PageTurns.target(list(0), 1), 880);
      expect(PageTurns.target(list(880), -1), 0);
    });

    test('stops at both ends', () {
      expect(PageTurns.target(list(880), 1), 1500);
      expect(PageTurns.target(list(100), -1), 0);
    });

    test('moves a calendar by exactly one page', () {
      final month = PageMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 40000,
        pixels: 8000,
        viewportDimension: 400,
        axisDirection: AxisDirection.right,
        viewportFraction: 1,
        devicePixelRatio: 2,
      );
      expect(PageTurns.target(month, 1), 8400);
    });

    test('moves the strip of days by the week it shows', () {
      final strip = PageMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 40000,
        pixels: 8000,
        viewportDimension: 420,
        axisDirection: AxisDirection.right,
        viewportFraction: 1 / 7,
        devicePixelRatio: 2,
      );
      expect(PageTurns.target(strip, 1), closeTo(8420, .001));
    });
  });

  group('All-day events', () {
    final draft = (
      title: 'Trip',
      start: DateTime(2026, 3, 5),
      end: DateTime(2026, 3, 6),
      allDay: true,
      notes: '',
    );

    test('are midnights in UTC on Android', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final EventDraft d = draft;
      expect(DeviceCalendar.startOf(d), DateTime.utc(2026, 3, 5));
      expect(DeviceCalendar.endOf(d), DateTime.utc(2026, 3, 7));
      expect(
        DeviceCalendar.dayOf(DeviceCalendar.startOf(d)),
        DateTime(2026, 3, 5),
      );
      expect(
        DeviceCalendar.dayOf(
          DeviceCalendar.endOf(d).subtract(const Duration(seconds: 1)),
        ),
        DateTime(2026, 3, 6),
      );
    });

    test('are local days on the iPhone', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(DeviceCalendar.startOf(draft), DateTime(2026, 3, 5));
      expect(DeviceCalendar.endOf(draft), DateTime(2026, 3, 6, 23, 59, 59));
    });
  });
}
