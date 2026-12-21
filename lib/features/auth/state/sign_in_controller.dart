/// The sign-in screen's decision-making (UC-03).
///
/// Two rules shape this file, and both are about what is *not* here.
///
/// The credential is never held. It arrives as an argument, goes to the
/// repository, and is gone — nothing stores it, and nothing retains it for a
/// retry after a lost connection (`AF-04`, `AF-05`).
///
/// The rejection is never interpreted. `FR-SE-23` asks that an unknown account
/// and a wrong password stay indistinguishable, and the only way to guarantee
/// that is to show whatever the API said and never branch on it.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/token_claims.dart';
import '../../local_copy/state/held_sign_in.dart';
import '../../local_copy/ui/local_copy_texts.dart';
import '../data/credentials_repository.dart';
import '../data/google_identity.dart';
import '../data/registration_repository.dart'
    show invitationCodeToSend, maximumInvitationCodeLength;

/// Where the sign-in form is in its work.
@immutable
sealed class SignInFormState {
  const SignInFormState();

  bool get isBusy => this is SignInSubmitting;

  /// The reason to show, or `null` when there is nothing to say.
  String? get message => switch (this) {
    SignInInvalid(:final reason) => reason,
    SignInRefused(:final reason) => reason,
    SignInHeldByCopy(:final reason) => reason,
    SignInUnreachable(:final reason) => reason,
    SignInNeedsVerification(:final reason) => reason,
    SignInReady() || SignInSubmitting() || SignInDone() => null,
  };
}

/// Nothing has been submitted.
@immutable
final class SignInReady extends SignInFormState {
  const SignInReady();
}

/// The API has not yet answered.
@immutable
final class SignInSubmitting extends SignInFormState {
  const SignInSubmitting();
}

/// `AF-01`: rejected in the form, nothing submitted.
@immutable
final class SignInInvalid extends SignInFormState {
  const SignInInvalid(this.reason);

  final String reason;
}

/// `AF-02`: the API refused, and its single message is what is shown.
@immutable
final class SignInRefused extends SignInFormState {
  const SignInRefused(this.reason);

  final String reason;
}

/// The account that signed in is not the one whose copy this device keeps
/// (UC-60 AF-04): the sign-in is held, not granted.
@immutable
final class SignInHeldByCopy extends SignInFormState {
  const SignInHeldByCopy([this.reason = signInHeldByCopy]);

  final String reason;
}

/// Which way of signing in an attempt took, so that a retry repeats it.
enum SignInAttempt {
  /// The email address and password of the form (`UC-03`).
  password,

  /// Google's ID token, exchanged with the API (`UC-05`).
  google,
}

/// `AF-04` (`UC-03`), `AF-06` (`UC-05`): the instance could not be reached,
/// and a retry is offered.
///
/// [attempt] is what the retry repeats, and all it says: not the credential,
/// not Google's token, not the invitation code. A password retry submits
/// what the form holds then; a Google retry asks Google again (`#159`).
@immutable
final class SignInUnreachable extends SignInFormState {
  const SignInUnreachable(this.reason, this.attempt);

  final String reason;
  final SignInAttempt attempt;
}

/// `AF-06` (`UC-03`): the API refused because the address is unverified.
@immutable
final class SignInNeedsVerification extends SignInFormState {
  const SignInNeedsVerification(this.reason);

  final String reason;
}

/// The API answered; the session or the challenge is now held.
@immutable
final class SignInDone extends SignInFormState {
  const SignInDone();
}

final signInControllerProvider =
    NotifierProvider<SignInController, SignInFormState>(SignInController.new);

class SignInController extends Notifier<SignInFormState> {
  @override
  SignInFormState build() => const SignInReady();

  /// Clears any message, so a correction is not masked by the complaint about
  /// what it corrected.
  void reset() {
    if (state is! SignInReady && state is! SignInSubmitting) {
      state = const SignInReady();
    }
  }

  /// Whether [email] looks like an address worth submitting.
  ///
  /// Deliberately permissive: this is feedback, not authority. The API decides
  /// what an acceptable address is (`FR-DA-15`), and a client that refuses one
  /// the API would have accepted is a client that locks a user out of their own
  /// account.
  static bool isPlausibleEmail(String email) {
    final trimmed = email.trim();
    final at = trimmed.indexOf('@');

    return at > 0 &&
        at == trimmed.lastIndexOf('@') &&
        at < trimmed.length - 1 &&
        !trimmed.contains(' ');
  }

  Future<void> submit({required String email, required String password}) async {
    // AF-01 — before anything is submitted.
    if (!isPlausibleEmail(email)) {
      state = const SignInInvalid('Enter the email address for your account.');
      return;
    }
    if (password.isEmpty) {
      state = const SignInInvalid('Enter your password.');
      return;
    }

    state = const SignInSubmitting();
    ref.read(sessionProvider.notifier).beginAuthentication();

    final result = await ref
        .read(credentialsRepositoryProvider)
        .signIn(email: email.trim(), password: password);

    switch (result) {
      case Failure<SignInOutcome>(:final message, :final kind):
        // The session returns to signed out on every failure: an Authenticating
        // state left behind would be a spinner nobody clears.
        ref.read(sessionProvider.notifier).challengeAbandoned();

        state = switch (kind) {
          // AF-04. The credential is not kept for the retry — the user types it
          // again, which is the price of not holding a password in memory.
          FailureKind.unreachable => SignInUnreachable(
            message,
            SignInAttempt.password,
          ),
          // AF-06. Presented as the API worded it, with the verification path
          // offered alongside rather than instead.
          FailureKind.forbidden => SignInNeedsVerification(message),
          // AF-02, and everything else. One message, no classification.
          _ => SignInRefused(message),
        };

      case Success<SignInOutcome>(:final value):
        switch (value) {
          // AF-03: a challenge grants nothing; UC-04 takes it from here.
          case SignInChallenged(
            :final challengeToken,
            :final methods,
            :final expiresAt,
          ):
            ref
                .read(sessionProvider.notifier)
                .challenge(
                  ChallengePending(
                    challengeToken: challengeToken,
                    methods: methods,
                    expiresAt: expiresAt,
                  ),
                );
            state = const SignInDone();

          case SignInGranted(:final token):
            // Only a session that was actually granted ends the form. A token
            // this client cannot read leaves the refusal _grant set standing.
            if (await _grant(token)) state = const SignInDone();
        }
    }
  }

