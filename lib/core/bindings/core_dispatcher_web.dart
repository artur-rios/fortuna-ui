/// The dispatcher on the web: the core in a module Web Worker (local mode in
/// the browser).
///
/// Selected by the conditional import in `core_dispatcher.dart`. Thin on
/// purpose: everything the protocol decides is `WorkerCoreDispatcher`'s, which
/// a unit test reaches; this file only talks to the browser's worker.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'core_dispatcher.dart';
import 'worker_core_dispatcher.dart';

/// The request the worker takes.
extension type _Request._(JSObject _) implements JSObject {
  external factory _Request({int id, String symbol, String request});
}

/// A reply the worker posts: `{id, status, body}` or `{id, error}`.
extension type _Reply._(JSObject _) implements JSObject {
  external JSNumber get id;
  external JSNumber? get status;
  external JSString? get body;
  external _Error? get error;
}

extension type _Error._(JSObject _) implements JSObject {
  external JSString? get kind;
  external JSString? get message;
}

/// One `core/worker.js`.
class _BrowserWorkerPort implements CoreWorkerPort {
  _BrowserWorkerPort(String script)
    : _worker = web.Worker(script.toJS, web.WorkerOptions(type: 'module')) {
    _worker
      ..addEventListener('message', _onMessage.toJS)
      ..addEventListener('error', _onError.toJS);
  }

  final web.Worker _worker;
  final _replies = StreamController<CoreWorkerReply>();

  /// The requests posted and not yet answered.
  final _pending = <int>{};

  /// Why the worker failed outright, once it has.
  String? _failure;

  @override
  Stream<CoreWorkerReply> get replies => _replies.stream;

  @override
  void post(int id, String symbol, String request) {
    final failure = _failure;
    if (failure != null) {
      // A worker that failed (its script would not load) never answers.
      if (!_replies.isClosed) _replies.add(_crashed(id, failure));
      return;
    }
    _pending.add(id);
    _worker.postMessage(_Request(id: id, symbol: symbol, request: request));
  }

  @override
  void terminate() {
    _worker.terminate();
    _pending.clear();
    unawaited(_replies.close());
  }

  void _onMessage(web.MessageEvent event) {
    final CoreWorkerReply reply;
    try {
      reply = _read(event.data as _Reply);
    } on Object catch (error) {
      _failAll('The core worker answered something unreadable: $error.');
      return;
    }
    _pending.remove(reply.id);
    if (!_replies.isClosed) _replies.add(reply);
  }

  /// The worker failed outright: its script or a module would not load, or
  /// something threw outside the worker's own handler.
  void _onError(web.Event event) {
    event.preventDefault();
    final message = event.isA<web.ErrorEvent>()
        ? (event as web.ErrorEvent).message
        : '';
    _failAll(
      message.isEmpty
          ? 'The core worker failed.'
          : 'The core worker failed: $message',
    );
  }

  void _failAll(String message) {
    _failure = message;
    final ids = _pending.toList();
    _pending.clear();
    for (final id in ids) {
      if (!_replies.isClosed) _replies.add(_crashed(id, message));
    }
  }

  static CoreWorkerReply _crashed(int id, String message) =>
      CoreWorkerReply.error(
        id: id,
        kind: CoreUnavailableKind.crashed,
        message: message,
      );

  static CoreWorkerReply _read(_Reply reply) {
    final id = reply.id.toDartInt;
    final error = reply.error;
    if (error != null) {
      return CoreWorkerReply.error(
        id: id,
        kind: coreUnavailableKindNamed(error.kind?.toDart),
        message: error.message?.toDart ?? '',
      );
    }
    return CoreWorkerReply.response(
      id: id,
      status: reply.status!.toDartInt,
      body: reply.body?.toDart ?? '',
    );
  }
}

/// The dispatcher for the web: a new `worker.js` under [libraryPath] each time
/// one is needed.
///
/// [libraryPath] is the probe's `core/`, so the script is `core/worker.js`:
/// relative, so it resolves against the document's base href wherever the app
/// is served from.
CoreDispatcher platformCoreDispatcher({required String libraryPath}) =>
    WorkerCoreDispatcher(() => _BrowserWorkerPort('${libraryPath}worker.js'));
