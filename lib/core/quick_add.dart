import 'dart:math' show min;

import 'date_parser.dart';
import 'models.dart';

enum TokenKind {
  date,
  project,
  section,
  label,
  priority,
  deadline,
  reminder,
  assignee,
  estimate,
  duration,
  description,
}

class QuickToken {
  const QuickToken(this.kind, this.start, this.end, this.text);
  final TokenKind kind;
  final int start;
  final int end;
  final String text;
}

/// A reminder typed as "!30 min before" or "!tomorrow 9am".
/// How a label is written in Quick Add.
String labelToken(String name) =>
    RegExp(r'^[^\s@#/+{}"]+$').hasMatch(name) ? '@$name' : '@"$name"';

/// [text] with [tokens] cut out, without leaving double spaces behind.
String cutTokens(String text, Iterable<QuickToken> tokens) {
  for (final t in [...tokens]..sort((a, b) => b.start.compareTo(a.start))) {
    final head = text.substring(0, t.start);
    final tail = text.substring(t.end);
    text = head.isEmpty || head.endsWith(' ')
        ? head + tail.trimLeft()
        : head + tail;
  }
  return text;
}

/// Words the user turned back into plain text by removing what they stood for.
///
/// They stay plain for as long as they stand in the text. Written again they
/// count again, until dates were removed [patience] times.
class PlainWords {
  static const patience = 3;

  final _counts = <String, int>{};
  int _dates = 0;

  /// How many times each text stays plain, from the left.
  Map<String, int> get counts => _counts;

  /// Whether the user made clear that this task has no date in its words.
  bool get keepsDatesPlain => _dates >= patience;

  void add(String text) => _counts[text] = (_counts[text] ?? 0) + 1;

  /// Makes all of [text] plain. It is the title of a task that exists already,
  /// so only what is typed from now on counts.
  void settle(QuickAddParser parser, String text, {String? projectId}) {
    _counts.clear();
    // Behind the last date another one shows up, so this takes a few rounds.
    for (var round = 0; round < 40; round++) {
      final tokens = parser
          .parse(text, ignored: _counts, projectId: projectId)
          .tokens;
      if (tokens.isEmpty) return;
      for (final t in tokens) {
        add(t.kind == TokenKind.description ? '//' : t.text);
      }
    }
  }

  static const _words = {
    TokenKind.date,
    TokenKind.duration,
    TokenKind.project,
    TokenKind.section,
    TokenKind.assignee,
  };

  /// Takes [tokens] of [text] back and returns what is left. Dates and names
  /// stay in it as plain words, because they may belong to the title, unless
  /// they are among [inserted], which came from a button.
  String drop(
    String text,
    Iterable<QuickToken> tokens, {
    Set<String> inserted = const {},
  }) {
    final cut = <QuickToken>[];
    var isDate = false;
    for (final t in tokens) {
      if (t.kind == TokenKind.description) {
        add('//');
      } else if (_words.contains(t.kind) && !inserted.contains(t.text)) {
        add(t.text);
        isDate |= t.kind == TokenKind.date;
      } else {
        cut.add(t);
      }
    }
    // Once for each removal, also when day and time stood apart.
    if (isDate) _dates++;
    return cutTokens(text, cut);
  }

  /// Forgets words that are no longer in [text].
  void follow(String text) {
    if (_counts.isEmpty) return;
    _counts
      ..updateAll((word, n) => min(n, word.allMatches(text).length))
      ..removeWhere((_, n) => n == 0);
  }

  void clear() {
    _counts.clear();
    _dates = 0;
  }
}

class ReminderSpec {
  const ReminderSpec.before(this.minutes) : at = null;
  const ReminderSpec.at(DateTime this.at) : minutes = null;
  final int? minutes;
  final DateTime? at;
}

class QuickAddResult {
  const QuickAddResult({
    required this.content,
    this.description,
    this.date,
    this.projectId,
    this.newProject,
    this.sectionId,
    this.newSection,
    this.labels = const [],
    this.priority,
    this.deadline,
    this.reminders = const [],
    this.assigneeId,
    this.estimate,
    this.durationMinutes,
    this.tokens = const [],
  });

  final String content;
  final String? description;
  final DateMatch? date;
  final String? projectId;

  /// Names that match nothing yet and will be created on save.
  final String? newProject;
  final String? sectionId;
  final String? newSection;
  final List<String> labels;
  final int? priority;
  final DateTime? deadline;
  final List<ReminderSpec> reminders;
  final String? assigneeId;

  /// Planned Pomodoros, written "3p".
  final int? estimate;
  final int? durationMinutes;
  final List<QuickToken> tokens;
}

/// Todoist quick-add syntax plus Pomodoist's "3p" focus estimate.
class QuickAddParser {
  QuickAddParser({
    required this.dates,
    this.projects = const [],
    this.sections = const [],
    this.people = const {},
  });

