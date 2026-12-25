/// Settings → This device (UC-55, UC-56, FR-SY-01 to FR-SY-03): *Server
/// only* or *Keep a copy on this device*, a start's progress and questions,
/// a return to server only and what it came to, and the copy's sync status.
///
/// The choice is offered only where FR-SY-01 admits it; elsewhere, with no
/// copy held, the screen says why and offers nothing. Leaving the screen
/// while a start waits on the user (the password, a web save) declines the
/// question, so the core's session is not held open behind it.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../auth/ui/sign_in_screen.dart' show useThisDeviceOnlyLabel;
import '../../billing/data/billing_repository.dart';
import '../../billing/data/data_import_repository.dart';
import '../state/device_mode.dart';
import '../state/eligibility.dart';
import '../state/lost_copy.dart';
import '../state/start_copy_controller.dart';
import '../state/sync_controller.dart';
import '../state/turn_off_controller.dart';
import 'local_copy_texts.dart';
import 'sync_status_line.dart';

class DeviceScreen extends ConsumerStatefulWidget {
  const DeviceScreen({super.key});

  @override
  ConsumerState<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends ConsumerState<DeviceScreen> {
  final _name = TextEditingController();
  final _password = TextEditingController();
  late final StartCopyController _start = ref.read(
    startCopyControllerProvider.notifier,
  );

  /// The status text shown last, kept while a cycle runs.
  String? _status;

  /// A74: why the last discard of a copy whose key is lost didn't happen,
  /// said beside the button offering it again: it failed, or another tab
  /// holds the copy (A61).
  String? _discardFailure;

  @override
  void initState() {
    super.initState();
    // Read here, so that leaving can still reach it in dispose.
    _start;
  }

  @override
  void dispose() {
    // Leaving while the start waits on the user is declining: the core's
    // session closes and the password is forgotten. After the frame:
    // providers are not changed while the tree is torn down.
    final start = _start;
    scheduleMicrotask(start.leaveIfWaiting);
    _password.clear();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() => unawaited(
    _start.submitPassword(name: _name.text, password: _password.text),
  );

  @override
  Widget build(BuildContext context) {
    ref.listen(startCopyControllerProvider, (_, next) {
      // The password is not kept on screen once the start has it.
      if (next is! StartNeedsPassword) _password.clear();
    });

    final start = ref.watch(startCopyControllerProvider);
    final turnOff = ref.watch(turnOffControllerProvider);
    final holds = ref.watch(instanceConfigProvider).holdsLocalCopy;
    // A69: the core holds the copy and its key is gone.
    final keyLost =
        holds && ref.watch(localCopyAccessProvider) is CopyAccessKeyLost;
    final elsewhere = ref.watch(copyHeldElsewhereProvider);
    final eligibility = ref.watch(localCopyEligibilityProvider);
    final starting =
        start is StartWorking ||
        start is StartNeedsPassword ||
        start is StartConfirmSave;
    final offered = holds || starting || eligibility.value == true;
    // A choice to keep a copy that no copy carries out yet: the next sign-in
    // takes one (UC-60 AF-05), though the choice shows *Server only* or is
    // not offered here. Not while a copy is being erased: the choice changes
    // with it.
    final copyAtNextSignIn =
        !holds &&
        !starting &&
        turnOff is! TurnOffSending &&
        ref.watch(deviceModeProvider).value == DeviceMode.keepCopy;

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(title: const Text(thisDeviceTitle)),
      ),
      // On the page's keyline, at most a form's width, as the forms are.
      body: LayoutBuilder(
        builder: (context, constraints) => ListView(
          padding: EdgeInsetsDirectional.fromSTEB(
            context.bifrostPageInset,
            BifrostSpace.s16,
            math.max(
              context.bifrostPageInset,
              constraints.maxWidth -
                  context.bifrostPageInset -
                  BifrostSizes.formMax,
            ),
            BifrostSpace.s16,
          ),
          children: [
            if (offered)
              _ModeChoice(
                selected: holds || starting
                    ? DeviceMode.keepCopy
                    : DeviceMode.serverOnly,
                enabled: !starting && turnOff is! TurnOffSending,
                onChosen: (mode) => _choose(mode, holds: holds, start: start),
              )
            else if (eligibility.isLoading)
              const Center(
                child: CircularProgressIndicator(key: Key('localCopy.loading')),
              )
            else if (eligibility.hasError)
              // Not known is not a refusal: the offer or the subscription could
              // not be read, so it is read again on request.
              _Unchecked(
                onRetry: () {
                  ref
                    ..invalidate(offerProvider)
                    ..invalidate(localCopyEligibilityProvider);
                },
              )
            else
              Text(_whyNotOffered(ref), key: const Key('localCopy.notOffered')),
            if (copyAtNextSignIn) _CopyAtNextSignIn(onStay: _stayServerOnly),
            if (start is! StartIdle) ...[
              const SizedBox(height: BifrostSpace.s24),
              _startSection(start),
            ],
            if (turnOff is! TurnOffIdle) ...[
              const SizedBox(height: BifrostSpace.s24),
              _turnOffSection(turnOff),
            ],
            if (holds || elsewhere) ...[
              const Divider(height: BifrostSpace.s32),
              _statusSection(elsewhere: elsewhere),
              // Offered here unless turning off offers it already.
              if (keyLost && turnOff is! TurnOffKeyLost) ...[
                if (_discardFailure case final failure?) ...[
                  const SizedBox(height: BifrostSpace.s16),
                  // The error's icon beside the words, in the text colour.
                  Semantics(
                    liveRegion: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: BifrostSpace.s20,
                          color: BifrostColors.of(context).error,
                        ),
                        const SizedBox(width: BifrostSpace.s8),
                        Expanded(
                          child: Text(
                            failure,
                            key: const Key('localCopy.discardLost.failed'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: BifrostSpace.s16),
                _DiscardLost(onDiscard: _discardLost),
              ],
            ],
          ],
        ),
      ),
    );
  }

  /// A69: the copy whose key is lost is discarded. A discard that failed is
  /// said, not left silent, with the discard offered again; one another tab
  /// stopped says so (A61). A key back meanwhile opens the copy (A74), and
  /// nothing is said.
  Future<void> _discardLost() async {
    if (_discardFailure != null) setState(() => _discardFailure = null);
    final outcome = await ref.read(lostCopyProvider).discard();
    if (!mounted) return;
    final failure = switch (outcome) {
      LostCopyDiscard.failed => copyNotDiscarded,
      LostCopyDiscard.elsewhere => copyHeldElsewhere,
      LostCopyDiscard.discarded || LostCopyDiscard.opened => null,
    };
    if (failure != _discardFailure) setState(() => _discardFailure = failure);
  }

  void _choose(
    DeviceMode mode, {
    required bool holds,
    required StartCopyState start,
  }) {
    switch (mode) {
      case DeviceMode.keepCopy when !holds:
        unawaited(_start.start());
      case DeviceMode.keepCopy:
        break;
      // UC-56: the copy is sent, then erased. A start's outcome still shown
      // would speak of the copy being ended.
      case DeviceMode.serverOnly when holds:
        if (start is StartDone ||
            start is StartNothingChanged ||
            start is StartBlockedByUnownedData ||
            start is StartKeepsKeptData ||
            start is StartFailed) {
          _start.cancel();
        }
        unawaited(ref.read(turnOffControllerProvider.notifier).turnOff());
      case DeviceMode.serverOnly:
        _stayServerOnly();
    }
  }

  /// No copy is held: only the stored choice is left to clear, so the next
  /// sign-in takes none.
  void _stayServerOnly() => unawaited(
    ref.read(deviceModeProvider.notifier).choose(DeviceMode.serverOnly),
  );

  Widget _turnOffSection(TurnOffState turnOff) {
    final controller = ref.read(turnOffControllerProvider.notifier);
    Widget said(String text) => _Outcome(
      text: Text(text, key: const Key('localCopy.turnOff.reason')),
      onDismiss: controller.dismiss,
      dismissKey: const Key('localCopy.turnOff.dismiss'),
    );
    return switch (turnOff) {
      TurnOffIdle() => const SizedBox.shrink(),
      // A69: the status says why; discarding is what turning off can do.
      TurnOffKeyLost() => _DiscardLost(onDiscard: controller.discardLostCopy),
      TurnOffSending() => const Center(
        child: CircularProgressIndicator(key: Key('localCopy.turningOff')),
      ),
      TurnOffNeedsConnection() => said(sendingNeedsConnection),
      TurnOffStopped(:final reason) ||
      TurnOffFailed(:final reason) => said(reason),
      TurnOffDone() => said(turnedOffText),
      TurnOffConflicts(:final count) => _TurnOffConflicts(
        count: count,
        onSee: () => context.push<void>(Routes.settingsDeviceConflicts),
        onKeep: controller.dismiss,
      ),
    };
  }

  Widget _startSection(StartCopyState start) => switch (start) {
    StartIdle() => const SizedBox.shrink(),
    StartWorking(:final step, :final storagePersistent) => _Progress(
      step: step,
      storagePersistent: storagePersistent,
    ),
    StartNeedsPassword() => _PasswordForm(
      state: start,
      name: _name,
      password: _password,
      onSubmit: _submit,
      onCancel: _start.cancel,
    ),
    StartConfirmSave(:final fileName) => _ConfirmSave(
      fileName: fileName,
      onSaved: _start.confirmSaved,
      onNotSaved: _start.declineSaved,
    ),
    StartDone() => _Outcome(
      text: const Text(copyKeptText, key: Key('localCopy.done')),
      onDismiss: _start.cancel,
    ),
    StartNothingChanged(:final reason) => _Outcome(
      text: Text(reason, key: const Key('localCopy.nothingChanged')),
      onDismiss: _start.cancel,
    ),
    StartBlockedByUnownedData(:final discardFailed) => _UnownedData(
      discardFailed: discardFailed,
      onDiscard: _start.discardUnownedData,
      onDismiss: _start.cancel,
    ),
    StartKeepsKeptData(:final error) => _KeptData(
      error: error,
      offered: ref.watch(instanceConfigProvider).offlineAvailable,
      onUseThisDevice: _useThisDeviceOnly,
      onDismiss: _start.cancel,
    ),
    StartFailed(:final failure) => _Outcome(
      text: Text(failure.message, key: const Key('localCopy.failed')),
      // A start whose end is known left the device as it was (AF-02); one
      // whose end is not known says so in its own words.
      more: failure.code == importOutcomeUnknownCode
          ? null
          : startFailedStaysServerOnly,
      onDismiss: _start.cancel,
    ),
  };

  /// The kept data opened in local mode: signed out, and on to the local
  /// sign-in, where the local account created next adopts it.
  Future<void> _useThisDeviceOnly() async {
    final entered = await _start.useThisDeviceOnly();
    if (entered && mounted) context.go(Routes.localSignIn);
  }

  Widget _statusSection({required bool elsewhere}) {
    final status = ref.watch(syncControllerProvider);
    final text = syncStatusText(
      status,
      elsewhere: elsewhere,
      previous: _status,
    );
    _status = text;
    final conflicts = status.conflicts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (text != null)
          Semantics(
            liveRegion: true,
            child: Text(text, key: const Key('localCopy.status')),
          ),
        if (conflicts > 0) ...[
          const SizedBox(height: BifrostSpace.s8),
          Text(conflictsText(conflicts)),
          const SizedBox(height: BifrostSpace.s8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              key: const Key('localCopy.seeConflicts'),
              onPressed: () =>
                  context.push<void>(Routes.settingsDeviceConflicts),
              child: const Text(seeConflictsLabel),
            ),
          ),
        ],
      ],
    );
  }
}

