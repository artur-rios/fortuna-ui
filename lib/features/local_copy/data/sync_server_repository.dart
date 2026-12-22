/// The app's client for the server's side of sync (contract sections 2 and 3):
/// one outbox entry sent, the change feed, the records, the attachments.
///
/// Bodies go out as `jsonEncode`d strings, which `RequestBodyInterceptor`
/// leaves alone, so a replayed change reaches the server verbatim. Every
/// answer is read from the envelope's `data`; a refusal's code is `data.code`
/// and its message `errors[0]`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/result/result.dart';
import '../domain/replica.dart';

/// Why sending stops without settling or refusing.
enum SyncStop {
  /// No answer from the server: offline.
  unreachable,
  signIn,
  payment,

  /// M2: the server answered, in a way sync can't go on with (sync off, a
  /// header or feed that can't be read, a server error). Its message is
  /// shown, not "Offline".
  serverProblem,

  /// FR-SY-18: the copy's cursor names an account that was erased (409
  /// `copy-account-erased`). Never a conflict: the change is the copy's
  /// to keep, and the copy can't sync any more.
  accountErased,
}

/// The header that carries the copy's feed cursor with every outbox write
/// and Redo (FR-SY-18).
const copyCursorHeader = 'Fortuna-Copy-Cursor';

/// The 409's code for a copy whose account was erased (FR-SY-18).
const copyAccountErasedCode = 'copy-account-erased';

/// The 400's code for a write whose `Fortuna-Copy-Cursor` is missing or is
/// not a cursor (FR-SY-18).
const invalidCursorCode = 'invalid-cursor';

/// The statuses that refuse a change (FR-SY-10).
const refusedStatuses = {400, 403, 404, 409, 412, 413, 422};

/// What sending one outbox entry came to.
sealed class SendOutcome {
  const SendOutcome();
}

/// The server applied the change.
final class SendSettled extends SendOutcome {
  const SendSettled(this.headers, {this.replayed = false});

  /// `Fortuna-Versions` and `Fortuna-Superseded`, with `range` set (and
  /// unexpanded) for the range form, and `records` empty.
  final SettleHeaders headers;
  final bool replayed;
}

/// The server refused the change.
final class SendRefused extends SendOutcome {
  const SendRefused({required this.status, this.code, required this.message});

  final int status;

  /// The envelope's `data.code`.
  final String? code;

  /// The envelope's `errors[0]`, or the failure's message when that is blank.
  final String message;
}

/// Nothing was settled or refused: try again later, or wait.
final class SendStopped extends SendOutcome {
  const SendStopped(this.reason, this.message);

  final SyncStop reason;
  final String message;
}

abstract interface class SyncServerRepository {
  /// Sends [entry] with [copyCursor], the copy's current feed cursor, in
  /// `Fortuna-Copy-Cursor` (FR-SY-18).
  Future<SendOutcome> send(
    OutboxEntry entry, {
    required String copyCursor,
    String? replayId,
    int? baseVersion,
  });

  /// `GET /api/sync/changes`: the envelope's `data`, as decoded JSON. With
  /// sync off the server answers 404 with no code: a `Failure` of kind
  /// `notFound` and a null `code`.
  Future<Result<Map<String, Object?>>> changes({
    String? after,
    int limit = 500,
  });

  /// `GET /api/sync/records`, in calls of at most 200 ids, in the order asked.
  Future<Result<List<Map<String, Object?>>>> records(List<String> ids);

  Future<Result<Uint8List>> attachment(String id);
}

final syncServerRepositoryProvider = Provider<SyncServerRepository>(
  (ref) => HttpSyncServerRepository(ref.watch(serverDioProvider)),
);

class HttpSyncServerRepository implements SyncServerRepository {
  HttpSyncServerRepository(this._dio);

  final Dio _dio;

  @override
  Future<SendOutcome> send(
    OutboxEntry entry, {
    required String copyCursor,
    String? replayId,
    int? baseVersion,
  }) async {
    final upload = entry.upload;
    final Object? data;
    try {
      if (upload != null) {
        final fields = entry.body;
        // Multipart has no null: a null field is left out.
        data =
            FormData.fromMap({
                if (fields is Map)
                  for (final e in fields.entries)
                    if (e.value != null) '${e.key}': _field(e.value),
              })
              ..files.add(
                MapEntry(
                  'File',
                  MultipartFile.fromBytes(
                    base64Decode(upload.content),
                    filename: upload.fileName,
                    contentType: DioMediaType.parse(upload.contentType),
                  ),
                ),
              );
      } else {
        data = entry.body == null ? null : jsonEncode(entry.body);
      }
    } on Object {
      // A file that cannot be rebuilt would never send: refuse it, so it
      // shows as a conflict and the queue moves on.
      return const SendRefused(
        status: 400,
        message: 'The file of this change could not be read.',
      );
    }

    final match = baseVersion ?? entry.ifMatch;
    try {
      final response = await _dio.request<Object?>(
        entry.route,
        data: data,
        queryParameters: switch (entry.query) {
          final Map<Object?, Object?> q when q.isNotEmpty => {
            for (final e in q.entries) '${e.key}': e.value,
          },
          _ => null,
        },
        options: Options(
          method: entry.method,
          contentType: upload != null || data == null
              ? null
              : Headers.jsonContentType,
          headers: {
            'Fortuna-Replay-Id': replayId ?? entry.replayId,
            copyCursorHeader: copyCursor,
            if (entry.assignedIds.isNotEmpty)
              'Fortuna-Assigned-Ids': _asciiJson(entry.assignedIds),
            if (entry.ifMatch != null && match != null) 'If-Match': '"$match"',
          },
        ),
      );
      return _settled(response);
    } on DioException catch (exception) {
      return _outcomeOfFailure(exception);
    }
  }

