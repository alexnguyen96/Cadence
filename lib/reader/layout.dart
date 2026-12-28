import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show SizedBox, WidgetSpan;

import 'blocks.dart';

/// How the interface asks for San Francisco on Apple devices.
const systemFont = 'CupertinoSystemText';

/// Everything that decides where lines break.
class PageStyle {
  const PageStyle({
    required this.width,
    required this.height,
    required this.family,
    required this.size,
    required this.lineHeight,
    required this.justify,
    required this.bold,
    required this.ink,
    required this.faint,
    required this.accent,
    this.bookFonts = const {},
    this.rightToLeft = false,
  });

  /// Of the text on one page.
  final double width;
  final double height;

  /// Empty for the book's own fonts.
  final String family;
  final double size;
  final double lineHeight;
  final bool justify;
  final bool bold;
  final Color ink;
  final Color faint;
  final Color accent;

  /// The book's own fonts that were loaded, by the name it uses.
  final Map<String, String> bookFonts;
  final bool rightToLeft;

  @override
  bool operator ==(Object other) =>
      other is PageStyle &&
      other.width == width &&
      other.height == height &&
      other.family == family &&
      other.size == size &&
      other.lineHeight == lineHeight &&
      other.justify == justify &&
      other.bold == bold &&
      other.ink == ink &&
      other.accent == accent &&
      other.bookFonts.length == bookFonts.length;
  @override
  int get hashCode => Object.hash(
    width,
    height,
    family,
    size,
    lineHeight,
    justify,
    bold,
    ink,
    accent, //
  );

  /// The system's own font has no name of its own to be found by. It comes when
  /// nothing else is asked for, so there must not be a serif behind it.
  List<String>? get _behind =>
      family == systemFont ? null : const ['Source Serif', 'Georgia', 'serif'];

  /// How the letters of a piece of text look.
  TextStyle letters(Look l) {
    final own = family.isEmpty ? bookFonts[l.family] : null;
    return TextStyle(
      color: l.link == null ? ink : accent,
      fontFamily: l.mono && own == null
          ? 'Menlo'
          : own ?? (family.isEmpty ? 'Source Serif' : family),
      fontFamilyFallback: l.mono ? const ['Courier New', 'monospace'] : _behind,
      fontSize: size * l.scale,
      height: lineHeight,
      leadingDistribution: TextLeadingDistribution.even,
      fontWeight: l.bold || bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: l.italic ? FontStyle.italic : FontStyle.normal,
      decoration: TextDecoration.combine([
        if (l.underline && l.link == null) TextDecoration.underline,
        if (l.strike) TextDecoration.lineThrough,
      ]),
    );
  }
}

/// The size of a picture, read from its first bytes.
Size? pictureSize(Uint8List b) {
  final d = ByteData.sublistView(b);
  Size size(int w, int h) => Size(w.toDouble(), h.toDouble());
  if (b.length < 30) return null;
  if (b[0] == 0x89 && b[1] == 0x50) {
    return size(d.getUint32(16), d.getUint32(20));
  }
  if (b[0] == 0x47 && b[1] == 0x49) {
    return size(d.getUint16(6, Endian.little), d.getUint16(8, Endian.little));
  }
  if (b[0] == 0xff && b[1] == 0xd8) {
    for (var i = 2; i + 9 < b.length;) {
      if (b[i] != 0xff) {
        i++;
        continue;
      }
      final m = b[i + 1];
      if (m >= 0xc0 && m <= 0xcf && m != 0xc4 && m != 0xc8 && m != 0xcc) {
        return size(d.getUint16(i + 7), d.getUint16(i + 5));
      }
      if (m == 0xff) {
        i++;
      } else if (m == 0xd8 || m == 0x01 || m >= 0xd0 && m <= 0xd7) {
        i += 2;
      } else {
        i += 2 + d.getUint16(i + 2);
      }
    }
    return null;
  }
  if (b[0] == 0x52 && b[8] == 0x57 && b[9] == 0x45) {
    return switch (b[15]) {
      0x20 => size(
        d.getUint16(26, Endian.little) & 0x3fff,
        d.getUint16(28, Endian.little) & 0x3fff,
      ),
      0x4c => () {
        final v = d.getUint32(21, Endian.little);
        return size((v & 0x3fff) + 1, (v >> 14 & 0x3fff) + 1);
      }(),
      _ => size(
        1 + b[24] + (b[25] << 8) + (b[26] << 16),
        1 + b[27] + (b[28] << 8) + (b[29] << 16),
      ),
    };
  }
  return null;
}

