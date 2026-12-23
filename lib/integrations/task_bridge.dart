import '../core/ical.dart' show RepeatRule;
import '../core/models.dart';
import '../core/vault.dart';
import '../data/store.dart';
import 'integration_exception.dart';

class RemoteList {
  const RemoteList(this.id, this.name, {this.writable = true});
  final String id;
  final String name;
  final bool writable;
}

/// What a task says, in the form both sides are compared in.
class TaskFields {
  const TaskFields({
    this.title = '',
    this.notes = '',
    this.due,
    this.timed = false,
    this.minutes,
    this.repeat,
    this.priority = 4,
    this.labels = const [],
    this.done = false,
    this.parent,
  });

  final String title;
  final String notes;
  final DateTime? due;
  final bool timed;
  final int? minutes;

  /// An RFC 5545 rule. A leading `!` counts from the day of completion, and a
  /// leading `?` marks a rule Todoist's date language has no words for.
  final String? repeat;

  /// 1 (urgent) to 4 (none).
  final int priority;
  final List<String> labels;
  final bool done;

  /// The remote id of the parent task.
  final String? parent;
}

class RemoteTask {
  const RemoteTask({
    required this.id,
    required this.uid,
    required this.version,
    required this.fields,
    this.taskId,
    this.handle,
  });

  /// Where the service keeps it. Changes when the task moves to another list.
  final String id;

  /// Stays the same for the life of the task.
  final String uid;
  final String version;
  final TaskFields fields;

  /// The local task it was made from, when the service can remember that.
  final String? taskId;

  /// The backend's own object, needed to write the task back.
  final Object? handle;
}

typedef RemoteChanges = ({
  /// Tasks that are new or whose version differs from the known one.
  List<RemoteTask> changed,

  /// Every id in the list, to notice what was deleted.
  Set<String> present,

  /// Passed back next time, so a service can report only what is new.
  String? cursor,
});

/// A service that keeps tasks in lists.
abstract interface class TaskBackend {
  /// Names the stored links: `caldav`, `google_tasks`.
  String get id;

  /// What the service can hold beyond title, notes, day and completion.
  bool get hasTime;
  bool get hasRepeat;
  bool get hasPriority;
  bool get hasLabels;

  /// Whether every project goes there, or only those that came from there.
  bool get takesAll;

  Future<List<RemoteList>> lists();

  /// Null when the service does not let apps create lists.
  Future<RemoteList?> createList(String name);
  Future<void> renameList(String list, String name);

  Future<RemoteChanges> changes(
    String list,
    Map<String, String> known,
    String? cursor,
  );

  /// Reads one task, for writing it back. Null when it is gone.
  Future<RemoteTask?> read(String list, String id);

  Future<RemoteTask> create(String list, TaskFields fields, String taskId);

  /// Writes the changed fields. Throws [RemoteConflict] when somebody else was
  /// faster.
  Future<RemoteTask> update(
    String list,
    RemoteTask task,
    TaskFields fields,
    Set<String> changed,
  );

  Future<RemoteTask> move(String from, String to, RemoteTask task);
  Future<void> delete(String list, String id);
}

/// The task changed on the server since it was read.
class RemoteConflict implements Exception {
  const RemoteConflict();
}

typedef BridgeCount = ({int sent, int received, List<String> notes});

/// Two-way sync between projects and the lists of a service.
///
/// Every link remembers the fields as they were when both sides last agreed.
/// A field that differs on one side only is copied to the other; when both
/// sides changed the same field, Cadence wins.
class TaskBridge {
  TaskBridge(this.store, this.backend);

  final AppStore store;
  final TaskBackend backend;

  /// More deletions than this at once look like a mistake, not a choice.
  static const _suspicious = 10;

  Json get _state => store.module(backend.id);
  bool get _locks =>
      store.vault != null && store.setting<bool>('lock_${backend.id}') == true;

  final _remote = <String, RemoteTask>{};
  late final int _generation = store.generation;
  late Map<String, Json> _links;
  late Map<String, Json> _lists;
  var _sent = 0;
  var _received = 0;
  final _notes = <String>[];

  static Map<String, Json> _read(Object? raw, AppStore store) => {
    for (final e in ((raw as Map?) ?? const {}).entries)
      store.resolve('${e.key}'): {...(e.value as Map).cast<String, dynamic>()},
  };

  void _check() {
    if (store.generation != _generation) throw const SyncStopped();
  }

