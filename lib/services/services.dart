import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../core/device.dart';
import '../core/models.dart';
import '../core/vault.dart';
import '../data/storage.dart';
import '../data/store.dart';
import '../data/todoist_api.dart';
import '../data/todoist_auth.dart';
import '../focus/focus_controller.dart';
import '../integrations/device_calendar.dart';
import '../integrations/caldav_link.dart';
import '../integrations/calendar_hub.dart';
import '../integrations/event_store.dart';
import '../integrations/integration_exception.dart';
import '../integrations/notion.dart';
import '../integrations/task_bridge.dart';
import 'app_lock.dart';
import 'demo.dart';
import 'notifier.dart';
import 'secrets.dart';
import 'sounds.dart';

/// Everything the interface needs, wired together once at launch.
class Services {
  Services({required this.storage, this.secrets = const KeychainSecrets()})
    : store = AppStore(storage: storage) {
    lock = AppLock(store);
    focus = FocusController(store);
    feedback = FocusFeedback(store);
    focus.effects = feedback;
    events = EventStore(storage);
    calendars = CalendarHub(
      store,
      secrets,
      events: events,
      device: Device.hasCalendars ? const DeviceCalendar() : null,
      openAuth: _openAuth,
    );
    notion = NotionLink(store, secrets, events, calendars);
    caldav = CalDavLink(store, secrets);
    notifier = Notifier(
      store,
      focus,
      events,
      onOpen: (payload) => opened.value = payload,
    );
  }

  final Storage storage;
  final SecretStore secrets;
  final AppStore store;
  late final AppLock lock;
  late final FocusController focus;
  late final FocusFeedback feedback;
  late final EventStore events;
  late final CalendarHub calendars;
  late final NotionLink notion;
  late final CalDavLink caldav;
  late final Notifier notifier;

  /// The last notification payload the user tapped.
  final opened = ValueNotifier<String?>(null);

  DateTime? _seenSync;
  int _seenEdits = 0;
  Timer? _bridgeTimer;

  Future<void> start() async {
    final code = await secrets.read(Secret.vault);
    if (code != null) store.vault = Vault.fromCode(code);
    await events.load();
    await store.load();
    lock.start();
    _shield();
    if (store.isSignedIn) {
      final saved = await secrets.read(Secret.todoist);
      if (saved == null) {
        // The Keychain entry is gone, for example after restoring a phone.
        store.phase = SyncPhase.unauthorized;
      } else {
        store.attach(
          TodoistSession.isSaved(saved)
              ? _apiOf(TodoistSession.restore(saved))
              : TodoistApi(saved),
        );
        unawaited(store.sync());
      }
    }
    focus.reload();
    store.addListener(_storeChanged);
    // Integrations must never keep the task list from opening.
    unawaited(_startIntegrations());
  }

  Future<void> _startIntegrations() async {
    for (final step in [
      notifier.start,
      caldav.start,
      calendars.start,
      notion.start,
    ]) {
      try {
        await step();
      } catch (e) {
        debugPrint('Start: $e');
      }
    }
    bridgeSoon();
  }

  /// Shows a login page in the system's browser sheet and returns the address
  /// it ends on.
  static Future<String> _openAuth(Uri url, String scheme) =>
      FlutterWebAuth2.authenticate(url: '$url', callbackUrlScheme: scheme);

  TodoistApi _apiOf(TodoistSession session) => TodoistApi.withSession(
    session..onChanged = (saved) => secrets.write(Secret.todoist, saved),
  );

  /// Signs in on Todoist's own login page.
  Future<void> signIn() async {
    final known = await secrets.read(Secret.todoistClient);
    final clientId = known ?? await TodoistLogin.register();
    if (known == null) await secrets.write(Secret.todoistClient, clientId);
    try {
      final login = TodoistLogin(clientId);
      final session = await login.finish(
        await _openAuth(login.authorizeUrl, TodoistLogin.scheme),
      );
      await _enter(_apiOf(session), session.encode);
    } catch (_) {
      // Todoist may have dropped an older registration. Its page then only
      // shows an error, so the next try registers again.
      if (known != null) await secrets.write(Secret.todoistClient, null);
      rethrow;
    }
  }

  /// The fallback: a personal API token from Todoist's settings.
  Future<void> signInWithToken(String token) =>
      _enter(TodoistApi(token), () => token);