/// A start stopped by the data an earlier copy kept: said, with the way to
/// open it in local mode where this device can run it.
class _KeptData extends StatelessWidget {
  const _KeptData({
    required this.error,
    required this.offered,
    required this.onUseThisDevice,
    required this.onDismiss,
  });

  final String? error;
  final bool offered;
  final Future<void> Function() onUseThisDevice;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Outcome(
          text: const Text(deviceKeepsKeptData, key: Key('localCopy.keptData')),
          onDismiss: onDismiss,
        ),
        if (error != null) ...[
          const SizedBox(height: BifrostSpace.s8),
          // The error's icon beside the words, in the text colour.
          Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: BifrostSpace.s20,
                  color: BifrostColors.of(context).error,
                ),
                const SizedBox(width: BifrostSpace.s8),
                Expanded(
                  child: Text(
                    error,
                    key: const Key('localCopy.keptData.failed'),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (offered) ...[
          const SizedBox(height: BifrostSpace.s8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              key: const Key('localCopy.useThisDevice'),
              onPressed: () => unawaited(onUseThisDevice()),
              child: const Text(useThisDeviceOnlyLabel),
            ),
          ),
        ],
      ],
    );
  }
}

/// A start blocked by data no key or account here opens: said, with the
/// discard offered (after its warning) and a refused one said beside it.
class _UnownedData extends StatelessWidget {
  const _UnownedData({
    required this.discardFailed,
    required this.onDiscard,
    required this.onDismiss,
  });