  Future<BridgeCount> run() async {
    _check();
    if (store.shutCount > 0) {
      throw const IntegrationException(
        'Some tasks are locked with another key. Enter its recovery code '
        'under Privacy first.',
      );
    }
    _links = _read(_state['links'], store);
    _lists = _read(_state['lists'], store);
    for (final l in _links.values) {
      l['project'] = store.resolve('${l['project']}');
    }
    // Todoist can assign the real id while requests are under way.
    store.remapListeners.add(_remap);
    try {
      final lists = await backend.lists();
      _check();
      await _matchLists(lists);
      await _pull({for (final l in lists) l.id});
      await _push();
    } finally {
      store.remapListeners.remove(_remap);
      // Links made before a failure must be kept, or tasks would double.
      if (store.generation == _generation) {
        store.saveModule(backend.id, {
          ..._state,
          'links': _links,
          'lists': _lists,
        });
      }
    }
    return (sent: _sent, received: _received, notes: _notes);
  }

  void _remap(String from, String to) {
    for (final map in [_links, _lists]) {
      final value = map.remove(from);
      if (value != null) map[to] = value;
    }
    for (final l in _links.values) {
      if (l['project'] == from) l['project'] = to;
    }
  }

  // ----------------------------------------------------------------- lists

  Future<void> _matchLists(List<RemoteList> remote) async {
    final present = {for (final l in remote) l.id: l};
    for (final e in _lists.entries) {
      if (e.value['off'] == true) continue;
      final project = store.project(e.key);
      if (project == null && e.value['away'] == true) continue;
      e.value.remove('away');
      if (project == null || project.isArchived) {
        // Removed or archived here: leave the server's list alone, and
        // remember it so it is not imported again.
        e.value['off'] = true;
        _dropLinks(e.key);
      } else if (present[e.value['list']] case final list?) {
        await _matchName(project, e.value, list);
      } else {
        e.value['off'] = true;
        _dropLinks(e.key);
        _notes.add('The list ${project.name} is gone from the server');
      }
    }
    final taken = {for (final l in _lists.values) l['list']};
    final free = [
      for (final l in remote)
        if (!taken.contains(l.id)) l,
    ];
    final open = [
      for (final p in store.projects)
        if (!_lists.containsKey(p.id) && !p.isArchived) p,
    ];
    for (final list in free) {
      final name = _open(list.name, 'list') ?? list.name;
      final twin = open
          .where((p) => p.name.toLowerCase() == name.toLowerCase())
          .firstOrNull;
      final id = twin?.id ?? store.addProject(name: name);
      open.remove(twin);
      _lists[store.resolve(id)] = {
        'list': list.id,
        'write': list.writable,
        if (twin == null) 'made': true,
        'name': name,
        'locked': Vault.isSealed(list.name),
      };
    }
    if (!backend.takesAll) return;
    for (final project in open) {
      final made = await backend.createList(
        _locks ? store.vault!.seal(project.name, 'list') : project.name,
      );
      if (made == null) {
        _notes.add(
          'This server does not let apps create lists. Add one named '
          '${project.name} there to sync that project.',
        );
        continue;
      }
      _lists[project.id] = {
        'list': made.id,
        'write': true,
        'name': project.name,
        'locked': _locks,
      };
    }
  }

  /// Follows a new name on either side. The Inbox keeps its own.
  Future<void> _matchName(Project project, Json link, RemoteList list) async {
    link['write'] = list.writable;
    if (project.isInbox) return;
    final theirs = _open(list.name, 'list');
    final base = link['name'] ??= project.name;
    if (theirs == null) return;
    if (project.name == base && theirs != base) {
      store.updateProject(project.id, {'name': theirs});
      link['name'] = theirs;
      _received++;
    } else if (list.writable &&
        (project.name != base || link['locked'] != _locks)) {
      await backend.renameList(
        list.id,
        _locks ? store.vault!.seal(project.name, 'list') : project.name,
      );
      link
        ..['name'] = project.name
        ..['locked'] = _locks;
      _sent++;
    }
  }

  void _dropLinks(String project) =>
      _links.removeWhere((_, l) => l['project'] == project);

  // --------------------------------------------------------------- compare

  String? _open(String text, String field) =>
      Vault.isSealed(text) ? store.vault?.open(text, field) : text;

