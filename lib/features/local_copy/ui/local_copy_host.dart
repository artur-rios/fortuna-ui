/// Keeps a local copy open and syncing while the app runs (FR-SY-08).
///
/// Over every screen: it opens the copy when this device holds one, starts
/// the first cycle, and passes on what starts the others (a resume, a write
/// the core accepted). It also starts a copy on a device that chose to keep
/// one and holds none (UC-60 AF-05). Without a copy it touches nothing of the
/// copy's: not even the device key's storage.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/copy_transport.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../state/start_copy_controller.dart';
import '../state/sync_controller.dart';

class LocalCopyHost extends ConsumerStatefulWidget {
  const LocalCopyHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<LocalCopyHost> createState() => _LocalCopyHostState();
}

class _LocalCopyHostState extends ConsumerState<LocalCopyHost> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resumed);
    // Not while the tree builds: opening the copy changes providers.
    unawaited(Future<void>.microtask(_start));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  bool get _holdsCopy =>
      mounted && ref.read(instanceConfigProvider).holdsLocalCopy;

  SyncController get _sync => ref.read(syncControllerProvider.notifier);

  Future<void> _start() async {
    await _openAndSync();
    if (!mounted) return;
    await ref.read(startCopyControllerProvider.notifier).startIfChosen();
  }

  Future<void> _openAndSync() async {
    if (!_holdsCopy) return;
    await ref.read(localCopyAccessProvider.notifier).open();
    if (!_holdsCopy) return;
    await _sync.requestCycle();
  }

  void _resumed() {
    if (_holdsCopy) _sync.resumed();
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(localWriteSignalProvider, (_, _) {
        if (_holdsCopy) _sync.localWrite();
      })
      // A copy just taken (UC-55) is opened and synced.
      ..listen(instanceConfigProvider.select((i) => i.holdsLocalCopy), (
        held,
        holds,
      ) {
        if (holds && held != true) unawaited(_openAndSync());
      })
      // A sign-in on a device that chose to keep a copy (UC-60 AF-05).
      ..listen(sessionProvider, (previous, next) {
        if (next is SignedIn &&
            (previous is! SignedIn ||
                previous.subjectReference != next.subjectReference)) {
          unawaited(
            ref.read(startCopyControllerProvider.notifier).startIfChosen(),
          );
        }
      });
    return widget.child;
  }
}
