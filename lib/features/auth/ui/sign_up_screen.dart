/// The sign-up screen (UC-47).
///
/// Two ways in. Google is the existing UC-05 exchange, untouched: a first
/// Google sign-in creates the account, grants a session, and the guard routes
/// onward as it does from sign-in. The credential form asks the instance to
/// create an account and then says what the instance said — which is the same
/// whether the address was free or already taken, so the next step is always
/// the same too: check the inbox, then sign in.
///
/// By invitation (UC-48), the instance's registration mode decides whether a
/// code field is offered, required or optional. A code arrives from the
/// invitation's link or is typed; it is checked with the API once on load and
/// when the field is left with a changed value — never per keystroke — and a
/// code that creates the account at once ends in "you can sign in now"
/// rather than "check your inbox".
///
/// The fields, the code among them, are cleared when the screen goes away, and
/// neither the password nor the code is kept anywhere else.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/google_identity.dart';
import '../data/registration_repository.dart'
    show SignUpMode, invitationCodeToSend, maximumInvitationCodeLength;
import '../state/sign_in_controller.dart';
import '../state/sign_up_controller.dart';

class SignUpScreen extends ConsumerStatefulWidget {
  const SignUpScreen({
    this.onSignIn,
    this.initialInvitationCode,
    this.onInvitationCodeTaken,
    super.key,
  });

  /// Back to sign-in, once the account is requested or if the user has one.
  final VoidCallback? onSignIn;

  /// The code from the invitation's link (`UC-48` step 1), read once when the
  /// screen is first shown.
  final String? initialInvitationCode;

  /// Called once the link's code is in the field, so that whoever put it in
  /// the address can take it out again (`FR-SE-30`).
  final VoidCallback? onInvitationCodeTaken;

  @override
  ConsumerState<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends ConsumerState<SignUpScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  late final TextEditingController _code;
  final _codeFocus = FocusNode();
  var _obscured = true;

  /// Whether the code has been edited since it was last sent to the check,
  /// so the check's verdict is about a code the field no longer holds. It is
  /// not shown then, and leaving the field checks the code; leaving a field
  /// not edited since checks nothing — the link's code among them, which
  /// `start` checks once the mode is known (`FR-SE-31`). A flag, not a copy:
  /// the code is held nowhere but the field (`FR-SE-35`).
  var _statusStale = false;

  /// Whether the code field held the focus at the last notification.
  var _codeHadFocus = false;

  /// A code too long to send with Google, said under the code field rather
  /// than after asking Google (`FR-SE-32`, `FR-SE-34`).
  String? _googleCodeComplaint;