  final bool discardFailed;
  final Future<void> Function() onDiscard;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Outcome(
        text: const Text(
          deviceHoldsUnownedData,
          key: Key('localCopy.unownedData'),
        ),
        onDismiss: onDismiss,
      ),
      if (discardFailed) ...[
        const SizedBox(height: BifrostSpace.s8),
        // The error's icon beside the words, in the text colour.
        Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline,
                size: BifrostSpace.s20,
                color: BifrostColors.of(context).error,
              ),
              const SizedBox(width: BifrostSpace.s8),
              Expanded(
                child: Text(
                  copyNotDiscarded,
                  key: const Key('localCopy.discardUnowned.failed'),
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: BifrostSpace.s8),
      _DiscardLost(onDiscard: onDiscard, keyName: 'discardUnowned'),
    ],
  );
}

/// A69: *Discard this device's copy*, once the user is warned that what
/// wasn't sent from this device can't be recovered.
class _DiscardLost extends StatelessWidget {
  const _DiscardLost({required this.onDiscard, this.keyName = 'discardLost'});

  final Future<void> Function() onDiscard;

  /// The name its button and dialog are found by (`localCopy.<keyName>`).
  final String keyName;

  Future<void> _confirm(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: Key('localCopy.$keyName.dialog'),
        content: const Text(discardLostCopyWarning),
        actions: [
          TextButton(
            key: Key('localCopy.$keyName.cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text(cancelLabel),
          ),
          FilledButton(
            key: Key('localCopy.$keyName.confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(discardLostCopyLabel),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await onDiscard();
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: OutlinedButton(
      key: Key('localCopy.$keyName'),
      onPressed: () => unawaited(_confirm(context)),
      child: const Text(discardLostCopyLabel),
    ),
  );
}

/// Why *Keep a copy on this device* is not offered here (UC-55 AF-03).
String _whyNotOffered(WidgetRef ref) {
  final session = ref.watch(sessionProvider);
  final instance = ref.watch(instanceConfigProvider);
  if (instance.mode == AppMode.local ||
      (session is SignedIn && session.mode == AppMode.local)) {
    return notOfferedInLocalMode;
  }
  if (session is! SignedIn || session.server != ServerSession.verified) {
    return notOfferedUntilVerified;
  }
  if (!instance.offlineAvailable) return notOfferedWithoutCore;
  final offer = ref.watch(offerProvider).value;
  if (offer == null || !offer.localCopies) return notOfferedByServer;
  return notOfferedWithoutAdmission;
}

class _Unchecked extends StatelessWidget {
  const _Unchecked({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(notOfferedUnchecked, key: Key('localCopy.notOffered')),
      const SizedBox(height: BifrostSpace.s8),
      TextButton(
        key: const Key('localCopy.recheck'),
        onPressed: onRetry,
        child: const Text(tryAgainLabel),
      ),
    ],
  );
}

/// A stored choice to keep a copy, with no copy held (UC-60 AF-05).
class _CopyAtNextSignIn extends StatelessWidget {
  const _CopyAtNextSignIn({required this.onStay});

  final VoidCallback onStay;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: BifrostSpace.s8),
      const Text(copyAtNextSignInText),
      const SizedBox(height: BifrostSpace.s8),
      TextButton(
        key: const Key('localCopy.stayServerOnly'),
        onPressed: onStay,
        child: const Text(stayServerOnlyLabel),
      ),
    ],
  );
}

/// UC-56 AF-02: conflicts kept the copy. They are resolved one by one, or
/// the copy is kept.
class _TurnOffConflicts extends StatelessWidget {
  const _TurnOffConflicts({
    required this.count,
    required this.onSee,
    required this.onKeep,
  });

