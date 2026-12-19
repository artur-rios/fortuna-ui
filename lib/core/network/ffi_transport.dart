/// Local mode, as a `dio` adapter (UC-02, FR-DA-01, FR-DA-02).
///
/// The core mirrors the API's routes and answers in the API's own `DataOutput`
/// envelope, so the cheapest correct way to make the two transports
/// interchangeable is to swap what `dio` sends the request *through* — not to
/// write a second implementation of every repository.
///
/// That is what this is. Every repository in the application already takes the
/// shared `Dio`; in offline mode that `Dio` carries this adapter, and the
/// repositories are unchanged and unaware. `FR-DA-03` — identical behavior for
/// the same input on either transport — stops being something to test for in
/// twelve places and becomes structural.
///
/// No `dart:ffi` here: the boundary is behind [CoreDispatcher] (`IR-13`).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../bindings/core_dispatcher.dart';
import '../bindings/core_route.dart';

/// Routes `dio` requests to the in-process core instead of the network.
class FfiHttpClientAdapter implements HttpClientAdapter {
  FfiHttpClientAdapter(this._dispatcher);

  final CoreDispatcher _dispatcher;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final resolved = resolveCoreRoute(options.method, options.path);

    // The core deliberately exports no Heimdall auth, no Pluggy connection and
    // no hosted consent route. Saying so plainly is far better than a crash, or
    // than a silent empty answer that would read as "you have none of these".
    if (resolved == null) {
      return _json(
        501,
        'This is not available offline: '
        '${options.method.toUpperCase()} ${options.path}.',
      );
    }

    // The core takes one JSON document per call, so a multipart upload — a
    // file import or an attachment — crosses as the form's fields with its one
    // file beside them, as the core's routes read it (#200). More than one
    // file has no such shape, and is refused here with the reason.
    var body = options.data;
    if (body is FormData) {
      if (body.files.length > 1) {
        return _json(
          501,
          'Only one file can be uploaded offline: '
          '${options.method.toUpperCase()} ${options.path}.',
        );
      }
      body = await coreUploadBody(body);
    }

    try {
      final response = await _dispatcher.call(
        resolved.symbol,
        jsonEncode(buildCoreRequest(options, resolved, body: body)),
      );

      // A file is read as the file, as over HTTP: the core answers the record
      // that holds it.
      if (resolved.symbol == _attachmentReadSymbol && response.status == 200) {
        final record = _recordOf(response.body);
        if (record == null) {
          return _json(
            502,
            'The core answered an attachment without its file.',
          );
        }
        return coreAttachmentResponse(record);
      }

      return ResponseBody.fromString(
        response.body,
        response.status,
        headers: _jsonHeaders,
      );
    } on CoreUnavailable catch (error) {
      // AF-01. Returned as a response rather than thrown, so it reaches the
      // repositories the same way an HTTP failure does and becomes a Failure
      // value there — no exception escapes the data layer (FR-DA-10).
      return _json(503, coreUnavailableMessage(error));
    }
  }

  @override
  void close({bool force = false}) {}
}

const _attachmentReadSymbol = 'fortuna_api_attachments_by_id_get';

/// What the user is told when the core cannot be reached.
///
/// The web worker's reasons are its own (a Rust panic's text, a browser's
/// exception), which say nothing a user can act on, so each of its kinds says
/// what to do instead ([coreProblemMessage]). An unavailable core keeps its
/// reason: natively that is the loader's own diagnostic, the only one there
/// is, and the web worker already words its own for the user.
String coreUnavailableMessage(CoreUnavailable error) =>
    coreProblemMessage(error.kind) ?? error.message;

/// What to tell the user about a [kind] of core problem, or `null` where the
/// reason itself says it.
String? coreProblemMessage(CoreUnavailableKind kind) => switch (kind) {
  CoreUnavailableKind.unavailable => null,
  CoreUnavailableKind.openElsewhere =>
    'Fortuna is open in another tab or window. Close it there, then select '
        'Try again.',
  CoreUnavailableKind.storageUnavailable =>
    "This browser cannot keep Fortuna's data here, for example in a private "
        'window. Use a regular window, or connect to an instance.',
  CoreUnavailableKind.crashed =>
    'Fortuna had a problem and restarted. Try again.',
};

/// The `data` of the core's envelope when it is a record carrying a file, or
/// `null` when the answer holds none.
Map<String, Object?>? _recordOf(String body) {
  try {
    final envelope = jsonDecode(body);
    if (envelope is Map<String, Object?> &&
        envelope['data'] is Map<String, Object?>) {
      final record = envelope['data']! as Map<String, Object?>;
      if (record['content'] is String) {
        base64Decode(record['content']! as String);
        return record;
      }
    }
  } on FormatException {
    // Not JSON, or not base64: there is no file to hand over.
  }
  return null;
}

