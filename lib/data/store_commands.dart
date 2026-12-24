part of 'store.dart';

/// Hands the caller a way back after a completion or deletion.
class UndoToken {
  const UndoToken._(this._uuid, this.message, {this.next});
  final String _uuid;
  final String message;

  /// The next date of a repeating task that was completed.
  final String? next;
}

class _Snapshot {
  _Snapshot(this.type, this.taskId, this.items, this.overlay, this.reminders);
  final String type;
  final String taskId;
  final Json items;
  final Json overlay;
  final Json reminders;
}

final _snapshots = Expando<Map<String, _Snapshot>>();

extension StoreCommands on AppStore {
  Map<String, _Snapshot> get _undo => _snapshots[this] ??= {};

  // ----------------------------------------------------------------- queue

  /// Sends a completion of this task that waits for an undo without further
  /// delay. Whatever is done to the task next must not overtake it.
  void _release(Object? id) {
    if (id == null) return;
    for (final c in _queue) {
      if (c['hold'] != null && (c['args'] as Map)['id'] == id) c.remove('hold');
    }
  }

  void _enqueue(
    String type,
    Json args, {
    String? tempId,
    Json? fx,
    Duration? hold,
    String? uuid,
  }) {
    var command = <String, dynamic>{
      'type': type,
      'uuid': uuid ?? newUuid(),
      'args': args,
      'temp_id': ?tempId,
      'fx': ?fx,
      if (hold != null) 'hold': clock().add(hold).millisecondsSinceEpoch,
    };
    edits++;
    if (hold == null) _release(args['id']);
    command = _splitByPlan(command);
    final cloud = _reroute(command);
    final emptyUpdate =
        type.endsWith('_update') && (args.length == 1 && args['id'] != null);
    if (cloud != null) {
      if (isSignedOut && !emptyUpdate) _note(cloud);
      _apply(cloud);
    }
    if (cloud != null && isSignedIn && !emptyUpdate) {
      _queue.add(cloud);
      _schedule(
        hold == null
            ? const Duration(milliseconds: 700)
            : hold + const Duration(milliseconds: 200),
      );
    }
  }

  Json _overlayOf(String id) => (_overlay[id] ??= <String, dynamic>{}) as Json;

  /// Todoist rejects a whole task over one unsupported field, and silently
  /// drops durations on the free plan. Both are kept here instead.
  Json _splitByPlan(Json command) {
    if (command['type'] != 'item_add' && command['type'] != 'item_update') {
      return command;
    }
    final args = command['args'] as Json;
    final id = (command['temp_id'] ?? args['id']) as String;
    for (final (field, feature) in const [
      ('deadline', 'deadlines'),
      ('duration', 'durations'),
    ]) {
      if (!args.containsKey(field)) continue;
      if (can(feature) && !isLocalId(id)) {
        (_overlay[id] as Json?)?.remove(field);
      } else {
        final value = args.remove(field);
        if (value == null) {
          (_overlay[id] as Json?)?.remove(field);
        } else {
          _overlayOf(id)[field] = value;
        }
      }
    }
    return command;
  }

  /// Keeps entries that live on this device out of the queue. Returns the
  /// command to send, or null when it was handled locally.
  Json? _reroute(Json command) {
    final type = command['type'] as String;
    final args = command['args'] as Json;
    final target = args['id'] as String?;
    final temp = command['temp_id'] as String?;

    if (isLocalId(target) || isLocalId(temp)) {
      _apply(command);
      return null;
    }
    if (type == 'item_add') {
      if (isLocalId(args['parent_id'] as String?)) args.remove('parent_id');
      // A section implies its project.
      final home = _sectionProject(args['section_id'] as String?);
      if (home != null) args['project_id'] = home;
      for (final key in const ['project_id', 'section_id']) {
        if (isLocalId(args[key] as String?)) {
          // The task itself still goes to Todoist, into the Inbox.
          _overlayOf(temp!)[key] = args.remove(key);
        }
      }
      return command;
    }
    if (type == 'item_move') {
      final overlay = _overlay[target] as Json?;
      final section = args['section_id'] as String?;
      final project = args['project_id'] as String?;
      if (isLocalId(section) || isLocalId(project)) {
        final o = _overlayOf(target!);
        if (isLocalId(section)) {
          o['section_id'] = section;
          final home = _sectionProject(section);
          if (isLocalId(home)) {
            o['project_id'] = home;
          } else {
            o.remove('project_id');
            final raw = _map('items')[target] as Json?;
            if (home != null && raw?['project_id'] != home) {
              return {
                ...command,
                'args': {'id': target, 'project_id': home},
              };
            }
          }
        } else {
          o['project_id'] = project;
          o.remove('section_id');
        }
        return null;
      }
      overlay
        ?..remove('project_id')
        ..remove('section_id');
      return command;
    }
    final refersLocal = const [
      'project_id',
      'section_id',
      'parent_id',
      'item_id',
    ].any((k) => isLocalId(args[k] as String?));
    if (refersLocal) {
      if (temp != null) {
        _remap(temp, '$localPrefix$temp');
        _apply({...command, 'temp_id': '$localPrefix$temp'});
      } else {
        _apply(command);
      }
      return null;
    }
    return command;
  }

