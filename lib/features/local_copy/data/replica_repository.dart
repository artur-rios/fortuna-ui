/// The app's client for the core's replica routes (contract section 4).
///
/// Every request goes to the core's `dio`. Bodies go out as `jsonEncode`d
/// strings: `RequestBodyInterceptor` would otherwise rewrite date-times and
/// add explicit nulls, and records, changes and the settle body travel
/// verbatim. Every answer is read from the envelope's `data`; a refusal's
/// code is `data.code`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/network/api_client.dart';
import '../../../core/result/result.dart';
import '../domain/replica.dart';

abstract interface class ReplicaRepository {
  Future<Result<ReplicaState>> state();

  Future<Result<List<OutboxEntry>>> outbox({int limit = 100});

  Future<Result<void>> settle(int sequence, SettleHeaders headers);

  /// Refuses the entry; answers the ids the app must fetch and apply.
  Future<Result<List<String>>> refuse(
    int sequence, {
    required int status,
    String? code,
    required String message,
  });

  Future<Result<void>> applyRecords(List<Map<String, Object?>> records);

  Future<Result<void>> applyChanges(Map<String, Object?> page);

  Future<Result<List<ReplicaConflict>>> conflicts();

  Future<Result<void>> discard(String conflictId);

  /// Brings a Redo the server accepted into the core (contract section 4,
  /// conflict settle): the server's id for each superseded device id, then
  /// [records] (`[Change]`) applied at their own versions, then the conflict
  /// removed, all or nothing. An unknown conflict answers as [discard] does.
  Future<Result<void>> conflictSettle(
    String conflictId, {
    required Map<String, String> superseded,
    required List<Map<String, Object?>> records,
  });

  Future<Result<void>> refusedAgain(
    String conflictId, {
    required int status,
    String? code,
    required String message,
  });

  Future<Result<List<String>>> missingAttachments({int limit = 20});

  Future<Result<void>> storeAttachment(String id, Uint8List content);

  /// Ends the copy. `keep: false` with entries pending is refused with
  /// `outbox-not-empty` unless [discardPending]: set it only where the user
  /// confirmed losing the unsent changes or the server account is gone.
  Future<Result<void>> end({required bool keep, bool discardPending = false});

  /// Erases a copy whose device key is lost (no token). `not-a-replica` when
  /// the core holds none.
  Future<Result<void>> forget();
}

class HttpReplicaRepository implements ReplicaRepository {
  HttpReplicaRepository(this._dio, {this.tokenless});

  factory HttpReplicaRepository.fromDio(Dio coreDio, {Dio? tokenless}) =>
      HttpReplicaRepository(coreDio, tokenless: tokenless);

  final Dio _dio;

  /// The `dio` of calls that carry no session; [_dio] when not given.
  final Dio? tokenless;

  Future<Result<Object?>> _call(
    String method,
    String path, {
    Object? body,
    Map<String, Object?>? query,
    Dio? dio,
  }) async {
    try {
      final response = await (dio ?? _dio).request<Object?>(
        path,
        data: body == null ? null : jsonEncode(body),
        queryParameters: query,
        options: Options(
          method: method,
          contentType: body == null ? null : Headers.jsonContentType,
        ),
      );
      final decoded = _decoded(response.data);
      return Success(decoded is Map ? decoded['data'] : null);
    } on DioException catch (exception) {
      return failureFromDioException<Object?>(exception);
    }
  }

  Future<Result<T>> _read<T>(
    String method,
    String path,
    T Function(Map<String, Object?> data) read, {
    Object? body,
    Map<String, Object?>? query,
  }) async {
    final result = await _call(method, path, body: body, query: query);
    return switch (result) {
      Failure<Object?>() => Failure<T>(
        message: result.message,
        kind: result.kind,
        code: result.code,
        details: result.details,
      ),
      Success<Object?>(:final value) => _parsed(value, read),
    };
  }

  Result<T> _parsed<T>(
    Object? value,
    T Function(Map<String, Object?> data) read,
  ) {
    try {
      if (value is! Map) {
        throw const FormatException('The core answered without data.');
      }
      return Success(read(value.cast<String, Object?>()));
    } on Object catch (error, stackTrace) {
      return failureFromUnreadableAnswer<T>(error, stackTrace);
    }
  }

