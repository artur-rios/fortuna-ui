/// In-memory stand-ins for the copy's core and the server's sync routes, for
/// the sync cycle's tests.
///
/// [FakeReplica] models what the cycle depends on in the core's replica store
/// (`native/fortuna-core/src/persistence/replica_store.rs` and
/// `replica_store/conflicts.rs`):
/// - `settle` applies the settlement in the core's order (superseded,
///   records, versions of the target and unsuperseded assigned ids only,
///   purged, dropped assigned ids) and removes the entry; an unknown sequence
///   is a 404;
/// - `refuse` moves the entry and every later entry naming one of the moved
///   entries' records (transitively) to the conflicts, puts their records in
///   `toRefresh` and answers them, sorted;
/// - `applyRecords` answers 409 `outbox-not-empty` when a pending entry names
///   one of the ids, and applies nothing; otherwise applies verbatim and
///   removes the ids from `toRefresh`;
/// - `conflictSettle` rewrites superseded ids everywhere, applies the records
///   verbatim and removes the conflict, as `settle_conflict` does;
/// - `applyChanges` answers 409 `outbox-not-empty` while any entry is pending;
///   otherwise applies verbatim and stores the page's cursor.
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_repository.dart';
import 'package:fortuna_ui/features/local_copy/data/sync_server_repository.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';

const outboxNotEmpty = 'outbox-not-empty';

final _guid = RegExp(
  '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
  caseSensitive: false,
);
const coreUnreachableMessage = "This device's copy could not be opened.";

/// A change of the feed or of `/api/sync/records` (contract section 3).
Map<String, Object?> upsert(
  String id,
  int version, {
  String resource = 'transactions',
  Map<String, Object?>? record,
}) => {
  'sequence': version,
  'resource': resource,
  'id': id,
  'kind': 'upsert',
  'version': version,
  'record': record ?? {'id': id, 'v': version},
};

Map<String, Object?> purge(String id, int sequence) => {
  'sequence': sequence,
  'resource': 'transactions',
  'id': id,
  'kind': 'purge',
  'version': sequence,
  'record': null,
};

/// What `/api/sync/records` answers for an id the account doesn't have.
Map<String, Object?> unknownRecord(String id) => {
  'sequence': 0,
  'resource': null,
  'id': id,
  'kind': 'purge',
  'version': 0,
  'record': null,
};

Map<String, Object?> feedPage(
  List<Map<String, Object?>> changes, {
  required String cursor,
  bool hasMore = false,
}) => {
  'changes': changes,
  'rates': const <Object?>[],
  'cursor': cursor,
  'hasMore': hasMore,
};

Failure<T> failure<T>(FailureKind kind, {String? code, String message = 'x'}) =>
    Failure<T>(message: message, kind: kind, code: code);

/// Both fakes, writing to one log so a test can read the order of calls.
class ReplicaRig {
  ReplicaRig() {
    replica = FakeReplica(log);
    server = FakeSyncServer(log);
  }

  final List<String> log = [];
  late final FakeReplica replica;
  late final FakeSyncServer server;

  /// A record both sides hold at [version], as a copy's start leaves it.
  void seed(String id, int version) {
    replica.records[id] = upsert(id, version);
    replica.versions[id] = version;
    server.versions[id] = version;
  }

  /// The calls whose log line starts with one of [prefixes], in order.
  List<String> only(List<String> prefixes) => [
    for (final line in log)
      if (prefixes.any(line.startsWith)) line,
  ];
}

class FakeConflict {
  FakeConflict({
    required this.entry,
    required this.status,
    required this.code,
    required this.message,
    required this.dependsOn,
    String? id,
    this.refusedAt = '2026-12-21T10:00:00Z',
  }) : id = id ?? 'conflict-${entry.sequence}';

  OutboxEntry entry;
  final String id;
  int status;
  String? code;
  String message;
  int? dependsOn;
  String refusedAt;
}

class FakeReplica implements ReplicaRepository {
  FakeReplica(this.log);

  final List<String> log;

  final List<OutboxEntry> pending = [];

  /// The records each entry touched (the core's `touched_json`), by sequence;
  /// the entry's target when absent.
  final Map<int, Set<String>> touched = {};

  /// Each entry's target (the core's `target_id`), by sequence: the record
  /// its `ifMatch` is read from.
  final Map<int, String> targets = {};

  final List<FakeConflict> conflictList = [];

