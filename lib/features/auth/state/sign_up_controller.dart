/// The sign-up form's decision-making (UC-47), and signing up by invitation
/// (UC-48).
///
/// The same two rules as sign-in: the password is never held — it arrives as
/// an argument, goes to the repository and is gone — and the API's answer is
/// never interpreted. A free and a taken address get the same reply from the
/// API, and this controller shows that reply as it came.
///
/// The invitation code follows the password's rule (`FR-SE-35`): it arrives as
/// an argument and is never part of the state. The state carries what was
/// learnt about it — the check's outcome — and the controller remembers only
/// a fingerprint of the last code it checked, so that the same code is not
/// checked twice against the address's shared budget of requests — unless
/// its check could not complete, and said nothing of the code.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:meta/meta.dart';

import '../../../core/network/api_client.dart';
import '../../../core/result/result.dart';
import '../data/registration_repository.dart';
import 'sign_in_controller.dart';

/// Which field a refusal is about, so it can be shown under it.
enum SignUpField { name, email, password, invitationCode }

/// What is known of the invitation code in the field (`FR-SE-31`).
///
/// Never blocking: whatever it says, the form can be submitted, and the API
/// decides then (`UC-48 AF-04`).
@immutable
sealed class InvitationCodeStatus {
  const InvitationCodeStatus();

  /// The text to show under the code field, or `null` when there is nothing
  /// to say. [locale] is an `intl` tag such as `en_US`, as
  /// `SupportedLocales.tagOf` gives it.
  String? messageIn(String locale) => switch (this) {
    InvitationCodeUnchecked() || InvitationCodeChecking() => null,
    // The application's date-and-time format for an instant, as the audit
    // trail and the import jobs show one: the reader's own day and hour.
    InvitationCodeValid(:final expiresAt) =>
      'This code is valid until '
          '${DateFormat.yMMMd(locale).add_Hm().format(expiresAt.toLocal())}.',
    // The API sends no message with this answer; this is its wording for a
    // refused code (`UC-48` step 4).
    InvitationCodeInvalid() => 'This invitation code is not valid.',
    InvitationCodeUnreachable(:final reason) => reason,
  };
}

/// No code has been checked, or the field holds none worth checking.
@immutable
final class InvitationCodeUnchecked extends InvitationCodeStatus {
  const InvitationCodeUnchecked();
}

/// The check has not yet answered.
@immutable
final class InvitationCodeChecking extends InvitationCodeStatus {
  const InvitationCodeChecking();
}

/// The API would accept the code, until [expiresAt].
@immutable
final class InvitationCodeValid extends InvitationCodeStatus {
  const InvitationCodeValid(this.expiresAt);

  /// In UTC, as the API reports it.
  final DateTime expiresAt;
}

/// The API answered that the code is not valid.
@immutable
final class InvitationCodeInvalid extends InvitationCodeStatus {
  const InvitationCodeInvalid();
}

/// The check could not be completed (`UC-48 AF-04`): [reason] is the API's
/// message where its answer carried one, and otherwise the application's
/// usual text for an instance that could not be reached.
@immutable
final class InvitationCodeUnreachable extends InvitationCodeStatus {
  const InvitationCodeUnreachable(this.reason);

  final String reason;
}

/// Where the sign-up form is in its work.
///
/// Every state also carries the instance's registration [mode] and the
/// [codeStatus] of the code field, which live beside the form's progress
/// rather than replacing it.
@immutable
sealed class SignUpState {
  const SignUpState({
    this.mode = SignUpMode.unknown,
    this.codeStatus = const InvitationCodeUnchecked(),
  });

  /// How the instance takes new accounts: [SignUpMode.unknown] until the
  /// lookup answers, and for good when it fails (`UC-48 AF-12`).
  final SignUpMode mode;

  final InvitationCodeStatus codeStatus;

  bool get isBusy => this is SignUpSubmitting;

