import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../app.dart';
import '../core/models.dart' hide Chapter;
import '../core/text.dart';
import '../data/settings.dart';
import '../reader/pictures.dart';
import 'eink.dart';
import 'reader.dart';
import 'reader_fonts.dart';
import 'theme.dart';
import 'widgets.dart';

/// What can be done with the words that are selected.
class SelectionMenu extends StatelessWidget {
  const SelectionMenu({
    super.key,
    required this.at,
    required this.mark,
    required this.onColor,
    required this.onNote,
    required this.onCopy,
    required this.onSearch,
    required this.onShare,
    this.onRemove,
  });
  final Rect at;
  final Mark? mark;
  final ValueChanged<String> onColor;
  final VoidCallback onNote;
  final VoidCallback onCopy;
  final VoidCallback onSearch;
  final VoidCallback onShare;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xffffffff);
    const height = 92.0;
    final size = MediaQuery.sizeOf(context);
    final width = math.min(size.width - 24, 336.0);
    final above = at.top - height - 14 > MediaQuery.paddingOf(context).top;
    Widget act(String text, VoidCallback onTap) => Expanded(
      child: Tap(
        onTap: onTap,
        minSize: 44,
        child: Text(text, style: context.small.copyWith(color: ink)),
      ),
    );
    return Positioned(
      left: (at.center.dx - width / 2).clamp(12, size.width - width - 12),
      top: above
          ? at.top - height - 14
          : math.min(at.bottom + 16, size.height - height - 40),
      width: width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xf52c2c2e),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0x33ffffff), width: .5),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 47,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final MapEntry(key: name, value: color)
                      in highlights.entries)
                    Tap(
                      label: 'Highlight in $name',
                      minSize: 44,
                      onTap: () => onColor(name),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: mark?.color == name
                              ? Border.all(color: ink, width: 2.5)
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Container(height: .5, color: const Color(0x33ffffff)),
            Row(
              children: [
                act('Copy', onCopy),
                act('Note', onNote),
                onRemove != null
                    ? act('Remove', onRemove!)
                    : act('Search', onSearch),
                act('Share', onShare),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Type, paper and how pages turn.
class TextSheet extends StatefulWidget {
  const TextSheet(this.state, {super.key});
  final ReaderScreenState state;
  @override
  State<TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<TextSheet> {
  double? _light;
  bool get _canDim =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  void initState() {
    super.initState();
    if (_canDim) {
      unawaited(
        ScreenBrightness.instance.application
            .then((v) {
              if (mounted) setState(() => _light = v);
            })
            .catchError((Object _) {}),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    final text = widget.state.pictures == null;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final c = context.colors;
        return Column(
          children: [
            const SheetBar('Reading'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(top: 8, bottom: 40),
                children: [
                  if (_canDim && _light != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(28, 0, 28, 16),
                      child: Row(
                        children: [
                          Icon(CupertinoIcons.sun_min, size: 20, color: c.dim),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Bar(
                              value: _light!,
                              ink: c.ink,
                              knob: 11,
                              label: 'Brightness',
                              onChanged: (v) {
                                setState(() => _light = v);
                                widget.state.dim(v);
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Icon(CupertinoIcons.sun_max, size: 24, color: c.dim),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final t in ReaderTheme.values)
                          _PaperChoice(
                            t,
                            widget.state.pageColour == t,
                            () => widget.state.pageColour = t,
                          ),
                      ],
                    ),
                  ),
                  if (text) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 22),
                      child: Row(
                        children: [
                          _size(context, s, -1, 15),
                          const SizedBox(width: 10),
                          _size(context, s, 1, 25),
                        ],
                      ),
                    ),
                    _Fonts(s),
                    Group(
                      title: 'Layout',
                      children: [
                        _slide(
                          context,
                          'Line spacing',
                          s.lineHeight,
                          1.15,
                          2,
                          (v) => s.lineHeight = (v * 20).round() / 20,
                        ),
                        _slide(
                          context,
                          'Margins',
                          s.margin,
                          12,
                          72,
                          (v) => s.margin = (v / 4).round() * 4,
                        ),
                        SwitchRow(
                          'Justify text',
                          s.justify,
                          (v) => s.justify = v,
                        ),
                        SwitchRow('Bold text', s.bold, (v) => s.bold = v),
                      ],
                    ),
                  ],
                  Group(
                    title: 'Turning pages',
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Choice<PageTurn>(
                          value: s.turn == PageTurn.scroll && !text
                              ? PageTurn.slide
                              : s.turn,
                          options: {
                            for (final t in PageTurn.values)
                              if (text || t != PageTurn.scroll) t: t.label,
                          },
                          onChanged: (t) => s.turn = t,
                        ),
                      ),
                      SwitchRow(
                        'Both edges go forward',
                        s.bothForward,
                        (v) => s.bothForward = v,
                        about: 'Swipe to go back',
                      ),
                      SwitchRow(
                        'Own page colour in dark mode',
                        s.pageFollows,
                        (v) => s.pageFollows = v,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _size(BuildContext context, Settings s, int by, double shown) =>
      Expanded(
        child: Tap(
          label: by < 0 ? 'Smaller text' : 'Larger text',
          onTap: () => s.textSize = (s.textSize + by).clamp(12, 40),
          child: Container(
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.colors.fill,
              border: context.colors.edge,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text('A', style: context.body.copyWith(fontSize: shown)),
          ),
        ),
      );

  Widget _slide(
    BuildContext context,
    String title,
    double value,
    double from,
    double to,
    ValueChanged<double> onEnd,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Row(
      children: [
        SizedBox(width: 118, child: Text(title, style: context.label)),
        Expanded(
          child: Bar(
            value: (value - from) / (to - from),
            ink: context.colors.ink,
            knob: 9,
            label: title,
            onEnd: (v) => onEnd(from + v * (to - from)),
            onChanged: (v) => onEnd(from + v * (to - from)),
          ),
        ),
      ],
    ),
  );
}

/// Every font as a word or two of itself, side by side.
class _Fonts extends StatefulWidget {
  const _Fonts(this.settings);
  final Settings settings;
  @override
  State<_Fonts> createState() => _FontsState();
}

class _FontsState extends State<_Fonts> {
  static const _width = 104.0, _gap = 10.0;
  final _all = ReaderFont.all;
  late ReaderFont _now = ReaderFont.of(widget.settings.font);

  @override
  void initState() {
    super.initState();
    // Text that waits for its font is drawn anew by itself.
    for (final f in _all) {
      unawaited(f.load());
    }
  }

  Future<void> _pick(ReaderFont f) async {
    setState(() => _now = f);
    // The pages are laid out once, so the letters have to be there.
    await f.load();
    if (mounted && _now == f) widget.settings.font = f.family;
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 32, 7),
          child: Row(
            children: [
              Text('Font', style: context.note),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _now.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: context.note,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 60 + 36 * scale,
          child: LayoutBuilder(
            builder: (context, box) {
              final all = 32 + _all.length * (_width + _gap) - _gap;
              // The one in use is in the middle at first.
              final at =
                  16 +
                  _all.indexWhere((f) => f.family == _now.family) *
                      (_width + _gap) -
                  (box.maxWidth - _width) / 2;
              return Sideways(
                start: at.clamp(0, math.max(0, all - box.maxWidth)),
                (controller) => ListView.separated(
                  controller: controller,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _all.length,
                  separatorBuilder: (_, _) => const SizedBox(width: _gap),
                  itemBuilder: (context, i) => _tile(context, _all[i]),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _tile(BuildContext context, ReaderFont f) {
    final c = context.colors, chosen = f.family == _now.family;
    final family = f.family.isEmpty ? 'Source Serif' : f.family;
    return Semantics(
      selected: chosen,
      child: Tap(
        label: f.name,
        onTap: () => _pick(f),
        child: ExcludeSemantics(
          child: Container(
            width: _width,
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
            decoration: BoxDecoration(
              color: c.fill.withValues(alpha: c.dark ? 1 : .75),
              borderRadius: BorderRadius.circular(10),
              // Thin or thick, it takes no room from the letters.
              border: Border.all(
                color: chosen || c.eink ? c.ink : const Color(0x00000000),
                width: chosen ? 2 : 1,
              ),
            ),
            child: Column(
              children: [
                SizedBox(
                  height: 42,
                  child: FittedBox(
                    child: Text(
                      'Aa',
                      style: context.body.copyWith(
                        fontSize: 27,
                        height: 1.3,
                        fontFamily: family,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      f.name,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: context.note.copyWith(
                        fontSize: 12.5,
                        height: 1.15,
                        color: chosen ? c.ink : c.dim,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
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

class _PaperChoice extends StatelessWidget {
  const _PaperChoice(this.theme, this.chosen, this.onTap);
  final ReaderTheme theme;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = papers[theme]!;
    return Tap(
      label: '${theme.name} pages',
      onTap: onTap,
      child: Container(
        width: 62,
        height: 62,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.ground,
          shape: BoxShape.circle,
          border: Border.all(
            color: chosen ? context.colors.ink : context.colors.hair,
            width: chosen ? 2.5 : 1,
          ),
        ),
        child: Text(
          'Aa',
          style: context.body.copyWith(fontSize: 21, color: p.ink),
        ),
      ),
    );
  }
}

/// Contents, bookmarks and highlights.
class ContentsSheet extends StatefulWidget {
  const ContentsSheet(this.state, {super.key});
  final ReaderScreenState state;
  @override
  State<ContentsSheet> createState() => _ContentsSheetState();
}

class _ContentsSheetState extends State<ContentsSheet> {
  int _tab = 0;
  final _here = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_here.currentContext case final c?) {
        unawaited(Scrollable.ensureVisible(c, alignment: .4));
      }
    });
  }

  void _go(VoidCallback go) {
    Navigator.pop(context);
    widget.state.jump(go);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state, lib = App.of(context).library;
    return Column(
      children: [
        SheetBar(s.book.title),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Choice<int>(
            value: _tab,
            options: {
              0: 'Contents',
              1: 'Bookmarks',
              if (s.pictures == null) 2: 'Highlights',
            },
            onChanged: (t) => setState(() => _tab = t),
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: lib,
            builder: (context, _) {
              if (_tab == 0) return _contents(context);
              final marks = [
                for (final m in lib.marks(s.book.id))
                  if (!m.isAudio && m.isHighlight == (_tab == 2)) m,
              ]..sort((a, b) => _at(a).compareTo(_at(b)));
              if (marks.isEmpty) {
                return Empty(
                  _tab == 1 ? 'No bookmarks' : 'No highlights',
                  _tab == 1
                      ? 'Tap the ribbon at the top of a page to come back to it.'
                      : 'Hold a word, drag over what matters, then pick a '
                            'colour or write a note.',
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.only(bottom: 40),
                itemCount: marks.length,
                separatorBuilder: (context, _) => Container(
                  margin: const EdgeInsets.only(left: 20),
                  height: .5,
                  color: context.colors.hair,
                ),
                itemBuilder: (context, i) => _mark(context, marks[i]),
              );
            },
          ),
        ),
      ],
    );
  }

  double _at(Mark m) =>
      m.page?.toDouble() ??
      (m.fraction > 0 ? m.fraction : m.created.millisecondsSinceEpoch / 1e15);

  Widget _contents(BuildContext context) {
    final s = widget.state;
    final List<({String title, int depth, VoidCallback go, bool here})> rows;
    if (s.pictures case final p?) {
      final at = p.contents.lastIndexWhere((c) => c.page <= s.page);
      rows = [
        for (final (i, c) in p.contents.indexed)
          (
            title: c.title,
            depth: c.depth,
            go: () => s.page = c.page,
            here: i == at,
          ),
      ];
    } else {
      final session = s.session!, l = session.leaf!;
      final now = session.headingAt(l.item, l.end);
      rows = [
        for (final h in session.book.headings)
          (
            title: h.title,
            depth: h.depth,
            go: () => session.goToPath(h.path),
            here: identical(h, now),
          ),
      ];
    }
    if (rows.isEmpty) {
      return const Empty(
        'No contents',
        'This book does not list its chapters.',
      );
    }
    final c = context.colors;
    // Built all at once, so that the open chapter can be brought into view.
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 40),
      child: Column(
        children: [
          for (final r in rows)
            Tap(
              key: r.here ? _here : null,
              onTap: () => _go(r.go),
              child: Container(
                padding: EdgeInsets.fromLTRB(20 + r.depth * 18, 13, 20, 13),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.hair, width: .5)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        r.title,
                        style: (r.here ? context.strong : context.label)
                            .copyWith(
                              color: r.depth > 0 && !r.here ? c.dim : c.ink,
                            ),
                      ),
                    ),
                    if (r.here)
                      Icon(CupertinoIcons.circle_fill, size: 8, color: c.ink),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _mark(BuildContext context, Mark m) {
    final s = widget.state, lib = App.of(context).library;
    final c = context.colors;
    return Row(
      children: [
        Expanded(
          child: Tap(
            onTap: () {
              Navigator.pop(context);
              s.goToMark(m);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 0, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 4,
                    height: 40,
                    margin: const EdgeInsets.only(right: 12, top: 2),
                    decoration: BoxDecoration(
                      color: m.isHighlight
                          ? highlights[m.color] ?? highlights['yellow']
                          : red,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (m.chapter.isNotEmpty || m.page != null)
                          Text(
                            m.chapter.isNotEmpty ? m.chapter : 'Page ${m.page}',
                            style: context.note,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (m.text.isNotEmpty)
                          Text(
                            m.text,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: context.small.copyWith(height: 1.35),
                          ),
                        if (m.note.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(m.note, style: context.small),
                          ),
                        Text(day(m.created), style: context.note),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconTap(
          CupertinoIcons.trash,
          label: 'Remove',
          size: 19,
          color: c.dim,
          onTap: () => lib.removeMark(s.book, m),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}

class SearchSheet extends StatefulWidget {
  const SearchSheet(this.state, this.text, {super.key});
  final ReaderScreenState state;
  final String text;
  @override
  State<SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<SearchSheet> {
  late final _text = TextEditingController(text: widget.text);
  final _found =
      <
        ({
          String place,
          String before,
          String match,
          String after,
          VoidCallback go,
        })
      >[];
  StreamSubscription<Object?>? _search;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.text.isNotEmpty) _start();
  }

  @override
  void dispose() {
    unawaited(_search?.cancel());
    widget.state.session?.stopSearch();
    _text.dispose();
    super.dispose();
  }

  void _start() {
    unawaited(_search?.cancel());
    setState(() {
      _found.clear();
      _busy = _text.text.trim().isNotEmpty;
    });
    if (!_busy) return;
    final s = widget.state;
    void done() {
      if (mounted) setState(() => _busy = false);
    }

    if (s.pictures case final p?) {
      _search = searchPictures(p, _text.text, () => mounted).listen(
        (f) => setState(
          () => _found.add((
            place: 'Page ${f.page + 1}',
            before: f.before,
            match: f.match,
            after: f.after,
            go: () => s.page = f.page,
          )),
        ),
        onDone: done,
      );
    } else {
      final session = s.session!;
      _search = session
          .search(_text.text)
          .listen(
            (f) => setState(
              () => _found.add((
                place: session.headingAt(f.item, f.spot)?.title ?? '',
                before: f.before,
                match: f.match,
                after: f.after,
                go: () => session.goTo(f.item, f.spot),
              )),
            ),
            onDone: done,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        const SheetBar('Search in Book'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SearchField(
            _text,
            'Search',
            autofocus: widget.text.isEmpty,
            onSubmitted: (_) => _start(),
            onClear: () {
              _text.clear();
              _start();
            },
          ),
        ),
        Expanded(
          child: _found.isEmpty && !_busy
              ? _text.text.trim().isEmpty
                    ? const SizedBox()
                    : const Empty('Nothing found', 'Check how it is spelled.')
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 40),
                  itemCount: _found.length + 1,
                  itemBuilder: (context, i) {
                    if (i == _found.length) {
                      return Padding(
                        padding: const EdgeInsets.all(20),
                        child: Center(
                          child: _busy
                              ? Spinner(color: c.dim)
                              : Text(
                                  _found.length >= 300
                                      ? 'The first 300 places'
                                      : plural(_found.length, 'place'),
                                  style: context.note,
                                ),
                        ),
                      );
                    }
                    final f = _found[i];
                    return Tap(
                      onTap: () {
                        Navigator.pop(context);
                        widget.state.jump(f.go);
                      },
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(20, 11, 20, 11),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: c.hair, width: .5),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (f.place.isNotEmpty)
                              Text(
                                f.place,
                                style: context.note,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(text: f.before),
                                  TextSpan(
                                    text: f.match,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  TextSpan(text: f.after),
                                ],
                              ),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: context.small.copyWith(height: 1.35),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// After the last page.
class EndOfBook extends StatelessWidget {
  const EndOfBook(this.book, {super.key});
  final Book book;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final list = book.series.isEmpty
        ? const <Book>[]
        : lib.inSeries(book.series);
    final at = list.indexWhere((b) => b.id == book.id);
    final next = at >= 0 && at + 1 < list.length ? list[at + 1] : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 28, 28, 28),
      child: Column(
        children: [
          Expanded(
            child: CoverView(
              lib.cover(book, large: true),
              title: book.title,
              author: book.author,
            ),
          ),
          const SizedBox(height: 22),
          Text(
            'The end of ${book.title}',
            textAlign: TextAlign.center,
            style: context.headline.copyWith(fontSize: 22),
          ),
          if (next != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Next in ${book.series}: ${next.title}',
                textAlign: TextAlign.center,
                style: context.small.copyWith(color: context.colors.dim),
              ),
            ),
          const SizedBox(height: 20),
          PillButton(
            'Mark as Finished',
            wide: true,
            onTap: () => Navigator.pop(context, 'finish'),
          ),
          const SizedBox(height: 10),
          PillButton(
            'Stay on This Page',
            quiet: true,
            wide: true,
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}

/// A picture from a book, to look at closely.
class Zoomable extends StatelessWidget {
  const Zoomable(this.bytes, this.ground, {super.key});
  final Uint8List bytes;
  final Color ground;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => Navigator.pop(context),
    child: ColoredBox(
      color: ground,
      child: InteractiveViewer(
        maxScale: 6,
        child: Center(child: Image.memory(bytes)),
      ),
    ),
  );
}
