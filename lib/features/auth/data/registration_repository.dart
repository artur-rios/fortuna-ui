/// Creating an account with a name, an address and a password (UC-47), with
/// an invitation's code where the instance asks for one (UC-48).
///
/// The API answers a free and a taken address with the same message, and this
/// repository does nothing that could tell them apart — it returns whatever the
/// API said. Only a closed instance, a malformed request or an unreachable one
/// answer differently, and none of those says anything about an address.
///
/// A code that creates the account at once is the one answer that differs on
/// purpose: `201` instead of `202`. That is told by the status, never by the
/// message (`FR-SE-33`), so a reworded message cannot turn a check-your-inbox
/// into an account-ready or back.
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fortuna_api_client/api.dart';
import 'package:meta/meta.dart';

import '../../../core/network/api_client.dart';
import '../../../core/result/result.dart';

/// The longest invitation code the client sends (`FR-SE-32`). A longer one is
/// not a code the instance issued, so it is refused in the form instead.
const maximumInvitationCodeLength = 64;

/// How the instance takes new accounts (`FR-SE-29`).
///
/// The application's own reading of the API's `RegistrationMode`, with
/// [unknown] for a mode this client does not know and for an answer that
/// names none: the form treats both as "the code is optional" (`UC-48 AF-12`).
enum SignUpMode {
  closed,
  inviteOnly,
  openWithInvites,
  openWithoutInvites,
  unknown;

  /// Whether the sign-up form offers the code field, and so sends a code
  /// (`FR-SE-29`): required where only invitations open the instance,
  /// optional where they are one way in or the mode is not known, and
  /// absent where no code is taken at all (`UC-48 AF-10`, `AF-11`).
  bool get takesInvitationCode => switch (this) {
    closed || openWithoutInvites => false,
    inviteOnly || openWithInvites || unknown => true,
  };
}

/// What the API said to an accepted sign-up.
@immutable
final class SignUpAnswer {
  const SignUpAnswer({required this.message, required this.accountCreated});

  /// The API's own message, to be shown as worded (`FR-DA-14`).
  final String message;

  /// Whether the account exists now (`201`, a code created it) rather than
  /// once the address is confirmed (`202`).
  final bool accountCreated;

  @override
  bool operator ==(Object other) =>
      other is SignUpAnswer &&
      other.message == message &&
      other.accountCreated == accountCreated;

  @override
  int get hashCode => Object.hash(message, accountCreated);

  @override
  String toString() =>
      'SignUpAnswer(message: $message, accountCreated: $accountCreated)';
}

/// What the API said of an invitation code before it is used (`FR-SE-31`).
@immutable
final class InvitationCodeCheck {
  const InvitationCodeCheck({required this.valid, this.expiresAt});

  final bool valid;

  /// When a valid code stops working, in UTC; absent for a code that is not
  /// valid.
  final DateTime? expiresAt;

  @override
  bool operator ==(Object other) =>
      other is InvitationCodeCheck &&
      other.valid == valid &&
      other.expiresAt == expiresAt;

  @override
  int get hashCode => Object.hash(valid, expiresAt);

  @override
  String toString() =>
      'InvitationCodeCheck(valid: $valid, expiresAt: $expiresAt)';
}

abstract interface class RegistrationRepository {
  /// Asks the instance to create an account (`UC-47` steps 2-4, `UC-48`).
  ///
  /// The password and the [invitationCode] are passed here and nowhere else:
  /// they are not stored, not logged, and not retained for a retry. The code
  /// is sent as [invitationCodeToSend] makes it: trimmed, and not at all when
  /// blank (`FR-SE-32`).
  Future<Result<SignUpAnswer>> register({
    required String name,
    required String email,
    required String password,
    String? invitationCode,
  });

  /// Reads how the instance takes new accounts (`FR-SE-29`).
  ///
  /// A mode this client does not know, or an answer naming none, is
  /// [SignUpMode.unknown]. A lookup that does not complete is a [Failure],
  /// which the form reads as unknown too: nothing waits on it.
  Future<Result<SignUpMode>> registrationMode();

  /// Asks whether [code] would be accepted, without using it (`FR-SE-31`).
  ///
  /// The code is sent trimmed. A blank one, or one longer than
  /// [maximumInvitationCodeLength] once trimmed, is not sent at all: the
  /// answer is an [FailureKind.invalidInput] failure in the form's own words,
  /// and the address's request budget is not spent on it.
  Future<Result<InvitationCodeCheck>> checkInvitationCode(String code);
}