  /// Applies a command to the local copy. Must be idempotent: waiting commands
  /// run again after every merge.
  void _apply(Json command) {
    final type = command['type'] as String;
    final args = command['args'] as Json;
    final fx = command['fx'] as Json? ?? const {};
    final now = clock().toUtc().toIso8601String();
    final items = _map('items');
    final id = (args['id'] ?? command['temp_id']) as String?;

    void add(String entity, [Json defaults = const {}]) {
      final map = _map(entity);
      final key = command['temp_id'] as String;
      map[key] = {
        ...defaults,
        ...?(map[key] as Json?),
        ...args,
        ...fx,
        'id': key,
      };
    }

    void update(String entity) {
      final current = _map(entity)[id];
      if (current is Json) {
        _map(entity)[id!] = {...current, ...args, ...fx, 'id': id};
      }
    }

    switch (type) {
      case 'item_add':
        add('items', {
          'project_id': _parentProject(args['parent_id'] as String?) ?? inboxId,
          'labels': <dynamic>[],
          'priority': 1,
          'checked': false,
          'added_at': now,
          'added_by_uid': user['id'],
          'child_order': 1 << 20,
        });
      case 'item_update':
        final due = args.containsKey('due') && args['due'] == null;
        update('items');
        if (due && items[id] is Json) (items[id] as Json)['due'] = null;
      case 'item_move':
        final item = items[id];
        if (item is! Json) return;
        final parent = args['parent_id'] as String?;
        final section = args['section_id'] as String?;
        final project =
            args['project_id'] as String? ??
            _parentProject(parent) ??
            _sectionProject(section);
        items[id!] = {
          ...item,
          'parent_id': parent,
          'section_id': section ?? (items[parent] as Json?)?['section_id'],
          'project_id': project ?? item['project_id'],
        };
        for (final child in _descendants(id)) {
          items[child] = {
            ...(items[child] as Json),
            'project_id': (items[id] as Json)['project_id'],
            'section_id': (items[id] as Json)['section_id'],
          };
        }
      case 'item_reorder':
        for (final raw in args['items'] as List) {
          final entry = raw as Json;
          final item = items[entry['id']];
          if (item is Json) item['child_order'] = entry['child_order'];
        }
      case 'item_delete':
        for (final child in _descendants(id!)) {
          items.remove(child);
        }
        items.remove(id);
      case 'item_close' || 'item_complete':
        final item = items[id];
        if (item is! Json) return;
        if (fx['due'] != null) {
          items[id!] = {...item, 'due': fx['due']};
        } else {
          for (final key in [..._descendants(id!), id]) {
            final done = items.remove(key);
            if (done is Json) {
              _rememberCompleted({
                ...done,
                'checked': true,
                'completed_at': fx['completed_at'] ?? now,
              });
            }
          }
        }
      case 'item_uncomplete':
        final item = fx['item'] ?? _map('completed')[id];
        if (item is Json) {
          items[id!] = {...item, 'checked': false, 'completed_at': null};
        }
        _map('completed').remove(id);
      case 'item_update_date_complete':
        final item = items[id];
        if (item is Json) {
          items[id!] = {...item, 'due': fx['due'] ?? args['due']};
        }
      case 'user_item_order_update':
        _map('day_keys')[args['item_id'] as String] = args['order_key'];

      case 'project_add':
        add('projects', {
          'color': 'charcoal',
          'view_style': 'list',
          'is_archived': false,
          'child_order': 1 << 20,
        });
      case 'project_update':
        update('projects');
      case 'project_move':
        final p = _map('projects')[id];
        if (p is Json) p['parent_id'] = args['parent_id'];
      case 'project_archive' || 'project_unarchive':
        final p = _map('projects')[id];
        if (p is Json) p['is_archived'] = type == 'project_archive';
      case 'project_reorder':
        for (final raw in args['projects'] as List) {
          final entry = raw as Json;
          final p = _map('projects')[entry['id']];
          if (p is Json) p['child_order'] = entry['child_order'];
        }
      case 'project_delete':
        final gone = {id!, ..._projectDescendants(id)};
        _map('projects').removeWhere((k, _) => gone.contains(k));
        _map('sections')
            .removeWhere((_, v) => gone.contains((v as Json)['project_id']));
        items.removeWhere((_, v) => gone.contains((v as Json)['project_id']));
        // Tasks shown in a device-only project return to where Todoist has them.
        for (final o in _overlay.values) {
          if (gone.contains((o as Json)['project_id'])) o.remove('project_id');
        }

      case 'section_add':
        add('sections', {'section_order': 1 << 20});
      case 'section_update':
        update('sections');
      case 'section_move':
        final s = _map('sections')[id];
        if (s is Json) s['project_id'] = args['project_id'];
        for (final item in items.values.cast<Json>()) {
          if (item['section_id'] == id) item['project_id'] = args['project_id'];
        }
      case 'section_reorder':
        for (final raw in args['sections'] as List) {
          final entry = raw as Json;
          final s = _map('sections')[entry['id']];
          if (s is Json) s['section_order'] = entry['section_order'];
        }
      case 'section_delete' || 'section_archive':
        _map('sections').remove(id);
        items.removeWhere((_, v) => (v as Json)['section_id'] == id);
        for (final o in _overlay.values) {
          if ((o as Json)['section_id'] == id) o.remove('section_id');
        }

      case 'label_add':
        add('labels', {'color': 'charcoal'});
      case 'label_update':
        final old = (_map('labels')[id] as Json?)?['name'];
        update('labels');
        final name = args['name'];
        if (name != null && old != null && old != name) {
          _replaceLabel('$old', '$name');
        }
      case 'label_delete':
        final old = (_map('labels').remove(id) as Json?)?['name'];
        if (old != null) _replaceLabel('$old', null);

      case 'filter_add':
        add('filters', {'color': 'charcoal'});
      case 'filter_update':
        update('filters');
      case 'filter_delete':
        _map('filters').remove(id);

      case 'reminder_add':
        add('reminders');
      case 'reminder_update':
        update('reminders');
      case 'reminder_delete':
        _map('reminders').remove(id);

      case 'note_add' || 'project_note_add':
        add(type == 'note_add' ? 'notes' : 'project_notes', {
          'posted_at': fx['posted_at'] ?? now,
          'posted_uid': user['id'],
        });
      case 'note_update':
        update('notes');
      case 'project_note_update':
        update('project_notes');
      case 'note_delete':
        _map('notes').remove(id);
      case 'project_note_delete':
        _map('project_notes').remove(id);
      case 'user_update' || 'update_goals':
        _state['user'] = {...user, ...args};
    }
    _invalidate();
  }

