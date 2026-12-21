/// One sync cycle of a local copy (FR-SY-08 to FR-SY-14; contract sections 2
/// to 4).
///
/// In order:
/// 0. the ids an interrupted refusal left in `toRefresh` are fetched and
///    applied;
/// 1. the outbox is sent, oldest first: each entry is settled or refused in
///    the core before the next is sent;
/// 2. with `sendOnly`, the cycle ends there;
/// 3. the server's feed is pulled and applied from the copy's cursor;
/// 4. the attachment files the copy lacks are downloaded, one at a time,
///    until [SyncCycle.run]'s `yieldTo` says other work waits (A70): the
///    rest wait for the next cycle.
///
/// Nothing here is shown to the user: the cycle answers a [CycleOutcome] and
/// the sync controller (Task 10) turns it into a status and a retry.
library;

import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/result/result.dart';
import '../../../core/web/storage_safety.dart';
import '../data/replica_providers.dart';
import '../data/replica_repository.dart';
import '../data/sync_server_repository.dart';
import '../domain/replica.dart';

/// What a cycle came to.
sealed class CycleOutcome {
  const CycleOutcome();
}

/// The outbox was sent as far as it could be and the feed applied, or the
/// pull gave way to the user's writes for [maxCycleRounds] rounds.
final class CycleDone extends CycleOutcome {
  const CycleDone({this.pending = 0, this.conflicts = 0});

  final int pending;
  final int conflicts;
}

/// The cycle stopped for the connection, the sign-in or the payment.
final class CycleStopped extends CycleOutcome {
  const CycleStopped(
    this.reason,
    this.message, {
    this.pending = 0,
    this.conflicts = 0,
  });

  final SyncStop reason;
  final String message;
  final int pending;
  final int conflicts;
}

/// The feed can't be read from the copy's cursor and nothing is pending: the
/// copy must be taken afresh (contract section 4).
final class CycleNeedsFreshCopy extends CycleOutcome {
  const CycleNeedsFreshCopy({this.conflicts = 0});

  final int conflicts;
}

/// The copy's core failed: it couldn't be reached, or it refused a settle
/// (and its fallbacks), a refusal or an apply.
final class CycleFailed extends CycleOutcome {
  const CycleFailed(this.message);

  final String message;
}

/// How many times a cycle sends and pulls before it leaves the pull to the
/// next cycle (the user keeps writing meanwhile).
const maxCycleRounds = 3;

/// `/api/sync/records` takes at most 200 ids (R31).
const recordsChunk = 200;

const _feedLimit = 500;
const _attachmentsLimit = 20;

const _outboxNotEmpty = 'outbox-not-empty';
const _cursorExpired = 'cursor-expired';
const _invalidCursor = 'invalid-cursor';

const _unreadableFeed =
    'The server answered with a change feed that could not be read.';

/// The room the web leaves for downloaded files.
const attachmentRoomNeeded = 100 * 1024 * 1024;

final syncCycleProvider = Provider<SyncCycle>((ref) {
  final isWeb = ref.watch(isWebProvider);
  final storage = ref.watch(storageSafetyProvider);
  return SyncCycle(
    replica: ref.watch(replicaRepositoryProvider),
    server: ref.watch(syncServerRepositoryProvider),
    storageLeft: () => attachmentStorageLeft(isWeb: isWeb, storage: storage),
  );
});

/// Whether files may still be downloaded: on the web, while the browser
/// leaves at least [attachmentRoomNeeded]; elsewhere, and where the browser
/// can't say, always (the core refuses a file it has no room for).
Future<bool> attachmentStorageLeft({
  required bool isWeb,
  required StorageSafety storage,
}) async {
  if (!isWeb) return true;
  try {
    final estimate = await storage.storageEstimate();
    if (estimate == null) return true;
    return estimate.quota - estimate.usage >= attachmentRoomNeeded;
  } on Object {
    return true;
  }
}

