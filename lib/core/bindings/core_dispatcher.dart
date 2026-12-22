/// The seam between the application and the core's C ABI (UC-02, FR-DA-08).
///
/// Deliberately free of `dart:ffi`. Everything above the bindings layer — the
/// Dio adapter, and through it every repository — talks to this interface, so
/// the transport can be faked in a test without a library on disk and without
/// tripping `IR-13`.
///
/// The implementation that actually crosses the boundary lives in
/// `core_dispatcher_native.dart`, behind a conditional import, because
/// `dart:ffi` does not exist on the web. On the web the core runs in a Web
/// Worker instead (`worker_core_dispatcher.dart`, `core_dispatcher_web.dart`).
library;

import 'package:meta/meta.dart';

import 'core_dispatcher_unsupported.dart'
    if (dart.library.js_interop) 'core_dispatcher_web.dart'
    if (dart.library.ffi) 'core_dispatcher_native.dart';

/// What the core answered: an HTTP-compatible status and a JSON body.
///
/// The core mirrors the API's own `DataOutput` envelope, which is what lets one
/// set of repositories read both transports (`FR-DA-03`).
@immutable
class CoreResponse {
  const CoreResponse({required this.status, required this.body});

  /// One of the `FORTUNA_STATUS_*` values, which are HTTP status codes.
  final int status;

  /// The response JSON, or empty where the core returned no body.
  final String body;
}

/// Why the core could not be reached.
enum CoreUnavailableKind {
  /// The library is missing or will not load, the worker could not be started,
  /// the core could not be initialized, or the dispatcher was disposed.
  unavailable,

  /// Another browser tab holds the web core (its Web Lock), or natively
  /// another copy of Fortuna holds the database's lock file; only one may run
  /// the core on a database at a time.
  openElsewhere,

  /// The browser refused the web core its storage (the origin-private file
  /// system), or has no Web Locks to keep it to one tab.
  storageUnavailable,

  /// The web core stopped (a panic traps it), or its module would not load (a
  /// network failure, most often); the next call starts it again.
  crashed,
}

/// Raised when the core cannot be reached at all — the library is missing, will
/// not load, or the worker died.
///
/// Never escapes the data layer: the Dio adapter turns it into a response the
/// repositories render as a [Failure] (`FR-DA-10`, `AF-01`).
class CoreUnavailable implements Exception {
  const CoreUnavailable(
    this.message, {
    this.kind = CoreUnavailableKind.unavailable,
  });

  final String message;

  /// Why, for a screen that says more than [message] (the web's other tab).
  final CoreUnavailableKind kind;

  @override
  String toString() => message;
}

/// Carries one operation across the FFI boundary.
abstract interface class CoreDispatcher {
  /// Initializes the core. Safe to call more than once — a second call answers
  /// `409`, which the caller treats as already-initialized.
  Future<CoreResponse> initialize(String requestJson);

  /// Calls [symbol] with [requestJson] and returns what the core answered.
  ///
  /// Every string the core returns is released before this completes, including
  /// where the call failed (`FR-DA-09`).
  Future<CoreResponse> call(String symbol, String requestJson);

  /// Shuts the core down and stops the worker.
  Future<void> dispose();
}

/// A dispatcher that can stop its worker without shutting the core down:
/// for a core it did not start. Natively the core library is one per
/// process, so `fortuna_shutdown` from a dispatcher whose `initialize` was
/// answered `409` would stop whoever did start it.
abstract interface class AbandonableCoreDispatcher {
  /// Stops the worker (the isolate, or the web worker) without the core's
  /// shutdown, and lets go of what the dispatcher holds.
  Future<void> abandon();
}

/// A dispatcher that reports the core's problems as they happen, for a screen
/// to react to (the web worker's other tab, or its crash).
abstract interface class CoreProblemSource {
  Stream<CoreUnavailableKind> get problems;
}

/// Initializes the core exactly once, before the first operation reaches it.
///
/// The core refuses every operation with `503` until `fortuna_initialize` has
/// run, and answers `409` if it runs twice. Both are handled here rather than
/// by every caller: a repository should not have to know the core has a
/// lifecycle, any more than it knows an HTTP client has a connection pool.
class InitializingCoreDispatcher implements CoreDispatcher, CoreProblemSource {
  InitializingCoreDispatcher(this._inner, {required this.configurationJson});

  final CoreDispatcher _inner;

  /// The `{databasePath, localAuthEnabled, tokenLifetimeSeconds}` object the
  /// core is initialized from.
  final String configurationJson;

  Future<void>? _initializing;

  Future<void> _ensureInitialized() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    final CoreResponse response;
    try {
      response = await _inner.initialize(configurationJson);
    } on CoreUnavailable {
      // As below: the web worker refuses while another tab holds the core,
      // and a later call must reach it again rather than this failure.
      _initializing = null;
      rethrow;
    }

    // 409 is "already initialized", which is a success from here: another
    // dispatcher in this process got there first.
    if (response.status >= 400 && response.status != 409) {
      // Cleared so a later call retries rather than being permanently poisoned
      // by one bad start — a database that was locked a moment ago may not be.
      _initializing = null;
      throw CoreUnavailable(
        'The Fortuna core could not be initialized '
        '(${response.status}): ${response.body}',
      );
    }
  }

  @override
  Future<CoreResponse> initialize(String requestJson) =>
      _inner.initialize(requestJson);

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    await _ensureInitialized();
    return _inner.call(symbol, requestJson);
  }

  @override
  Future<void> dispose() => _inner.dispose();

  /// The problems of the dispatcher beneath, where it reports any.
  @override
  Stream<CoreUnavailableKind> get problems => switch (_inner) {
    final CoreProblemSource source => source.problems,
    _ => const Stream.empty(),
  };
}

/// The dispatcher for this platform, over the library at [libraryPath].
///
/// Resolves to the isolate-backed `dart:ffi` implementation where there is one,
/// and on the web to the Web Worker serving the core under [libraryPath].
CoreDispatcher createCoreDispatcher({required String libraryPath}) =>
    platformCoreDispatcher(libraryPath: libraryPath);