  /// Verifies the account with Todoist before anything is stored.
  Future<void> _enter(TodoistApi api, String Function() secret) async {
    await store.signIn(api);
    await secrets.write(Secret.todoist, secret());
    unawaited(store.sync());
  }

  /// Everything stays on the device, and so do the connected apps.
  Future<void> signOut() async {
    // First, so a renewal still running cannot save the session again.
    await store.signOut();
    await secrets.write(Secret.todoist, null);
  }

  /// Removes what came from Todoist after signing out of it. Todoist itself,
  /// Notion and task servers keep their copies.
  Future<void> removeTodoist() async {
    notion.stop();
    TaskBridge.release(store, store.removeTodoist());
    await store.saveNow();
    bridgeSoon();
  }

  /// Back to the first screen. Calendar events and the daily backups stay.
  Future<void> leave() async {
    focus.stop();
    await store.clear();
    await secrets.write(Secret.todoist, null);
    // Its links are gone, so connecting again has to start over.
    if (caldav.isActive) await caldav.disconnect();
  }

  /// Leaves nothing behind but the choice of theme and similar settings.
  Future<void> eraseAll() async {
    await leave();
    for (final id in ['google', 'icloud', 'apple']) {
      if (calendars.isConnected(id)) await calendars.disconnect(id);
    }
    if (notion.hasToken) await notion.disconnect();
    events.clear();
    await events.save();
    store.vault = null;
    for (final secret in Secret.values) {
      await secrets.write(secret, null);
    }
    for (final name in [
      for (var day = 1; day <= 7; day++) 'backup-$day',
      'state-damaged',
      'events-damaged',
    ]) {
      await storage.delete(name);
    }
    await store.saveNow();
  }

  // --------------------------------------------------------------- privacy

  /// Applies the settings the operating system has to know about.
  void _shield() {
    unawaited(
      PrivacyShield.cover(
        store.setting<bool>('cover') ?? store.setting<bool>('app_lock') == true,
      ),
    );
    unawaited(
      PrivacyShield.skipBackup(store.setting<bool>('skip_backup') == true),
    );
  }

  void setShield(String key, bool on) {
    store.setSetting(key, on);
    _shield();
  }

  /// Makes a new key. The caller must show its code to the user.
  Future<Vault> createVault() async {
    final vault = Vault.create();
    await secrets.write(Secret.vault, vault.code);
    store.vault = vault;
    return vault;
  }

  /// Takes a key made on another device.
  Future<void> enterVault(String code) async {
    final vault = Vault.fromCode(code);
    await secrets.write(Secret.vault, vault.code);
    await store.useVault(vault);
    bridgeSoon();
  }

  Future<void> forgetVault() async {
    await secrets.write(Secret.vault, null);
    await store.useVault(null);
  }

  /// A backup for sharing, locked when the user asked for that.
  String exportBackup() {
    final text = jsonEncode(store.exportLocal());
    final vault = store.vault;
    return vault == null || store.setting<bool>('lock_backup') != true
        ? text
        : vault.seal(text, 'backup', block: 1024);
  }

  /// Throws a [FormatException] with a message for the user.
  void importBackup(String text) {
    var body = text.trim();
    if (Vault.isSealed(body)) {
      final clear = store.vault?.open(body, 'backup');
      if (clear == null) {
        throw const FormatException(
          'This backup is locked with another key. Enter its recovery code '
          'under Privacy first.',
        );
      }
      body = clear;
    }
    final Json backup;
    try {
      backup = (jsonDecode(body) as Map).cast();
    } catch (_) {
      throw const FormatException('This is not a Cadence backup');
    }
    restore(backup);
  }

  /// Uses the app without any account.
  void startLocal() {
    store.startLocal();
    focus.reload();
  }

  void startDemo() {
    store.startDemo(demoSeed(store.clock()));
    focus.reload();
  }

  void resumed() {
    focus.tick();
    if (store.isSignedIn) unawaited(store.sync());
    unawaited(calendars.reload());
    bridgeSoon();
    _backup();
  }

