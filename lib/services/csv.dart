import '../core/date_parser.dart';
import '../core/models.dart';
import '../data/store.dart';

/// Todoist's CSV template format, so files move between both apps.
abstract final class TaskCsv {
  static const _columns = [
    'TYPE',
    'CONTENT',
    'DESCRIPTION',
    'PRIORITY',
    'INDENT',
    'AUTHOR',
    'RESPONSIBLE',
    'DATE',
    'DATE_LANG',
    'TIMEZONE',
    'DURATION',
    'DURATION_UNIT',
    'DEADLINE',
    'DEADLINE_LANG',
  ];

  static String export(AppStore store, String projectId) {
    final rows = <List<String>>[_columns];
    void visit(Task t, int depth) {
      final minutes = t.durationMinutes;
      rows.add([
        'task',
        [t.content, for (final l in t.labels) '@$l'].join(' '),
        t.description,
        '${t.priority}',
        '$depth',
        '',
        '',
        _date(t.due),
        t.due?.lang ?? 'en',
        t.due?.timezone ?? '',
        minutes == null ? '' : '$minutes',
        minutes == null ? '' : 'minute',
        t.deadline == null ? '' : isoDate(t.deadline!),
        t.deadline == null ? '' : 'en',
      ]);
      for (final child in store.childrenOf(t.id)) {
        visit(child, depth + 1);
      }
    }

    final top = store.projectTasks(projectId);
    for (final t in top.where((t) => t.sectionId == null)) {
      visit(t, 1);
    }
    for (final s in store.sectionsOf(projectId)) {
      rows.add(['section', s.name, ...List.filled(_columns.length - 2, '')]);
      for (final t in top.where((t) => t.sectionId == s.id)) {
        visit(t, 1);
      }
    }
    return rows.map((r) => r.map(_quote).join(',')).join('\r\n');
  }

  static String _date(Due? due) => due == null
      ? ''
      : due.isRecurring
      ? due.string
      : due.hasTime
      ? isoDateTime(due.date).substring(0, 16).replaceFirst('T', ' ')
      : isoDate(due.date);

  static String _quote(String v) =>
      v.contains(RegExp('[",\r\n]')) ? '"${v.replaceAll('"', '""')}"' : v;

  /// Adds the file's rows to [projectId] and returns the number of tasks.
  static int import(AppStore store, String projectId, String text) {
    final rows = parse(text);
    if (rows.isEmpty) throw const FormatException('The file is empty');
    final header = [for (final c in rows.first) c.trim().toUpperCase()];
    final type = header.indexOf('TYPE');
    final content = header.indexOf('CONTENT');
    if (type < 0 || content < 0) {
      throw const FormatException(
        'This is not a Todoist CSV file: TYPE and CONTENT columns are missing',
      );
    }
    String cell(List<String> row, String name) {
      final i = header.indexOf(name);
      return i < 0 || i >= row.length ? '' : row[i].trim();
    }

    final dates = store.dates;
    final parents = <int, String>{};
    String? section;
    var count = 0;
    for (final row in rows.skip(1)) {
      final text = cell(row, 'CONTENT');
      switch (cell(row, 'TYPE').toLowerCase()) {
        case 'section':
          if (text.isNotEmpty) section = store.addSection(projectId, text);
          parents.clear();
        case 'task' when text.isNotEmpty:
          final labels = [
            for (final m in RegExp(r'(?:^|\s)@([^\s@]+)').allMatches(text))
              m.group(1)!,
          ];
          final title = text.replaceAll(RegExp(r'(^|\s)@[^\s@]+'), '').trim();
          final indent = (int.tryParse(cell(row, 'INDENT')) ?? 1).clamp(1, 5);
          final amount = int.tryParse(cell(row, 'DURATION'));
          final DateMatch? due = dates.parseExact(cell(row, 'DATE'));
          final id = store.addTask(
            content: title.isEmpty ? text : title,
            description: cell(row, 'DESCRIPTION'),
            projectId: projectId,
            sectionId: section,
            parentId: parents[indent - 1],
            labels: labels,
            priority: (int.tryParse(cell(row, 'PRIORITY')) ?? 4).clamp(1, 4),
            date: due,
            deadline: DateTime.tryParse(cell(row, 'DEADLINE')),
            durationMinutes: amount == null
                ? null
                : cell(row, 'DURATION_UNIT') == 'day'
                ? amount * 1440
                : amount,
          );
          parents[indent] = id;
          parents.removeWhere((k, _) => k > indent);
          count++;
        case 'note' when text.isNotEmpty && parents.isNotEmpty:
          final deepest = parents.keys.reduce((a, b) => a > b ? a : b);
          store.addComment(taskId: parents[deepest], content: text);
      }
    }
    if (count == 0) throw const FormatException('The file contains no tasks');
    return count;
  }

  /// RFC 4180: quoted cells may hold commas, quotes and line breaks.
  static List<List<String>> parse(String text) {
    final rows = <List<String>>[];
    var row = <String>[];
    var cell = StringBuffer();
    var quoted = false;
    void endCell() {
      row.add(cell.toString());
      cell = StringBuffer();
    }

    void endRow() {
      endCell();
      if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
      row = [];
    }

    final source = text.startsWith('\uFEFF') ? text.substring(1) : text;
    for (var i = 0; i < source.length; i++) {
      final c = source[i];
      if (quoted) {
        if (c != '"') {
          cell.write(c);
        } else if (i + 1 < source.length && source[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == ',') {
        endCell();
      } else if (c == '\n') {
        endRow();
      } else if (c != '\r') {
        cell.write(c);
      }
    }
    endRow();
    return rows;
  }
}