  /// Signs in with Google (`UC-05`).
  ///
  /// Only ever called where the option was offered, which is only where this
  /// build carries a client id (`AF-04`).
  ///
  /// From the sign-up screen, [invitationCode] is the code field's, sent
  /// along under the form's rules (`UC-48 AF-07`, `FR-SE-34`): trimmed, not at
  /// all when blank, and refused here, before Google is asked, when longer
  /// than an instance ever issues. A missing code is not refused: a Google
  /// user who already has an account signs in without one, and the API says
  /// so itself where a first sign-in needs one (`UC-48 AF-09`). Like the
  /// password, the code is an argument only and is held nowhere.
  Future<void> signInWithGoogle({String? invitationCode}) async {
    final google = ref.read(googleIdentityServiceProvider);
    if (google == null) return;

    final code = invitationCodeToSend(invitationCode);
    // A guard: the sign-up screen refuses such a code first, and sign-in
    // sends none.
    if (code != null && code.length > maximumInvitationCodeLength) {
      state = const SignInInvalid(
        'Use the code as it appears in your invitation.',
      );
      return;
    }

    state = const SignInSubmitting();

    final outcome = await google.obtainIdToken();

    switch (outcome) {
      // AF-01. Nothing changed, and nothing is presented as a failure: closing
      // the sheet is a decision, not an error.
      case GoogleIdentityCancelled():
        state = const SignInReady();
        return;

      // AF-02. Reported, with the credential path still on the screen beneath.
      case GoogleIdentityUnavailable(:final reason):
        state = SignInRefused(reason);
        return;

      case GoogleIdentityObtained(:final idToken):
        ref.read(sessionProvider.notifier).beginAuthentication();

        final result = await ref
            .read(credentialsRepositoryProvider)
            .exchangeGoogleIdToken(idToken, invitationCode: code);

        switch (result) {
          // AF-03 and AF-05: the API's own reason, unaltered. AF-06: an
          // instance out of reach is offered a retry, of Google and not of
          // the password form beside it. Neither the token nor the code is
          // kept for it: the retry asks Google again.
          case Failure<SignInGranted>(:final message, :final kind):
            ref.read(sessionProvider.notifier).challengeAbandoned();
            state = kind == FailureKind.unreachable
                ? SignInUnreachable(message, SignInAttempt.google)
                : SignInRefused(message);

          case Success<SignInGranted>(:final value):
            if (await _grant(value.token)) state = const SignInDone();
        }
    }
  }

  /// Turns a token into the session the guard reads.
  ///
  /// Returns whether a session was granted.
  Future<bool> _grant(String token) async {
    if (await grantSession(ref, token)) return true;

    state = isHeldByCopy(ref, token)
        ? const SignInHeldByCopy()
        : const SignInRefused(unreadableSession);
    return false;
  }
}

/// What a session this application cannot read is refused with.
const unreadableSession =
    'The instance issued a session this application could not read.';

/// Whether [grantSession] held [token] rather than refusing it.
bool isHeldByCopy(Ref ref, String token) =>
    ref.read(heldSignInProvider)?.token == token;

/// Turns a granted [token] into the session the guard reads, for every way in
/// (`UC-03`, `UC-04`, `UC-05`). Returns whether a session was granted; a token
/// this client cannot read is one it could not act on even if the API meant
/// well by it, so it ends the attempt signed out.
///
/// Where this device keeps a copy, a token of another subject is held in
/// memory instead and the attempt ends (`UC-60 AF-04`, `FR-SE-36`): the copy's
/// session is given back, and nothing is stored.
///
/// [holder] is the held sign-in's own controller when it is the one asking:
/// a provider cannot read itself.
Future<bool> grantSession(
  Ref ref,
  String token, {
  HeldSignInController? holder,
}) async {
  final HeldSignInController held =
      holder ?? ref.read(heldSignInProvider.notifier);
  final claims = TokenClaims.tryParse(token);

  if (claims == null) {
    ref.read(sessionProvider.notifier).challengeAbandoned();
    return false;
  }

  final instance = ref.read(instanceConfigProvider);
  if (instance.holdsLocalCopy &&
      claims.subject != instance.localCopy!.subject) {
    held.hold(HeldSignIn(token: token, subject: claims.subject));
    ref.read(sessionProvider.notifier).challengeAbandoned();
    return false;
  }

  await ref
      .read(sessionProvider.notifier)
      .grant(
        token: token,
        session: SignedIn(
          role: claims.role,
          // The mode is the installation's, as UC-01 resolved it.
          mode: instance.mode,
          subjectReference: claims.subject,
        ),
      );
  held.drop();

  return true;
}
