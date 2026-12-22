import '../core/models.dart';
import 'calendar_bridge.dart' show EventGone;
import 'google_calendar.dart';
import 'task_bridge.dart';

/// Google Tasks, the to-dos shown inside Google Calendar.
///
/// Its API only stores a day, no time of day, and has no labels, priorities or
/// repeats. Those stay in Cadence.
class GoogleTasks implements TaskBackend {
  GoogleTasks(this.session);
  final GoogleSession session;

  static const module = 'google_tasks';

  @override
  String get id => module;
  @override
  bool get hasTime => false;
  @override
  bool get hasRepeat => false;
  @override
  bool get hasPriority => false;
  @override
  bool get hasLabels => false;
  @override
  bool get takesAll => false;

  Future<Json> _call(
    String method,
    String path, {
    Map<String, String>? query,
    Json? body,
  }) => session.call(
    method,
    '/tasks/v1/$path',
    query: query,
    body: body,
    host: 'tasks.googleapis.com',
    service: 'Google Tasks',
  );

  @override
  Future<List<RemoteList>> lists() async {
    final data = await _call(
      'GET',
      'users/@me/lists',
      query: {'maxResults': '100'},
    );
    return [
      for (final l in data['items'] as List? ?? const [])
        RemoteList('${(l as Map)['id']}', '${l['title'] ?? 'Tasks'}'),
    ];
  }

  @override
  Future<RemoteList?> createList(String name) async => null;

  @override
  Future<void> renameList(String list, String name) =>
      _call('PATCH', 'users/@me/lists/$list', body: {'title': name});

  @override
  Future<RemoteChanges> changes(
    String list,
    Map<String, String> known,
    String? cursor,
  ) async {
    // A little overlap, in case the clocks differ.
    final started = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    final changed = <RemoteTask>[];
    final present = cursor == null ? <String>{} : known.keys.toSet();
    String? page;
    do {
      final data = await _call(
        'GET',
        'lists/$list/tasks',
        query: {
          'maxResults': '100',
          'showCompleted': '${cursor != null || known.isNotEmpty}',
          'showHidden': '${cursor != null || known.isNotEmpty}',
          if (cursor != null) ...{'showDeleted': 'true', 'updatedMin': cursor},
          'pageToken': ?page,
        },
      );
      for (final raw in data['items'] as List? ?? const []) {
        final t = _task((raw as Map).cast());
        if (raw['deleted'] == true) {
          present.remove(t.id);
          continue;
        }
        present.add(t.id);
        if (known[t.id] != t.version) changed.add(t);
      }
      page = data['nextPageToken'] as String?;
    } while (page != null);
    return (
      changed: changed,
      present: present,
      cursor: started.toIso8601String(),
    );
  }

  static RemoteTask _task(Json t) {
    final due = DateTime.tryParse('${t['due']}');
    return RemoteTask(
      id: '${t['id']}',
      uid: '${t['id']}',
      version: '${t['updated'] ?? ''}',
      fields: TaskFields(
        title: '${t['title'] ?? ''}'.trim(),
        notes: '${t['notes'] ?? ''}',
        due: due == null ? null : DateTime(due.year, due.month, due.day),
        done: t['status'] == 'completed',
        parent: t['parent'] as String?,
      ),
    );
  }

  static Json _body(TaskFields f, [Set<String>? only]) => {
    if (only?.contains('title') ?? true) 'title': f.title,
    if (only?.contains('notes') ?? true) 'notes': f.notes,
    if (only?.contains('due') ?? true)
      'due': f.due == null ? null : '${isoDate(f.due!)}T00:00:00.000Z',
    if (only?.contains('done') ?? true)
      'status': f.done ? 'completed' : 'needsAction',
  };

  @override
  Future<RemoteTask?> read(String list, String id) async {
    try {
      return _task(await _call('GET', 'lists/$list/tasks/$id'));
    } on EventGone {
      return null;
    }
  }

  @override
  Future<RemoteTask> create(
    String list,
    TaskFields fields,
    String taskId,
  ) async => _task(
    await _call(
      'POST',
      'lists/$list/tasks',
      query: {'parent': ?fields.parent},
      body: _body(fields),
    ),
  );

  @override
  Future<RemoteTask> update(
    String list,
    RemoteTask task,
    TaskFields fields,
    Set<String> changed,
  ) async {
    if (changed.contains('parent')) {
      await _call(
        'POST',
        'lists/$list/tasks/${task.id}/move',
        query: {'parent': ?fields.parent},
      );
    }
    return _task(
      await _call(
        'PATCH',
        'lists/$list/tasks/${task.id}',
        body: _body(fields, changed),
      ),
    );
  }

  @override
  Future<RemoteTask> move(String from, String to, RemoteTask task) async =>
      _task(
        await _call(
          'POST',
          'lists/$from/tasks/${task.id}/move',
          query: {'destinationTasklist': to},
        ),
      );

  @override
  Future<void> delete(String list, String id) async {
    try {
      await _call('DELETE', 'lists/$list/tasks/$id');
    } on EventGone {
      // Already deleted, which is what was asked for.
    }
  }
}