  void _storeChanged() {
    // Bridges follow every successful Todoist sync, not every keystroke.
    if (store.lastSync != _seenSync) {
      _seenSync = store.lastSync;
      bridgeSoon();
      _backup();
    }
    // Without an account there is no sync to follow, only a pause in editing.
    if (store.isLocal && store.edits != _seenEdits) {
      _seenEdits = store.edits;
      bridgeSoon(const Duration(seconds: 8));
    }
  }

  /// Syncs the connected apps after a pause in editing.
  void bridgeSoon([Duration delay = const Duration(seconds: 3)]) {
    _bridgeTimer?.cancel();
    _bridgeTimer = Timer(delay, () async {
      if (store.mode == 'signed_out' || store.shutCount > 0) return;
      // Lists of tasks first, so what they bring in reaches the others.
      await caldav.sync();
      await calendars.sync();
      await notion.sync();
    });
  }

  /// Deletes what a calendar brought in. The calendar itself keeps it, and so
  /// does Notion.
  Future<void> deleteCalendarData(String id) async {
    // A run under way would take these for events deleted in the calendar.
    notion.stop();
    final keys = await calendars.deleteData(id);
    NotionBridge.forgetEvents(store, keys);
    bridgeSoon();
  }

  /// Nothing typed may be lost if the system ends the app in the background.
  Future<void> saveNow() async {
    if (!store.isLoaded) return;
    await store.saveNow();
    await events.save();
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
}

/// The Notion connection and its last outcome.
class NotionLink extends ChangeNotifier {
  NotionLink(
    this.store,
    this.secrets,
    this.events,
    this.calendars, {
    NotionApi Function(String token)? open,
  }) : _open = open ?? NotionApi.new {
    calendars.onReplaced = _eventsReplaced;
  }

  final AppStore store;
  final SecretStore secrets;
  final EventStore events;
  final CalendarHub calendars;
  final NotionApi Function(String token) _open;
  NotionApi? _api;
  NotionBridge? _run;
  bool _busy = false;
  bool _again = false;
  String? error;
  (int, int)? progress;

  bool get hasToken => _api != null;
  bool get isBusy => _busy;
  bool get isActive => hasToken && store.module('notion')['source'] != null;
  String? get databaseName => store.module('notion')['name'] as String?;

  Future<void> start() async {
    final token = await secrets.read(Secret.notion);
    if (token != null) _api = _open(token);
    notifyListeners();
  }

  /// Returns the databases shared with the integration.
  Future<List<NotionSource>> connect(String token) async {
    final api = _open(token);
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
    // The first run can take minutes, and shows its own progress and errors.
    unawaited(sync());
  }

  bool get syncsEvents => NotionBridge.syncsEvents(store);

  /// Only events kept in the app can sync, so switching this on also brings in
  /// the calendars that were only shown.
  Future<void> setSyncsEvents(bool on) async {
    NotionBridge.setSyncsEvents(store, on);
    notifyListeners();
    if (on) {
      for (final id in calendars.onlyShown) {
        await calendars.setImport(id, true);
      }
    }
    unawaited(sync());
  }

  /// Ends a run that is under way.
  void stop() => _run?.stop();

  /// The rows of these events belong to others now, which the next run finds.
  void _eventsReplaced(Set<String> keys) {
    stop();
    NotionBridge.forgetEvents(store, keys);
    _again = _busy;
  }

  Future<void> disconnect() async {
    stop();
    NotionBridge(store, _api ?? NotionApi('')).disconnect();
    await secrets.write(Secret.notion, null);
    _api = null;
    error = null;
    notifyListeners();
  }

  /// Syncs now, or once more after the run that is under way.
  Future<void> sync() async {
    _again = true;
    if (_busy) return;
    _busy = true;
    while (_again && isActive) {
      _again = false;
      error = null;
      notifyListeners();
      final run = _run = NotionBridge(
        store,
        _api!,
        events: events,
        addEvent: calendars.home == null
            ? null
            : (draft, name) => calendars.addEvent(draft, name: name),
      );
      try {
        await run.run(
          onProgress: (done, total) {
            progress = (done, total);
            notifyListeners();
          },
        );
        store.setSetting('notion_run', DateTime.now().toIso8601String());
      } on SyncStopped {
        // Disconnected, or another account is in use now.
      } catch (e) {
        error = CalendarHub.describe(e);
        _again = false;
      }
      progress = null;
    }
    _busy = false;
    notifyListeners();
  }
}
