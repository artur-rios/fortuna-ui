import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/auth/data/registration_repository.dart';

import '../../support/api_stub.dart';

HttpRegistrationRepository _repository(ApiStub stub) =>
    HttpRegistrationRepository.fromDio(stub.dio);

Future<Result<SignUpAnswer>> _register(
  ApiStub stub, {
  String? invitationCode,
}) => _repository(stub).register(
  name: 'New Person',
  email: 'new@example.com',
  password: 'a-long-secret',
  invitationCode: invitationCode,
);

const _accountReady = 'Your account is ready. You can sign in now.';

void main() {
  group('HttpRegistrationRepository.register', () {
    test('Given the API accepts '
        'When registering '
        'Then its own message is returned and the request is the documented shape', () async {
      final stub = ApiStub.data(
        <String, Object?>{},
        status: 202,
        messages: ['Check your email.'],
      );

      final result = await _register(stub);

      expect(
        result,
        const Success(
          SignUpAnswer(message: 'Check your email.', accountCreated: false),
        ),
      );
      expect(stub.request.path, '/api/auth/register');
      expect(stub.request.method, 'POST');
      expect(stub.body, {
        'name': 'New Person',
        'email': 'new@example.com',
        'password': 'a-long-secret',
      });
    });

    test('Given the API accepts with no message '
        'When registering '
        "Then the API's own wording is the fallback", () async {
      final stub = ApiStub.data(<String, Object?>{}, status: 202);

      final result = await _register(stub);

      expect(
        result,
        const Success(
          SignUpAnswer(
            message:
                "If this address can be registered, we've sent it an email. "
                'Follow it, then sign in.',
            accountCreated: false,
          ),
        ),
      );
    });

    test('Given a code that creates the account '
        'When the API answers 201 '
        'Then the account is reported created with its message '
        '(UC-48 main flow, FR-SE-33)', () async {
      final stub = ApiStub.data(
        <String, Object?>{},
        status: 201,
        messages: [_accountReady],
      );

      final result = await _register(stub, invitationCode: 'ABCD-1234');

      expect(
        result,
        const Success(
          SignUpAnswer(message: _accountReady, accountCreated: true),
        ),
      );
    });

    test('Given the API answers 201 with a message of its own '
        'When registering '
        'Then the account is created and that message is shown as worded, '
        'the status deciding, not the text', () async {
      final stub = ApiStub.data(
        <String, Object?>{},
        status: 201,
        messages: ['Check your email.'],
      );

      final result = await _register(stub, invitationCode: 'ABCD-1234');

      expect(
        result,
        const Success(
          SignUpAnswer(message: 'Check your email.', accountCreated: true),
        ),
      );
    });

    test('Given the API answers 201 with no message '
        'When registering '
        "Then the API's account-ready wording is the fallback", () async {
      final stub = ApiStub.data(<String, Object?>{}, status: 201);

      final result = await _register(stub, invitationCode: 'ABCD-1234');

      expect(
        result,
        const Success(
          SignUpAnswer(message: _accountReady, accountCreated: true),
        ),
      );
    });

    test('Given a code with spaces around it '
        'When registering '
        'Then the code is sent trimmed (FR-SE-32)', () async {
      final stub = ApiStub.data(<String, Object?>{}, status: 201);

      await _register(stub, invitationCode: '  ABCD-1234 \t');

      expect(stub.body, {
        'name': 'New Person',
        'email': 'new@example.com',
        'password': 'a-long-secret',
        'invitationCode': 'ABCD-1234',
      });
    });

    for (final code in [null, '', '   ']) {
      test('Given the code ${code == null ? 'is absent' : "'$code'"} '
          'When registering '
          'Then no invitationCode is in the body at all', () async {
        final stub = ApiStub.data(<String, Object?>{}, status: 202);

        await _register(stub, invitationCode: code);

        expect(stub.body, isA<Map<String, Object?>>());
        expect(
          (stub.body! as Map<String, Object?>).containsKey('invitationCode'),
          isFalse,
        );
      });
    }

    for (final (status, reason, kind) in [
      (400, 'This invitation code is not valid.', FailureKind.invalidInput),
      (
        403,
        'This scope accepts registrations by invitation only.',
        FailureKind.forbidden,
      ),
      (
        409,
        'This address already has an account. Sign in instead.',
        FailureKind.conflict,
      ),
    ]) {
      test('Given the API refuses with $status '
          'When registering '
          "Then the failure carries the API's message as worded", () async {
        final stub = ApiStub((_) => refusal(status, [reason]));

        final result = await _register(stub, invitationCode: 'ABCD-1234');

        expect(result, Failure<SignUpAnswer>(message: reason, kind: kind));
      });
    }

    test('Given the scope is closed '
        'When registering '
        'Then the API reason is returned as forbidden', () async {
      final stub = ApiStub(
        (_) => refusal(403, ['This instance is not accepting new accounts.']),
      );

      final result = await _register(stub);

      expect(
        result,
        const Failure<SignUpAnswer>(
          message: 'This instance is not accepting new accounts.',
          kind: FailureKind.forbidden,
        ),
      );
    });

    test('Given Heimdall is down '
        'When registering '
        'Then a server error carrying the API reason is returned', () async {
      final stub = ApiStub(
        (_) =>
            refusal(503, ['The identity service is temporarily unavailable.']),
      );

      final result = await _register(stub);

      expect(
        result,
        const Failure<SignUpAnswer>(
          message: 'The identity service is temporarily unavailable.',
          kind: FailureKind.serverError,
        ),
      );
    });

    test('Given an instance that cannot be reached '
        'When registering '
        'Then it is a failure saying so', () async {
      final result = await _register(ApiStub.unreachable());

      expect(
        result,
        const Failure<SignUpAnswer>(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );
    });

    test('Given an answer the contract does not describe '
        'When registering '
        'Then it is a failure, not a crash', () async {
      final stub = ApiStub.json(201, {'unexpected': true});

      final result = await _register(stub, invitationCode: 'ABCD-1234');

      expect(result, isA<Failure<SignUpAnswer>>());
    });
  });

  group('HttpRegistrationRepository.registrationMode', () {
    for (final (wire, mode) in [
      ('Closed', SignUpMode.closed),
      ('InviteOnly', SignUpMode.inviteOnly),
      ('OpenWithInvites', SignUpMode.openWithInvites),
      ('OpenWithoutInvites', SignUpMode.openWithoutInvites),
    ]) {
      test('Given the API answers $wire '
          'When the mode is read '
          'Then it is ${mode.name} (FR-SE-29)', () async {
        final stub = ApiStub.data({'mode': wire});

        final result = await _repository(stub).registrationMode();

        expect(result, Success(mode));
        expect(stub.request.method, 'GET');
        expect(stub.request.path, '/api/auth/registration-mode');
      });
    }

    test('Given the API answers a mode this client does not know '
        'When the mode is read '
        'Then it is unknown (UC-48 AF-12)', () async {
      final stub = ApiStub.data({'mode': 'ByReferral'});

      final result = await _repository(stub).registrationMode();

      expect(result, const Success(SignUpMode.unknown));
    });

    for (final data in [null, <String, Object?>{}]) {
      test('Given an answer with ${data == null ? 'no data' : 'no mode'} '
          'When the mode is read '
          'Then it is unknown (UC-48 AF-12)', () async {
        final stub = ApiStub.data(data);

        final result = await _repository(stub).registrationMode();

        expect(result, const Success(SignUpMode.unknown));
      });
    }

    test('Given the instance answers 503 '
        'When the mode is read '
        "Then the failure carries the API's message", () async {
      final stub = ApiStub(
        (_) =>
            refusal(503, ['The identity service is temporarily unavailable.']),
      );

      final result = await _repository(stub).registrationMode();

      expect(
        result,
        const Failure<SignUpMode>(
          message: 'The identity service is temporarily unavailable.',
          kind: FailureKind.serverError,
        ),
      );
    });

    test('Given a mode that is not a string '
        'When the mode is read '
        'Then it is a failure, not a crash', () async {
      final stub = ApiStub.data({'mode': 7});

      final result = await _repository(stub).registrationMode();

      expect(result, isA<Failure<SignUpMode>>());
    });
  });

  group('HttpRegistrationRepository.checkInvitationCode', () {
    test(
      'Given a code the API finds valid '
      'When it is checked '
      'Then it is posted trimmed and its expiry is returned (FR-SE-31)',
      () async {
        final stub = ApiStub.data({
          'valid': true,
          'expiresAt': '2026-12-09T12:00:00Z',
        });

        final result = await _repository(stub)
            .checkInvitationCode('  ABCD-1234 ');

        expect(stub.request.method, 'POST');
        expect(stub.request.path, '/api/auth/invitations/check');
        expect(stub.body, {'code': 'ABCD-1234'});
        expect(
          result,
          Success(
            InvitationCodeCheck(
              valid: true,
              expiresAt: DateTime.utc(2026, 12, 9, 12),
            ),
          ),
        );
      },
    );

    test('Given a code the API finds not valid '
        'When it is checked '
        'Then it is reported not valid with no expiry (UC-48 AF-04)', () async {
      final stub = ApiStub.data({'valid': false});

      final result = await _repository(stub).checkInvitationCode('ABCD-1234');

      expect(result, const Success(InvitationCodeCheck(valid: false)));
    });

    for (final code in ['', '   ']) {
      test("Given the code '$code' "
          'When it is checked '
          'Then nothing is sent and the form asks for the code', () async {
        final stub = ApiStub.data({'valid': true});

        final result = await _repository(stub).checkInvitationCode(code);

        expect(stub.requests, isEmpty);
        expect(
          result,
          const Failure<InvitationCodeCheck>(
            message: 'Enter the code from your invitation.',
            kind: FailureKind.invalidInput,
          ),
        );
      });
    }

    test('Given a code over 64 characters '
        'When it is checked '
        'Then nothing is sent (UC-48 AF-03)', () async {
      final stub = ApiStub.data({'valid': true});

      final result = await _repository(stub)
          .checkInvitationCode('A' * (maximumInvitationCodeLength + 1));

      expect(stub.requests, isEmpty);
      expect(
        result,
        const Failure<InvitationCodeCheck>(
          message: 'Use the code as it appears in your invitation.',
          kind: FailureKind.invalidInput,
        ),
      );
    });

    test('Given a code of exactly 64 characters once trimmed '
        'When it is checked '
        'Then it is sent', () async {
      final stub = ApiStub.data({'valid': true});
      final code = 'A' * maximumInvitationCodeLength;

      final result = await _repository(stub).checkInvitationCode(' $code ');

      expect(maximumInvitationCodeLength, 64);
      expect(stub.body, {'code': code});
      expect(result, const Success(InvitationCodeCheck(valid: true)));
    });

    test('Given the address has spent its budget '
        'When a code is checked '
        "Then the failure carries the API's message (UC-48 AF-04)", () async {
      final stub = ApiStub(
        (_) => refusal(429, ['Too many requests. Try again in a minute.']),
      );

      final result = await _repository(stub).checkInvitationCode('ABCD-1234');

      expect(
        result,
        const Failure<InvitationCodeCheck>(
          message: 'Too many requests. Try again in a minute.',
          kind: FailureKind.serverError,
        ),
      );
    });

    for (final data in [null, <String, Object?>{}]) {
      test(
        'Given an answer with ${data == null ? 'no data' : 'no verdict'} '
        'When a code is checked '
        'Then the check did not complete, as an unreadable answer does',
        () async {
          final stub = ApiStub.data(data);

          final result = await _repository(stub)
              .checkInvitationCode('ABCD-1234');

          // The kind failureFromUnreadableAnswer gives every other answer this
          // client cannot read: no message of the API's own came back.
          expect(
            result,
            const Failure<InvitationCodeCheck>(
              message: 'The instance did not answer the code check.',
              kind: FailureKind.unreachable,
            ),
          );
        },
      );
    }

    test('Given an instance that cannot be reached '
        'When a code is checked '
        'Then it is a failure saying so', () async {
      final result = await _repository(ApiStub.unreachable())
          .checkInvitationCode('ABCD-1234');

      expect(
        result,
        const Failure<InvitationCodeCheck>(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );
    });
  });
}
