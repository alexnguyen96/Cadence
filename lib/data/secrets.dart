import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'storage_base.dart';

/// Sign-ins live in the system's key storage, never among the app's other data:
/// the Keychain on an iPhone, the Keystore on Android. Browsers have none, so
/// there they are only as safe as the browser profile, and a Mac asks too much
/// for its own; see [FileSecrets].
abstract interface class SecretStore {
  Future<String?> read(String key);

  /// A null [value] deletes the secret.
  Future<void> write(String key, String? value);
}

/// The one for the system the app runs on.
SecretStore systemSecrets(Storage storage) =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS
    ? FileSecrets(storage)
    : const KeychainSecrets();

class KeychainSecrets implements SecretStore {
  const KeychainSecrets();
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: value);
}

/// On a Mac the sign-ins are in a file of their own beside the app's other data.
///
/// Nothing here may touch the keychain of a Mac, not even to look for older
/// entries. Without a paid Apple account macOS takes every version of the app
/// for another one, and asks for the user's password again and again. The folder
/// is only open to the user, but other apps of the same user could read it.
class FileSecrets implements SecretStore {
  FileSecrets(this._storage);
  final Storage _storage;

  static const _file = 'sign-ins';
  Future<Map<String, String>>? _all;

  Future<Map<String, String>> _open() =>
      _all ??= _read().onError((Object e, StackTrace trace) {
        // Another try reads the file again.
        _all = null;
        Error.throwWithStackTrace(e, trace);
      });

  Future<Map<String, String>> _read() async {
    final text = await _storage.read(_file);
    if (text == null) return {};
    try {
      return {...(jsonDecode(text) as Map).cast<String, String>()};
    } catch (_) {
      // Signing in again is the only way on.
      return {};
    }
  }

  @override
  Future<String?> read(String key) async => (await _open())[key];

  @override
  Future<void> write(String key, String? value) async {
    final all = await _open();
    if (all[key] == value) return;
    value == null ? all.remove(key) : all[key] = value;
    await (all.isEmpty
        ? _storage.delete(_file)
        : _storage.write(_file, jsonEncode(all)));
  }
}

class MemorySecrets implements SecretStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async =>
      value == null ? values.remove(key) : values[key] = value;
}
