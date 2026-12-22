import 'date_parser.dart';
import 'models.dart';

/// What a filter needs to know beyond the task itself.
class FilterContext {
  const FilterContext({
    required this.now,
    required this.dates,
    required this.projects,
    required this.sections,
    this.userId,
    this.people = const {},
  });

  final DateTime now;
  final DateParser dates;
  final Map<String, Project> projects;
  final Map<String, Section> sections;
  final String? userId;

  /// Lower-case name or email to user id.
  final Map<String, String> people;
}

typedef TaskTest = bool Function(Task task);

/// Todoist's filter language. A comma separates lists, so a query can yield
/// several.
class FilterQuery {
  FilterQuery._(this.parts);

  final List<({String title, TaskTest test})> parts;

  /// Throws [FormatException] naming the part that is not understood.
  static FilterQuery parse(String query, FilterContext context) {
    final parts = <({String title, TaskTest test})>[];
    for (final part in _split(query)) {
      if (part.trim().isEmpty) continue;
      final parser = _FilterParser(part, context);
      parts.add((title: part.trim(), test: parser.parse()));
    }
    if (parts.isEmpty) throw const FormatException('The filter is empty');
    return FilterQuery._(parts);
  }

  static List<String> _split(String query) {
    final out = <String>[];
    var buffer = StringBuffer();
    for (var i = 0; i < query.length; i++) {
      if (query[i] == r'\' && i + 1 < query.length) {
        buffer.write(query.substring(i, i + 2));
        i++;
      } else if (query[i] == ',') {
        out.add(buffer.toString());
        buffer = StringBuffer();
      } else {
        buffer.write(query[i]);
      }
    }
    return out..add(buffer.toString());
  }
}

class _FilterParser {
  _FilterParser(this.source, this.context);

  final String source;
  final FilterContext context;
  int _i = 0;

  DateTime get _today => dateOnly(context.now);

  TaskTest parse() {
    final test = _or();
    _space();
    if (_i < source.length) {
      throw FormatException('Unexpected "${source.substring(_i).trim()}"');
    }
    return test;
  }

  void _space() {
    while (_i < source.length && source[_i].trim().isEmpty) {
      _i++;
    }
  }

  bool _take(String symbol) {
    _space();
    if (_i < source.length && source[_i] == symbol) {
      _i++;
      return true;
    }
    return false;
  }

  TaskTest _or() {
    var left = _and();
    while (_take('|')) {
      final a = left;
      final b = _and();
      left = (t) => a(t) || b(t);
    }
    return left;
  }

  TaskTest _and() {
    var left = _not();
    while (_take('&')) {
      final a = left;
      final b = _not();
      left = (t) => a(t) && b(t);
    }
    return left;
  }

