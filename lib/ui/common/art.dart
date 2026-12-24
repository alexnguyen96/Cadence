import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'paper.dart';
import 'theme.dart';

/// A line illustration from assets/art, recoloured for the current theme.
/// Decorative: screen readers skip it.
class Art extends StatelessWidget {
  const Art(this.name, {super.key, this.height = 170});
  final String name;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SvgPicture(
      SvgAssetLoader(
        'assets/art/$name.svg',
        colorMapper: _Colors(context.ink, context.isDark),
      ),
      height: height,
      fit: BoxFit.contain,
    ),
  );
}

/// The mark of a service from assets/brands. Its name stands beside it, so
/// screen readers skip it.
class Brand extends StatelessWidget {
  const Brand(this.id, {super.key, this.size = 19});
  final String id;
  final double size;

  /// By the names connections are saved with.
  static const _ids = {
    'Nextcloud': 'nextcloud',
    'Tasks.org': 'tasksorg',
    'mailbox.org': 'mailbox',
    'Posteo': 'posteo',
    'Fastmail': 'fastmail',
    'Infomaniak': 'infomaniak',
    'Vikunja Cloud': 'vikunja',
  };

  /// Null for a service without a mark here, such as a server of one's own.
  static Brand? of(String name) => switch (_ids[name]) {
    null => null,
    final id => Brand(id),
  };

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SvgPicture(
      SvgAssetLoader(
        'assets/brands/$id.svg',
        colorMapper: _BrandColors(context.ink, context.isDark),
      ),
      width: size,
      height: size,
    ),
  );
}

@immutable
class _BrandColors extends ColorMapper {
  const _BrandColors(this.c, this.dark);
  final Palette c;
  final bool dark;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => switch (color.toARGB32()) {
    0xFFFFFFFF => Paper.isOn ? c.canvas : color,
    // Small parts that would run into the rest without colors.
    0xFFE68245 || 0xFFFFC107 when Paper.isOn => c.line,
    _ when Paper.isOn => c.ink,
    0xFF000000 || 0xFF333E48 => c.ink,
    // Hardly visible on white.
    0xFFABE659 when !dark => const Color(0xFF6BA32A),
    _ => color,
  };

  @override
  bool operator ==(Object other) =>
      other is _BrandColors && other.dark == dark && other.c.ink == c.ink;
  @override
  int get hashCode => Object.hash(dark, c.ink);
}

@immutable
class _Colors extends ColorMapper {
  const _Colors(this.c, this.dark);
  final Palette c;
  final bool dark;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => switch (color.toARGB32()) {
    0xFF24242A => c.ink,
    0xFFFFFFFF => c.canvas,
    0xFFE6E6EA =>
      Paper.isOn
          ? c.tint
          : dark
          ? c.line
          : color,
    0xFFC9C9CF => dark || Paper.isOn ? c.faint : const Color(0xFFB4B4BA),
    0xFFA4473C => c.accent,
    _ => color,
  };

  @override
  bool operator ==(Object other) =>
      other is _Colors &&
      other.dark == dark &&
      other.c.ink == c.ink &&
      other.c.accent == c.accent;
  @override
  int get hashCode => Object.hash(dark, c.ink, c.accent);
}

/// The thin circles scattered behind headings.
class Rings extends StatelessWidget {
  const Rings({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    // On e-ink every mark should mean something.
    painter: Paper.isOn ? null : _RingPainter(context.ink.line),
    child: child,
  );
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.color);
  final Color color;

  static const _spots = [
    (.06, .18, 7.0),
    (.80, .10, 5.0),
    (.93, .42, 9.0),
    (.62, .30, 3.5),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final (x, y, r) in _spots) {
      canvas.drawCircle(Offset(size.width * x, size.height * y), r, pen);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color;
}