  final DateParser dates;
  final List<Project> projects;
  final List<Section> sections;

  /// Display name to user id.
  final Map<String, String> people;

  /// [ignored] holds token texts the user turned back into plain words, and how
  /// many of each. With [onlyDates], no other text is read as a date.
  /// [projectId] scopes section names when the text does not name a project.
  QuickAddResult parse(
    String input, {
    Map<String, int> ignored = const {},
    Set<String>? onlyDates,
    String? projectId,
  }) {
    final tokens = <QuickToken>[];
    final plain = {...ignored};
    bool isPlain(String text) {
      final left = plain[text] ?? 0;
      if (left > 0) plain[text] = left - 1;
      return left > 0;
    }

    bool free(int start, int end) =>
        tokens.every((t) => end <= t.start || start >= t.end);
    bool add(TokenKind kind, int start, int end) {
      final text = input.substring(start, end);
      if (!free(start, end) || isPlain(text)) return false;
      tokens.add(QuickToken(kind, start, end, text));
      return true;
    }

    // "Buy milk // the oat one"
    String? description;
    final note = RegExp(r'(?:^|\s)//\s?').firstMatch(input);
    if (note != null && !isPlain('//')) {
      description = input.substring(note.end).trim();
      tokens.add(
        QuickToken(
          TokenKind.description,
          note.start,
          input.length,
          input.substring(note.start),
        ),
      );
    }

    // "{march 30}"
    DateTime? deadline;
    for (final m in RegExp(r'\{([^{}]+)\}').allMatches(input)) {
      final hit = dates.parseExact(m[1]!);
      if (hit?.date != null &&
          hit!.recurrence == null &&
          add(TokenKind.deadline, m.start, m.end)) {
        deadline = dateOnly(hit.date!);
      }
    }

    // "#Project" prefers the longest existing name, so names may have spaces.
    String? foundProject;
    String? newProject;
    for (final m in _markers(input, '#')) {
      final match = _longest(input, m + 1, {
        for (final p in projects) p.name: p.id,
      });
      if (match != null) {
        if (add(TokenKind.project, m, match.end)) {
          foundProject = match.id;
          newProject = null;
        }
        continue;
      }
      final word = _word(input, m + 1);
      if (word != null && add(TokenKind.project, m, word.end)) {
        newProject = word.text;
        foundProject = null;
      }
    }

    String? sectionId;
    String? newSection;
    final scope = foundProject ?? (newProject == null ? projectId : null);
    for (final m in _markers(input, '/')) {
      final match = _longest(input, m + 1, {
        for (final s in sections)
          if (s.projectId == scope) s.name: s.id,
      });
      if (match != null) {
        if (add(TokenKind.section, m, match.end)) sectionId = match.id;
        continue;
      }
      final word = _word(input, m + 1);
      if (word != null && add(TokenKind.section, m, word.end)) {
        newSection = word.text;
      }
    }

    final labels = <String>[];
    for (final m in _markers(input, '@')) {
      final word = _word(input, m + 1);
      // "@ 5pm" is a time and "@9" would be an odd label.
      if (word == null || RegExp(r'^\d').hasMatch(word.text)) continue;
      if (add(TokenKind.label, m, word.end) && !labels.contains(word.text)) {
        labels.add(word.text);
      }
    }

    String? assignee;
    for (final m in _markers(input, '+')) {
      final match = _longest(input, m + 1, people);
      if (match != null && add(TokenKind.assignee, m, match.end)) {
        assignee = match.id;
      }
    }

    int? priority;
    for (final m in RegExp(
      r'(?<=^|\s)(?:p|!!)([1-4])(?=$|\s)',
      caseSensitive: false,
    ).allMatches(input)) {
      if (add(TokenKind.priority, m.start, m.end)) priority = int.parse(m[1]!);
    }

    int? estimate;
    for (final m in RegExp(
      r'(?<=^|\s)(\d{1,2})p(?=$|\s)',
      caseSensitive: false,
    ).allMatches(input)) {
      final n = int.parse(m[1]!);
      if (n > 0 && add(TokenKind.estimate, m.start, m.end)) estimate = n;
    }

    // "!30 min before", "!at 9am", "!tomorrow 8am"
    final reminders = <ReminderSpec>[];
    for (final m in _markers(input, '!')) {
      final rest = input.substring(m + 1);
      final before = RegExp(
        r'^\s?(\d+)\s*(m|min|mins|minutes?|h|hr|hrs|hours?|d|days?)(?:\s+before)?(?=$|\s)',
        caseSensitive: false,
      ).firstMatch(rest);
      if (before != null) {
        final unit = before[2]!.toLowerCase()[0];
        final factor = unit == 'h'
            ? 60
            : unit == 'd'
            ? 1440
            : 1;
        if (add(TokenKind.reminder, m, m + 1 + before.end)) {
          reminders.add(ReminderSpec.before(int.parse(before[1]!) * factor));
        }
        continue;
      }
      final hits = dates.matches(rest);
      if (hits.isNotEmpty && hits.first.start <= 1 && hits.first.hasTime) {
        if (add(TokenKind.reminder, m, m + 1 + hits.first.end)) {
          reminders.add(ReminderSpec.at(hits.first.date!));
        }
      }
    }

    DateMatch? date;
    final hits = <DateMatch>[];
    // A length that belongs to a date stays plain together with it.
    final plainDates = <DateMatch>[];
    for (final hit in dates.matches(input)) {
      if (!free(hit.start, hit.end)) continue;
      final counts =
          (onlyDates?.contains(hit.text) ?? true) && !isPlain(hit.text);
      (counts ? hits : plainDates).add(hit);
    }
    if (hits.isNotEmpty) {
      var chosen = hits.last;
      final other = hits.length > 1 ? hits[hits.length - 2] : null;
      // "Lunch tomorrow with Ana at 1pm": join the separate day and time.
      if (other != null && chosen.hasDate != other.hasDate) {
        final day = chosen.hasDate ? chosen : other;
        final clock = chosen.hasDate ? other : chosen;
        if (!day.hasTime && !clock.hasDate) {
          final joined = dates.parseExact('${day.text} ${clock.text}');
          if (joined != null) {
            add(TokenKind.date, other.start, other.end);
            add(TokenKind.date, chosen.start, chosen.end);
            date = joined;
          }
        }
      }
      if (date == null && add(TokenKind.date, chosen.start, chosen.end)) {
        date = chosen;
      }
    }

    // A duration away from its date: "Write report for 45min tomorrow 9am".
    int? minutes = date?.durationMinutes;
    if (minutes == null && onlyDates == null) {
      for (final m in RegExp(
        r'(?<=^|\s)for\s+((?:\d+\s*(?:minutes?|mins?|hours?|hrs?|m|h)\s*)+)(?=$|\s)',
        caseSensitive: false,
      ).allMatches(input)) {
        final end = m.start + m[0]!.trimRight().length;
        final value = _minutes(m[1]!);
        if (plainDates.any((d) => m.start < d.end && end > d.start)) continue;
        if (value > 0 && add(TokenKind.duration, m.start, end)) {
          minutes = value;
          break;
        }
      }
    }

    tokens.sort((a, b) => a.start.compareTo(b.start));
    final content = StringBuffer();
    var cursor = 0;
    for (final token in tokens) {
      content.write(input.substring(cursor, token.start));
      cursor = token.end;
    }
    content.write(input.substring(cursor));

    return QuickAddResult(
      content: content.toString().replaceAll(RegExp(r'\s+'), ' ').trim(),
      description: description == null || description.isEmpty
          ? null
          : description,
      date: date,
      projectId: foundProject,
      newProject: newProject,
      sectionId: sectionId,
      newSection: newSection,
      labels: labels,
      priority: priority,
      deadline: deadline,
      reminders: reminders,
      assigneeId: assignee,
      estimate: estimate,
      durationMinutes: minutes,
      tokens: tokens,
    );
  }

