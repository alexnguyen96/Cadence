import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import 'book_edit.dart';
import 'book_views.dart';
import 'library_page.dart';
import 'reader.dart';
import 'theme.dart';
import 'widgets.dart';

/// Everything about a book.
class BookPage extends StatefulWidget {
  const BookPage(this.book, {super.key});
  final Book book;
  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  bool _started = false;
  List<Chapter> _chapters = const [];
  List<Book> _similar = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_load());
  }

  /// What the list of all books leaves out. None of it is waited for.
  Future<void> _load() async {
    final app = App.of(context), lib = app.library, b = widget.book;
    final desk = lib.desk(b);
    Future<void> quietly(Future<void> Function() what) async {
      try {
        await what();
      } catch (_) {
        // The page does without.
      }
    }

    unawaited(quietly(() => lib.lookUp(b)));
    unawaited(lib.refreshMarks(b));
    if (desk == null) return;
    unawaited(
      quietly(() async {
        await desk.rights();
        final similar = await lib.similar(b);
        if (mounted) setState(() => _similar = similar);
      }),
    );
    if (!b.audio) return;
    final kept = app.downloads['audio:${b.id}']?.info;
    if (kept != null) {
      setState(() => _chapters = Recording.fromJson(kept).chapters);
      return;
    }
    await quietly(() async {
      final chapters = await desk.chapters(b);
      if (mounted) setState(() => _chapters = chapters);
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return ListenableBuilder(
      listenable: Listenable.merge([lib, app.downloads]),
      builder: (context, _) {
        final b = lib.book(widget.book.id) ?? widget.book;
        final c = context.colors, wide = onDesk && context.isWide;
        final gutter = gutterOf(context);
        final all = lib.marks(b.id);
        final marks = all.where((m) => m.isHighlight).toList();
        final spots = all.where((m) => !m.isHighlight).toList()
          ..sort(
            (a, b) =>
                (a.seconds ?? a.fraction).compareTo(b.seconds ?? b.fraction),
          );
        final note = lib.opinion(b.id)?.note ?? '';
        final series = b.series.isEmpty
            ? const <Book>[]
            : lib.inSeries(b.series);
        final more = [
          for (final x in lib.by(b.author))
            if (x.id != b.id && (b.series.isEmpty || x.series != b.series)) x,
        ];
        return CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            previousPageTitle: 'Back',
            automaticBackgroundVisibility: true,
            transitionBetweenRoutes: false,
            backgroundColor: c.paper.withValues(alpha: .9),
            border: null,
            trailing: MoreButton(
              round: true,
              items: () => bookMenu(context, b, page: false),
            ),
          ),
          child: ListView(
            primary: onDesk ? true : null,
            padding: EdgeInsets.fromLTRB(
              gutter,
              MediaQuery.paddingOf(context).top + 60,
              gutter,
              MediaQuery.paddingOf(context).bottom + 32,
            ),
            children: [
              if (wide)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 0, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 260,
                        height: b.audio && !b.readable ? 260 : 380,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: _cover(b),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 520),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  0,
                                  20,
                                  18,
                                ),
                                child: _head(b, wide: true),
                              ),
                            ),
                            if (b.description.isNotEmpty)
                              LongText(plain(b.description), lines: 6),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                SizedBox(height: context.isWide ? 320 : 260, child: _cover(b)),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
                      child: _head(b),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 26),
              _Facts(b),
              if (b.description.isNotEmpty && !wide) ...[
                const SectionTitle('About This Book'),
                LongText(plain(b.description)),
              ],
              SectionTitle(
                'Your Note',
                trailing: Tap(
                  minSize: 34,
                  onTap: () => _writeNote(b, note),
                  child: Text(
                    note.isEmpty ? 'Write…' : 'Edit…',
                    style: context.small,
                  ),
                ),
              ),
              if (note.isNotEmpty)
                LongText(note, lines: 8)
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text('Nothing yet', style: context.note),
                ),
              if (_chapters.length > 1) _Chapters(b, _chapters),
              if (spots.isNotEmpty) ...[
                const SectionTitle('Bookmarks'),
                for (final m in spots.take(30)) _Spot(b, m),
              ],
              if (marks.isNotEmpty) ...[
                const SectionTitle('Highlights'),
                for (final m in marks.take(20)) HighlightRow(b, m),
              ],
              if (series.length > 1) ...[
                SectionTitle(
                  b.series,
                  onTap: () =>
                      push(context, ShelfPage.of1(Facet.series, b.series)),
                ),
                BookStrip(series, height: 160),
              ],
              if (more.isNotEmpty) ...[
                SectionTitle(
                  'More by ${b.authors.firstOrNull ?? b.author}',
                  onTap: () => push(
                    context,
                    ShelfPage.of1(
                      Facet.authors,
                      b.authors.firstOrNull ?? b.author,
                    ),
                  ),
                ),
                BookStrip(more.take(20).toList(), height: 160),
              ],
              if (_similar.isNotEmpty) ...[
                const SectionTitle('More Like This'),
                BookStrip(_similar, height: 160),
              ],
              const SectionTitle('Information'),
              _Information(b),
            ],
          ),
        );
      },
    );
  }

  Future<void> _writeNote(Book b, String now) async {
    final lib = App.of(context).library;
    final text = await ask(context, 'Your Note', text: now, lines: 10);
    if (text != null) await lib.setNote(b, text);
  }

  Widget _cover(Book b) => CoverView(
    App.of(context).library.cover(b, large: true),
    title: b.title,
    author: b.author,
    square: b.audio && !b.readable,
    radius: 5,
  );

  Widget _head(Book b, {bool wide = false}) {
    final lib = App.of(context).library, c = context.colors;
    final align = wide ? TextAlign.left : TextAlign.center;
    return Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(b.title, textAlign: align, style: context.headline),
        if (b.subtitle.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              b.subtitle,
              textAlign: align,
              style: context.small.copyWith(color: c.dim),
            ),
          ),
        if (b.author.isNotEmpty)
          Tap(
            minSize: 34,
            onTap: () =>
                push(context, ShelfPage.of1(Facet.authors, b.authors.first)),
            child: Text(
              b.author,
              textAlign: align,
              style: context.body.copyWith(color: c.dim),
            ),
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              b.account == Account.device.id
                  ? CupertinoIcons.device_phone_portrait
                  : CupertinoIcons.cloud,
              size: 14,
              color: c.dim,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                lib.origin(b),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.note,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Actions(b, lib.place(b.id)),
        const SizedBox(height: 10),
        _Status(b),
        const SizedBox(height: 12),
        Stars(lib.opinion(b.id)?.rating ?? 0, (v) => unawaited(lib.rate(b, v))),
        if (b.readable && !b.opens)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(
              'Cadence reads EPUB, PDF and CBZ. This book is '
              '${b.format!.toUpperCase()}.',
              textAlign: align,
              style: context.note,
            ),
          ),
      ],
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions(this.book, this.place);
  final Book book;
  final Place? place;

  @override
  Widget build(BuildContext context) {
    final p = place, done = p?.finished ?? false;
    String percent(double f) => '${(f * 100).clamp(1, 99).round()}%';
    final reading = !done && (p?.read ?? 0) > 0;
    final hearing = !done && (p?.heard ?? 0) > 0;
    // The louder one is what was done last.
    final listenFirst = book.audio && (!book.opens || hearing && !reading);
    final read = book.opens
        ? PillButton(
            reading ? 'Read, ${percent(p!.read)}' : 'Read',
            icon: CupertinoIcons.book_fill,
            quiet: listenFirst,
            wide: true,
            onTap: () => openReader(context, book),
          )
        : null;
    final hear = book.audio
        ? PillButton(
            hearing ? 'Listen, ${percent(p!.heard)}' : 'Listen',
            icon: CupertinoIcons.headphones,
            quiet: !listenFirst,
            wide: true,
            onTap: () => listen(context, book),
          )
        : null;
    return Row(
      children: [
        if (read != null) Expanded(child: read),
        if (read != null && hear != null) const SizedBox(width: 10),
        if (hear != null) Expanded(child: hear),
      ],
    );
  }
}

