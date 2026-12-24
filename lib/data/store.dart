import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/date_parser.dart';
import '../core/filter_query.dart';
import '../core/models.dart';
import '../core/order_key.dart';
import '../core/quick_add.dart';
import '../core/vault.dart';
import 'storage_base.dart';
import 'todoist_api.dart';

part 'store_commands.dart';
part 'store_kept.dart';
part 'store_queries.dart';
part 'store_vault.dart';

enum SyncPhase { idle, syncing, offline, unauthorized }

/// A change Todoist refused, kept so nothing the user typed disappears.
class SyncIssue {
  const SyncIssue(this.message, this.detail, this.at);
  final String message;
  final String detail;
  final DateTime at;

  Json toJson() => {
    'message': message,
    'detail': detail,
    'at': at.toIso8601String(),
  };
  static SyncIssue fromJson(Json j) => SyncIssue(
    j['message'] as String,
    j['detail'] as String,
    DateTime.parse(j['at'] as String),
  );
}

String newUuid() {
  final random = Random.secure();
  final b = List.generate(16, (_) => random.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// The app's single source of truth.
///
/// * Every edit applies to the local copy immediately and joins a persistent
///   command queue, so the app works offline.
/// * After each server merge the commands still waiting are applied again, so
///   incoming data never undoes an edit that has not been sent.
/// * What the Todoist plan does not accept goes to [_overlay], a local layer
///   that is merged on read.
class AppStore extends ChangeNotifier {
  AppStore({
    required this.storage,
    DateTime Function()? clock,
    this.autoSync = true,
    this.saveDelay = const Duration(milliseconds: 300),
  }) : clock = clock ?? DateTime.now;

  final Storage storage;
  final DateTime Function() clock;
  final bool autoSync;
  final Duration saveDelay;

  /// How long a completion or deletion waits so it can be undone cleanly.
  static const undoWindow = Duration(seconds: 6);

  static const _entityTypes = [
    'items',
    'projects',
    'sections',
    'labels',
    'filters',
    'notes',
    'project_notes',
    'reminders',
  ];

  TodoistApi? _api;
  TodoistApi? get api => _api;
  Json _state = _blank();
  bool _loaded = false;
  bool get isLoaded => _loaded;
  SyncPhase phase = SyncPhase.idle;
  DateTime? lastSync;

  Timer? _saveTimer;
  Timer? _syncTimer;
  Future<void>? _running;
  bool _again = false;
  int _backoff = 0;
  final _inFlight = <String>{};
  final _vaultTries = <String, int>{};

  /// The key for locked text, if this device has one. Set before [load].
  Vault? vault;

  /// Called when a temporary id becomes a real one, for other id holders.
  final remapListeners = <void Function(String from, String to)>[];

  static Json _blank() => {
    'version': 1,
    'mode': 'signed_out',
    'sync_token': '*',
    for (final type in _entityTypes) type: <String, dynamic>{},
    'overlay': <String, dynamic>{},
    'day_keys': <String, dynamic>{},
    'completed': <String, dynamic>{},
    'queue': <dynamic>[],
    'issues': <dynamic>[],
    'aliases': <String, dynamic>{},
    'user': <String, dynamic>{},
    'limits': <String, dynamic>{},
    'stats': <String, dynamic>{},
    'collaborators': <String, dynamic>{},
    'settings': <String, dynamic>{},
    'modules': <String, dynamic>{},
  };

  String get mode => _state['mode'] as String;
  bool get isSignedIn => mode == 'todoist';
  bool get isDemo => mode == 'demo';

  /// Tasks kept on this device only, without a Todoist account.
  bool get isLocal => mode == 'local';

  Json _map(String key) => _state[key] as Json;
  Json get _overlay => _map('overlay');
  List<Json> get _queue => (_state['queue'] as List).cast<Json>();
  int get pendingCount => _queue.length;
  List<SyncIssue> get issues => [
    for (final j in _state['issues'] as List)
      SyncIssue.fromJson((j as Map).cast()),
  ];

  void clearIssues() {
    _state['issues'] = <dynamic>[];
    _changed();
  }

  // ------------------------------------------------------------- lifecycle

  Future<void> load() async {
    final text = await storage.read('state');
    if (text != null) {
      try {
        final decoded = (jsonDecode(text) as Map).cast<String, dynamic>();
        _state = {..._blank(), ...decoded};
      } on FormatException {
        // Keep the unreadable file for recovery and start again from Todoist.
        await storage.write('state-damaged', text);
      }
    }
    _loaded = true;
    _invalidate();
    notifyListeners();
  }

  /// Uses [token] from now on. [mode] data from the demo is discarded.
  void attach(TodoistApi api) {
    _api?.close();
    _api = api;
    if (mode != 'todoist') {
      generation++;
      _state = _blank()
        ..['settings'] = _state['settings']
        ..['mode'] = 'todoist';
      _changed();
    }
    phase = SyncPhase.idle;
  }

  /// Verifies the token by syncing before any existing data is replaced.
  ///
  /// Tasks kept without an account move into the Todoist account.
  Future<void> signIn(TodoistApi api) async {
    final data = await api.sync(syncToken: '*');
    // Signing in again must not mix two accounts, or send one's waiting
    // changes to the other.
    final before = isSignedIn || hasTodoistData ? user['id'] : null;
    final now = (data['user'] as Map?)?['id'];
    if (before != null && now != null && before != now) {
      throw TodoistFailure(
        isSignedIn
            ? 'This is a different Todoist account. Sign out first to switch.'
            : 'The tasks here come from a different Todoist account. Remove '
                  'them under App settings first.',
      );
    }
    final own = isLocal ? _state : null;
    attach(api);
    _merge(data);
    if (own != null) {
      _carryOver(own);
      if ((own['left'] as Map?)?['account'] == user['id']) _sendNoted(own);
    }
    lastSync = clock();
    _changed();
    await saveNow();
  }

  /// Leaves the account, the sample data or the tasks kept here, and deletes
  /// everything but the settings.
  Future<void> clear() async {
    _syncTimer?.cancel();
    _api?.close();
    _api = null;
    generation++;
    _state = _blank()..['settings'] = _state['settings'];
    phase = SyncPhase.idle;
    _changed();
    await saveNow();
  }

  /// Starts an account that only exists on this device.
  void startLocal() {
    generation++;
    _state = _blank()
      ..['settings'] = _state['settings']
      ..['mode'] = 'local'
      ..['projects'] = <String, dynamic>{
        'inbox': <String, dynamic>{
          'id': 'inbox',
          'name': 'Inbox',
          'inbox_project': true,
          'child_order': 0,
        },
      };
    _changed();
  }

  void startDemo(Json seed) {
    // Through JSON, so nested maps have the same loose types as loaded state.
    final data = (jsonDecode(jsonEncode(seed)) as Map).cast<String, dynamic>();
    generation++;
    _state = {..._blank(), ...data, 'mode': 'demo'};
    _changed();
  }

  /// Everything that lives only on this device, for a manual backup. Without
  /// a Todoist account that is all there is.
  Json exportLocal() => {
    'version': 1,
    'mode': mode,
    'exported_at': clock().toIso8601String(),
    'overlay': _overlay,
    'modules': _state['modules'],
    'settings': _state['settings'],
    for (final type in _entityTypes)
      type: {
        for (final e in _map(type).entries)
          if (!isSignedIn || isLocalId(e.key)) e.key: e.value,
      },
    if (!isSignedIn) 'completed': _state['completed'],
    'left': ?_left,
  };

  void importLocal(Json backup) {
    if (backup['version'] != 1) {
      throw const FormatException('This is not a Cadence backup');
    }
    if (isSignedIn && backup['mode'] == 'local') {
      _carryOver(backup);
      _changed();
      return;
    }
    if (backup['left'] case final Map left) {
      if (hasTodoistData && _left!['account'] != left['account']) {
        throw const FormatException(
          'This backup holds tasks from a different Todoist account',
        );
      }
      if (isLocal) _state['left'] ??= left;
    }
    for (final type in [
      ..._entityTypes,
      'overlay',
      'modules',
      'settings',
      'completed',
    ]) {
      final incoming = backup[type];
      if (incoming is Map) _map(type).addAll(incoming.cast());
    }
    _changed();
  }

  void _changed() {
    _invalidate();
    notifyListeners();
    _saveTimer?.cancel();
    if (saveDelay == Duration.zero) return;
    _saveTimer = Timer(saveDelay, () => unawaited(saveNow()));
  }

  Future<void> saveNow() {
    _saveTimer?.cancel();
    return storage.write('state', jsonEncode(_state));
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _syncTimer?.cancel();
    _api?.close();
    super.dispose();
  }

  // ------------------------------------------------- settings and modules

  T? setting<T>(String key) => _map('settings')[key] as T?;
  void setSetting(String key, Object? value) {
    _map('settings')[key] = value;
    _changed();
  }

  /// Storage for features Todoist has no equivalent for (focus, habits, ...).
  Json module(String name) =>
      ((_map('modules')[name] ??= <String, dynamic>{}) as Map).cast();
  void saveModule(String name, Json value) {
    _map('modules')[name] = value;
    _changed();
  }

  // ------------------------------------------------------------------ plan

  Json get user => _map('user');
  Json get limits => _map('limits');
  Json get stats => _map('stats');

  /// Whether Todoist stores this feature for the current plan. Without an
  /// account there is no plan, so everything is accepted.
  bool can(String feature) => !isSignedIn || limits[feature] == true;
  String get planName => isDemo
      ? 'Sample data'
      : isLocal
      ? 'No account'
      : user['is_premium'] == true
      ? 'Todoist Pro'
      : 'Todoist Free';

  String get inboxId =>
      user['inbox_project_id'] as String? ??
      projects.where((p) => p.isInbox).firstOrNull?.id ??
      'inbox';

  // ------------------------------------------------------------------ sync

  void _schedule([Duration delay = const Duration(milliseconds: 700)]) {
    if (!autoSync || !isSignedIn || _api == null) return;
    _syncTimer?.cancel();
    _syncTimer = Timer(delay, () => unawaited(sync()));
  }

  /// Sends waiting commands and pulls changes. Concurrent calls share a run.
  Future<void> sync({bool full = false}) {
    if (_api == null || !isSignedIn) return Future.value();
    if (full) _state['sync_token'] = '*';
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _syncLoop().whenComplete(() => _running = null);
  }

  Future<void> _syncLoop() async {
    phase = SyncPhase.syncing;
    notifyListeners();
    try {
      var rounds = 0;
      do {
        _again = false;
        await _syncOnce();
      } while ((_again || _ready().isNotEmpty) && ++rounds < 20);
      _backoff = 0;
      phase = SyncPhase.idle;
      lastSync = clock();
      // Held commands become ready once their undo window closes.
      if (_queue.isNotEmpty) _schedule(undoWindow);
    } on TodoistUnauthorized {
      phase = SyncPhase.unauthorized;
    } on TodoistBusy catch (e) {
      phase = SyncPhase.offline;
      _schedule(e.retryAfter);
    } on TodoistException {
      phase = SyncPhase.offline;
      _backoff = min(_backoff + 1, 6);
      _schedule(Duration(seconds: 5 * (1 << _backoff)));
    } finally {
      if (_api == null) phase = SyncPhase.idle;
      _inFlight.clear();
      _changed();
    }
  }

  List<Json> _ready() {
    final now = clock().millisecondsSinceEpoch;
    return _queue
        .where((c) => ((c['hold'] as num?) ?? 0) <= now)
        .take(100)
        .toList();
  }

  Future<void> _syncOnce() async {
    final batch = <Json>[];
    final sealed = <Object?, Json>{};
    final tooLong = <Json>[];
    for (final c in _ready()) {
      final args = _sealArgs(c);
      if (args == null) {
        tooLong.add(c);
      } else {
        batch.add(c);
        sealed[c['uuid']] = args;
      }
    }
    if (tooLong.isNotEmpty) _refuseLong(tooLong);
    _inFlight.addAll(batch.map((c) => c['uuid'] as String));
    final api = _api!;
    final data = await api.sync(
      syncToken: _state['sync_token'] as String,
      commands: [
        for (final c in batch)
          {
            'type': c['type'],
            'uuid': c['uuid'],
            'args': sealed[c['uuid']],
            if (c['temp_id'] != null) 'temp_id': c['temp_id'],
          },
      ],
    );

    // Signed out in the meantime.
    if (!identical(api, _api)) return;

    final mapping = (data['temp_id_mapping'] as Map? ?? const {})
        .cast<String, dynamic>();
    for (final e in mapping.entries) {
      _remap(e.key, e.value as String);
    }

    final statuses = (data['sync_status'] as Map? ?? const {})
        .cast<String, dynamic>();
    final failed = <Json>[];
    _state['queue'] = [
      for (final c in _queue)
        if (!statuses.containsKey(c['uuid'])) c,
    ];
    for (final c in batch) {
      final status = statuses[c['uuid']];
      if (status is Map) failed.add({...c, 'error': status});
    }
    _handleFailures(failed);
    _merge(data);
    _inFlight.clear();
    _changed();
  }

  void _merge(Json data) {
    final full = data['full_sync'] == true;
    final token = data['sync_token'] as String?;
    // A failure during this round may have asked for a full refresh.
    if (token != null && !_needsFull) _state['sync_token'] = token;
    if (_needsFull) {
      _state['sync_token'] = '*';
      _again = true;
      _needsFull = false;
    }

    for (final type in _entityTypes) {
      final incoming = data[type];
      if (incoming is! List) continue;
      final map = full
          ? <String, dynamic>{
              for (final e in _map(type).entries)
                if (isLocalId(e.key)) e.key: e.value,
            }
          : _map(type);
      for (final raw in incoming) {
        final entity = {...(raw as Map).cast<String, dynamic>()};
        final id = entity['id'] as String;
        _openEntity(type, entity);
        final gone =
            entity['is_deleted'] == true ||
            (type == 'items' && entity['checked'] == true);
        if (gone) {
          map.remove(id);
          if (type == 'items' && entity['checked'] == true) {
            _rememberCompleted(entity);
          }
        } else {
          map[id] = entity;
          if (type == 'items') _map('completed').remove(id);
        }
      }
      _state[type] = map;
    }
    for (final (key, target) in [('user', 'user'), ('stats', 'stats')]) {
      final value = data[key];
      if (value is Map && value.isNotEmpty) {
        _state[target] = {..._map(target), ...value.cast<String, dynamic>()}
          // The profile echoes the API token; it belongs in the keychain only.
          ..remove('token');
      }
    }
    final limits = data['user_plan_limits'];
    if (limits is Map && limits['current'] is Map) {
      _state['limits'] = (limits['current'] as Map).cast<String, dynamic>();
    }
    for (final raw in data['collaborators'] as List? ?? const []) {
      final person = (raw as Map).cast<String, dynamic>();
      _map('collaborators')['${person['id']}'] = person;
    }
    final orders = data['user_item_orders'] as List?;
    if (full && orders != null) {
      // Places Todoist does not know, such as refused ones, go as well.
      _map('day_keys').removeWhere((id, _) => !isLocalId(id));
    }
    for (final raw in orders ?? const []) {
      final order = (raw as Map).cast<String, dynamic>();
      if (order['scope'] != 'day') continue;
      final id = '${order['item_id']}';
      if (order['is_deleted'] == true || order['order_key'] == null) {
        _map('day_keys').remove(id);
      } else {
        _map('day_keys')[id] = order['order_key'];
      }
    }
    if (full) {
      final waiting = {for (final c in _queue) c['temp_id']};
      _overlay.removeWhere(
        (id, _) =>
            !_map('items').containsKey(id) &&
            !_map('completed').containsKey(id) &&
            !waiting.contains(id),
      );
    }
    // Edits still waiting win over what just arrived.
    for (final c in _queue) {
      _apply(c);
    }
    _invalidate();
    _promoteLocal();
    _alignVault();
  }

  bool _needsFull = false;

  void _handleFailures(List<Json> failed) {
    for (final c in failed) {
      final error = (c.remove('error') as Map).cast<String, dynamic>();
      final tag = error['error_tag'] as String? ?? '';
      final code = (error['http_code'] as num?)?.toInt() ?? 400;
      final attempts = ((c['attempts'] as num?) ?? 0).toInt() + 1;
      if ((code == 429 || code >= 500) && attempts < 6) {
        _queue.add({...c, 'attempts': attempts});
        continue;
      }

      // It pointed at something that turned out to live only on this device.
      final args = (c['args'] as Map).cast<String, dynamic>();
      final refs = ['project_id', 'section_id', 'parent_id', 'item_id', 'id'];
      final resolved = {
        for (final e in args.entries)
          e.key: refs.contains(e.key) && e.value is String
              ? resolve(e.value as String)
              : e.value,
      };
      if (refs.any((r) => isLocalId(resolved[r] as String?))) {
        final rerouted = _reroute({...c, 'args': resolved, 'uuid': newUuid()});
        if (rerouted != null) _queue.add(rerouted);
        continue;
      }

      // Or at something that is itself being sent again.
      final waiting = {for (final q in _queue) ?q['temp_id']};
      if (attempts < 6 && refs.any((r) => waiting.contains(resolved[r]))) {
        _queue.add({
          ...c,
          'args': resolved,
          'uuid': newUuid(),
          'attempts': attempts,
        });
        continue;
      }

      final message =
          (error['error_extra'] as Map?)?['explanation'] as String? ??
          error['error'] as String? ??
          'Todoist refused a change';
      final temp = c['temp_id'] as String?;
      final limit = tag == 'PREMIUM_ONLY' || tag.startsWith('MAX_');
      if (temp != null) {
        // Never drop something the user created.
        _remap(temp, '$localPrefix$temp');
        _addIssue(
          limit
              ? 'Kept on this device: $message'
              : 'Todoist refused a new entry: $message',
          _describe(c),
        );
      } else if (tag != 'ITEM_NOT_FOUND' && tag != 'NOT_FOUND') {
        _addIssue('A change was not accepted: $message', _describe(c));
        _needsFull = true;
      } else {
        _needsFull = true;
      }
    }
    // Commands still waiting may refer to an entry that just became local.
    if (failed.isNotEmpty) {
      _state['queue'] = [for (final c in _queue) ?_reroute(c)];
    }
  }

  /// A locked text is longer than the original, so a very long one may not fit
  /// into Todoist's field. It stays here rather than going up readable.
  void _refuseLong(List<Json> commands) {
    final uuids = {for (final c in commands) c['uuid']};
    _state['queue'] = [
      for (final c in _queue)
        if (!uuids.contains(c['uuid'])) c,
    ];
    for (final c in commands) {
      final args = c['args'] as Map;
      final temp = c['temp_id'] as String?;
      if (temp != null) _remap(temp, '$localPrefix$temp');
      _addIssue(
        temp != null
            ? 'Kept on this device: too long to lock'
            : 'Not sent to Todoist: too long to lock. Here is your text.',
        [
          for (final key in const ['content', 'name', 'description'])
            ?args[key],
        ].join('\n\n'),
      );
      if (temp == null) _needsFull = true;
    }
    _state['queue'] = [for (final c in _queue) ?_reroute(c)];
  }

  void _addIssue(String message, String detail) {
    final list = _state['issues'] as List;
    list.insert(0, SyncIssue(message, detail, clock()).toJson());
    if (list.length > 50) list.removeLast();
  }

  String _describe(Json c) {
    final args = (c['args'] as Map).cast<String, dynamic>();
    final id = args['id'] as String?;
    return args['content'] as String? ??
        args['name'] as String? ??
        (id == null ? null : _map('items')[resolve(id)]?['content']) ??
        (c['type'] as String).replaceAll('_', ' ');
  }

  /// Follows a temporary id to the one Todoist assigned.
  String resolve(String id) {
    var current = id;
    for (var i = 0; i < 4; i++) {
      final next = _map('aliases')[current] as String?;
      if (next == null) return current;
      current = next;
    }
    return current;
  }

  void _remap(String from, String to) {
    if (from == to) return;
    _map('aliases')[from] = to;
    for (final type in _entityTypes) {
      final map = _map(type);
      final entity = map.remove(from);
      if (entity != null) {
        map[to] = <String, dynamic>{...entity as Json, 'id': to};
      }
      for (final value in map.values) {
        final e = value as Map;
        for (final key in const [
          'project_id',
          'section_id',
          'parent_id',
          'item_id',
        ]) {
          if (e[key] == from) e[key] = to;
        }
      }
    }
    for (final key in ['overlay', 'day_keys', 'completed']) {
      final map = _map(key);
      final value = map.remove(from);
      if (value != null) map[to] = value;
    }
    for (final value in _overlay.values) {
      final o = value as Map;
      for (final key in const ['project_id', 'section_id']) {
        if (o[key] == from) o[key] = to;
      }
      final blocked = o['blocked_by'];
      if (blocked is List && blocked.contains(from)) {
        o['blocked_by'] = [for (final b in blocked) b == from ? to : b];
      }
    }
    // Commands already sent keep their arguments; waiting ones follow the id.
    for (final c in _queue) {
      final args = c['args'] as Map;
      for (final key in args.keys.toList()) {
        if (args[key] == from) args[key] = to;
      }
    }
    for (final listener in remapListeners) {
      listener(from, to);
    }
  }

  /// Recreates the entries of an account-free copy in Todoist.
  ///
  /// Those that came from this account are there already, so for them only
  /// the changes are sent.
  void _carryOver(Json own) {
    final isBack =
        own['left'] != null && (own['left'] as Map)['account'] == user['id'];
    bool isThere(Object? id) => isBack && id is String && !isOwnId(id);
    Iterable<Json> all(String type) =>
        ((own[type] as Map?) ?? const {}).values.map((e) => {...(e as Map)});
    int depth(Json e, Map<Object?, Json> byId) {
      var level = 0;
      var parent = byId[e['parent_id']];
      while (parent != null && level < 20) {
        level++;
        parent = byId[parent['parent_id']];
      }
      return level;
    }

    List<Json> parentsFirst(String type) {
      final byId = {for (final e in all(type)) e['id']: e};
      return byId.values.toList()..sort((a, b) {
        final level = depth(a, byId).compareTo(depth(b, byId));
        String key(Json e) => e['order_key'] as String? ?? '';
        int order(Json e) => (e['child_order'] as num?)?.toInt() ?? 0;
        return level != 0
            ? level
            : StoreQueries.compareOrder(key(a), key(b), order(a), order(b));
      });
    }

    void add(
      String command,
      Json entity,
      List<String> keys, {
      bool local = false,
    }) {
      final id = entity['id'] as String;
      if (isThere(id) || resolve(id) != id) return;
      final temp = local && !isLocalId(id) ? '$localPrefix$id' : id;
      if (temp != id) _map('aliases')[id] = temp;
      _enqueue(command, {
        for (final key in keys)
          if (entity[key] != null)
            key: key.endsWith('_id') && entity[key] is String
                ? resolve(entity[key] as String)
                : entity[key],
      }, tempId: temp);
    }

    for (final e in ((own['overlay'] as Map?) ?? const {}).entries) {
      _overlay.putIfAbsent('${e.key}', () => e.value);
    }
    _map('modules').addAll(((own['modules'] as Map?) ?? const {}).cast());
    for (final e in ((own['completed'] as Map?) ?? const {}).entries) {
      // Opened again in Todoist, perhaps.
      if (!_exists('items', e.key)) _map('completed')['${e.key}'] = e.value;
    }
    // Ids from before Todoist named an entry, still used by focus sessions.
    if (isBack) {
      _map('aliases').addAll(((own['aliases'] as Map?) ?? const {}).cast());
    }

    final inboxes = {
      for (final p in all('projects'))
        if (p['inbox_project'] == true) p['id'],
    };
    for (final p in parentsFirst('projects')) {
      if (inboxes.contains(p['id'])) continue;
      add('project_add', p, const [
        'name',
        'color',
        'parent_id',
        'is_favorite',
        'view_style',
      ], local: projectLimitReached || isLocalId(resolve('${p['parent_id']}')));
    }
    for (final s in all('sections')) {
      if (inboxes.contains(s['project_id']) ||
          !_exists('projects', s['project_id'])) {
        s['project_id'] = inboxId;
      }
      add('section_add', s, const [
        'name',
        'project_id',
      ], local: isLocalId(resolve('${s['project_id']}')));
    }
    for (final l in all('labels')) {
      if (labels.any((x) => x.name == l['name'])) continue;
      add('label_add', l, const ['name', 'color', 'is_favorite']);
    }
    for (final f in all('filters')) {
      add('filter_add', f, const [
        'name',
        'query',
        'color',
        'is_favorite',
      ], local: filterLimitReached);
    }
    for (final t in parentsFirst('items')) {
      // A place that is gone from Todoist by now leaves the Inbox.
      if (!_exists('sections', t['section_id'])) t.remove('section_id');
      if (inboxes.contains(t['project_id']) ||
          !_exists('projects', t['project_id'])) {
        t.remove('project_id');
      }
      if (_exists('items', t['parent_id'])) {
        t
          ..remove('project_id')
          ..remove('section_id');
      } else {
        t.remove('parent_id');
      }
      add('item_add', t, const [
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
        'child_order',
      ]);
    }
    for (final n in all('notes')) {
      if (!_exists('items', n['item_id'])) continue;
      add('note_add', n, const ['item_id', 'content']);
    }
    for (final n in all('project_notes')) {
      if (inboxes.contains(n['project_id'])) n['project_id'] = inboxId;
      if (!_exists('projects', n['project_id'])) continue;
      add('project_note_add', n, const ['project_id', 'content']);
    }
    for (final r in all('reminders')) {
      if (!_exists('items', r['item_id'])) continue;
      add(
        'reminder_add',
        r,
        const [
          'item_id',
          'type',
          'minute_offset',
          'due',
          'name',
          'loc_lat',
          'loc_long',
          'loc_trigger',
          'radius',
        ],
        local:
            !can('reminders') &&
            !(r['minute_offset'] == 0 && can('reminders_at_due')),
      );
    }
  }

  void _rememberCompleted(Json item) {
    final done = _map('completed');
    done[item['id'] as String] = item;
    if (done.length > 600) {
      final oldest = done.entries.toList()
        ..sort(
          (a, b) => '${(a.value as Map)['completed_at']}'.compareTo(
            '${(b.value as Map)['completed_at']}',
          ),
        );
      for (final e in oldest.take(done.length - 600)) {
        done.remove(e.key);
      }
    }
  }

  /// After an upgrade to a plan that stores them, sends local values up.
  void _promoteLocal() {
    if (!isSignedIn) return;
    for (final e in _overlay.entries.toList()) {
      final item = _map('items')[e.key];
      if (item == null) continue;
      final overlay = e.value as Map;
      final args = <String, dynamic>{};
      for (final (field, feature) in [
        ('deadline', 'deadlines'),
        ('duration', 'durations'),
      ]) {
        if (overlay[field] != null && can(feature)) {
          if ((item as Map)[field] == null) args[field] = overlay[field];
          overlay.remove(field);
        }
      }
      if (args.isNotEmpty) _enqueue('item_update', {'id': e.key, ...args});
    }
    if (can('reminders')) {
      for (final r in reminders.where((r) => r.isLocalOnly).toList()) {
        if (r.type == 'location' || !_map('items').containsKey(r.taskId)) {
          continue;
        }
        _map('reminders').remove(r.id);
        _enqueue(
          'reminder_add',
          Map.of(r.raw)..remove('id'),
          tempId: newUuid(),
        );
      }
    }
  }

  // --------------------------------------------------------------- queries

  /// Counts changes made by the user or a connected app.
  int edits = 0;

  /// Changes when the whole content is replaced, for example by signing out.
  /// A sync that started before must stop, or it would take the missing tasks
  /// for deleted ones.
  int generation = 0;

  int _revision = 0;
  int get revision => _revision;
  final _cache = <String, Object>{};
  void _invalidate() {
    _revision++;
    _cache.clear();
  }

  T _memo<T extends Object>(String key, T Function() build) =>
      (_cache[key] ??= build()) as T;
}
