/// Reads from the server what a settle needs (contract sections 2 and 4):
/// a range answer expanded into the list form, the safe settlement when the
/// feed can no longer read the range (A38), and the bodies a Redo's conflict
/// settle carries (A53).
///
/// Shared by the sync cycle, which settles outbox entries, and the conflict
/// list, which settles a Redo the server accepted. Nothing here writes to
/// the core: it only reads the server.
library;

import 'dart:developer' as developer;

import '../../../core/result/result.dart';
import '../data/sync_server_repository.dart';
import '../domain/replica.dart';

/// `/api/sync/records` takes at most 200 ids (R31).
const recordsChunk = 200;

const _feedLimit = 500;
const _cursorExpired = 'cursor-expired';
const _invalidCursor = 'invalid-cursor';

void _logToDeveloper(String message) =>
    developer.log(message, name: 'fortuna.sync');

/// What reading a settlement came to.
sealed class SettlementRead {
  const SettlementRead();
}

/// The lists, ready for the core.
final class SettlementLists extends SettlementRead {
  const SettlementLists(this.headers, {this.safe = false});

  final SettleHeaders headers;

  /// Whether these are the safe settlement's lists (see
  /// [SettlementReader.safeSettlement]).
  final bool safe;
}

/// A read of the server failed.
final class SettlementReadFailed extends SettlementRead {
  const SettlementReadFailed(this.failure);

  final Failure<Object?> failure;
}

/// The server answered with a feed or records that could not be read.
final class SettlementUnreadable extends SettlementRead {
  const SettlementUnreadable();
}

/// The feed page's changes, or null when they can't be read.
List<Map<String, Object?>>? changesOfPage(Map<String, Object?> page) {
  final changes = page['changes'];
  if (changes is! List || changes.any((c) => c is! Map)) return null;
  return [for (final c in changes) (c as Map).cast<String, Object?>()];
}

class SettlementReader {
  SettlementReader(this._server, {void Function(String message)? log})
    : _log = log ?? _logToDeveloper;

  final SyncServerRepository _server;

  /// Where a range read by id instead is noted: the entry's sequence and
  /// the feed's code, never a record's body.
  final void Function(String message) _log;

  /// The safe settlement (A38): the target, the entry's assigned ids and the
  /// server ids in `Fortuna-Superseded`, read by id. Each `upsert` goes into
  /// both `versions` and `records`, so the core stores it at its own version
  /// and substitutes nothing into later entries (R38a). An id answered
  /// `purge` is left out of both lists and of `purged`: the settle drops or
  /// re-keys it.
  Future<SettlementRead> safeSettlement(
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
          return SettlementReadFailed(read);
        case Success<List<Map<String, Object?>>>(:final value):
          for (final change in value) {
            final (id, version, kind) = (
              change['id'],
              change['version'],
              change['kind'],
            );
            if (kind == 'purge') continue;
            if (id is! String || version is! num || kind != 'upsert') {
              return const SettlementUnreadable();
            }
            versions[id] = version.toInt();
            records[id] = change;
          }
      }
    }
    return SettlementLists(
      SettleHeaders(
        versions: versions,
        superseded: headers.superseded,
        records: records.values.toList(),
      ),
      safe: true,
    );
  }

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
  Future<SettlementRead> expandRange(
    OutboxEntry entry,
    SettleHeaders headers,
    SettleRange range,
  ) async {
    final created = _created(entry, headers);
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
          return safeSettlement(entry, headers);
        case Failure<Map<String, Object?>>():
          return SettlementReadFailed(read);
        case Success<Map<String, Object?>>(:final value):
          page = value;
      }
      final changes = changesOfPage(page);
      if (changes == null) return const SettlementUnreadable();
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
          return const SettlementUnreadable();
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
        return const SettlementUnreadable();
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
          return SettlementReadFailed(read);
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
              return const SettlementUnreadable();
            }
            versions[id] = version.toInt();
            records[id] = change;
          }
      }
    }

    return SettlementLists(
      SettleHeaders(
        versions: versions,
        purged: purged.toList(),
        superseded: headers.superseded,
        records: records.values.toList(),
      ),
    );
  }

  /// What a Redo's conflict settle carries (contract section 4, A53): the
  /// server's `Fortuna-Superseded`, and the bodies of every id in the
  /// answer's versions (a range expanded as for a settle, falling back the
  /// same way), purged and observed lists, the server ids in
  /// `Fortuna-Superseded`, and the conflict's target and assigned ids the
  /// server didn't supersede. A body the range's feed already carried is
  /// used as it is; every other id is read by id, [recordsChunk] at a time.
  /// A purge is passed as the server answered it, and a device id the
  /// server superseded is never read: the settle rewrites it.
  Future<SettlementRead> conflictSettlement(
    OutboxEntry entry,
    SettleHeaders headers,
  ) async {
    var lists = headers;
    if (headers.range case final range?) {
      switch (await expandRange(entry, headers, range)) {
        case final SettlementLists expanded:
          lists = expanded.headers;
        case final ended:
          return ended;
      }
    }

    final records = <String, Map<String, Object?>>{
      for (final change in lists.records)
        if (change['id'] case final String id) id: change,
    };
    final ids = [
      for (final id in {
        ...lists.versions.keys,
        ...lists.purged,
        ...lists.observed,
        ...lists.superseded.values,
        ..._created(entry, headers),
      })
        if (!records.containsKey(id) && !lists.superseded.containsKey(id)) id,
    ];
    for (var i = 0; i < ids.length; i += recordsChunk) {
      final end = i + recordsChunk < ids.length ? i + recordsChunk : ids.length;
      final read = await _server.records(ids.sublist(i, end));
      switch (read) {
        case Failure<List<Map<String, Object?>>>():
          return SettlementReadFailed(read);
        case Success<List<Map<String, Object?>>>(:final value):
          for (final change in value) {
            final (id, kind) = (change['id'], change['kind']);
            if (id is! String || (kind != 'upsert' && kind != 'purge')) {
              return const SettlementUnreadable();
            }
            records[id] = change;
          }
      }
    }
    return SettlementLists(
      SettleHeaders(
        superseded: headers.superseded,
        records: records.values.toList(),
      ),
    );
  }

  /// The records the write itself created or targeted: its target and the
  /// assigned ids the server didn't supersede.
  static Set<String> _created(OutboxEntry entry, SettleHeaders headers) => {
    ...entry.baseVersions.keys,
    for (final id in entry.assignedIds.values)
      if (!headers.superseded.containsKey(id)) id,
  };
}
