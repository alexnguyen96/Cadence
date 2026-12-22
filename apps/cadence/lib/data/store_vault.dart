part of 'store.dart';

/// End-to-end encryption for what Todoist stores.
///
/// Texts are locked just before a command leaves the device and opened as soon
/// as they arrive, so the rest of the app, the local copy and the waiting
/// queue only ever deal with readable text.
///
/// `_text` on an entity remembers how Todoist holds it: `sealed`, `plain`,
/// `mixed`, or `shut` when this device does not have the right key.
extension StoreVault on AppStore {
  static const _fields = {
    'items': ['content', 'description'],
    'notes': ['content'],
    'project_notes': ['content'],
    'sections': ['name', 'description'],
    'projects': ['name', 'description'],
  };

  static const _commands = {
    'items': 'item',
    'notes': 'note',
    'project_notes': 'project_note',
    'sections': 'section',
    'projects': 'project',
  };

  /// What stands in for a text this device cannot open.
  static const shutText = 'Locked text';

  bool get isVaultOn => setting<bool>('lock_todoist') == true && vault != null;

  /// Texts locked with a key this device does not have.
  int get shutCount => _memo('shut', () {
    var count = 0;
    for (final type in _fields.keys) {
      for (final e in _map(type).values) {
        if ((e as Json)['_text'] == 'shut') count++;
      }
    }
    return count;
  });

  /// How many entries Todoist holds locked and readable. Shared projects are
  /// left out, because they are never locked.
  ({int sealed, int plain, int shared}) get vaultCounts => _memo('vault', () {
    var sealed = 0;
    var plain = 0;
    var shared = 0;
    for (final type in _fields.keys) {
      for (final raw in _map(type).values) {
        final e = raw as Json;
        if (isLocalId(e['id'] as String?) || e['inbox_project'] == true) {
          continue;
        }
        if (_isShared(type, e)) {
          shared++;
        } else if (e['_text'] == 'sealed') {
          sealed++;
        } else if (e['_text'] != null) {
          plain++;
        }
      }
    }
    return (sealed: sealed, plain: plain, shared: shared);
  });

  /// Titles are capped by Todoist; a project name has no documented limit, so
  /// this stays at the one its apps enforce.
  static int _limit(String type, String field) => switch ((type, field)) {
    ('projects', 'name') => 120,
    ('items', 'content') || ('sections', 'name') => 2048,
    ('notes' || 'project_notes', _) => 15000,
    _ => 16383,
  };

  static int _block(String type, String field) =>
      type == 'projects' && field == 'name' ? 16 : 32;

  static bool _fits(String type, String field, String text) =>
      Vault.sealedLength(text, block: _block(type, field)) <=
      _limit(type, field);

  bool _isShared(String type, Json entity) {
    Json? project;
    switch (type) {
      case 'projects':
        project = entity;
      case 'notes':
        final item = _map('items')[resolve('${entity['item_id']}')];
        return item is Json && _isShared('items', item);
      default:
        final parent = entity['parent_id'] as String?;
        final section = entity['section_id'] as String?;
        final id =
            entity['project_id'] as String? ??
            (parent == null ? null : _parentProject(resolve(parent))) ??
            (section == null ? null : _sectionProject(resolve(section)));
        project = id == null ? null : _map('projects')[resolve(id)] as Json?;
    }
    return project != null &&
        (project['is_shared'] == true || project['workspace_id'] != null);
  }

  static String? _typeOf(String command) {
    for (final e in _commands.entries) {
      if (command == '${e.value}_add' || command == '${e.value}_update') {
        return e.key;
      }
    }
    return null;
  }

