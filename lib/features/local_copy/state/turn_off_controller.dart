/// Returning this device to server only (UC-56, FR-SY-03): the outbox is
/// sent, and only when nothing is left to send and no conflict waits are
/// the copy and its device key erased and the data path sent to the server.
/// Otherwise the copy stays as it was, and the state says why.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../billing/data/local_core_session.dart' show notAReplicaCode;
import '../data/replica_providers.dart';
import '../domain/sync_status.dart';
import '../ui/local_copy_texts.dart';
import 'device_mode.dart';
import 'local_copy_eraser.dart';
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

    // AF-01: sending needs the copy's account, verified by the server.
    final session = ref.read(sessionProvider);
    if (session is! SignedIn ||
        session.subjectReference != marker.subject ||
        session.server != ServerSession.verified) {
      state = const TurnOffNeedsConnection();
      return;
    }

    state = const TurnOffSending();
    final TurnOffState outcome;
    try {
      outcome = await _sendThenErase();
    } on Object catch (error, stack) {
      // A send that threw: the copy is kept, and the choice is free again.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local copy',
          context: ErrorDescription('while returning to server only'),
        ),
      );
      if (ref.mounted) state = const TurnOffStopped(copyCouldNotBeOpened);
      return;
    }
    if (ref.mounted) state = outcome;
  }

  Future<TurnOffState> _sendThenErase() async {
    final sync = ref.read(syncControllerProvider.notifier);
    // Outside the lock, then the lock: never one inside the other (A15).
    final sent = await sync.sendNow();
    final stopped = _stoppedBy(sent);
    if (stopped != null || !ref.mounted) return stopped ?? const TurnOffIdle();

    final outcome = await sync.exclusive(_eraseIfAllSent);
    if (outcome is TurnOffDone && ref.mounted) {
      await ref.read(deviceModeProvider.notifier).choose(DeviceMode.serverOnly);
    }
    return outcome;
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
      SyncPhase.pausedSignIn => pausedSignInText,
      SyncPhase.pausedPayment => pausedPaymentText,
      SyncPhase.failed => copyCouldNotBeOpened,
      SyncPhase.elsewhere => copyHeldElsewhere,
      _ when sent.pending > 0 => changesWaitingText(sent.pending),
      _ => null,
    };
    if (reason != null) return TurnOffStopped(reason);
    if (sent.conflicts > 0) return TurnOffConflicts(sent.conflicts);
    return null;
  }

  /// Under the lock: the core asked again, since a write may have landed
  /// after the send, then the copy erased.
  Future<TurnOffState> _eraseIfAllSent() async {
    final now = await ref.read(replicaRepositoryProvider).state();
    final kept = switch (now) {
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
    if (kept != null) {
      // The copy stays: the hold ends, and sync goes on with it.
      ref.read(localCopyAccessProvider.notifier).reset();
      return kept;
    }
    return switch (await eraseLocalCopy(ref)) {
      Success() => const TurnOffDone(),
      Failure(:final message) => TurnOffFailed(message),
    };
  }
}