  /// The stored records, id → the change that stored it.
  final Map<String, Map<String, Object?>> records = {};

  /// Each stored record's `sync_version`.
  final Map<String, int> versions = {};

  final SplayTreeSet<String> toRefresh = SplayTreeSet();
  String cursor = 'c0';

  /// Missing attachment files, newest first.
  final List<String> missing = [];
  final Map<String, Uint8List> files = {};

  /// Each settle's body, by sequence.
  final Map<int, Map<String, Object?>> settledWith = {};

  /// Each page `applyChanges` applied, as it was handed over.
  final List<Map<String, Object?>> appliedPages = [];

  /// Each `applyRecords` call that applied, as handed over.
  final List<List<Map<String, Object?>>> appliedRecords = [];

  /// When false, every call fails as an unreachable core does.
  bool reachable = true;

  /// Failures answered by the next settles, in order.
  final List<Failure<void>> settleFailures = [];

  int _nextSequence = 1;

  /// Adds a pending entry, as a write made on the device does.
  OutboxEntry write({
    String method = 'POST',
    String? route,
    Object? body,
    Map<String, String> assignedIds = const {},
    Map<String, int> baseVersions = const {},
    Set<String>? touches,
  }) {
    final sequence = _nextSequence++;
    final target = baseVersions.keys.firstOrNull;
    if (target != null) targets[sequence] = target;
    final entry = OutboxEntry(
      sequence: sequence,
      replayId: 'r$sequence',
      method: method,
      route: route ?? '/api/transactions',
      query: null,
      body: body,
      upload: null,
      assignedIds: assignedIds,
      baseVersions: baseVersions,
      ifMatch: target == null ? null : baseVersions[target],
      madeAt: '2026-12-21T10:00:00Z',
    );
    pending.add(entry);
    if (touches != null) touched[sequence] = touches;
    return entry;
  }

  Failure<T> _unreachable<T>() => Failure<T>(
    message: coreUnreachableMessage,
    kind: FailureKind.serverError,
  );

  Set<String> _recordsOf(OutboxEntry entry) => {
    ...entry.assignedIds.values,
    ...?touched[entry.sequence],
    if (!touched.containsKey(entry.sequence)) ...entry.baseVersions.keys,
  };

  /// The core's `entry_names_any`: the route, query or body text holds one
  /// of [ids], or its assigned ids, touched records or target do.
  bool _names(OutboxEntry entry, Set<String> ids) {
    final text = [
      entry.route,
      jsonEncode(entry.query),
      jsonEncode(entry.body),
    ].join('\n').toLowerCase();
    final own = {
      ...entry.assignedIds.values,
      ...?touched[entry.sequence],
      ...entry.baseVersions.keys,
    };
    return ids.any((id) => text.contains(id.toLowerCase()) || own.contains(id));
  }

  void _apply(Map<String, Object?> change) {
    final id = change['id']! as String;
    if (change['kind'] == 'upsert') {
      records[id] = change;
      versions[id] = (change['version']! as num).toInt();
    } else {
      records.remove(id);
      versions.remove(id);
    }
  }

  /// Whether the copy's start has completed (`cursor` not null).
  bool ready = true;

  @override
  Future<Result<ReplicaState>> state() async {
    if (!reachable) return _unreachable();
    log.add('state');
    return Success(
      ReplicaState(
        serverAddress: 'https://fortuna.test',
        subject: 'subject',
        cursor: cursor,
        pending: pending.length,
        outboxTail: _nextSequence - 1,
        conflicts: conflictList.length,
        missingAttachments: missing.length,
        toRefresh: toRefresh.toList(),
        ready: ready,
      ),
    );
  }

  @override
  Future<Result<List<OutboxEntry>>> outbox({int limit = 100}) async {
    if (!reachable) return _unreachable();
    return Success(pending.take(limit).toList());
  }

