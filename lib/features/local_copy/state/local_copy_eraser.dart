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

/// Ends the copy in the core and erases it, then its key and its marker.
///
/// It must run under `SyncController.exclusive` (A15), so that no cycle
/// runs between the end and the marker going; and never from code that a
/// cycle or exclusive work awaits. Whatever comes of it, it ends with
/// [LocalCopyAccess.reset], which ends the hold.
///
/// In order:
/// 1. The marker is marked `ending: erase` (A8a): a crash from here on
///    leaves a marker that the next start finishes as an erase.
/// 2. `replica.end(keep: false)`. `not-a-replica` counts as done. Any other
///    failure is answered, with the marker as it was: nothing is changed.
/// 3. The device key is cleared.
/// 4. The marker is removed (`leaveLocalCopy`).
/// 5. The access is reset.
Future<Result<void>> eraseLocalCopy(Ref ref) async {
  final markers = ref.read(instanceConfigProvider.notifier);
  final access = ref.read(localCopyAccessProvider.notifier);
  final replica = ref.read(replicaRepositoryProvider);
  final keys = ref.read(deviceKeyStoreProvider);
  final marker = ref.read(instanceConfigProvider).localCopy;
  try {
    if (marker != null) {
      await markers.markLocalCopyEnding(LocalCopyEnding.erase);
    }
    final ended = await replica.end(keep: false);
    if (ended
        case Failure(:final message, :final kind, :final code, :final details)
        when code != notAReplicaCode) {
      if (marker != null) await markers.useLocalCopy(marker);
      return Failure(
        message: message,
        kind: kind,
        code: code,
        details: details,
      );
    }
    await keys.clear();
    await markers.leaveLocalCopy();
    return const Success(null);
  } on Object catch (error, stack) {
    // Storage that failed: the marker says how far it got.
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'local copy',
        context: ErrorDescription("while erasing this device's copy"),
      ),
    );
    return const Failure(message: copyNotErased, kind: FailureKind.serverError);
  } finally {
    if (ref.mounted) access.reset();
  }
}
