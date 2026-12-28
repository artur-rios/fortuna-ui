/// The status line (FR-SY-11): sync's state over the owner's screens while
/// this device keeps a copy, or while another tab keeps it (FR-SY-15).
///
/// It says what the last cycle came to, in the fixed copy, with the number
/// of conflicts beside it. *Sign in* is offered when the server asked for a
/// sign-in (FR-SY-07), and the conflicts lead to their list (UC-59). A copy
/// of an account that was erased offers to keep it as local data (UC-61) or
/// to sign out (UC-60), which asks about the copy (FR-SY-18).
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/band_inset.dart';
import '../domain/sync_status.dart';
import '../state/keep_copy_controller.dart';
import '../state/sync_controller.dart';
import 'copy_sign_out_dialog.dart';
import 'local_copy_texts.dart';

/// Sync's text for [status], or `null` while nothing has been said yet.
///
/// A running cycle (`syncing`) has no text of its own: it keeps [previous],
/// the text shown before it. [elsewhere] is another tab keeping the copy.
String? syncStatusText(
  SyncStatus status, {
  bool elsewhere = false,
  String? previous,
}) {
  if (elsewhere) return copyHeldElsewhere;
  return switch (status.phase) {
    SyncPhase.idle => null,
    SyncPhase.syncing => previous,
    SyncPhase.synced => syncedText,
    SyncPhase.waiting => changesWaitingText(status.pending),
    SyncPhase.offline => offlineText,
    SyncPhase.pausedSignIn => pausedSignInText,
    SyncPhase.pausedPayment => pausedPaymentText,
    SyncPhase.freshCopyNeeded => resolveConflictsToCatchUp,
    SyncPhase.refreshing => takingFreshCopy,
    SyncPhase.elsewhere => copyHeldElsewhere,
    SyncPhase.failed => copyCouldNotBeOpened,
    SyncPhase.keyLost => copyKeyLostText,
    SyncPhase.serverProblem => syncStoppedText(status.message),
    SyncPhase.accountErased => copyAccountErasedText,
  };
}

/// Whether sync's state is the signed-in user's to see: an account owner,
/// on a device keeping a copy, or in a tab beside the one keeping it.
bool watchesSyncStatus(WidgetRef ref) {
  final session = ref.watch(sessionProvider);
  if (session is! SignedIn || session.role != Role.accountOwner) return false;
  return ref.watch(instanceConfigProvider).holdsLocalCopy ||
      ref.watch(copyHeldElsewhereProvider);
}

