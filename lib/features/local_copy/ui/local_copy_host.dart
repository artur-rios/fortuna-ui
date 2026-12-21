/// Keeps a local copy open and syncing while the app runs (FR-SY-08).
///
/// Over every screen: it opens the copy when this device holds one, starts
/// the first cycle, and passes on what starts the others (a resume, a write
/// the core accepted). It also starts a copy on a device that chose to keep
/// one and holds none (UC-60 AF-05). Without a copy it touches nothing of the
/// copy's: not even the device key's storage.
///
/// At start-up, a copy whose ending was interrupted is resolved before the
/// first cycle ([CopyEndingResolver]); and keeping a copy as a local account
/// (UC-61) stands over every screen while it is under way.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/copy_transport.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../state/copy_ending_resolver.dart';
import '../state/start_copy_controller.dart';
import '../state/sync_controller.dart';
import 'keep_copy_screen.dart';
import 'local_copy_texts.dart';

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
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_resumed()));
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
    if (_holdsCopy) {
      await ref.read(localCopyAccessProvider.notifier).open();
      if (!mounted) return;
      // An ending interrupted is finished or undone first (A8a, A55): a
      // copy left here is taken fresh by startIfChosen below.
      await ref.read(copyEndingResolverProvider).resolve();
      if (_holdsCopy) await _sync.requestCycle();
    }
    if (!mounted) return;
    await ref.read(startCopyControllerProvider.notifier).startIfChosen();
  }

  Future<void> _openAndSync() async {
    if (!_holdsCopy) return;
    await ref.read(localCopyAccessProvider.notifier).open();
    if (!_holdsCopy) return;
    await _sync.requestCycle();
  }

  /// Back in the foreground, or this tab focused (A72): the marker is read
  /// again, since another tab may have taken or erased the copy, and where
  /// another tab held the copy, the open is tried again.
  ///
  /// What another tab wrote is acted on here (A74):
  /// - a copy of another account's data, now this device's: this tab's
  ///   session, of an account the device no longer keeps, ends here, as a
  ///   sign-in would be held ([signInHeldByCopy]); the token stored is the
  ///   other tab's, and stays;
  /// - the copy's account erased: the tab that holds the copy erases it, as
  ///   the next start would ([CopyEndingResolver]).
  Future<void> _resumed() async {
    final before = ref.read(instanceConfigProvider).localCopy;
    try {
      await ref.read(instanceConfigProvider.notifier).reloadLocalCopy();
    } on Object {
      // Unreadable: the marker as this tab knows it.
    }
    if (!mounted) return;
    final after = ref.read(instanceConfigProvider).localCopy;
    if (after != null && after.subject != before?.subject) {
      final session = ref.read(sessionProvider);
      if (session is SignedIn &&
          session.mode != AppMode.local &&
          session.subjectReference != after.subject) {
        await ref
            .read(sessionProvider.notifier)
            .endTabSession(reason: signInHeldByCopy);
        if (!mounted) return;
      }
    }
    if (ref.read(copyHeldElsewhereProvider)) {
      await ref.read(localCopyAccessProvider.notifier).retryElsewhere();
      if (!mounted) return;
    }
    if (after?.ending == LocalCopyEnding.eraseAccount &&
        before?.ending != LocalCopyEnding.eraseAccount &&
        _holdsCopy &&
        !ref.read(copyHeldElsewhereProvider)) {
      await ref.read(copyEndingResolverProvider).resolve();
      return;
    }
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
    return KeepCopyOverlay(child: widget.child);
  }
}
