/// What the core says about a local copy (contract section 4): its state, its
/// outbox, its conflicts, and what the server's headers hand to a settle.
///
/// Records, changes and rates are never modelled here: they travel as decoded
/// JSON, verbatim.
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:meta/meta.dart';

/// The copy's state (`GET /api/replica`).
@immutable
class ReplicaState {
  const ReplicaState({
    required this.serverAddress,
    required this.subject,
    required this.cursor,
    required this.pending,
    required this.conflicts,
    required this.missingAttachments,
    this.outboxTail = 0,
    this.toRefresh = const [],
    this.ready = true,
  });

  factory ReplicaState.fromJson(Map<String, Object?> json) => ReplicaState(
    serverAddress: json['serverAddress'] as String? ?? '',
    subject: json['subject'] as String? ?? '',
    cursor: json['cursor'] as String? ?? '',
    pending: (json['pending'] as num?)?.toInt() ?? 0,
    conflicts: (json['conflicts'] as num?)?.toInt() ?? 0,
    missingAttachments: (json['missingAttachments'] as num?)?.toInt() ?? 0,
    outboxTail: (json['outboxTail'] as num?)?.toInt() ?? 0,
    toRefresh: [...?(json['toRefresh'] as List?)?.cast<String>()],
    // The core's start writes the copy without a cursor; completing it sets
    // the archive's `syncCursor`.
    ready: json['cursor'] != null,
  );

  final String serverAddress;
  final String subject;
  final String cursor;
  final int pending;
  final int conflicts;
  final int missingAttachments;

  /// The highest outbox sequence the core ever assigned, kept across an end
  /// and a new start. It never goes down, so a reader that saw a tail and
  /// reads a greater one knows a write happened in between: compare tails
  /// for change only.
  final int outboxTail;

  /// Ids a `refuse` answered that no `records` call has applied yet.
  final List<String> toRefresh;

  /// Whether the copy's start has completed: until it has, the core answers
  /// without a cursor (and `replica/open` already opens it).
  final bool ready;
}

/// The file of an outbox entry that uploads one.
@immutable
class OutboxUpload {
  const OutboxUpload({
    required this.fileName,
    required this.contentType,
    required this.content,
  });

  factory OutboxUpload.fromJson(Map<String, Object?> json) => OutboxUpload(
    fileName: json['fileName'] as String? ?? '',
    contentType: json['contentType'] as String? ?? '',
    content: json['content'] as String? ?? '',
  );

  final String fileName;
  final String contentType;

  /// Base64.
  final String content;
}

/// One change made on the device and not yet sent.
@immutable
class OutboxEntry {
  const OutboxEntry({
    required this.sequence,
    required this.replayId,
    required this.method,
    required this.route,
    required this.query,
    required this.body,
    required this.upload,
    required this.assignedIds,
    required this.baseVersions,
    required this.ifMatch,
    required this.madeAt,
  });

  factory OutboxEntry.fromJson(Map<String, Object?> json) {
    final upload = json['upload'];
    return OutboxEntry(
      sequence: (json['sequence'] as num).toInt(),
      replayId: json['replayId'] as String? ?? '',
      method: json['method'] as String? ?? '',
      route: json['route'] as String? ?? '',
      query: json['query'],
      body: json['body'],
      upload: upload is Map
          ? OutboxUpload.fromJson(upload.cast<String, Object?>())
          : null,
      assignedIds: {
        for (final e in ((json['assignedIds'] as Map?) ?? const {}).entries)
          e.key as String: e.value as String,
      },
      baseVersions: {
        for (final e in ((json['baseVersions'] as Map?) ?? const {}).entries)
          e.key as String: (e.value as num).toInt(),
      },
      ifMatch: (json['ifMatch'] as num?)?.toInt(),
      madeAt: json['madeAt'] as String? ?? '',
    );
  }

  final int sequence;
  final String replayId;
  final String method;

  /// The concrete path the core executed; sent as it is.
  final String route;
  final Object? query;
  final Object? body;
  final OutboxUpload? upload;

  /// Role to id.
  final Map<String, String> assignedIds;

  /// Record id to the version the entry was made against.
  final Map<String, int> baseVersions;

  /// The base version of the target, sent as `If-Match` when not null.
  final int? ifMatch;
  final String madeAt;
}