  @override
  Future<Result<void>> settle(int sequence, SettleHeaders headers) async {
    // The real client builds the body first, and refuses an unexpanded range.
    final body = headers.toJson();
    if (!reachable) return _unreachable();
    if (settleFailures.isNotEmpty) {
      log.add('settle $sequence failed');
      return settleFailures.removeAt(0);
    }
    final index = pending.indexWhere((e) => e.sequence == sequence);
    if (index < 0) {
      return failure(FailureKind.notFound, message: 'No such entry.');
    }
    final entry = pending[index];
    log.add('settle $sequence');
    settledWith[sequence] = body;

    final carried = {
      for (final r in headers.records)
        if (r['kind'] == 'upsert') r['id']! as String,
    };
    final inRecords = {for (final r in headers.records) r['id']! as String};
    // 1. Superseded: re-keyed only when no body is carried for the server id.
    for (final MapEntry(key: device, value: server)
        in headers.superseded.entries) {
      _rewriteEntries(sequence, device, server);
      final record = records.remove(device);
      final version = versions.remove(device);
      if (!carried.contains(server) && record != null) {
        records[server] = record;
        if (version != null) versions[server] = version;
      }
    }
    // 2. Records, verbatim, each at its own version.
    headers.records.forEach(_apply);
    // 3. Versions of the target and the unsuperseded assigned ids only, never
    //    of an id in records; substituted into later entries.
    final created = {
      for (final id in entry.assignedIds.values)
        if (!headers.superseded.containsKey(id)) id,
    };
    final substituted = {
      for (final e in headers.versions.entries)
        if ((targets[sequence] == e.key || created.contains(e.key)) &&
            !inRecords.contains(e.key))
          e.key: e.value,
    };
    versions.addAll(substituted);
    for (var i = index + 1; i < pending.length; i++) {
      pending[i] = _substituted(pending[i], substituted);
    }
    // 4. Purged.
    for (final id in headers.purged) {
      records.remove(id);
      versions.remove(id);
    }
    // 5. Assigned ids neither versioned nor superseded are dropped.
    for (final id in entry.assignedIds.values) {
      if (!headers.versions.containsKey(id) &&
          !headers.superseded.containsKey(id)) {
        records.remove(id);
        versions.remove(id);
      }
    }
    // 6. The entry.
    pending.removeAt(index);
    return const Success(null);
  }

  /// The core's `substitute_base_versions`: a later entry takes a settled
  /// version where its base names the id or the id is its target; its
  /// `ifMatch` is read from its target's base again.
  OutboxEntry _substituted(OutboxEntry entry, Map<String, int> versions) {
    final target = targets[entry.sequence];
    final hit = versions.keys.where(
      (id) => entry.baseVersions.containsKey(id) || target == id,
    );
    if (hit.isEmpty) return entry;
    return _rebuilt(
      entry,
      baseVersions: {
        ...entry.baseVersions,
        for (final id in hit) id: versions[id]!,
      },
    );
  }

  /// The core's `rewrite_entries`: every other pending entry and conflict
  /// naming [from] names [to] instead, in its route, query, body, assigned
  /// ids, base versions (re-keyed), target and touched records.
  void _rewriteEntries(int settled, String from, String to) {
    final pattern = RegExp(RegExp.escape(from), caseSensitive: false);
    OutboxEntry rewritten(OutboxEntry entry) {
      final sequence = entry.sequence;
      if (targets[sequence]?.toLowerCase() == from.toLowerCase()) {
        targets[sequence] = to;
      }
      final touches = touched[sequence];
      if (touches != null && touches.remove(from)) touches.add(to);
      Object? json(Object? value) =>
          jsonDecode(jsonEncode(value).replaceAll(pattern, to));
      final base = <String, int>{};
      for (final e in entry.baseVersions.entries) {
        if (e.key.toLowerCase() == from.toLowerCase()) continue;
        base[e.key] = e.value;
      }
      for (final e in entry.baseVersions.entries) {
        if (e.key.toLowerCase() == from.toLowerCase()) {
          base.putIfAbsent(to, () => e.value);
        }
      }
      return _rebuilt(
        entry,
        route: entry.route.replaceAll(pattern, to),
        query: json(entry.query),
        body: json(entry.body),
        assignedIds: {
          for (final e in entry.assignedIds.entries)
            e.key: e.value.toLowerCase() == from.toLowerCase() ? to : e.value,
        },
        baseVersions: base,
      );
    }

    for (var i = 0; i < pending.length; i++) {
      if (pending[i].sequence != settled) pending[i] = rewritten(pending[i]);
    }
    for (final conflict in conflictList) {
      conflict.entry = rewritten(conflict.entry);
    }
  }

