/// The web core's dispatcher: the core in a Web Worker (local mode in the
/// browser).
///
/// Pure Dart on purpose, so the protocol's every path is reachable from a unit
/// test on the VM. The browser itself is behind [CoreWorkerPort], which
/// `core_dispatcher_web.dart` implements over `core/worker.js`.
///
/// The worker (fortuna-api's `native/fortuna-core/web/worker.js`) takes
/// `{id, symbol, request}` and answers `{id, status, body}`, the core's answer,
/// or `{id, error: {kind, message}}`. It never parses a body, and neither does
/// this side: the body reaches the caller exactly as the core wrote it.
library;

import 'dart:async';

import 'package:meta/meta.dart';

import 'core_dispatcher.dart';

/// The core's initialization export, which this dispatcher replays on a new
/// worker.
const initializeSymbol = 'fortuna_initialize';

/// The core's shutdown export, sent before the worker is terminated.
const shutdownSymbol = 'fortuna_shutdown';

/// One answer from the worker: the core's [status] and [body], or the [kind]
/// of problem that kept the core from answering.
@immutable
class CoreWorkerReply {
  const CoreWorkerReply.response({
    required this.id,
    required int this.status,
    required String this.body,
  }) : kind = null,
       message = '';

  const CoreWorkerReply.error({
    required this.id,
    required CoreUnavailableKind this.kind,
    required this.message,
  }) : status = null,
       body = null;

  /// The request this answers.
  final int id;

  /// The core's status, where it answered.
  final int? status;

  /// The core's response JSON, untouched, where it answered.
  final String? body;

  /// Why the core did not answer, where it did not.
  final CoreUnavailableKind? kind;

  /// The worker's reason, where the core did not answer.
  final String message;
}

/// The kind the worker names in an error reply. A name this side does not know
/// is [CoreUnavailableKind.crashed]: the worker is in a state nobody planned
/// for, and starting another is the safe answer.
CoreUnavailableKind coreUnavailableKindNamed(String? name) => switch (name) {
  'openElsewhere' => CoreUnavailableKind.openElsewhere,
  'storageUnavailable' => CoreUnavailableKind.storageUnavailable,
  _ => CoreUnavailableKind.crashed,
};

/// One running worker.
abstract interface class CoreWorkerPort {
  /// Sends the request [id] to call [symbol] with [request].
  void post(int id, String symbol, String request);

  /// The worker's replies. A worker that fails outright answers `crashed` for
  /// every request it had not answered.
  Stream<CoreWorkerReply> get replies;

  /// Stops the worker at once, which releases its lock and its storage.
  void terminate();
}

/// What the user is told when a worker could not be started or initialized.
const coreCouldNotStartMessage =
    'Fortuna could not start its local core. Restart Fortuna, or connect to '
    'an instance.';

/// Starts a worker.
typedef CoreWorkerPortFactory = CoreWorkerPort Function();

