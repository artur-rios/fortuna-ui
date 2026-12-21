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
///   - `refresh`, or none: the copy is left (the marker, then the key), and
///     `startIfChosen` takes a fresh one.
/// - **The copy still opens**: the end never ran.
///   - `erase` is finished only with nothing unsent (no pending change and
///     no conflict), under `SyncController.exclusive`, and checked again once
///     the copy is drained: otherwise the ending is cleared and the copy
///     kept, since a write may have landed while the eraser drained.
///   - `keep`, `kept` or `refresh`: the ending is cleared and the copy kept.
///
/// A copy that fails to open because its key is gone, with `keep`, `kept` or
/// `erase` marked, is taken as ended: the key is cleared only after the end.
///
/// Routing lives here, in the feature, not in the core's access, which knows
/// nothing of features.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/result/result.dart';
import '../../../core/storage/device_key_store.dart';
import '../../billing/data/local_core_session.dart' show notAReplicaCode;
import '../data/replica_providers.dart';
import 'keep_copy_controller.dart';
import 'local_copy_eraser.dart';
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
        case CopyAccessFailed()
            when marker.ending == LocalCopyEnding.keep ||
                marker.ending == LocalCopyEnding.kept ||
                marker.ending == LocalCopyEnding.erase:
          final key = await _ref.read(deviceKeyStoreProvider).read();
          if (key == null || key.isEmpty) await _ended(marker);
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

  Future<void> _clearEnding(LocalCopyMarker marker) => _ref
      .read(instanceConfigProvider.notifier)
      .useLocalCopy(
        LocalCopyMarker(address: marker.address, subject: marker.subject),
      );
}
