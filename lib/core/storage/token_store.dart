/// Token storage (IR-07, FR-SE-16, BR-16).
///
/// The session token is written **here and nowhere else**. Not in preferences,
/// not in a URL, not in application state that outlives the session. Every
/// other location is readable by something that should not read it.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:meta/meta.dart';

import 'secure_storage_options.dart';

/// Reads and writes the session token.
///
/// An interface rather than a concrete class so that tests substitute an
/// in-memory fake and never touch the platform's keychain.
abstract interface class TokenStore {
  /// The stored token, or `null` when none is stored.
  Future<String?> read();

  /// Stores [token], replacing any previous one.
  Future<void> write(String token);

  /// Removes the token. Called on sign-out and whenever a token is rejected
  /// (`FR-SE-19`, `FR-SE-21`).
  Future<void> clear();
}

/// The platform-backed implementation: Keystore on Android, DPAPI on Windows,
/// libsecret on Linux, and WebCrypto-encrypted local storage on the web.
///
/// It shares the app's secure storage with the device key
/// ([appSecureStorage]), which never resets on an error (A74). A token is
/// worth only a sign-in, so one that can't be read is deleted and none is
/// answered: the restore goes on to sign-in (UC-11 AF-01). A storage that
/// can't open at all (on Android, its key gone, as after a restore onto
/// another phone) is reset with [resettingAndroidOptions]: nothing in it,
/// the device key included, could be read again, and the app would
/// otherwise stop at start-up. Only a storage that can't be reset either
/// fails the read (AF-04).
class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? appSecureStorage;

  static const _key = 'fortuna.session.token';

  final FlutterSecureStorage _storage;

  /// The storage in use, for tests to read its options.
  @visibleForTesting
  FlutterSecureStorage get storage => _storage;

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _key);
    } on Object catch (unreadable, stack) {
      try {
        await _storage.delete(key: _key);
        return null;
      } on Object {
        // The storage itself can't open: reset, or fail as it did.
      }
      // The reset's options are the first to initialize the native storage,
      // so they hold until the process ends: the plugin keeps that storage
      // and offers no way to initialize it again with
      // [secureAndroidOptions]. Until the app restarts, a value that fails
      // to read (a device key written after the reset, say) is deleted,
      // where it would otherwise be kept, and a failed write deletes the
      // old value before it is tried again. The next start initializes the
      // storage with [secureAndroidOptions].
      try {
        await _storage.delete(key: _key, aOptions: resettingAndroidOptions);
        return null;
      } on Object {
        Error.throwWithStackTrace(unreadable, stack);
      }
    }
  }

  @override
  Future<void> write(String token) => _storage.write(key: _key, value: token);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// An in-memory [TokenStore] for tests. Never used in production code.
class InMemoryTokenStore implements TokenStore {
  String? _token;

  @override
  Future<String?> read() async => _token;

  @override
  Future<void> write(String token) async => _token = token;

  @override
  Future<void> clear() async => _token = null;
}