/// A block, set in lines.
class SetBlock {
  SetBlock._(
    this.block,
    this.left,
    this.painter,
    this.lines,
    this.size,
    this._shift,
  );

  static SetBlock of(Block b, PageStyle s, Size? Function(String) pictures) {
    final em = s.size;
    // Narrow pages have less to give away.
    final most = s.width * .3;
    final left = math.min(b.left * em, most),
        right = math.min(b.right * em, most);
    final width = s.width - left - right;
    switch (b) {
      case Line():
        return SetBlock._(b, left, null, const [], Size(width, 1), 0);
      case Picture():
        final fit = _fit(b, pictures(b.path), Size(width, s.height));
        return SetBlock._(
          b,
          left + (width - fit.width) / 2,
          null,
          const [],
          fit,
          0,
        );
      case Para():
        final painter = _painter(b, s, width, pictures);
        final lines = [
          for (final m in painter.computeLineMetrics())
            (m.baseline - m.ascent, m.baseline + m.descent),
        ];
        // Lines as they are stacked, so that nothing falls between two.
        final edges = <double>[0];
        for (var i = 1; i < lines.length; i++) {
          edges.add((lines[i - 1].$2 + lines[i].$1) / 2);
        }
        edges.add(painter.height);
        return SetBlock._(
          b,
          left,
          painter,
          edges,
          Size(width, painter.height),
          b.indent > 0 && b.marker.isEmpty ? 1 : 0,
        ).._mark(s);
    }
  }

  static Size _fit(Picture p, Size? own, Size room) {
    if (own == null || own.isEmpty) {
      return Size(math.min(room.width, 200), math.min(room.height, 120));
    }
    var w = p.width == null ? own.width : room.width * p.width!;
    // Pictures are made for a density of about two.
    if (p.width == null && own.width < room.width * .6) w = own.width;
    w = math.min(w, room.width);
    var h = w * own.height / own.width;
    if (h > room.height) {
      h = room.height;
      w = h * own.width / own.height;
    }
    return Size(w, h);
  }

  static TextPainter _painter(
    Para p,
    PageStyle s,
    double width,
    Size? Function(String) pictures,
  ) {
    final boxes = <PlaceholderDimensions>[];
    PlaceholderSpan box(Size size) {
      boxes.add(
        PlaceholderDimensions(
          size: size,
          alignment: PlaceholderAlignment.middle,
        ),
      );
      return const WidgetSpan(child: SizedBox.shrink());
    }

    final spans = <InlineSpan>[
      if (p.indent > 0 && p.marker.isEmpty) box(Size(p.indent * s.size, 1)),
      for (final r in p.runs)
        if (p.pictures[r.start] case final picture?)
          box(
            _fit(
              picture,
              pictures(picture.path),
              Size(width * .8, s.size * 1.6),
            ),
          )
        else
          TextSpan(
            text: p.text.substring(r.start, r.end),
            style: s.letters(r.look),
          ),
    ];
    final plain = p.runs.every((r) => r.look.scale == 1) && p.pictures.isEmpty;
    final base = s.letters(const Look());
    return TextPainter(
        text: TextSpan(style: base, children: spans),
        textDirection: s.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
        textAlign: switch (p.align) {
          null || TextAlign.justify || TextAlign.left
              when p.heading > 0 || p.preformatted =>
            TextAlign.start,
          null || TextAlign.justify when s.justify => TextAlign.justify,
          null || TextAlign.justify || TextAlign.left => TextAlign.start,
          final a => a,
        },
        strutStyle: plain
            ? StrutStyle.fromTextStyle(base, forceStrutHeight: true)
            : null,
      )
      ..setPlaceholderDimensions(boxes)
      ..layout(minWidth: width, maxWidth: width);
  }

  final Block block;
  final double left;
  final TextPainter? painter;

  /// The top of each line, and the bottom of the last.
  final List<double> lines;
  final Size size;

  /// The indent takes one character's place in the painter.
  final int _shift;
  TextPainter? _marker;

  int get lineCount => math.max(1, lines.length - 1);
  double top(int line) =>
      lines.isEmpty ? (line == 0 ? 0 : size.height) : lines[line];

