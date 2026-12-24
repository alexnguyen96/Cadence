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

  /// The same for the calendars of an Apple Account.
  icloud,
}

/// Tokens live in the system's key storage, never in the app's data file or
/// backups: the Keychain on Apple devices, the Keystore on Android. Browsers
/// have none, so there they are only as safe as the browser profile.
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
    // The newer keychain only opens for apps signed with a paid account.
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  @override
  Future<String?> read(Secret key) => _storage.read(key: key.name);

  @override
  Future<void> write(Secret key, String? value) => value == null
      ? _storage.delete(key: key.name)
      : _storage.write(key: key.name, value: value);
}
