import 'dart:math';

import 'package:cadence/core/models.dart';
import 'package:cadence/ui/common/format.dart';
import 'package:cadence/ui/common/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (max(x, y) + .05) / (min(x, y) + .05);
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('text is readable in light mode, with every accent', () {
    for (final accent in accents.keys) {
      final c = cadenceTheme(
        Brightness.light,
        accent: accent,
      ).extension<Palette>()!;
      for (final ground in [c.canvas, c.surface, c.tint]) {
        for (final text in [c.ink, c.body, c.faint, c.accent, c.danger]) {
          expect(
            contrast(text, ground),
            greaterThanOrEqualTo(4.5),
            reason: '$accent: $text on $ground',
          );
        }
      }
      expect(contrast(c.onInk, c.ink), greaterThan(7));
    }
  });

  test('every word Quick Add marks is readable', () {
    for (final brightness in Brightness.values) {
      final c = cadenceTheme(brightness).extension<Palette>()!;
      final isDark = brightness == Brightness.dark;
      for (final (light, dark) in const [
        Marks.date,
        Marks.reminder,
        Marks.deadline,
        Marks.person,
        Marks.other,
      ]) {
        // Also used as they are, on the buttons below the text.
        final color = Color(isDark ? dark : light);
        expect(contrast(color, c.surface), greaterThanOrEqualTo(4.5));
        expect(readable(color, c), color);
      }
      for (final e in todoistColors.entries) {
        final color = Color(e.value);
        final ground = Color.alphaBlend(
          color.withValues(alpha: Marks.tint),
          c.surface,
        );
        expect(
          contrast(readable(color, c), ground),
          greaterThanOrEqualTo(4.5),
          reason: '${e.key}, $brightness',
        );
      }
    }
  });

  test('no part of the interface falls back to another font', () {
    for (final brightness in Brightness.values) {
      final t = cadenceTheme(brightness);
      final styles = {
        'pop-up': t.snackBarTheme.contentTextStyle,
        'page title': t.appBarTheme.titleTextStyle,
        'dialog title': t.dialogTheme.titleTextStyle,
        'dialog text': t.dialogTheme.contentTextStyle,
        'placeholder': t.inputDecorationTheme.hintStyle,
        'text button': t.textButtonTheme.style!.textStyle!.resolve({}),
        'list': t.textTheme.bodyMedium,
      };
      for (final MapEntry(key: part, value: style) in styles.entries) {
        expect(
          style!.fontFamily,
          t.textTheme.bodyLarge!.fontFamily,
          reason: part,
        );
        expect(style.fontFamily, isNotNull, reason: part);
      }
    }
  });

  test('regular text is one step firmer on white, on Apple devices only', () {
    FontWeight? weight(TargetPlatform platform, Brightness brightness) {
      debugDefaultTargetPlatformOverride = platform;
      return cadenceTheme(brightness).textTheme.bodyMedium!.fontWeight;
    }

    expect(weight(TargetPlatform.iOS, Brightness.light), FontWeight.w500);
    expect(weight(TargetPlatform.iOS, Brightness.dark), FontWeight.w400);
    expect(weight(TargetPlatform.android, Brightness.light), FontWeight.w400);
  });

  test('a full day is written out', () {
    expect(fullDay(DateTime(2026, 12, 23)), 'Wednesday 23 December');
  });
}
