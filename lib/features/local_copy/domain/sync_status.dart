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

  /// M2: the server answered in a way sync can't go on with; [SyncStatus.
  /// message] says how. Retried with the backoff.
  serverProblem,

  /// FR-SY-18: the server said the copy belongs to an account that was
  /// erased. Nothing is tried again, and the copy is never taken fresh: it
  /// waits to be kept as local data or ended by a sign-out.
  accountErased,
}

@immutable
class SyncStatus {
  const SyncStatus(
    this.phase, {
    this.pending = 0,
    this.conflicts = 0,
    this.message,
  });

  final SyncPhase phase;

  /// Changes made on this device not yet on the server.
  final int pending;

  /// Changes the server refused, waiting for Redo or Discard.
  final int conflicts;

  /// What stopped sync, in the server's or the cycle's words: only with
  /// [SyncPhase.serverProblem].
  final String? message;

  @override
  bool operator ==(Object other) =>
      other is SyncStatus &&
      other.phase == phase &&
      other.pending == pending &&
      other.conflicts == conflicts &&
      other.message == message;

  @override
  int get hashCode => Object.hash(phase, pending, conflicts, message);

  @override
  String toString() =>
      'SyncStatus(${phase.name}, pending: $pending, conflicts: $conflicts)';
}
