/// One copy of Fortuna per database, natively.
///
/// On the web a Web Lock keeps the core to one tab. Natively nothing did: two
/// copies of the desktop app started on the same database would both open it,
/// and each would assume it was the only writer. This takes an exclusive lock
/// on a file beside the database before the core opens it, and refuses the
/// start as [CoreUnavailableKind.openElsewhere] when another copy holds it, so
/// the screen offers "Try again" as it does for a second tab.
library;

import 'dart:async';
import 'dart:convert';

import 'core_dispatcher.dart';

/// A lock held on a database's lock file.
abstract interface class DatabaseLock {
  /// Gives the lock up. Safe to call more than once.
  Future<void> release();
}

/// Takes the lock on the file at the path, or answers `null` when another
/// copy of Fortuna holds it.
typedef DatabaseLockAcquirer = Future<DatabaseLock?> Function(String path);

/// Takes the database's lock before the core beneath initializes.
class LockingCoreDispatcher
    implements CoreDispatcher, CoreProblemSource, AbandonableCoreDispatcher {
  LockingCoreDispatcher(this._inner, {required this.acquire});

  final CoreDispatcher _inner;

  /// Takes the lock beside the database.
  final DatabaseLockAcquirer acquire;

  /// The dispatcher beneath, which runs the core.
  CoreDispatcher get inner => _inner;

  DatabaseLock? _lock;

  final _problems = StreamController<CoreUnavailableKind>.broadcast();

  /// The last start refused, until one succeeds: replayed to a listener that
  /// arrives later, as the screen that shows it usually does.
  CoreUnavailableKind? _latestProblem;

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
  Future<CoreResponse> initialize(String requestJson) async {
    if (_lock == null) {
      final path = _databasePathOf(requestJson);
      if (path != null && path.isNotEmpty) {
        final lock = await acquire('$path.lock');
        if (lock == null) {
          _latestProblem = CoreUnavailableKind.openElsewhere;
          if (!_problems.isClosed) {
            _problems.add(CoreUnavailableKind.openElsewhere);
          }
          throw const CoreUnavailable(
            'Another copy of Fortuna has this database open.',
            kind: CoreUnavailableKind.openElsewhere,
          );
        }
        _lock = lock;
      }
    }

    final response = await _inner.initialize(requestJson);
    _latestProblem = null;
    return response;
  }

  @override
  Future<CoreResponse> call(String symbol, String requestJson) =>
      _inner.call(symbol, requestJson);

  /// Stops the dispatcher beneath without the core's shutdown (when it can),
  /// then lets go of this dispatcher's share of the lock.
  @override
  Future<void> abandon() async {
    try {
      final inner = _inner;
      if (inner is AbandonableCoreDispatcher) {
        await (inner as AbandonableCoreDispatcher).abandon();
      }
    } finally {
      await _lock?.release();
      _lock = null;
      await _problems.close();
    }
  }

  /// Shuts the core down first, so the database is closed before another copy
  /// may open it.
  @override
  Future<void> dispose() async {
    try {
      await _inner.dispose();
    } finally {
      await _lock?.release();
      _lock = null;
      await _problems.close();
    }
  }
}

/// The `databasePath` of the core's configuration, or `null` where it names
/// none (the core then reports its own error).
String? _databasePathOf(String requestJson) {
  try {
    final configuration = jsonDecode(requestJson);
    if (configuration is Map<String, Object?>) {
      final path = configuration['databasePath'];
      if (path is String) return path;
    }
  } on FormatException {
    // Not ours to judge: the core refuses a configuration it cannot read.
  }
  return null;
}