  @override
  void initState() {
    super.initState();
    final linkCode = widget.initialInvitationCode;
    _code = TextEditingController(text: linkCode ?? '');
    _codeFocus.addListener(_onCodeFocusChanged);
    // Both controllers outlive this screen, and a provider cannot be changed
    // while the tree is building. So, once the first frame is out, every visit
    // starts empty: no sign-in complaint left behind by another screen, and no
    // acceptance left over from the last request. Only then does the visit
    // start, on the fresh controller: the mode is read once, and the link's
    // code checked once it is known — unless this screen has gone by then,
    // so a visit left early sends nothing more.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(signInControllerProvider.notifier).reset();
      ref.invalidate(signUpControllerProvider);
      unawaited(
        ref
            .read(signUpControllerProvider.notifier)
            .start(initialCode: linkCode, visiting: () => mounted),
      );
      if (linkCode != null) widget.onInvitationCodeTaken?.call();
    });
  }

  /// A second invitation link opened in the same tab reaches this same
  /// screen with a new code (`FR-SE-30`): it is taken as the first was —
  /// into the field, checked under the mode's rules, and out of the address.
  @override
  void didUpdateWidget(SignUpScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final linkCode = widget.initialInvitationCode;
    if (linkCode == null || linkCode == oldWidget.initialInvitationCode) {
      return;
    }
    final taken = widget.onInvitationCodeTaken;
    // Not while the tree is building: the controllers cannot change then,
    // nor can the route.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _code.text = linkCode;
      _dropGoogleCodeComplaint();
      ref.read(signUpControllerProvider.notifier).reset();
      _check(linkCode);
      taken?.call();
    });
  }

  @override
  void dispose() {
    _codeFocus
      ..removeListener(_onCodeFocusChanged)
      ..dispose();
    _clearFields();
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  void _clearFields() {
    _name.clear();
    _email.clear();
    _password.clear();
    _code.clear();
    _statusStale = false;
  }

  void _submit() {
    _dropGoogleCodeComplaint();
    unawaited(
      ref
          .read(signUpControllerProvider.notifier)
          .submit(
            name: _name.text,
            email: _email.text,
            password: _password.text,
            invitationCode: _code.text,
          ),
    );
  }

  void _reset(String _) {
    ref.read(signUpControllerProvider.notifier).reset();
    ref.read(signInControllerProvider.notifier).reset();
  }

  void _codeChanged(String value) {
    _dropGoogleCodeComplaint();
    if (!_statusStale) setState(() => _statusStale = true);
    _reset(value);
  }

  /// Checks the code when the field is left edited since its last check —
  /// never per keystroke (`UC-48 AF-01`). A code put back as it was is sent
  /// again, and the controller, which knows it, sends no request.
  void _onCodeFocusChanged() {
    // The node also notifies when the field is disabled or enabled again;
    // only the focus leaving it is the user leaving the field.
    final left = _codeHadFocus && !_codeFocus.hasFocus;
    _codeHadFocus = _codeFocus.hasFocus;
    if (!mounted || !left || !_statusStale) return;
    // Submitting with Enter from the field disables it, which takes the focus
    // from it: the code is then on its way to the API with the sign-up, and
    // checking it too would only spend the budget the sign-up shares. It
    // stays unchecked, its old verdict unshown. (With a mouse the field is
    // left before the form is busy, and the check runs as for any leaving.)
    if (ref.read(signUpControllerProvider).isBusy ||
        ref.read(signInControllerProvider).isBusy) {
      return;
    }
    _check(_code.text);
  }

  void _check(String code) {
    setState(() => _statusStale = false);
    unawaited(ref.read(signUpControllerProvider.notifier).checkCode(code));
  }

  /// UC-05 from this screen, with the field's code where the field is offered
  /// (`UC-48 AF-07`) — and none where it is not, whatever the link carried.
  void _continueWithGoogle({required bool codeOffered}) {
    final code = codeOffered ? _code.text : null;
    final toSend = invitationCodeToSend(code);
    if (toSend != null && toSend.length > maximumInvitationCodeLength) {
      setState(
        () => _googleCodeComplaint =
            'Use the code as it appears in your invitation.',
      );
      return;
    }
    _dropGoogleCodeComplaint();
    unawaited(
      ref
          .read(signInControllerProvider.notifier)
          .signInWithGoogle(invitationCode: code),
    );
  }

  void _dropGoogleCodeComplaint() {
    if (_googleCodeComplaint != null) {
      setState(() => _googleCodeComplaint = null);
    }
  }

  /// Leaves for sign-in without carrying a Google failure over to it.
  void _goToSignIn() {
    ref.read(signInControllerProvider.notifier).reset();
    widget.onSignIn?.call();
  }

  String? _errorFor(SignUpState state, SignUpField field) =>
      state is SignUpInvalid && state.field == field ? state.reason : null;

  /// What to say under the code field, and whether it is a complaint. A
  /// refusal of the code — by the form or by the API — comes before the
  /// check's outcome (unless the code has been edited since), and the
  /// check's outcome before the field's hint.
  ({String? error, String? helper}) _underCode(
    SignUpState state,
    String locale,
  ) {
    final refusal =
        _googleCodeComplaint ??
        switch (state) {
          SignUpInvalid(field: SignUpField.invitationCode, :final reason) ||
          SignUpRefused(
            field: SignUpField.invitationCode,
            :final reason,
          ) => reason,
          _ => null,
        };
    if (refusal != null) return (error: refusal, helper: null);

    final checked = _statusStale ? null : state.codeStatus.messageIn(locale);
    if (checked != null) {
      return state.codeStatus is InvitationCodeInvalid
          ? (error: checked, helper: null)
          : (error: null, helper: checked);
    }

    return (
      error: null,
      helper: state.mode == SignUpMode.inviteOnly
          ? 'Enter the code from your invitation.'
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(signUpControllerProvider);
    // The request is made and the form is hidden; nothing typed into it,
    // the password above all, needs to outlive that.
    ref.listen(signUpControllerProvider, (_, next) {
      if (next is SignUpAccepted || next is SignUpAccountReady) {
        _clearFields();
      }
    });
    final google = ref.watch(signInControllerProvider);
    final googleAvailable = ref.watch(googleIdentityServiceProvider) != null;
    final busy = state.isBusy || google.isBusy;
    final googleMessage = googleAvailable ? google.message : null;
    final theme = Theme.of(context);
    final codeOffered = state.mode.takesInvitationCode;
    final underCode = _underCode(
      state,
      SupportedLocales.tagOf(ref.watch(preferencesProvider).locale),
    );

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
                  'Create an account',
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),

                if (state case SignUpAccepted(:final message)) ...[
                  _Panel(message: message, isError: false),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('signUp.done'),
                    onPressed: _goToSignIn,
                    child: const Text('Back to sign in'),
                  ),
                ] else if (state case SignUpAccountReady(:final message)) ...[
                  // UC-48 step 8: the account exists; there is no inbox to
                  // check, so the way on is to sign in (UC-03).
                  _Panel(
                    message: message,
                    isError: false,
                    icon: Icons.check_circle_outline,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('signUp.signInNow'),
                    onPressed: _goToSignIn,
                    child: const Text('Sign in'),
                  ),
                ] else ...[
                  TextField(
                    key: const Key('signUp.name'),
                    controller: _name,
                    autofocus: true,
                    enabled: !busy,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'Name',
                      border: const OutlineInputBorder(),
                      errorText: _errorFor(state, SignUpField.name),
                    ),
                    onChanged: _reset,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('signUp.email'),
                    controller: _email,
                    enabled: !busy,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'Email address',
                      border: const OutlineInputBorder(),
                      errorText: _errorFor(state, SignUpField.email),
                    ),
                    onChanged: _reset,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('signUp.password'),
                    controller: _password,
                    enabled: !busy,
                    obscureText: _obscured,
                    decoration: InputDecoration(
                      labelText: 'Password',
                      helperText: 'At least 8 characters.',
                      border: const OutlineInputBorder(),
                      errorText: _errorFor(state, SignUpField.password),
                      suffixIcon: IconButton(
                        key: const Key('signUp.reveal'),
                        onPressed: () => setState(() => _obscured = !_obscured),
                        icon: Icon(
                          _obscured
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        tooltip: _obscured ? 'Show password' : 'Hide password',
                      ),
                    ),
                    onChanged: _reset,
                    onSubmitted: (_) => busy ? null : _submit(),
                  ),
                  if (codeOffered) ...[
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('signUp.invitationCode'),
                      controller: _code,
                      focusNode: _codeFocus,
                      enabled: !busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: state.mode == SignUpMode.inviteOnly
                            ? 'Invitation code'
                            : 'Invitation code (optional)',
                        border: const OutlineInputBorder(),
                        helperText: underCode.helper,
                        helperMaxLines: 2,
                        errorText: underCode.error,
                        errorMaxLines: 2,
                      ),
                      onChanged: _codeChanged,
                      onSubmitted: (_) => busy ? null : _submit(),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('signUp.submit'),
                    onPressed: busy ? null : _submit,
                    child: state.isBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Create account'),
                  ),

                  if (googleAvailable) ...[
                    const SizedBox(height: 16),
                    const _OrDivider(),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      key: const Key('signUp.google'),
                      onPressed: busy
                          ? null
                          : () => _continueWithGoogle(codeOffered: codeOffered),
                      icon: const Icon(Icons.account_circle_outlined),
                      label: const Text('Continue with Google'),
                    ),
                  ],

                  // A refusal of the code is said under the code field.
                  if (state case SignUpRefused(:final reason, field: null)) ...[
                    const SizedBox(height: 16),
                    _Panel(message: reason, isError: true),
                  ],
                  if (state case SignUpUnreachable(:final reason)) ...[
                    const SizedBox(height: 16),
                    _Panel(
                      message: reason,
                      isError: true,
                      onRetry: busy ? null : _submit,
                    ),
                  ],
                  // Only Google's own failures are this screen's to show; a
                  // refused password on the sign-in screen is not. An
                  // unreachable instance is offered a retry of Google, with
                  // the field's code as the Google button sends it (#159).
                  // Neither retry is offered while either path is in flight,
                  // as the buttons are disabled then: neither path clears the
                  // other's failure, and a retry beside a running request
                  // would send a second one.
                  if (googleMessage case final message?) ...[
                    const SizedBox(height: 16),
                    _Panel(
                      message: message,
                      isError: true,
                      onRetry: busy
                          ? null
                          : switch (google) {
                              SignInUnreachable(
                                attempt: SignInAttempt.google,
                              ) =>
                                () => _continueWithGoogle(
                                  codeOffered: codeOffered,
                                ),
                              _ => null,
                            },
                      retryKey: const Key('signUp.googleRetry'),
                    ),
                  ],

                  const SizedBox(height: 8),
                  TextButton(
                    key: const Key('signUp.signIn'),
                    onPressed: _goToSignIn,
                    child: const Text('Already have an account? Sign in'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.message,
    required this.isError,
    this.onRetry,
    this.retryKey = const Key('signUp.retry'),
    this.icon,
  });

  final String message;
  final bool isError;
  final VoidCallback? onRetry;

  /// Tells this panel's retry from another's, where both are shown.
  final Key retryKey;

  /// In place of the default for [isError].
  final IconData? icon;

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon ??
                    (isError
                        ? Icons.error_outline
                        : Icons.mark_email_read_outlined),
                size: 20,
                color: foreground,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(message, style: TextStyle(color: foreground)),
              ),
            ],
          ),
          if (onRetry != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: retryKey,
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
