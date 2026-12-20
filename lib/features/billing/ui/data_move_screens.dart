/// The screens of a data move (FR-BL-14 … FR-BL-17, UC-50, UC-53): the offer,
/// the local account's password prompt, the progress, the recovery codes of
/// a new local account, and the outcomes. And [LocalDataGate], which asks the
/// FR-BL-15 question in place of the signed-in screens.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../auth/ui/create_local_account_screen.dart' show LocalRecoveryCodes;
import '../state/data_move_controller.dart';

/// Shows [child] (the signed-in screens) unless this device's own data must
/// be saved first (FR-BL-15, UC-50 AF-02): then the question, with saving the
/// data or going back to local mode as the ways on.
///
/// Until the question is known — and whenever it cannot be — the screens
/// show: it never holds up a sign-in it cannot decide about.
class LocalDataGate extends ConsumerWidget {
  const LocalDataGate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asked = ref.watch(localDataQuestionProvider).value ?? false;
    final joining =
        ref.watch(dataMoveControllerProvider).kind == DataMoveKind.join;
    if (asked || joining) {
      return const DataMoveScreen(kind: DataMoveKind.join);
    }
    return child;
  }
}

/// One move, from its offer to its outcome.
class DataMoveScreen extends ConsumerStatefulWidget {
  const DataMoveScreen({required this.kind, this.onFinished, super.key});

  final DataMoveKind kind;

  /// Called when the user leaves: an outcome read, or the offer declined.
  final VoidCallback? onFinished;

  @override
  ConsumerState<DataMoveScreen> createState() => _DataMoveScreenState();
}

class _DataMoveScreenState extends ConsumerState<DataMoveScreen> {
  final _name = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.clear();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  DataMoveController get _controller =>
      ref.read(dataMoveControllerProvider.notifier);

  void _finish() {
    _controller.dismiss();
    widget.onFinished?.call();
  }

  void _submit() {
    final password = _password.text;
    unawaited(_controller.submit(name: _name.text, password: password));
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(dataMoveControllerProvider);
    // Another move's state is not this screen's to show.
    final state = current.kind == null || current.kind == widget.kind
        ? current
        : const DataMoveIdle();

    ref.listen(dataMoveControllerProvider, (previous, next) {
      // The password is not kept on screen once the move has it.
      if (next is! DataMoveNeedsCredentials) _password.clear();
    });

    return Scaffold(
      appBar: AppBar(
        title: Text(_title(widget.kind)),
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: switch (state) {
              DataMoveIdle() || DataMoveOffered() => _Offer(
                kind: widget.kind,
                onFinished: _finish,
              ),
              DataMoveNeedsCredentials() => _Prompt(
                state: state,
                name: _name,
                password: _password,
                onSubmit: _submit,
                onCancel: _finish,
              ),
              DataMoveWorking(:final step) => _Progress(step: step),
              DataMoveCodesShown(:final account) => LocalRecoveryCodes(
                account: account,
                onConfirmed: () => unawaited(_controller.confirmCodesKept()),
                continueLabel: 'Continue',
              ),
              DataMoveDone() => _Done(state: state, onContinue: _finish),
              DataMoveNothingChanged(:final reason) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Notice(
                    key: const Key('billing.move.nothingChanged'),
                    text: '$reason Nothing has changed.',
                  ),
                  const SizedBox(height: 24),
                  _Offer(kind: widget.kind, onFinished: _finish),
                ],
              ),
              DataMoveFailed() => _Failed(
                state: state,
                kind: widget.kind,
                onFinished: _finish,
              ),
            },
          ),
        ),
      ),
    );
  }
}

String _title(DataMoveKind kind) => switch (kind) {
  DataMoveKind.moveUp => 'Bring your data to the server',
  DataMoveKind.join => "This device's data",
  DataMoveKind.takeDown => 'Take your data into this device',
  DataMoveKind.replaceServer => "Use this device's data",
};

class _Offer extends ConsumerWidget {
  const _Offer({required this.kind, required this.onFinished});

  final DataMoveKind kind;
  final VoidCallback onFinished;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(dataMoveControllerProvider.notifier);
    void prepare() => unawaited(controller.prepare(kind));

    final (text, primary, secondary) = switch (kind) {
      DataMoveKind.moveUp => (
        'Your subscription is active, and your account on the server holds '
            'no data yet. This device holds data of its own: bring it up to '
            'the server, or start with an empty server. Either way, your data '
            'on this device stays where it is.',
        FilledButton(
          key: const Key('billing.move.moveUp'),
          onPressed: prepare,
          child: const Text("Bring this device's data"),
        ),
        OutlinedButton(
          key: const Key('billing.move.startEmpty'),
          onPressed: () async {
            await controller.startEmpty();
            onFinished();
          },
          child: const Text('Start with an empty server'),
        ),
      ),
      DataMoveKind.join => (
        'Your account on the server holds data, and so does this device. '
            "Save this device's data as an archive before you use the server. "
            'It also stays on this device, unused.',
        FilledButton(
          key: const Key('billing.move.saveLocal'),
          onPressed: prepare,
          child: const Text("Save this device's data"),
        ),
        OutlinedButton(
          key: const Key('billing.move.backToLocal'),
          onPressed: () => unawaited(controller.goBackToLocalMode()),
          child: const Text('Go back to local mode'),
        ),
      ),
      DataMoveKind.replaceServer => (
        'The server still keeps your data from before, and Fortuna keeps that '
            "copy. You can use this device's data instead: the server's copy "
            'is saved as an archive where you choose before it is replaced.',
        OutlinedButton(
          key: const Key('billing.move.useThisDevice'),
          onPressed: prepare,
          child: const Text("Use this device's data"),
        ),
        FilledButton(
          key: const Key('billing.move.keepServer'),
          onPressed: () {
            controller.keepServerCopy();
            onFinished();
          },
          child: const Text("Keep the server's copy"),
        ),
      ),
      DataMoveKind.takeDown => (
        'Fortuna takes your data from the server and puts it on this device, '
            'which then works in local mode, for free. If this device holds '
            'data of its own, it is saved as an archive where you choose '
            'first.',
        FilledButton(
          key: const Key('billing.move.takeDown'),
          onPressed: prepare,
          child: const Text('Take my data'),
        ),
        TextButton(
          key: const Key('billing.move.cancel'),
          onPressed: onFinished,
          child: const Text('Cancel'),
        ),
      ),
    };

