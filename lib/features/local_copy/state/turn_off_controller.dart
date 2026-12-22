/// Returning this device to server only (UC-56, FR-SY-03): the outbox is
/// sent, and only when nothing is left to send and no conflict waits are
/// the copy and its device key erased and the data path sent to the server.
/// Otherwise the copy stays as it was, and the state says why.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../billing/data/local_core_session.dart' show notAReplicaCode;
import '../data/replica_providers.dart';
import '../domain/sync_status.dart';
import '../ui/local_copy_texts.dart';
import 'device_mode.dart';
import 'local_copy_eraser.dart';
import 'lost_copy.dart';
import 'sync_controller.dart';

@immutable
sealed class TurnOffState {
  const TurnOffState();
}

/// Nothing asked, or the last outcome dismissed.
final class TurnOffIdle extends TurnOffState {
  const TurnOffIdle();
}

/// Sending the outbox, then erasing the copy.
final class TurnOffSending extends TurnOffState {
  const TurnOffSending();
}

/// AF-01: the server can't be asked, so nothing can be sent.
final class TurnOffNeedsConnection extends TurnOffState {
  const TurnOffNeedsConnection();
}

/// AF-03: sending stopped with changes left; [reason] is the status line's.
final class TurnOffStopped extends TurnOffState {
  const TurnOffStopped(this.reason);

  final String reason;
}

/// AF-02: [count] conflicts wait for Redo or Discard, or the copy is kept.
final class TurnOffConflicts extends TurnOffState {
  const TurnOffConflicts(this.count);

  final int count;
}

/// The copy and its key are erased; the device works on the server only.
final class TurnOffDone extends TurnOffState {
  const TurnOffDone();
}

/// A69: the core holds the copy and its key is gone: nothing can be sent,
/// and only discarding the copy returns the device to server only.
final class TurnOffKeyLost extends TurnOffState {
  const TurnOffKeyLost();
}

/// Erasing failed, and nothing was changed: [reason] says why.
final class TurnOffFailed extends TurnOffState {
  const TurnOffFailed(this.reason);

  final String reason;
}

final turnOffControllerProvider =
    NotifierProvider<TurnOffController, TurnOffState>(TurnOffController.new);

class TurnOffController extends Notifier<TurnOffState> {
  /// The account the outcome shown is for.
  String? _for;

  @override
  TurnOffState build() {
    // One account's outcome is never shown to another.
    ref.listen(sessionProvider, (_, next) {
      final shown = state is! TurnOffIdle && state is! TurnOffSending;
      final subject = next is SignedIn ? next.subjectReference : null;
      if (shown && subject != _for) state = const TurnOffIdle();
    });
    return const TurnOffIdle();
  }

  /// UC-56: *Server only* chosen on a device holding a copy.
  Future<void> turnOff() async {
    if (state is TurnOffSending) return;
    final instance = ref.read(instanceConfigProvider);
    final marker = instance.localCopy;
    if (!instance.holdsLocalCopy || marker == null) {
      // No copy: only the choice is left to change.
      await ref.read(deviceModeProvider.notifier).choose(DeviceMode.serverOnly);
      return;
    }
    _for = marker.subject;

    // A69: a copy whose key is lost can't be sent or ended: only discarded.
    if (ref.read(lostCopyProvider).keyLost) {
      state = const TurnOffKeyLost();
      return;
    }

    // AF-01: sending needs the copy's account, verified by the server. A
    // copy of an erased account sends nothing (FR-SY-18): only its account
    // is asked for, and the erase goes on with nothing to lose.
    final session = ref.read(sessionProvider);
    if (session is! SignedIn ||
        session.subjectReference != marker.subject ||
        (!marker.accountErased && session.server != ServerSession.verified)) {
      state = const TurnOffNeedsConnection();
      return;
    }

    state = const TurnOffSending();
    final sync = ref.read(syncControllerProvider.notifier);
    // Outside the lock, then the lock: never one inside the other (A15).
    final SyncStatus? sent;
    try {
      sent = await sync.sendNow();
    } on Object catch (error, stack) {
      // A send that threw: the copy is kept, and the choice is free again.
      _report(error, stack);
      if (ref.mounted) state = const TurnOffStopped(copyCouldNotBeOpened);
      return;
    }
    if (!ref.mounted) return;
    final stopped = _stoppedBy(sent);
    if (stopped != null) {
      state = stopped;
      return;
    }

    TurnOffState outcome;
    try {
      outcome = await sync.exclusive(_eraseIfAllSent);
    } on Object catch (error, stack) {
      // Not a send that stopped: the erase itself went wrong.
      _report(error, stack);
      outcome = const TurnOffFailed(copyNotErased);
    }
    if (ref.mounted) state = outcome;
  }

