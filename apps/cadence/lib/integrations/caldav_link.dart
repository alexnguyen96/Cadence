import 'package:flutter/foundation.dart';

import '../data/store.dart';
import '../services/secrets.dart';
import 'caldav.dart';
import 'calendar_hub.dart' show CalendarHub;
import 'integration_exception.dart';
import 'task_bridge.dart';

/// The connection to a CalDAV server and its last outcome.
class CalDavLink extends ChangeNotifier {
  CalDavLink(this.store, this.secrets);

  final AppStore store;
  final SecretStore secrets;
  CalDavAccount? _account;
  bool _busy = false;
  String? error;
  List<String> notes = const [];

  bool get isActive => _account != null;
  bool get isBusy => _busy;
  String get name => _account?.name ?? '';
  String get host => Uri.tryParse(_account?.url ?? '')?.host ?? '';
  DateTime? get lastRun =>
      DateTime.tryParse(store.setting<String>('caldav_run') ?? '');

  Future<void> start() async {
    final saved = await secrets.read(Secret.caldav);
    if (saved != null) _account = CalDavAccount.decode(saved);
    notifyListeners();
  }

  /// Checks the account before anything is stored.
  Future<void> connect(CalDavAccount account) async {
    final server = CalDav(account);
    try {
      await server.lists();
    } finally {
      server.close();
    }
    await secrets.write(Secret.caldav, account.encode());
    _account = account;
    error = null;
    notifyListeners();
    await sync();
  }

  /// Tasks stay in the app and on the server.
  Future<void> disconnect() async {
    await secrets.write(Secret.caldav, null);
    TaskBridge.disconnect(store, 'caldav');
    store.setSetting('caldav_run', null);
    _account = null;
    error = null;
    notes = const [];
    notifyListeners();
  }

  Future<void> sync() async {
    final account = _account;
    if (_busy || account == null || store.mode == 'signed_out') return;
    _busy = true;
    notifyListeners();
    CalDav? server;
    try {
      server = CalDav(account);
      final done = await TaskBridge(store, server).run();
      error = null;
      notes = done.notes;
      store.setSetting('caldav_run', DateTime.now().toIso8601String());
    } on SyncStopped {
      // Another account is in use now.
    } catch (e) {
      error = CalendarHub.describe(e);
    } finally {
      server?.close();
      _busy = false;
      notifyListeners();
    }
  }
}