  void _mark(PageStyle s) {
    final m = (block as Para).marker;
    if (m.isEmpty) return;
    _marker = TextPainter(
      text: TextSpan(text: m, style: s.letters(const Look())),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  /// The first character of a line.
  int offsetAt(int line) {
    final p = painter;
    if (p == null || line == 0) return 0;
    final at = p.getPositionForOffset(
      Offset(
        p.textDirection == TextDirection.rtl ? size.width : 0,
        (lines[line] + lines[line + 1]) / 2,
      ),
    );
    return math.max(0, p.getLineBoundary(at).start - _shift);
  }

  int lineOf(int offset) {
    final p = painter;
    if (p == null || offset <= 0) return 0;
    final caret = p.getOffsetForCaret(
      TextPosition(offset: offset + _shift),
      Rect.zero,
    );
    final y = caret.dy + 1;
    var line = lines.lastIndexWhere((t) => t <= y);
    line = line.clamp(0, lineCount - 1);
    return line;
  }

  int offsetFor(Offset local) => painter == null
      ? 0
      : math.max(0, painter!.getPositionForOffset(local).offset - _shift);

  (int, int) wordAt(int offset) {
    final r = painter!.getWordBoundary(TextPosition(offset: offset + _shift));
    return (math.max(0, r.start - _shift), math.max(0, r.end - _shift));
  }

  List<Rect> boxes(int from, int to) => [
    for (final b
        in painter?.getBoxesForSelection(
              TextSelection(
                baseOffset: from + _shift,
                extentOffset: to + _shift,
              ),
              boxHeightStyle: ui.BoxHeightStyle.max,
            ) ??
            const <TextBox>[])
      b.toRect(),
  ];

  /// The pictures within the lines, and where they are.
  Iterable<(Picture, Rect)> get inline {
    final p = block;
    if (p is! Para || p.pictures.isEmpty) return const [];
    final boxes = painter!.inlinePlaceholderBoxes ?? const [];
    final list = p.pictures.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return [
      for (final (i, e) in list.indexed)
        if (i + _shift < boxes.length) (e.value, boxes[i + _shift].toRect()),
    ];
  }

  void dispose() {
    painter?.dispose();
    _marker?.dispose();
  }
}

/// Lines [from] up to [to] of a block, at [y] on the page.
class Piece {
  const Piece(this.index, this.set, this.from, this.to, this.y);
  final int index;
  final SetBlock set;
  final int from;
  final int to;
  final double y;
  double get top => set.top(from);
  double get height => set.top(to) - top;
}

class PageOf {
  const PageOf(this.pieces, this.start, this.end);
  final List<Piece> pieces;
  final Spot start;
  final Spot end;

  /// The character nearest to a point on the page.
  Spot? spotAt(Offset at) {
    Piece? best;
    for (final p in pieces) {
      if (p.set.painter == null) continue;
      best = p;
      if (at.dy < p.y + p.height) break;
    }
    if (best == null) return null;
    final y = (at.dy - best.y).clamp(0.0, best.height - .5) + best.top;
    return Spot(
      best.index,
      best.set.offsetFor(Offset(at.dx - best.set.left, y)),
    );
  }

  /// The text between two places, as rectangles on the page.
  List<Rect> rects(Spot a, Spot b) {
    final out = <Rect>[];
    for (final p in pieces) {
      final block = p.set.block;
      if (block is! Para || p.index < a.block || p.index > b.block) continue;
      final from = p.index == a.block ? a.offset : 0;
      final to = p.index == b.block ? b.offset : block.text.length;
      if (to <= from) continue;
      for (final r in p.set.boxes(from, to)) {
        if (r.bottom <= p.top + 1 || r.top >= p.top + p.height - 1) continue;
        out.add(r.shift(Offset(p.set.left, p.y - p.top)));
      }
    }
    return out;
  }

  /// The picture under a point.
  Picture? pictureAt(Offset at) {
    for (final p in pieces) {
      final o = Offset(p.set.left, p.y - p.top);
      if (p.set.block case final Picture picture) {
        if ((o & p.set.size).contains(at)) return picture;
      }
      for (final (picture, r) in p.set.inline) {
        if (r.shift(o).contains(at)) return picture;
      }
    }
    return null;
  }

  String get text => [
    for (final p in pieces)
      if (p.set.block case Para(:final text))
        text.substring(
          math.min(p.set.offsetAt(p.from), text.length),
          p.to >= p.set.lineCount
              ? text.length
              : math.min(p.set.offsetAt(p.to), text.length),
        )
      else if (p.set.block case Picture(:final alt) when alt.isNotEmpty)
        alt,
  ].join('\n');
}

/// A chapter, set in pages of one style.
class SetChapter {
  SetChapter._(this.chapter, this.style, this.blocks, this.pages);

  factory SetChapter(
    Chapter chapter,
    PageStyle style,
    Size? Function(String) pictures,
  ) {
    final blocks = [
      for (final b in chapter.blocks) SetBlock.of(b, style, pictures),
    ];
    final pages = <PageOf>[];
    var pieces = <Piece>[];
    var y = 0.0;
    void turn() {
      if (pieces.isEmpty) return;
      final a = pieces.first, z = pieces.last;
      pages.add(
        PageOf(
          pieces,
          Spot(a.index, a.set.offsetAt(a.from)),
          z.to < z.set.lineCount
              ? Spot(z.index, z.set.offsetAt(z.to))
              : Spot(z.index + 1, 0),
        ),
      );
      pieces = [];
      y = 0;
    }

    for (var i = 0; i < blocks.length; i++) {
      final set = blocks[i], b = set.block;
      if (b.newPage) turn();
      if (y > 0) y += b.before * style.size;
      var line = 0;
      while (line < set.lineCount) {
        final room = style.height - y;
        var to = line;
        while (to < set.lineCount &&
            set.top(to + 1) - set.top(line) <= room + .5) {
          to++;
        }
        final all = to == set.lineCount;
        if (!all && set.lineCount > 1) {
          // One line alone at the foot or the head of a page looks lost.
          if (to - line == 1 && line == 0) to = line;
          if (set.lineCount - to == 1 && to - line > 2) to--;
        }
        if (to == line) {
          if (pieces.isEmpty) {
            to = line + 1; // taller than a page
          } else {
            // A heading goes along with what it is the heading of.
            final moved = <Piece>[];
            while (line == 0 &&
                pieces.length > 1 &&
                _isHeading(pieces.last.set.block)) {
              moved.insert(0, pieces.removeLast());
            }
            turn();
            for (final m in moved) {
              pieces.add(Piece(m.index, m.set, m.from, m.to, y));
              y += m.height + .6 * style.size;
            }
            continue;
          }
        }
        pieces.add(Piece(i, set, line, to, y));
        y += set.top(to) - set.top(line);
        line = to;
        if (line < set.lineCount) turn();
      }
    }
    turn();
    if (pages.isEmpty) {
      pages.add(const PageOf([], Spot(0, 0), Spot(0, 0)));
    }
    return SetChapter._(chapter, style, blocks, pages);
  }

  static bool _isHeading(Block b) => b is Para && b.heading > 0;

  final Chapter chapter;
  final PageStyle style;
  final List<SetBlock> blocks;
  final List<PageOf> pages;

  int pageOf(Spot s) {
    final i = pages.lastIndexWhere((p) => p.start <= s);
    return math.max(0, i);
  }

  void dispose() {
    for (final b in blocks) {
      b.dispose();
    }
  }
}

/// A highlight, or what is being selected.
class Shade {
  const Shade(this.start, this.end, this.color, {this.underline = false});
  final Spot start;
  final Spot end;
  final Color color;
  final bool underline;
}

/// Paints a page at the canvas' origin.
void paintPage(
  Canvas canvas,
  PageOf page,
  PageStyle style,
  List<Shade> shades,
  ui.Image? Function(String path) pictures,
) {
  for (final s in shades) {
    final paint = Paint()..color = s.color;
    for (final r in page.rects(s.start, s.end)) {
      canvas.drawRect(
        s.underline ? Rect.fromLTWH(r.left, r.bottom - 3, r.width, 2) : r,
        paint,
      );
    }
  }
  for (final p in page.pieces) {
    final set = p.set, o = Offset(set.left, p.y - p.top);
    switch (set.block) {
      case Line():
        canvas.drawRect(
          Rect.fromLTWH(
            set.left + set.size.width * .35,
            p.y,
            set.size.width * .3,
            1,
          ),
          Paint()..color = style.faint,
        );
      case Picture(:final path):
        _picture(canvas, pictures(path), o & set.size, style.faint);
      case Para():
        final whole = p.from == 0 && p.to == set.lineCount;
        if (!whole) {
          canvas
            ..save()
            ..clipRect(Rect.fromLTWH(-200, p.y, style.width + 400, p.height));
        }
        if (p.from == 0) {
          final m = set._marker;
          m?.paint(
            canvas,
            o + Offset(math.max(-m.width - style.size * .45, -set.left), 0),
          );
        }
        set.painter!.paint(canvas, o);
        for (final (picture, r) in set.inline) {
          _picture(canvas, pictures(picture.path), r.shift(o), style.faint);
        }
        if (!whole) canvas.restore();
    }
  }
}

void _picture(Canvas canvas, ui.Image? image, Rect at, Color faint) {
  if (image == null) {
    canvas.drawRect(at, Paint()..color = faint.withValues(alpha: faint.a * .3));
    return;
  }
  canvas.drawImageRect(
    image,
    Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
    at,
    Paint()..filterQuality = FilterQuality.medium,
  );
}