  /// The comparable fields of a local task. [link] adds what only the server
  /// knows about it.
  Json _mine(Task t, Json? link) {
    final due = t.due;
    String? repeat;
    if (backend.hasRepeat && due != null) {
      final rule = due.isRecurring
          ? store.dates.parseExact(due.string)?.recurrence
          : null;
      final text = rule == null ? null : RepeatRule.of(rule);
      repeat = text != null
          ? '${rule!.fromCompletion ? '!' : ''}$text'
          : due.isRecurring
          ? null
          : link?['odd'] as String?;
    }
    return {
      'title': t.title,
      'notes': t.description,
      'due': due == null
          ? null
          : due.hasTime && backend.hasTime
          ? isoDateTime(due.date)
          : isoDate(due.date),
      if (backend.hasTime)
        'minutes': due?.hasTime == true ? t.durationMinutes : null,
      if (backend.hasRepeat) 'repeat': repeat,
      if (backend.hasPriority) 'priority': t.priority,
      if (backend.hasLabels) 'labels': ([...t.labels]..sort()).join('\n'),
      'done': t.checked,
      // Its parent may be a finished task that was never imported.
      'parent': _links[t.parentId]?['uid'] ?? link?['orphan'],
      'locked': _locks,
    };
  }

  Json _theirs(RemoteTask r) {
    final f = r.fields;
    return {
      'title': _open(f.title, 'title'),
      'notes': _open(f.notes, 'notes'),
      'due': f.due == null
          ? null
          : f.timed && backend.hasTime
          ? isoDateTime(f.due!)
          : isoDate(f.due!),
      if (backend.hasTime) 'minutes': f.timed ? f.minutes : null,
      if (backend.hasRepeat) 'repeat': f.repeat,
      if (backend.hasPriority) 'priority': f.priority,
      if (backend.hasLabels) 'labels': ([...f.labels]..sort()).join('\n'),
      'done': f.done,
      'parent': f.parent,
      'locked': Vault.isSealed(f.title),
    };
  }

  TaskFields _toRemote(Json f) {
    String text(String key) {
      final value = f[key] as String? ?? '';
      return _locks && value.isNotEmpty ? store.vault!.seal(value, key) : value;
    }

    final due = f['due'] as String?;
    return TaskFields(
      title: text('title'),
      notes: text('notes'),
      due: due == null ? null : DateTime.parse(due),
      timed: due != null && due.length > 10,
      minutes: f['minutes'] as int?,
      repeat: f['repeat'] as String?,
      priority: f['priority'] as int? ?? 4,
      labels: [
        for (final l in '${f['labels'] ?? ''}'.split('\n'))
          if (l.isNotEmpty) l,
      ],
      done: f['done'] == true,
      parent: f['parent'] as String?,
    );
  }

  Json _link(String project, RemoteTask r, Json base, [Json? old]) => {
    ...?old,
    'project': project,
    'id': r.id,
    'uid': r.uid,
    'version': r.version,
    'base': base,
  };

  // ------------------------------------------------------------------ pull

  Future<void> _pull(Set<String> present) async {
    final byUid = {for (final e in _links.entries) e.value['uid']: e.key};
    final missing = <String>[];
    final fresh = <(String, RemoteTask)>[];
    final cursors = <Json, String?>{};
    for (final e in _lists.entries.toList()) {
      final list = e.value['list'] as String;
      if (e.value['off'] == true ||
          e.value['away'] == true ||
          !present.contains(list)) {
        continue;
      }
      final known = {
        ...((e.value['skip'] as Map?) ?? const {}).cast<String, String>(),
        for (final l in _links.values)
          if (l['project'] == e.key) l['id'] as String: l['version'] as String,
      };
      final got = await backend.changes(
        list,
        known,
        e.value['cursor'] as String?,
      );
      _check();
      cursors[e.value] = got.cursor;
      for (final r in got.changed) {
        _remote[r.uid] = r;
        final task = byUid[r.uid];
        if (task == null) {
          fresh.add((e.key, r));
        } else if (_links[task]!['project'] != e.key) {
          // Moved to another list on the server.
          _links[task] = {..._links[task]!, 'project': e.key, 'id': r.id};
          if (store.task(task) != null) {
            store.moveTask(task, projectId: e.key);
            _received++;
          }
        }
      }
      missing.addAll([
        for (final l in _links.entries)
          if (l.value['project'] == e.key &&
              !got.present.contains(l.value['id']))
            l.key,
      ]);
    }

    // Anything that turned up in another list has a new address by now.
    final gone = [
      for (final id in missing)
        if (!_remote.containsKey(_links[id]?['uid'])) id,
    ];
    final alive = gone.where((id) => store.task(id) != null).toList();
    if (alive.length > _suspicious && alive.length * 2 > _links.length) {
      throw IntegrationException(
        '${alive.length} tasks are gone from the server at once. Nothing was '
        'deleted here. If that is right, disconnect and connect again.',
      );
    }
    for (final id in gone) {
      if (store.task(id) != null) {
        store.deleteTask(id);
        _received++;
      }
      _links.remove(id);
    }

    _adopt(fresh);

    for (final e in _links.entries.toList()) {
      final r = _remote[e.value['uid']];
      if (r != null) _merge(e.key, e.value, r);
    }
    // Only now, so a failure above reads the same changes again.
    for (final e in cursors.entries) {
      e.key['cursor'] = e.value;
    }
  }

