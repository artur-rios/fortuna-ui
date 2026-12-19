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
      platform.platformRequestPersistentStorage();

  Future<bool> isStoragePersistent() => platform.platformIsStoragePersistent();

  Future<({int usage, int quota})?> storageEstimate() =>
      platform.platformStorageEstimate();
}

/// The browser's storage. Overridden in tests.
final storageSafetyProvider = Provider<StorageSafety>(
  (ref) => const StorageSafety(),
);
