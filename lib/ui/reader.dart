import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' hide Page;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../app.dart';
import '../core/models.dart' hide Chapter;
import '../core/text.dart';
import '../data/settings.dart';
import '../reader/blocks.dart';
import '../reader/dom.dart' show Cfi;
import '../reader/epub.dart';
import '../reader/layout.dart';
import '../reader/pager.dart';
import '../reader/pictures.dart';
import '../reader/scroller.dart';
import '../reader/session.dart';
import 'eink.dart';
import 'keys.dart';
import 'reader_fonts.dart';
import 'reader_sheets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Opens a book to read, at the place it was left or at [mark].
Future<void> openReader(BuildContext context, Book book, {Mark? mark}) =>
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => ReaderScreen(book, mark: mark),
        transitionDuration: App.of(context).settings.paper
            ? Duration.zero
            : const Duration(milliseconds: 320),
        reverseTransitionDuration: App.of(context).settings.paper
            ? Duration.zero
            : const Duration(milliseconds: 260),
        transitionsBuilder: (_, a, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: Tween(
              begin: .94,
              end: 1.0,
            ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );

const papers = {
  ReaderTheme.white: Paper(
    Color(0xffffffff),
    Color(0xff000000),
    Color(0xff8e8e93),
    Color(0xff3a5f8f),
    dark: false,
  ),
  ReaderTheme.sepia: Paper(
    Color(0xfff8f1e3),
    Color(0xff4f321c),
    Color(0xffa08d79),
    Color(0xff9a5b1f),
    dark: false,
  ),
  ReaderTheme.gray: Paper(
    Color(0xff4a4a4d),
    Color(0xffdedee0),
    Color(0xffa5a5a9),
    Color(0xffa9c4ee),
    dark: true,
  ),
  ReaderTheme.black: Paper(
    Color(0xff000000),
    Color(0xffb9b9bd),
    Color(0xff6e6e73),
    Color(0xff8fb0e4),
    dark: true,
  ),
};

/// Of highlights, by the names the servers use.
const highlights = {
  'yellow': Color(0xffffd84d),
  'green': Color(0xff9bdb7c),
  'blue': Color(0xff8cc4f7),
  'pink': Color(0xffff9fb8),
  'purple': Color(0xffc9a8f5),
};

class ReaderScreen extends StatefulWidget {
  const ReaderScreen(this.book, {super.key, this.mark});
  final Book book;
  final Mark? mark;
  @override
  State<ReaderScreen> createState() => ReaderScreenState();
}

class ReaderScreenState extends State<ReaderScreen>
    with WidgetsBindingObserver {
  late final Services app = App.of(context);
  Book get book => app.library.book(widget.book.id) ?? widget.book;

  ReadingSession? session;
  PictureBook? pictures;
  int page = 0;
  String? _problem;
  Size _size = Size.zero;
  EdgeInsets _safe = EdgeInsets.zero;
  bool _placed = false;

  bool _chrome = false;
  final _pager = GlobalKey<PagerState>();
  final _scroller = GlobalKey<ScrollerState>();
  final _pictures = GlobalKey<PicturesState>();

  /// Where a jump began, to get back there.
  ({String? cfi, int page, int number})? _back;

  @override
  void initState() {
    super.initState();
    Keys.away++;
    WidgetsBinding.instance.addObserver(this);
    app.settings.addListener(_changed);
    app.library.addListener(_changed);
    unawaited(_open());
    unawaited(WakelockPlus.enable().catchError((Object _) {}));
  }

  @override
  void dispose() {
    Keys.away--;
    WidgetsBinding.instance.removeObserver(this);
    app.settings.removeListener(_changed);
    app.library.removeListener(_changed);
    _saving?.cancel();
    _save();
    session?.dispose();
    unawaited(pictures?.dispose());
    unawaited(WakelockPlus.disable().catchError((Object _) {}));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    if (_dimmed) {
      unawaited(
        ScreenBrightness.instance.resetApplicationScreenBrightness().catchError(
          (Object _) {},
        ),
      );
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _save();
    }
  }

  bool _laying = false;
  void _changed() {
    if (mounted && !_laying) setState(() {});
  }

  Future<void> _open() async {
    try {
      // Which of two devices was here last decides, once the server answered.
      final place = app.library.newestPlace(book);
      final name = await app.library.textFile(book);
      final bytes = name == null ? null : await app.files.read(name);
      if (bytes == null) {
        throw FormatException(
          app.downloads.problem('text:${book.id}') ??
              'The book could not be fetched.',
        );
      }
      final at = await place;
      if (!mounted) return;
      if (book.format == 'pdf' || book.format == 'cbz') {
        final p = await PictureBook.open(bytes, book.format!);
        if (!mounted) return unawaited(p.dispose());
        pictures = p;
        page =
            (widget.mark?.page ??
                    at?.page ??
                    ((at?.read ?? 0) * p.count).round())
                .clamp(1, p.count) -
            1;
        _placed = true;
      } else {
        final epub = await compute(Epub.open, bytes);
        if (!mounted) return;
        final s = ReadingSession(epub)..addListener(_changed);
        await s.loadFonts();
        await ReaderFont.of(app.settings.font).load();
        if (!mounted) return s.dispose();
        _wanted = (
          widget.mark?.cfi ?? at?.cfi,
          widget.mark?.fraction,
          at?.read,
        );
        session = s;
      }
      setState(() {});
      unawaited(app.library.refreshMarks(book));
    } on EpubException catch (e) {
      _fail(e.message);
    } on FormatException catch (e) {
      _fail(e.message);
    } catch (e) {
      debugPrint('Reader: $e');
      _fail('This book cannot be opened. The file may be damaged.');
    }
  }

  void _fail(String text) {
    if (mounted) setState(() => _problem = text);
  }

  (String?, double?, double?) _wanted = (null, null, null);

  /// Goes where the book was left, once the size of a page is known.
  void _place() {
    if (_placed) return;
    _placed = true;
    final s = session!;
    final (cfi, marked, read) = _wanted;
    if (cfi != null && s.goToCfi(cfi)) return;
    final f = marked ?? read ?? 0;
    f > 0 ? s.goToFraction(f) : s.goTo(0, const Spot(0, 0));
  }

  // Where the reader is

  double get fraction =>
      pictures != null ? (page + 1) / pictures!.count : session?.fraction ?? 0;
  int get number => pictures != null ? page + 1 : session?.pageNumber ?? 0;
  int get count => pictures?.count ?? session?.pageCount ?? 0;

  Timer? _saving;
  final _turns = ValueNotifier<int>(0);
  void _turned() {
    _turns.value++;
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 1200), _save);
    setState(() {});
  }

  bool _moved = false;
  void _save() {
    _saving?.cancel();
    if (!_moved || !_placed) return;
    _moved = false;
    final old = app.library.place(book.id);
    final next = pictures != null
        ? Place(
            seconds: old?.seconds ?? 0,
            heard: old?.heard ?? 0,
            read: fraction,
            page: page + 1,
            updated: DateTime.now(),
          )
        : Place(
            seconds: old?.seconds ?? 0,
            heard: old?.heard ?? 0,
            read: fraction,
            cfi: session!.cfi,
            updated: DateTime.now(),
          );
    unawaited(app.library.savePlace(book, next));
  }

  // Going places

  void onPage(int p) {
    _moved = true;
    page = p;
    _turned();
  }

  void _onTurned() {
    _moved = true;
    _turned();
  }

  void jump(void Function() go) {
    final from = number;
    final cfi = session?.leaf == null ? null : session!.cfi;
    final old = page;
    go();
    if (number != from) _back = (cfi: cfi, page: old, number: from);
    _onTurned();
  }

  void goToMark(Mark m) => jump(() {
    if (pictures != null) {
      page = ((m.page ?? 1) - 1).clamp(0, pictures!.count - 1);
    } else if (m.cfi == null || !session!.goToCfi(m.cfi!)) {
      session!.goToFraction(m.fraction);
    }
  });

  void _goBack() {
    final b = _back;
    if (b == null) return;
    setState(() {
      _back = null;
      if (pictures != null) {
        page = b.page;
      } else {
        session!.goToCfi(b.cfi!);
      }
    });
    _onTurned();
  }

  void _toFraction(double f) => pictures != null
      ? page = (f * (pictures!.count - 1)).round()
      : session!.goToFraction(f);

  void _link(String link) {
    if (link.startsWith('book:')) {
      jump(() => session!.goToPath(link.substring(5)));
    } else if (Uri.tryParse(link) case final uri?
        when const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
      unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
    }
  }

  void _toggle() {
    setState(() => _chrome = !_chrome);
    unawaited(
      _chrome
          ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
          : SystemChrome.setEnabledSystemUIMode(
              SystemUiMode.manual,
              overlays: const [],
            ),
    );
  }

  Future<void> _end() async {
    final i = await showSheet<String>(
      context,
      (_) => EndOfBook(book),
      height: .6,
    );
    if (!mounted || i == null) return;
    await app.library.setFinished(book, true);
    if (mounted) Navigator.pop(context);
  }

  // Marks

  List<Mark>? _marksSeen;
  final _shades = <int, List<(Mark, Shade)>>{};
  List<(Mark, Shade)> _marksIn(int item) {
    final marks = app.library.marks(book.id);
    if (!identical(marks, _marksSeen)) {
      _marksSeen = marks;
      _shades.clear();
    }
    return _shades.putIfAbsent(item, () {
      final out = <(Mark, Shade)>[];
      for (final m in marks) {
        if (!m.isHighlight || m.cfi == null) continue;
        final cfi = Cfi.parse(m.cfi!);
        if (cfi == null || cfi.item != item) continue;
        final r = session!.chapter(item).range(cfi);
        if (r == null) continue;
        out.add((
          m,
          Shade(
            r.$1,
            r.$2,
            (highlights[m.color] ?? highlights['yellow']!).withValues(
              alpha: paper.dark ? .38 : .55,
            ),
          ),
        ));
      }
      return out;
    });
  }

  List<Shade> shades(int item) => [for (final (_, s) in _marksIn(item)) s];

  /// The bookmark on the page that is open.
  Mark? get bookmark {
    final leaf = session?.leaf;
    for (final m in app.library.marks(book.id)) {
      if (m.isHighlight || m.isAudio) continue;
      if (pictures != null) {
        if (m.page == page + 1) return m;
      } else if (leaf != null && m.cfi != null) {
        final cfi = Cfi.parse(m.cfi!);
        if (cfi == null || cfi.item != leaf.item) continue;
        final s = leaf.set.chapter.find(cfi);
        if (s != null && leaf.start <= s && s < leaf.end) return m;
      }
    }
    return null;
  }

  String get chapterTitle {
    if (pictures case final p?) {
      return p.contents.where((c) => c.page <= page).lastOrNull?.title ?? '';
    }
    final l = session?.leaf;
    return l == null ? '' : session!.headingAt(l.item, l.end)?.title ?? '';
  }

  void _toggleBookmark() {
    unawaited(HapticFeedback.lightImpact());
    final has = bookmark;
    if (has != null) {
      unawaited(app.library.removeMark(book, has));
      return;
    }
    final leaf = session?.leaf;
    unawaited(
      app.library.addMark(
        book,
        Mark(
          id: newId(),
          book: book.id,
          cfi: leaf == null ? null : session!.cfi,
          page: pictures == null ? null : page + 1,
          text: leaf == null
              ? ''
              : _short(leaf.set.chapter.textBetween(leaf.start, leaf.end)),
          chapter: chapterTitle,
          fraction: fraction,
          created: DateTime.now(),
        ),
      ),
    );
  }

  static String _short(String s) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length <= 120 ? t : '${t.substring(0, 120)}…';
  }

  // Selected text

  ({Rect at, String text, Mark? mark, Leaf leaf, Spot a, Spot b})? _menu;

  void _onSelected(Leaf leaf, Spot a, Spot b, Rect at) => setState(
    () => _menu = (
      at: at,
      text: leaf.set.chapter.textBetween(a, b),
      mark: null,
      leaf: leaf,
      a: a,
      b: b,
    ),
  );

  bool _onShade(Leaf leaf, Spot at, Rect box) {
    final hit = _marksIn(leaf.item)
        .where((m) => m.$2.start <= at && at <= m.$2.end)
        .firstOrNull;
    if (hit == null) return false;
    setState(
      () => _menu = (
        at: box,
        text: hit.$1.text.isEmpty
            ? leaf.set.chapter.textBetween(hit.$2.start, hit.$2.end)
            : hit.$1.text,
        mark: hit.$1,
        leaf: leaf,
        a: hit.$2.start,
        b: hit.$2.end,
      ),
    );
    return true;
  }

  void _closeMenu() {
    _pager.currentState?.clearSelection();
    _scroller.currentState?.clearSelection();
    if (_menu != null) setState(() => _menu = null);
  }

  Mark _highlight(String color) {
    final m = _menu!, chapter = m.leaf.set.chapter;
    return Mark(
      id: newId(),
      book: book.id,
      cfi: chapter.cfi(m.a, m.b),
      text: m.text,
      color: color,
      chapter: session!.headingAt(m.leaf.item, m.a)?.title ?? '',
      fraction: session!.book.fraction(m.leaf.item, chapter.fraction(m.a)),
      created: DateTime.now(),
    );
  }

  void _color(String color) {
    final old = _menu!.mark;
    old != null
        ? unawaited(app.library.changeMark(book, old.copyWith(color: color)))
        : unawaited(app.library.addMark(book, _highlight(color)));
    _closeMenu();
  }

  Future<void> _note() async {
    final old = _menu!.mark, fresh = old ?? _highlight('yellow');
    _closeMenu();
    final text = await ask(
      context,
      'Note',
      text: old?.note ?? '',
      hint: 'Add a note',
      lines: 6,
    );
    if (text == null || old == null && text.isEmpty) return;
    await (old == null
        ? app.library.addMark(book, fresh.copyWith(note: text))
        : app.library.changeMark(book, old.copyWith(note: text)));
  }

  // Looks

  Paper get paper => _paperFor(context.colors.dark);

  Paper _paperFor(bool dark) {
    final s = app.settings;
    if (s.paper) return papers[ReaderTheme.white]!;
    return papers[s.pageIn(dark: dark)]!;
  }

  /// The colour of the pages as things are now, be it day or night.
  ReaderTheme get pageColour => app.settings.pageIn(dark: context.colors.dark);
  set pageColour(ReaderTheme v) =>
      app.settings.choosePage(v, dark: context.colors.dark);

  /// The colours of what lies over the page. [context] is one of the app's own.
  CupertinoThemeData themeFor(BuildContext context) => themeOf(
    _paperFor(context.colors.dark).dark ? Brightness.dark : Brightness.light,
    eink: app.settings.paper,
  );

  PageTurn get turn =>
      app.settings.paper && app.settings.turn != PageTurn.scroll
      ? PageTurn.none
      : app.settings.turn;

  bool _dimmed = false;
  void dim(double v) {
    _dimmed = true;
    unawaited(
      ScreenBrightness.instance
          .setApplicationScreenBrightness(v)
          .catchError((Object _) {}),
    );
  }

  Margins _setUp(Size size) {
    final s = app.settings;
    final columns =
        turn != PageTurn.scroll &&
            size.width >= 900 &&
            size.width > size.height * 1.1
        ? 2
        : 1;
    final pageWidth = size.width / columns;
    final gutter = columns == 2 ? math.max(56.0, s.margin * 2.4) : 0.0;
    final least = columns == 2 ? s.margin + 20 : s.margin;
    // Lines longer than this are hard to follow back.
    final most = 660.0 + s.textSize * 4;
    final side = math.max(least, pageWidth - gutter / 2 - most);
    final margins = Margins(
      side: columns == 2 ? side : math.max(s.margin, (pageWidth - most) / 2),
      // Clear of the bars, so that nothing hides when they come up.
      top: _safe.top + 54,
      bottom: _safe.bottom + 58,
      gutter: gutter,
    );
    final width = columns == 2
        ? pageWidth - margins.side - gutter / 2
        : pageWidth - margins.side * 2;
    final p = paper;
    _laying = true;
    session!.apply(
      PageStyle(
        width: math.max(120, width),
        height: math.max(160, size.height - margins.top - margins.bottom),
        family: s.font,
        size: s.textSize,
        lineHeight: s.lineHeight,
        justify: s.justify,
        bold: s.bold,
        ink: p.ink,
        faint: p.faint,
        accent: p.accent,
        bookFonts: session!.fonts,
      ),
      columns,
    );
    _place();
    _laying = false;
    return margins;
  }

  @override
  Widget build(BuildContext context) {
    final p = paper;
    final media = MediaQuery.of(context);
    if (media.size != _size) {
      _size = media.size;
      _safe = EdgeInsets.zero;
    }
    // Hiding the status bar must not move the text.
    _safe = EdgeInsets.fromLTRB(
      0,
      math.max(_safe.top, media.viewPadding.top),
      0,
      math.max(_safe.bottom, media.viewPadding.bottom * .6),
    );
    final Widget body;
    if (_problem != null) {
      body = _Notice(p, _problem!);
    } else if (session == null && pictures == null) {
      body = _Opening(book, p);
    } else if (pictures != null) {
      body = Pictures(
        key: _pictures,
        book: pictures!,
        page: page,
        turn: turn,
        ground: pictures!.paper ?? p.ground,
        dark: p.dark,
        onPage: onPage,
        onMiddle: _toggle,
        onEnd: _end,
        bothForward: app.settings.bothForward,
      );
    } else {
      body = LayoutBuilder(
        builder: (context, box) {
          final margins = _setUp(box.biggest);
          return turn == PageTurn.scroll
              ? NotificationListener<ScrollStartNotification>(
                  onNotification: (_) {
                    if (_menu != null) _closeMenu();
                    return false;
                  },
                  child: Scroller(
                    key: _scroller,
                    session: session!,
                    paper: p,
                    margins: margins,
                    shades: shades,
                    onMiddle: _middle,
                    onLink: _link,
                    onSelected: _onSelected,
                    onCleared: _closeMenu,
                    onShade: _onShade,
                    onPicture: _enlarge,
                    onTurned: _onTurned,
                  ),
                )
              : Pager(
                  key: _pager,
                  session: session!,
                  turn: turn,
                  paper: p,
                  margins: margins,
                  shades: shades,
                  onMiddle: _middle,
                  onLink: _link,
                  onEnd: _end,
                  onSelected: _onSelected,
                  onCleared: _closeMenu,
                  onShade: _onShade,
                  onPicture: _enlarge,
                  onTurned: _onTurned,
                  bothForward: app.settings.bothForward,
                  numbers: !_chrome,
                );
        },
      );
    }
    final open = session != null || pictures != null;
    return CupertinoTheme(
      data: themeFor(context),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: p.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                _menu != null ? _closeMenu() : Navigator.of(context).maybePop(),
          },
          child: ColoredBox(
            color: pictures?.paper ?? p.ground,
            child: Stack(
              children: [
                Positioned.fill(child: body),
                if (_menu case final m?) ...[
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: m.mark == null
                          ? HitTestBehavior.translucent
                          : HitTestBehavior.opaque,
                      onTap: m.mark == null ? null : _closeMenu,
                    ),
                  ),
                  SelectionMenu(
                    at: m.at,
                    mark: m.mark,
                    onColor: _color,
                    onNote: _note,
                    onCopy: () {
                      unawaited(Clipboard.setData(ClipboardData(text: m.text)));
                      _closeMenu();
                      say(context, 'Copied');
                    },
                    onSearch: () {
                      _closeMenu();
                      unawaited(_search(m.text));
                    },
                    onShare: () {
                      final box = context.findRenderObject()! as RenderBox;
                      _closeMenu();
                      unawaited(
                        SharePlus.instance.share(
                          ShareParams(
                            text:
                                '“${m.text}”\n\n${book.title}'
                                '${book.author.isEmpty ? '' : ', ${book.author}'}',
                            sharePositionOrigin:
                                box.globalToLocal(Offset.zero) & box.size,
                          ),
                        ),
                      );
                    },
                    onRemove: m.mark == null
                        ? null
                        : () {
                            unawaited(app.library.removeMark(book, m.mark!));
                            _closeMenu();
                          },
                  ),
                ],
                if (app.settings.paper)
                  Flash(turns: _turns, every: () => app.settings.flash),
                _Chrome(
                  shown: _chrome || !open,
                  state: this,
                  paper: p,
                  open: open,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _middle() => _menu != null ? _closeMenu() : _toggle();

  void _enlarge(String path) {
    final bytes = session!.book.bytes(path);
    if (bytes == null) return;
    unawaited(
      Navigator.of(context).push(
        PageRouteBuilder<void>(
          opaque: false,
          pageBuilder: (context, _, _) => Zoomable(bytes, paper.ground),
          transitionDuration: app.settings.paper
              ? Duration.zero
              : const Duration(milliseconds: 250),
          transitionsBuilder: (_, a, _, child) =>
              FadeTransition(opacity: a, child: child),
        ),
      ),
    );
  }

  Future<void> _search([String text = '']) =>
      showSheet<void>(context, (_) => SearchSheet(this, text));
}

class _Notice extends StatelessWidget {
  const _Notice(this.paper, this.text);
  final Paper paper;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(40),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: context.body.copyWith(color: paper.ink, height: 1.4),
      ),
    ),
  );
}