  void _replaceLabel(String from, String? to) {
    for (final item in _map('items').values.cast<Json>()) {
      final labels = (item['labels'] as List?) ?? const [];
      if (!labels.contains(from)) continue;
      item['labels'] = [
        for (final l in labels)
          if (l != from) l else ?to,
      ];
    }
  }

  String? _parentProject(String? parentId) =>
      (_map('items')[parentId] as Json?)?['project_id'] as String?;

  String? _sectionProject(String? sectionId) =>
      (_map('sections')[sectionId] as Json?)?['project_id'] as String?;

  List<String> _descendants(String id) {
    final out = <String>[];
    void visit(String parent) {
      for (final e in _map('items').entries) {
        if ((e.value as Json)['parent_id'] == parent && !out.contains(e.key)) {
          out.add(e.key);
          visit(e.key);
        }
      }
    }

    visit(id);
    return out;
  }

  Set<String> _projectDescendants(String id) {
    final out = <String>{};
    void visit(String parent) {
      for (final e in _map('projects').entries) {
        if ((e.value as Json)['parent_id'] == parent && out.add(e.key)) {
          visit(e.key);
        }
      }
    }

    visit(id);
    return out;
  }

  // ----------------------------------------------------------------- tasks

  /// The form of a due date to send. Repeats travel as text so Todoist applies
  /// its own rules; an explicit start is pinned because Todoist drops it.
  static ({Json cloud, Json local}) dueArgs(DateMatch match) {
    final due = match.toDue();
    final rule = match.recurrence;
    if (rule == null) {
      return (
        cloud: {
          'date': due.hasTime ? isoDateTime(due.date) : isoDate(due.date),
        },
        local: due.toJson(),
      );
    }
    return (
      cloud: {
        'string': due.string,
        'lang': 'en',
        if (rule.start != null) ...{
          'date': due.hasTime ? isoDateTime(due.date) : isoDate(due.date),
          'is_recurring': true,
        },
      },
      local: due.toJson(),
    );
  }

