import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../core/models.dart';
import '../data/storage.dart';
import '../data/store.dart';
import '../data/todoist_api.dart';
import '../focus/focus_controller.dart';
import '../integrations/apple_calendar.dart';
import '../integrations/calendar_hub.dart';
import '../integrations/notion.dart';
import 'ai.dart';
import 'demo.dart';
import 'notifier.dart';
import 'secrets.dart';
import 'sounds.dart';

/// Everything the interface needs, wired together once at launch.
class Services {
  Services({required this.storage, this.secrets = const KeychainSecrets()})
    : store = AppStore(storage: storage) {
    focus = FocusController(store);
    feedback = FocusFeedback(store);
    focus.effects = feedback;
    calendars = CalendarHub(
      store,
      secrets,
      apple: Notifier.supported ? const AppleCalendar() : null,
      openAuth: (url, scheme) =>
          FlutterWebAuth2.authenticate(url: '$url', callbackUrlScheme: scheme),
    );
    notion = NotionLink(store, secrets);
    notifier = Notifier(
      store,
      focus,
      onOpen: (payload) => opened.value = payload,
    );
  }

  final Storage storage;
  final SecretStore secrets;
  final AppStore store;
  late final FocusController focus;
  late final FocusFeedback feedback;
  late final CalendarHub calendars;
  late final NotionLink notion;
  late final Notifier notifier;

  /// The last notification payload the user tapped.
  final opened = ValueNotifier<String?>(null);

  DateTime? _seenSync;
  Timer? _bridgeTimer;

  Future<void> start() async {
    await store.load();
    if (store.isSignedIn) {
      final token = await secrets.read(Secret.todoist);
      if (token == null) {
        // The Keychain entry is gone, for example after restoring a phone.
        store.phase = SyncPhase.unauthorized;
      } else {
        store.attach(TodoistApi(token));
        unawaited(store.sync());
      }
    }
    focus.reload();
    store.addListener(_storeChanged);
    // Integrations must never keep the task list from opening.
    unawaited(_startIntegrations());
  }

  Future<void> _startIntegrations() async {
    for (final step in [notifier.start, calendars.start, notion.start]) {
      try {
        await step();
      } catch (e) {
        debugPrint('Start: $e');
      }
    }
    _bridgeSoon();
  }

  /// Verifies the token against Todoist before anything is stored.
  Future<void> signIn(String token) async {
    await store.signIn(TodoistApi(token));
    await secrets.write(Secret.todoist, token);
    unawaited(store.sync());
  }

  Future<void> signOut() async {
    focus.stop();
    await secrets.write(Secret.todoist, null);
    await store.signOut();
  }

  void startDemo() {
    store.startDemo(demoSeed(store.clock()));
    focus.reload();
  }

  void resumed() {
    focus.tick();
    if (store.isSignedIn) unawaited(store.sync());
    unawaited(calendars.reload());
    _bridgeSoon();
    _backup();
  }

  void _storeChanged() {
    // Bridges follow every successful Todoist sync, not every keystroke.
    if (store.lastSync != _seenSync) {
      _seenSync = store.lastSync;
      _bridgeSoon();
      _backup();
    }
  }

  void _bridgeSoon() {
    _bridgeTimer?.cancel();
    _bridgeTimer = Timer(const Duration(seconds: 3), () async {
      if (store.mode == 'signed_out') return;
      await calendars.sync();
      await notion.sync();
    });
  }

  // --------------------------------------------------------------- backups

  /// One copy per weekday, so the last seven days can be restored.
  void _backup() {
    final day = isoDate(store.today);
    if (store.mode == 'signed_out' ||
        store.setting<String>('last_backup') == day) {
      return;
    }
    store.setSetting('last_backup', day);
    unawaited(
      storage.write(
        'backup-${store.today.weekday}',
        jsonEncode(store.exportLocal()),
      ),
    );
  }

  Future<List<Json>> backups() async {
    final out = <Json>[];
    for (var i = 1; i <= 7; i++) {
      final text = await storage.read('backup-$i');
      if (text == null) continue;
      try {
        out.add((jsonDecode(text) as Map).cast());
      } on FormatException {
        continue;
      }
    }
    return out
      ..sort((a, b) => '${b['exported_at']}'.compareTo('${a['exported_at']}'));
  }

  void restore(Json backup) {
    store.importLocal(backup);
    focus.reload();
  }

  // -------------------------------------------------------------------- AI

  String get aiBaseUrl =>
      store.setting<String>('ai_url') ?? 'https://api.openai.com/v1';
  String get aiModel => store.setting<String>('ai_model') ?? '';

  /// Null until the user has set it up.
  Future<AiPlanner?> planner() async {
    if (aiModel.isEmpty) return null;
    return AiPlanner(
      baseUrl: aiBaseUrl,
      model: aiModel,
      apiKey: await secrets.read(Secret.ai) ?? '',
    );
  }
}

/// The Notion connection and its last outcome.
class NotionLink extends ChangeNotifier {
  NotionLink(this.store, this.secrets);

  final AppStore store;
  final SecretStore secrets;
  NotionApi? _api;
  bool _busy = false;
  String? error;
  (int, int)? progress;

  bool get hasToken => _api != null;
  bool get isBusy => _busy;
  bool get isActive => hasToken && store.module('notion')['source'] != null;
  String? get databaseName => store.module('notion')['name'] as String?;

  Future<void> start() async {
    final token = await secrets.read(Secret.notion);
    if (token != null) _api = NotionApi(token);
    notifyListeners();
  }

  /// Returns the databases shared with the integration.
  Future<List<NotionSource>> connect(String token) async {
    final api = NotionApi(token);
    final found = await api.sources();
    await secrets.write(Secret.notion, token);
    _api = api;
    notifyListeners();
    return found;
  }

  Future<List<NotionSource>> sources() => _api!.sources();

  Future<void> choose(NotionSource source) async {
    await NotionBridge(store, _api!).connect(source);
    notifyListeners();
    await sync();
  }

  Future<void> disconnect() async {
    NotionBridge(store, _api ?? NotionApi('')).disconnect();
    await secrets.write(Secret.notion, null);
    _api = null;
    error = null;
    notifyListeners();
  }

  Future<void> sync() async {
    if (_busy || !isActive) return;
    _busy = true;
    notifyListeners();
    try {
      await NotionBridge(store, _api!).run(
        onProgress: (done, total) {
          progress = (done, total);
          notifyListeners();
        },
      );
      error = null;
      store.setSetting('notion_run', DateTime.now().toIso8601String());
    } catch (e) {
      error = CalendarHub.describe(e);
    } finally {
      _busy = false;
      progress = null;
      notifyListeners();
    }
  }
}
