/// Erasing this device's local copy and its device key (UC-56, FR-SY-03),
/// for returning the device to server only, signing out of a copy and
/// erasing the account.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/result/result.dart';
import '../../../core/storage/device_key_store.dart';
import '../../billing/data/local_core_session.dart' show notAReplicaCode;
import '../data/replica_providers.dart';
import '../ui/local_copy_texts.dart';
import 'sync_timers.dart';

/// What [eraseLocalCopy] answers when its `mayEnd` kept the copy.
const erasingDeclinedCode = 'erasing-declined';

/// What [eraseLocalCopy] answers when it can't tell whether the end ran:
/// the marker keeps `ending: erase` for the next start.
const eraseOutcomeUnknownCode = 'erase-outcome-unknown';

/// Whether an `end` ran, asked after one whose answer said nothing of it.
enum EndOutcome { ended, notEnded, unknown }

/// After an `end` that threw or failed with no code: the core's state says
/// whether the copy is still there. `not-a-replica`, or an access that found
/// the core no copy, is the end done; a state read is the copy as it was;
/// anything else is not known.
Future<EndOutcome> endOutcome(Ref ref) async {
  try {
    final now = await ref.read(replicaRepositoryProvider).state();
    switch (now) {
      case Success():
        return EndOutcome.notEnded;
      case Failure(:final code) when code == notAReplicaCode:
        return EndOutcome.ended;
      case Failure():
        break;
    }
  } on Object catch (error, stack) {
    _report(error, stack);
  }
  return ref.mounted &&
          ref.read(localCopyAccessProvider) is CopyAccessNotAReplica
      ? EndOutcome.ended
      : EndOutcome.unknown;
}

/// Ends the copy in the core and erases it, then its key and its marker.
///
/// It must run under `SyncController.exclusive` (A15), so that no cycle
/// runs between the end and the marker going; and never from code that a
/// cycle or exclusive work awaits. Whatever comes of it, it ends with
/// [LocalCopyAccess.reset], which ends the hold and opens the gate.
///
/// In order:
/// 1. The marker is marked with [ending], `erase` unless given (A8a): a
///    crash from here on leaves a marker that the next start finishes as an
///    erase. Account erasure marks `eraseAccount` (A68).
/// 2. The gate closes (A54): gated requests are refused with
///    [copyClosingMessage], and those already past it are waited for, up to
///    [drainBound]. On timeout nothing else is changed.
/// 3. [mayEnd], when given, asks whether to go on, now that nothing more can
///    land in the copy. `false` keeps the copy: the answer is a failure
///    coded [erasingDeclinedCode].
/// 4. `replica.end(keep: false, discardPending: true)` (the user confirmed
///    losing what is unsent, or the account is gone). `not-a-replica`
///    counts as done. A throw, or a failure with no code, asks
///    [endOutcome]: ended goes on, not ended is answered with nothing
///    changed, and not known keeps `ending: erase`
///    ([eraseOutcomeUnknownCode]). Any other failure is answered with
///    nothing changed.
/// 5. [ended], when given, runs: the copy is gone from the core.
/// 6. The device key is cleared, then the marker removed.
///
/// Before the end, "nothing changed" rewrites the marker as it was, unless
/// [keepEndingOnFailure], which leaves `ending: erase` for the next start to
/// finish (an account already erased on the server). After the end, a
/// failure always leaves `ending: erase`.
Future<Result<void>> eraseLocalCopy(
  Ref ref, {
  Future<bool> Function()? mayEnd,
  Future<void> Function()? ended,
  bool keepEndingOnFailure = false,
  LocalCopyEnding ending = LocalCopyEnding.erase,
}) async {
  final markers = ref.read(instanceConfigProvider.notifier);
  final access = ref.read(localCopyAccessProvider.notifier);
  final replica = ref.read(replicaRepositoryProvider);
  final keys = ref.read(deviceKeyStoreProvider);
  final timers = ref.read(syncTimersProvider);
  final marker = ref.read(instanceConfigProvider).localCopy;
  var endedInCore = false;

  // Leaves the marker as it was before step 1, when that is asked.
  Future<void> unmark() async {
    if (marker == null || keepEndingOnFailure) return;
    try {
      await markers.useLocalCopy(marker);
    } on Object catch (error, stack) {
      _report(error, stack);
    }
  }

  try {
    if (marker != null) {
      await markers.markLocalCopyEnding(ending);
    }
    access.beginClosing();
    if (!await drainedWithin(access, timers, drainBound)) {
      await unmark();
      return const Failure(
        message: copyBusyNotErased,
        kind: FailureKind.unreachable,
      );
    }
    if (mayEnd != null && !await mayEnd()) {
      await unmark();
      return const Failure(
        message: copyNotErased,
        kind: FailureKind.conflict,
        code: erasingDeclinedCode,
      );
    }

    Result<void> answer;
    var unclear = false;
    try {
      answer = await replica.end(keep: false, discardPending: true);
    } on Object catch (error, stack) {
      _report(error, stack);
      unclear = true;
      answer = const Failure(
        message: copyNotErased,
        kind: FailureKind.serverError,
      );
    }
    if (answer case Failure(:final code) when code != notAReplicaCode) {
      final outcome = unclear || code == null
          ? await endOutcome(ref)
          : EndOutcome.notEnded;
      switch (outcome) {
        case EndOutcome.notEnded:
          await unmark();
          return answer;
        case EndOutcome.unknown:
          return const Failure(
            message: eraseOutcomeUnknown,
            kind: FailureKind.unreachable,
            code: eraseOutcomeUnknownCode,
          );
        case EndOutcome.ended:
          break;
      }
    }
    endedInCore = true;

    if (ended != null) {
      try {
        await ended();
      } on Object catch (error, stack) {
        // The erase goes on: the copy is already gone from the core.
        _report(error, stack);
      }
    }
    await keys.clear();
    await markers.leaveLocalCopy();
    return const Success(null);
  } on Object catch (error, stack) {
    // Storage that failed. Before the end the copy is as it was; after it,
    // the marker keeps `ending: erase` for the next start.
    _report(error, stack);
    if (!endedInCore) await unmark();
    return const Failure(message: copyNotErased, kind: FailureKind.serverError);
  } finally {
    if (ref.mounted) access.reset();
  }
}

void _report(Object error, StackTrace stack) => FlutterError.reportError(
  FlutterErrorDetails(
    exception: error,
    stack: stack,
    library: 'local copy',
    context: ErrorDescription("while erasing this device's copy"),
  ),
);
