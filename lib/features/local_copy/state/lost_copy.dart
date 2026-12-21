/// Discarding a copy this device can no longer open (A69): the core holds
/// it, and the device key that opens it is gone (Android restores the
/// preferences from a backup, never the keystore).
///
/// The core forgets the copy (`replica.forget()`, which needs no token),
/// and then the marker and the key go. `not-a-replica` counts as done;
/// any other refusal keeps the marker, so the copy is offered again. A
/// later start on this device finds the core empty.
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
  /// would be tried on the next start. Answers whether it was dropped;
  /// never a copy that opens.
  ///
  /// Under the lock the copy is opened again first, with the key the device
  /// holds now (A74): a key restored or written back since the copy was
  /// found lost opens it, and nothing is dropped.
  Future<bool> discard() async {
    if (!keyLost) return false;
    final markers = _ref.read(instanceConfigProvider.notifier);
    final keys = _ref.read(deviceKeyStoreProvider);
    final access = _ref.read(localCopyAccessProvider.notifier);
    return _ref.read(syncControllerProvider.notifier).exclusive(() async {
      // Whether the open under the lock left the copy other than lost (it
      // opened, say): that state is kept, not reset.
      var found = false;
      try {
        if (_ref.read(localCopyAccessProvider) is! CopyAccessKeyLost) {
          return false;
        }
        await access.open();
        if (!_ref.mounted) return false;
        switch (_ref.read(localCopyAccessProvider)) {
          // Still lost, or gone from the core: forgotten, as below.
          case CopyAccessKeyLost() || CopyAccessNotAReplica():
            break;
          default:
            found = true;
            return false;
        }
        // The core first: a marker dropped before it would leave a copy
        // that nothing on this device can name or erase.
        final forgotten = await _ref.read(replicaRepositoryProvider).forget();
        if (forgotten case Failure(:final code) when code != notAReplicaCode) {
          return false;
        }
        await keys.clear();
        await markers.leaveLocalCopy();
        return true;
      } on Object catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'local copy',
            context: ErrorDescription("while discarding this device's copy"),
          ),
        );
        return false;
      } finally {
        if (_ref.mounted && !found) access.reset();
      }
    });
  }
}
