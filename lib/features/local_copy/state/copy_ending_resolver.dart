/// At start-up, finishing or undoing a copy's ending that was interrupted
/// (A8a, A55, FR-SY-17).
///
/// The marker is marked with how the copy is being ended before the end
/// starts, so a start that finds an ending can tell how far it got:
///
/// - **The core holds no copy** (`CopyAccessNotAReplica`): the end ran.
///   - `keep`: the records wait for their local account, or, where it was
///     made, for its codes to be confirmed
///     ([KeepCopyController.needsAccount], A63).
///   - `kept`: the account was made and its codes confirmed: the hand-over
///     is finished, with no new codes ([KeepCopyController.codesKept]).
///   - `erase`: the erase is finished: the key cleared, the marker removed.
///   - `eraseAccount`: as `erase`, and the session ended (A68).
///   - `refresh`, or none: the copy is left (the marker, then the key), and
///     `startIfChosen` takes a fresh one.
/// - **The copy still opens**: the end never ran.
///   - `erase` is finished only with nothing unsent (no pending change and
///     no conflict), under `SyncController.exclusive`, and checked again once
///     the copy is drained: otherwise the ending is cleared and the copy
///     kept, since a write may have landed while the eraser drained.
///   - `eraseAccount` is finished whatever is unsent, with no `mayEnd`, and
///     the session ended: the account is gone (A68). A failed erase keeps
///     `ending: eraseAccount` for the next start.
///   - `keep`, `kept` or `refresh`: the ending is cleared and the copy kept.
///
/// A key missing or unreadable still asks the core (A69): a core with no
/// copy is the end done, as above. A core that holds the copy and refuses
/// the key, the throwaway or a stored one (A74), is [CopyAccessKeyLost]: the
/// copy is left for the user to discard, except an erased account's, which
/// is discarded at once (or erased, where its key is back before the
/// discard; or left for the next start, where the discard fails).
///
/// Routing lives here, in the feature, not in the core's access, which knows
/// nothing of features.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/device_key_store.dart';
import '../../billing/data/local_core_session.dart' show notAReplicaCode;
import '../data/replica_providers.dart';
import '../ui/local_copy_texts.dart';
import 'keep_copy_controller.dart';
import 'local_copy_eraser.dart';
import 'lost_copy.dart';
import 'sync_controller.dart';

final copyEndingResolverProvider = Provider<CopyEndingResolver>(
  CopyEndingResolver.new,
);

class CopyEndingResolver {
  CopyEndingResolver(this._ref);

  final Ref _ref;