class _Opening extends StatelessWidget {
  const _Opening(this.book, this.paper);
  final Book book;
  final Paper paper;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 150,
            height: 225,
            child: CoverView(
              app.library.cover(book),
              title: book.title,
              author: book.author,
            ),
          ),
          const SizedBox(height: 28),
          ListenableBuilder(
            listenable: app.downloads,
            builder: (_, _) {
              final p = app.downloads.progress('text:${book.id}');
              return p == null || p <= 0
                  ? Spinner(color: paper.faint)
                  : Ring(p, color: paper.ink);
            },
          ),
        ],
      ),
    );
  }
}

/// The bars that a tap on the page brings up.
class _Chrome extends StatelessWidget {
  const _Chrome({
    required this.shown,
    required this.state,
    required this.paper,
    required this.open,
  });
  final bool shown;
  final ReaderScreenState state;
  final Paper paper;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final still = state.app.settings.paper;
    final safe = state._safe;
    final time = still ? Duration.zero : const Duration(milliseconds: 220);
    Widget bar({required bool top, required Widget child}) => AnimatedAlign(
      alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
      duration: time,
      child: IgnorePointer(
        ignoring: !shown,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: time,
          child: Frosted(
            color: paper.ground.withValues(alpha: .88),
            child: child,
          ),
        ),
      ),
    );
    final marked = open && state.bookmark != null;
    return Positioned.fill(
      child: Stack(
        children: [
          bar(
            top: true,
            child: Padding(
              padding: EdgeInsets.only(top: safe.top, left: 4, right: 4),
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    IconTap(
                      CupertinoIcons.chevron_back,
                      label: 'Close the book',
                      color: paper.ink,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    if (open)
                      IconTap(
                        CupertinoIcons.list_bullet,
                        label: 'Contents, bookmarks and highlights',
                        color: paper.ink,
                        onTap: () => showSheet<void>(
                          context,
                          (_) => ContentsSheet(state),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        state.book.title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.small.copyWith(
                          color: paper.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (open) ...[
                      Tap(
                        label: 'Text and pages',
                        minSize: 44,
                        onTap: () => showSheet<void>(
                          context,
                          (_) => TextSheet(state),
                          height: state.pictures == null ? .72 : .4,
                          theme: state.themeFor,
                        ),
                        child: Text(
                          'AA',
                          style: context.body.copyWith(
                            fontSize: 19,
                            color: paper.ink,
                          ),
                        ),
                      ),
                      if (state.pictures?.hasText ?? true)
                        IconTap(
                          CupertinoIcons.search,
                          label: 'Search in this book',
                          color: paper.ink,
                          size: 22,
                          onTap: state._search,
                        ),
                      IconTap(
                        marked
                            ? CupertinoIcons.bookmark_fill
                            : CupertinoIcons.bookmark,
                        label: marked ? 'Remove the bookmark' : 'Bookmark',
                        color: marked ? red : paper.ink,
                        size: 22,
                        onTap: state._toggleBookmark,
                      ),
                    ] else
                      const SizedBox(width: 44),
                  ],
                ),
              ),
            ),
          ),
          if (open)
            bar(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 4, 20, safe.bottom + 6),
                child: _Scrubber(state, paper),
              ),
            ),
        ],
      ),
    );
  }
}

class _Scrubber extends StatefulWidget {
  const _Scrubber(this.state, this.paper);
  final ReaderScreenState state;
  final Paper paper;
  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  double? _held;

  @override
  Widget build(BuildContext context) {
    final s = widget.state, p = widget.paper;
    final note = context.note.copyWith(color: p.faint);
    final count = s.count;
    final shown = _held == null ? s.number : (_held! * (count - 1)).round() + 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Bar(
          value: _held ?? (count < 2 ? 0 : (s.number - 1) / (count - 1)),
          ink: p.ink,
          label: 'Page $shown of $count',
          onChanged: (v) => setState(() => _held = v),
          onEnd: (v) {
            s.jump(() => s._toFraction(v));
            setState(() => _held = null);
          },
        ),
        SizedBox(
          height: 26,
          child: NavigationToolbar(
            leading: s._back == null
                ? null
                : Tap(
                    onTap: s._goBack,
                    minSize: 26,
                    child: Text(
                      '‹ Back to p. ${s._back!.number}',
                      style: note.copyWith(color: p.ink),
                    ),
                  ),
            middle: Text(
              '$shown of $count',
              style: note.copyWith(fontWeight: FontWeight.w600, color: p.ink),
            ),
          ),
        ),
      ],
    );
  }
}
