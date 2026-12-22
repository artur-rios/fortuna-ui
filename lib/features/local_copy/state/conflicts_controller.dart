/// The conflict list (UC-59, FR-SY-12, FR-SY-13): the changes the server
/// refused, oldest first, and their Redo and Discard.
///
/// **Redo** sends the refused change straight to the server, against its
/// current data, with a new replay id, the copy's current cursor
/// (FR-SY-18) and the same body and assigned ids (design section 3.5). It
/// does not go back through the core's outbox, whose data the refusal
/// already reverted. Once the server accepts it, the
/// bodies its answer names are read from the server and settled into the
/// core with the conflict (contract section 4, conflict settle; A53): the
/// redone change shows at once, a device id the server superseded becomes
/// the server's in every pending entry and other conflict, and the conflict
/// is gone. Should that read or that settle fail, the conflict is discarded
/// instead, as before, and the records arrive through the feed. A cycle is
/// requested either way. A Redo told the copy belongs to an account that was
/// erased keeps the conflict and stops sync (FR-SY-18).
///
/// **Discard** removes the conflict and nothing else: the device already
/// holds the server's state of what it touched, taken when it was refused
/// (or by the next cycle, from `toRefresh`). A cycle is requested after it
/// too, so a copy waiting in `freshCopyNeeded` moves on once the last
/// conflict is gone (A44).
///
/// A Redo's send never runs under the sync controller's lock: waiting for a
/// cycle (attachment downloads included) would only hold the user back. A
/// Redo that sent the row as it was before a cycle rewrote a superseded id
/// in it names an id the server never took, so it is refused, and the
/// refusal keeps the rewritten row for the next Redo. What follows an
/// accepted Redo does run under the lock, with nothing held afterwards
/// (`SyncController.serially`): reading its records and settling them, or
/// discarding the conflict. The settle applies the records as read and
/// rewrites superseded ids in pending entries, so a cycle must not pull
/// newer bodies or send one of those entries in between. Discard, which
/// removes only the conflict row, runs outside the lock.
///
/// A conflict's `dependsOn` may name a change no longer listed, once that
/// one was redone or discarded: it is satisfied, and nothing waits on it.
library;

import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../data/replica_providers.dart';
import '../data/replica_repository.dart';
import '../data/sync_server_repository.dart';
import '../domain/identifiers.dart';
import '../domain/replica.dart';
import '../domain/sync_status.dart';
import '../ui/local_copy_texts.dart';
import 'settlement_reader.dart';
import 'sync_controller.dart';

final conflictsProvider =
    AsyncNotifierProvider<ConflictsController, List<ReplicaConflict>>(
      ConflictsController.new,
    );

/// Whether Redo may reach the server: the copy's own subject, verified by
/// the server (FR-SE-36, BR-49; UC-59 AF-02).
bool redoAvailable(SessionState session, InstanceConfig instance) {
  final marker = instance.holdsLocalCopy ? instance.localCopy : null;
  return marker != null &&
      session is SignedIn &&
      session.subjectReference == marker.subject &&
      session.server == ServerSession.verified;
}

/// The core could not list the conflicts.
class ConflictsUnavailable implements Exception {
  const ConflictsUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Kept while the app runs, not disposed with the screen: a Redo the user
/// leaves the screen during still settles (or discards) its conflict and
/// requests its cycle.
class ConflictsController extends AsyncNotifier<List<ReplicaConflict>> {
  /// A Redo or a Discard is running: another one waits for nothing and does
  /// nothing. A second Redo of one change would apply it twice, under two
  /// replay ids.
  bool _acting = false;

  /// Conflicts the server accepted on Redo that the core then failed to
  /// settle or discard, with the server's answer: Redo only settles (or
  /// discards) them again, and never sends them twice.
  final _accepted = <String, SettleHeaders>{};

  @override
  Future<List<ReplicaConflict>> build() async {
    // A cycle that refused a change changes the count: the list is read
    // again. Sync is not built for a device that keeps no copy.
    if (ref.watch(instanceConfigProvider.select((i) => i.holdsLocalCopy))) {
      ref.watch(syncControllerProvider.select((status) => status.conflicts));
    }
    return _read();
  }

  Future<List<ReplicaConflict>> _read() async {
    final read = await ref.read(replicaRepositoryProvider).conflicts();
    return switch (read) {
      Failure<List<ReplicaConflict>>(:final message) =>
        throw ConflictsUnavailable(message),
      // The core lists them by sequence; kept so, since a dependant always
      // comes after the change it depends on (AF-04).
      Success<List<ReplicaConflict>>(:final value) => [
        ...value,
      ]..sort((a, b) => a.entry.sequence.compareTo(b.entry.sequence)),
    };
  }

  /// Reads the list again from the core.
  Future<void> _reload() async {
    if (!ref.mounted) return;
    final next = await AsyncValue.guard(_read);
    if (ref.mounted) state = next;
  }

  /// Sends [conflict]'s change to the server again. Answers what to tell
  /// the user, or null: accepted (the conflict is gone) or refused again
  /// (it stays, with the server's new reason).
  Future<String?> redo(ReplicaConflict conflict) => _act(() => _redo(conflict));

  /// Removes the conflict [id] (UC-59 AF-03). Answers what to tell the user,
  /// or null once it is gone.
  Future<String?> discard(String id) => _act(() async {
    final discarded = await ref.read(replicaRepositoryProvider).discard(id);
    if (discarded case Failure<void>(:final message)) {
      await _reload();
      return message;
    }
    await _reload();
    _requestCycle();
    return null;
  });

  Future<String?> _act(Future<String?> Function() action) async {
    if (_acting) return null;
    _acting = true;
    try {
      return await action();
    } finally {
      _acting = false;
    }
  }