void _logToDeveloper(String message) =>
    developer.log(message, name: 'fortuna.sync');

/// What the pull came to.
sealed class _Pulled {
  const _Pulled();
}

/// The feed has no more.
final class _CaughtUp extends _Pulled {
  const _CaughtUp();
}

/// The core refused the page: a write is waiting to be sent.
final class _OutboxNotEmpty extends _Pulled {
  const _OutboxNotEmpty();
}

/// The server can't read the feed from the copy's cursor.
final class _CursorLost extends _Pulled {
  const _CursorLost();
}

final class _PullEnded extends _Pulled {
  const _PullEnded(this.outcome);

  final CycleOutcome outcome;
}

/// What expanding a range answer came to.
sealed class _Expanded {
  const _Expanded();
}

final class _Lists extends _Expanded {
  const _Lists(this.headers, {this.safe = false});

  final SettleHeaders headers;

  /// Whether these are the safe settlement's lists (see
  /// [SyncCycle._safeSettlement]).
  final bool safe;
}

final class _ExpansionEnded extends _Expanded {
  const _ExpansionEnded(this.outcome);

  final CycleOutcome outcome;
}

class SyncCycle {
  SyncCycle({
    required this._replica,
    required this._server,
    required this._storageLeft,
    void Function(String message)? log,
  }) : _log = log ?? _logToDeveloper;

  final ReplicaRepository _replica;
  final SyncServerRepository _server;
  final Future<bool> Function() _storageLeft;

  /// Where the settle's fallbacks are noted: the entry's sequence and the
  /// refusal's kind and code, never a record's body.
  final void Function(String message) _log;

  /// [yieldTo] is asked between attachment files: `true` ends the
  /// attachment step there, so work waiting on the sync lock (a sign-out,
  /// a turn-off, *Send them*) waits for one file, not for all of them.
  Future<CycleOutcome> run({
    bool sendOnly = false,
    bool Function()? yieldTo,
  }) async {
    // 0. Finish the refusals an earlier cycle left half done.
    final start = await _replica.state();
    final ReplicaState started;
    switch (start) {
      case Failure<ReplicaState>(:final message):
        return CycleFailed(message);
      case Success<ReplicaState>(:final value):
        started = value;
    }
    if (await _refresh(started.toRefresh) case final stop?) return stop;

    for (var round = 1; ; round++) {
      // 1. Send.
      if (await _sendAll() case final stop?) return stop;
      if (await _refreshLeftOver() case final stop?) return stop;

      // 2.
      if (sendOnly) return _done();

      // 3. Pull.
      final pulled = await _pull();
      switch (pulled) {
        case _PullEnded(:final outcome):
          return outcome;
        case _CaughtUp():
          return _attachmentsThenDone(yieldTo);
        case _OutboxNotEmpty():
          if (round >= maxCycleRounds) return _done();
        case _CursorLost():
          final state = await _replica.state();
          switch (state) {
            case Failure<ReplicaState>(:final message):
              return CycleFailed(message);
            case Success<ReplicaState>(:final value) when value.pending == 0:
              return CycleNeedsFreshCopy(conflicts: value.conflicts);
            case Success<ReplicaState>(:final value):
              if (round >= maxCycleRounds) {
                return CycleDone(
                  pending: value.pending,
                  conflicts: value.conflicts,
                );
              }
          }
      }
    }
  }