  /// The text to show, or `null` when there is nothing to say.
  String? get message => switch (this) {
    SignUpInvalid(:final reason) => reason,
    SignUpRefused(:final reason) => reason,
    SignUpUnreachable(:final reason) => reason,
    SignUpAccepted(:final message) => message,
    SignUpAccountReady(:final message) => message,
    SignUpReady() || SignUpSubmitting() => null,
  };

  /// This state, with [mode] and [codeStatus] in place of its own.
  SignUpState _carrying({
    required SignUpMode mode,
    required InvitationCodeStatus codeStatus,
  }) => switch (this) {
    SignUpReady() => SignUpReady(mode: mode, codeStatus: codeStatus),
    SignUpSubmitting() => SignUpSubmitting(mode: mode, codeStatus: codeStatus),
    SignUpInvalid(:final field, :final reason) => SignUpInvalid(
      field,
      reason,
      mode: mode,
      codeStatus: codeStatus,
    ),
    SignUpRefused(:final reason, :final field) => SignUpRefused(
      reason,
      field: field,
      mode: mode,
      codeStatus: codeStatus,
    ),
    SignUpUnreachable(:final reason) => SignUpUnreachable(
      reason,
      mode: mode,
      codeStatus: codeStatus,
    ),
    SignUpAccepted(:final message) => SignUpAccepted(
      message,
      mode: mode,
      codeStatus: codeStatus,
    ),
    SignUpAccountReady(:final message) => SignUpAccountReady(
      message,
      mode: mode,
      codeStatus: codeStatus,
    ),
  };
}

/// Nothing has been submitted.
@immutable
final class SignUpReady extends SignUpState {
  const SignUpReady({super.mode, super.codeStatus});
}

/// The API has not yet answered.
@immutable
final class SignUpSubmitting extends SignUpState {
  const SignUpSubmitting({super.mode, super.codeStatus});
}

/// `AF-01` (UC-47), `AF-02`, `AF-03` (UC-48): rejected in the form, nothing
/// submitted.
@immutable
final class SignUpInvalid extends SignUpState {
  const SignUpInvalid(this.field, this.reason, {super.mode, super.codeStatus});

  final SignUpField field;
  final String reason;
}

/// `AF-02`, `AF-03`: the API refused, and its message is what is shown.
///
/// [field] is [SignUpField.invitationCode] where the API refused a sign-up
/// that carried a code as invalid (`400`, `UC-48 AF-05`), so the message is
/// shown under the code; otherwise `null`.
@immutable
final class SignUpRefused extends SignUpState {
  const SignUpRefused(this.reason, {this.field, super.mode, super.codeStatus});

  final String reason;
  final SignUpField? field;
}

/// `AF-04`: the instance, or the identity service behind it, could not be
/// reached. A retry is offered.
@immutable
final class SignUpUnreachable extends SignUpState {
  const SignUpUnreachable(this.reason, {super.mode, super.codeStatus});

  final String reason;
}

/// The API accepted the request (`202`). Whether an account was created is
/// not something this client is told (`AF-02`).
@immutable
final class SignUpAccepted extends SignUpState {
  const SignUpAccepted(this.message, {super.mode, super.codeStatus});

  @override
  final String message;
}

/// The API created the account at once (`201`, `UC-48` step 8): the user can
/// sign in now. Told from [SignUpAccepted] by the status, never by the message
/// (`FR-SE-33`).
@immutable
final class SignUpAccountReady extends SignUpState {
  const SignUpAccountReady(this.message, {super.mode, super.codeStatus});

  @override
  final String message;
}

final signUpControllerProvider =
    NotifierProvider<SignUpController, SignUpState>(SignUpController.new);

class SignUpController extends Notifier<SignUpState> {
  /// Heimdall's limits (UC-47). Feedback only; the API decides.
  static const maximumNameLength = 200;
  static const maximumEmailLength = 256;
  static const minimumPasswordLength = 8;

  /// A fingerprint of the last code sent to the check, so the same code is
  /// not sent again (the budget is shared with the sign-up itself) while the
  /// check is in flight or once the API has answered for it; cleared when
  /// the check fails. Not the code: that is held nowhere (`FR-SE-35`).
  int? _checkedCode;