  static Json? _durationJson(int? minutes) => minutes == null || minutes <= 0
      ? null
      : {'amount': minutes, 'unit': 'minute'};

  String addTask({
    required String content,
    String description = '',
    String? projectId,
    String? sectionId,
    String? parentId,
    List<String> labels = const [],
    int priority = 4,
    DateMatch? date,
    DateTime? deadline,
    int? durationMinutes,
    int? estimate,
    String? assigneeId,
    List<ReminderSpec> reminders = const [],
  }) {
    final temp = newUuid();
    for (final name in labels) {
      if (!this.labels.any((l) => l.name.toLowerCase() == name.toLowerCase())) {
        _enqueue('label_add', {'name': name}, tempId: newUuid());
      }
    }
    final due = date == null ? null : dueArgs(date);
    _enqueue(
      'item_add',
      {
        'content': content,
        if (description.isNotEmpty) 'description': description,
        if (parentId != null)
          'parent_id': parentId
        else ...{
          'project_id': ?projectId,
          'section_id': ?sectionId,
        },
        if (labels.isNotEmpty) 'labels': labels,
        if (priority != 4) 'priority': 5 - priority,
        'due': ?due?.cloud,
        if (deadline != null) 'deadline': {'date': isoDate(deadline)},
        'duration': ?_durationJson(durationMinutes),
        'responsible_uid': ?assigneeId,
      },
      tempId: temp,
      fx: due == null ? null : {'due': due.local},
    );
    if (estimate != null) setLocal(temp, {'estimate': estimate});
    for (final r in reminders) {
      addReminder(temp, r);
    }
    _changed();
    return temp;
  }

  /// Creates a task from quick-add text, making new projects, sections and
  /// labels as needed.
  String addFromQuickAdd(
    QuickAddResult r, {
    String? projectId,
    String? sectionId,
    String? parentId,
    DateMatch? fallbackDate,
  }) {
    final project = r.newProject != null
        ? addProject(name: r.newProject!)
        : r.projectId ?? projectId;
    final section = r.newSection != null
        ? addSection(project ?? inboxId, r.newSection!)
        : r.sectionId ?? (r.projectId == null ? sectionId : null);
    return addTask(
      content: r.content,
      description: r.description ?? '',
      projectId: project,
      sectionId: section,
      parentId: r.projectId == null && r.newProject == null ? parentId : null,
      labels: r.labels,
      priority: r.priority ?? 4,
      date: r.date ?? fallbackDate,
      deadline: r.deadline,
      durationMinutes: r.durationMinutes,
      estimate: r.estimate,
      assigneeId: r.assigneeId,
      reminders: r.reminders,
    );
  }

  /// The day a time typed on its own belongs to, for a task with this [due].
  DateTime? dayOfTime(Due? due) => due == null
      ? null
      : due.day.isBefore(today)
      ? today
      : due.day;

