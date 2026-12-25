/// Signing out of a device holding a copy (UC-60): the question the
/// sign-out asks, and [HeldSignInNotice], which asks it for another
/// account's sign-in held over the copy (AF-04).
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/session/session_controller.dart';
import '../state/copy_sign_out.dart';
import '../state/held_sign_in.dart';
import 'local_copy_texts.dart';

/// The sign-out controls' action. Without a copy it signs out as UC-12 does;
/// with one, the copy is erased first, asking about what hasn't reached the
/// server (UC-60). The session ends only once the copy is gone (BR-50).
Future<void> signOutOfDevice(BuildContext context, WidgetRef ref) async {
  // A72: another tab may have taken or erased the copy since this one read
  // the marker.
  try {
    await ref.read(instanceConfigProvider.notifier).reloadLocalCopy();
  } on Object {
    // Unreadable: the marker as this tab knows it.
  }
  if (!context.mounted) return;
  if (!ref.read(instanceConfigProvider).holdsLocalCopy) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final outcome = await ref.read(sessionProvider.notifier).signOut();
    // UC-12 AF-04: on failure the session is still held, and the user is
    // told. On success the guard sees the session end and redirects.
    if (outcome case SignOutFailed(:final message)) {
      messenger?.showSnackBar(SnackBar(content: Text(message)));
    }
    return;
  }

  final begun = ref.read(copySignOutControllerProvider.notifier).begin();
  if (context.mounted) {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _CopySignOutDialog(),
    );
  }
  await begun;
}

/// The sign-out's question, over the screen that asked; it closes itself
/// once the sign-out is done or left.
class _CopySignOutDialog extends ConsumerStatefulWidget {
  const _CopySignOutDialog();

  @override
  ConsumerState<_CopySignOutDialog> createState() => _CopySignOutDialogState();
}

class _CopySignOutDialogState extends ConsumerState<_CopySignOutDialog> {
  bool _closing = false;

  void _closeWhenIdle(CopySignOutState state) {
    if (state is! CopySignOutIdle || _closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Only this dialog: a sign-out that ended the session may already
      // have taken the screens under it away.
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(copySignOutControllerProvider);
    _closeWhenIdle(state);
    final controller = ref.read(copySignOutControllerProvider.notifier);
    // Another account's sign-in held: never *Send them* (FR-SE-36).
    final tokenHeld = ref.watch(heldSignInProvider) != null;
    // Back (Android, the browser) is *Cancel*: the dialog itself never pops
    // under the controller, which closes it once Idle. Nothing to cancel
    // while the sign-out works.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && state is! CopySignOutWorking) controller.cancel();
      },
      child: AlertDialog(
        key: const Key('localCopy.signOut'),
        content: SingleChildScrollView(
          child: _Question(
            state: state,
            heldSignIn: false,
            tokenHeld: tokenHeld,
          ),
        ),
        actions: _actions(
          state,
          controller,
          heldSignIn: false,
          tokenHeld: tokenHeld,
        ),
      ),
    );
  }
}