  TaskTest _not() {
    if (_take('!')) {
      final inner = _not();
      return (t) => !inner(t);
    }
    if (_take('(')) {
      final inner = _or();
      if (!_take(')')) throw const FormatException('Missing ")"');
      return inner;
    }
    _space();
    final word = StringBuffer();
    while (_i < source.length && !'&|()'.contains(source[_i])) {
      if (source[_i] == r'\' && _i + 1 < source.length) _i++;
      word.write(source[_i++]);
    }
    final text = word.toString().trim();
    if (text.isEmpty) throw const FormatException('Something is missing');
    return _predicate(text);
  }

  static bool Function(String) _glob(String pattern) {
    final escaped = pattern
        .toLowerCase()
        .split('*')
        .map(RegExp.escape)
        .join('.*');
    final regex = RegExp('^$escaped\$');
    return (value) => regex.hasMatch(value.toLowerCase());
  }

  TaskTest _predicate(String text) {
    final lower = text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

    if (text.startsWith('##')) {
      final match = _glob(text.substring(2).trim());
      bool within(String? id) {
        final p = context.projects[id];
        return p != null && (match(p.name) || within(p.parentId));
      }

      return (t) => within(t.projectId);
    }
    if (text.startsWith('#')) {
      final match = _glob(text.substring(1).trim());
      return (t) {
        final p = context.projects[t.projectId];
        return p != null && match(p.name);
      };
    }
    if (text.startsWith('/')) {
      final match = _glob(text.substring(1).trim());
      return (t) {
        final s = context.sections[t.sectionId];
        return s != null && match(s.name);
      };
    }
    if (text.startsWith('@')) {
      final match = _glob(text.substring(1).trim());
      return (t) => t.labels.any(match);
    }

    final priority = RegExp(r'^p([1-4])$').firstMatch(lower);
    if (priority != null) {
      final p = int.parse(priority[1]!);
      return (t) => t.priority == p;
    }
    final spelled = RegExp(r'^priority ([1-4])$').firstMatch(lower);
    if (spelled != null) {
      final p = int.parse(spelled[1]!);
      return (t) => t.priority == p;
    }

    switch (lower) {
      case 'view all' || 'all':
        return (_) => true;
      case 'no priority':
        return (t) => t.priority == 4;
      case 'no date' || 'no due date':
        return (t) => t.due == null;
      case 'no time':
        return (t) => t.due != null && !t.due!.hasTime;
      case 'no labels' || 'no label':
        return (t) => t.labels.isEmpty;
      case 'no deadline':
        return (t) => t.deadline == null;
      case 'no section':
        return (t) => t.sectionId == null;
      case 'recurring':
        return (t) => t.due?.isRecurring == true;
      case 'subtask':
        return (t) => t.parentId != null;
      case 'uncompletable':
        return (t) => t.isUncompletable;
      case 'overdue' || 'over due' || 'od':
        // Todoist compares whole days here, even for tasks with a time.
        return (t) => t.due != null && t.due!.day.isBefore(_today);
      case 'shared':
        return (t) => context.projects[t.projectId]?.isShared ?? false;
      case 'assigned':
        return (t) => t.responsibleUid != null;
      // Focus additions, evaluated from data kept on this device.
      case 'has estimate':
        return (t) => t.estimate != null;
      case 'not focused':
        return (t) => t.focusSeconds == 0;
      case 'focused':
        return (t) => t.focusSeconds > 0;
      case 'blocked':
        return (t) => t.blockedBy.isNotEmpty;
    }

    final days = RegExp(r'^(?:next )?(\d+) days?$').firstMatch(lower);
    if (days != null) {
      final until = addDays(_today, int.parse(days[1]!));
      return (t) =>
          t.due != null &&
          !t.due!.day.isBefore(_today) &&
          t.due!.day.isBefore(until);
    }

    final colon = text.indexOf(':');
    if (colon > 0) {
      final key = lower.split(':').first.trim();
      final value = text.substring(colon + 1).trim();
      final test = _keyed(key, value);
      if (test != null) return test;
    }

    final hit = context.dates.parseExact(text);
    if (hit?.date != null && hit!.recurrence == null) {
      final day = dateOnly(hit.date!);
      if (hit.hasTime) {
        return (t) => t.due?.hasTime == true && t.due!.date == hit.date;
      }
      return (t) => t.due?.day == day;
    }
    throw FormatException('"$text" is not a filter Todoist understands');
  }

  TaskTest? _keyed(String key, String value) {
    ({DateTime at, bool timed}) when() {
      // "-3 days" and "+4 hours" are relative; Todoist also accepts phrases.
      final relative = RegExp(
        r'^([+-]?)\s*(\d+)\s*(day|week|month|year|hour|min|minute)s?(?: ago)?$',
        caseSensitive: false,
      ).firstMatch(value);
      if (relative != null) {
        var n = int.parse(relative[2]!);
        if (relative[1] == '-' || value.toLowerCase().endsWith('ago')) n = -n;
        return switch (relative[3]!.toLowerCase()) {
          'hour' => (at: context.now.add(Duration(hours: n)), timed: true),
          'min' ||
          'minute' => (at: context.now.add(Duration(minutes: n)), timed: true),
          'week' => (at: addDays(_today, 7 * n), timed: false),
          'month' => (
            at: DateTime(_today.year, _today.month + n, _today.day),
            timed: false,
          ),
          'year' => (
            at: DateTime(_today.year + n, _today.month, _today.day),
            timed: false,
          ),
          _ => (at: addDays(_today, n), timed: false),
        };
      }
      final hit = context.dates.parseExact(value);
      if (hit?.date == null) {
        throw FormatException('"$value" is not a date');
      }
      return (at: hit!.date!, timed: hit.hasTime);
    }

    bool before(Due? due, ({DateTime at, bool timed}) w) =>
        due != null &&
        (w.timed && due.hasTime
            ? due.date.isBefore(w.at)
            : due.day.isBefore(dateOnly(w.at)));
    bool after(Due? due, ({DateTime at, bool timed}) w) =>
        due != null &&
        (w.timed && due.hasTime
            ? due.date.isAfter(w.at)
            : due.day.isAfter(dateOnly(w.at)));

    switch (key) {
      case 'search':
        final match = _glob('*$value*');
        return (t) => match(t.content);
      case 'due' || 'date' || 'due on':
        final w = when();
        return (t) => t.due?.day == dateOnly(w.at);
      case 'due before' || 'date before':
        final w = when();
        return (t) => before(t.due, w);
      case 'due after' || 'date after':
        final w = when();
        return (t) => after(t.due, w);
      case 'deadline' || 'deadline on':
        final day = dateOnly(when().at);
        return (t) => t.deadline == day;
      case 'deadline before':
        final day = dateOnly(when().at);
        return (t) => t.deadline?.isBefore(day) ?? false;
      case 'deadline after':
        final day = dateOnly(when().at);
        return (t) => t.deadline?.isAfter(day) ?? false;
      case 'created' || 'added' || 'created on':
        final day = dateOnly(when().at);
        return (t) => t.addedAt != null && dateOnly(t.addedAt!) == day;
      case 'created before' || 'added before':
        final day = dateOnly(when().at);
        return (t) => t.addedAt != null && dateOnly(t.addedAt!).isBefore(day);
      case 'created after' || 'added after':
        final day = dateOnly(when().at);
        return (t) => t.addedAt != null && dateOnly(t.addedAt!).isAfter(day);
      case 'assigned to':
        final who = value.toLowerCase();
        if (who == 'me') return (t) => t.responsibleUid == context.userId;
        if (who == 'others') {
          return (t) =>
              t.responsibleUid != null && t.responsibleUid != context.userId;
        }
        final id = _person(who);
        return (t) => t.responsibleUid == id;
      case 'added by':
        final who = value.toLowerCase();
        if (who == 'me') return (t) => t.addedByUid == context.userId;
        final id = _person(who);
        return (t) => t.addedByUid == id;
      case 'estimate':
        final m = RegExp(r'^([<>]=?|=)?\s*(\d+)$').firstMatch(value);
        if (m == null) throw FormatException('"$value" is not a number');
        final n = int.parse(m[2]!);
        return (t) {
          final e = t.estimate;
          if (e == null) return false;
          return switch (m[1]) {
            '>' => e > n,
            '>=' => e >= n,
            '<' => e < n,
            '<=' => e <= n,
            _ => e == n,
          };
        };
    }
    return null;
  }

  String _person(String name) {
    for (final entry in context.people.entries) {
      if (entry.key.startsWith(name)) return entry.value;
    }
    throw FormatException('Nobody named "$name" shares a project with you');
  }
}
