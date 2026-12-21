/// Completing a two-factor challenge (`UC-04`).
///
/// The challenge itself lives in the session (`ChallengePending`), held in
/// memory only. This controller answers it: a code or a recovery code, a fresh
/// emailed code, or starting over. Nothing here navigates — granting or
/// abandoning the session is what moves the guard.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/clock.dart';
import '../../local_copy/state/held_sign_in.dart';
import '../../local_copy/ui/local_copy_texts.dart';
import '../data/credentials_repository.dart';
import 'grant_session.dart';
import 'sign_in_controller.dart';

/// What an expired challenge leaves the user with (`AF-03`).
const challengeExpired =
    'The sign-in took too long to confirm. Please sign in again.';

/// Where the challenge form is in its work.
@immutable
sealed class ChallengeFormState {
  const ChallengeFormState();

  bool get isBusy => this is ChallengeSubmitting;
}

/// Nothing has been submitted, or a fresh code was sent ([notice]).
@immutable
final class ChallengeReady extends ChallengeFormState {
  const ChallengeReady({this.notice});

  /// `AF-05`: what to tell the user about a fresh emailed code.
  final String? notice;
}

/// The API has not yet answered.
@immutable
final class ChallengeSubmitting extends ChallengeFormState {
  const ChallengeSubmitting();
}

/// `AF-01`: rejected in the form, nothing submitted.
@immutable
final class ChallengeInvalid extends ChallengeFormState {
  const ChallengeInvalid(this.reason);

  final String reason;
}

/// `AF-02`: the API's single message for a wrong, expired or spent code. The
/// challenge stays usable.
@immutable
final class ChallengeRefused extends ChallengeFormState {
  const ChallengeRefused(this.reason);

  final String reason;
}

/// The account that answered is not the one whose copy this device keeps
/// (UC-60 AF-04): the sign-in is held, not granted.
@immutable
final class ChallengeHeldByCopy extends ChallengeFormState {
  const ChallengeHeldByCopy([this.reason = signInHeldByCopy]);

  final String reason;
}

/// The two ways a second factor is supplied.
enum ChallengeAnswer { code, recoveryCode }

/// An authenticator or emailed code: six digits, as Heimdall issues them.
final _code = RegExp(r'^\d{6}$');

/// A recovery code: Crockford base32, 16 characters (8 for older codes), in
/// whatever grouping and case the user typed it.
final _recoveryCode = RegExp(r'^[0-9A-Za-z]{8}([0-9A-Za-z]{8})?$');

final twoFactorChallengeControllerProvider =
    NotifierProvider.autoDispose<
      TwoFactorChallengeController,
      ChallengeFormState
    >(TwoFactorChallengeController.new);

class TwoFactorChallengeController extends Notifier<ChallengeFormState> {
  @override
  ChallengeFormState build() => const ChallengeReady();

  ChallengePending? get _challenge => switch (ref.read(sessionProvider)) {
    final ChallengePending pending => pending,
    _ => null,
  };

  /// Submits [value] as [answer] against the outstanding challenge (main flow
  /// steps 2–5).
  Future<void> submit(String value, {required ChallengeAnswer answer}) async {
    final challenge = _challenge;
    if (challenge == null || state.isBusy) return;
    if (_expireIfDue(challenge)) return;

    final trimmed = value.trim();
    final compact = trimmed.replaceAll(RegExp(r'[\s-]'), '');
    final problem = switch (answer) {
      ChallengeAnswer.code when trimmed.isEmpty => 'Enter the code.',
      ChallengeAnswer.code when !_code.hasMatch(trimmed) =>
        'The code is the six digits your app or email shows.',
      ChallengeAnswer.recoveryCode when compact.isEmpty =>
        'Enter a recovery code.',
      ChallengeAnswer.recoveryCode when !_recoveryCode.hasMatch(compact) =>
        'Use a recovery code as it was given to you.',
      _ => null,
    };
    if (problem != null) {
      state = ChallengeInvalid(problem);
      return;
    }

    state = const ChallengeSubmitting();
    final result = await ref
        .read(credentialsRepositoryProvider)
        .verifyTwoFactor(
          challengeToken: challenge.challengeToken,
          code: answer == ChallengeAnswer.code ? trimmed : null,
          recoveryCode: answer == ChallengeAnswer.recoveryCode ? trimmed : null,
        );
    if (!ref.mounted) return;

    switch (result) {
      // AF-02: one message for wrong, expired and spent, as the API worded it.
      // The challenge is left as it was, usable until it expires.
      case Failure<SignInGranted>(:final message):
        state = ChallengeRefused(message);
      case Success<SignInGranted>(:final value):
        // Step 5: the session replaces the challenge, which is thereby
        // discarded, and the guard routes onward.
        final granted = await grantOrHold(ref, value.token);
        if (!ref.mounted) return;
        state = switch (granted) {
          GrantGranted() => state,
          GrantHeld() => const ChallengeHeldByCopy(),
          GrantRefused() => const ChallengeRefused(unreadableSession),
        };
    }
  }

  /// Asks for a fresh emailed code (`AF-05`).
  Future<void> resend() async {
    final challenge = _challenge;
    if (challenge == null || state.isBusy) return;
    if (_expireIfDue(challenge)) return;

    state = const ChallengeSubmitting();
    final result = await ref
        .read(credentialsRepositoryProvider)
        .resendChallengeCode(challengeToken: challenge.challengeToken);
    if (!ref.mounted) return;

    state = switch (result) {
      Success<String>(:final value) => ChallengeReady(notice: value),
      Failure<String>(:final message) => ChallengeRefused(message),
    };
  }

  /// Discards the challenge once it has expired (`AF-03`), returning whether
  /// it had.
  bool expireIfDue() {
    final challenge = _challenge;
    return challenge != null && _expireIfDue(challenge);
  }

  bool _expireIfDue(ChallengePending challenge) {
    if (!challenge.hasExpired(now: ref.now())) return false;
    ref
        .read(sessionProvider.notifier)
        .challengeAbandoned(reason: challengeExpired);
    return true;
  }

  /// Abandons the challenge: sign-in restarts (postcondition).
  void startOver() => ref.read(sessionProvider.notifier).challengeAbandoned();
}