  /// Sends the outbox until it is empty: null, or why the cycle ends.
  ///
  /// Only the head of a fresh read is ever sent. Each settle changes the
  /// entries after it in the core: their base versions (and so `ifMatch`)
  /// take the settled versions, and a superseded device id is rewritten to
  /// the server's in their route, body and base. An entry read before that
  /// would be sent stale, a false 412 or 404. Each refusal also takes its
  /// dependants out. The read is a local call.
  Future<CycleOutcome?> _sendAll() async {
    while (true) {
      final read = await _replica.outbox(limit: 1);
      final OutboxEntry entry;
      switch (read) {
        case Failure<List<OutboxEntry>>(:final message):
          return CycleFailed(message);
        case Success<List<OutboxEntry>>(:final value) when value.isEmpty:
          return null;
        case Success<List<OutboxEntry>>(:final value):
          entry = value.first;
      }

      final outcome = await _server.send(entry);
      switch (outcome) {
        case SendStopped(:final reason, :final message):
          return _stopped(reason, message);
        case SendSettled(:final headers):
          if (await _settle(entry, headers) case final stop?) return stop;
        case SendRefused(:final status, :final code, :final message):
          final refused = await _replica.refuse(
            entry.sequence,
            status: status,
            code: code,
            message: message,
          );
          switch (refused) {
            case Failure<List<String>>(:final message):
              return CycleFailed(message);
            case Success<List<String>>(:final value):
              if (await _refresh(value) case final stop?) return stop;
          }
      }
    }
  }

  /// Reads the bodies the settle needs (R41), expanding a range answer into
  /// the list form, and settles the entry. A range the feed can no longer
  /// read, and a settlement the core refuses, fall back as A38 says (see
  /// [_settleRefused]); the list form is read as before.
  Future<CycleOutcome?> _settle(
    OutboxEntry entry,
    SettleHeaders headers,
  ) async {
    final SettleHeaders complete;
    var safe = false;
    if (headers.range case final range?) {
      final expanded = await _expandRange(entry, headers, range);
      switch (expanded) {
        case _ExpansionEnded(:final outcome):
          return outcome;
        case _Lists(:final headers, safe: final wasSafe):
          complete = headers;
          safe = wasSafe;
      }
    } else {
      final ids = headers.idsToRead(entry);
      var bodies = const <Map<String, Object?>>[];
      if (ids.isNotEmpty) {
        final read = await _server.records(ids.toList());
        switch (read) {
          case Failure<List<Map<String, Object?>>>():
            return _stoppedBy(read);
          case Success<List<Map<String, Object?>>>(:final value):
            bodies = value;
        }
      }
      complete = headers.withRecords(bodies);
    }

    final settled = await _replica.settle(entry.sequence, complete);
    return switch (settled) {
      Success<void>() => null,
      Failure<void>() when _refusedByCore(settled) => _settleRefused(
        entry,
        headers,
        settled,
        safeTried: safe,
      ),
      Failure<void>(:final message) => CycleFailed(message),
    };
  }

  /// The core refused the settlement (A38): once with the safe settlement,
  /// unless it was the one refused, then with nothing, which drops the
  /// records the entry created for the feed to bring back. Only when that is
  /// refused too does the cycle fail.
  Future<CycleOutcome?> _settleRefused(
    OutboxEntry entry,
    SettleHeaders headers,
    Failure<void> refused, {
    required bool safeTried,
  }) async {
    var last = refused;
    if (!safeTried) {
      _log(
        'The copy refused the settle of entry ${entry.sequence} '
        '(${_described(last)}): settling it with the records read by id.',
      );
      final safe = await _safeSettlement(entry, headers);
      switch (safe) {
        case _ExpansionEnded(:final outcome):
          return outcome;
        case _Lists(:final headers):
          final settled = await _replica.settle(entry.sequence, headers);
          switch (settled) {
            case Success<void>():
              return null;
            case Failure<void>() when _refusedByCore(settled):
              last = settled;
            case Failure<void>(:final message):
              return CycleFailed(message);
          }
      }
    }
    _log(
      'The copy refused the safe settle of entry ${entry.sequence} '
      '(${_described(last)}): settling it with nothing; the records it '
      'created are dropped for the feed to bring back.',
    );
    final settled = await _replica.settle(
      entry.sequence,
      const SettleHeaders(),
    );
    return switch (settled) {
      Success<void>() => null,
      Failure<void>(:final message) => CycleFailed(message),
    };
  }

