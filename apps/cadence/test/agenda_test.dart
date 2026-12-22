import 'dart:math';

import 'package:cadence/ui/calendar/agenda.dart';
import 'package:cadence/ui/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('handover', () {
    test('keeps the strip still on a long day until the next one is near', () {
      expect(handover(0, 600), 0);
      expect(handover(500, 600), 0);
      expect(handover(600 - handoverReach / 2, 600), .5);
      expect(handover(600, 600), 1);
    });

    test('moves evenly over a day shorter than the reach', () {
      expect(handover(0, 50), 0);
      expect(handover(25, 50), .5);
      expect(handover(50, 50), 1);
    });
  });

  group('DaySnap', () {
    const day = 56.0;
    PageMetrics strip(double pixels) => PageMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 40000 * day,
      pixels: pixels,
      viewportDimension: 7 * day,
      axisDirection: AxisDirection.right,
      viewportFraction: 1 / 7,
      devicePixelRatio: 3,
    );

    for (final platform in const [
      BouncingScrollPhysics(),
      ClampingScrollPhysics(),
    ]) {
      final physics = DaySnap(held: () => false).applyTo(platform);
      double? end(double from, double velocity) {
        final run = physics.createBallisticSimulation(strip(from), velocity);
        if (run == null) return null;
        var time = 0.0;
        while (!run.isDone(time) && time < 20) {
          time += 1 / 120;
        }
        expect(time, lessThan(20));
        return run.x(time) / day;
      }

      test('${platform.runtimeType} ends on a whole day', () {
        for (final velocity in [
          -6000.0,
          -900.0,
          -120.0,
          120.0,
          900.0,
          6000.0,
        ]) {
          for (final from in [9000.0, 9000.4, 9000.5, 9000.9]) {
            final to = end(from * day, velocity)!;
            expect(to, closeTo(to.roundToDouble(), .02));
            // A gentle push may still fall back to the nearest day.
            if (velocity.abs() > 500) {
              expect((to - from).sign, velocity.sign);
            }
          }
        }
      });

      test('${platform.runtimeType} glides over several days', () {
        expect(end(9000 * day, 3000)! - 9000, greaterThan(3));
      });

      test('${platform.runtimeType} returns after a small pull', () {
        expect(end(9000.3 * day, 0), closeTo(9000, .02));
        expect(end(9000 * day, 0), isNull);
      });
    }

    test('stays put while the list moves the strip', () {
      final physics = DaySnap(held: () => true)
          .applyTo(const BouncingScrollPhysics());
      expect(physics.createBallisticSimulation(strip(9000.3 * day), 0), isNull);
    });
  });

  group('BarEdge', () {
    const width = 390.0;
    const centre = Offset(width / 2, BarEdge.buttonTop + BarEdge.button / 2);
    final metric = BarEdge.path(width).computeMetrics().single;
    final steps = [
      for (var at = 0.0; at < metric.length; at += .25)
        metric.getTangentForOffset(at)!,
    ];

    test('keeps the space of the tabs above the add button', () {
      const half = BarEdge.line / 2;
      final distances = steps.map((t) => (t.position - centre).distance);
      expect(
        distances.reduce(min) - half - BarEdge.button / 2,
        closeTo(BarEdge.space, .05),
      );
      final top = steps.map((t) => t.position.dy).reduce(min) + half;
      expect(BarEdge.buttonTop - top, closeTo(BarEdge.space, .05));
    });

    test('is one curve without corners, in the middle', () {
      for (var i = 1; i < steps.length; i++) {
        expect((steps[i].angle - steps[i - 1].angle).abs(), lessThan(.03));
      }
      expect(steps.first.position, const Offset(0, BarEdge.line / 2));
      final raised = steps.where((t) => t.position.dy < 0).toList();
      final (from, to) = (raised.first.position.dx, raised.last.position.dx);
      expect(from + to, closeTo(width, .5));
      expect(to - from, lessThan(80));
    });
  });
}
