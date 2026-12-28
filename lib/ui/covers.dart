import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/settings.dart';
import '../servers/server.dart';
import 'book_page.dart';
import 'book_views.dart';
import 'library_page.dart';
import 'paint.dart';
import 'reader.dart';
import 'theme.dart';
import 'widgets.dart';

/// What a cover tells about its book, in the corners where BookOrbit has it:
/// the number in the series, the format and how far one is. The fourth says
/// what is on this device.
class CoverMarks extends StatelessWidget {
  const CoverMarks(this.book, {super.key, this.small = false});
  final Book book;

  /// Only how far one is, for covers without room for more.
  final bool small;

  /// BookOrbit's colours, as dark as white letters need.
  static const _formats = {
    'epub': Color(0xff15803d),
    'kepub': Color(0xff0f766e),
    'pdf': Color(0xffb91c1c),
    'cbz': Color(0xff1d4ed8),
    'cbr': Color(0xffc2410c),
    'cb7': Color(0xff6d28d9),
    'mobi': Color(0xff4338ca),
    'azw3': Color(0xff115e59),
    'azw': Color(0xff0369a1),
    'fb2': Color(0xffbe185d),
    'm4b': Color(0xff92400e),
    'm4a': Color(0xff854d0e),
    'mp3': Color(0xff166534),
    'opus': Color(0xff0e7490),
    'ogg': Color(0xff3f6212),
    'flac': Color(0xff065f46),
  };

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), b = book, p = app.library.place(b.id);
    final done = p?.finished ?? false, begun = !done && (p?.started ?? false);
    final low = begun ? 9.0 : 5.0;
    return ExcludeSemantics(
      child: Stack(
        children: [
          if (begun)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _Bar(p!.fraction, height: small ? 3 : 5),
            ),
          if (!small) ...[
            if (b.number.isNotEmpty)
              Positioned(top: 5, right: 5, child: _Pill(text: '#${b.number}')),
            if (done)
              Positioned(
                left: 5,
                bottom: low,
                child: const _Pill(icon: CupertinoIcons.checkmark),
              ),
            Positioned(
              right: 5,
              bottom: low,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (b.audio && (b.readable || b.sound.isEmpty))
                    const _Pill(icon: CupertinoIcons.headphones),
                  if (b.format ?? b.sound case final f when f.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 3),
                      child: _Pill(text: f.toUpperCase(), color: _formats[f]),
                    ),
                ],
              ),
            ),
            if (b.account != Account.device.id)
              Positioned(
                left: 5,
                top: 5,
                child: ListenableBuilder(
                  listenable: app.downloads,
                  builder: (context, _) => _kept(app),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _kept(Services app) {
    final keys = ['audio:${book.id}', 'text:${book.id}'];
    for (final k in keys) {
      if (app.downloads.progress(k) case final at?) return _Pill(ring: at);
    }
    return keys.any(app.downloads.has)
        ? const _Pill(icon: CupertinoIcons.arrow_down)
        : const SizedBox();
  }
}

/// How far a book is, along the bottom of its cover.
class _Bar extends StatelessWidget {
  const _Bar(this.part, {required this.height});
  final double part;
  final double height;

  @override
  Widget build(BuildContext context) {
    final eink = context.isEink;
    return Container(
      height: height,
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: Color(eink ? 0xffffffff : 0x8c000000),
        border: eink ? const Border(top: BorderSide()) : null,
      ),
      child: FractionallySizedBox(
        widthFactor: part.clamp(.03, 1),
        heightFactor: 1,
        child: ColoredBox(color: Color(eink ? 0xff000000 : 0xffffffff)),
      ),
    );
  }
}

/// A few letters or a sign on a cover.
class _Pill extends StatelessWidget {
  const _Pill({this.text, this.icon, this.ring, this.color});
  final String? text;
  final IconData? icon;
  final double? ring;