    return Column(
      key: const Key('billing.move.offer'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(text),
        const SizedBox(height: 24),
        primary,
        const SizedBox(height: 8),
        secondary,
      ],
    );
  }
}

class _Prompt extends StatelessWidget {
  const _Prompt({
    required this.state,
    required this.name,
    required this.password,
    required this.onSubmit,
    required this.onCancel,
  });

  final DataMoveNeedsCredentials state;
  final TextEditingController name;
  final TextEditingController password;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final error = state.error;
    return Column(
      key: const Key('billing.move.prompt'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.createsAccount)
          const Text(
            'This device has no account of its own yet. Choose a name and a '
            'secret for it; its recovery codes follow.',
            key: Key('billing.move.createsAccount'),
          )
        else
          const Text(
            "Enter this device's account name and secret. They unlock its "
            'data for this move only.',
          ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('billing.move.name'),
          controller: name,
          autofillHints: const [AutofillHints.username],
          decoration: const InputDecoration(labelText: 'Account name'),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('billing.move.password'),
          controller: password,
          obscureText: true,
          autofillHints: [
            state.createsAccount
                ? AutofillHints.newPassword
                : AutofillHints.password,
          ],
          decoration: const InputDecoration(labelText: 'Secret'),
          onSubmitted: (_) => onSubmit(),
        ),
        if (error != null) ...[
          const SizedBox(height: 12),
          Text(
            error,
            key: const Key('billing.move.error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          key: const Key('billing.move.submit'),
          onPressed: onSubmit,
          child: const Text('Continue'),
        ),
        TextButton(
          key: const Key('billing.move.cancel'),
          onPressed: onCancel,
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.step});

  final DataMoveStep step;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('billing.move.progress'),
    mainAxisSize: MainAxisSize.min,
    children: [
      const CircularProgressIndicator(),
      const SizedBox(height: 16),
      Semantics(
        liveRegion: true,
        child: Text(step.label, textAlign: TextAlign.center),
      ),
    ],
  );
}

class _Done extends StatelessWidget {
  const _Done({required this.state, required this.onContinue});

  final DataMoveDone state;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final text = switch (state.kind) {
      DataMoveKind.moveUp =>
        'Your data is on the server. This device now uses your account '
            'there; its own copy stays in place, unused.',
      DataMoveKind.join =>
        "This device's data is saved. You can use your account on the server.",
      DataMoveKind.takeDown => 'Your data is on this device, in local mode.',
      DataMoveKind.replaceServer =>
        "The server now holds this device's data. Its earlier copy is in the "
            'archive you saved.',
    };
    final message = state.message;
    return Column(
      key: const Key('billing.move.done'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(text),
        if (message != null) ...[const SizedBox(height: 8), Text(message)],
        const SizedBox(height: 24),
        FilledButton(
          key: const Key('billing.move.continue'),
          onPressed: onContinue,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _Failed extends ConsumerWidget {
  const _Failed({
    required this.state,
    required this.kind,
    required this.onFinished,
  });

  final DataMoveFailed state;
  final DataMoveKind kind;
  final VoidCallback onFinished;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(dataMoveControllerProvider.notifier);
    final where = switch (kind) {
      DataMoveKind.moveUp ||
      DataMoveKind.join => 'Your data is still on this device, as it was.',
      DataMoveKind.takeDown =>
        'Nothing was replaced. This device stays on the server.',
      DataMoveKind.replaceServer => "The server's copy is as it was.",
    };
    return Column(
      key: const Key('billing.move.failed'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Notice(text: state.reason),
        const SizedBox(height: 8),
        Text(where),
        const SizedBox(height: 24),
        FilledButton(
          key: const Key('billing.move.retry'),
          onPressed: () => unawaited(controller.prepare(kind)),
          child: const Text('Try again'),
        ),
        if (kind == DataMoveKind.moveUp || kind == DataMoveKind.join) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('billing.move.backToLocal'),
            onPressed: () => unawaited(controller.goBackToLocalMode()),
            child: const Text('Go back to local mode'),
          ),
        ],
        if (kind == DataMoveKind.moveUp)
          TextButton(
            key: const Key('billing.move.startEmpty'),
            onPressed: () async {
              await controller.startEmpty();
              onFinished();
            },
            child: const Text('Start with an empty server'),
          )
        else if (kind != DataMoveKind.join)
          TextButton(
            key: const Key('billing.move.close'),
            onPressed: onFinished,
            child: const Text('Close'),
          ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Semantics(
        liveRegion: true,
        child: Text(text, style: TextStyle(color: scheme.onErrorContainer)),
      ),
    );
  }
}