/// The response of `GET /api/attachments/{id}`: the file's bytes, with the
/// `content-type` and `content-disposition` the HTTP API sends (what ASP.NET's
/// `File(bytes, type, fileName)` writes: the name, and its RFC 5987 form for
/// any name that is not plain ASCII), from the core's attachment [record] (its
/// `content` in base64).
ResponseBody coreAttachmentResponse(Map<String, Object?> record) {
  final bytes = base64Decode(record['content']! as String);
  final fileName = (record['fileName'] as String?) ?? 'attachment';
  final contentType =
      (record['contentType'] as String?) ?? 'application/octet-stream';

  return ResponseBody.fromBytes(
    bytes,
    200,
    headers: {
      Headers.contentTypeHeader: [contentType],
      'content-disposition': [_contentDisposition(fileName)],
      Headers.contentLengthHeader: ['${bytes.length}'],
    },
  );
}

String _contentDisposition(String fileName) {
  final ascii = fileName.runes
      .map(
        (rune) => rune < 0x20 || rune > 0x7e ? '_' : String.fromCharCode(rune),
      )
      .join();
  final plain = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$").hasMatch(ascii);
  final name = plain
      ? ascii
      : '"${ascii.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
  final encoded = StringBuffer();
  for (final byte in utf8.encode(fileName)) {
    final char = String.fromCharCode(byte);
    encoded.write(
      byte < 0x80 && RegExp(r'[0-9A-Za-z!#$&+\-.^_`|~]').hasMatch(char)
          ? char
          : '%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}',
    );
  }
  return "attachment; filename=$name; filename*=UTF-8''$encoded";
}

/// The JSON body a multipart [form] becomes for the core: its fields as they
/// are, and its file as `fileName`, the part's `contentType` as it would go
/// over HTTP, and the bytes in base64 as `content`.
///
/// The file is read from a clone: `dio` may already have finalized the form's
/// own files into the request stream this adapter does not use.
Future<Map<String, Object?>> coreUploadBody(FormData form) async {
  final body = <String, Object?>{
    for (final field in form.fields) field.key: field.value,
  };
  for (final entry in form.files) {
    final file = entry.value.clone();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.finalize()) {
      bytes.add(chunk);
    }
    body['fileName'] = file.filename;
    if (file.contentType case final type?) {
      body['contentType'] = type.mimeType;
    }
    body['content'] = base64Encode(bytes.takeBytes());
  }
  return body;
}

/// Builds the `{token, route, query, body}` envelope the core expects, with
/// [body] in place of the request's own data when given.
///
/// Kept a free function so the mapping is testable on its own: this is where a
/// request stops being an HTTP request and becomes a core call, and getting it
/// wrong is silent.
Map<String, Object?> buildCoreRequest(
  RequestOptions options,
  ResolvedRoute resolved, {
  Object? body,
}) {
  final envelope = <String, Object?>{
    'token': _bearerToken(options.headers),
    'route': resolved.values,
    'query': {
      for (final entry in options.queryParameters.entries)
        if (entry.value != null) entry.key: _queryValue(entry.value),
    },
  };

  body ??= options.data;
  if (body != null) {
    // The body travels unchanged — it is already the JSON the API would have
    // received, decimals included, and re-encoding it through anything numeric
    // is precisely how BR-05 gets broken (FR-DA-11).
    envelope['body'] = body is String ? jsonDecode(body) : body;
  }

  return envelope;
}

/// The bearer token, without the scheme, or an empty string when there is none.
///
/// The core wants the token itself; `dio` carries it as `Bearer <token>`.
String _bearerToken(Map<String, dynamic> headers) {
  final header = headers['Authorization'] ?? headers['authorization'];
  if (header is! String || header.isEmpty) return '';

  const prefix = 'Bearer ';
  return header.startsWith(prefix) ? header.substring(prefix.length) : header;
}

/// Query values reach the core as JSON, so a list stays a list and everything
/// else travels as the string the API would have parsed from the query string.
Object? _queryValue(Object? value) => switch (value) {
  Iterable<Object?>() => [for (final item in value) item.toString()],
  bool() || num() => value,
  _ => value.toString(),
};

const _jsonHeaders = {
  Headers.contentTypeHeader: [Headers.jsonContentType],
};

/// A failure shaped like the API's own envelope, so the repositories read its
/// reason exactly as they read the API's (`FR-DA-14`): the reason in `errors`,
/// where the API and the core both put a refusal's reason.
ResponseBody _json(int status, String message) => ResponseBody.fromString(
  jsonEncode({
    'data': null,
    'messages': const <String>[],
    'errors': [message],
    'success': false,
  }),
  status,
  headers: _jsonHeaders,
);
