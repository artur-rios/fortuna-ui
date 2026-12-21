/// The data path of a device that holds a local copy (FR-SY-15, contract §4).
///
/// While a copy is held every request goes either to the native core, with the
/// copy's own session token, or to the server: the routes the core lacks or
/// keeps server-only go to the server. A core 401 is the core's session
/// ending, never the server's, so it is answered here and never reaches
/// `onUnauthenticated`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bindings/core_route.dart';
import '../session/session.dart';
import '../session/session_controller.dart';
import 'local_copy_access.dart';

/// What a request is told while the copy is being taken fresh.
const freshCopyMessage =
    'This device is taking a fresh copy of your data. Try again in a moment.';

/// What a file not yet on the device is told while the server is out of reach
/// (UC-58 AF-06).
const fileNotOnDeviceMessage =
    "This file is not on this device yet. It opens when you're online.";

/// Counts the writes the core accepted, for sync to send them a few seconds
/// later (FR-SY).
final localWriteSignalProvider = NotifierProvider<LocalWriteSignal, int>(
  LocalWriteSignal.new,
);

class LocalWriteSignal extends Notifier<int> {
  @override
  int build() => 0;

  void signal() => state++;
}

/// Whether the server session is verified, so the server may be asked for
/// what the device lacks.
///
/// Until the session tells a verified server session from a stored one, a
/// signed-in session counts as the server's.
final serverSessionVerifiedProvider = Provider<bool>(
  (ref) => ref.watch(sessionProvider) is SignedIn,
);

/// The adapter that carries a copy's server-bound requests; a test stands in.
final copyServerAdapterProvider = Provider<HttpClientAdapter>(
  (ref) => HttpClientAdapter(),
);

final _reconcile = RegExp(r'^/api/transactions/[^/]+/reconcile$');

/// Whether a local copy leaves `method path` to the server. Mirrors the
/// core's `server_only` (`replica.rs`), and adds the poll of a server import,
/// `GET /api/me/data-import/{jobId}`, which belongs to the server in a copy.
bool isReplicaServerOnly(String method, String path) {
  final route = path.split('?').first;
  if (route.startsWith('/api/imports/') ||
      route.startsWith('/api/import-jobs') ||
      route.startsWith('/api/local-accounts')) {
    return true;
  }
  return switch (method.toUpperCase()) {
    'POST' =>
      _reconcile.hasMatch(route) ||
          route == '/api/exchange-rates' ||
          route == '/api/me/data-import' ||
          route == '/api/me/erasure',
    'GET' => route.startsWith('/api/me/data-import/'),
    _ => false,
  };
}

/// The core's POST routes that only read.
const _coreReads = {
  '/api/exchange-rates/convert',
  '/api/exports',
  '/api/reports/table',
  '/api/me/data-export',
};

ResponseBody _refusal(int status, String message) => ResponseBody.fromString(
  jsonEncode({
    'success': false,
    'data': null,
    'messages': const <String>[],
    'errors': [message],
  }),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

/// Sends to the core with the copy's own session token.
class CopyCoreAdapter implements HttpClientAdapter {
  CopyCoreAdapter(this.inner, this.tokens, {this.gateRefresh = true});

  final HttpClientAdapter inner;
  final CoreTokenSource tokens;

  /// Whether a request is refused while the copy is being taken fresh. The
  /// refresh itself reaches the core through an adapter that does not.
  final bool gateRefresh;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (gateRefresh && tokens.refreshing) {
      return _refusal(503, freshCopyMessage);
    }
    var token = await tokens.token();
    if (token == null) {
      if (gateRefresh && tokens.refreshing) {
        return _refusal(503, freshCopyMessage);
      }
      token = await tokens.renew();
      if (token == null) return _refusal(503, copyCouldNotBeOpened);
    }

    final first = await _send(options, token, requestStream, cancelFuture);
    if (first.statusCode != 401) return first;

    final renewed = await tokens.renew(failed: token);
    if (renewed == null) return _refusal(503, copyCouldNotBeOpened);
    final second = await _send(options, renewed, requestStream, cancelFuture);
    // No core 401 ever leaves: the server session is not what it says.
    return second.statusCode == 401
        ? _refusal(503, copyCouldNotBeOpened)
        : second;
  }

  // The shared options keep the server's token: a copy carries the core's.
  Future<ResponseBody> _send(
    RequestOptions options,
    String token,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => inner.fetch(
    options.copyWith(
      headers: {...options.headers, 'Authorization': 'Bearer $token'},
    ),
    requestStream,
    cancelFuture,
  );

  @override
  void close({bool force = false}) => inner.close(force: force);
}

/// Sends each request to the core or the server (FR-SY-15).
class RoutingHttpClientAdapter implements HttpClientAdapter {
  RoutingHttpClientAdapter({
    required this.core,
    required this.server,
    required this.onLocalWrite,
    required this.serverSessionVerified,
  });

  final HttpClientAdapter core;
  final HttpClientAdapter server;
  final void Function() onLocalWrite;
  final bool Function() serverSessionVerified;

  static final _attachment = RegExp(r'^/api/attachments/[^/]+$');

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final method = options.method.toUpperCase();
    final path = options.path.split('?').first;
    final onCore =
        !isReplicaServerOnly(method, path) &&
        resolveCoreRoute(method, path) != null;
    if (!onCore) return server.fetch(options, requestStream, cancelFuture);

    final response = await core.fetch(options, requestStream, cancelFuture);

    if (method == 'GET' && _attachment.hasMatch(path)) {
      return _attachmentAnswer(response, options, requestStream, cancelFuture);
    }
    final status = response.statusCode;
    if (method != 'GET' &&
        status >= 200 &&
        status < 300 &&
        !(method == 'POST' && _coreReads.contains(path))) {
      onLocalWrite();
    }
    return response;
  }

  /// A file the core has not downloaded is the server's to give.
  Future<ResponseBody> _attachmentAnswer(
    ResponseBody response,
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (response.statusCode != 404) return response;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
    }
    final body = bytes.takeBytes();
    final passed = ResponseBody(
      Stream.value(body),
      response.statusCode,
      headers: response.headers,
      statusMessage: response.statusMessage,
    );
    if (_codeOf(body) != 'attachment-not-downloaded') return passed;
    if (!serverSessionVerified()) {
      return _refusal(503, fileNotOnDeviceMessage);
    }
    return server.fetch(options, requestStream, cancelFuture);
  }

  /// `data.code` of the core's envelope; the code is read nowhere else.
  static String? _codeOf(Uint8List body) {
    try {
      final envelope = jsonDecode(utf8.decode(body));
      if (envelope is Map && envelope['data'] is Map) {
        final code = (envelope['data'] as Map)['code'];
        return code is String ? code : null;
      }
    } on FormatException {
      // Not the envelope: no code.
    }
    return null;
  }

  @override
  void close({bool force = false}) {
    core.close(force: force);
    server.close(force: force);
  }
}