  /// The safe settlement (A38): the target, the entry's assigned ids and the
  /// server ids in `Fortuna-Superseded`, read by id. Each `upsert` goes into
  /// both `versions` and `records`, so the core stores it at its own version
  /// and substitutes nothing into later entries (R38a). An id answered
  /// `purge` is left out of both lists and of `purged`: the settle drops or
  /// re-keys it.
  Future<_Expanded> _safeSettlement(
    OutboxEntry entry,
    SettleHeaders headers,
  ) async {
    final ids = {
      ...entry.baseVersions.keys,
      ...entry.assignedIds.values,
      ...headers.superseded.values,
    }.toList();
    final versions = <String, int>{};
    final records = <String, Map<String, Object?>>{};
    for (var i = 0; i < ids.length; i += recordsChunk) {
      final end = i + recordsChunk < ids.length ? i + recordsChunk : ids.length;
      final read = await _server.records(ids.sublist(i, end));
      switch (read) {
        case Failure<List<Map<String, Object?>>>():
          return _ExpansionEnded(await _stoppedBy(read));
        case Success<List<Map<String, Object?>>>(:final value):
          for (final change in value) {
            final (id, version, kind) = (
              change['id'],
              change['version'],
              change['kind'],
            );
            if (kind == 'purge') continue;
            if (id is! String || version is! num || kind != 'upsert') {
              return _ExpansionEnded(await _unreadable());
            }
            versions[id] = version.toInt();
            records[id] = change;
          }
      }
    }
    return _Lists(
      SettleHeaders(
        versions: versions,
        superseded: headers.superseded,
        records: records.values.toList(),
      ),
      safe: true,
    );
  }

  /// Whether the core refused [failure]'s settlement: a 4xx. A 5xx (the
  /// core's own failure, or a 501), an answer that couldn't be read, or no
  /// answer at all is not a refusal, and has no fallback.
  bool _refusedByCore(Failure<void> failure) => switch (failure.kind) {
    FailureKind.serverError ||
    FailureKind.unreachable ||
    FailureKind.unavailableOffline => false,
    _ => true,
  };

  /// A refusal's kind and code, for a log line: never its message, which
  /// may quote a record.
  String _described(Failure<void> failure) =>
      [failure.kind.name, ?failure.code].join(' ');