  Future<Result<void>> _done(
    String method,
    String path, {
    Object? body,
    Map<String, Object?>? query,
    Dio? dio,
  }) async {
    final result = await _call(
      method,
      path,
      body: body,
      query: query,
      dio: dio,
    );
    return switch (result) {
      Failure<Object?>() => Failure<void>(
        message: result.message,
        kind: result.kind,
        code: result.code,
        details: result.details,
      ),
      Success<Object?>() => const Success<void>(null),
    };
  }

  @override
  Future<Result<ReplicaState>> state() =>
      _read('GET', '/api/replica', ReplicaState.fromJson);

  @override
  Future<Result<List<OutboxEntry>>> outbox({int limit = 100}) => _read(
    'GET',
    '/api/replica/outbox',
    (data) => [
      for (final e in (data['entries'] as List? ?? const []))
        OutboxEntry.fromJson((e as Map).cast<String, Object?>()),
    ],
    query: {'limit': limit},
  );

  @override
  Future<Result<void>> settle(int sequence, SettleHeaders headers) => _done(
    'POST',
    '/api/replica/outbox/$sequence/settle',
    body: headers.toJson(),
  );

  @override
  Future<Result<List<String>>> refuse(
    int sequence, {
    required int status,
    String? code,
    required String message,
  }) => _read(
    'POST',
    '/api/replica/outbox/$sequence/refuse',
    (data) => [...?(data['ids'] as List?)?.cast<String>()],
    body: {'status': status, 'code': code, 'message': message},
  );

  @override
  Future<Result<void>> applyRecords(List<Map<String, Object?>> records) =>
      _done('POST', '/api/replica/records', body: {'records': records});

  @override
  Future<Result<void>> applyChanges(Map<String, Object?> page) =>
      _done('POST', '/api/replica/changes', body: page);

  @override
  Future<Result<List<ReplicaConflict>>> conflicts() => _read(
    'GET',
    '/api/replica/conflicts',
    (data) => [
      for (final e in (data['conflicts'] as List? ?? const []))
        ReplicaConflict.fromJson((e as Map).cast<String, Object?>()),
    ],
  );

  @override
  Future<Result<void>> discard(String conflictId) =>
      _done('DELETE', '/api/replica/conflicts/$conflictId');

  @override
  Future<Result<void>> conflictSettle(
    String conflictId, {
    required Map<String, String> superseded,
    required List<Map<String, Object?>> records,
  }) => _done(
    'POST',
    '/api/replica/conflicts/$conflictId/settle',
    body: {'superseded': superseded, 'records': records},
  );

  @override
  Future<Result<void>> refusedAgain(
    String conflictId, {
    required int status,
    String? code,
    required String message,
  }) => _done(
    'PUT',
    '/api/replica/conflicts/$conflictId',
    body: {'status': status, 'code': code, 'message': message},
  );

  @override
  Future<Result<List<String>>> missingAttachments({int limit = 20}) => _read(
    'GET',
    '/api/replica/attachments/missing',
    (data) => [...?(data['ids'] as List?)?.cast<String>()],
    query: {'limit': limit},
  );

  @override
  Future<Result<void>> storeAttachment(String id, Uint8List content) => _done(
    'PUT',
    '/api/replica/attachments/$id/content',
    body: {'content': base64.encode(content)},
  );

  @override
  Future<Result<void>> end({required bool keep, bool discardPending = false}) =>
      _done(
        'POST',
        '/api/replica/end',
        body: {'keep': keep, if (!keep) 'discardPending': discardPending},
      );

  @override
  Future<Result<void>> forget() => _done(
    'POST',
    '/api/replica/forget',
    body: const <String, Object?>{},
    dio: tokenless,
  );
}

Object? _decoded(Object? data) {
  if (data is String && data.isNotEmpty) {
    try {
      return jsonDecode(data);
    } on FormatException {
      return null;
    }
  }
  return data;
}