  /// Links tasks that are the same on both sides, and imports the others.
  void _adopt(List<(String, RemoteTask)> fresh) {
    final uids = {for (final (_, r) in fresh) r.uid};
    bool parentKnown(RemoteTask r) =>
        r.fields.parent == null ||
        !uids.contains(r.fields.parent) ||
        _links.values.any((l) => l['uid'] == r.fields.parent);
    var waiting = fresh;
    while (waiting.isNotEmpty) {
      var ready = waiting.where((e) => parentKnown(e.$2)).toList();
      // Parents that point at each other would wait for ever.
      if (ready.isEmpty) ready = waiting;
      waiting = [
        for (final e in waiting)
          if (!ready.contains(e)) e,
      ];
      for (final (project, r) in ready) {
        _adoptOne(project, r);
      }
    }
  }

  void _adoptOne(String project, RemoteTask r) {
    final theirs = _theirs(r);
    final title = theirs['title'] as String?;
    // Locked with a key this device does not have: not ours to touch.
    if (title == null || theirs['notes'] == null) return;
    final marked = r.taskId == null ? null : store.task(r.taskId!);
    final twin = marked != null && !_links.containsKey(marked.id)
        ? marked
        : store.tasks
              .where(
                (t) =>
                    t.projectId == project &&
                    t.title == title &&
                    !_links.containsKey(t.id),
              )
              .firstOrNull;
    if (twin != null) {
      // Nothing is known about the past, so the local task is the truth.
      _links[twin.id] = _link(project, r, theirs);
      return;
    }
    if (theirs['done'] == true || title.trim().isEmpty) {
      // Remembered, so finished tasks are not read again every time.
      final list = _lists[project]!;
      list['skip'] = {...?(list['skip'] as Map?), r.id: r.version};
      return;
    }
    final parent = _taskOf(theirs['parent'] as String?);
    final id = store.addTask(
      content: title.trim(),
      description: theirs['notes'] as String,
      projectId: parent == null ? project : null,
      parentId: parent,
      priority: theirs['priority'] as int? ?? 4,
      labels: _toRemote({'labels': theirs['labels']}).labels,
    );
    final link = _link(project, r, theirs);
    _setDue(id, theirs, link);
    // Todoist trims titles, which is not an edit worth sending back.
    link['base'] = {...theirs, 'title': store.task(id)!.title};
    if (parent == null) link['orphan'] = theirs['parent'];
    _links[store.resolve(id)] = link;
    _received++;
  }

  String? _taskOf(String? uid) => uid == null
      ? null
      : _links.entries.where((e) => e.value['uid'] == uid).firstOrNull?.key;

