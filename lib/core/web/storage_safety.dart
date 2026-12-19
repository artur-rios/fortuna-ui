/// The browser's storage, for local mode on the web (FR-CF-13).
///
/// In local mode on the web the data lives in this browser's origin-private
/// file system, which the browser may clear to make room unless the site's
/// storage is persistent. This asks for that, and reports what the browser
/// granted and how much room is used.
///
/// The browser is reached behind a conditional import, as the core's probe is:
/// off the web there is no browser storage, and every answer is `false` or
/// `null`.
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'storage_safety.dart' as storage_safety;
import 'storage_safety_unsupported.dart'
    if (dart.library.js_interop) 'storage_safety_web.dart'
    as platform;

/// Whether this is the web. A provider rather than `kIsWeb` inline, so a test
/// can stand in for the browser.
final isWebProvider = Provider<bool>((ref) => kIsWeb);

/// Asks the browser to keep this site's storage, and returns whether it will.
///
/// `false` where it refuses, cannot say, or there is no browser.
Future<bool> requestPersistentStorage() =>
    platform.platformRequestPersistentStorage();

/// Whether the browser already keeps this site's storage.
Future<bool> isStoragePersistent() => platform.platformIsStoragePersistent();

/// How many bytes this site uses and may use, or `null` where the browser
/// cannot say.
Future<({int usage, int quota})?> storageEstimate() =>
    platform.platformStorageEstimate();

/// The three questions as an object, so a test can answer them.
class StorageSafety {
  const StorageSafety();

  Future<bool> requestPersistentStorage() =>
      storage_safety.requestPersistentStorage();

  Future<bool> isStoragePersistent() => storage_safety.isStoragePersistent();

  Future<({int usage, int quota})?> storageEstimate() =>
      storage_safety.storageEstimate();
}

/// The browser's storage. Overridden in tests.
final storageSafetyProvider = Provider<StorageSafety>(
  (ref) => const StorageSafety(),
);

/// Asks the browser to keep this site's storage at most once per run of the
/// app, and never fails.
///
/// Asked on the user's first local-mode action (choosing local mode, signing
/// in, creating the account) because a browser may prompt for it, and a prompt
/// needs the user's gesture: so the request starts synchronously, within the
/// gesture, and nobody needs to wait for it. A refusal, or a browser without
/// the Storage API, answers `false`; it never holds up or fails the action.
class PersistentStorageRequest {
  PersistentStorageRequest(this._storage);

  final StorageSafety _storage;
  Future<bool>? _asked;

  /// Whether the browser keeps this site's storage, as it said the first time.
  Future<bool> request() => _asked ??= _ask();

  Future<bool> _ask() async {
    try {
      return await _storage.requestPersistentStorage();
    } on Object {
      return false;
    }
  }
}

/// The one [PersistentStorageRequest] of this run.
final persistentStorageRequestProvider = Provider<PersistentStorageRequest>(
  (ref) => PersistentStorageRequest(ref.watch(storageSafetyProvider)),
);
