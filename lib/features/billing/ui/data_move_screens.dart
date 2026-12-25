/// The screens of a data move (FR-BL-14 … FR-BL-17, UC-50, UC-53): the offer,
/// the local account's password prompt, the progress, the recovery codes of
/// a new local account, the web save's confirmation and the outcomes. And
/// [LocalDataGate], which asks FR-BL-15's question and makes FR-BL-14's offer
/// in place of the signed-in screens, and [DataMoveOutcomeNotice], which
/// tells what a move ended in once the device has left the server.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/format/byte_size.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/band_inset.dart';
import '../../../shared/widgets/entry_page.dart';
import '../../auth/ui/create_local_account_screen.dart' show LocalRecoveryCodes;
import '../domain/billing_refusal.dart';
import '../state/data_move_controller.dart';

/// Shows [child] (the signed-in screens) unless this device's own data asks
/// something of the server account first ([localDataDecisionProvider]): the
/// join question (FR-BL-15) or the move-up offer (FR-BL-14).
///
/// It fails closed: while the decision is being made it shows progress, and
/// a decision that could not be made shows *Try again* and *Go back to local
/// mode*, never the screens. Where nothing can be asked — signed out, local
/// mode, no core on this device — the screens show at once.
class LocalDataGate extends ConsumerWidget {
  const LocalDataGate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final instance = ref.watch(instanceConfigProvider);
    final applies =
        session is SignedIn &&
        session.mode != AppMode.local &&
        instance.mode != AppMode.local &&
        instance.offlineAvailable;
    if (!applies) return child;

    // A move up whose end is unknown never takes the screens over: Plans,
    // Settings and Billing stay reachable under its notice, whatever the
    // server says of the job (a 402 once the subscription has ended).
    //
    // A move belongs to the account that started it: for another, it is
    // nothing (an unknown outcome follows no one to a second account).
    final raw = ref.watch(dataMoveControllerProvider);
    final movedBy = ref.read(dataMoveControllerProvider.notifier).moveSubject;
    final move = movedBy != null && movedBy != session.subjectReference
        ? const DataMoveIdle()
        : raw;
    if (isMoveUpRecheck(move)) {
      return _PendingImportNotice(state: move, child: child);
    }

    // A move under way shows itself, whatever the decision now says. This
    // device's copy, offered on subscribing again (FR-BL-17), comes before
    // the join question: keeping the server's copy is what then asks it.
    if (move is! DataMoveIdle &&
        (move.kind == DataMoveKind.join ||
            move.kind == DataMoveKind.moveUp ||
            move.kind == DataMoveKind.replaceServer)) {
      return DataMoveScreen(kind: move.kind!);
    }

    // A first decision, or one for another account or instance, is waited
    // for. One read again for the same account (after a subscription, a move,
    // or *Try again*) keeps what was decided meanwhile: the screens are not
    // torn down for it.
    final decision = ref.watch(localDataDecisionProvider);
    if (decision.isReloading || (decision.isLoading && !decision.hasValue)) {
      return const _Deciding();
    }
    final value = decision.hasError || !decision.hasValue
        ? LocalDataDecision(
            LocalDataDecisionKind.unknown,
            reason: decision.error?.toString(),
          )
        : decision.requireValue;
    return switch (value.kind) {
      LocalDataDecisionKind.none => child,
      LocalDataDecisionKind.join => const DataMoveScreen(
        kind: DataMoveKind.join,
      ),
      LocalDataDecisionKind.moveUp => const DataMoveScreen(
        kind: DataMoveKind.moveUp,
      ),
      // A move up in flight from an earlier run: its check, over the
      // screens, never a second offer.
      LocalDataDecisionKind.pendingImport => _PendingImportNotice(
        state: move,
        child: child,
      ),
      LocalDataDecisionKind.unknown => _Undecided(reason: value.reason),
    };
  }
}

/// A move up whose end is unknown, above the screens: what is known, and
/// *Check again* (FR-BL-14).
class _PendingImportNotice extends ConsumerWidget {
  const _PendingImportNotice({required this.state, required this.child});