  OutboxEntry _rebuilt(
    OutboxEntry entry, {
    String? route,
    Object? query,
    Object? body,
    Map<String, String>? assignedIds,
    Map<String, int>? baseVersions,
  }) {
    final base = baseVersions ?? entry.baseVersions;
    final target = targets[entry.sequence];
    return OutboxEntry(
      sequence: entry.sequence,
      replayId: entry.replayId,
      method: entry.method,
      route: route ?? entry.route,
      query: query ?? entry.query,
      body: body ?? entry.body,
      upload: entry.upload,
      assignedIds: assignedIds ?? entry.assignedIds,
      baseVersions: base,
      ifMatch: target == null ? null : base[target],
      madeAt: entry.madeAt,
    );
  }

  @override
  Future<Result<List<String>>> refuse(
    int sequence, {
    required int status,
    String? code,
    required String message,
  }) async {
    if (!reachable) return _unreachable();
    log.add('refuse $sequence');
    final start = pending.indexWhere((e) => e.sequence == sequence);
    if (start < 0) {
      return failure(FailureKind.notFound, message: 'No such entry.');
    }
    final refused = _recordsOf(pending[start]);
    final moved = <(OutboxEntry, Set<String>, int?)>[
      (pending[start], {...refused}, null),
    ];
    for (final entry in pending.skip(start + 1)) {
      if (!_names(entry, refused)) continue;
      final dependsOn = moved
          .firstWhere((m) => _names(entry, m.$2))
          .$1
          .sequence;
      final own = _recordsOf(entry);
      refused.addAll(own);
      moved.add((entry, own, dependsOn));
    }
    for (final (entry, _, dependsOn) in moved) {
      conflictList.add(
        FakeConflict(
          entry: entry,
          status: status,
          code: dependsOn == null ? code : 'depends-on-refused-change',
          message: dependsOn == null ? message : 'depends on a refused change',
          dependsOn: dependsOn,
        ),
      );
      pending.remove(entry);
    }
    toRefresh.addAll(refused);
    return Success(refused.toList()..sort());
  }

  @override
  Future<Result<void>> applyRecords(List<Map<String, Object?>> records) async {
    if (!reachable) return _unreachable();
    final ids = {for (final r in records) r['id']! as String};
    if (pending.any((e) => _names(e, ids))) {
      log.add('applyRecords 409');
      return failure(FailureKind.conflict, code: outboxNotEmpty);
    }
    log.add('applyRecords ${records.length}');
    appliedRecords.add(records);
    records.forEach(_apply);
    toRefresh.removeAll(ids);
    return const Success(null);
  }

  @override
  Future<Result<void>> applyChanges(Map<String, Object?> page) async {
    if (!reachable) return _unreachable();
    if (pending.isNotEmpty) {
      log.add('applyChanges 409');
      return failure(FailureKind.conflict, code: outboxNotEmpty);
    }
    log.add('applyChanges ${page['cursor']}');
    appliedPages.add(page);
    for (final change in (page['changes']! as List)) {
      _apply((change as Map).cast<String, Object?>());
    }
    cursor = page['cursor']! as String;
    return const Success(null);
  }

  /// Each `conflicts` read, counted.
  int conflictReads = 0;

  @override
  Future<Result<List<ReplicaConflict>>> conflicts() async {
    if (!reachable) return _unreachable();
    conflictReads++;
    return Success([
      for (final c in conflictList)
        ReplicaConflict(
          entry: c.entry,
          id: c.id,
          refusedAt: c.refusedAt,
          status: c.status,
          code: c.code,
          message: c.message,
          dependsOn: c.dependsOn,
        ),
    ]);
  }

  /// Failures answered by the next discards, in order.
  final List<Failure<void>> discardFailures = [];

  /// The core's `discard_conflict`: removes the conflict, and nothing else.
  @override
  Future<Result<void>> discard(String conflictId) async {
    if (!reachable) return _unreachable();
    if (discardFailures.isNotEmpty) return discardFailures.removeAt(0);
    final before = conflictList.length;
    conflictList.removeWhere((c) => c.id == conflictId);
    if (conflictList.length == before) {
      return failure(FailureKind.notFound, message: 'No such conflict.');
    }
    log.add('discard $conflictId');
    return const Success(null);
  }

  /// Each `conflictSettle` body that settled, by conflict id.
  final Map<String, Map<String, Object?>> conflictSettledWith = {};

  /// Failures answered by the next conflict settles, in order.
  final List<Failure<void>> conflictSettleFailures = [];