  final int count;
  final VoidCallback onSee;
  final VoidCallback onKeep;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('localCopy.turnOff.conflicts'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(liveRegion: true, child: Text(conflictsText(count))),
      const SizedBox(height: BifrostSpace.s8),
      const Text(turnOffResolveConflicts),
      const SizedBox(height: BifrostSpace.s16),
      FilledButton(
        key: const Key('localCopy.turnOff.seeConflicts'),
        onPressed: onSee,
        child: const Text(seeConflictsLabel),
      ),
      const SizedBox(height: BifrostSpace.s8),
      OutlinedButton(
        key: const Key('localCopy.turnOff.keepCopy'),
        onPressed: onKeep,
        child: const Text(keepTheCopyLabel),
      ),
    ],
  );
}

class _ModeChoice extends StatelessWidget {
  const _ModeChoice({
    required this.selected,
    required this.enabled,
    required this.onChosen,
  });

  /// [DeviceMode.keepCopy] while a copy is held or being taken: what the
  /// device does, not only what was once chosen.
  final DeviceMode selected;
  final bool enabled;
  final void Function(DeviceMode mode) onChosen;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('localCopy.mode'),
    children: [
      RadioGroup<DeviceMode>(
        groupValue: selected,
        onChanged: (mode) {
          if (enabled && mode != null) onChosen(mode);
        },
        child: Column(
          children: [
            RadioListTile<DeviceMode>(
              key: const Key('localCopy.mode.serverOnly'),
              value: DeviceMode.serverOnly,
              contentPadding: EdgeInsets.zero,
              enabled: enabled,
              title: const Text(serverOnlyLabel),
            ),
            RadioListTile<DeviceMode>(
              key: const Key('localCopy.mode.keepCopy'),
              value: DeviceMode.keepCopy,
              contentPadding: EdgeInsets.zero,
              enabled: enabled,
              title: const Text(keepCopyLabel),
            ),
          ],
        ),
      ),
    ],
  );
}