  /// Counts the checks, so an answer overtaken by a later check is dropped.
  int _checks = 0;

  /// The visit this controller is on: a new one each time it is built, as
  /// the screen rebuilds it for every visit. An answer that arrives for an
  /// earlier visit is dropped. `ref.mounted` cannot tell: the notifier and
  /// its `ref` outlive a rebuild, and only a disposal unmounts them.
  Object _visit = Object();

  @override
  SignUpState build() {
    _checkedCode = null;
    _checks = 0;
    _visit = Object();
    return const SignUpReady();
  }

  /// Whether [visit] is still the visit under way.
  bool _isOn(Object visit) => ref.mounted && identical(visit, _visit);

  /// Starts a visit to the sign-up screen (`UC-48` steps 2-4).
  ///
  /// Reads the registration mode once — call this once per visit, on a fresh
  /// controller — and never holds the form for it: the form works in
  /// [SignUpMode.unknown] meanwhile, and stays in it if the lookup fails.
  /// Once the lookup has answered or failed, [initialCode], the code from the
  /// invitation's link, is checked once, unless the mode takes no code or a
  /// code has been checked in the meantime.
  ///
  /// [visiting] says whether the visit is still under way — the screen
  /// passes whether it is still shown. A visit left, or started afresh,
  /// before the lookup answers does nothing more: the link's code is not
  /// sent from a screen that has gone, against the address's shared budget.
  Future<void> start({String? initialCode, bool Function()? visiting}) async {
    final visit = _visit;
    final result = await ref
        .read(registrationRepositoryProvider)
        .registrationMode();
    if (!_isOn(visit) || !(visiting?.call() ?? true)) return;

    state = state._carrying(
      mode: switch (result) {
        Success(:final value) => value,
        // A lookup that fails, or an answer that cannot be read, is a mode
        // this client does not know (`UC-48 AF-12`).
        Failure() => SignUpMode.unknown,
      },
      codeStatus: state.codeStatus,
    );

    // A code checked meanwhile — typed while the lookup was pending, and the
    // field left — is what the field now holds; the link's code is not.
    if (initialCode != null && _checks == 0) await checkCode(initialCode);
  }

  /// Checks [code] with the API without using it (`FR-SE-31`): on load for
  /// the link's code, and when the field is left with a changed value —
  /// never per keystroke.
  ///
  /// Sends nothing where the mode takes no code, for a blank code or one
  /// longer than an instance ever issues (the outcome of an earlier code is
  /// cleared then, as no longer about the field), and for the code checked
  /// last, whose answer stands. A check that could not complete — refused
  /// for the budget, unavailable, unreachable — said nothing of the code,
  /// so that code can be sent again.
  Future<void> checkCode(String code) async {
    if (!state.mode.takesInvitationCode) return;

    final trimmed = code.trim();
    if (trimmed.isEmpty || trimmed.length > maximumInvitationCodeLength) {
      _checkedCode = null;
      _checks++;
      _showCode(const InvitationCodeUnchecked());
      return;
    }

    final fingerprint = trimmed.hashCode;
    if (fingerprint == _checkedCode) return;
    _checkedCode = fingerprint;
    final check = ++_checks;
    final visit = _visit;

    _showCode(const InvitationCodeChecking());

    final result = await ref
        .read(registrationRepositoryProvider)
        .checkInvitationCode(trimmed);
    if (!_isOn(visit) || check != _checks) return;

    if (result is Failure) _checkedCode = null;
    _showCode(switch (result) {
      Success(value: InvitationCodeCheck(valid: false)) =>
        const InvitationCodeInvalid(),
      Success(value: InvitationCodeCheck(:final expiresAt?)) =>
        InvitationCodeValid(expiresAt),
      // A valid code with no expiry is not an answer this client can
      // present; it is taken as a check that did not complete.
      Success() || Failure(kind: FailureKind.unreachable) =>
        const InvitationCodeUnreachable(instanceUnreachableMessage),
      // A 429 or a 503: the API's own reason, as worded.
      Failure(:final message) => InvitationCodeUnreachable(message),
    });
  }

