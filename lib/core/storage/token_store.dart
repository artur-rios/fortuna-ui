/// Token storage (IR-07, FR-SE-16, BR-16).
///
/// The session token is written **here and nowhere else**. Not in preferences,
/// not in a URL, not in application state that outlives the session. Every
/// other location is readable by something that should not read it.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'secure_storage_health.dart';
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

  /// Whether the token outlives this run. False once the storage has failed
  /// beyond a reset, or a write to it failed: the token is then held in
  /// memory until the app ends, and the user signs in at each start
  /// (UC-11 AF-04).
  bool get usable;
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
/// otherwise stop at start-up. The reset is kept in [health], so no copy
/// starts until the app restarts.
///
/// A storage that can't be reset either, or a write that fails, leaves the
/// store not [usable] for the rest of the run (AF-04): no token is answered
/// from the storage, and the one a sign-in writes is held in memory, so the
/// session holds until the app ends and the user signs in at the next start.
class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage, SecureStorageHealth? health])
    : _storage = storage ?? appSecureStorage,
      health = health ?? SecureStorageHealth();

  static const _key = 'fortuna.session.token';

  final FlutterSecureStorage _storage;

  /// What this store learnt of the storage in this run.
  final SecureStorageHealth health;

  /// The token, once the storage is not [usable].
  String? _held;

  /// The storage in use, for tests to read its options.
  @visibleForTesting
  FlutterSecureStorage get storage => _storage;

  @override
  bool get usable => health.usable;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<String?> read() async {
    if (!usable) return _held;
    try {
      return await _storage.read(key: _key);
    } on Object {
      try {
        await _storage.delete(key: _key);
        return null;
      } on Object {
        // The storage itself can't open: reset, or give it up for the run.
      }
      // The reset's options are the first to initialize the native storage,
      // so they hold until the process ends: the plugin keeps that storage
      // and offers no way to initialize it again with
      // [secureAndroidOptions]. Until the app restarts, a value that fails
      // to read (a device key written after the reset, say) is deleted,
      // where it would otherwise be kept, and a failed write deletes the
      // old value before it is tried again: so no copy starts until then
      // ([SecureStorageHealth.resetThisRun]). The next start initializes the
      // storage with [secureAndroidOptions].
      try {
        await _storage.delete(key: _key, aOptions: resettingAndroidOptions);
        // Elsewhere the Android options mean nothing: this was a plain
        // delete of the token, and nothing else in the storage went.
        if (_isAndroid) health.markReset();
        return null;
      } on Object {
        // AF-04: the app goes on to sign-in all the same, and the session
        // that follows is held in memory.
        health.markUnusable();
        return _held;
      }
    }
  }

  @override
  Future<void> write(String token) async {
    if (!usable) {
      _held = token;
      return;
    }
    try {
      await _storage.write(key: _key, value: token);
    } on Object {
      // The session holds all the same, for this run: the token is kept in
      // memory, and read from there from now on.
      health.markUnusable();
      _held = token;
    }
  }

  @override
  Future<void> clear() async {
    if (!usable) {
      _held = null;
      // What the storage may still hold goes if it can; a storage that
      // can't be used doesn't keep the user from signing out.
      try {
        await _storage.delete(key: _key);
      } on Object {
        // Nothing more to do.
      }
      return;
    }
    await _storage.delete(key: _key);
  }
}

/// An in-memory [TokenStore] for tests. Never used in production code.
class InMemoryTokenStore implements TokenStore {
  InMemoryTokenStore({this.usable = true});

  String? _token;

  @override
  final bool usable;

  @override
  Future<String?> read() async => _token;

  @override
  Future<void> write(String token) async => _token = token;

  @override
  Future<void> clear() async => _token = null;
}