  /// Applies what was typed into the title of an existing task. Labels and
  /// reminders are added to those it has, everything else replaces.
  void editFromQuickAdd(String id, QuickAddResult r) {
    id = resolve(id);
    final t = task(id);
    if (t == null) return;
    final date = r.date;
    final day = dayOfTime(t.due);
    // "11am" on its own keeps the day, and the rule of a repeating task.
    final onlyTime =
        date != null && date.recurrence == null && !date.hasDate && day != null;
    final note = r.description;
    updateTask(id, {
      if (r.content.isNotEmpty && r.content != t.content) 'content': r.content,
      if (note != null)
        'description': t.description.isEmpty ? note : '${t.description}\n$note',
      if (date != null && !onlyTime) ...{
        'due': date,
        // A length is meaningless without a time.
        if (!date.hasTime) 'duration': null,
      },
      if (r.durationMinutes != null) 'duration': r.durationMinutes,
      if (r.deadline != null) 'deadline': r.deadline,
      if (r.priority != null) 'priority': r.priority,
      if (r.labels.isNotEmpty) 'labels': {...t.labels, ...r.labels}.toList(),
      if (r.assigneeId != null) 'responsible_uid': r.assigneeId,
    });
    if (onlyTime) {
      final time = date.date!;
      reschedule(
        id,
        DateTime(day.year, day.month, day.day, time.hour, time.minute),
        withTime: true,
      );
    }
    if (r.estimate != null) setLocal(id, {'estimate': r.estimate});
    final project = r.newProject != null
        ? addProject(name: r.newProject!)
        : r.projectId;
    final section = r.newSection != null
        ? addSection(project ?? t.projectId ?? inboxId, r.newSection!)
        : r.sectionId;
    if (project != null || section != null) {
      moveTask(id, projectId: project, sectionId: section);
    }
    for (final reminder in r.reminders) {
      addReminder(id, reminder);
    }
  }

  /// [changes] uses API field names with plain values: `priority` is 1-4 as
  /// displayed, `due` a [DateMatch], [Due] or null, `deadline` a [DateTime] or
  /// null and `duration` minutes or null.
  void updateTask(String id, Json changes) {
    id = resolve(id);
    final args = <String, dynamic>{'id': id};
    final fx = <String, dynamic>{};
    for (final e in changes.entries) {
      switch (e.key) {
        case 'priority':
          args['priority'] = 5 - (e.value as int);
        case 'deadline':
          args['deadline'] = e.value == null
              ? null
              : {'date': isoDate(e.value as DateTime)};
        case 'duration':
          args['duration'] = _durationJson(e.value as int?);
        case 'due':
          final value = e.value;
          if (value is DateMatch) {
            final due = dueArgs(value);
            args['due'] = due.cloud;
            fx['due'] = due.local;
            if (value.durationMinutes != null) {
              args['duration'] = _durationJson(value.durationMinutes);
            }
          } else if (value is Due) {
            args['due'] = value.toJson();
          } else {
            args['due'] = null;
            // A length is meaningless without a start.
            args['duration'] = null;
          }
        default:
          args[e.key] = e.value;
      }
    }
    _enqueue('item_update', args, fx: fx.isEmpty ? null : fx);
    _changed();
  }

  /// Moves a task to another day or time and keeps its repeat rule.
  void reschedule(String id, DateTime to, {bool? withTime, int? minutes}) {
    final t = task(id);
    if (t == null) return;
    final due = t.due;
    final timed = withTime ?? due?.hasTime ?? false;
    final at = timed
        ? (withTime == null && due != null && due.hasTime
              ? DateTime(
                  to.year,
                  to.month,
                  to.day,
                  due.date.hour,
                  due.date.minute,
                )
              : to)
        : dateOnly(to);
    final next = due != null && due.isRecurring
        ? due.at(at, withTime: timed)
        : Due(
            date: at,
            hasTime: timed,
            timezone: timed ? due?.timezone : null,
            string: timed
                ? isoDateTime(at).replaceFirst('T', ' ')
                : isoDate(at),
          );
    updateTask(id, {'due': next, 'duration': ?minutes});
  }

  void moveTask(
    String id, {
    String? projectId,
    String? sectionId,
    String? parentId,
  }) {
    _enqueue('item_move', {
      'id': resolve(id),
      if (parentId != null)
        'parent_id': parentId
      else if (sectionId != null)
        'section_id': sectionId
      else
        'project_id': projectId,
    });
    _changed();
  }

  /// Stores a new manual order. [ids] is the list as it should look, and
  /// [moved] the index of the task that changed place.
  void reorderTasks(List<String> ids, int moved) {
    final keys = [for (final id in ids) task(id)?.orderKey];
    for (final e in orderKeysFor(keys, moved).entries) {
      _enqueue('item_update', {
        'id': resolve(ids[e.key]),
        'order_key': e.value,
      });
    }
    _changed();
  }

  /// Orders the Today list, which has its own positions in Todoist.
  void reorderToday(List<String> ids, int moved) {
    final keys = [
      for (final id in ids) _map('day_keys')[resolve(id)] as String?,
    ];
    for (final e in orderKeysFor(keys, moved).entries) {
      _enqueue('user_item_order_update', {
        'item_id': resolve(ids[e.key]),
        'scope': 'day',
        'order_key': e.value,
      });
    }
    _changed();
  }