  /// The core's `settle_conflict`: (1) each superseded device id becomes the
  /// server's in every record, pending entry and other conflict (re-keyed
  /// only when no body is carried for the server id); (2) records applied
  /// verbatim at their own versions, leaving `toRefresh`, nothing
  /// substituted; (3) the conflict removed. An unknown conflict is a 404.
  @override
  Future<Result<void>> conflictSettle(
    String conflictId, {
    required Map<String, String> superseded,
    required List<Map<String, Object?>> records,
  }) async {
    if (!reachable) return _unreachable();
    if (conflictSettleFailures.isNotEmpty) {
      log.add('conflictSettle $conflictId failed');
      return conflictSettleFailures.removeAt(0);
    }
    final index = conflictList.indexWhere((c) => c.id == conflictId);
    if (index < 0) {
      return failure(FailureKind.notFound, message: 'No such conflict.');
    }
    log.add('conflictSettle $conflictId');
    conflictSettledWith[conflictId] = {
      'superseded': superseded,
      'records': records,
    };
    final carried = {
      for (final r in records)
        if (r['kind'] == 'upsert') r['id']! as String,
    };
    for (final MapEntry(key: device, value: server) in superseded.entries) {
      _rewriteEntries(-1, device, server);
      final record = this.records.remove(device);
      final version = versions.remove(device);
      if (!carried.contains(server) && record != null) {
        this.records[server] = record;
        if (version != null) versions[server] = version;
      }
      if (toRefresh.remove(device)) toRefresh.add(server);
    }
    records.forEach(_apply);
    toRefresh.removeAll({for (final r in records) r['id']! as String});
    conflictList.removeWhere((c) => c.id == conflictId);
    return const Success(null);
  }

  /// The core's `refuse_conflict_again`: the new reason, depending on
  /// nothing, in the same place.
  @override
  Future<Result<void>> refusedAgain(
    String conflictId, {
    required int status,
    String? code,
    required String message,
  }) async {
    if (!reachable) return _unreachable();
    final conflict = conflictList.where((c) => c.id == conflictId).firstOrNull;
    if (conflict == null) {
      return failure(FailureKind.notFound, message: 'No such conflict.');
    }
    log.add('refusedAgain $conflictId $status');
    conflict
      ..status = status
      ..code = code
      ..message = message
      ..dependsOn = null
      ..refusedAt = '2026-12-21T11:00:00Z';
    return const Success(null);
  }

  @override
  Future<Result<List<String>>> missingAttachments({int limit = 20}) async {
    if (!reachable) return _unreachable();
    log.add('missing $limit');
    return Success(missing.take(limit).toList());
  }

  @override
  Future<Result<void>> storeAttachment(String id, Uint8List content) async {
    if (!reachable) return _unreachable();
    log.add('store $id');
    files[id] = content;
    missing.remove(id);
    return const Success(null);
  }

  /// How each `end` asked to end the copy, in order.
  final List<bool> ends = [];

  /// The `discardPending` each `end` carried, in order.
  final List<bool> discards = [];

  /// How many times `forget` ran and erased.
  int forgets = 0;

  /// What the next `end` answers instead of ending, when set.
  Failure<void>? endFailure;

  /// What the next `forget` answers instead of erasing, when set.
  Failure<void>? forgetFailure;

  @override
  Future<Result<void>> end({
    required bool keep,
    bool discardPending = false,
  }) async {
    if (!reachable) return _unreachable();
    final refused = endFailure;
    if (refused != null) {
      log.add('end refused');
      return refused;
    }
    // The core's guard: `keep: false` with entries pending, unless told.
    if (!keep && !discardPending && pending.isNotEmpty) {
      log.add('end refused');
      return failure(
        FailureKind.conflict,
        code: outboxNotEmpty,
        message: 'Pending changes.',
      );
    }
    log.add('end keep:$keep');
    ends.add(keep);
    discards.add(discardPending);
    return const Success(null);
  }

  @override
  Future<Result<void>> forget() async {
    if (!reachable) return _unreachable();
    final refused = forgetFailure;
    if (refused != null) {
      log.add('forget refused');
      return refused;
    }
    log.add('forget');
    forgets++;
    return const Success(null);
  }
}

class FakeSyncServer implements SyncServerRepository {
  FakeSyncServer(this.log);

  final List<String> log;

  /// The server's version of each record it holds.
  final Map<String, int> versions = {};

  /// What each send carried: the route and the `If-Match` value (null when
  /// none is sent), in order.
  final List<({int sequence, String route, int? ifMatch})> sent = [];