  static int _minutes(String text) {
    var total = 0;
    for (final m in RegExp(
      r'(\d+)\s*(h|m)',
      caseSensitive: false,
    ).allMatches(text)) {
      total += int.parse(m[1]!) * (m[2]!.toLowerCase() == 'h' ? 60 : 1);
    }
    return total;
  }

  /// Offsets of [marker] at a word start; a leading backslash escapes it.
  static Iterable<int> _markers(String input, String marker) sync* {
    for (var i = 0; i < input.length - 1; i++) {
      if (input[i] != marker || input[i + 1] == marker) continue;
      if (i > 0 && !RegExp(r'\s').hasMatch(input[i - 1])) continue;
      yield i;
    }
  }

  static ({String text, int end})? _word(String input, int start) {
    if (start < input.length && input[start] == '"') {
      final close = input.indexOf('"', start + 1);
      if (close > start + 1) {
        return (text: input.substring(start + 1, close), end: close + 1);
      }
    }
    final m = RegExp(r'[^\s@#/+{}]+').matchAsPrefix(input, start);
    return m == null ? null : (text: m[0]!, end: m.end);
  }

  static ({String id, int end})? _longest(
    String input,
    int start,
    Map<String, String> names,
  ) {
    final rest = input.substring(start).toLowerCase();
    MapEntry<String, String>? best;
    for (final entry in names.entries) {
      final name = entry.key.toLowerCase();
      if (name.isEmpty || !rest.startsWith(name)) continue;
      if (rest.length > name.length &&
          RegExp(r'[\w]').hasMatch(rest[name.length])) {
        continue;
      }
      if (best == null || name.length > best.key.length) best = entry;
    }
    return best == null ? null : (id: best.value, end: start + best.key.length);
  }
}