  final DataMoveState state;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = state;
    final checking = current is DataMoveWorking;
    final reason = current is DataMoveFailed
        ? current.reason
        : moveUpPendingReason;
    final colors = BifrostColors.of(context);
    return Column(
      children: [
        // A band in the information's tone: its icon in its colour, the
        // words in the text colour, on its tint, from the shell's edge.
        Material(
          color: colors.tint(colors.info),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                bandInset(context),
                BifrostSpace.s12,
                BifrostSpace.s8,
                BifrostSpace.s12,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: BifrostSpace.s20,
                    color: colors.info,
                  ),
                  const SizedBox(width: BifrostSpace.s12),
                  Expanded(
                    child: Semantics(
                      container: true,
                      liveRegion: true,
                      child: Text(
                        '$reason Your data is still on this device.',
                        key: const Key('billing.move.pendingNotice'),
                        style: TextStyle(color: colors.text),
                      ),
                    ),
                  ),
                  if (checking)
                    const Padding(
                      padding: EdgeInsets.all(BifrostSpace.s12),
                      child: SizedBox.square(
                        dimension: BifrostSpace.s20,
                        child: CircularProgressIndicator(
                          key: Key('billing.move.progress'),
                          strokeWidth: 2,
                        ),
                      ),
                    )
                  else
                    TextButton(
                      key: const Key('billing.move.recheck'),
                      onPressed: () => unawaited(
                        ref
                            .read(dataMoveControllerProvider.notifier)
                            .recheckMoveUp(),
                      ),
                      child: const Text('Check again'),
                    ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _Deciding extends StatelessWidget {
  const _Deciding();

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: CircularProgressIndicator(key: Key('billing.move.deciding')),
    ),
  );
}

/// The decision could not be made: the screens wait for it.
class _Undecided extends ConsumerWidget {
  const _Undecided({required this.reason});

  final String? reason;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    // In place of the shell: one question in the middle of the window, in
    // the entry screens' frame.
    appBar: entryPageBar(
      context,
      title: Text(_title(DataMoveKind.join)),
      automaticallyImplyLeading: false,
    ),
    body: EntryPage(
      child: Column(
        key: const Key('billing.move.undecided'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            "Fortuna could not check whether this device's own data must "
            'be saved before you use your account on the server.',
          ),
          if (reason case final reason?) ...[
            const SizedBox(height: BifrostSpace.s8),
            _Notice(text: reason),
          ],
          const SizedBox(height: BifrostSpace.s24),
          FilledButton(
            key: const Key('billing.move.decideAgain'),
            onPressed: () => ref.invalidate(localDataDecisionProvider),
            child: const Text('Try again'),
          ),
          const SizedBox(height: BifrostSpace.s8),
          OutlinedButton(
            key: const Key('billing.move.backToLocal'),
            onPressed: () => unawaited(
              ref.read(dataMoveControllerProvider.notifier).goBackToLocalMode(),
            ),
            child: const Text('Go back to local mode'),
          ),
        ],
      ),
    ),
  );
}

