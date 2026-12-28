import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show FontLoader;

import '../core/text.dart' show fold;
import 'blocks.dart';
import 'dom.dart' show Cfi;
import 'epub.dart';
import 'layout.dart';

/// What lies open: one page, or two side by side.
class Leaf {
  const Leaf(this.set, this.index, this.columns);
  final SetChapter set;

  /// Of the leaves in its chapter.
  final int index;
  final int columns;

  int get item => set.chapter.item;
  int get count => (set.pages.length / columns).ceil();
  int get first => index * columns;
  PageOf? page(int column) =>
      first + column < set.pages.length ? set.pages[first + column] : null;
  Spot get start => set.pages[first].start;
  Spot get end => (page(columns - 1) ?? set.pages.last).end;

  bool same(Leaf? o) => o != null && identical(o.set, set) && o.index == index;
}

class Found {
  const Found(
    this.item,
    this.spot,
    this.length,
    this.before,
    this.match,
    this.after,
  );
  final int item;
  final Spot spot;
  final int length;
  final String before, match, after;
}

/// An open book: its chapters as they are needed, set in the style chosen.
class ReadingSession extends ChangeNotifier {
  ReadingSession(this.book);
  final Epub book;

  PageStyle? _style;
  int _columns = 1;
  PageStyle? get style => _style;
  int get columns => _columns;

  final _chapters = <int, Chapter>{};
  final _sets = <int, SetChapter>{};
  final _sizes = <String, Size?>{};
  final _images = <String, ui.Image?>{};
  Map<String, String> _fonts = const {};
  Map<String, String> get fonts => _fonts;

  Leaf? leaf;

  /// Pages of each chapter in this style, as far as they were counted.
  final _counts = <int, int>{};

  Chapter chapter(int item) {
    final known = _chapters.remove(item) ?? Chapter.of(book, item);
    // The latest used stays longest.
    _chapters[item] = known;
    while (_chapters.length > 8) {
      final old = _chapters.keys.first;
      if (_sets.containsKey(old)) {
        _chapters[old] = _chapters.remove(old)!;
        break;
      }
      _chapters.remove(old);
    }
    return known;
  }

  SetChapter _set(int item) {
    final known = _sets.remove(item);
    if (known != null) return _sets[item] = known;
    final set = SetChapter(chapter(item), _style!, sizeOf);
    _counts[item] = set.pages.length;
    _sets[item] = set;
    while (_sets.length > 5) {
      final old = _sets.keys.firstWhere((i) => i != leaf?.item && i != item);
      _sets.remove(old)?.dispose();
    }
    return set;
  }

  /// Sets everything anew when the style is another. The place stays. Whoever
  /// shows the book asks for this while it is building, so nobody is told.
  void apply(PageStyle style, int columns) {
    if (style == _style && columns == _columns) return;
    final old = leaf, spot = old?.start;
    _style = style;
    _columns = columns;
    _counts.clear();
    final gone = _sets.values.toList();
    _sets.clear();
    if (old != null) leaf = _leafAt(old.item, spot!);
    for (final s in gone) {
      s.dispose();
    }
    _countSoon();
  }

  Leaf _leafAt(int item, Spot spot) {
    final set = _set(item);
    return Leaf(set, set.pageOf(spot) ~/ _columns, _columns);
  }

  bool _isEmpty(int item) => book.spine[item].size == 0;

  Leaf? after(Leaf l) {
    if (l.index + 1 < l.count) return Leaf(l.set, l.index + 1, _columns);
    for (var i = l.item + 1; i < book.spine.length; i++) {
      if (!_isEmpty(i)) return Leaf(_set(i), 0, _columns);
    }
    return null;
  }

  Leaf? before(Leaf l) {
    if (l.index > 0) return Leaf(l.set, l.index - 1, _columns);
    for (var i = l.item - 1; i >= 0; i--) {
      if (_isEmpty(i)) continue;
      final set = _set(i);
      return Leaf(set, (set.pages.length - 1) ~/ _columns, _columns);
    }
    return null;
  }

  void show(Leaf l) {
    leaf = l;
    notifyListeners();
  }

  void goTo(int item, Spot spot) {
    final i = item.clamp(0, book.spine.length - 1);
    show(_leafAt(i, spot));
  }

  void goToFraction(double f) {
    final (item, within) = book.at(f);
    goTo(item, chapter(item).at(within));
  }

  bool goToCfi(String text) {
    final cfi = Cfi.parse(text);
    if (cfi == null || cfi.item < 0 || cfi.item >= book.spine.length) {
      return false;
    }
    final spot = chapter(cfi.item).find(cfi);
    goTo(cfi.item, spot ?? const Spot(0, 0));
    return true;
  }

  /// Follows a link within the book.
  bool goToPath(String path) {
    final item = book.itemOf(path);
    if (item < 0) return false;
    final hash = path.indexOf('#');
    final id = hash < 0 ? '' : path.substring(hash + 1);
    goTo(item, chapter(item).anchor(id) ?? const Spot(0, 0));
    return true;
  }

  /// How much of the book lies before the end of this leaf.
  double get fraction {
    final l = leaf;
    if (l == null) return 0;
    if (after(l) == null) return 1;
    return book.fraction(l.item, l.set.chapter.fraction(l.start));
  }

  String get cfi => leaf!.set.chapter.cfi(leaf!.start);

  /// The heading a place falls under.
  Heading? headingAt(int item, Spot spot) {
    Heading? best;
    for (final h in book.headings) {
      final i = book.itemOf(h.path);
      if (i < 0 || i > item) continue;
      if (i == item && h.path.contains('#')) {
        final at = chapter(i).anchor(h.path.substring(h.path.indexOf('#') + 1));
        if (at != null && !(at <= spot)) continue;
      }
      best = h;
    }
    return best;
  }