  /// A69: the copy whose key is lost is discarded (its marker and key; the
  /// user was warned that what wasn't sent is lost), and the device works
  /// on the server only. A copy that opens instead (its key back, A74) is
  /// kept, and the choice is free again: turning off then sends it first.
  Future<void> discardLostCopy() async {
    if (state is! TurnOffKeyLost) return;
    state = const TurnOffSending();
    var outcome = LostCopyDiscard.failed;
    try {
      outcome = await ref.read(lostCopyProvider).discard();
      if (outcome == LostCopyDiscard.discarded && ref.mounted) {
        await ref
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.serverOnly);
      }
    } on Object catch (error, stack) {
      _report(error, stack);
    }
    if (!ref.mounted) return;
    state = switch (outcome) {
      LostCopyDiscard.discarded => const TurnOffDone(),
      LostCopyDiscard.opened => const TurnOffIdle(),
      LostCopyDiscard.elsewhere => const TurnOffFailed(copyHeldElsewhere),
      LostCopyDiscard.failed => const TurnOffFailed(copyNotDiscarded),
    };
  }

  /// Leaves an outcome; with conflicts, it is *Keep the copy*.
  void dismiss() {
    if (state is! TurnOffSending) state = const TurnOffIdle();
  }

  /// What sending left that keeps the copy (AF-02, AF-03), or `null` when
  /// everything reached the server.
  static TurnOffState? _stoppedBy(SyncStatus? sent) {
    // Nothing was sent: work on the copy holds it (A15).
    if (sent == null) return const TurnOffStopped(turnOffNotSent);
    final reason = switch (sent.phase) {
      SyncPhase.offline => sendingNeedsConnection,
      SyncPhase.serverProblem => syncStoppedText(sent.message),
      SyncPhase.pausedSignIn => pausedSignInText,
      SyncPhase.pausedPayment => pausedPaymentText,
      SyncPhase.failed => copyCouldNotBeOpened,
      SyncPhase.elsewhere => copyHeldElsewhere,
      // FR-SY-18: nothing can be sent. With nothing to lose the copy is
      // erased, as any turn-off's is.
      SyncPhase.accountErased when sent.pending > 0 || sent.conflicts > 0 =>
        copyAccountErasedText,
      _ when sent.pending > 0 => changesWaitingText(sent.pending),
      _ => null,
    };
    if (reason != null) return TurnOffStopped(reason);
    if (sent.conflicts > 0) return TurnOffConflicts(sent.conflicts);
    return null;
  }

  /// Under the lock, once the copy's gate is closed and drained (A54): the
  /// core asked again, since a write may have landed after the send, then
  /// the copy erased.
  ///
  /// A64: the device's choice is server only before the erase starts, so a
  /// turn-off interrupted is finished at the next start without a fresh copy
  /// taken against it. Whatever stops the erase before the copy is ended
  /// gives the choice back; an end not known to have run keeps it.
  Future<TurnOffState> _eraseIfAllSent() async {
    final mode = ref.read(deviceModeProvider.notifier);
    var endedInCore = false;
    Future<void> chooseKeepAgain() async {
      if (endedInCore || !ref.mounted) return;
      try {
        await mode.choose(DeviceMode.keepCopy);
      } on Object catch (error, stack) {
        _report(error, stack);
      }
    }

    TurnOffState? kept;
    final Result<void> erased;
    try {
      await mode.choose(DeviceMode.serverOnly);
      erased = await eraseLocalCopy(
        ref,
        mayEnd: () async {
          kept = switch (await ref.read(replicaRepositoryProvider).state()) {
            Success(:final value) when value.pending > 0 => TurnOffStopped(
              changesWaitingText(value.pending),
            ),
            Success(:final value) when value.conflicts > 0 => TurnOffConflicts(
              value.conflicts,
            ),
            Success() => null,
            // The core holds no copy any more: there is nothing to lose.
            Failure(:final code) when code == notAReplicaCode => null,
            Failure(:final message) => TurnOffFailed(message),
          };
          return kept == null;
        },
        ended: () async => endedInCore = true,
      );
    } on Object {
      await chooseKeepAgain();
      rethrow;
    }
    // Not known whether the copy ended: the next start finishes the erase,
    // and server only stays chosen meanwhile.
    if (erased case Failure(:final code) when code == eraseOutcomeUnknownCode) {
      endedInCore = true;
    }
    await chooseKeepAgain();
    return kept ??
        switch (erased) {
          Success() => const TurnOffDone(),
          Failure(:final message) => TurnOffFailed(message),
        };
  }

  static void _report(Object error, StackTrace stack) =>
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local copy',
          context: ErrorDescription('while returning to server only'),
        ),
      );
}
