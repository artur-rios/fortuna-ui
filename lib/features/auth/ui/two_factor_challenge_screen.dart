/// The two-factor challenge screen (`UC-04`).
///
/// Nothing here navigates on success, as on the sign-in screen: the session
/// replacing the challenge is what the guard routes onward from, to where the
/// user was going (main flow step 5). Leaving without answering leaves the
/// application signed out (`AF-04`), because a pending challenge grants
/// nothing.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/clock.dart';
import '../state/two_factor_challenge_controller.dart';

class TwoFactorChallengeScreen extends ConsumerStatefulWidget {
  const TwoFactorChallengeScreen({super.key});

  @override
  ConsumerState<TwoFactorChallengeScreen> createState() =>
      _TwoFactorChallengeScreenState();
}

class _TwoFactorChallengeScreenState
    extends ConsumerState<TwoFactorChallengeScreen> {
  final _code = TextEditingController();
  var _answer = ChallengeAnswer.code;
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    // AF-03: a challenge left alone is discarded when it expires, rather than
    // waiting for a submission the API would refuse anyway.
    if (ref.read(sessionProvider) case ChallengePending(:final expiresAt)) {
      final left = expiresAt.difference(ref.read(clockProvider)());
      _expiry = Timer(left.isNegative ? Duration.zero : left, () {
        _controller.expireIfDue();
      });
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    // The code is a credential: not left in the controller's buffer.
    _code.clear();
    _code.dispose();
    super.dispose();
  }

  TwoFactorChallengeController get _controller =>
      ref.read(twoFactorChallengeControllerProvider.notifier);

  void _submit() => unawaited(_controller.submit(_code.text, answer: _answer));

  void _switchAnswer() => setState(() {
    _code.clear();
    _answer = _answer == ChallengeAnswer.code
        ? ChallengeAnswer.recoveryCode
        : ChallengeAnswer.code;
  });

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final state = ref.watch(twoFactorChallengeControllerProvider);
    final theme = Theme.of(context);

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Confirm it is you',
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                ...switch (session) {
                  ChallengePending(:final methods) => _form(
                    context,
                    state,
                    methods,
                  ),
                  _ => [
                    const Text(
                      'There is no sign-in waiting to be confirmed.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                },
                const SizedBox(height: 8),
                TextButton(
                  key: const Key('twoFactorChallenge.startOver'),
                  onPressed: state.isBusy ? null : _controller.startOver,
                  child: const Text('Sign in again'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _form(
    BuildContext context,
    ChallengeFormState state,
    List<String> methods,
  ) {
    final app = methods.contains('app');
    final email = methods.contains('email');
    final recovery = _answer == ChallengeAnswer.recoveryCode;

    return [
      Text(switch ((recovery, app, email)) {
        (true, _, _) => 'Enter one of the recovery codes you saved.',
        (false, true, true) =>
          'Enter the code from your authenticator app or the code we '
              'emailed you.',
        (false, true, false) => 'Enter the code from your authenticator app.',
        (false, false, true) => 'Enter the code we emailed you.',
        // A challenge that names no method still takes a code: the API is the
        // judge of what it accepts.
        (false, false, false) => 'Enter your sign-in code.',
      }, textAlign: TextAlign.center),
      const SizedBox(height: 24),
      TextField(
        key: const Key('twoFactorChallenge.code'),
        controller: _code,
        autofocus: true,
        enabled: !state.isBusy,
        autocorrect: false,
        keyboardType: recovery ? TextInputType.text : TextInputType.number,
        autofillHints: recovery ? null : const [AutofillHints.oneTimeCode],
        decoration: InputDecoration(
          labelText: recovery ? 'Recovery code' : 'Code',
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => state.isBusy ? null : _submit(),
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('twoFactorChallenge.submit'),
        onPressed: state.isBusy ? null : _submit,
        child: state.isBusy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Confirm'),
      ),
      if (_message(state) case (final message, final isError)) ...[
        const SizedBox(height: 16),
        _Notice(message: message, isError: isError),
      ],
      const SizedBox(height: 8),
      TextButton(
        key: const Key('twoFactorChallenge.useRecoveryCode'),
        onPressed: state.isBusy ? null : _switchAnswer,
        child: Text(
          recovery ? 'Use a code instead' : 'Use a recovery code instead',
        ),
      ),
      // AF-05: only where the challenge accepts an emailed code.
      if (email && !recovery)
        TextButton(
          key: const Key('twoFactorChallenge.resend'),
          onPressed: state.isBusy
              ? null
              : () => unawaited(_controller.resend()),
          child: const Text('Email me a new code'),
        ),
    ];
  }

  static (String, bool)? _message(ChallengeFormState state) => switch (state) {
    ChallengeInvalid(:final reason) ||
    ChallengeRefused(:final reason) ||
    ChallengeHeldByCopy(:final reason) => (reason, true),
    ChallengeReady(:final notice?) => (notice, false),
    _ => null,
  };
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = isError
        ? scheme.errorContainer
        : scheme.secondaryContainer;
    final foreground = isError
        ? scheme.onErrorContainer
        : scheme.onSecondaryContainer;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.mark_email_read_outlined,
            size: 20,
            color: foreground,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message, style: TextStyle(color: foreground)),
          ),
        ],
      ),
    );
  }
}
