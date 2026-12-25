/// Password recovery and address verification (UC-09).
///
/// Three screens sharing one controller, because they are three shapes of the
/// same conversation: ask for a message, act on the token it carried, report
/// what the API said.
///
/// The reset and verification screens take their token from the link that
/// opened them, which is why they accept it as a parameter rather than asking
/// the user to type something they did not choose.
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/entry_page.dart';
import '../state/account_recovery_controller.dart';

/// Steps 1-3: ask for a reset message.
class PasswordRecoveryScreen extends ConsumerStatefulWidget {
  const PasswordRecoveryScreen({super.key});

  @override
  ConsumerState<PasswordRecoveryScreen> createState() =>
      _PasswordRecoveryScreenState();
}

class _PasswordRecoveryScreenState
    extends ConsumerState<PasswordRecoveryScreen> {
  final _email = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _submit() {
    unawaited(
      ref
          .read(accountRecoveryControllerProvider.notifier)
          .requestPasswordRecovery(_email.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountRecoveryControllerProvider);

    return _Frame(
      title: 'Recover your password',
      children: [
        Text(
          'Enter the address for your account and we will send a reset link.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 24),
        TextField(
          key: const Key('recovery.email'),
          controller: _email,
          autofocus: true,
          enabled: !state.isBusy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: 'Email address',
            border: const OutlineInputBorder(),
            errorText: state is RecoveryInvalid ? state.reason : null,
          ),
          onChanged: (_) =>
              ref.read(accountRecoveryControllerProvider.notifier).reset(),
          onSubmitted: (_) => state.isBusy ? null : _submit(),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('recovery.request'),
          onPressed: state.isBusy ? null : _submit,
          child: state.isBusy
              ? const _Spinner()
              : const Text('Send a reset link'),
        ),
        // AF-02: whatever the API said, unread and unmodified. It says the same
        // thing whether or not the address belongs to anybody.
        if (state is RecoveryDone) ...[
          const SizedBox(height: 16),
          _Notice(
            key: const Key('recovery.sent'),
            message: state.confirmation,
            tone: _Tone.neutral,
          ),
        ],
        if (state is RecoveryRateLimited) ...[
          const SizedBox(height: 16),
          _Notice(message: state.reason, tone: _Tone.neutral),
        ],
        if (state is RecoveryRefused) ...[
          const SizedBox(height: 16),
          _Notice(message: state.reason, tone: _Tone.error),
        ],
      ],
    );
  }
}

/// Steps 4-6: set a new password with the token the link carried.
class PasswordResetScreen extends ConsumerStatefulWidget {
  const PasswordResetScreen({required this.token, this.onDone, super.key});

  /// From the reset link. Empty means the link was incomplete.
  final String token;

  /// Called once the reset succeeded; sign-in follows.
  final VoidCallback? onDone;

  @override
  ConsumerState<PasswordResetScreen> createState() =>
      _PasswordResetScreenState();
}

class _PasswordResetScreenState extends ConsumerState<PasswordResetScreen> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();

  @override
  void dispose() {
    _password.clear();
    _confirmation.clear();
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  void _submit() {
    unawaited(
      ref
          .read(accountRecoveryControllerProvider.notifier)
          .resetPassword(
            token: widget.token,
            newPassword: _password.text,
            confirmation: _confirmation.text,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountRecoveryControllerProvider);

    ref.listen(accountRecoveryControllerProvider, (_, next) {
      if (next is RecoveryDone) widget.onDone?.call();
    });

    // Held once the reset is done, not only while it is in flight. On the web
    // the screen stays until the sign-in page has loaded as a new document
    // (#157), and the token is spent: another submission, or an edit that
    // would re-enable one, could only bring back a refusal of a link that
    // worked.
    final held = state.isBusy || state is RecoveryDone;

    return _Frame(
      title: 'Choose a new password',
      children: [
        TextField(
          key: const Key('reset.password'),
          controller: _password,
          autofocus: true,
          enabled: !held,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'New password',
            border: OutlineInputBorder(),
          ),
          onChanged: (_) =>
              ref.read(accountRecoveryControllerProvider.notifier).reset(),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('reset.confirmation'),
          controller: _confirmation,
          enabled: !held,
          obscureText: true,
          decoration: InputDecoration(
            labelText: 'Confirm it',
            border: const OutlineInputBorder(),
            errorText: state is RecoveryInvalid ? state.reason : null,
          ),
          onChanged: (_) =>
              ref.read(accountRecoveryControllerProvider.notifier).reset(),
          onSubmitted: (_) => held ? null : _submit(),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('reset.submit'),
          onPressed: held ? null : _submit,
          child: state.isBusy ? const _Spinner() : const Text('Reset password'),
        ),
        if (state is RecoveryRefused) ...[
          const SizedBox(height: 16),
          // AF-05: whatever rule the client did not enforce, in the API's
          // words.
          _Notice(message: state.reason, tone: _Tone.error),
          // AF-03: a dead token can be replaced. A refused password cannot be
          // fixed by another link, so nothing is offered for that.
          if (state.canRequestAnother) ...[
            const SizedBox(height: 8),
            TextButton(
              key: const Key('reset.requestAnother'),
              onPressed: () =>
                  ref.read(accountRecoveryControllerProvider.notifier).reset(),
              child: const Text('Request a new link'),
            ),
          ],
        ],
        if (state is RecoveryDone) ...[
          const SizedBox(height: 16),
          _Notice(message: state.confirmation, tone: _Tone.neutral),
        ],
      ],
    );
  }
}

/// Step 7: verify an address, and ask for the message again.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({
    this.token = '',
    this.onSignIn,
    this.onSignUp,
    super.key,
  });

  /// From the verification link. Empty means the screen was reached directly
  /// (from the sign-in screen's resend action), in which case the only thing
  /// on offer is asking for a new message.
  final String token;

  /// Leaves for sign-in: the way forward once the account is confirmed, and
  /// the way out when the link is refused.
  final VoidCallback? onSignIn;

  /// Leaves for sign-up, for a link that is bad, expired or used.
  final VoidCallback? onSignUp;

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  var _obscured = true;

  /// The question being asked, kept while the answer is in flight so the form
  /// stays on screen (disabled) instead of vanishing and coming back.
  String? _prompt;

  @override
  void dispose() {
    _password.clear();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _onStateChanged(RecoveryState? _, RecoveryState next) {
    // The password has done its job; do not keep it for the life of the screen.
    if (next is RecoveryDone) _password.clear();

    // A refused password leaves the field disabled for the round trip and
    // unfocused after it. Put the cursor back, with the attempt selected so the
    // next keystroke replaces it. After the frame, because the field is still
    // disabled while this state is being delivered.
    if (next is RecoveryNeedsPassword && next.error != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _passwordFocus.requestFocus();
        _password.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _password.text.length,
        );
      });
    }
  }

  void _confirm() {
    unawaited(
      ref
          .read(accountRecoveryControllerProvider.notifier)
          .confirmRegistration(token: widget.token, password: _password.text),
    );
  }

  @override
  void initState() {
    super.initState();

    if (widget.token.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(
          ref
              .read(accountRecoveryControllerProvider.notifier)
              .verifyEmail(widget.token),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountRecoveryControllerProvider);
    ref.listen(accountRecoveryControllerProvider, _onStateChanged);

    if (state is RecoveryNeedsPassword) {
      _prompt = state.message;
    } else if (!state.isBusy) {
      _prompt = null;
    }
    final prompt = _prompt;
    final asking = prompt != null;

    return _Frame(
      title: 'Verify your email address',
      children: [
        if (state.isBusy && !asking) const Center(child: _Spinner()),

        // A sign-up link: the account is created only on an explicit tap, so
        // nothing here submits by itself.
        if (asking) ...[
          _Notice(
            key: const Key('verify.passwordNeeded'),
            message: prompt,
            tone: _Tone.neutral,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('verify.password'),
            controller: _password,
            focusNode: _passwordFocus,
            autofocus: true,
            enabled: !state.isBusy,
            obscureText: _obscured,
            decoration: InputDecoration(
              labelText: 'Password',
              border: const OutlineInputBorder(),
              errorText: state is RecoveryNeedsPassword ? state.error : null,
              suffixIcon: IconButton(
                key: const Key('verify.reveal'),
                onPressed: () => setState(() => _obscured = !_obscured),
                icon: Icon(
                  _obscured
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                tooltip: _obscured ? 'Show password' : 'Hide password',
              ),
            ),
            onChanged: (_) => ref
                .read(accountRecoveryControllerProvider.notifier)
                .clearConfirmationError(),
            onSubmitted: (_) => state.isBusy ? null : _confirm(),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('verify.confirm'),
            onPressed: state.isBusy ? null : _confirm,
            child: state.isBusy
                ? const _Spinner()
                : const Text('Create my account'),
          ),
        ],

        if (state is RecoveryDone) ...[
          _Notice(
            key: const Key('verify.done'),
            message: state.confirmation,
            tone: _Tone.neutral,
          ),
          // The account exists and this screen is signed out, so the only way
          // forward is to sign in; without it the user is left on a notice.
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('verify.signIn'),
            onPressed: widget.onSignIn,
            child: const Text('Sign in'),
          ),
        ],

        // AF-06. A rate limit is an answer, not a failure, and it reads as one.
        if (state is RecoveryRateLimited)
          _Notice(
            key: const Key('verify.rateLimited'),
            message: state.reason,
            tone: _Tone.neutral,
          ),

        if (state is RecoveryRefused) ...[
          _Notice(message: state.reason, tone: _Tone.error),
          // A link that came with a token has nowhere else to go. Resending
          // needs a session, which this anonymous screen does not have.
          if (widget.token.isNotEmpty) ...[
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('verify.signIn'),
              onPressed: widget.onSignIn,
              child: const Text('Sign in'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('verify.signUp'),
              onPressed: widget.onSignUp,
              child: const Text('Sign up again'),
            ),
          ],
        ],

        // Only for the screen reached without a link (the sign-in screen's
        // "Resend the verification email"). With a token, the link is the
        // subject, and a resend cannot work: it needs a session.
        if (!asking && widget.token.isEmpty) ...[
          const SizedBox(height: 16),
          OutlinedButton(
            key: const Key('verify.resend'),
            onPressed: state.isBusy
                ? null
                : () => unawaited(
                    ref
                        .read(accountRecoveryControllerProvider.notifier)
                        .resendVerification(),
                  ),
            child: const Text('Send the verification email again'),
          ),
        ],
      ],
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: entryPageBar(context, title: Text(title)),
    body: EntryPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    ),
  );
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => const SizedBox(
    width: 18,
    height: 18,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}

enum _Tone { neutral, error }

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.tone, super.key});

  final String message;
  final _Tone tone;

  @override
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);
    final isError = tone == _Tone.error;
    // An error's icon in its colour on its tint; anything else in the text
    // colour on the container tone. The words are in the text colour, and
    // the icon says which as well.
    final colour = isError ? colors.error : colors.text;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: isError ? colors.tint(colors.error) : colors.container,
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
              isError ? Icons.error_outline : Icons.info_outline,
              size: BifrostSpace.s20,
              color: colour,
            ),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(
              child: Text(message, style: TextStyle(color: colors.text)),
            ),
          ],
        ),
      ),
    );
  }
}