  // Page numbers

  bool get isCounted =>
      [for (var i = 0; i < book.spine.length; i++) i]
          .every((i) => _isEmpty(i) || _counts.containsKey(i));

  /// A page by its chapter and number in it, set again if it has to be.
  Leaf at(int item, int index) => Leaf(_set(item), index, _columns);

  /// Pages of the whole book; estimated from the chapters seen so far until all
  /// were counted.
  int get pageCount {
    var pages = 0, size = 0;
    _counts.forEach((i, n) {
      pages += n;
      size += book.spine[i].size;
    });
    if (size == 0) return 0;
    if (isCounted) return pages;
    return math.max(pages, (pages / size * book.length).round());
  }

  int get pageNumber => leaf == null ? 0 : numberOf(leaf!);

  int numberOf(Leaf l) {
    var n = 0;
    final all = pageCount, length = book.length;
    for (var i = 0; i < l.item; i++) {
      if (_isEmpty(i)) continue;
      n += _counts[i] ?? (all * book.spine[i].size / length).round();
    }
    return n + l.first + 1;
  }

  Timer? _counting;

  /// Counts the chapters nobody looked at yet, one at a time and only while
  /// nothing else happens.
  void _countSoon() {
    _counting?.cancel();
    _counting = Timer(const Duration(milliseconds: 700), _countOne);
  }

  /// Holds the counting up while a page turns.
  void busy() {
    if (_counting != null) _countSoon();
  }

  void _countOne() {
    _counting = null;
    final style = _style;
    if (style == null) return;
    for (var i = 0; i < book.spine.length; i++) {
      if (_isEmpty(i) || _counts.containsKey(i)) continue;
      final set = SetChapter(
        _chapters[i] ?? Chapter.of(book, i),
        style,
        sizeOf,
      );
      _counts[i] = set.pages.length;
      set.dispose();
      _counting = Timer(const Duration(milliseconds: 24), _countOne);
      return;
    }
    notifyListeners();
  }

  // Pictures and fonts

  Size? sizeOf(String path) => _sizes.putIfAbsent(path, () {
    final b = book.bytes(path);
    return b == null ? null : pictureSize(b);
  });

  /// The picture, or null while it is being read.
  ui.Image? image(String path) {
    if (_images.containsKey(path)) return _images[path];
    _images[path] = null;
    unawaited(() async {
      final b = book.bytes(path);
      if (b == null) return;
      try {
        final own = sizeOf(path);
        final codec = await ui.instantiateImageCodec(
          b,
          targetWidth: own != null && own.width > 1600 ? 1600 : null,
        );
        _images[path] = (await codec.getNextFrame()).image;
        codec.dispose();
        notifyListeners();
      } catch (e) {
        debugPrint('$path: $e');
      }
    }());
    return null;
  }

  /// Loads the fonts the book brings along, for those who want it as made.
  Future<void> loadFonts() async {
    final found = <String, String>{};
    final loaders = <String, FontLoader>{};
    final seen = <String>{};
    for (var i = 0; i < book.spine.length && i < 6; i++) {
      if (_isEmpty(i)) continue;
      final (_, sheets) = book.document(i);
      for (final s in sheets) {
        for (final f in s.fonts) {
          final path = _fontPath(f.path);
          if (path == null || !seen.add(path)) continue;
          final bytes = book.bytes(path)!;
          // Scrambled fonts are for the shop's own reader.
          if (!const {
            0x00010000,
            0x4f54544f,
            0x74727565,
          }.contains(ByteData.sublistView(bytes).getUint32(0))) {
            continue;
          }
          final family = 'epub-${identityHashCode(book)}-${f.family}';
          found[f.family] = family;
          (loaders[family] ??= FontLoader(
            family,
          )).addFont(Future.value(ByteData.sublistView(bytes)));
        }
      }
    }
    for (final l in loaders.values) {
      await l.load().catchError((Object _) {});
    }
    _fonts = found;
  }

  /// Style sheets name fonts from where they are; the file's name is enough.
  String? _fontPath(String url) {
    final name = url.split('/').last;
    return book.pathEndingWith(name);
  }

  // Search

  int _searching = 0;

  /// Every place of [query], in order, as they are found.
  Stream<Found> search(String query) async* {
    final turn = ++_searching;
    final q = fold(query.trim());
    if (q.isEmpty) return;
    var n = 0;
    for (var i = 0; i < book.spine.length; i++) {
      if (_isEmpty(i)) continue;
      // Lets the screen keep up.
      await Future<void>.delayed(Duration.zero);
      if (turn != _searching) return;
      final c = _chapters[i] ?? Chapter.of(book, i);
      for (final (b, block) in c.blocks.indexed) {
        if (block is! Para) continue;
        final text = block.text, folded = fold(text);
        // Folding may change lengths; such a text is searched as it is.
        final hay = folded.length == text.length ? folded : text.toLowerCase();
        for (
          var at = hay.indexOf(q);
          at >= 0;
          at = hay.indexOf(q, at + q.length)
        ) {
          final to = at + q.length;
          yield Found(
            i,
            Spot(b, at),
            q.length,
            '${at > 40 ? '…' : ''}${text.substring(math.max(0, at - 40), at)}',
            text.substring(at, to),
            '${text.substring(to, math.min(text.length, to + 80))}'
                '${to + 80 < text.length ? '…' : ''}',
          );
          if (++n >= 300) return;
        }
      }
    }
  }

  void stopSearch() => _searching++;

  @override
  void dispose() {
    _counting?.cancel();
    _searching++;
    for (final s in _sets.values) {
      s.dispose();
    }
    for (final i in _images.values) {
      i?.dispose();
    }
    super.dispose();
  }
}
