import 'dart:math' as math;

import 'ads/sponsor.dart' show Cue;

/// Some of a line's letters, and when they are said.
typedef _Part = ({int start, int end, double from, double to, bool fine});

/// A line of a transcript, as long as reads well.
class SpokenLine {
  SpokenLine._(this.speaker);
  final String speaker;
  String text = '';
  final _parts = <_Part>[];

  double get from => _parts.first.from;
  double get to => _parts.last.to;

  void _add(String more, double from, double to, {required bool fine}) {
    final start = text.isEmpty ? 0 : text.length + 1;
    text = text.isEmpty ? more : '$text $more';
    _parts.add((
      start: start,
      end: text.length,
      from: from,
      to: to,
      fine: fine,
    ));
  }

  /// How many letters have been said by then, up to the end of a word. A
  /// transcript has a time every few words. The words in between are spread
  /// over it by their length.
  int saidBy(double at) {
    final p = _parts.lastWhere(
      (p) => p.from <= at,
      orElse: () => (start: 0, end: 0, from: 0, to: 0, fine: false),
    );
    if (!p.fine) return p.end;
    final long = p.end - p.start;
    // A time may last well past the words, until someone goes on.
    final takes = math.min(p.to - p.from, long * _slowest);
    final share = takes <= 0 ? 1.0 : ((at - p.from) / takes).clamp(0.0, 1.0);
    final word = text.indexOf(' ', p.start + (share * long).floor());
    return word < 0 ? p.end : math.min(word, p.end);
  }
}

/// Seconds for a letter, when someone takes their time.
const _slowest = .1;

/// A line has no more letters than this, so that several fit on a phone.
const _most = 170;

final _sentence = RegExp(r'''[.?!…]["'”’)]*$''');
final _between = RegExp(r'''([.?!…]["'”’)]*)\s+''');

/// Captions come in scraps of a few words, and some transcripts in whole
/// paragraphs. Sentences read better than either.
List<SpokenLine> linesOf(List<Cue> cues) {
  final out = <SpokenLine>[];
  for (final (i, c) in cues.indexed) {
    // Some only tell when a line begins.
    final to = c.to > c.from
        ? c.to
        : i + 1 < cues.length && cues[i + 1].from > c.from
        ? cues[i + 1].from
        : c.from + c.text.length * _slowest;
    // Too much is said in a longer time to know when each word is.
    final fine = to - c.from <= 15;
    var at = 0;
    for (final piece in _pieces(c.text)) {
      double when(int letter) =>
          c.from + (to - c.from) * letter / c.text.length;
      final from = when(at), last = out.lastOrNull;
      at = math.min(at + piece.length + 1, c.text.length);
      final goesOn =
          last != null &&
          last.speaker == c.speaker &&
          from - last.to < 1.5 &&
          last.text.length + piece.length < _most &&
          !(last.text.length > 40 && _sentence.hasMatch(last.text));
      final line = goesOn ? last : SpokenLine._(c.speaker);
      if (!goesOn) out.add(line);
      line._add(piece, from, when(at), fine: fine);
    }
  }
  return out;
}

/// The sentences of a long text, and those that are too long in parts.
Iterable<String> _pieces(String text) sync* {
  if (text.length <= _most) {
    yield text;
    return;
  }
  final apart = text.replaceAllMapped(_between, (m) => '${m[1]}\n');
  for (var rest in apart.split('\n')) {
    while (rest.length > _most) {
      final space = rest.lastIndexOf(' ', _most);
      final end = space > 0 ? space : _most;
      yield rest.substring(0, end);
      rest = rest.substring(end).trimLeft();
    }
    if (rest.isNotEmpty) yield rest;
  }
}