/// Want to read, reading, on hold: what someone says about the book.
class _Status extends StatelessWidget {
  const _Status(this.book);
  final Book book;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library, now = lib.status(book);
    final plain = now == ReadStatus.unread || now == ReadStatus.want;
    return Builder(
      builder: (context) {
        void menu() => showMenuAt(context, [
          for (final s in ReadStatus.values)
            MenuItem(
              s.label,
              () => chooseStatus(context, book, s),
              checked: s == now,
            ),
        ]);
        return Row(
          children: [
            Expanded(
              child: PillButton(
                plain
                    ? now == ReadStatus.want
                          ? 'In Want to Read'
                          : 'Want to Read'
                    : now.label,
                icon: now == ReadStatus.unread
                    ? CupertinoIcons.plus
                    : CupertinoIcons.checkmark,
                quiet: true,
                wide: true,
                onTap: plain
                    ? () => lib.setStatus(
                        book,
                        now == ReadStatus.want
                            ? ReadStatus.unread
                            : ReadStatus.want,
                      )
                    : menu,
              ),
            ),
            const SizedBox(width: 10),
            Tap(
              label: 'Choose a status',
              onTap: menu,
              child: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: context.colors.fill,
                  border: context.colors.edge,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  CupertinoIcons.chevron_up_chevron_down,
                  size: 16,
                  color: context.colors.ink,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Five stars that go in halves. Pressing the same again takes them off.
class Stars extends StatelessWidget {
  const Stars(this.value, this.onRate, {super.key});
  final double value;
  final ValueChanged<double> onRate;

  static const _each = 34.0;

  void _set(double v) => onRate(v == value ? 0 : v);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      slider: true,
      label: 'Your rating',
      value: value == 0 ? 'None' : '$value of 5',
      increasedValue: '${math.min(5.0, value + .5)}',
      decreasedValue: '${math.max(0.0, value - .5)}',
      onIncrease: () => onRate(math.min(5, value + .5)),
      onDecrease: () => onRate(math.max(0, value - .5)),
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _set(
            ((d.localPosition.dx / _each * 2).ceil() / 2).clamp(.5, 5.0),
          ),
          child: SizedBox(
            height: 40,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 1; i <= 5; i++)
                  SizedBox(
                    width: _each,
                    child: Icon(
                      value >= i
                          ? CupertinoIcons.star_fill
                          : value >= i - .5
                          ? CupertinoIcons.star_lefthalf_fill
                          : CupertinoIcons.star,
                      size: 23,
                      color: value >= i - .5 ? c.ink : c.dim,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The chapters of an audiobook, a few of them until all are asked for.
class _Chapters extends StatefulWidget {
  const _Chapters(this.book, this.chapters);
  final Book book;
  final List<Chapter> chapters;
  @override
  State<_Chapters> createState() => _ChaptersState();
}

class _ChaptersState extends State<_Chapters> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final all = widget.chapters, c = context.colors;
    final at = App.of(context).library.place(widget.book.id)?.seconds ?? 0;
    final now = at > 0 ? all.lastIndexWhere((x) => x.start <= at) : -1;
    // The one that is playing is among the few.
    final first = _all ? 0 : (now - 1).clamp(0, all.length);
    final shown = _all ? all : all.skip(first).take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          plural(all.length, 'Chapter'),
          trailing: all.length <= 5
              ? null
              : Tap(
                  minSize: 34,
                  onTap: () => setState(() => _all = !_all),
                  child: Text(
                    _all ? 'Fewer' : 'Show All',
                    style: context.small,
                  ),
                ),
        ),
        for (final (i, x) in shown.indexed)
          Tap(
            onTap: () => listen(context, widget.book, at: x.start),
            child: Container(
              margin: const EdgeInsets.only(left: 20),
              padding: const EdgeInsets.fromLTRB(0, 11, 20, 11),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.hair, width: .5)),
              ),
              child: Row(
                children: [
                  if (first + i == now)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Icon(
                        CupertinoIcons.play_fill,
                        size: 12,
                        color: c.ink,
                      ),
                    ),
                  Expanded(
                    child: Text(
                      x.title,
                      style: first + i == now
                          ? context.strong.copyWith(fontSize: 16)
                          : context.label,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(clock(x.length), style: context.note),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A bookmark, in the audio or in the text.
class _Spot extends StatelessWidget {
  const _Spot(this.book, this.mark);
  final Book book;
  final Mark mark;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: () => mark.isAudio
        ? listen(context, book, at: mark.seconds)
        : openReader(context, book, mark: mark),
    onLongPress: () => showMenuAt(context, [
      MenuItem(
        'Remove Bookmark',
        () => App.of(context).library.removeMark(book, mark),
        icon: CupertinoIcons.trash,
        destructive: true,
      ),
    ]),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.bookmark_fill,
            size: 15,
            color: context.colors.dim,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              [
                if (mark.text.isNotEmpty) mark.text,
                if (mark.note.isNotEmpty) mark.note,
                if (mark.text.isEmpty && mark.note.isEmpty) 'Bookmark',
              ].join('\n'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: context.small,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            mark.isAudio
                ? clock(mark.seconds!)
                : mark.page != null
                ? 'Page ${mark.page}'
                : mark.chapter,
            style: context.note,
          ),
        ],
      ),
    ),
  );
}

/// Where the book is from, what it is, and when things happened.
class _Information extends StatelessWidget {
  const _Information(this.b);
  final Book b;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library, p = lib.place(b.id);
    final account = lib.accountOf(b);
    final begun = lib.opinion(b.id)?.begun;
    final rows = <(String, String)>[
      ('From', lib.nameOf(account)),
      if (account.url.isNotEmpty)
        ('Address', Uri.tryParse(account.url)?.host ?? account.url),
      if (lib.libraryName(b) case final l when l.isNotEmpty) ('Library', l),
      ('Kind', b.kindLabel),
      if (b.format != null) ('Format', b.format!.toUpperCase()),
      if (b.duration > 0) ('Length', span(b.duration)),
      if (b.size > 0) ('Size', bytes(b.size)),
      ('Added', day(b.added)),
      if (begun != null) ('Started', day(begun)),
      if (p?.finishedAt case final at?) ('Finished', day(at)),
      if (b.genres.length > 1) ('Genres', b.genres.join(', ')),
      if (b.tags.isNotEmpty) ('Tags', b.tags.join(', ')),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          for (final (name, value) in rows)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: context.colors.hair, width: .5),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(
                      name,
                      style: context.small.copyWith(color: context.colors.dim),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: context.small,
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

/// The strip of small facts, as in the Book Store.
class _Facts extends StatelessWidget {
  const _Facts(this.b);
  final Book b;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final facts = <(String, String, String)>[
      if (b.genres.isNotEmpty) ('GENRE', b.genres.first, ''),
      if (b.year > 0) ('RELEASED', '${b.year}', ''),
      if (b.duration > 0) ('LENGTH', span(b.duration), ''),
      if (b.pages > 0) ('LENGTH', '${b.pages}', 'Pages'),
      if (b.narrator.isNotEmpty) ('NARRATOR', b.narrator, ''),
      if (b.series.isNotEmpty)
        ('SERIES', b.seriesIndex.isEmpty ? '–' : b.seriesIndex, b.series),
      if (b.language.isNotEmpty) ('LANGUAGE', b.language.toUpperCase(), ''),
      if (b.publisher.isNotEmpty) ('PUBLISHER', b.publisher, ''),
      if (b.size > 0) ('SIZE', bytes(b.size), (b.format ?? '').toUpperCase()),
    ];
    if (facts.isEmpty) return const SizedBox();
    return SizedBox(
      height: 78,
      child: Sideways(
        (controller) => ListView.separated(
          controller: controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: facts.length,
          separatorBuilder: (_, _) => Center(
            child: Container(
              width: .5,
              height: 40,
              margin: const EdgeInsets.symmetric(horizontal: 14),
              color: c.hair,
            ),
          ),
          itemBuilder: (context, i) {
            final (label, value, under) = facts[i];
            return ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 76, maxWidth: 170),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: context.note.copyWith(
                      fontSize: 10.5,
                      letterSpacing: .4,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(fontSize: 16),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    under,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.note.copyWith(fontSize: 11.5),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class HighlightRow extends StatelessWidget {
  const HighlightRow(this.book, this.mark, {super.key});
  final Book book;
  final Mark mark;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: () => openReader(context, book, mark: mark),
    child: Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 10),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: highlights[mark.color] ?? highlights['yellow']!,
            width: 3,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            mark.text,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: context.small.copyWith(height: 1.4),
          ),
          if (mark.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(mark.note, style: context.small),
            ),
          if (mark.chapter.isNotEmpty) Text(mark.chapter, style: context.note),
        ],
      ),
    ),
  );
}

/// A few lines, and all of it when asked.
class LongText extends StatefulWidget {
  const LongText(this.text, {super.key, this.lines = 5});
  final String text;
  final int lines;
  @override
  State<LongText> createState() => _LongTextState();
}

class _LongTextState extends State<LongText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final style = context.small.copyWith(height: 1.45);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(
        builder: (context, box) {
          final painter = TextPainter(
            text: TextSpan(text: widget.text, style: style),
            textDirection: TextDirection.ltr,
            maxLines: widget.lines,
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: box.maxWidth);
          final cut = painter.didExceedMaxLines;
          painter.dispose();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.text,
                maxLines: _open ? null : widget.lines,
                overflow: _open ? null : TextOverflow.ellipsis,
                style: style,
              ),
              if (cut)
                Tap(
                  minSize: 34,
                  onTap: () => setState(() => _open = !_open),
                  child: Text(
                    _open ? 'Less' : 'More',
                    style: context.strong.copyWith(fontSize: 15),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