  /// Clears a refusal, so a correction is not masked by the complaint about
  /// what it corrected. An accepted request stays accepted.
  void reset() {
    if (state is SignUpInvalid ||
        state is SignUpRefused ||
        state is SignUpUnreachable) {
      _show(const SignUpReady());
    }
  }

  Future<void> submit({
    required String name,
    required String email,
    required String password,
    String? invitationCode,
  }) async {
    final trimmedName = name.trim();

    // AF-01 — before anything is submitted.
    if (trimmedName.isEmpty) {
      _show(const SignUpInvalid(SignUpField.name, 'Enter your name.'));
      return;
    }
    if (trimmedName.length > maximumNameLength) {
      _show(
        const SignUpInvalid(
          SignUpField.name,
          'Use a name of $maximumNameLength characters or fewer.',
        ),
      );
      return;
    }
    if (!SignInController.isPlausibleEmail(email)) {
      _show(
        const SignUpInvalid(
          SignUpField.email,
          'Enter the email address you want to sign in with.',
        ),
      );
      return;
    }
    if (email.trim().length > maximumEmailLength) {
      _show(
        const SignUpInvalid(
          SignUpField.email,
          'Use an email address of $maximumEmailLength characters or fewer.',
        ),
      );
      return;
    }
    if (password.length < minimumPasswordLength) {
      _show(
        const SignUpInvalid(
          SignUpField.password,
          'Use a password of at least $minimumPasswordLength characters.',
        ),
      );
      return;
    }

    // UC-48: a code is sent only where the field is offered, trimmed and not
    // blank (FR-SE-32). Closed and open-without-invitations take none
    // (AF-10, AF-11); an unknown mode takes one if given (AF-12).
    final code = state.mode.takesInvitationCode
        ? invitationCodeToSend(invitationCode)
        : null;
    if (code == null && state.mode == SignUpMode.inviteOnly) {
      _show(
        const SignUpInvalid(
          SignUpField.invitationCode,
          'Enter the code from your invitation.',
        ),
      );
      return;
    }
    if (code != null && code.length > maximumInvitationCodeLength) {
      _show(
        const SignUpInvalid(
          SignUpField.invitationCode,
          'Use the code as it appears in your invitation.',
        ),
      );
      return;
    }

    _show(const SignUpSubmitting());
    final visit = _visit;

    final result = await ref
        .read(registrationRepositoryProvider)
        .register(
          name: trimmedName,
          email: email.trim(),
          password: password,
          invitationCode: code,
        );
    if (!_isOn(visit)) return;

    _show(switch (result) {
      // FR-SE-33: the status decides, never the message.
      Success(:final value) when value.accountCreated => SignUpAccountReady(
        value.message,
      ),
      Success(:final value) => SignUpAccepted(value.message),
      // A 503 is Heimdall being down behind a reachable instance — as worth
      // retrying as an instance that did not answer at all.
      Failure(:final message, kind: FailureKind.unreachable) ||
      Failure(
        :final message,
        kind: FailureKind.serverError,
      ) => SignUpUnreachable(message),
      // UC-48 AF-05: any 400 to a sign-up with a code is about the code.
      Failure(:final message, kind: FailureKind.invalidInput)
          when code != null =>
        SignUpRefused(message, field: SignUpField.invitationCode),
      Failure(:final message) => SignUpRefused(message),
    });
  }

  /// Moves the form to [next], keeping the mode and the code's outcome.
  void _show(SignUpState next) =>
      state = next._carrying(mode: state.mode, codeStatus: state.codeStatus);

  /// Puts [status] in place of the code's outcome, keeping the form where it
  /// is.
  void _showCode(InvitationCodeStatus status) =>
      state = state._carrying(mode: state.mode, codeStatus: status);
}