  /// The arguments to send, locked when they should be. Null means a text is
  /// too long to lock; sending it readable instead is never an option.
  Json? _sealArgs(Json command) {
    final args = command['args'] as Json;
    final key = vault;
    final type = _typeOf(command['type'] as String);
    if (key == null || type == null || command['readable'] == true) return args;
    final id = args['id'] as String?;
    final current = id == null ? null : _map(type)[resolve(id)] as Json?;
    if (_isShared(type, {...?current, ...args})) return args;
    if (current?['inbox_project'] == true) return args;
    final wasSealed = const {'sealed', 'mixed'}.contains(current?['_text']);
    if (!isVaultOn && !wasSealed) return args;
    final out = {...args};
    for (final field in _fields[type]!) {
      final text = args[field];
      if (text is! String || text.isEmpty) continue;
      if (!_fits(type, field, text)) return null;
      out[field] = key.seal(text, '$type.$field', block: _block(type, field));
    }
    return out;
  }

  /// Opens a freshly received entity in place.
  void _openEntity(String type, Json entity) {
    final fields = _fields[type];
    if (fields == null) return;
    var sealed = false;
    var plain = false;
    var shut = false;
    for (final field in fields) {
      final text = entity[field];
      if (text is! String || text.isEmpty) continue;
      if (!Vault.isSealed(text)) {
        plain = true;
        continue;
      }
      final clear = vault?.open(text, '$type.$field');
      clear == null ? shut = true : sealed = true;
      entity[field] = clear ?? shutText;
    }
    entity['_text'] = shut
        ? 'shut'
        : sealed && plain
        ? 'mixed'
        : sealed
        ? 'sealed'
        : plain
        ? 'plain'
        : null;
  }

  /// Reads one text from a page that names no field, such as the activity log.
  String openText(String text) {
    if (!Vault.isSealed(text)) return text;
    for (final e in _fields.entries) {
      for (final field in e.value) {
        final clear = vault?.open(text, '${e.key}.$field');
        if (clear != null) return clear;
      }
    }
    return shutText;
  }

  /// Sends again what Todoist holds in the wrong form: readable although the
  /// lock is on, for example after a task was typed in another app, or locked
  /// in a project that is now shared.
  void _alignVault() {
    if (vault == null || !isSignedIn) return;
    final waiting = {for (final c in _queue) (c['args'] as Map)['id']};
    for (final type in _fields.keys) {
      for (final e in _map(type).entries.toList()) {
        final entity = e.value as Json;
        final state = entity['_text'];
        if (state == 'sealed') _vaultTries.remove(e.key);
        if (state == null ||
            state == 'shut' ||
            isLocalId(e.key) ||
            waiting.contains(e.key) ||
            entity['inbox_project'] == true) {
          continue;
        }
        final shared = _isShared(type, entity);
        if (shared ? state == 'plain' : !isVaultOn || state == 'sealed') {
          continue;
        }
        _resend(type, entity, readable: shared);
      }
    }
  }

  void _resend(String type, Json entity, {required bool readable}) {
    final id = entity['id'] as String;
    // Todoist may keep refusing one entry; that must not loop.
    if ((_vaultTries[id] = (_vaultTries[id] ?? 0) + 1) > 3) return;
    final texts = {
      for (final field in _fields[type]!)
        if (entity[field] case final String text when text.isNotEmpty)
          field: text,
    };
    if (!readable && texts.entries.any((t) => !_fits(type, t.key, t.value))) {
      return;
    }
    _queue.add({
      'type': '${_commands[type]}_update',
      'uuid': newUuid(),
      'args': <String, dynamic>{'id': id, ...texts},
      if (readable) 'readable': true,
    });
  }

  /// Turns the lock on or off for everything already in Todoist.
  Future<void> setVaultOn(bool on) async {
    _vaultTries.clear();
    setSetting('lock_todoist', on);
    if (!isSignedIn) return;
    if (!on) {
      for (final type in _fields.keys) {
        for (final e in _map(type).values.toList()) {
          if (const {'sealed', 'mixed'}.contains((e as Json)['_text'])) {
            _resend(type, e, readable: true);
          }
        }
      }
      _changed();
    }
    // A full refresh reports how Todoist holds every entry.
    await sync(full: true);
  }

  /// Uses another key, or none, and reads everything again with it.
  Future<void> useVault(Vault? next) async {
    vault = next;
    _vaultTries.clear();
    _changed();
    await sync(full: true);
  }
}