  /// The range form (contract section 2): the feed's changes after
  /// `range.after` up to `range.through` become the lists, and the ids the
  /// range can't name (the entry's assigned ids it doesn't name, the server
  /// ids in `Fortuna-Superseded`) are read by id, as observed ids are. The
  /// feed is only read here: nothing is applied and the cursor stays. A feed
  /// that answers `cursor-expired` or `invalid-cursor` while it is paged
  /// gives the safe settlement instead (A38).
  ///
  /// The server's journal keeps one row per record, so a record this request
  /// wrote that another writer changed afterwards has moved past `through`
  /// and isn't named. That is safe: it takes no version without its body,
  /// and a target left without a version keeps its base, so a later edit of
  /// it gets a legitimate 412 instead of overwriting the other change.
  Future<_Expanded> _expandRange(
    OutboxEntry entry,
    SettleHeaders headers,
    SettleRange range,
  ) async {
    final created = {
      ...entry.baseVersions.keys,
      for (final id in entry.assignedIds.values)
        if (!headers.superseded.containsKey(id)) id,
    };
    final versions = <String, int>{};
    final purged = <String>{};
    final records = <String, Map<String, Object?>>{};
    final named = <String>{};

    var after = range.after;
    pages:
    while (true) {
      final read = await _server.changes(after: after, limit: _feedLimit);
      final Map<String, Object?> page;
      switch (read) {
        case Failure<Map<String, Object?>>(:final code)
            when code == _cursorExpired || code == _invalidCursor:
          _log(
            'The feed range of entry ${entry.sequence} could not be read '
            '($code): settling it with the records read by id.',
          );
          return _safeSettlement(entry, headers);
        case Failure<Map<String, Object?>>():
          return _ExpansionEnded(await _stoppedBy(read));
        case Success<Map<String, Object?>>(:final value):
          page = value;
      }
      final changes = _changesOf(page);
      if (changes == null) return _ExpansionEnded(await _unreadable());
      for (final change in changes) {
        final (id, sequence, version) = (
          change['id'],
          change['sequence'],
          change['version'],
        );
        final kind = change['kind'];
        if (id is! String ||
            sequence is! num ||
            version is! num ||
            (kind != 'upsert' && kind != 'purge')) {
          return _ExpansionEnded(await _unreadable());
        }
        if (sequence > range.through) break pages;
        named.add(id);
        // Each id ends as its last change in the range left it.
        if (kind == 'purge') {
          versions.remove(id);
          records.remove(id);
          purged.add(id);
        } else {
          purged.remove(id);
          versions[id] = version.toInt();
          if (!created.contains(id)) records[id] = change;
        }
      }
      if (page['hasMore'] != true) break;
      final next = page['cursor'];
      if (next is! String || next.isEmpty || next == after) {
        return _ExpansionEnded(await _unreadable());
      }
      after = next;
    }

    final unnamed = [
      for (final id in {
        ...entry.assignedIds.values,
        ...headers.superseded.values,
      })
        if (!named.contains(id)) id,
    ];
    if (unnamed.isNotEmpty) {
      final read = await _server.records(unnamed);
      switch (read) {
        case Failure<List<Map<String, Object?>>>():
          return _ExpansionEnded(await _stoppedBy(read));
        case Success<List<Map<String, Object?>>>(:final value):
          for (final change in value) {
            final (id, version, kind) = (
              change['id'],
              change['version'],
              change['kind'],
            );
            // A purge here is an id the server doesn't hold: the settle
            // drops or re-keys it.
            if (kind == 'purge') continue;
            if (id is! String || version is! num || kind != 'upsert') {
              return _ExpansionEnded(await _unreadable());
            }
            versions[id] = version.toInt();
            records[id] = change;
          }
      }
    }

    return _Lists(
      SettleHeaders(
        versions: versions,
        purged: purged.toList(),
        superseded: headers.superseded,
        records: records.values.toList(),
      ),
    );
  }

  /// Fetches [ids] from the server and applies them, 200 at a time, each
  /// chunk before the next is read. A chunk a pending entry still names
  /// (409 `outbox-not-empty`) stays in `toRefresh` for later (R39).
  Future<CycleOutcome?> _refresh(List<String> ids) async {
    for (var i = 0; i < ids.length; i += recordsChunk) {
      final end = i + recordsChunk < ids.length ? i + recordsChunk : ids.length;
      final read = await _server.records(ids.sublist(i, end));
      final List<Map<String, Object?>> bodies;
      switch (read) {
        case Failure<List<Map<String, Object?>>>():
          return _stoppedBy(read);
        case Success<List<Map<String, Object?>>>(:final value):
          bodies = value;
      }
      final applied = await _replica.applyRecords(bodies);
      if (applied case Failure<void>(:final code, :final message)) {
        if (code != _outboxNotEmpty) return CycleFailed(message);
      }
    }
    return null;
  }

  /// Once the outbox is empty, the ids an earlier refresh had to leave.
  Future<CycleOutcome?> _refreshLeftOver() async {
    final state = await _replica.state();
    return switch (state) {
      Failure<ReplicaState>(:final message) => CycleFailed(message),
      Success<ReplicaState>(:final value) => _refresh(value.toRefresh),
    };
  }