  /// Behind it, where it says something.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final eink = context.isEink;
    final ink = Color(eink ? 0xff000000 : 0xffffffff);
    return Container(
      height: 17,
      constraints: const BoxConstraints(minWidth: 17),
      padding: EdgeInsets.symmetric(horizontal: text == null ? 0 : 5.5),
      decoration: BoxDecoration(
        color: eink
            ? const Color(0xffffffff)
            : color ?? const Color(0xa6000000),
        border: eink ? Border.all() : null,
        borderRadius: BorderRadius.circular(color == null ? 9 : 4),
      ),
      child: Center(
        widthFactor: 1,
        child: ring != null
            ? Ring(ring!, size: 11, stroke: 2, color: ink)
            : icon != null
            ? Icon(icon, size: 11, color: ink)
            : Text(
                text!,
                textScaler: TextScaler.noScaling,
                style: context.note.copyWith(
                  fontSize: 9.5,
                  height: 1.1,
                  letterSpacing: .2,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
      ),
    );
  }
}

/// All books by the author, or first a choice where there are several.
void openAuthor(BuildContext context, Book b) {
  void go(String name) =>
      unawaited(push(context, ShelfPage.of1(Facet.authors, name)));
  final all = b.authors;
  if (all.length < 2) return go(all.firstOrNull ?? b.author);
  unawaited(
    showMenuAt(context, [for (final a in all) MenuItem(a, () => go(a))]),
  );
}

/// The two lines beneath a cover.
class _Names extends StatelessWidget {
  const _Names(
    this.title,
    this.about, {
    required this.onTitle,
    this.onAbout,
    this.menu,
  });
  final String title;
  final String about;
  final VoidCallback onTitle;
  final void Function(BuildContext)? onAbout;
  final List<MenuItem> Function()? menu;

  /// Two lines for the title and one for the rest, also in larger type.
  static double height(BuildContext context) =>
      8 + MediaQuery.textScalerOf(context).scale(14) / 14 * 57;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: height(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 7),
          Tap(
            onTap: onTitle,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.label.copyWith(fontSize: 14, height: 1.2),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Builder(
                    builder: (context) => Tap(
                      onTap: onAbout == null
                          ? onTitle
                          : () => onAbout!(context),
                      child: Text(
                        about,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.note,
                      ),
                    ),
                  ),
                ),
              ),
              if (menu != null)
                MoreButton(color: c.dim, size: 18, room: 22, items: menu!),
            ],
          ),
        ],
      ),
    );
  }
}

/// A cover on the shelf. It opens the book; the names beneath lead to what is
/// known about the book, and to its author.
class BookTile extends StatelessWidget {
  const BookTile(this.book, {super.key, this.square = false});
  final Book book;
  final bool square;

  static double names(BuildContext context) => _Names.height(context);

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library, p = lib.place(book.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Builder(
            builder: (context) => Tap(
              label: [
                book.title,
                book.author,
                if (p?.finished ?? false)
                  'Finished'
                else if (p?.started ?? false)
                  percentOf(p!),
              ].where((s) => s.isNotEmpty).join(', '),
              onTap: () => openBook(context, book),
              onLongPress: () => showMenuAt(context, bookMenu(context, book)),
              child: CoverView(
                lib.cover(book),
                title: book.title,
                author: book.author,
                square: square || book.audio && !book.readable,
                alignment: Alignment.bottomLeft,
                over: CoverMarks(book),
              ),
            ),
          ),
        ),
        _Names(
          book.title,
          book.author,
          onTitle: () => push(context, BookPage(book)),
          onAbout: book.author.isEmpty
              ? null
              : (context) => openAuthor(context, book),
          menu: () => bookMenu(context, book),
        ),
      ],
    );
  }
}

/// The books of a series as one: the one to read next, and another behind it.
class SeriesTile extends StatelessWidget {
  const SeriesTile(
    this.series, {
    super.key,
    required this.lens,
    this.square = false,
  });
  final Bundle series;
  final Lens lens;
  final bool square;

  /// The first that is not finished, and the one after it.
  static (Book, Book) topOf(BuildContext context, List<Book> books) {
    final lib = App.of(context).library;
    final at = math.max(
      0,
      books.indexWhere((b) => !(lib.place(b.id)?.finished ?? false)),
    );
    return (books[at], books[(at + 1) % books.length]);
  }

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final (front, back) = topOf(context, series.books);
    final page = ShelfPage.of1(Facet.series, series.name, lens: lens);
    void open() => unawaited(push(context, page));
    Widget cover(Book b, Alignment at) => FractionallySizedBox(
      alignment: at,
      widthFactor: .86,
      heightFactor: .88,
      child: CoverView(
        lib.cover(b),
        title: b.title,
        author: b.author,
        square: square || b.audio && !b.readable,
        alignment: at,
      ),
    );
    final count = plural(series.books.length, 'book');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Tap(
            label: '${series.name}, series, $count',
            onTap: open,
            child: Stack(
              fit: StackFit.expand,
              children: [
                cover(back, Alignment.topLeft),
                cover(front, Alignment.bottomRight),
              ],
            ),
          ),
        ),
        _Names(series.name, count, onTitle: open),
      ],
    );
  }
}

/// A card made of a cover out of focus, dark enough for white letters. On e-ink
/// it is paper with a line around it.
class HazeCard extends StatelessWidget {
  const HazeCard(this.cover, {super.key, required this.child});
  final CoverSource? cover;
  final Widget child;