/// UC-60 AF-04: while another account's sign-in is held over this device's
/// copy, the copy's account is asked, over every screen, what happens to
/// its copy: *Save a copy and sign out* (or *Sign out*, with nothing
/// unsent), or *Cancel*, which forgets the held sign-in. Never *Send them*:
/// the person here is not the copy's account (FR-SE-36).
class HeldSignInNotice extends ConsumerStatefulWidget {
  const HeldSignInNotice({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<HeldSignInNotice> createState() => _HeldSignInNoticeState();
}

class _HeldSignInNoticeState extends ConsumerState<HeldSignInNotice> {
  final _scope = FocusScopeNode(debugLabel: 'held sign-in notice');

  /// Whether the notice was shown at the last build.
  bool _shown = false;

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // A sign-in held before this was built is asked about too; not while
    // the tree builds, since asking changes providers.
    if (ref.read(heldSignInProvider) != null) {
      unawaited(Future<void>.microtask(_ask));
    }
  }

  Future<void> _ask() async {
    if (!mounted || !ref.read(instanceConfigProvider).holdsLocalCopy) return;
    await ref.read(copySignOutControllerProvider.notifier).begin();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(heldSignInProvider, (previous, next) {
      if (previous == null && next != null) unawaited(_ask());
    });
    final held = ref.watch(heldSignInProvider);
    final holdsCopy = ref.watch(
      instanceConfigProvider.select((i) => i.holdsLocalCopy),
    );
    final state = ref.watch(copySignOutControllerProvider);
    // Once the copy is gone the notice stays while the sign-out has more to
    // say: a session that could not be ended keeps the sign-in held.
    if (held == null || (!holdsCopy && state is CopySignOutIdle)) {
      _shown = false;
      return widget.child;
    }
    if (!_shown) {
      _shown = true;
      // Focus moves into the notice, as a dialog route moves it into its
      // own scope when pushed.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _shown) _scope.requestFocus();
      });
    }

