import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../data/store.dart';

/// Asks for Face ID, Touch ID or the device passcode before showing anything.
class AppLock extends ChangeNotifier {
  AppLock(this.store, {Future<bool> Function(String reason)? ask})
    : _ask = ask ?? _askDevice;

  final AppStore store;
  final Future<bool> Function(String reason) _ask;

  bool _locked = false;
  bool _asking = false;
  DateTime? _left;

  bool get isOn => store.setting<bool>('app_lock') == true;
  bool get isLocked => _locked;

  /// Minutes the app may be away before it asks again.
  int get grace => store.setting<num>('lock_after')?.toInt() ?? 0;

  static Future<bool> _askDevice(String reason) async {
    try {
      return await LocalAuthentication().authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
    } on LocalAuthException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<bool> isAvailable() async {
    if (kIsWeb) return false;
    try {
      return await LocalAuthentication().isDeviceSupported();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Called once the settings are loaded.
  void start() {
    _locked = isOn;
    notifyListeners();
  }

  void left() {
    // The system's own passcode screen may cover the app while it asks.
    if (!_asking) _left ??= store.clock();
  }

  void returned() {
    final left = _left;
    _left = null;
    if (!isOn || _locked || left == null) return;
    if (store.clock().difference(left).inMinutes >= grace) {
      _locked = true;
      notifyListeners();
    }
  }

  Future<bool> unlock() async {
    if (!_locked) return true;
    if (!await confirm('Open your tasks')) return false;
    _locked = false;
    notifyListeners();
    return true;
  }

  /// Checks who is holding the device, for example before showing the key.
  Future<bool> confirm(String reason) async {
    if (_asking) return false;
    _asking = true;
    try {
      return await _ask(reason);
    } finally {
      _asking = false;
    }
  }

  /// Both directions need the owner, so nobody else can switch it off.
  Future<bool> setOn(bool on) async {
    if (on == isOn) return true;
    if (!await confirm(on ? 'Turn on the app lock' : 'Turn off the app lock')) {
      return false;
    }
    store.setSetting('app_lock', on);
    notifyListeners();
    return true;
  }
}

/// Privacy features the operating system provides.
abstract final class PrivacyShield {
  static const _channel = MethodChannel('cadence/privacy');

  /// Hides the content in the app switcher.
  static Future<void> cover(bool on) => _set('cover', on);

  /// Leaves the app's data out of the device's backups.
  static Future<void> skipBackup(bool on) => _set('skipBackup', on);

  static Future<void> _set(String method, bool on) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>(method, on);
    } on MissingPluginException {
      // Not every platform has this.
    } on PlatformException catch (e) {
      debugPrint('Privacy: $e');
    }
  }
}