  void _setDue(String id, Json f, Json link) {
    final text = f['due'] as String?;
    if (text == null) {
      if (store.task(id)?.due != null) store.updateTask(id, {'due': null});
      return;
    }
    final date = DateTime.parse(text);
    final timed = text.length > 10;
    final current = store.task(id)?.due;
    final rule = f['repeat'] as String?;
    link.remove('odd');
    String? phrase;
    if (rule != null) {
      final after = rule.startsWith('!');
      phrase = RepeatRule.phrase(
        after ? rule.substring(1) : rule,
        store.dates,
        time: timed ? date : null,
      );
      if (phrase == null) {
        link['odd'] = rule.startsWith('?') ? rule : '?$rule';
        f['repeat'] = link['odd'];
      } else if (after) {
        phrase = phrase.replaceFirst('every', 'every!');
      }
    }
    // A service that only knows days must not drop the time set here.
    final keepsTime = !backend.hasTime && current?.hasTime == true;
    final at = keepsTime
        ? DateTime(
            date.year,
            date.month,
            date.day,
            current!.date.hour,
            current.date.minute,
          )
        : date;
    final keepsRepeat = !backend.hasRepeat && current?.isRecurring == true;
    store.updateTask(id, {
      'due': Due(
        date: at,
        hasTime: timed || keepsTime,
        string: keepsRepeat
            ? current!.string
            : phrase ??
                  (timed || keepsTime
                      ? isoDateTime(at).replaceFirst('T', ' ')
                      : isoDate(at)),
        isRecurring: keepsRepeat || phrase != null,
      ),
      if (backend.hasTime) 'duration': f['minutes'],
    });
  }

  /// Copies what changed on the server only.
  void _merge(String id, Json link, RemoteTask r) {
    // Read again once the task is back.
    if (link['away'] == true && store.task(id) == null) return;
    link
      ..['id'] = r.id
      ..['version'] = r.version;
    final theirs = _theirs(r);
    if (theirs['title'] == null || theirs['notes'] == null) return;
    // An app that drops the unknown marker must not change the rule.
    final base = {...(link['base'] as Map).cast<String, dynamic>()};
    final t = store.task(id);
    final wasDone =
        t == null && (base['done'] == true || store.isCompleted(id));
    if (t == null && !wasDone) return;
    final mine = t == null ? {...base, 'done': true} : _mine(t, link);
    final pull = <String>{
      for (final key in theirs.keys)
        if (theirs[key] != base[key] && mine[key] == base[key]) key,
    };
    if (pull.isEmpty) return;
    if (pull.contains('done')) {
      if (theirs['done'] == true) {
        store.completeTask(id);
      } else {
        store.uncompleteTask(id);
      }
    }
    final now = store.task(id);
    if (now != null) {
      final changes = <String, dynamic>{
        if (pull.contains('title') && '${theirs['title']}'.trim().isNotEmpty)
          'content': '${now.isUncompletable ? '* ' : ''}${theirs['title']}',
        if (pull.contains('notes')) 'description': theirs['notes'],
        if (pull.contains('priority')) 'priority': theirs['priority'],
        if (pull.contains('labels'))
          'labels': _toRemote({'labels': theirs['labels']}).labels,
      };
      if (changes.isNotEmpty) store.updateTask(id, changes);
      // A finished repeat has already moved on to its next date.
      if (pull.intersection({'due', 'minutes', 'repeat'}).isNotEmpty &&
          !(pull.contains('done') && theirs['done'] == true)) {
        _setDue(id, theirs, link);
      }
      if (pull.contains('parent')) {
        final parent = _taskOf(theirs['parent'] as String?);
        link['orphan'] = parent == null ? theirs['parent'] : null;
        store.moveTask(
          id,
          parentId: parent,
          projectId: parent == null ? link['project'] as String : null,
        );
      }
    }
    for (final key in pull) {
      base[key] = theirs[key];
    }
    link['base'] = base;
    _received++;
  }

  // ------------------------------------------------------------------ push

  Future<void> _push() async {
    for (final e in _links.entries.toList()) {
      _check();
      final link = e.value;
      final list = _lists[link['project']];
      if (list == null || list['off'] == true || list['write'] == false) {
        continue;
      }
      final t = store.task(e.key);
      if (t == null && link['away'] == true) continue;
      link.remove('away');
      try {
        // Finished long ago: the store only remembers the latest ones, but
        // the link still knows the text and can lock it.
        final base = link['base'] as Map;
        if (t == null && base['done'] == true) {
          if (base['locked'] != _locks) await _pushOne(null, link);
          continue;
        }
        if (t == null && !store.isCompleted(e.key)) {
          await backend.delete(list['list'] as String, link['id'] as String);
          _links.removeWhere((_, l) => identical(l, link));
          _sent++;
          continue;
        }
        if (t != null) await _follow(t, link);
        await _pushOne(t, link);
      } on RemoteConflict {
        // Read again and settled on the next run.
        link['version'] = '';
      } on RequestRefused catch (e) {
        _refused('${(link['base'] as Map)['title']}', e);
      }
    }
    // Parents first, so a sub-task can name its parent.
    int depth(Task t) {
      var level = 0;
      for (
        var p = t.parentId;
        p != null && level < 20;
        p = store.task(p)?.parentId
      ) {
        level++;
      }
      return level;
    }

    final fresh = [
      for (final t in store.tasks)
        if (!_links.containsKey(t.id) &&
            _lists[t.projectId] != null &&
            _lists[t.projectId]!['off'] != true &&
            _lists[t.projectId]!['write'] != false)
          t,
    ]..sort((a, b) => depth(a).compareTo(depth(b)));
    for (final t in fresh) {
      _check();
      // The id can change while requests are under way.
      final id = store.resolve(t.id);
      final now = store.task(id);
      if (now == null || _links.containsKey(id)) continue;
      final mine = _mine(now, null);
      try {
        final r = await backend.create(
          _lists[now.projectId]!['list'] as String,
          _toRemote(mine),
          id,
        );
        _links[store.resolve(id)] = _link(
          store.resolve(now.projectId!),
          r,
          mine,
        );
        _sent++;
      } on RequestRefused catch (e) {
        _refused(now.title, e);
      }
    }
  }