  Future<String?> _redo(ReplicaConflict conflict) async {
    // 1. Online, as the copy's subject (AF-02).
    if (!redoAvailable(
      ref.read(sessionProvider),
      ref.read(instanceConfigProvider),
    )) {
      return redoNeedsConnection;
    }
    // FR-SY-18: the server refuses every send of this copy.
    if (ref.read(syncControllerProvider).phase == SyncPhase.accountErased) {
      return copyAccountErasedText;
    }
    final server = ref.read(syncServerRepositoryProvider);
    final replica = ref.read(replicaRepositoryProvider);
    final entry = conflict.entry;
    if (_accepted[conflict.id] case final headers?) {
      return _settled(replica, conflict, headers);
    }

    // 2. The base: the greatest current version among the records the entry
    // was made against. Versions only grow within an account and the
    // server refuses only a current version greater than the base, so this
    // is the server's current data for whichever one the core targeted. No
    // target is derived from the route.
    int? base;
    if (entry.ifMatch != null && entry.baseVersions.isNotEmpty) {
      final read = await server.records(entry.baseVersions.keys.toList());
      switch (read) {
        case Failure<List<Map<String, Object?>>>(:final message):
          return message;
        case Success<List<Map<String, Object?>>>(:final value):
          // A record never journaled answers version 0.
          var greatest = 0;
          for (final change in value) {
            final version = change['version'];
            if (version is num && version.toInt() > greatest) {
              greatest = version.toInt();
            }
          }
          base = greatest;
      }
    }

    // 3. Sent as it was made, under a new replay id; no If-Match when the
    // entry has none. The copy's cursor goes with it (FR-SY-18).
    final String cursor;
    switch (await replica.state()) {
      case Failure<ReplicaState>(:final message):
        return message;
      case Success<ReplicaState>(:final value):
        cursor = value.cursor;
    }
    final outcome = await server.send(
      entry,
      copyCursor: cursor,
      replayId: newReplayId(),
      baseVersion: base,
    );

    // 4.
    switch (outcome) {
      case SendSettled(:final headers):
        _accepted[conflict.id] = headers;
        return _settled(replica, conflict, headers);
      case SendRefused(:final status, :final code, :final message):
        final recorded = await replica.refusedAgain(
          conflict.id,
          status: status,
          code: code,
          message: message,
        );
        // Read again from the core: the reason shown is the one a restart
        // would show (AF-01).
        await _reload();
        return switch (recorded) {
          Failure<void>(:final message) => message,
          Success<void>() => null,
        };
      // FR-SY-18: never a conflict. It stays, and sync stops for the copy.
      case SendStopped(reason: SyncStop.accountErased):
        await ref.read(syncControllerProvider.notifier).stopForErasedAccount();
        return copyAccountErasedText;
      case SendStopped(:final message):
        return message;
    }
  }

  /// The server accepted [conflict], answering [headers]: the bodies they
  /// name are read and settled into the core with the conflict (A53). When
  /// the read or the settle fails, the conflict is discarded instead, as
  /// before, and a cycle brings in what it changed through the feed.
  ///
  /// The read and the settle (or the discard) run under the sync lock, with
  /// nothing held afterwards ([SyncController.serially]): the settle applies
  /// the records as read, so a cycle's pull between the two would be
  /// overwritten by an older body, and its rewrite of superseded ids could
  /// meet a cycle sending a pending entry that names one.
  Future<String?> _settled(
    ReplicaRepository replica,
    ReplicaConflict conflict,
    SettleHeaders headers,
  ) async {
    final failure = await ref
        .read(syncControllerProvider.notifier)
        .serially(() => _settleOrDiscard(replica, conflict, headers));
    await _reload();
    if (failure != null) return failure;
    _accepted.remove(conflict.id);
    _requestCycle();
    return null;
  }

  /// Under the sync lock: what the conflict settle needs is read and
  /// settled, or the conflict discarded. Answers why the discard failed,
  /// or null.
  Future<String?> _settleOrDiscard(
    ReplicaRepository replica,
    ReplicaConflict conflict,
    SettleHeaders headers,
  ) async {
    final reader = SettlementReader(ref.read(syncServerRepositoryProvider));
    final read = await reader.conflictSettlement(conflict.entry, headers);
    // Why the conflict is discarded instead, or null once settled.
    final String? fallback;
    switch (read) {
      case SettlementLists(:final headers):
        final settled = await replica.conflictSettle(
          conflict.id,
          superseded: headers.superseded,
          records: headers.records,
        );
        fallback = switch (settled) {
          Success<void>() => null,
          Failure<void>() =>
            'the copy did not settle it (${_described(settled)})',
        };
      case SettlementReadFailed(:final failure):
        fallback = 'its records could not be read (${_described(failure)})';
      case SettlementUnreadable():
        fallback = 'the server answered records that could not be read';
    }
    if (fallback == null) return null;
    _log(
      'The Redo of conflict ${conflict.id} was accepted, but $fallback: '
      'discarding it for the feed to bring back.',
    );
    return switch (await replica.discard(conflict.id)) {
      Failure<void>(:final message) => message,
      Success<void>() => null,
    };
  }

  /// A failure's kind and code, for a log line: never its message, which
  /// may quote a record.
  static String _described(Failure<Object?> failure) =>
      [failure.kind.name, ?failure.code].join(' ');

  /// A fallback's reason: the conflict's id and the failure's kind and code,
  /// never a record's body.
  void _log(String message) => developer.log(message, name: 'fortuna.sync');

  void _requestCycle() {
    if (!ref.mounted) return;
    unawaited(ref.read(syncControllerProvider.notifier).requestCycle());
  }
}
