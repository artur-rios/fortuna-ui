/// What this run has learnt of the app's secure storage (A74).
///
/// The token store is the first to reach the storage at start-up (UC-11),
/// so it is the one that learns whether the storage can be used, and keeps
/// it here for the rest of the process. Nothing here is stored: a restart
/// learns it again.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The secure storage's state in this run, as the token store left it.
class SecureStorageHealth {
  bool _resetThisRun = false;
  bool _usable = true;

  /// Whether the token store reset the storage in this run, because it
  /// couldn't open at all (`resettingAndroidOptions`). The reset wiped every
  /// value in it, the device key included, and its options hold until the
  /// process ends, so a device key written now could be wiped by the next
  /// error: no copy starts until Fortuna restarts.
  bool get resetThisRun => _resetThisRun;

  /// Whether the storage still keeps the session token: false once it could
  /// be neither read nor reset, or a write to it failed, in this run. The
  /// token then lives in memory until the app ends (UC-11 AF-04).
  bool get usable => _usable;

  /// The storage was reset.
  void markReset() => _resetThisRun = true;

  /// The storage can't be used for the rest of the run.
  void markUnusable() => _usable = false;
}

/// The secure storage's state in this run. Overridden at start-up with the
/// token store's; a fresh one, healthy, in tests.
final secureStorageHealthProvider = Provider<SecureStorageHealth>(
  (ref) => SecureStorageHealth(),
);