  /// Scripted answers per sequence, used in order. Past them, the server
  /// refuses a route naming a record it doesn't hold (404) and an `If-Match`
  /// lower than the target's version (412 `changed-since`); otherwise it
  /// applies the change and answers the target's and assigned ids' versions.
  final Map<int, List<SendOutcome>> answers = {};

  /// The server's receipts: a replay id it applied, and what it answered.
  final Map<String, SettleHeaders> receipts = {};

  /// The replay ids the server applied, once each.
  final List<String> applied = [];

  /// Each send's replay id, in order.
  final List<String> sentReplayIds = [];

  /// Each send's `Fortuna-Copy-Cursor`, in order.
  final List<String> sentCursors = [];

  /// Each entry sent, as it was handed over.
  final List<OutboxEntry> sentEntries = [];

  /// Runs as each send starts.
  void Function()? onSend;

  /// The server's records, for `/api/sync/records`.
  final Map<String, Map<String, Object?>> bodies = {};

  /// Each `records` call's ids.
  final List<List<String>> recordReads = [];

  /// Failures answered by the next `records` calls, in order.
  final List<Failure<List<Map<String, Object?>>>> recordsFailures = [];

  /// The feed: a page or a failure per `after` cursor. An unknown cursor
  /// answers an empty last page.
  final Map<String?, Result<Map<String, Object?>>> feed = {};

  /// Runs when the feed is read, before it answers: a write made meanwhile.
  void Function()? onChanges;

  final Map<String, Uint8List> files = {};

  /// Failures answered for a file, instead of its bytes.
  final Map<String, Failure<Uint8List>> attachmentFailures = {};

  int _nextVersion = 100;

  @override
  Future<SendOutcome> send(
    OutboxEntry entry, {
    required String copyCursor,
    String? replayId,
    int? baseVersion,
  }) async {
    onSend?.call();
    final id = replayId ?? entry.replayId;
    sentCursors.add(copyCursor);
    // As the real client: If-Match only when the entry has one.
    final match = entry.ifMatch == null ? null : baseVersion ?? entry.ifMatch;
    log.add('send ${entry.sequence}');
    sentReplayIds.add(id);
    sentEntries.add(entry);
    sent.add((sequence: entry.sequence, route: entry.route, ifMatch: match));
    final receipt = receipts[id];
    if (receipt != null) return SendSettled(receipt, replayed: true);
    final scripted = answers[entry.sequence];
    final SendOutcome outcome;
    if (scripted != null && scripted.isNotEmpty) {
      outcome = scripted.removeAt(0);
    } else {
      final named = [
        for (final m in _guid.allMatches(entry.route)) m[0]!.toLowerCase(),
      ];
      final unknown = named.where((n) => !versions.containsKey(n));
      if (unknown.isNotEmpty) {
        return const SendRefused(status: 404, message: 'Not found.');
      }
      final target = named.firstOrNull;
      if (match != null && target != null && versions[target]! > match) {
        return const SendRefused(
          status: 412,
          code: 'changed-since',
          message: 'This record changed since.',
        );
      }
      outcome = SendSettled(
        SettleHeaders(
          versions: {
            for (final id in {?target, ...entry.assignedIds.values})
              id: _nextVersion++,
          },
        ),
      );
    }
    if (outcome is SendSettled) {
      versions.addAll(outcome.headers.versions);
      receipts[id] = outcome.headers;
      applied.add(id);
    }
    return outcome;
  }

  @override
  Future<Result<Map<String, Object?>>> changes({
    String? after,
    int limit = 500,
  }) async {
    log.add('changes $after');
    onChanges?.call();
    return feed[after] ?? Success(feedPage(const [], cursor: after ?? 'c0'));
  }

  @override
  Future<Result<List<Map<String, Object?>>>> records(List<String> ids) async {
    log.add('records ${ids.length}');
    recordReads.add(ids);
    if (recordsFailures.isNotEmpty) return recordsFailures.removeAt(0);
    return Success([for (final id in ids) bodies[id] ?? unknownRecord(id)]);
  }

  /// Runs as a file is asked for, before it answers: a download held.
  Future<void> Function(String id)? beforeAttachment;

  @override
  Future<Result<Uint8List>> attachment(String id) async {
    log.add('attachment $id');
    await beforeAttachment?.call(id);
    final refused = attachmentFailures[id];
    if (refused != null) return refused;
    final file = files[id];
    if (file == null) return failure(FailureKind.notFound);
    return Success(file);
  }
}