  /// One task the server does not want must not hold up the others. Many of
  /// them mean something else is wrong.
  void _refused(String title, RequestRefused e) {
    _notes.add('$title: ${e.message}');
    if (_notes.length > 5) throw e;
  }

  /// Moves the remote copy after its task went to another project.
  Future<void> _follow(Task t, Json link) async {
    final project = t.projectId;
    if (project == null || project == link['project']) return;
    final to = _lists[project];
    if (to == null || to['off'] == true || to['write'] == false) return;
    final from = _lists[link['project']]!['list'] as String;
    final r =
        _remote[link['uid']] ?? await backend.read(from, link['id'] as String);
    if (r == null) return;
    final moved = await backend.move(from, to['list'] as String, r);
    _remote[moved.uid] = moved;
    link
      ..['project'] = project
      ..['id'] = moved.id
      ..['uid'] = moved.uid
      ..['version'] = moved.version;
    _sent++;
  }

  Future<void> _pushOne(Task? t, Json link) async {
    final base = (link['base'] as Map).cast<String, dynamic>();
    final mine = t == null
        ? {...base, 'done': true, 'locked': _locks}
        : _mine(t, link);
    _check();
    final changed = {
      for (final key in mine.keys)
        if (mine[key] != base[key]) key,
    };
    if (changed.isEmpty) return;
    if (changed.remove('locked')) changed.addAll({'title', 'notes'});
    final list = _lists[link['project']]!['list'] as String;
    final r =
        _remote[link['uid']] ?? await backend.read(list, link['id'] as String);
    if (r == null) return;
    final next = await backend.update(list, r, _toRemote(mine), changed);
    _remote[next.uid] = next;
    link
      ..['version'] = next.version
      ..['base'] = mine;
    _sent++;
  }

  /// The local tasks a service brought in or follows.
  static List<String> linked(AppStore store, String id) => [
    for (final key in ((store.module(id)['links'] as Map?) ?? const {}).keys)
      store.resolve('$key'),
  ];

  /// The projects made for its lists.
  static List<String> projects(AppStore store, String id) => [
    for (final e in ((store.module(id)['lists'] as Map?) ?? const {}).entries)
      if ((e.value as Map)['made'] == true) store.resolve('${e.key}'),
  ];

  /// Stops syncing. Tasks stay on both sides.
  static void disconnect(AppStore store, String id) =>
      store.saveModule(id, <String, dynamic>{});

  /// Leaves the copies of [tasks] alone in every connected app. They were taken
  /// off this device, which is not the same as deleting or finishing them. If
  /// they come back, they are followed again.
  static void release(AppStore store, Set<String> tasks) {
    for (final id in const ['caldav', 'google_tasks', 'notion']) {
      final state = store.module(id);
      Json marked(String key, bool Function(String id) isAway) => {
        for (final e in ((state[key] as Map?) ?? const {}).entries)
          e.key: {
            ...e.value as Map,
            if (isAway(store.resolve('${e.key}'))) 'away': true,
          },
      };
      if (state['links'] == null) continue;
      store.saveModule(id, {
        ...state,
        'links': marked('links', tasks.contains),
        if (state['lists'] != null)
          'lists': marked('lists', (id) => store.project(id) == null),
      });
    }
  }
}