/// Above the sign-in screens: what a move ended in once the device has left
/// the server — a refused move up returned to local mode (Review Focus 3), a
/// take-down whose switch to local mode failed, or one whose local sign-in
/// is left to the user.
class DataMoveOutcomeNotice extends ConsumerWidget {
  const DataMoveOutcomeNotice({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(dataMoveControllerProvider);
    // On a server the move's own screen says it.
    final session = ref.watch(sessionProvider);
    if (session is SignedIn && session.mode != AppMode.local) return child;
    final text = switch (state) {
      DataMoveReturnedToLocal() => _returnedText(context, state),
      DataMoveReplacedNotSwitched(:final reason) => _notSwitchedText(reason),
      // A take-down whose local sign-in did not land: what is left to do.
      DataMoveDone(kind: DataMoveKind.takeDown, :final message?) => message,
      _ => null,
    };
    if (text == null) return child;
    final colors = BifrostColors.of(context);
    return Column(
      children: [
        // A band in the information's tone: its icon in its colour, the
        // words in the text colour, on its tint, from the shell's edge.
        Material(
          color: colors.tint(colors.info),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                bandInset(context),
                BifrostSpace.s12,
                BifrostSpace.s8,
                BifrostSpace.s12,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: BifrostSpace.s20,
                    color: colors.info,
                  ),
                  const SizedBox(width: BifrostSpace.s12),
                  Expanded(
                    child: Semantics(
                      container: true,
                      liveRegion: true,
                      child: Text(
                        text,
                        key: const Key('billing.move.outcomeNotice'),
                        style: TextStyle(color: colors.text),
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('billing.move.outcomeDismiss'),
                    onPressed: ref
                        .read(dataMoveControllerProvider.notifier)
                        .dismiss,
                    child: const Text('OK'),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: child,
          ),
        ),
      ],
    );
  }
}

String _returnedText(BuildContext context, DataMoveReturnedToLocal state) {
  final quota = _quotaText(
    context,
    stored: state.storedBytes,
    allowed: state.allowedBytes,
  );
  return 'Your data was not moved to the server: ${state.reason}'
      '${quota == null ? '' : ' $quota'} This device is back in local mode, '
      'with its data as it was. Sign in to it to go on.';
}

String _notSwitchedText(String reason) =>
    'Your data from the server is now on this device, but the device could '
    'not switch to local mode: $reason Keep the archive you saved of its '
    'earlier data.';

/// UC-52 AF-05: the bytes an `attachment-quota` refusal stored and allowed,
/// worded as every other attachment-quota refusal is, for the locale.
String? _quotaText(BuildContext context, {int? stored, int? allowed}) {
  if (stored == null || allowed == null) return null;
  final locale = SupportedLocales.tagOf(Localizations.localeOf(context));
  return attachmentQuotaText(
    stored: stored,
    allowed: allowed,
    formatBytes: (bytes) => formatStorageSize(bytes, locale),
  );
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
  late final DataMoveController _controller = ref.read(
    dataMoveControllerProvider.notifier,
  );

  @override
  void initState() {
    super.initState();
    // Read here, so that leaving can still reach it in dispose.
    _controller;
  }

  @override
  void dispose() {
    // Leaving while the move waits on the user (the recovery codes, a web
    // save) is declining: nothing is imported, the session closes and the
    // password is forgotten. After the frame: providers are not changed
    // while the tree is torn down.
    final controller = _controller;
    scheduleMicrotask(controller.leaveIfWaiting);
    _password.clear();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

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
    // Another account's outcome, or another move's state, is not this
    // screen's to show.
    final session = ref.watch(sessionProvider);
    final current = moveStateShownTo(
      ref.watch(dataMoveControllerProvider),
      movedBy: _controller.moveSubject,
      subject: session is SignedIn && session.mode != AppMode.local
          ? session.subjectReference
          : null,
    );
    final state = current.kind == null || current.kind == widget.kind
        ? current
        : const DataMoveIdle();

    ref.listen(dataMoveControllerProvider, (previous, next) {
      // The password is not kept on screen once the move has it.
      if (next is! DataMoveNeedsCredentials) _password.clear();
    });

    final waiting = state is DataMoveCodesShown || state is DataMoveConfirmSave;
    // One content, framed by where the move is shown: a page of the shell
    // when it is pushed inside it (from the billing settings, or as the
    // plans' page), the entry screens' frame when it stands in for the
    // shell. Where it is cannot change while it is shown.
    final inShell =
        context.findAncestorWidgetOfExactType<BifrostScaffold>() != null;
    final title = Text(_title(widget.kind));
    final Widget content = switch (state) {
      DataMoveIdle() ||
      DataMoveOffered() => _Offer(kind: widget.kind, onFinished: _finish),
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
        onConfirmed: _controller.confirmCodesKept,
        continueLabel: 'Continue',
      ),
      DataMoveConfirmSave(:final fileName) => _ConfirmSave(
        fileName: fileName,
        onSaved: _controller.confirmSaved,
        onNotSaved: _controller.declineSaved,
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
          const SizedBox(height: BifrostSpace.s24),
          _Offer(kind: widget.kind, onFinished: _finish),
        ],
      ),
      DataMoveFailed() => _Failed(
        state: state,
        kind: widget.kind,
        onFinished: _finish,
      ),
      DataMoveReturnedToLocal() => _Outcome(
        text: _returnedText(context, state),
        onContinue: _finish,
      ),
      DataMoveReplacedNotSwitched(:final reason) => _Outcome(
        text: _notSwitchedText(reason),
        onContinue: _finish,
        onLocalMode: () => unawaited(_controller.goBackToLocalMode()),
      ),
    };
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && waiting) _controller.leaveIfWaiting();
      },
      child: inShell
          ? Scaffold(
              appBar: bifrostPageBar(
                context,
                AppBar(title: title, automaticallyImplyLeading: false),
              ),
              // A form: on the page's keyline, at most a form's width.
              body: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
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
                  child: content,
                ),
              ),
            )
          : Scaffold(
              // In place of the shell: one task in the middle of the
              // window, in the entry screens' frame.
              appBar: entryPageBar(
                context,
                title: title,
                automaticallyImplyLeading: false,
              ),
              body: EntryPage(child: content),
            ),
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
    key: const Key('billing.move.confirmSave'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Your browser was asked to download $fileName. Check that it is in '
        'your downloads before going on: it is what you keep of the data '
        'about to be replaced.',
      ),
      const SizedBox(height: BifrostSpace.s24),
      FilledButton(
        key: const Key('billing.move.savedConfirm'),
        onPressed: onSaved,
        child: Text('I have saved $fileName'),
      ),
      const SizedBox(height: BifrostSpace.s8),
      OutlinedButton(
        key: const Key('billing.move.savedDecline'),
        onPressed: onNotSaved,
        child: const Text('It was not saved'),
      ),
    ],
  );
}

