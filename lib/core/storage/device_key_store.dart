/// The device key's storage (FR-SY-04).
///
/// The key lives in secure storage only: never in preferences, a log or a
/// server request. It goes to the core, in `replica/start` and
/// `replica/open`, and nowhere else.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:meta/meta.dart';

/// Reads and writes the key that opens this device's local copy.
abstract interface class DeviceKeyStore {
  /// The stored key, or `null` when none is stored.
  Future<String?> read();

  /// Stores [key], replacing any previous one.
  Future<void> write(String key);

  /// Removes the key.
  Future<void> clear();
}

/// The platform-backed implementation.
///
/// On Android a read that fails never wipes the storage (A74):
/// flutter_secure_storage resets it on an error by default, and the key is
/// all that opens the copy (A69). A read that throws is a key the core is
/// still asked about (`LocalCopyAccess`), and it may read again later. The
/// option is Android's only: no other platform resets on an error.
class SecureDeviceKeyStore implements DeviceKeyStore {
  SecureDeviceKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? defaultStorage;

  /// The storage the key is kept in, unless another is given.
  static const defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
  );

  static const _key = 'fortuna.localCopy.deviceKey';

  final FlutterSecureStorage _storage;

  /// The storage in use, for tests to read its options.
  @visibleForTesting
  FlutterSecureStorage get storage => _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String key) => _storage.write(key: _key, value: key);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// An in-memory [DeviceKeyStore] for tests. Never used in production code.
class InMemoryDeviceKeyStore implements DeviceKeyStore {
  String? _value;

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String key) async => _value = key;

  @override
  Future<void> clear() async => _value = null;
}

/// Supplies the device key store. Overridden at start-up and in tests.
final deviceKeyStoreProvider = Provider<DeviceKeyStore>(
  (ref) => throw UnimplementedError(
    'deviceKeyStoreProvider must be overridden at start-up',
  ),
);
