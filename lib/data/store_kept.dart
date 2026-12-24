part of 'store.dart';

/// Signing out of Todoist keeps its entries on the device.
///
/// They are told apart from the user's own by their ids, so they can be removed
/// together and are not added a second time after signing in again. What
/// changes in the meantime is noted per entry in `left`; signing in then sends
/// the current state of just those parts.
extension StoreKept on AppStore {
  /// What the app still needs to know about the account.
  static const _known = [
    'id',
    'inbox_project_id',
    'date_format',
    'time_format',
    'start_day',
    'next_week',
    'weekend_start_day',
    'daily_goal',
    'weekly_goal',
  ];

  /// Command prefixes. The longer one first where one begins another.
  static const _kinds = {
    'project_note': 'project_notes',
    'project': 'projects',
    'section': 'sections',
    'label': 'labels',
    'filter': 'filters',
    'item': 'items',
    'note': 'notes',
    'reminder': 'reminders',
  };

  Json? get _left => _state['left'] as Json?;

  /// Whether the user signed out of Todoist and uses the app without it.
  bool get isSignedOut => isLocal && _left != null;

  Future<void> signOut() async {
    _syncTimer?.cancel();
    if (_inFlight.isNotEmpty) {
      // The answer on its way says which new tasks Todoist has already.
      await _running?.timeout(const Duration(seconds: 5), onTimeout: () {});
      _syncTimer?.cancel();
    }
    _api?.close();
    _api = null;
    final old = _state;
    _state = {
      ...AppStore._blank(),
      for (final key in const [
        ...AppStore._entityTypes,
        'overlay',
        'day_keys',
        'completed',
        'aliases',
        'collaborators',
        'settings',
        'modules',
      ])
        key: old[key],
      'mode': 'local',
      'user': <String, dynamic>{
        for (final key in _known) key: ?(old['user'] as Map)[key],
      },
      'left': <String, dynamic>{
        'account': (old['user'] as Map)['id'],
        'changes': <String, dynamic>{},
      },
    };
    for (final c in old['queue'] as List) {
      _note((c as Map).cast());
    }
    phase = SyncPhase.idle;
    _changed();
    await saveNow();
  }

  // --------------------------------------------------------------- changes

  void _noteChange(String type, Object? id, Iterable<String> parts) {
    // The user's own entries are sent whole.
    if (id is! String || isOwnId(id)) return;
    final changes = (_left!['changes'] as Map).cast<String, dynamic>();
    final entries = (changes[type] ??= <String, dynamic>{}) as Map;
    entries[id] = {...?(entries[id] as List?), ...parts}.toList();
  }

  /// Notes what [command] changes. Must run before it is applied.
  void _note(Json command) {
    final name = command['type'] as String;
    final kind = _kinds.keys.where((k) => name.startsWith('${k}_')).firstOrNull;
    if (kind == null) return;
    final type = _kinds[kind]!;
    final args = command['args'] as Json;
    final id = args['id'] as String?;
    switch (name.substring(kind.length + 1)) {
      case 'update':
        _noteChange(type, id, args.keys.where((k) => k != 'id'));
      case 'move':
        _noteChange(type, id, const ['place']);
      case 'reorder':
        for (final entry in args[type] as List) {
          _noteChange(type, (entry as Map)['id'], const ['order']);
        }
      case 'archive' || 'unarchive':
        _noteChange(type, id, const ['archive']);
      case 'update_date_complete':
        _noteChange(type, id, const ['due']);
      case 'close' || 'complete':
        // A repeating task only moves on to its next date.
        final repeats = (command['fx'] as Map?)?['due'] != null;
        for (final task in [id!, if (!repeats) ..._descendants(id)]) {
          _noteChange(type, task, [repeats ? 'due' : 'close']);
        }
      case 'uncomplete':
        _noteChange(type, id, const ['reopen']);
      case 'delete':
        for (final e in [id!, if (type == 'items') ..._descendants(id)]) {
          _noteChange(type, e, const ['delete']);
        }
    }
  }

  /// Sends what was changed on [own], a copy kept after signing out, to the
  /// entries that are still in Todoist. What was removed there stays removed.
  void _sendNoted(Json own) {
    final changes = (own['left'] as Map)['changes'] as Map;
    for (final MapEntry(key: kind, value: type) in _kinds.entries) {
      final order = <Json>[];
      for (final e in ((changes[type] as Map?) ?? const {}).entries) {
        final id = e.key as String;
        final parts = {...(e.value as List).cast<String>()};
        final mine = (own[type] as Map)[id] as Map?;
        Map? theirs() => _map(type)[id] as Map?;

        if (mine == null) {
          if (theirs() == null) continue;
          if (parts.contains('delete')) {
            _enqueue('${kind}_delete', {'id': id});
          } else if (parts.contains('close')) {
            final done = (own['completed'] as Map)[id] as Map?;
            _enqueue(
              'item_close',
              {'id': id},
              fx: {'completed_at': ?done?['completed_at']},
            );
          } else if (parts.contains('archive')) {
            _enqueue('${kind}_archive', {'id': id});
          }
          continue;
        }
        if (type == 'items' && parts.contains('reopen') && theirs() == null) {
          _enqueue('item_uncomplete', {'id': id}, fx: {'item': mine});
        }
        if (type == 'projects' && parts.contains('archive')) {
          // Todoist only reports projects that are not archived.
          final away = mine['is_archived'] == true;
          if (away == (theirs() != null)) {
            _enqueue(away ? 'project_archive' : 'project_unarchive', {
              'id': id,
            });
          }
        }
        if (theirs() == null) continue;
        // First, because an order key counts where the entry is.
        if (parts.contains('place')) _sendPlace(type, id, mine);
        final fields = parts.difference(const {
          'delete',
          'close',
          'reopen',
          'archive',
          'place',
          'order',
        });
        if (fields.isNotEmpty) {
          _enqueue('${kind}_update', {
            'id': id,
            for (final f in fields) f: mine[f],
          });
        }
        if (parts.contains('order')) {
          final key = type == 'sections' ? 'section_order' : 'child_order';
          order.add({'id': id, key: mine[key]});
        }
      }
      if (order.isNotEmpty) _enqueue('${kind}_reorder', {type: order});
    }
  }

