/// Keeping this device's copy as a local account (UC-61, FR-SY-17).
///
/// [KeepCopyOverlay] stands over every screen while a keep is under way:
/// from the gate's *Keep this device's copy* to the local sign-in, and at a
/// start that finds the copy ended without its local account. The screen
/// has the local account's form and checks (UC-06), and shows its codes as
/// UC-06 shows them ([LocalRecoveryCodes]).
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/entry_page.dart';
import '../../auth/ui/create_local_account_screen.dart' show LocalRecoveryCodes;
import '../state/keep_copy_controller.dart';
import 'local_copy_texts.dart';

/// Shows [KeepCopyScreen] over [child] while a keep is under way or has
/// something to say.
///
/// It stands above the app's router, so it brings a navigator of its own
/// (for the text fields' overlay and the screen's dialogs). As a dialog
/// route does, it blocks the screens behind from semantics and keeps focus
/// within itself.
class KeepCopyOverlay extends ConsumerStatefulWidget {
  const KeepCopyOverlay({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<KeepCopyOverlay> createState() => _KeepCopyOverlayState();
}

class _KeepCopyOverlayState extends ConsumerState<KeepCopyOverlay> {
  final _scope = FocusScopeNode(debugLabel: 'keep copy');

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  static bool _shows(KeepCopyState state) => switch (state) {
    KeepCopyIdle() => false,
    KeepCopyDone(:final message) => message != null,
    _ => true,
  };

  @override
  Widget build(BuildContext context) {
    final shown = _shows(ref.watch(keepCopyControllerProvider));
    if (shown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_scope.hasFocus) _scope.requestFocus();
      });
    }
    // The screens keep their place in the tree, and so their state. Not
    // directional: the app's builder has no Directionality above it.
    return Stack(
      alignment: Alignment.topLeft,
      children: [
        widget.child,
        if (shown)
          Positioned.fill(
            child: BlockSemantics(
              child: FocusScope(
                node: _scope,
                // The app's navigator keeps its hero controller.
                child: HeroControllerScope.none(
                  child: Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => const KeepCopyScreen(),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class KeepCopyScreen extends ConsumerStatefulWidget {
  const KeepCopyScreen({super.key});

  @override
  ConsumerState<KeepCopyScreen> createState() => _KeepCopyScreenState();
}

class _KeepCopyScreenState extends ConsumerState<KeepCopyScreen> {
  final _name = TextEditingController();
  final _secret = TextEditingController();
  final _code = TextEditingController();

  @override
  void dispose() {
    _secret.clear();
    _code.clear();
    _name.dispose();
    _secret.dispose();
    _code.dispose();
    super.dispose();
  }

  void _keep() => unawaited(
    ref
        .read(keepCopyControllerProvider.notifier)
        .keep(name: _name.text, secret: _secret.text),
  );

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(keepCopyControllerProvider);
    final controller = ref.read(keepCopyControllerProvider.notifier);
    // The secret is not kept on screen past its form.
    ref.listen(keepCopyControllerProvider, (previous, next) {
      // T15: nor carried from the secret's form to the code's, where it
      // would be taken for the new secret, or back.
      final switched =
          (previous is KeepCopyNeedsSecret && next is KeepCopyNeedsRecovery) ||
          (previous is KeepCopyNeedsRecovery && next is KeepCopyNeedsSecret);
      if (switched || next is KeepCopyCodesShown || next is KeepCopyDone) {
        _secret.clear();
        _code.clear();
      }
    });

    final Widget body = switch (state) {
      KeepCopyTold(:final unsent, :final conflicts, :final reason) => _Form(
        lead: [
          if (unsent > 0) keepCopyUnsentText(unsent),
          if (conflicts > 0) keepCopyConflictsDroppedText(conflicts),
          keepCopyExplained,
        ],
        name: _name,
        secret: _secret,
        reason: reason,
        submitLabel: keepThisDevicesCopyLabel,
        onSubmit: _keep,
        onCancel: controller.cancel,
      ),
      KeepCopyNeedsAccount(:final reason) => _Form(
        lead: [
          keepCopyNeedsAccountText,
          if (controller.unsent > 0) keepCopyUnsentText(controller.unsent),
          if (controller.conflicts > 0)
            keepCopyConflictsNotKeptText(controller.conflicts),
        ],
        name: _name,
        secret: _secret,
        reason: reason,
        submitLabel: createAccountLabel,
        onSubmit: _keep,
      ),
      KeepCopyNeedsSecret(:final reason) => _Form(
        lead: const [keepCopyCodesNotConfirmed],
        name: _name,
        secret: _secret,
        reason: reason,
        submitLabel: newCodesLabel,
        onSubmit: () => unawaited(
          controller.renewCodes(name: _name.text, secret: _secret.text),
        ),
        others: [
          _Other(
            key: const Key('localCopy.keep.useCode'),
            label: useRecoveryCodeLabel,
            onPressed: controller.useRecoveryCode,
          ),
          _Other(
            key: const Key('localCopy.keep.withoutCodes'),
            label: continueWithoutCodesLabel,
            onPressed: controller.askContinueWithoutCodes,
          ),
        ],
      ),
      KeepCopyNeedsRecovery(:final reason) => _Form(
        lead: const [keepCopyRecoverExplained],
        name: _name,
        code: _code,
        secret: _secret,
        secretLabel: newSecretLabel,
        reason: reason,
        submitLabel: recoverLabel,
        onSubmit: () => unawaited(
          controller.recoverWithCode(
            name: _name.text,
            recoveryCode: _code.text,
            newSecret: _secret.text,
          ),
        ),
        others: [
          _Other(
            key: const Key('localCopy.keep.useSecret'),
            label: useSecretLabel,
            onPressed: controller.useSecret,
          ),
          _Other(
            key: const Key('localCopy.keep.withoutCodes'),
            label: continueWithoutCodesLabel,
            onPressed: controller.askContinueWithoutCodes,
          ),
        ],
      ),
      KeepCopyConfirmWithoutCodes() => _Message(
        message: keepCopyWithoutCodesWarning,
        action: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            TextButton(
              key: const Key('localCopy.keep.back'),
              onPressed: controller.useSecret,
              child: const Text(backLabel),
            ),
            FilledButton(
              key: const Key('localCopy.keep.continueWithout'),
              onPressed: () => unawaited(controller.continueWithoutCodes()),
              child: const Text(continueWithoutCodesLabel),
            ),
          ],
        ),
      ),
      KeepCopyCodesShown(:final account) => LocalRecoveryCodes(
        account: account,
        onConfirmed: () => unawaited(controller.confirmCodes()),
      ),
      KeepCopyFailed(:final failure, :final retry) => _Message(
        message: failure.message,
        action: retry
            ? TextButton(
                key: const Key('localCopy.keep.retry'),
                onPressed: () => unawaited(controller.retry()),
                child: const Text(tryAgainLabel),
              )
            : TextButton(
                key: const Key('localCopy.keep.close'),
                onPressed: controller.cancel,
                child: const Text(closeLabel),
              ),
      ),
      KeepCopyDone(:final message) => _Message(
        message: message ?? '',
        action: TextButton(
          key: const Key('localCopy.keep.close'),
          onPressed: controller.cancel,
          child: const Text(closeLabel),
        ),
      ),
      KeepCopyWorking() || KeepCopyIdle() => const _Working(),
    };

    // Over every screen: one task in the middle of the window, in the
    // entry screens' frame.
    return Scaffold(
      key: const Key('localCopy.keepCopy'),
      appBar: entryPageBar(
        context,
        title: const Text(keepThisDevicesCopyLabel),
        automaticallyImplyLeading: false,
      ),
      body: EntryPage(child: body),
    );
  }
}

/// The local account's name and secret, checked as UC-06 checks them.
class _Form extends StatelessWidget {
  const _Form({
    required this.lead,
    required this.name,
    required this.secret,
    required this.reason,
    required this.submitLabel,
    required this.onSubmit,
    this.onCancel,
    this.code,
    this.secretLabel = accountSecretLabel,
    this.others = const [],
  });

  final List<String> lead;
  final TextEditingController name;
  final TextEditingController secret;
  final String? reason;
  final String submitLabel;
  final VoidCallback onSubmit;
  final VoidCallback? onCancel;

  /// A recovery code's field, between the name and the secret.
  final TextEditingController? code;
  final String secretLabel;

  /// The other ways on, under the submit.
  final List<Widget> others;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final text in lead) ...[
          Text(text, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: BifrostSpace.s8),
        ],
        const SizedBox(height: BifrostSpace.s16),
        TextField(
          key: const Key('localCopy.keep.name'),
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: accountNameLabel),
        ),
        if (code case final code?) ...[
          const SizedBox(height: BifrostSpace.s12),
          TextField(
            key: const Key('localCopy.keep.code'),
            controller: code,
            decoration: const InputDecoration(labelText: recoveryCodeLabel),
          ),
        ],
        const SizedBox(height: BifrostSpace.s12),
        TextField(
          key: const Key('localCopy.keep.secret'),
          controller: secret,
          obscureText: true,
          decoration: InputDecoration(labelText: secretLabel),
          onSubmitted: (_) => onSubmit(),
        ),
        if (reason case final reason?) ...[
          const SizedBox(height: BifrostSpace.s12),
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
                  child: Text(reason, key: const Key('localCopy.keep.reason')),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: BifrostSpace.s16),
        FilledButton(
          key: const Key('localCopy.keep.confirm'),
          onPressed: onSubmit,
          child: Text(submitLabel),
        ),
        if (onCancel case final cancel?) ...[
          const SizedBox(height: BifrostSpace.s8),
          TextButton(
            key: const Key('localCopy.keep.cancel'),
            onPressed: cancel,
            child: const Text(cancelLabel),
          ),
        ],
        for (final other in others) ...[
          const SizedBox(height: BifrostSpace.s8),
          other,
        ],
      ],
    );
  }
}

class _Other extends StatelessWidget {
  const _Other({
    required super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) =>
      TextButton(onPressed: onPressed, child: Text(label));
}

class _Message extends StatelessWidget {
  const _Message({required this.message, required this.action});

  final String message;
  final Widget action;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Semantics(
        liveRegion: true,
        child: Text(message, key: const Key('localCopy.keep.message')),
      ),
      const SizedBox(height: BifrostSpace.s16),
      Align(alignment: Alignment.centerRight, child: action),
    ],
  );
}

class _Working extends StatelessWidget {
  const _Working();

  @override
  Widget build(BuildContext context) => const Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      CircularProgressIndicator(),
      SizedBox(height: BifrostSpace.s16),
      Text(keepCopyWorkingText),
    ],
  );
}
