/// The timers sync runs on: its triggers, its backoff and the bound on a
/// refresh's wait. A provider so a test advances them itself and never waits
/// on real time.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/local_copy_access.dart';

/// Schedules callbacks; each call answers the function that cancels it.
abstract interface class SyncTimers {
  /// Calls [callback] every [interval] until cancelled.
  void Function() every(Duration interval, void Function() callback);

  /// Calls [callback] once, after [delay], unless cancelled first.
  void Function() after(Duration delay, void Function() callback);
}

/// The real timers.
class _DartSyncTimers implements SyncTimers {
  const _DartSyncTimers();

  @override
  void Function() every(Duration interval, void Function() callback) =>
      Timer.periodic(interval, (_) => callback()).cancel;

  @override
  void Function() after(Duration delay, void Function() callback) =>
      Timer(delay, callback).cancel;
}

final syncTimersProvider = Provider<SyncTimers>(
  (ref) => const _DartSyncTimers(),
);

/// How long a refresh or an end waits for the requests already on their way
/// to the copy before it gives up and leaves the copy as it was (A45, A54).
const drainBound = Duration(seconds: 30);

/// Whether the gated requests [access] counts finished within [bound].
Future<bool> drainedWithin(
  LocalCopyAccess access,
  SyncTimers timers,
  Duration bound,
) {
  final answer = Completer<bool>();
  final cancel = timers.after(bound, () {
    if (!answer.isCompleted) answer.complete(false);
  });
  unawaited(
    access.drained().then((_) {
      cancel();
      if (!answer.isCompleted) answer.complete(true);
    }),
  );
  return answer.future;
}