class _Progress extends StatelessWidget {
  const _Progress({required this.step, required this.storagePersistent});

  final StartStep step;
  final bool? storagePersistent;

  @override
  Widget build(BuildContext context) {
    final persistent = storagePersistent;
    return Column(
      key: const Key('localCopy.progress'),
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: BifrostSpace.s16),
        Semantics(
          liveRegion: true,
          child: Text(
            step.label,
            key: const Key('localCopy.step'),
            textAlign: TextAlign.center,
          ),
        ),
        // FR-SY-02: on the web, whether the browser keeps the copy.
        if (persistent != null) ...[
          const SizedBox(height: BifrostSpace.s16),
          Text(
            persistent ? storageKeptText : storageNotKeptText,
            key: const Key('localCopy.storage'),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

class _PasswordForm extends StatelessWidget {
  const _PasswordForm({
    required this.state,
    required this.name,
    required this.password,
    required this.onSubmit,
    required this.onCancel,
  });

  final StartNeedsPassword state;
  final TextEditingController name;
  final TextEditingController password;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final error = state.error;
    return Column(
      key: const Key('localCopy.passwordForm'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.saveFirst)
          const Text(passwordSavesFirst, key: Key('localCopy.savedFirst'))
        else
          const Text(passwordErasesSettled),
        const SizedBox(height: BifrostSpace.s16),
        TextField(
          key: const Key('localCopy.name'),
          controller: name,
          autofillHints: const [AutofillHints.username],
          decoration: const InputDecoration(labelText: accountNameLabel),
        ),
        const SizedBox(height: BifrostSpace.s12),
        TextField(
          key: const Key('localCopy.password'),
          controller: password,
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          decoration: const InputDecoration(labelText: accountSecretLabel),
          onSubmitted: (_) => onSubmit(),
        ),
        if (error != null) ...[
          const SizedBox(height: BifrostSpace.s12),
          // The error's icon beside the words, in the text colour.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline,
                size: BifrostSpace.s20,
                color: BifrostColors.of(context).error,
              ),
              const SizedBox(width: BifrostSpace.s8),
              Expanded(child: Text(error, key: const Key('localCopy.error'))),
            ],
          ),
        ],
        const SizedBox(height: BifrostSpace.s24),
        FilledButton(
          key: const Key('localCopy.submit'),
          onPressed: onSubmit,
          child: const Text(continueLabel),
        ),
        TextButton(
          key: const Key('localCopy.cancel'),
          onPressed: onCancel,
          child: const Text(cancelLabel),
        ),
      ],
    );
  }
}