class HttpRegistrationRepository implements RegistrationRepository {
  HttpRegistrationRepository(this._dio) : _client = AuthClient(_dio);

  factory HttpRegistrationRepository.fromDio(Dio dio) =>
      HttpRegistrationRepository(dio);

  /// For the register call, whose status the generated client does not hand
  /// back.
  final Dio _dio;
  final AuthClient _client;

  @override
  Future<Result<SignUpAnswer>> register({
    required String name,
    required String email,
    required String password,
    String? invitationCode,
  }) async {
    try {
      // Not through the generated client: it reads the body and drops the
      // status, and the status is the whole difference between 201 and 202.
      final response = await _dio.post<Map<String, Object?>>(
        '/api/auth/register',
        data: RegisterThroughApiCommand(
          name: name,
          email: email,
          password: password,
          invitationCode: invitationCodeToSend(invitationCode),
        ).toJson(),
      );

      final body = RegisterThroughApiCommandOutputDataOutput$Response.fromJson(
        response.data ?? const <String, Object?>{},
      );
      final message = (body.messages ?? const <String>[]).join(' ').trim();
      final accountCreated = response.statusCode == 201;

      return Success(
        SignUpAnswer(
          message: message.isNotEmpty
              ? message
              : accountCreated
              ? 'Your account is ready. You can sign in now.'
              : "If this address can be registered, we've sent it an email. "
                    'Follow it, then sign in.',
          accountCreated: accountCreated,
        ),
      );
    } on DioException catch (exception) {
      return failureFromDioException<SignUpAnswer>(exception);
    } on Object catch (error, stackTrace) {
      return failureFromUnreadableAnswer<SignUpAnswer>(error, stackTrace);
    }
  }

  @override
  Future<Result<SignUpMode>> registrationMode() async {
    try {
      final response = await _client.getApiAuthRegistrationMode();

      return Success(switch (response.data?.mode) {
        RegistrationModeKnown(:final value) => switch (value) {
          RegistrationModeValue.closed => SignUpMode.closed,
          RegistrationModeValue.inviteOnly => SignUpMode.inviteOnly,
          RegistrationModeValue.openWithInvites => SignUpMode.openWithInvites,
          RegistrationModeValue.openWithoutInvites =>
            SignUpMode.openWithoutInvites,
        },
        RegistrationModeUnknown() || null => SignUpMode.unknown,
      });
    } on DioException catch (exception) {
      return failureFromDioException<SignUpMode>(exception);
    } on Object catch (error, stackTrace) {
      return failureFromUnreadableAnswer<SignUpMode>(error, stackTrace);
    }
  }

  @override
  Future<Result<InvitationCodeCheck>> checkInvitationCode(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) {
      return const Failure(
        message: 'Enter the code from your invitation.',
        kind: FailureKind.invalidInput,
      );
    }
    if (trimmed.length > maximumInvitationCodeLength) {
      return const Failure(
        message: 'Use the code as it appears in your invitation.',
        kind: FailureKind.invalidInput,
      );
    }

    try {
      final response = await _client.postApiAuthInvitationsCheck(
        body: CheckInvitationCodeThroughApiCommand(code: trimmed),
      );

      final valid = response.data?.valid;
      if (valid == null) {
        // An answer with no verdict is one this client cannot read, so it
        // fails as failureFromUnreadableAnswer makes every other one fail:
        // unreachable, with no message of the API's own to show.
        return const Failure(
          message: 'The instance did not answer the code check.',
          kind: FailureKind.unreachable,
        );
      }

      return Success(
        InvitationCodeCheck(valid: valid, expiresAt: response.data?.expiresAt),
      );
    } on DioException catch (exception) {
      return failureFromDioException<InvitationCodeCheck>(exception);
    } on Object catch (error, stackTrace) {
      return failureFromUnreadableAnswer<InvitationCodeCheck>(
        error,
        stackTrace,
      );
    }
  }
}

/// An invitation code as a sign-up sends it, by password or by Google
/// (`FR-SE-32`, `FR-SE-34`): trimmed, and `null` — absent from the body —
/// when nothing is left of it.
String? invitationCodeToSend(String? code) {
  final trimmed = code?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

final registrationRepositoryProvider = Provider<RegistrationRepository>(
  (ref) => HttpRegistrationRepository.fromDio(ref.watch(dioProvider)),
);