class _Outcome extends StatelessWidget {
  const _Outcome({
    required this.text,
    required this.onContinue,
    this.onLocalMode,
  });

  final String text;
  final VoidCallback onContinue;
  final VoidCallback? onLocalMode;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('billing.move.outcome'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Notice(text: text),
      const SizedBox(height: BifrostSpace.s24),
      if (onLocalMode != null) ...[
        FilledButton(
          key: const Key('billing.move.backToLocal'),
          onPressed: onLocalMode,
          child: const Text('Go to local mode'),
        ),
        const SizedBox(height: BifrostSpace.s8),
      ],
      OutlinedButton(
        key: const Key('billing.move.continue'),
        onPressed: onContinue,
        child: const Text('OK'),
      ),
    ],
  );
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
        const SizedBox(height: BifrostSpace.s24),
        primary,
        const SizedBox(height: BifrostSpace.s8),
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
        const SizedBox(height: BifrostSpace.s16),
        TextField(
          key: const Key('billing.move.name'),
          controller: name,
          autofillHints: const [AutofillHints.username],
          decoration: const InputDecoration(labelText: 'Account name'),
        ),
        const SizedBox(height: BifrostSpace.s12),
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
              Expanded(
                child: Text(error, key: const Key('billing.move.error')),
              ),
            ],
          ),
        ],
        const SizedBox(height: BifrostSpace.s24),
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
  Widget build(BuildContext context) => BifrostLoadingState(
    key: const Key('billing.move.progress'),
    label: step.label,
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
        if (message != null) ...[
          const SizedBox(height: BifrostSpace.s8),
          Text(message),
        ],
        const SizedBox(height: BifrostSpace.s24),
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
    // Never "as it was" where a replace was sent and its end is unknown.
    final recheck = state.outcomeUnknown && kind == DataMoveKind.moveUp;
    final where = state.outcomeUnknown
        ? switch (kind) {
            DataMoveKind.moveUp || DataMoveKind.join =>
              'Your data is still on this device. Check again to learn '
                  'whether the server now holds it.',
            DataMoveKind.takeDown =>
              'It is not known whether this device now holds the server\'s '
                  'data. This device stays on the server. Keep the archive '
                  'you saved of its earlier data.',
            _ =>
              'It is not known whether the server now holds this device\'s '
                  "data. Keep the archive you saved of the server's data.",
          }
        : switch (kind) {
            DataMoveKind.moveUp || DataMoveKind.join =>
              'Your data is still on this device, as it was.',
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
        const SizedBox(height: BifrostSpace.s8),
        Text(where, key: const Key('billing.move.failedWhere')),
        const SizedBox(height: BifrostSpace.s24),
        if (recheck)
          FilledButton(
            key: const Key('billing.move.recheck'),
            onPressed: () => unawaited(controller.recheckMoveUp()),
            child: const Text('Check again'),
          )
        else
          FilledButton(
            key: const Key('billing.move.retry'),
            onPressed: () => unawaited(controller.prepare(kind)),
            child: const Text('Try again'),
          ),
        if (kind == DataMoveKind.moveUp || kind == DataMoveKind.join) ...[
          const SizedBox(height: BifrostSpace.s8),
          OutlinedButton(
            key: const Key('billing.move.backToLocal'),
            onPressed: () => unawaited(controller.goBackToLocalMode()),
            child: const Text('Go back to local mode'),
          ),
        ] else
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
    final colors = BifrostColors.of(context);

    // The error's icon in its colour and the words in the text colour, on
    // the error's tint: never colour alone.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.tint(colors.error),
        borderRadius: BorderRadius.circular(BifrostRadius.card),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BifrostSpace.s16,
          vertical: BifrostSpace.s12,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline,
              size: BifrostSpace.s20,
              color: colors.error,
            ),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(text, style: TextStyle(color: colors.text)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