  static Color ink(BuildContext context) =>
      context.isEink ? context.colors.ink : const Color(0xffffffff);

  @override
  Widget build(BuildContext context) {
    final c = context.colors, radius = BorderRadius.circular(12);
    if (c.eink) {
      return DecoratedBox(
        decoration: BoxDecoration(border: c.edge, borderRadius: radius),
        child: child,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: const Color(0xff4a4a4c),
          child: Stack(
            children: [
              if (cover != null) Positioned.fill(child: Haze(cover!)),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// `36%`, but neither nothing nor everything while one is in between.
String percentOf(Place p) => '${(p.fraction * 100).clamp(1, 99).round()}%';

/// A book on its way, as under Continue in Books.
class ContinueCard extends StatelessWidget {
  const ContinueCard(this.book, {super.key});
  final Book book;
  static const width = 264.0, height = 88.0;

  String _far(Place? p) {
    final kind = book.audio && book.readable
        ? (p?.heard ?? 0) > (p?.read ?? 0)
              ? 'Audiobook'
              : 'Book'
        : book.kindLabel;
    return p == null || !p.started ? kind : '$kind • ${percentOf(p)}';
  }

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library, cover = lib.cover(book);
    final ink = HazeCard.ink(context);
    final small = context.small.copyWith(
      fontSize: 14,
      color: ink.withValues(alpha: context.isEink ? 1 : .86),
    );
    Text text(String s, TextStyle style) =>
        Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Tap(
      onTap: () => openBook(context, book),
      onLongPress: () => showMenuAt(context, bookMenu(context, book)),
      child: SizedBox(
        width: width,
        height: height,
        child: HazeCard(
          cover,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
            child: Row(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 62),
                  child: CoverView(
                    cover,
                    title: book.title,
                    square: book.audio && !book.readable,
                    radius: 3,
                    snug: true,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      text(
                        book.title,
                        context.strong.copyWith(fontSize: 15, color: ink),
                      ),
                      const SizedBox(height: 1),
                      if (book.author.isNotEmpty) text(book.author, small),
                      const SizedBox(height: 1),
                      text(_far(lib.place(book.id)), small),
                    ],
                  ),
                ),
                MoreButton(color: ink, items: () => bookMenu(context, book)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Cards of one size in a line that scrolls sideways.
class CardStrip extends StatelessWidget {
  const CardStrip({
    super.key,
    required this.height,
    required this.count,
    required this.card,
    this.step,
  });
  final double height;
  final int count;

  /// From one card to the next, where only one is looked at at a time. The line
  /// comes to rest at them.
  final double? step;
  static const gap = 14.0;
  final Widget Function(BuildContext context, int i) card;

  /// Room for the shadows, which the list would cut off.
  static const _above = 3.0, _below = 14.0;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height + _above + _below,
    child: Sideways(
      (controller) => ListView.separated(
        controller: controller,
        scrollDirection: Axis.horizontal,
        physics: step == null || context.isEink ? null : _Steps(step!),
        padding: const EdgeInsets.fromLTRB(20, _above, 20, _below),
        itemCount: count,
        separatorBuilder: (_, _) => const SizedBox(width: gap),
        itemBuilder: card,
      ),
    ),
  );
}

/// One card further for every flick, as [PageScrollPhysics] does with pages.
class _Steps extends ScrollPhysics {
  const _Steps(this.step, {super.parent});
  final double step;

  @override
  _Steps applyTo(ScrollPhysics? ancestor) =>
      _Steps(step, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics at, double velocity) {
    if (velocity <= 0 && at.pixels <= at.minScrollExtent ||
        velocity >= 0 && at.pixels >= at.maxScrollExtent) {
      return super.createBallisticSimulation(at, velocity);
    }
    final near = toleranceFor(at);
    final by = velocity.abs() < near.velocity ? 0 : velocity.sign / 2;
    final to = ((at.pixels / step + by).round() * step).clamp(
      at.minScrollExtent,
      at.maxScrollExtent,
    );
    return (to - at.pixels).abs() < near.distance
        ? null
        : ScrollSpringSimulation(
            spring,
            at.pixels,
            to,
            velocity,
            tolerance: near,
          );
  }
}

/// A large card as under Top Picks in Books, with two lines at its foot.
class TopCard extends StatelessWidget {
  const TopCard({
    super.key,
    required this.child,
    required this.title,
    required this.about,
    required this.onTitle,
    required this.onAbout,
    this.sign,
  });
  final Widget child;
  final String title;
  final String about;
  final VoidCallback onTitle;
  final VoidCallback onAbout;

  /// Beside the two lines.
  final Widget? sign;

  static const width = 272.0, tall = 188.0, flat = 148.0;

  static BoxDecoration frame(Palette c) => BoxDecoration(
    color: c.card,
    border: c.edge ?? Border.all(color: c.hair, width: .5),
    borderRadius: BorderRadius.circular(14),
    boxShadow: c.eink
        ? null
        : const [
            BoxShadow(
              color: Color(0x1c000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
  );

  /// With so much room for what it shows.
  static double height(BuildContext context, double art) =>
      art + 32 + MediaQuery.textScalerOf(context).scale(14) / 14 * 64;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: width,
      decoration: frame(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: child),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Row(
              children: [
                if (sign != null) ...[sign!, const SizedBox(width: 11)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tap(
                        onTap: onTitle,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.strong.copyWith(fontSize: 16),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Tap(
                        onTap: onAbout,
                        child: Text(
                          about,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.small.copyWith(
                            fontSize: 14,
                            color: c.dim,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The book that comes next in a series, large, and the others beside it.
class NextCard extends StatelessWidget {
  const NextCard(
    this.book,
    this.series, {
    super.key,
    required this.lens,
    required this.art,
  });
  final Book book;
  final List<Book> series;
  final Lens lens;

  /// The height of the cover.
  final double art;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final at = series.indexWhere((b) => b.id == book.id);
    final others = [...series.skip(at + 1), ...series.take(math.max(0, at))];
    // Each leads to its own page, where one can see what it is first.
    Widget cover(Book b, double height, {bool marked = false}) => Builder(
      builder: (context) => Tap(
        label: '${b.title}, ${b.author}',
        onTap: () => push(context, BookPage(b)),
        onLongPress: () => showMenuAt(context, bookMenu(context, b)),
        child: SizedBox(
          height: height,
          child: CoverView(
            lib.cover(b),
            title: b.title,
            author: b.author,
            square: b.audio && !b.readable,
            radius: marked ? 4 : 3,
            snug: true,
            over: marked ? CoverMarks(b) : null,
          ),
        ),
      ),
    );
    final small = (art - 10) / 2;
    return TopCard(
      title: book.title,
      about:
          '${book.number.isEmpty ? 'Next' : 'Book ${book.number}'} in ${book.series}',
      onTitle: () => push(context, BookPage(book)),
      onAbout: () =>
          push(context, ShelfPage.of1(Facet.series, book.series, lens: lens)),
      // As many as there is room for. The last one is cut off by the edge.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 0, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            cover(book, art, marked: true),
            for (var i = 0; i < math.min(others.length, 6); i += 2)
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Column(
                  children: [
                    cover(others[i], small),
                    if (i + 1 < others.length) ...[
                      const SizedBox(height: 10),
                      cover(others[i + 1], small),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// An author as the mixes stand in Music: the name on a tile in the colour of
/// a cover, and the books around it, some large and some small.
class AuthorCard extends StatelessWidget {
  const AuthorCard(
    this.name,
    this.books, {
    super.key,
    required this.onTap,
    required this.flat,
  });
  final String name;
  final List<Book> books;
  final VoidCallback onTap;

  /// Every cover in the row is square, so the tiles are too.
  final bool flat;

  static const _gap = 5.0, _edge = 14.0;
  static Size _cell(bool flat) =>
      flat ? const Size(56, 56) : const Size(48, 72);

  /// Three tiles and what is around them.
  static double height(bool flat) =>
      _cell(flat).height * 3 + _gap * 2 + _edge * 2;

  /// Whether [books] are all square.
  static bool isFlat(Iterable<Book> books) =>
      books.every((b) => b.audio && !b.readable);

  /// Which tiles the covers take, as column, row and how many across and down.
  /// The first is for the name. After the covers may be one more tile, for how
  /// many are left.
  static (int, List<(int, int, int, int)>) _plan(int n) => switch (n) {
    1 => (5, const [(0, 0, 2, 3), (2, 0, 3, 3)]),
    2 ||
    3 => (5, const [(0, 0, 2, 2), (2, 0, 3, 3), (0, 2, 1, 1), (1, 2, 1, 1)]),
    < 7 => (
      4,
      const [
        (0, 0, 2, 2), (2, 0, 2, 2), //
        (0, 2, 1, 1), (1, 2, 1, 1), (2, 2, 1, 1), (3, 2, 1, 1),
      ],
    ),
    _ => (
      5,
      const [
        (0, 0, 2, 2), (3, 0, 2, 2), (2, 0, 1, 1), (2, 1, 1, 1), //
        (0, 2, 1, 1), (1, 2, 1, 1), (2, 2, 1, 1), (3, 2, 1, 1), (4, 2, 1, 1),
      ],
    ),
  };

  @override
  Widget build(BuildContext context) {
    final c = context.colors, lib = App.of(context).library;
    final cell = _cell(flat);
    final (across, places) = _plan(books.length);
    double wide(int n) => n * cell.width + (n - 1) * _gap;
    double high(int n) => n * cell.height + (n - 1) * _gap;
    Widget at((int, int, int, int) p, Widget child) => Positioned(
      left: p.$1 * (cell.width + _gap),
      top: p.$2 * (cell.height + _gap),
      width: wide(p.$3),
      height: high(p.$4),
      child: child,
    );
    final room = places.length - 1;
    // The last tile says how many there is no room for.
    final shown = books.length > room ? room - 1 : books.length;
    final frame = TopCard.frame(c);
    return Tap(
      label: '$name, ${plural(books.length, 'book')}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: Container(
          width: wide(across) + _edge * 2,
          height: height(flat),
          // The line around it takes some of the edge, not of the tiles.
          padding: const EdgeInsets.all(_edge).subtract(frame.padding),
          decoration: frame,
          child: Stack(
            children: [
              at(places.first, _name(context)),
              for (var i = 0; i < shown; i++)
                at(
                  places[i + 1],
                  CoverView(
                    lib.cover(books[i]),
                    title: books[i].title,
                    author: books[i].author,
                    square: flat,
                    fit: BoxFit.cover,
                    shadow: false,
                    radius: 4,
                    line: c.hair,
                  ),
                ),
              if (shown < room)
                at(
                  places[shown + 1],
                  Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.fill,
                      border: c.edge,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: shown == books.length
                        ? Icon(
                            CupertinoIcons.chevron_right,
                            size: 18,
                            color: c.dim,
                          )
                        : Text(
                            '+${books.length - shown}',
                            style: context.strong.copyWith(fontSize: 16),
                          ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _name(BuildContext context) => PlayerPaint(
    cover: App.of(context).library.cover(books.first),
    look: context.isEink ? PlayerLook.white : PlayerLook.cover,
    builder: (context, c) => Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 8, 8),
      decoration: BoxDecoration(
        color: c.ground,
        border: c.eink ? Border.all(color: c.ink) : null,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(height: .5, color: c.ink.withValues(alpha: .55)),
          const SizedBox(height: 7),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => Text(
                name,
                overflow: TextOverflow.fade,
                style: context.section.copyWith(
                  color: c.ink,
                  height: 1.12,
                  fontSize: _size(context, box),
                ),
              ),
            ),
          ),
          Text(
            plural(books.length, 'book'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.note.copyWith(fontSize: 11.5, color: c.dim),
          ),
        ],
      ),
    ),
  );

  /// The largest size at which all of the name fits and no word is broken.
  double _size(BuildContext context, BoxConstraints box) {
    final style = context.section.copyWith(height: 1.12);
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    );
    Size laid(String text, double size, double room) {
      painter
        ..text = TextSpan(
          text: text,
          style: style.copyWith(fontSize: size),
        )
        ..layout(maxWidth: room);
      return painter.size;
    }

    final words = name.replaceAll(RegExp(r'\s+'), '\n');
    var size = 21.0;
    while (size > 9 &&
        (laid(words, size, double.infinity).width > box.maxWidth ||
            laid(name, size, box.maxWidth).height > box.maxHeight)) {
      size -= .5;
    }
    painter.dispose();
    return size;
  }
}

/// Something that was marked in a book, to come back to.
class QuoteCard extends StatelessWidget {
  const QuoteCard(this.book, this.mark, {super.key});
  final Book book;
  final Mark mark;

  @override
  Widget build(BuildContext context) => TopCard(
    title: book.title,
    about: mark.chapter.isEmpty ? book.author : mark.chapter,
    onTitle: () => push(context, BookPage(book)),
    onAbout: () => openReader(context, book, mark: mark),
    sign: SizedBox(
      height: 44,
      child: CoverView(
        App.of(context).library.cover(book),
        title: book.title,
        radius: 2,
        snug: true,
      ),
    ),
    child: Tap(
      onTap: () => openReader(context, book, mark: mark),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 3,
              decoration: BoxDecoration(
                color: context.isEink
                    ? context.colors.ink
                    : highlights[mark.color] ?? highlights['yellow'],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final style = context.body.copyWith(height: 1.36);
                  final line =
                      MediaQuery.textScalerOf(context).scale(17) * 1.36;
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      mark.text.trim(),
                      maxLines: math.max(1, (box.maxHeight / line).floor()),
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