/// On the web: the browser said nothing about the download.
class _ConfirmSave extends StatelessWidget {
  const _ConfirmSave({
    required this.fileName,
    required this.onSaved,
    required this.onNotSaved,
  });

  final String fileName;
  final VoidCallback onSaved;
  final VoidCallback onNotSaved;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('localCopy.confirmSave'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(confirmSaveText(fileName)),
      const SizedBox(height: BifrostSpace.s24),
      FilledButton(
        key: const Key('localCopy.savedConfirm'),
        onPressed: onSaved,
        child: Text(savedConfirmLabel(fileName)),
      ),
      const SizedBox(height: BifrostSpace.s8),
      OutlinedButton(
        key: const Key('localCopy.savedDecline'),
        onPressed: onNotSaved,
        child: const Text(notSavedLabel),
      ),
    ],
  );
}

/// What a start or a return to server only came to, until the user
/// dismisses it: a start's outcome left shown holds back the start on a
/// later sign-in (UC-60 AF-05).
class _Outcome extends StatelessWidget {
  const _Outcome({
    required this.text,
    required this.onDismiss,
    this.more,
    this.dismissKey = const Key('localCopy.dismiss'),
  });

  final Text text;
  final String? more;
  final VoidCallback onDismiss;
  final Key dismissKey;

  @override
  Widget build(BuildContext context) {
    final more = this.more;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(liveRegion: true, child: text),
        if (more != null) ...[
          const SizedBox(height: BifrostSpace.s8),
          Text(more),
        ],
        const SizedBox(height: BifrostSpace.s16),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            key: dismissKey,
            onPressed: onDismiss,
            child: const Text(okLabel),
          ),
        ),
      ],
    );
  }
}
