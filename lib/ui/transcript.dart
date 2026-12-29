import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../core/text.dart';
import '../player/player.dart';
import '../podcasts/lines.dart';
import 'awake.dart';
import 'paint.dart';
import 'theme.dart';
import 'widgets.dart';

/// What is said. The line that is spoken now is at the top, its words light up
/// as they are said, and the page glides on with it.
class TranscriptView extends StatefulWidget {
  const TranscriptView(this.player, this.c, {super.key});
  final Player player;
  final PlayerColors c;
  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends State<TranscriptView> {
  /// Above the line at the top, where the ones before fade out.
  static const _lead = 22.0;

  late final List<SpokenLine> _lines = linesOf(widget.player.cues);
  final _scroll = ScrollController(
    initialScrollOffset: -_lead,
    keepScrollOffset: false,
  );
  final _keys = <int, GlobalKey>{};
  final _text = TextEditingController();

  /// The line that is spoken, or was last, and how much of it has been said.
  late int _now = _lineAt(_at);
  late final _said = ValueNotifier(_saidOf(_now));

  /// The list is laid out from this line, up and down. So any line can be at
  /// the top at once, however long the ones before it are.
  late int _middle = math.max(_now, 0);

  /// Someone has scrolled, and the page does not follow.
  bool _held = false;

  /// They went further than a line or so, and may want to get back.
  bool _away = false;
  Timer? _rest;

  /// Fingers on the page, which does not move beneath them.
  int _fingers = 0;

  /// Whether it is this page that scrolls, and for the how manieth time.
  bool _gliding = false;
  int _glides = 0;

  /// Who stands at the right, once two or more are talking: whoever says the
  /// most, which is the host as a rule. Null when nobody is told apart.
  late final String? _right = () {
    final said = <String, int>{};
    for (final c in _lines) {
      if (c.speaker.isEmpty) continue;
      said.update(
        c.speaker,
        (n) => n + c.text.length,
        ifAbsent: () => c.text.length,
      );
    }
    return said.length < 2
        ? null
        : said.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }();

  @override
  void initState() {
    super.initState();
    widget.player
      ..position.addListener(_follow)
      ..addListener(_stayOn);
    _stayOn();
  }

  @override
  void dispose() {
    widget.player
      ..position.removeListener(_follow)
      ..removeListener(_stayOn);
    Awake.keep(this, on: false);
    _rest?.cancel();
    _scroll.dispose();
    _text.dispose();
    _said.dispose();
    super.dispose();
  }

  /// Nobody touches the screen while they read along.
  void _stayOn() => Awake.keep(this, on: widget.player.playing);

  double get _at => widget.player.position.value + .2;
  int _lineAt(double at) => _lines.lastIndexWhere((c) => c.from <= at);

  /// All of the line on e-ink, which would flash with every word.
  int _saidOf(int i) => i < 0
      ? 0
      : widget.c.eink
      ? _lines[i].text.length
      : _lines[i].saidBy(_at);

  void _follow() {
    final i = _lineAt(_at);
    _said.value = _saidOf(i);
    if (i == _now) return;
    setState(() => _now = i);
    if (!_held) {
      if (_fingers == 0) _go();
    } else if (_away && _isNear) {
      // The talk has come to where someone read ahead.
      _resume();
    }
  }

  /// How far down the page a line begins. Null while it is too far away to be
  /// laid out.
  double? _topOf(int i) {
    final box = _keys[i]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
  }

  bool get _isNear {
    final i = math.max(_now, 0), top = _topOf(i);
    if (top == null || !_scroll.hasClients) return false;
    final p = _scroll.position;
    return widget.c.eink
        ? _isSeen(i, top)
        : (top - _lead - p.pixels).abs() < 90;
  }

  bool _isSeen(int i, double top) {
    final p = _scroll.position, box = _keys[i]!.currentContext!.size!;
    return top >= p.pixels - 1 &&
        top + box.height <= p.pixels + p.viewportDimension + 1;
  }

  /// Brings the line that is spoken to the top.
  void _go() {
    if (!_scroll.hasClients) return;
    final i = math.max(_now, 0), top = _topOf(i);
    // E-ink flashes with every move, so its page is turned only at the end.
    if (widget.c.eink && top != null && _isSeen(i, top)) return;
    final glide = ++_glides;
    _gliding = true;
    if (top != null && !widget.c.eink) {
      unawaited(
        _scroll
            .animateTo(
              top - _lead,
              duration: const Duration(milliseconds: 520),
              curve: Curves.easeInOutCubic,
            )
            .whenComplete(() {
              if (glide == _glides) _gliding = false;
            }),
      );
      return;
    }
    if (top == null) setState(() => _begin(i));
    _scroll.jumpTo(top == null ? -_lead : top - _lead);
    _gliding = false;
  }

  /// Lays the list out anew, from this line.
  void _begin(int i) {
    _middle = i;
    _keys.clear();
  }

  void _resume() {
    _rest?.cancel();
    _held = false;
    if (_away) setState(() => _away = false);
    _go();
  }

  bool _scrolled(ScrollNotification n) {
    if (_gliding || n.depth > 0) return false;
    if (n is ScrollUpdateNotification) {
      _held = true;
      _rest?.cancel();
    } else if (n is ScrollEndNotification && _held) {
      _rest?.cancel();
      _rest = Timer(const Duration(milliseconds: 200), _rested);
    }
    return false;
  }

  /// A nudge springs back. Someone who went further is left alone.
  void _rested() {
    final near = _isNear;
    if (_away == near) setState(() => _away = !near);
    if (near) _rest = Timer(const Duration(milliseconds: 1300), _resume);
  }

  void _lift() {
    _fingers = math.max(0, _fingers - 1);
    if (_fingers == 0 && !_held && !_isNear) _go();
  }

  void _search() => setState(() {
    if (_text.text.trim().isNotEmpty) return _keys.clear();
    // Back from what was found, it follows again.
    _rest?.cancel();
    _held = _away = false;
    _begin(math.max(_now, 0));
  });

  @override
  Widget build(BuildContext context) {
    final c = widget.c, q = _text.text.trim();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
          child: SearchField(
            _text,
            'Search',
            ink: c.ink,
            ground: c.faint,
            onChanged: (_) => _search(),
            onClear: () {
              _text.clear();
              _search();
            },
          ),
        ),
        Expanded(child: q.isEmpty ? _talk(context) : _found(context, q)),
      ],
    );
  }

  Widget _found(BuildContext context, String q) {
    final found = [
      for (final (i, line) in _lines.indexed)
        if (matches(q, line.text)) i,
    ];
    return ListView.builder(
      primary: false,
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 60),
      itemCount: found.length,
      itemBuilder: (context, n) {
        final line = _lines[found[n]];
        return Tap(
          onTap: () => widget.player.seek(line.from),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  clock(line.from),
                  style: context.note.copyWith(color: widget.c.dim),
                ),
                Text(
                  line.text,
                  style: context.body.copyWith(
                    fontSize: 16,
                    height: 1.45,
                    color: widget.c.ink,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _talk(BuildContext context) {
    const middle = ValueKey('middle');
    final list = CustomScrollView(
      controller: _scroll,
      center: middle,
      // Far enough to glide there when someone skips ahead.
      scrollCacheExtent: const ScrollCacheExtent.pixels(900),
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: _lead)),
        SliverList.builder(
          itemCount: _middle,
          itemBuilder: (context, n) => _line(context, _middle - 1 - n),
        ),
        SliverList.builder(
          key: middle,
          itemCount: _lines.length - _middle,
          itemBuilder: (context, n) => _line(context, _middle + n),
        ),
        // The last line gets to the top as well.
        SliverLayoutBuilder(
          builder: (context, box) => SliverToBoxAdapter(
            child: SizedBox(
              height: math.max(60, box.viewportMainAxisExtent - _lead - 30),
            ),
          ),
        ),
      ],
    );
    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            onPointerDown: (_) => _fingers++,
            onPointerUp: (_) => _lift(),
            onPointerCancel: (_) => _lift(),
            child: NotificationListener<ScrollNotification>(
              onNotification: _scrolled,
              child: widget.c.eink ? list : _faded(list),
            ),
          ),
        ),
        if (_away)
          Positioned(
            left: 0,
            right: 0,
            bottom: 16 + MediaQuery.paddingOf(context).bottom,
            child: Center(child: PillButton('Back to Now', onTap: _resume)),
          ),
      ],
    );
  }

  /// Lines go out of sight little by little at both ends.
  static Widget _faded(Widget list) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (r) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [
        Color(0x00000000),
        Color(0xff000000),
        Color(0xff000000),
        Color(0x00000000),
      ],
      stops: [0, _lead / r.height, 1 - 60 / r.height, 1],
    ).createShader(r),
    child: list,
  );

  Widget _line(BuildContext context, int i) {
    final c = widget.c, line = _lines[i];
    final now = i == _now, talk = _right != null;
    final first = i == 0 || _lines[i - 1].speaker != line.speaker;
    final last =
        i == _lines.length - 1 || _lines[i + 1].speaker != line.speaker;
    final words = _Words(
      line.text,
      context.body.copyWith(
        fontSize: 19,
        height: 1.32,
        fontWeight: FontWeight.w500,
        color: c.eink ? c.ink : c.ink.withValues(alpha: .55),
      ),
      ink: c.ink,
      said: now ? _said : null,
      snug: talk,
    );
    final name = context.note.copyWith(
      color: c.dim,
      fontWeight: FontWeight.w600,
    );
    return Tap(
      key: _keys[i] ??= GlobalKey(),
      onTap: () {
        _held = false;
        if (_away) setState(() => _away = false);
        unawaited(widget.player.seek(line.from));
        if (i == _now) _go();
      },
      child: talk
          ? _bubble(line, words, name, now: now, first: first, last: last)
          : Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: now && c.eink
                  ? BoxDecoration(
                      border: Border.all(color: c.ink),
                      borderRadius: BorderRadius.circular(8),
                    )
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (first && line.speaker.isNotEmpty)
                    Text(line.speaker, style: name),
                  words,
                ],
              ),
            ),
    );
  }

  /// As in Messages: one at the right and the others at the left, each only as
  /// wide as their words, and never all the way across.
  Widget _bubble(
    SpokenLine line,
    Widget words,
    TextStyle name, {
    required bool now,
    required bool first,
    required bool last,
  }) {
    final c = widget.c, right = line.speaker == _right;
    const round = Radius.circular(18), tight = Radius.circular(6);
    return LayoutBuilder(
      builder: (context, box) => Container(
        width: box.maxWidth,
        padding: EdgeInsets.fromLTRB(16, first ? 10 : 1.5, 16, 1.5),
        child: Column(
          crossAxisAlignment: right
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            if (first && line.speaker.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 0, 13, 3),
                child: Text(line.speaker, style: name),
              ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.min(560, box.maxWidth * .78),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.eink
                      ? null
                      : c.ink.withValues(
                          alpha: (right ? .15 : .07) + (now ? .11 : 0),
                        ),
                  border: c.eink
                      ? Border.all(color: c.ink, width: now ? 2.5 : 1)
                      : null,
                  // The corner by the speaker, where they have finished.
                  borderRadius: BorderRadius.only(
                    topLeft: round,
                    topRight: round,
                    bottomLeft: last && !right ? tight : round,
                    bottomRight: last && right ? tight : round,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(13, 7, 13, 8),
                  child: words,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Words that turn bold without moving. Bold letters are wider, so each line
/// ends where it did and is drawn together until it is as long as before.
class _Words extends StatefulWidget {
  const _Words(
    this.text,
    this.style, {
    required this.ink,
    required this.said,
    required this.snug,
  });
  final String text;
  final TextStyle style;

  /// Of the words that have been said. The others keep their colour.
  final Color ink;

  /// How many letters have been said, for the line that is spoken now.
  final ValueListenable<int>? said;

  /// No wider than the longest line.
  final bool snug;

  @override
  State<_Words> createState() => _WordsState();
}

typedef _Rows = ({
  List<({int at, String text, double spacing})> rows,
  double width,
});

class _WordsState extends State<_Words> {
  /// Measured once, not with every word.
  _Rows? _rows;
  Object? _for;

  @override
  Widget build(BuildContext context) {
    final w = widget, scaler = MediaQuery.textScalerOf(context);
    final basis = w.snug ? TextWidthBasis.longestLine : TextWidthBasis.parent;
    return LayoutBuilder(
      builder: (context, box) {
        final said = w.said;
        if (said == null) {
          return Text(w.text, style: w.style, textWidthBasis: basis);
        }
        final strong = w.style.copyWith(
          fontWeight: FontWeight.w700,
          color: w.ink,
        );
        final what = (w.text, w.style, box.maxWidth, basis, scaler);
        if (_for != what) {
          _for = what;
          _rows = _measure(strong, box.maxWidth, basis, scaler);
        }
        final (:rows, :width) = _rows!;
        return SizedBox(
          width: width,
          child: ValueListenableBuilder(
            valueListenable: said,
            builder: (context, said, _) => Text.rich(
              TextSpan(
                children: [
                  for (final (i, row) in rows.indexed)
                    ..._parts(
                      row.text,
                      (said - row.at).clamp(0, row.text.length),
                      strong.copyWith(letterSpacing: row.spacing),
                      end: i == rows.length - 1 ? '' : '\n',
                    ),
                ],
              ),
              style: strong,
            ),
          ),
        );
      },
    );
  }

  /// What has been said of a row, and what has not.
  Iterable<TextSpan> _parts(
    String row,
    int said,
    TextStyle style, {
    required String end,
  }) => [
    if (said > 0) TextSpan(text: row.substring(0, said), style: style),
    TextSpan(
      text: '${row.substring(said)}$end',
      style: style.copyWith(color: widget.style.color),
    ),
  ];

  /// Where the rows end in the usual letters, how far the bold ones have to
  /// move together for that, and how wide it all is.
  _Rows _measure(
    TextStyle strong,
    double room,
    TextWidthBasis basis,
    TextScaler scaler,
  ) {
    final text = widget.text, style = widget.style;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textWidthBasis: basis,
      textScaler: scaler,
    );
    double wide(String s, TextStyle style) {
      painter
        ..text = TextSpan(text: s, style: style)
        ..layout();
      return painter.width;
    }

    painter
      ..text = TextSpan(text: text, style: style)
      ..layout(maxWidth: room);
    final width = painter.width;
    final rows = <(int, String)>[];
    for (var at = 0; at < text.length;) {
      final end = painter.getLineBoundary(TextPosition(offset: at)).end;
      if (end <= at) break;
      rows.add((at, text.substring(at, end).trimRight()));
      at = end;
      while (at < text.length && text[at].trim().isEmpty) {
        at++;
      }
    }
    final out = [
      for (final (at, row) in rows)
        (
          at: at,
          text: row,
          spacing:
              (style.letterSpacing ?? 0) -
              math.max(0, wide(row, strong) - wide(row, style) + .5) /
                  math.max(1, row.length),
        ),
    ];
    painter.dispose();
    return (rows: out, width: width);
  }
}