  /// Applies the feed from the copy's cursor until it has no more.
  Future<_Pulled> _pull() async {
    final state = await _replica.state();
    String? after;
    switch (state) {
      case Failure<ReplicaState>(:final message):
        return _PullEnded(CycleFailed(message));
      case Success<ReplicaState>(:final value):
        after = value.cursor.isEmpty ? null : value.cursor;
    }

    while (true) {
      final read = await _server.changes(after: after, limit: _feedLimit);
      final Map<String, Object?> page;
      switch (read) {
        case Failure<Map<String, Object?>>(:final code)
            when code == _cursorExpired || code == _invalidCursor:
          return const _CursorLost();
        // Includes the feed's 404 with no code: sync is off on the server.
        case Failure<Map<String, Object?>>():
          return _PullEnded(await _stoppedBy(read));
        case Success<Map<String, Object?>>(:final value):
          page = value;
      }
      final hasMore = page['hasMore'] == true;
      final next = page['cursor'];
      if (_changesOf(page) == null ||
          next is! String ||
          (hasMore && (next.isEmpty || next == after))) {
        return _PullEnded(await _unreadable());
      }

      final applied = await _replica.applyChanges(page);
      switch (applied) {
        case Failure<void>(:final code) when code == _outboxNotEmpty:
          return const _OutboxNotEmpty();
        case Failure<void>(:final message):
          return _PullEnded(CycleFailed(message));
        case Success<void>():
          if (!hasMore) return const _CaughtUp();
          after = next;
      }
    }
  }

  /// Downloads the files the copy lacks, newest first. A file the server
  /// doesn't have is skipped for this cycle; any other failure, no room
  /// left, or [yieldTo] answering `true` before a file, ends this step only.
  Future<CycleOutcome> _attachmentsThenDone(bool Function()? yieldTo) async {
    final skipped = <String>{};
    final handled = <String>{};
    files:
    while (true) {
      final read = await _replica.missingAttachments(
        // The skipped files stay missing: read past them.
        limit: _attachmentsLimit + skipped.length,
      );
      if (read is! Success<List<String>>) break;
      final ids = [
        for (final id in read.value)
          if (!handled.contains(id)) id,
      ];
      if (ids.isEmpty) break;
      for (final id in ids) {
        if (yieldTo?.call() ?? false) break files;
        if (!await _storageLeft()) break files;
        handled.add(id);
        final file = await _server.attachment(id);
        switch (file) {
          case Failure<Uint8List>(kind: FailureKind.notFound):
            skipped.add(id);
          case Failure<Uint8List>():
            break files;
          case Success<Uint8List>(:final value):
            final stored = await _replica.storeAttachment(id, value);
            if (stored is Failure<void>) break files;
        }
      }
    }
    return _done();
  }

  List<Map<String, Object?>>? _changesOf(Map<String, Object?> page) {
    final changes = page['changes'];
    if (changes is! List || changes.any((c) => c is! Map)) return null;
    return [for (final c in changes) (c as Map).cast<String, Object?>()];
  }

  Future<CycleOutcome> _done() async {
    final state = await _replica.state();
    return switch (state) {
      Failure<ReplicaState>(:final message) => CycleFailed(message),
      Success<ReplicaState>(:final value) => CycleDone(
        pending: value.pending,
        conflicts: value.conflicts,
      ),
    };
  }

  /// A server read's failure, mapped as `send` maps one.
  Future<CycleOutcome> _stoppedBy(Failure<Object?> failure) =>
      _stopped(switch (failure.kind) {
        FailureKind.unauthenticated => SyncStop.signIn,
        FailureKind.paymentRequired => SyncStop.payment,
        FailureKind.unreachable => SyncStop.unreachable,
        // An answer sync can't go on with: said, not "Offline" (M2).
        _ => SyncStop.serverProblem,
      }, failure.message);

  Future<CycleOutcome> _unreadable() =>
      _stopped(SyncStop.serverProblem, _unreadableFeed);

  Future<CycleOutcome> _stopped(SyncStop reason, String message) async {
    final state = await _replica.state();
    return switch (state) {
      Failure<ReplicaState>(:final message) => CycleFailed(message),
      Success<ReplicaState>(:final value) => CycleStopped(
        reason,
        message,
        pending: value.pending,
        conflicts: value.conflicts,
      ),
    };
  }
}
