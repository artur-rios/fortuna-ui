/// The sign-in screen (UC-03).
///
/// Nothing here navigates on success. Granting a session changes
/// `sessionProvider`, the router listens to it, and the guard routes the user to
/// the screen their role admits — which is main-flow step 6, done in the one
/// place that decides such things.
///
/// The credential fields are cleared when the screen goes away (`AF-05`), and
/// the password is never kept anywhere else: a failed attempt is retyped rather
/// than replayed.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../data/google_identity.dart';
import '../state/sign_in_controller.dart';

/// The way from a server to local mode (UC-01 AF-08), also offered where a
/// copy's start finds data kept for a local account.
const useThisDeviceOnlyLabel = 'Use this device only';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (secure storage that can't be used),
// listed for the owner's review.

/// UC-11 AF-04: the device's secure storage can't keep the session token, so
/// a session holds only until the app ends.
const cannotStaySignedIn =
    "This device can't keep you signed in: you'll be asked to sign in each "
    'time Fortuna starts.';

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  var _obscured = true;

  @override
  void dispose() {
    // AF-05. `clear()` before `dispose()` so the text is not left in the
    // controller's buffer for as long as it takes to be collected.
    _email.clear();
    _password.clear();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    unawaited(
      ref
          .read(signInControllerProvider.notifier)
          .submit(email: _email.text, password: _password.text),
    );
  }

  void _continueWithGoogle() {
    unawaited(ref.read(signInControllerProvider.notifier).signInWithGoogle());
  }

  /// Back to local mode, the way setup enters it (`UC-01` step 6): the mode is
  /// stored, so the next start opens in it, and the local sign-in follows.
  Future<void> _useThisDevice() async {
    final entered = await ref
        .read(instanceConfigProvider.notifier)
        .useLocalMode();
    if (entered && mounted) context.go(Routes.localSignIn);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(signInControllerProvider);
    // AF-04: null where this instance has no Google client configured, and the
    // option is then not offered at all rather than offered and broken.
    final googleAvailable = ref.watch(googleIdentityServiceProvider) != null;
    final instance = ref.watch(instanceConfigProvider);
    final offline = instance.mode == AppMode.local;
    final theme = Theme.of(context);
    // Why the last session or sign-in ended, when something ended it rather
    // than the user (an expired challenge, UC-04 AF-03; an expired session).
    final ended = switch (ref.watch(sessionProvider)) {
      SignedOut(:final reason?) => reason,
      _ => null,
    };
    // AF-04 of UC-11: the session this sign-in opens is held in memory only.
    final cannotStay = !ref.watch(tokenStoreProvider).usable;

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
                  'Sign in',
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),

                if (cannotStay) ...[
                  const KeyedSubtree(
                    key: Key('signIn.cannotStay'),
                    child: _Notice(message: cannotStaySignedIn),
                  ),
                  const SizedBox(height: 16),
                ],

                if (ended != null && state.message == null) ...[
                  KeyedSubtree(
                    key: const Key('signIn.ended'),
                    child: _Notice(message: ended),
                  ),
                  const SizedBox(height: 16),
                ],

                TextField(
                  key: const Key('signIn.email'),
                  controller: _email,
                  autofocus: true,
                  enabled: !state.isBusy,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Email address',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) =>
                      ref.read(signInControllerProvider.notifier).reset(),
                ),
                const SizedBox(height: 12),

                TextField(
                  key: const Key('signIn.password'),
                  controller: _password,
                  enabled: !state.isBusy,
                  obscureText: _obscured,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      key: const Key('signIn.reveal'),
                      onPressed: () => setState(() => _obscured = !_obscured),
                      icon: Icon(
                        _obscured
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      tooltip: _obscured ? 'Show password' : 'Hide password',
                    ),
                  ),
                  onChanged: (_) =>
                      ref.read(signInControllerProvider.notifier).reset(),
                  onSubmitted: (_) => state.isBusy ? null : _submit(),
                ),
                const SizedBox(height: 16),

                FilledButton(
                  key: const Key('signIn.submit'),
                  onPressed: state.isBusy ? null : _submit,
                  child: state.isBusy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Sign in'),
                ),

                if (googleAvailable) ...[
                  const SizedBox(height: 16),
                  const _OrDivider(),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    key: const Key('signIn.google'),
                    onPressed: state.isBusy ? null : _continueWithGoogle,
                    icon: const Icon(Icons.account_circle_outlined),
                    label: const Text('Continue with Google'),
                  ),
                ],

                if (state.message case final message?) ...[
                  const SizedBox(height: 16),
                  _Notice(
                    message: message,
                    // AF-04 is the only one a retry can help; offering one for a
                    // refused password would just invite the same refusal. The
                    // retry repeats what failed: the form, or Google (#159).
                    onRetry: switch (state) {
                      SignInUnreachable(attempt: SignInAttempt.password) =>
                        _submit,
                      SignInUnreachable(attempt: SignInAttempt.google) =>
                        _continueWithGoogle,
                      _ => null,
                    },
                  ),
                ],

                // AF-06. Offered alongside the API's reason, not instead of it.
                if (state is SignInNeedsVerification) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    key: const Key('signIn.verify'),
                    onPressed: () => context.push(Routes.verifyEmail),
                    child: const Text('Resend the verification email'),
                  ),
                ],

                const SizedBox(height: 8),
                TextButton(
                  key: const Key('signIn.recover'),
                  onPressed: () => context.push(Routes.passwordRecovery),
                  child: const Text('Forgotten your password?'),
                ),

                // UC-47. Offline, the local account has its own creation path
                // (UC-06) and there is no instance to register with (FR-CF-07).
                if (!offline)
                  TextButton(
                    key: const Key('signIn.signUp'),
                    onPressed: () => context.push(Routes.signUp),
                    child: const Text('New to Fortuna? Create an account'),
                  ),

                // The way back from a server to local mode, symmetric to the
                // local screens' "Use a server instead" (UC-01 AF-08). Offered
                // only where the core loads (AF-03), and not while this
                // device holds a copy of the server's data (A73).
                if (!offline &&
                    instance.offlineAvailable &&
                    !instance.holdsLocalCopy)
                  TextButton(
                    key: const Key('signIn.useThisDevice'),
                    onPressed: state.isBusy
                        ? null
                        : () => unawaited(_useThisDevice()),
                    child: const Text(useThisDeviceOnlyLabel),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline,
                size: 20,
                color: scheme.onErrorContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
              ),
            ],
          ),
          if (onRetry != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('signIn.retry'),
                onPressed: onRetry,
                child: const Text('Try again'),
              ),
            ),
        ],
      ),
    );
  }
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(child: Divider()),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Text('or', style: Theme.of(context).textTheme.bodySmall),
      ),
      const Expanded(child: Divider()),
    ],
  );
}
