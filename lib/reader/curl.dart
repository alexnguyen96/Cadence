// SPDX-License-Identifier: GPL-3.0-or-later
// After Absorb's page_curl.dart, https://github.com/pounat/absorb, copyright
// its authors. Changed for Cadence in December 2026: it paints from pictures
// the reader draws itself, and turns pages around the middle of a spread.

import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Loaded once, before the first page turns.
abstract final class CurlShader {
  static ui.FragmentShader? _shader;

  static Future<void> load() async {
    if (_shader != null) return;
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/page_curl.frag',
      );
      _shader = program.fragmentShader();
    } on Object catch (e) {
      // The fold below stands in.
      debugPrint('The page curl did not load: $e');
    }
  }
}

/// Where the outer edge of the page is while it goes from flat (0) to turned
/// (1), held at the height [grab]. A hand carries it toward the middle of the
/// book on the way across, so the page peels from its nearest corner.
Offset curlHand(double away, double grab, Size page, {double arc = 1}) {
  final off = page.height > 0 ? 2 * grab / page.height - 1 : 1.0;
  final lift =
      page.height * .16 * max(off.abs(), .3) * (off < 0 ? -1 : 1) * arc;
  return Offset(
    page.width - 2 * page.width * away,
    grab - lift * sin(pi * away.clamp(0, 1)),
  );
}

/// Paints a page turning around [spine], the page's top left corner. [top] is
/// its face, [under] what comes into view, and [back] what it carries on its
/// other side, if anything.
void paintCurl(
  Canvas canvas, {
  required Offset spine,
  required Size page,
  required Color paper,
  required ui.Image top,
  required ui.Image under,
  ui.Image? back,
  required double grab,
  required Offset hand,
}) {
  final edge = Offset(page.width, grab);
  // The page is held by its spine, so its edge cannot be pulled further from
  // there than the page is wide.
  final root = Offset(0, grab);
  var f = hand;
  final reach = (f - root).distance;
  if (reach > page.width) f = root + (f - root) * (page.width / reach);
  final pull = edge - f;
  final length = pull.distance;
  final area = Rect.fromLTRB(
    back == null ? spine.dx : spine.dx - page.width,
    spine.dy,
    spine.dx + page.width,
    spine.dy + page.height,
  );
  canvas
    ..save()
    ..clipRect(area);
  if (length < .5) {
    _picture(canvas, top, spine & page);
    canvas.restore();
    return;
  }
  final n = pull / length;
  // The roll opens up as the page lifts; kept under a third of the pull, so
  // that the edge always lies flat at the finger.
  final radius = min(page.shortestSide * .085, length * .3);
  final axis = edge - n * ((length + pi * radius) / 2);
  final shader = CurlShader._shader;
  if (shader == null) {
    _fold(canvas, spine, page, paper, top, under, back, (edge + f) / 2, n);
    canvas.restore();
    return;
  }
  for (final (i, v) in [
    page.width, page.height, //
    paper.r, paper.g, paper.b, 1.0,
    spine.dx, spine.dy,
    axis.dx, axis.dy,
    n.dx, n.dy,
    radius,
    back == null ? 0.0 : 1.0,
  ].indexed) {
    shader.setFloat(i, v);
  }
  shader
    ..setImageSampler(0, top)
    ..setImageSampler(1, under)
    ..setImageSampler(2, back ?? top);
  canvas
    ..drawRect(area, Paint()..shader = shader)
    ..restore();
}

void _picture(Canvas canvas, ui.Image image, Rect at) => canvas.drawImageRect(
  image,
  Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
  at,
  Paint()..filterQuality = FilterQuality.medium,
);

/// The page folded flat along a line, where there are no shaders.
void _fold(
  Canvas canvas,
  Offset spine,
  Size page,
  Color paper,
  ui.Image top,
  ui.Image under,
  ui.Image? back,
  Offset fold,
  Offset n,
) {
  final area = Offset.zero & page;
  canvas
    ..save()
    ..translate(spine.dx, spine.dy);
  _picture(canvas, under, area);
  final corners = [
    area.topLeft,
    area.topRight,
    area.bottomRight,
    area.bottomLeft,
  ];
  final flat = _side(corners, fold, n, lifted: false);
  final lifted = _side(corners, fold, n, lifted: true);
  final d = 2 * (fold.dx * n.dx + fold.dy * n.dy);
  final mirror = Matrix4(
    1 - 2 * n.dx * n.dx,
    -2 * n.dx * n.dy,
    0,
    0, //
    -2 * n.dx * n.dy,
    1 - 2 * n.dy * n.dy,
    0,
    0,
    0,
    0,
    1,
    0,
    d * n.dx,
    d * n.dy,
    0,
    1,
  );
  final flap = lifted.transform(mirror.storage);
  canvas
    ..save()
    ..clipPath(lifted)
    ..drawRect(
      area,
      Paint()
        ..shader = ui.Gradient.linear(fold, fold + n * 40, const [
          Color(0x4d000000),
          Color(0x00000000),
        ]),
    )
    ..restore()
    ..save()
    ..clipPath(flat);
  _picture(canvas, top, area);
  canvas
    ..drawPath(
      flap.shift(n * -3),
      Paint()
        ..color = const Color(0x38000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    )
    ..restore()
    ..save()
    ..clipPath(flap)
    ..save()
    ..transform(mirror.storage);
  if (back != null) {
    canvas
      ..translate(page.width, 0)
      ..scale(-1, 1);
    _picture(canvas, back, area);
  } else {
    _picture(canvas, top, area);
    canvas.drawRect(area, Paint()..color = paper.withValues(alpha: .88));
  }
  canvas
    ..restore()
    ..restore()
    ..restore();
}

/// The part of a convex shape on one side of the line through [fold].
Path _side(List<Offset> points, Offset fold, Offset n, {required bool lifted}) {
  double side(Offset p) => (p.dx - fold.dx) * n.dx + (p.dy - fold.dy) * n.dy;
  bool keep(Offset p) => lifted ? side(p) > 0 : side(p) <= 0;
  final out = <Offset>[];
  for (var i = 0; i < points.length; i++) {
    final a = points[i], b = points[(i + 1) % points.length];
    if (keep(a)) out.add(a);
    if (keep(a) != keep(b)) {
      out.add(Offset.lerp(a, b, side(a) / (side(a) - side(b)))!);
    }
  }
  return out.length < 3 ? Path() : (Path()..addPolygon(out, true));
}