  /// JSON with every UTF-16 code unit above 0x7F as `\uXXXX`: a header
  /// carries Latin-1 at most, and role names hold accented characters.
  static String _asciiJson(Object? value) {
    final text = jsonEncode(value);
    final out = StringBuffer();
    for (final unit in text.codeUnits) {
      if (unit > 0x7f) {
        out.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
      } else {
        out.writeCharCode(unit);
      }
    }
    return out.toString();
  }

  static String _field(Object? value) =>
      value is Map || value is List ? jsonEncode(value) : '$value';

  SendOutcome _settled(Response<Object?> response) {
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      return SendStopped(
        SyncStop.serverProblem,
        'The server answered $status.',
      );
    }
    try {
      // No Fortuna-Versions on a 2xx: the server has sync off. Settling with
      // empty lists would drop the entry's created records (contract 4).
      if (response.headers.value('fortuna-versions') == null) {
        return const SendStopped(
          SyncStop.serverProblem,
          'The server does not keep local copies.',
        );
      }
      return SendSettled(
        SettleHeaders.fromResponseHeaders(response.headers),
        replayed:
            response.headers.value('fortuna-replayed')?.toLowerCase() == 'true',
      );
    } on Object {
      return const SendStopped(
        SyncStop.serverProblem,
        'The server answered with headers that could not be read.',
      );
    }
  }

  SendOutcome _outcomeOfFailure(DioException exception) {
    final status = exception.response?.statusCode;
    final failure = failureFromDioException<Object?>(exception);
    if (status == 401) return SendStopped(SyncStop.signIn, failure.message);
    if (status == 402) return SendStopped(SyncStop.payment, failure.message);
    // FR-SY-18: before the refusals, since it is never a conflict.
    if (status == 409 && failure.code == copyAccountErasedCode) {
      return SendStopped(
        SyncStop.accountErased,
        _firstError(exception.response?.data) ?? failure.message,
      );
    }
    // The app's own header refused: not the change's fault, so never a
    // conflict that would take its dependants with it.
    if (status == 400 && failure.code == invalidCursorCode) {
      return SendStopped(
        SyncStop.serverProblem,
        _firstError(exception.response?.data) ?? failure.message,
      );
    }
    if (status != null && refusedStatuses.contains(status)) {
      final first = _firstError(exception.response?.data);
      return SendRefused(
        status: status,
        code: failure.code,
        message: first ?? failure.message,
      );
    }
    // No answer is offline; an answer sync can't go on with is said (M2).
    return SendStopped(
      failure.kind == FailureKind.unreachable
          ? SyncStop.unreachable
          : SyncStop.serverProblem,
      failure.message,
    );
  }

  static String? _firstError(Object? body) {
    try {
      final decoded = switch (body) {
        final List<int> bytes => jsonDecode(utf8.decode(bytes)),
        final String text => jsonDecode(text),
        _ => body,
      };
      if (decoded is Map) {
        final errors = decoded['errors'];
        if (errors is List && errors.isNotEmpty) {
          final first = errors.first;
          if (first is String && first.trim().isNotEmpty) return first;
        }
      }
    } on FormatException {
      // Not JSON: no reason of the API's own.
    }
    return null;
  }

  Future<Result<Map<String, Object?>>> _read(
    String path,
    Map<String, Object?> query,
  ) async {
    try {
      final response = await _dio.get<Object?>(path, queryParameters: query);
      final body = response.data;
      final data = body is Map ? body['data'] : null;
      if (data is! Map) {
        return failureFromUnreadableAnswer<Map<String, Object?>>(
          const FormatException('The server answered without data.'),
          StackTrace.current,
        );
      }
      return Success(data.cast<String, Object?>());
    } on DioException catch (exception) {
      return failureFromDioException<Map<String, Object?>>(exception);
    }
  }

  @override
  Future<Result<Map<String, Object?>>> changes({
    String? after,
    int limit = 500,
  }) => _read('/api/sync/changes', {'after': ?after, 'limit': limit});

  @override
  Future<Result<List<Map<String, Object?>>>> records(List<String> ids) async {
    final all = <Map<String, Object?>>[];
    for (var i = 0; i < ids.length; i += 200) {
      final chunk = ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200);
      final result = await _read('/api/sync/records', {'ids': chunk.join(',')});
      switch (result) {
        case Failure<Map<String, Object?>>(
          :final message,
          :final kind,
          :final code,
          :final details,
        ):
          return Failure(
            message: message,
            kind: kind,
            code: code,
            details: details,
          );
        case Success<Map<String, Object?>>(:final value):
          final records = value['records'];
          if (records is! List) {
            return failureFromUnreadableAnswer<List<Map<String, Object?>>>(
              const FormatException('The server answered without records.'),
              StackTrace.current,
            );
          }
          if (records.any((r) => r is! Map)) {
            return failureFromUnreadableAnswer<List<Map<String, Object?>>>(
              const FormatException('The server answered a malformed record.'),
              StackTrace.current,
            );
          }
          all.addAll([
            for (final r in records) (r as Map).cast<String, Object?>(),
          ]);
      }
    }
    return Success(all);
  }

  @override
  Future<Result<Uint8List>> attachment(String id) async {
    try {
      final response = await _dio.get<List<int>>(
        '/api/attachments/${Uri.encodeComponent(id)}',
        options: Options(responseType: ResponseType.bytes),
      );
      return Success(Uint8List.fromList(response.data ?? const []));
    } on DioException catch (exception) {
      return failureFromDioException<Uint8List>(exception);
    }
  }
}