    final controller = ref.read(copySignOutControllerProvider.notifier);
    // Drawn as the theme's dialogs are: their surface, shape and lift.
    final dialogs = DialogTheme.of(context);
    // As a dialog route does: the screens behind are blocked from
    // semantics, and focus is kept within the notice.
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: BlockSemantics(
            child: FocusScope(
              key: const Key('localCopy.heldSignIn.focus'),
              node: _scope,
              child: Stack(
                children: [
                  ModalBarrier(
                    dismissible: false,
                    color: Theme.of(context).colorScheme.scrim
                        .withValues(alpha: 0.54),
                  ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(BifrostSpace.s24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: BifrostSizes.dialogMax,
                        ),
                        child: Material(
                          key: const Key('localCopy.heldSignIn'),
                          color: dialogs.backgroundColor,
                          // The theme's lift; Material needs a number,
                          // and with no dialog theme there is none.
                          elevation: dialogs.elevation ?? 0,
                          shape: dialogs.shape,
                          clipBehavior: Clip.antiAlias,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(
                              BifrostSpace.s24,
                              BifrostSpace.s24,
                              BifrostSpace.s24,
                              BifrostSpace.s16,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Flexible(
                                  child: SingleChildScrollView(
                                    child: _Question(
                                      state: state,
                                      heldSignIn: true,
                                      tokenHeld: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: BifrostSpace.s16),
                                Wrap(
                                  alignment: WrapAlignment.end,
                                  spacing: BifrostSpace.s8,
                                  runSpacing: BifrostSpace.s8,
                                  children: _actions(
                                    state,
                                    controller,
                                    heldSignIn: true,
                                    tokenHeld: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// What the sign-out says in [state]: the question, its reason, or why the
/// session was kept.
class _Question extends StatelessWidget {
  const _Question({
    required this.state,
    required this.heldSignIn,
    required this.tokenHeld,
  });

  final CopySignOutState state;
  final bool heldSignIn;

  /// Another account's sign-in is held: *Send them* is not offered.
  final bool tokenHeld;

  @override
  Widget build(BuildContext context) {
    final current = state;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (heldSignIn) ...[
          const Text(signInHeldByCopy),
          const SizedBox(height: BifrostSpace.s12),
        ],
        ...switch (current) {
          CopySignOutAsk(
            :final unsent,
            :final canSend,
            :final forAnotherSubject,
            :final reason,
          ) =>
            [
              if (reason != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    reason,
                    key: const Key('localCopy.signOut.reason'),
                  ),
                ),
                const SizedBox(height: BifrostSpace.s12),
              ],
              if (unsent > 0)
                Text(
                  unsentQuestion(unsent),
                  key: const Key('localCopy.signOut.question'),
                ),
              if (!forAnotherSubject &&
                  !tokenHeld &&
                  !canSend &&
                  reason != sendingNeedsConnection) ...[
                const SizedBox(height: BifrostSpace.s12),
                const Text(
                  sendingNeedsConnection,
                  key: Key('localCopy.signOut.sendNeedsConnection'),
                ),
              ],
            ],
          CopySignOutConfirmSave(:final fileName) => [
            Text(confirmSaveText(fileName)),
          ],
          CopySignOutFailed(:final reason) => [
            const Text(notSignedOutText),
            const SizedBox(height: BifrostSpace.s8),
            Semantics(
              liveRegion: true,
              child: Text(reason, key: const Key('localCopy.signOut.failure')),
            ),
          ],
          CopySignOutKeyLost() => const [
            Text(copyKeyLostText, key: Key('localCopy.signOut.keyLost')),
            SizedBox(height: BifrostSpace.s12),
            Text(discardLostCopyWarning),
          ],
          CopySignOutWorking() || CopySignOutIdle() => [
            const Row(
              children: [
                SizedBox.square(
                  dimension: BifrostSpace.s24,
                  child: CircularProgressIndicator(),
                ),
                SizedBox(width: BifrostSpace.s16),
                Expanded(
                  child: Text(
                    signingOutText,
                    key: Key('localCopy.signOut.working'),
                  ),
                ),
              ],
            ),
          ],
        },
      ],
    );
  }
}

/// The choices in [state]. A failure is closed in the dialog; over a held
/// sign-in it is *Cancel*, which forgets the sign-in (AF-04).
List<Widget> _actions(
  CopySignOutState state,
  CopySignOutController controller, {
  required bool heldSignIn,
  required bool tokenHeld,
}) => switch (state) {
  CopySignOutAsk(:final unsent, :final canSend, :final forAnotherSubject) => [
    TextButton(
      key: const Key('localCopy.signOut.cancel'),
      onPressed: controller.cancel,
      child: const Text(cancelLabel),
    ),
    if (!forAnotherSubject && !tokenHeld)
      OutlinedButton(
        key: const Key('localCopy.signOut.send'),
        onPressed: canSend ? () => unawaited(controller.sendThem()) : null,
        child: const Text(sendThemLabel),
      ),
    if (unsent == 0)
      OutlinedButton(
        key: const Key('localCopy.signOut.signOut'),
        onPressed: () => unawaited(controller.signOut()),
        child: const Text(signOutLabel),
      ),
    FilledButton(
      key: const Key('localCopy.signOut.save'),
      onPressed: () => unawaited(controller.saveAndSignOut()),
      child: const Text(saveCopyAndSignOutLabel),
    ),
  ],
  CopySignOutConfirmSave(:final fileName) => [
    TextButton(
      key: const Key('localCopy.signOut.notSaved'),
      onPressed: controller.declineSaved,
      child: const Text(notSavedLabel),
    ),
    FilledButton(
      key: const Key('localCopy.signOut.saved'),
      onPressed: controller.confirmSaved,
      child: Text(savedConfirmLabel(fileName)),
    ),
  ],
  CopySignOutFailed() =>
    heldSignIn
        ? [
            TextButton(
              key: const Key('localCopy.signOut.cancel'),
              onPressed: controller.cancel,
              child: const Text(cancelLabel),
            ),
          ]
        : [
            TextButton(
              key: const Key('localCopy.signOut.close'),
              onPressed: controller.cancel,
              child: const Text(closeLabel),
            ),
          ],
  CopySignOutKeyLost() => [
    TextButton(
      key: const Key('localCopy.signOut.cancel'),
      onPressed: controller.cancel,
      child: const Text(cancelLabel),
    ),
    FilledButton(
      key: const Key('localCopy.signOut.discardLost'),
      onPressed: () => unawaited(controller.discardLostAndSignOut()),
      child: const Text(discardLostCopyLabel),
    ),
  ],
  CopySignOutWorking() || CopySignOutIdle() => const [],
};