/// Runs the core in a Web Worker started by the factory.
///
/// A worker that answers an error is finished with: it latches `crashed` after
/// a panic or when the core's module would not load, `openElsewhere` while
/// another tab holds the core, and `storageUnavailable` when the browser
/// refused it storage. So any error
/// reply terminates the worker (which releases its lock), fails every call
/// still waiting on it with that kind, and is reported on [problems]; the next
/// call starts a new worker. The dispatcher does not retry by itself: the
/// screen offers "Try again", which is that next call.
///
/// A new worker is initialized before anything else reaches it, with the
/// request [initialize] was last given; `409` counts as initialized.
class WorkerCoreDispatcher
    implements CoreDispatcher, CoreProblemSource, AbandonableCoreDispatcher {
  WorkerCoreDispatcher(this._startWorker);

  final CoreWorkerPortFactory _startWorker;

  final _problems = StreamController<CoreUnavailableKind>.broadcast();

  /// The last problem reported, until a call succeeds: replayed to a listener
  /// that arrives after it, since the first calls at start (another tab's
  /// lock, a private window) usually fail before the screen that explains
  /// them is listening.
  CoreUnavailableKind? _latestProblem;
  final _pending = <int, Completer<CoreResponse>>{};
  var _nextId = 0;

  /// The worker being started or in use; replies from any other are ignored.
  CoreWorkerPort? _live;
  StreamSubscription<CoreWorkerReply>? _subscription;

  /// The worker once it is ready for requests.
  CoreWorkerPort? _ready;

  /// The start of [_live], while it is being initialized.
  Future<CoreWorkerPort>? _starting;

  String? _initializeRequest;
  var _disposed = false;

  /// Why the last worker was stopped.
  CoreUnavailable _lastFailure = const CoreUnavailable(
    'The core worker stopped.',
    kind: CoreUnavailableKind.crashed,
  );

  static const _disposedMessage = 'The core has already been shut down.';

  @override
  Stream<CoreUnavailableKind> get problems => Stream.multi((listener) {
    final latest = _latestProblem;
    if (latest != null) listener.add(latest);
    final subscription = _problems.stream.listen(
      listener.add,
      onError: listener.addError,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  });

  @override
  Future<CoreResponse> initialize(String requestJson) {
    _initializeRequest = requestJson;
    return _send(initializeSymbol, requestJson, replay: false);
  }

  @override
  Future<CoreResponse> call(String symbol, String requestJson) =>
      _send(symbol, requestJson, replay: true);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    final port = _ready;
    if (port != null) {
      // As on the desktop: shut the core down before the worker goes, so
      // SQLite closes cleanly. Bounded, since a hung worker must still go.
      try {
        await _post(
          port,
          shutdownSymbol,
          '{}',
        ).timeout(const Duration(seconds: 2));
      } on Object {
        // The terminate below is the backstop.
      }
    }

    _stop(const CoreUnavailable(_disposedMessage));
    await _problems.close();
  }

  /// Terminates the worker without the core's shutdown.
  @override
  Future<void> abandon() async {
    if (_disposed) return;
    _disposed = true;
    _stop(const CoreUnavailable(_disposedMessage));
    await _problems.close();
  }

  Future<CoreResponse> _send(
    String symbol,
    String requestJson, {
    required bool replay,
  }) async {
    if (_disposed) throw const CoreUnavailable(_disposedMessage);

    var port = _ready;
    if (port == null) {
      final starting = _starting ??= _start(replay: replay);
      try {
        port = await starting;
      } finally {
        if (identical(_starting, starting)) _starting = null;
      }
      // Stopped (or disposed) between its start and this call's turn.
      if (!identical(_ready, port)) throw _lastFailure;
    }
    return _post(port, symbol, requestJson);
  }

  Future<CoreWorkerPort> _start({required bool replay}) async {
    final CoreWorkerPort port;
    try {
      port = _startWorker();
    } on Object {
      // The browser's error says nothing a user can act on, and the app keeps
      // no log to put it in.
      throw const CoreUnavailable(coreCouldNotStartMessage);
    }
    _live = port;
    _subscription = port.replies.listen((reply) => _onReply(port, reply));

    final configuration = _initializeRequest;
    if (replay && configuration != null) {
      // Throws, having stopped the worker, if it answers an error instead.
      final response = await _post(port, initializeSymbol, configuration);
      if (response.status >= 400 && response.status != 409) {
        // As above: the core's body is not for the user.
        const failure = CoreUnavailable(coreCouldNotStartMessage);
        if (identical(_live, port)) _stop(failure);
        throw failure;
      }
    }

    // The worker could have been stopped while this waited.
    if (!identical(_live, port)) {
      throw const CoreUnavailable(
        'The core worker stopped while it was starting.',
        kind: CoreUnavailableKind.crashed,
      );
    }
    _ready = port;
    return port;
  }

  Future<CoreResponse> _post(CoreWorkerPort port, String symbol, String json) {
    final id = _nextId++;
    final completer = Completer<CoreResponse>();
    _pending[id] = completer;
    port.post(id, symbol, json);
    return completer.future;
  }

  void _onReply(CoreWorkerPort port, CoreWorkerReply reply) {
    if (!identical(_live, port)) return;

    final kind = reply.kind;
    if (kind != null) {
      _stop(CoreUnavailable(reply.message, kind: kind));
      _latestProblem = kind;
      if (!_problems.isClosed) _problems.add(kind);
      return;
    }
    // The core answers again, so what stopped it is over.
    _latestProblem = null;
    _pending
        .remove(reply.id)
        ?.complete(CoreResponse(status: reply.status!, body: reply.body!));
  }

  /// Terminates the worker and fails every call still waiting with [failure].
  void _stop(CoreUnavailable failure) {
    _lastFailure = failure;
    unawaited(_subscription?.cancel());
    _subscription = null;
    _live?.terminate();
    _live = null;
    _ready = null;

    final waiting = _pending.values.toList();
    _pending.clear();
    for (final completer in waiting) {
      completer.completeError(failure);
    }
  }
}