  _Snapshot _snapshot(String type, String id) => _Snapshot(
    type,
    id,
    {
      for (final key in [id, ..._descendants(id)])
        if (_map('items')[key] is Json)
          key: Json.of(_map('items')[key] as Json),
    },
    {
      for (final key in [id, ..._descendants(id)])
        if (_overlay[key] is Json) key: Json.of(_overlay[key] as Json),
    },
    {
      for (final e in _map('reminders').entries)
        if ((e.value as Json)['item_id'] == id) e.key: e.value,
    },
  );

  UndoToken? completeTask(String id) {
    id = resolve(id);
    final t = task(id);
    if (t == null || t.isUncompletable) return null;
    final uuid = newUuid();
    _undo[uuid] = _snapshot('item_close', id);
    final now = clock();
    final fx = <String, dynamic>{'completed_at': now.toUtc().toIso8601String()};
    final due = t.due;
    if (due != null && due.isRecurring) {
      final rule = dates.parseExact(due.string)?.recurrence;
      final next = rule?.advance(due.date, now);
      if (next != null) {
        fx['due'] = due.at(next).toJson();
        _rememberCompleted({
          ...t.raw,
          'id': '$id@${now.millisecondsSinceEpoch}',
          'task_id': id,
          'checked': true,
          'completed_at': fx['completed_at'],
        });
      }
    }
    _enqueue(
      'item_close',
      {'id': id},
      fx: fx,
      hold: AppStore.undoWindow,
      uuid: uuid,
    );
    _changed();
    return UndoToken._(
      uuid,
      'Completed',
      next: fx['due'] == null ? null : _short(Due.fromJson(fx['due'])!.date),
    );
  }

  static String _short(DateTime d) =>
      '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d.weekday - 1]} '
      '${d.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]}';

  UndoToken deleteTask(String id) {
    id = resolve(id);
    final uuid = newUuid();
    _undo[uuid] = _snapshot('item_delete', id);
    _enqueue('item_delete', {'id': id}, hold: AppStore.undoWindow, uuid: uuid);
    _changed();
    return UndoToken._(uuid, 'Deleted');
  }

  void undo(UndoToken token) {
    final snapshot = _undo.remove(token._uuid);
    if (snapshot == null) return;
    final waiting = _queue.indexWhere((c) => c['uuid'] == token._uuid);
    final id = resolve(snapshot.taskId);
    if (waiting >= 0 && !_inFlight.contains(token._uuid) || !isSignedIn) {
      if (waiting >= 0) _queue.removeAt(waiting);
      _map('items').addAll(snapshot.items);
    } else if (snapshot.type == 'item_close') {
      final item = snapshot.items[snapshot.taskId] as Json;
      if ((item['due'] as Map?)?['is_recurring'] == true) {
        _enqueue('item_update_date_complete', {
          'id': id,
          'due': item['due'],
          'is_forward': 0,
        });
      } else {
        _enqueue('item_uncomplete', {'id': id}, fx: {'item': item});
      }
    } else {
      // Already gone from Todoist, so it has to be created again.
      for (final e in snapshot.items.entries) {
        final raw = Json.of(e.value as Json);
        _enqueue('item_add', {
          for (final k in const [
            'content',
            'description',
            'project_id',
            'section_id',
            'parent_id',
            'labels',
            'priority',
            'due',
            'deadline',
            'duration',
          ])
            if (raw[k] != null) k: raw[k],
        }, tempId: '${e.key}~');
      }
    }
    _overlay.addAll(snapshot.overlay);
    _map('reminders').addAll(snapshot.reminders);
    for (final key in snapshot.items.keys) {
      _map('completed').remove(key);
    }
    _map('completed').removeWhere(
      (k, v) =>
          (v as Json)['task_id'] == snapshot.taskId &&
          k == _latestRepeat(snapshot.taskId),
    );
    _changed();
  }

  String? _latestRepeat(String id) {
    final keys = _map(
      'completed',
    ).keys.where((k) => k.startsWith('$id@')).toList()..sort();
    return keys.lastOrNull;
  }

