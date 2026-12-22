import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum Secret {
  /// A saved session, or a personal API token the user pasted.
  todoist,

  /// This installation's registration with Todoist's sign-in.
  todoistClient,
  googleClient,
  googleRefresh,
  notion,

  /// The recovery code of the key that locks text.
  vault,

  /// The address and app password of a CalDAV account, as JSON.
  caldav,
}

/// Tokens live in the iOS Keychain, never in the app's data file or backups.
abstract interface class SecretStore {
  Future<String?> read(Secret key);

  /// A null [value] deletes the secret.
  Future<void> write(Secret key, String? value);
}

class KeychainSecrets implements SecretStore {
  const KeychainSecrets();
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<String?> read(Secret key) => _storage.read(key: key.name);

  @override
  Future<void> write(Secret key, String? value) => value == null
      ? _storage.delete(key: key.name)
      : _storage.write(key: key.name, value: value);
}