/// A change the server refused, kept for the user.
@immutable
class ReplicaConflict {
  const ReplicaConflict({
    required this.entry,
    required this.id,
    required this.refusedAt,
    required this.status,
    required this.code,
    required this.message,
    required this.dependsOn,
  });

  factory ReplicaConflict.fromJson(Map<String, Object?> json) =>
      ReplicaConflict(
        entry: OutboxEntry.fromJson(json),
        id: json['id'] as String? ?? '',
        refusedAt: json['refusedAt'] as String? ?? '',
        status: (json['status'] as num?)?.toInt() ?? 0,
        code: json['code'] as String?,
        message: json['message'] as String? ?? '',
        dependsOn: (json['dependsOn'] as num?)?.toInt(),
      );

  final OutboxEntry entry;
  final String id;
  final String refusedAt;
  final int status;
  final String? code;
  final String message;

  /// The sequence of the refused change this one depends on.
  final int? dependsOn;
}

/// The range form of `Fortuna-Versions`: the feed rows after [after] up to
/// [through].
@immutable
class SettleRange {
  const SettleRange({required this.after, required this.through});

  final String after;
  final int through;
}

/// What the server's headers hand to a settle (contract section 2).
@immutable
class SettleHeaders {
  const SettleHeaders({
    this.versions = const {},
    this.purged = const [],
    this.observed = const [],
    this.superseded = const {},
    this.records = const [],
    this.range,
  });

  /// Reads `Fortuna-Versions` (either form) and `Fortuna-Superseded`.
  factory SettleHeaders.fromResponseHeaders(Headers headers) {
    final versions = _decodeObject(headers.value('fortuna-versions'));
    final superseded = _decodeObject(headers.value('fortuna-superseded'));
    final range = versions['range'];
    return SettleHeaders(
      versions: {
        for (final e in ((versions['versions'] as Map?) ?? const {}).entries)
          e.key as String: (e.value as num).toInt(),
      },
      purged: [...?(versions['purged'] as List?)?.cast<String>()],
      observed: [...?(versions['observed'] as List?)?.cast<String>()],
      superseded: {
        for (final e in superseded.entries) e.key: e.value as String,
      },
      range: range is Map
          ? SettleRange(
              after: range['after'] as String,
              through: (range['through'] as num).toInt(),
            )
          : null,
    );
  }

  final Map<String, int> versions;
  final List<String> purged;

  /// Ids whose version was reported without the request writing them. Read
  /// for their bodies; never sent.
  final List<String> observed;

  /// Device id to server id.
  final Map<String, String> superseded;

  /// The bodies read before settling (`[Change]`).
  final List<Map<String, Object?>> records;

  /// The range form; expanded into the lists before a settle, never sent.
  final SettleRange? range;

  /// The ids whose bodies are read before settling: observed, plus every
  /// version but the target's and the unsuperseded assigned ids'.
  Set<String> idsToRead(OutboxEntry entry) {
    final created = {
      ...entry.baseVersions.keys,
      for (final id in entry.assignedIds.values)
        if (!superseded.containsKey(id)) id,
    };
    return {...observed, ...versions.keys.where((id) => !created.contains(id))};
  }

  /// A copy carrying [records].
  SettleHeaders withRecords(List<Map<String, Object?>> records) =>
      SettleHeaders(
        versions: versions,
        purged: purged,
        observed: observed,
        superseded: superseded,
        records: records,
        range: range,
      );

  /// The settle body: the core refuses unknown keys, so no `range` and no
  /// `observed`.
  Map<String, Object?> toJson() {
    if (range != null) {
      throw StateError('A range must be expanded before it is settled.');
    }
    return {
      'versions': versions,
      'purged': purged,
      'superseded': superseded,
      'records': records,
    };
  }
}

/// A header's JSON object; absent or blank is empty. Anything but an
/// object is a header that can't be read (M3), as JSON that isn't is.
Map<String, Object?> _decodeObject(String? text) {
  if (text == null || text.trim().isEmpty) return const {};
  final decoded = jsonDecode(text);
  if (decoded is! Map) {
    throw FormatException('Not a JSON object', text);
  }
  return decoded.cast<String, Object?>();
}