  void uncompleteTask(String id, {Json? item}) {
    id = resolve(id);
    final done = _map('completed');
    for (final c in _queue) {
      final uuid = c['uuid'] as String;
      if (c['type'] == 'item_close' &&
          (c['args'] as Map)['id'] == id &&
          done.containsKey(id) &&
          _undo.containsKey(uuid) &&
          !_inFlight.contains(uuid)) {
        // Todoist has not heard of it yet, and does not have to.
        return undo(UndoToken._(uuid, ''));
      }
    }
    // A task above it may be the one that was completed.
    Object? above = ((item ?? done[id]) as Json?)?['parent_id'];
    for (var i = 0; above != null && i < 9; i++) {
      _release(above);
      above = (done[above] as Json?)?['parent_id'];
    }
    _enqueue(
      'item_uncomplete',
      {'id': id},
      fx: {'item': ?item ?? _map('completed')[id] as Json?},
    );
    _changed();
  }

  void duplicateTask(String id) {
    final t = task(id);
    if (t == null) return;
    void copy(Task source, String? parent) {
      final temp = newUuid();
      _enqueue('item_add', {
        for (final k in const [
          'content',
          'description',
          'labels',
          'priority',
          'due',
        ])
          if (source.raw[k] != null) k: source.raw[k],
        if (parent != null)
          'parent_id': parent
        else ...{
          'project_id': ?source.projectId,
          'section_id': ?source.sectionId,
        },
        if (source.deadline != null)
          'deadline': {'date': isoDate(source.deadline!)},
        'duration': ?_durationJson(source.durationMinutes),
      }, tempId: temp);
      if (source.estimate != null) {
        setLocal(temp, {'estimate': source.estimate});
      }
      for (final child in childrenOf(source.id)) {
        copy(child, temp);
      }
    }

    copy(t, t.parentId);
    _changed();
  }

  /// Planning data with no Todoist field: estimate, board status, blockers.
  void setLocal(String id, Json values) {
    final overlay = _overlayOf(resolve(id));
    for (final e in values.entries) {
      if (e.value == null) {
        overlay.remove(e.key);
      } else {
        overlay[e.key] = e.value;
      }
    }
    _changed();
  }

  // ------------------------------------------- projects, sections, labels

  bool get projectLimitReached {
    final max = (limits['max_projects'] as num?)?.toInt();
    return isSignedIn &&
        max != null &&
        projects.where((p) => !p.isInbox && !p.isLocalOnly).length >= max;
  }

  bool get filterLimitReached {
    final max = (limits['max_filters'] as num?)?.toInt();
    return isSignedIn &&
        max != null &&
        filters.where((f) => !f.isLocalOnly).length >= max;
  }

  String addProject({
    required String name,
    String color = 'charcoal',
    String? parentId,
    bool favorite = false,
    String viewStyle = 'list',
  }) {
    final id = projectLimitReached || isLocalId(parentId)
        ? '$localPrefix${newUuid()}'
        : newUuid();
    _enqueue('project_add', {
      'name': name,
      'color': color,
      'parent_id': ?parentId,
      if (favorite) 'is_favorite': true,
      'view_style': viewStyle,
    }, tempId: id);
    _changed();
    return id;
  }

  void updateProject(String id, Json changes) {
    _enqueue('project_update', {'id': resolve(id), ...changes});
    _changed();
  }

  void moveProject(String id, String? parentId) {
    _enqueue('project_move', {'id': resolve(id), 'parent_id': parentId});
    _changed();
  }

  void archiveProject(String id, {bool archived = true}) {
    _enqueue(archived ? 'project_archive' : 'project_unarchive', {
      'id': resolve(id),
    });
    _changed();
  }

  void deleteProject(String id) {
    _enqueue('project_delete', {'id': resolve(id)});
    _changed();
  }

  /// Puts a project inside [parent], or at the top level, right behind
  /// [after] or, without it, first.
  void placeProject(String id, {String? parent, String? after}) {
    final moved = project(id);
    if (moved == null) return;
    // As they are shown: a project whose parent is missing is at the top.
    final siblings = [
      for (final p in projects)
        if (!p.isInbox &&
            p.workspaceId == null &&
            p.id != moved.id &&
            project(p.parentId)?.id == parent)
          p,
    ];
    final at = siblings.indexWhere((p) => p.id == after) + 1;
    siblings.insert(at, moved);
    if (project(moved.parentId)?.id != parent) {
      _enqueue('project_move', {'id': moved.id, 'parent_id': parent});
    }
    final keys = [
      for (final p in siblings) p.orderKey.isEmpty ? null : p.orderKey,
    ];
    for (final e in orderKeysFor(keys, at).entries) {
      _enqueue('project_update', {
        'id': siblings[e.key].id,
        'order_key': e.value,
      });
    }
    _changed();
  }