  void _sendPlace(String type, String id, Map mine) {
    if (type == 'projects') {
      final parent = mine['parent_id'] as String?;
      if (parent == null || _exists('projects', parent)) {
        _enqueue('project_move', {
          'id': id,
          'parent_id': parent == null ? null : resolve(parent),
        });
      }
      return;
    }
    for (final (key, target) in const [
      ('parent_id', 'items'),
      ('section_id', 'sections'),
      ('project_id', 'projects'),
    ]) {
      final to = mine[key] as String?;
      if (to == null || !_exists(target, to)) continue;
      _enqueue('item_move', {'id': id, key: resolve(to)});
      return;
    }
  }

  bool _exists(String type, Object? id) =>
      id is String && _map(type).containsKey(resolve(id));

  // --------------------------------------------------------------- removal

  /// What [removeTodoist] takes away, by type. Projects, sections and labels
  /// the user's own tasks are in stay, and so does the Inbox.
  Map<String, Set<String>> get _fromTodoist => _memo('from_todoist', () {
    final out = {
      for (final type in [...AppStore._entityTypes, 'completed'])
        type: {
          for (final id in _map(type).keys)
            if (!isOwnId(id)) id,
        },
    };
    final projects = _map('projects').cast<String, Json>();
    void keepProject(Object? id) {
      // Upwards, so nothing kept is left without its parent.
      for (var p = id; p is String && out['projects']!.remove(p);) {
        p = projects[p]?['parent_id'];
      }
    }

    void keepSection(Object? id) {
      if (out['sections']!.remove(id)) {
        keepProject((_map('sections')[id] as Json)['project_id']);
      }
    }

    for (final e in projects.entries) {
      if (e.value['inbox_project'] == true) out['projects']!.remove(e.key);
      if (isOwnId(e.key)) keepProject(e.value['parent_id']);
    }
    for (final e in _map('sections').entries) {
      if (isOwnId(e.key)) keepProject((e.value as Json)['project_id']);
    }
    final labels = <Object?>{};
    for (final e in _map('items').entries) {
      if (!isOwnId(e.key)) continue;
      for (final place in [e.value as Json, ?(_overlay[e.key] as Json?)]) {
        keepProject(place['project_id']);
        keepSection(place['section_id']);
      }
      labels.addAll(((e.value as Json)['labels'] as List?) ?? const []);
    }
    out['labels']!.removeWhere(
      (id) => labels.contains((_map('labels')[id] as Json)['name']),
    );
    // Comments and reminders go with what they belong to.
    for (final (type, key, home) in const [
      ('notes', 'item_id', 'items'),
      ('reminders', 'item_id', 'items'),
      ('project_notes', 'project_id', 'projects'),
    ]) {
      for (final e in _map(type).entries) {
        final gone = out[home]!.contains((e.value as Json)[key]);
        if (gone) out[type]!.add(e.key);
      }
    }
    return out;
  });

  /// Whether anything from Todoist is left to remove.
  bool get hasTodoistData =>
      isSignedOut && _fromTodoist.values.any((ids) => ids.isNotEmpty);

  /// The open tasks among it.
  int get todoistTaskCount => _fromTodoist['items']!.length;

  /// Whether signing in again would send changes to Todoist's entries.
  bool get hasUnsentChanges =>
      isSignedOut && (_left!['changes'] as Map).isNotEmpty;

  /// Removes what came from Todoist and keeps the user's own entries. Returns
  /// the ids of the tasks.
  Set<String> removeTodoist() {
    if (!isSignedOut) return const {};
    // A sync under way would take the missing tasks for deleted ones.
    generation++;
    final gone = _fromTodoist;
    final tasks = gone['items']!;
    for (final MapEntry(key: type, value: ids) in gone.entries) {
      _map(type).removeWhere((id, _) => ids.contains(id));
    }
    for (final raw in _map('items').values) {
      final item = raw as Json;
      if (tasks.contains(item['parent_id'])) item['parent_id'] = null;
    }
    for (final key in ['overlay', 'day_keys']) {
      _map(key).removeWhere((id, _) => tasks.contains(id));
    }
    _left!['changes'] = <String, dynamic>{};
    _state['collaborators'] = <String, dynamic>{};
    _changed();
    return tasks;
  }
}
