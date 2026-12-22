/// Discarding a copy this device can no longer open (A69): the core holds
/// it, and the device key that opens it is gone (Android restores the
/// preferences from a backup, never the keystore).
///
/// The core forgets the copy (`replica.forget()`, which needs no token),
/// and then the marker and the key go. `not-a-replica` counts as done;
/// any other refusal keeps the marker, so the copy is offered again. A
/// copy already gone from the core (its reopen answers `not-a-replica`) is
/// not forgotten again: `forget` would clear what else the core holds,
/// which is not this copy. Only the marker and the key go.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/result/result.dart';
import '../../../core/storage/device_key_store.dart';
import '../../billing/data/local_core_session.dart' show notAReplicaCode;
import '../data/replica_providers.dart';
import 'sync_controller.dart';

final lostCopyProvider = Provider<LostCopy>(LostCopy.new);

/// What [LostCopy.discard] came to.
enum LostCopyDiscard {
  /// The copy is gone: the core forgot it (or held none), and the marker and
  /// the key went.
  discarded,

  /// The copy opens with the key this device holds now (A74): nothing was
  /// dropped, and the copy is used as one that opens.
  opened,

  /// Nothing was dropped and the copy is still one whose key is lost: the
  /// core refused to forget it, its open failed, or storage did. The
  /// discard is offered again.
  failed,

  /// Another tab of this browser holds the copy (A61): nothing was touched,
  /// and only that tab can discard it.
  elsewhere,
}

class LostCopy {
  LostCopy(this._ref);

  final Ref _ref;

  /// Whether this device's copy can't be opened because its key is gone.
  bool get keyLost =>
      _ref.read(instanceConfigProvider).holdsLocalCopy &&
      _ref.read(localCopyAccessProvider) is CopyAccessKeyLost;

  /// Drops the marker and the key of a copy whose key is lost, under
  /// sync's lock (A15), the key first: a marker left without its key is
  /// lost again and offered again, while a key left without its marker
  /// would be tried on the next start. Never a copy that opens.
  ///
  /// Under the lock the copy is opened again first, with the key the device
  /// holds now (A74): a key restored or written back since the copy was
  /// found lost opens it ([LostCopyDiscard.opened]), and nothing is dropped.
  /// A discard that fails leaves the copy as one whose key is lost, so the
  /// discard is offered again; one already done (by another discard, say)
  /// counts as done. A copy another tab holds is not touched
  /// ([LostCopyDiscard.elsewhere]), nor one being taken fresh (that discard
  /// fails).
  ///
  /// Run with [SyncController.serially], which holds nothing afterwards: the
  /// copy is either gone (and reset here), open, or lost again.
  Future<LostCopyDiscard> discard() async {
    final markers = _ref.read(instanceConfigProvider.notifier);
    final keys = _ref.read(deviceKeyStoreProvider);
    final access = _ref.read(localCopyAccessProvider.notifier);
    return _ref.read(syncControllerProvider.notifier).serially(() async {
      var outcome = LostCopyDiscard.failed;
      // Whether this discard opened the copy again, so a failure leaves it
      // lost: a copy it never opened is left as it was.
      var reopened = false;
      try {
        if (!_ref.read(instanceConfigProvider).holdsLocalCopy) {
          return outcome = LostCopyDiscard.discarded;
        }
        switch (_ref.read(localCopyAccessProvider)) {
          case CopyAccessOpen():
            return outcome = LostCopyDiscard.opened;
          // Another tab holds the copy (A61), or it is being taken fresh:
          // not this discard's to touch.
          case CopyAccessElsewhere():
            return outcome = LostCopyDiscard.elsewhere;
          case CopyAccessRefreshing():
            return outcome;
          default:
            reopened = true;
            await access.open();
            if (!_ref.mounted) return outcome;
        }
        // Whether the core still holds the copy, to be forgotten.
        var held = true;
        switch (_ref.read(localCopyAccessProvider)) {
          // Still lost: forgotten, as below.
          case CopyAccessKeyLost():
            break;
          // Gone from the core already: nothing of it is left to forget.
          case CopyAccessNotAReplica():
            held = false;
          case CopyAccessOpen():
            return outcome = LostCopyDiscard.opened;
          // Another tab took the copy since (A61): not this discard's.
          case CopyAccessElsewhere():
            return outcome = LostCopyDiscard.elsewhere;
          // Not known (the open failed): nothing is dropped.
          default:
            return outcome;
        }
        // The core first: a marker dropped before it would leave a copy
        // that nothing on this device can name or erase.
        if (held) {
          final forgotten = await _ref.read(replicaRepositoryProvider).forget();
          if (forgotten case Failure(:final code)
              when code != notAReplicaCode) {
            return outcome;
          }
        }
        await keys.clear();
        await markers.leaveLocalCopy();
        return outcome = LostCopyDiscard.discarded;
      } on Object catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'local copy',
            context: ErrorDescription("while discarding this device's copy"),
          ),
        );
        return outcome = LostCopyDiscard.failed;
      } finally {
        if (_ref.mounted) {
          switch (outcome) {
            // The copy that opens is kept open, and another tab's is left as
            // it is.
            case LostCopyDiscard.opened || LostCopyDiscard.elsewhere:
              break;
            case LostCopyDiscard.discarded:
              access.reset();
            // A failure leaves the copy it opened lost, the discard offered
            // again, unless another tab holds it now or its marker is gone.
            case LostCopyDiscard.failed:
              if (!reopened ||
                  _ref.read(localCopyAccessProvider) is CopyAccessElsewhere) {
                break;
              }
              if (_ref.read(instanceConfigProvider).holdsLocalCopy) {
                access.markKeyLost();
              } else {
                access.reset();
              }
          }
        }
      }
    });
  }
}