  /// Run by the host once the copy was opened at start-up, before the first
  /// cycle; never from a cycle or from work under the sync lock.
  Future<void> resolve() async {
    final instance = _ref.read(instanceConfigProvider);
    final marker = instance.localCopy;
    if (!instance.holdsLocalCopy || marker == null) return;
    try {
      switch (_ref.read(localCopyAccessProvider)) {
        case CopyAccessNotAReplica():
          await _ended(marker);
        case CopyAccessOpen():
          await _stillOpens(marker);
        // A68, A69: the erased account's copy whose key is gone can't be
        // erased: it is discarded (the core forgets it), and the session
        // ended. One not discarded keeps `ending: eraseAccount`, so the
        // next start tries again.
        case CopyAccessKeyLost()
            when marker.ending == LocalCopyEnding.eraseAccount:
          switch (await _ref.read(lostCopyProvider).discard()) {
            case LostCopyDiscard.discarded:
              await _endErasedSession(marker, accountErasedText);
            // A74: the key came back before the discard, so the copy opens
            // and is erased as one that opens.
            case LostCopyDiscard.opened:
              await _stillOpens(marker);
            case LostCopyDiscard.failed:
              await _endErasedSession(marker, accountErasedCopyNotYet);
          }
        // A68: the account is gone, so its session ends even where the
        // copy can't be reached; the ending stays for the next start.
        case _ when marker.ending == LocalCopyEnding.eraseAccount:
          await _endErasedSession(marker, accountErasedCopyNotYet);
        // Not known (the core couldn't be asked): left for the next start.
        default:
          return;
      }
    } on Object catch (error, stack) {
      // Storage that failed: the marker is left for the next start.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local copy',
          context: ErrorDescription("while resolving this device's copy"),
        ),
      );
    }
  }

  /// The end ran: routed by how the copy was being ended.
  Future<void> _ended(LocalCopyMarker marker) async {
    final markers = _ref.read(instanceConfigProvider.notifier);
    final keys = _ref.read(deviceKeyStoreProvider);
    final access = _ref.read(localCopyAccessProvider.notifier);
    switch (marker.ending) {
      case LocalCopyEnding.keep:
        await _ref.read(keepCopyControllerProvider.notifier).needsAccount();
      case LocalCopyEnding.kept:
        await _ref.read(keepCopyControllerProvider.notifier).codesKept();
      case LocalCopyEnding.erase:
        await keys.clear();
        await markers.leaveLocalCopy();
        access.reset();
      case LocalCopyEnding.eraseAccount:
        await keys.clear();
        await markers.leaveLocalCopy();
        access.reset();
        await _endErasedSession(marker, accountErasedText);
      case LocalCopyEnding.refresh || null:
        // The marker first: a key left without it is cleared by the next
        // start (Review Focus 4), while a marker without its key never opens.
        await markers.leaveLocalCopy();
        await keys.clear();
        access.reset();
    }
  }

  /// The end never ran (A55).
  Future<void> _stillOpens(LocalCopyMarker marker) async {
    switch (marker.ending) {
      case null:
        return;
      case LocalCopyEnding.keep ||
          LocalCopyEnding.kept ||
          LocalCopyEnding.refresh:
        await _clearEnding(marker);
      // A68: the account is gone, so nothing unsent is kept for it.
      case LocalCopyEnding.eraseAccount:
        final erased = await _ref
            .read(syncControllerProvider.notifier)
            .exclusive(
              () => eraseLocalCopy(
                _ref,
                ending: LocalCopyEnding.eraseAccount,
                keepEndingOnFailure: true,
              ),
            );
        await _endErasedSession(
          marker,
          erased is Success ? accountErasedText : accountErasedCopyNotYet,
        );
      case LocalCopyEnding.erase:
        final replica = _ref.read(replicaRepositoryProvider);
        final now = await replica.state();
        switch (now) {
          case Success(:final value)
              when value.pending == 0 && value.conflicts == 0:
            break;
          case Success():
            await _clearEnding(marker);
            return;
          // Not known: the ending is left for the next start.
          case Failure():
            return;
        }
        var landed = false;
        await _ref
            .read(syncControllerProvider.notifier)
            .exclusive(
              () => eraseLocalCopy(
                _ref,
                mayEnd: () async {
                  switch (await replica.state()) {
                    case Success(:final value):
                      landed = value.pending != 0 || value.conflicts != 0;
                      return !landed;
                    // No copy left in the core: nothing to lose.
                    case Failure(:final code):
                      return code == notAReplicaCode;
                  }
                },
              ),
            );
        // A write landed while it drained: the copy is kept. Any other
        // failure leaves `ending: erase` for the next start.
        if (landed) await _clearEnding(marker);
    }
  }

  /// The erased account's session ends, unless another account's is the
  /// one signed in (A68).
  Future<void> _endErasedSession(LocalCopyMarker marker, String reason) async {
    if (!_ref.mounted) return;
    final session = _ref.read(sessionProvider);
    if (session is SignedIn && session.subjectReference != marker.subject) {
      return;
    }
    await _ref.read(sessionProvider.notifier).endSession(reason: reason);
  }

  Future<void> _clearEnding(LocalCopyMarker marker) => _ref
      .read(instanceConfigProvider.notifier)
      .useLocalCopy(
        LocalCopyMarker(address: marker.address, subject: marker.subject),
      );
}
