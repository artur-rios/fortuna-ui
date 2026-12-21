/// Where a local copy's sync stands, for the status line (FR-SY-08 to
/// FR-SY-14).
library;

import 'package:flutter/foundation.dart';

enum SyncPhase {
  /// No open copy to sync.
  idle,

  /// The last cycle sent everything.
  synced,

  /// A cycle is running.
  syncing,

  /// The last cycle left changes to send.
  waiting,

  /// The server could not be reached: retried with a backoff.
  offline,

  /// The server wants the copy's account signed in again.
  pausedSignIn,

  /// The server wants a payment.
  pausedPayment,

  /// The copy needs taking fresh, and conflicts wait for Redo or Discard.
  freshCopyNeeded,

  /// The copy is being taken fresh.
  refreshing,

  /// Another tab holds the copy (FR-SY-15).
  elsewhere,

  /// The copy's core failed: retried with a backoff, as [offline] is.
  failed,

  /// The core holds the copy, and its device key is gone (A69): only
  /// discarding it goes on.
  keyLost,
}

@immutable
class SyncStatus {
  const SyncStatus(this.phase, {this.pending = 0, this.conflicts = 0});

  final SyncPhase phase;

  /// Changes made on this device not yet on the server.
  final int pending;

  /// Changes the server refused, waiting for Redo or Discard.
  final int conflicts;

  @override
  bool operator ==(Object other) =>
      other is SyncStatus &&
      other.phase == phase &&
      other.pending == pending &&
      other.conflicts == conflicts;

  @override
  int get hashCode => Object.hash(phase, pending, conflicts);

  @override
  String toString() =>
      'SyncStatus(${phase.name}, pending: $pending, conflicts: $conflicts)';
}