/// Shows the status line above [child] (the signed-in screens).
class SyncStatusLine extends ConsumerStatefulWidget {
  const SyncStatusLine({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SyncStatusLine> createState() => _SyncStatusLineState();
}

class _SyncStatusLineState extends ConsumerState<SyncStatusLine> {
  /// The text shown last, kept while a cycle runs.
  String? _shown;

  @override
  Widget build(BuildContext context) {
    // Sync is not even built without a copy: nothing of the copy's is
    // touched on a device that keeps none.
    final watched = watchesSyncStatus(ref);
    final status = watched ? ref.watch(syncControllerProvider) : null;
    final elsewhere = watched && ref.watch(copyHeldElsewhereProvider);
    final said = status == null
        ? null
        : syncStatusText(status, elsewhere: elsewhere, previous: _shown);
    _shown = said;
    // A71: what a fresh copy that failed came to, copy or not, until it is
    // dismissed or a copy opens.
    final session = ref.watch(sessionProvider);
    final failure = session is SignedIn && session.role == Role.accountOwner
        ? ref.watch(freshCopyFailureProvider)
        : null;
    final text = failure ?? said;
    final conflicts = status?.conflicts ?? 0;
    final shows = text != null || conflicts > 0;

    return Column(
      children: [
        if (shows)
          _Line(
            // The glyph says which kind of news, in the text colour: the
            // band's tone stays neutral.
            icon: failure != null
                ? Icons.error_outline
                : elsewhere
                ? Icons.tab_outlined
                : _glyphOf(status?.phase),
            text: text,
            conflicts: conflicts,
            signIn: !elsewhere && status?.phase == SyncPhase.pausedSignIn,
            accountErased:
                !elsewhere && status?.phase == SyncPhase.accountErased,
            onDismiss: failure == null
                ? null
                : ref.read(freshCopyFailureProvider.notifier).dismiss,
          ),
        Expanded(
          // Keyed so the screens keep their state as the line comes and goes.
          key: const ValueKey('localCopy.statusLine.child'),
          child: MediaQuery.removePadding(
            context: context,
            // The line takes the top inset.
            removeTop: shows,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

IconData _glyphOf(SyncPhase? phase) => switch (phase) {
  SyncPhase.synced => Icons.cloud_done_outlined,
  SyncPhase.offline => Icons.cloud_off_outlined,
  SyncPhase.pausedSignIn => Icons.login,
  SyncPhase.pausedPayment => Icons.pause_circle_outline,
  SyncPhase.freshCopyNeeded => Icons.sync_problem,
  SyncPhase.elsewhere => Icons.tab_outlined,
  SyncPhase.failed ||
  SyncPhase.keyLost ||
  SyncPhase.serverProblem ||
  SyncPhase.accountErased => Icons.error_outline,
  SyncPhase.idle ||
  SyncPhase.syncing ||
  SyncPhase.waiting ||
  SyncPhase.refreshing ||
  null => Icons.sync,
};

class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.text,
    required this.conflicts,
    required this.signIn,
    required this.accountErased,
    this.onDismiss,
  });

  final IconData icon;
  final String? text;
  final int conflicts;
  final bool signIn;

  /// FR-SY-18: the copy's account was erased; keeping the copy and signing
  /// out are offered.
  final bool accountErased;

  /// Leaves a fresh copy's failure, when one is shown.
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);
    final text = this.text;
    // A band of the neutral tone, from the shell's edge: the copy's state
    // is news, not a warning.
    return Material(
      key: const Key('localCopy.statusLine'),
      color: colors.container,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            bandInset(context),
            BifrostSpace.s4,
            BifrostSpace.s8,
            BifrostSpace.s4,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _row(context, colors, text),
              if (accountErased) const _AccountErasedActions(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, BifrostColors colors, String? text) => Row(
    children: [
      if (text != null) ...[
        Icon(icon, size: BifrostSpace.s20, color: colors.text),
        const SizedBox(width: BifrostSpace.s12),
      ],
      Expanded(
        child: Semantics(
          container: true,
          liveRegion: true,
          child: text == null
              ? const SizedBox.shrink()
              : Text(
                  text,
                  key: const Key('localCopy.statusText'),
                  style: TextStyle(color: colors.text),
                ),
        ),
      ),
      if (conflicts > 0)
        TextButton(
          key: const Key('localCopy.conflicts'),
          onPressed: () => context.push<void>(Routes.settingsDeviceConflicts),
          child: Text(conflictsText(conflicts)),
        ),
      if (signIn)
        TextButton(
          key: const Key('localCopy.signIn'),
          onPressed: () => context.go(Routes.signIn),
          child: const Text(signInLabel),
        ),
      if (onDismiss case final dismiss?)
        TextButton(
          key: const Key('localCopy.freshCopyFailure.dismiss'),
          onPressed: dismiss,
          child: const Text(okLabel),
        ),
    ],
  );
}

/// FR-SY-18: the ways on from a copy of an erased account, below the text
/// so they wrap on a narrow screen: keep the copy as local data (UC-61), or
/// sign out, which asks about the copy as every sign-out does (UC-60).
class _AccountErasedActions extends ConsumerWidget {
  const _AccountErasedActions();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Align(
    alignment: Alignment.centerRight,
    child: Wrap(
      spacing: BifrostSpace.s8,
      children: [
        TextButton(
          key: const Key('localCopy.accountErased.keep'),
          onPressed: () =>
              unawaited(ref.read(keepCopyControllerProvider.notifier).begin()),
          child: const Text(keepThisDevicesCopyLabel),
        ),
        TextButton(
          key: const Key('localCopy.accountErased.signOut'),
          onPressed: () => unawaited(signOutOfDevice(context, ref)),
          child: const Text(signOutLabel),
        ),
      ],
    ),
  );
}