  String addSection(String projectId, String name) {
    final id = isLocalId(projectId) ? '$localPrefix${newUuid()}' : newUuid();
    _enqueue('section_add', {
      'name': name,
      'project_id': projectId,
    }, tempId: id);
    _changed();
    return id;
  }

  void updateSection(String id, Json changes) {
    _enqueue('section_update', {'id': resolve(id), ...changes});
    _changed();
  }

  void deleteSection(String id) {
    _enqueue('section_delete', {'id': resolve(id)});
    _changed();
  }

  void archiveSection(String id) {
    _enqueue('section_archive', {'id': resolve(id)});
    _changed();
  }

  String addLabel(String name, {String color = 'charcoal'}) {
    final id = newUuid();
    _enqueue('label_add', {'name': name, 'color': color}, tempId: id);
    _changed();
    return id;
  }

  void updateLabel(String id, Json changes) {
    _enqueue('label_update', {'id': resolve(id), ...changes});
    _changed();
  }

  void deleteLabel(String id) {
    _enqueue('label_delete', {'id': resolve(id)});
    _changed();
  }

  String addFilter(
    String name,
    String query, {
    String color = 'charcoal',
    bool favorite = false,
  }) {
    final id = filterLimitReached ? '$localPrefix${newUuid()}' : newUuid();
    _enqueue('filter_add', {
      'name': name,
      'query': query,
      'color': color,
      if (favorite) 'is_favorite': true,
    }, tempId: id);
    _changed();
    return id;
  }

  void updateFilter(String id, Json changes) {
    _enqueue('filter_update', {'id': resolve(id), ...changes});
    _changed();
  }

  void deleteFilter(String id) {
    _enqueue('filter_delete', {'id': resolve(id)});
    _changed();
  }

  // --------------------------------------------------- comments, reminders

  void addComment({
    String? taskId,
    String? projectId,
    required String content,
    Json? attachment,
  }) {
    _enqueue(
      taskId != null ? 'note_add' : 'project_note_add',
      {
        if (taskId != null)
          'item_id': resolve(taskId)
        else
          'project_id': resolve(projectId!),
        'content': content,
        'file_attachment': ?attachment,
      },
      tempId: newUuid(),
      fx: {'posted_at': clock().toUtc().toIso8601String()},
    );
    _changed();
  }

  void updateComment(Comment comment, String content) {
    _enqueue(comment.taskId != null ? 'note_update' : 'project_note_update', {
      'id': comment.id,
      'content': content,
    });
    _changed();
  }

  void deleteComment(Comment comment) {
    _enqueue(comment.taskId != null ? 'note_delete' : 'project_note_delete', {
      'id': comment.id,
    });
    _changed();
  }

  /// The free plan only stores reminders at the due time itself.
  bool cloudReminder(ReminderSpec spec) =>
      can('reminders') || (spec.minutes == 0 && can('reminders_at_due'));

  void addReminder(String taskId, ReminderSpec spec) {
    final id = resolve(taskId);
    final cloud = cloudReminder(spec);
    _enqueue('reminder_add', {
      'item_id': id,
      if (spec.minutes != null) ...{
        'type': 'relative',
        'minute_offset': spec.minutes,
      } else ...{
        'type': 'absolute',
        'due': {'date': isoDateTime(spec.at!)},
      },
    }, tempId: cloud ? newUuid() : '$localPrefix${newUuid()}');
    _changed();
  }

  void addLocationReminder(
    String taskId, {
    required String name,
    required double latitude,
    required double longitude,
    required bool onEnter,
    int radius = 100,
  }) {
    _enqueue('reminder_add', {
      'item_id': resolve(taskId),
      'type': 'location',
      'name': name,
      'loc_lat': '$latitude',
      'loc_long': '$longitude',
      'loc_trigger': onEnter ? 'on_enter' : 'on_leave',
      'radius': radius,
    }, tempId: can('reminders') ? newUuid() : '$localPrefix${newUuid()}');
    _changed();
  }

  void deleteReminder(String id) {
    _enqueue('reminder_delete', {'id': resolve(id)});
    _changed();
  }

  void updateGoals({int? daily, int? weekly}) {
    _enqueue('update_goals', {'daily_goal': ?daily, 'weekly_goal': ?weekly});
    _changed();
  }

  void shareProject(String projectId, String email) {
    _enqueue('share_project', {
      'project_id': resolve(projectId),
      'email': email,
    });
    _changed();
  }
}
