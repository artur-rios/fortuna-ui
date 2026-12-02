import 'dart:async';

import 'package:dio/dio.dart' show Headers, ResponseBody;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/network/api_client.dart'
    show instanceUnreachableMessage;
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/auth/data/registration_repository.dart';
import 'package:fortuna_ui/features/auth/state/sign_up_controller.dart';
import 'package:intl/intl.dart';

import '../../support/api_stub.dart' show ApiStub;

/// Answers as the API would, and remembers what it was handed.
class FakeRegistration implements RegistrationRepository {
  FakeRegistration([Result<SignUpAnswer> Function()? answer])
    : answer = answer ?? (() => const Success(checkYourEmail));

  Result<SignUpAnswer> Function() answer;
  final List<
    ({String name, String email, String password, String? invitationCode})
  >
  submitted = [];

  /// What the mode lookup answers; by default a mode that takes no code, as
  /// before invitations (UC-47).
  Result<SignUpMode> Function() modeAnswer = () =>
      const Success(SignUpMode.openWithoutInvites);
  int modeLookups = 0;

  /// What a code check answers, and the codes it was handed: by default,
  /// valid until [validUntil].
  Result<InvitationCodeCheck> Function(String code) checkAnswer = (_) =>
      Success(InvitationCodeCheck(valid: true, expiresAt: validUntil));
  final List<String> checkedCodes = [];

  @override
  Future<Result<SignUpAnswer>> register({
    required String name,
    required String email,
    required String password,
    String? invitationCode,
  }) async {
    submitted.add((
      name: name,
      email: email,
      password: password,
      invitationCode: invitationCode,
    ));
    return answer();
  }

  @override
  Future<Result<SignUpMode>> registrationMode() async {
    modeLookups++;
    return modeAnswer();
  }

  @override
  Future<Result<InvitationCodeCheck>> checkInvitationCode(String code) async {
    checkedCodes.add(code);
    return checkAnswer(code);
  }
}

/// The API's 202: the account waits on the address being confirmed.
const checkYourEmail = SignUpAnswer(
  message: 'Check your email.',
  accountCreated: false,
);

ProviderContainer containerWith(FakeRegistration repository) {
  final container = ProviderContainer(
    overrides: [registrationRepositoryProvider.overrideWithValue(repository)],
  );
  addTearDown(container.dispose);
  return container;
}

Future<SignUpState> submit(
  ProviderContainer container, {
  String name = 'New Person',
  String email = 'new@example.com',
  String password = 'a-long-secret',
  String? invitationCode,
}) async {
  await container
      .read(signUpControllerProvider.notifier)
      .submit(
        name: name,
        email: email,
        password: password,
        invitationCode: invitationCode,
      );
  return container.read(signUpControllerProvider);
}

/// Starts a visit, as the screen does once it is shown.
Future<SignUpState> start(
  ProviderContainer container, {
  String? initialCode,
}) async {
  await container
      .read(signUpControllerProvider.notifier)
      .start(initialCode: initialCode);
  return container.read(signUpControllerProvider);
}

/// Checks a code, as the screen does when the field is left.
Future<SignUpState> checkCode(ProviderContainer container, String code) async {
  await container.read(signUpControllerProvider.notifier).checkCode(code);
  return container.read(signUpControllerProvider);
}

/// A repository already answering with [mode].
FakeRegistration inMode(
  SignUpMode mode, [
  Result<SignUpAnswer> Function()? answer,
]) => FakeRegistration(answer)..modeAnswer = () => Success(mode);

/// What fortuna-api answers to a code it refuses (`400`, UC-48 AF-05).
const codeRefused = Failure<SignUpAnswer>(
  message: 'This invitation code is not valid.',
  kind: FailureKind.invalidInput,
);

/// When the usual valid code expires: a fixed instant, in UTC as the API
/// reports it.
final validUntil = DateTime.utc(2027, 1, 15, 12, 30);

void main() {
  group('SignUpController', () {
    test('Given valid input '
        'When it is submitted '
        'Then the API message is what the user is shown', () async {
      final repository = FakeRegistration(() => const Success(checkYourEmail));

      final state = await submit(containerWith(repository));

      expect(state, isA<SignUpAccepted>());
      expect(state.message, 'Check your email.');
      expect(repository.submitted.single.name, 'New Person');
    });

    test('Given surrounding spaces '
        'When it is submitted '
        'Then name and address are trimmed and the password is not', () async {
      final repository = FakeRegistration();

      await submit(
        containerWith(repository),
        name: '  New Person ',
        email: ' new@example.com ',
        password: ' a long secret ',
      );

      final sent = repository.submitted.single;
      expect(sent.name, 'New Person');
      expect(sent.email, 'new@example.com');
      expect(sent.password, ' a long secret ');
    });

    test('Given a name of only spaces '
        'When it is submitted '
        'Then the name field is refused and nothing is sent', () async {
      final repository = FakeRegistration();

      final state = await submit(containerWith(repository), name: '   ');

      expect(state, isA<SignUpInvalid>());
      expect((state as SignUpInvalid).field, SignUpField.name);
      expect(repository.submitted, isEmpty);
    });

    test('Given a name of 201 characters '
        'When it is submitted '
        'Then the name field is refused', () async {
      final repository = FakeRegistration();

      final state = await submit(containerWith(repository), name: 'a' * 201);

      expect((state as SignUpInvalid).field, SignUpField.name);
      expect(repository.submitted, isEmpty);
    });

    test('Given a name of exactly 200 characters '
        'When it is submitted '
        'Then it is sent', () async {
      final repository = FakeRegistration();

      await submit(containerWith(repository), name: 'a' * 200);

      expect(repository.submitted, hasLength(1));
    });

    test('Given a malformed address '
        'When it is submitted '
        'Then the email field is refused and nothing is sent', () async {
      final repository = FakeRegistration();

      final state = await submit(containerWith(repository), email: 'nonsense');

      expect((state as SignUpInvalid).field, SignUpField.email);
      expect(repository.submitted, isEmpty);
    });

    test('Given an address of 257 characters '
        'When it is submitted '
        'Then the email field is refused and nothing is sent', () async {
      final repository = FakeRegistration();

      final state = await submit(
        containerWith(repository),
        email: '${'a' * 245}@example.com', // 245 + 12 = 257
      );

      expect((state as SignUpInvalid).field, SignUpField.email);
      expect(repository.submitted, isEmpty);
    });

    test('Given a seven-character password '
        'When it is submitted '
        'Then the password field is refused and nothing is sent', () async {
      final repository = FakeRegistration();

      final state = await submit(
        containerWith(repository),
        password: '1234567',
      );

      expect((state as SignUpInvalid).field, SignUpField.password);
      expect(repository.submitted, isEmpty);
    });

    test('Given a closed instance '
        'When it answers '
        'Then its reason is shown without a retry state', () async {
      final repository = FakeRegistration(
        () => const Failure(
          message: 'This instance is not accepting new accounts.',
          kind: FailureKind.forbidden,
        ),
      );

      final state = await submit(containerWith(repository));

      expect(state, isA<SignUpRefused>());
      expect(state.message, 'This instance is not accepting new accounts.');
    });

    for (final kind in [FailureKind.unreachable, FailureKind.serverError]) {
      test('Given a $kind failure '
          'When it answers '
          'Then a retryable state carries the reason', () async {
        final repository = FakeRegistration(
          () => Failure(message: 'Try later.', kind: kind),
        );

        final state = await submit(containerWith(repository));

        expect(state, isA<SignUpUnreachable>());
        expect(state.message, 'Try later.');
      });
    }

    test('Given a request is pending '
        'When the provider is disposed and the answer arrives '
        'Then nothing is written to it and nothing throws', () async {
      final answer = Completer<Result<SignUpAnswer>>();
      final container = ProviderContainer(
        overrides: [
          registrationRepositoryProvider.overrideWithValue(
            _HeldRegistration(answer.future),
          ),
        ],
      );
      final pending = container
          .read(signUpControllerProvider.notifier)
          .submit(
            name: 'New Person',
            email: 'new@example.com',
            password: 'a-long-secret',
          );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(signUpControllerProvider), isA<SignUpSubmitting>());

      container.dispose();
      answer.complete(const Success(checkYourEmail));

      await expectLater(pending, completes);
    });

    test('Given a request is pending '
        'When a visit is started afresh and the answer then arrives '
        'Then the new visit keeps its empty form', () async {
      final answer = Completer<Result<SignUpAnswer>>();
      final container = ProviderContainer(
        overrides: [
          registrationRepositoryProvider.overrideWithValue(
            _HeldRegistration(answer.future),
          ),
        ],
      );
      addTearDown(container.dispose);
      final pending = container
          .read(signUpControllerProvider.notifier)
          .submit(
            name: 'New Person',
            email: 'new@example.com',
            password: 'a-long-secret',
          );
      await Future<void>.delayed(Duration.zero);

      container.invalidate(signUpControllerProvider);
      container.read(signUpControllerProvider);
      answer.complete(const Success(checkYourEmail));
      await pending;

      expect(container.read(signUpControllerProvider), isA<SignUpReady>());
    });

    test('Given a 256-character address and an 8-character password '
        'When they are submitted '
        'Then both are accepted and sent', () async {
      final repository = FakeRegistration();
      final email = '${'a' * 244}@example.com'; // 244 + 12 = 256

      final state = await submit(
        containerWith(repository),
        email: email,
        password: '12345678',
      );

      expect(state, isA<SignUpAccepted>());
      expect(email.length, 256);
      expect(repository.submitted.single.email, email);
      expect(repository.submitted.single.password, '12345678');
    });

    test('Given a refusal on screen '
        'When the user edits a field '
        'Then the message clears', () async {
      final container = containerWith(FakeRegistration());
      await submit(container, email: 'nonsense');

      container.read(signUpControllerProvider.notifier).reset();

      expect(container.read(signUpControllerProvider), isA<SignUpReady>());
    });
  });

  group('SignUpController.start', () {
    test('Given a visit that has not started '
        'When the state is read '
        'Then the mode is unknown and no code has been checked', () {
      final container = containerWith(FakeRegistration());

      final state = container.read(signUpControllerProvider);

      expect(state.mode, SignUpMode.unknown);
      expect(state.codeStatus, isA<InvitationCodeUnchecked>());
    });

    for (final mode in [
      SignUpMode.closed,
      SignUpMode.inviteOnly,
      SignUpMode.openWithInvites,
      SignUpMode.openWithoutInvites,
    ]) {
      test('Given an instance in mode ${mode.name} '
          'When the visit starts '
          'Then the state carries that mode, read once', () async {
        final repository = inMode(mode);

        final state = await start(containerWith(repository));

        expect(state.mode, mode);
        expect(repository.modeLookups, 1);
      });
    }

    for (final failure in [
      const Failure<SignUpMode>(
        message: 'The instance could not be reached.',
        kind: FailureKind.unreachable,
      ),
      const Failure<SignUpMode>(
        message: 'Service unavailable.',
        kind: FailureKind.serverError,
      ),
      // What failureFromUnreadableAnswer makes of an off-contract mode.
      const Failure<SignUpMode>(
        message: 'The request could not be completed.',
        kind: FailureKind.unreachable,
      ),
    ]) {
      test('Given a mode lookup that fails ($failure) '
          'When the visit starts '
          'Then the mode is unknown and nothing is shown for it', () async {
        final repository = FakeRegistration()..modeAnswer = () => failure;

        final state = await start(containerWith(repository));

        expect(state.mode, SignUpMode.unknown);
        expect(state, isA<SignUpReady>());
        expect(state.message, isNull);
      });
    }

    test('Given a mode lookup that failed '
        'When the form is submitted with and without a code '
        'Then both are sent, the code being optional (UC-48 AF-12)', () async {
      final repository = FakeRegistration()
        ..modeAnswer = () => const Failure(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        );
      final container = containerWith(repository);
      await start(container);

      final withoutCode = await submit(container);
      final withCode = await submit(container, invitationCode: 'ABCD-1234');

      expect(withoutCode, isA<SignUpAccepted>());
      expect(withCode, isA<SignUpAccepted>());
      expect(repository.submitted.map((s) => s.invitationCode), [
        null,
        'ABCD-1234',
      ]);
    });

    test('Given a mode lookup not yet answered '
        'When the form is submitted '
        'Then it is not held for the answer', () async {
      final repository = _GatedRegistration();
      final container = containerWith(repository);
      final starting = container
          .read(signUpControllerProvider.notifier)
          .start();

      final state = await submit(container);

      expect(state, isA<SignUpAccepted>());
      expect(repository.submitted, hasLength(1));

      repository.mode.complete(const Success(SignUpMode.inviteOnly));
      await starting;
      // The mode arrives on top of the answer, which stays.
      final after = container.read(signUpControllerProvider);
      expect(after, isA<SignUpAccepted>());
      expect(after.mode, SignUpMode.inviteOnly);
    });

    for (final (typed, why) in [
      ('XYZ-9876', 'another code'),
      ('', 'a blank field'),
    ]) {
      test(
        'Given a link code and a mode lookup not yet answered '
        'When $why is checked first '
        "Then the link's code is not checked once the mode answers",
        () async {
          final repository = _GatedRegistration();
          final container = containerWith(repository);
          final notifier = container.read(signUpControllerProvider.notifier);

          final starting = notifier.start(initialCode: 'ABCD-1234');
          await Future<void>.delayed(Duration.zero);
          final checking = notifier.checkCode(typed);
          await Future<void>.delayed(Duration.zero);
          repository.mode.complete(const Success(SignUpMode.openWithInvites));
          await Future<void>.delayed(Duration.zero);
          repository.checks[typed]?.complete(
            Success(InvitationCodeCheck(valid: true, expiresAt: validUntil)),
          );
          await starting;
          await checking;

          expect(repository.checkedCodes, typed.isEmpty ? isEmpty : [typed]);
        },
      );
    }

    test('Given a link with a code and a mode that takes one '
        'When the visit starts '
        'Then the code is checked once, after the mode answers '
        '(UC-48 step 4)', () async {
      final repository = _GatedRegistration();
      final container = containerWith(repository);

      final starting = container
          .read(signUpControllerProvider.notifier)
          .start(initialCode: '  ABCD-1234 ');
      await Future<void>.delayed(Duration.zero);
      expect(repository.checkedCodes, isEmpty);

      repository.mode.complete(const Success(SignUpMode.inviteOnly));
      await Future<void>.delayed(Duration.zero);
      expect(repository.checkedCodes, ['ABCD-1234']);
      repository.checks['ABCD-1234']!.complete(
        Success(InvitationCodeCheck(valid: true, expiresAt: validUntil)),
      );
      await starting;

      expect(repository.modeLookups, 1);
      expect(repository.checkedCodes, ['ABCD-1234']);
      expect(
        container.read(signUpControllerProvider).codeStatus,
        isA<InvitationCodeValid>(),
      );
    });

    test(
      'Given a link code and a mode lookup not yet answered '
      'When the visit is left and the mode then answers '
      'Then the code is not checked: nothing is sent for a visit left',
      () async {
        final repository = _GatedRegistration();
        final container = containerWith(repository);
        var visiting = true;

        final starting = container
            .read(signUpControllerProvider.notifier)
            .start(initialCode: 'ABCD-1234', visiting: () => visiting);
        await Future<void>.delayed(Duration.zero);
        visiting = false;
        repository.mode.complete(const Success(SignUpMode.inviteOnly));
        await starting;

        expect(repository.checkedCodes, isEmpty);
      },
    );

    test('Given a link code and a mode lookup not yet answered '
        'When the visit is started afresh and the old lookup then answers '
        "Then the old visit's code is not checked", () async {
      final repository = _GatedRegistration();
      final container = containerWith(repository);

      final starting = container
          .read(signUpControllerProvider.notifier)
          .start(initialCode: 'ABCD-1234');
      await Future<void>.delayed(Duration.zero);
      container.invalidate(signUpControllerProvider);
      container.read(signUpControllerProvider);
      repository.mode.complete(const Success(SignUpMode.inviteOnly));
      await starting;

      expect(repository.checkedCodes, isEmpty);
    });

    test('Given a link with a code and a mode lookup that fails '
        'When the visit starts '
        'Then the code is still checked once', () async {
      final repository = FakeRegistration()
        ..modeAnswer = () => const Failure(
          message: 'Service unavailable.',
          kind: FailureKind.serverError,
        );

      await start(containerWith(repository), initialCode: 'ABCD-1234');

      expect(repository.checkedCodes, ['ABCD-1234']);
    });

    for (final mode in [SignUpMode.closed, SignUpMode.openWithoutInvites]) {
      test('Given a link with a code and an instance in mode ${mode.name} '
          'When the visit starts '
          'Then the code is not checked (UC-48 AF-10, AF-11)', () async {
        final repository = inMode(mode);

        final state = await start(
          containerWith(repository),
          initialCode: 'ABCD-1234',
        );

        expect(repository.checkedCodes, isEmpty);
        expect(state.codeStatus, isA<InvitationCodeUnchecked>());
      });
    }

    for (final code in [null, '', '   ', 'A' * 65]) {
      test(
        'Given a link whose code is ${code == null ? 'absent' : '"${code.length > 8 ? '${code.length} characters' : code}"'} '
        'When the visit starts '
        'Then no check is made',
        () async {
          final repository = inMode(SignUpMode.inviteOnly);

          final state = await start(
            containerWith(repository),
            initialCode: code,
          );

          expect(repository.checkedCodes, isEmpty);
          expect(state.codeStatus, isA<InvitationCodeUnchecked>());
        },
      );
    }

    test('Given a visit in mode inviteOnly '
        'When a refusal comes and is cleared '
        'Then the mode and the check stay with the form', () async {
      final container = containerWith(inMode(SignUpMode.inviteOnly));
      await start(container, initialCode: 'ABCD-1234');

      final refused = await submit(container, email: 'nonsense');
      container.read(signUpControllerProvider.notifier).reset();
      final cleared = container.read(signUpControllerProvider);

      for (final state in [refused, cleared]) {
        expect(state.mode, SignUpMode.inviteOnly);
        expect(state.codeStatus, isA<InvitationCodeValid>());
      }
      expect(cleared, isA<SignUpReady>());
    });
  });

  group('SignUpController.submit with an invitation code', () {
    for (final code in [null, '', '   ']) {
      test(
        'Given an invite-only instance and the code ${code == null ? 'absent' : '"$code"'} '
        'When the form is submitted '
        'Then the code field is refused and nothing is sent '
        '(UC-48 AF-02)',
        () async {
          final repository = inMode(SignUpMode.inviteOnly);
          final container = containerWith(repository);
          await start(container);

          final state = await submit(container, invitationCode: code);

          expect(state, isA<SignUpInvalid>());
          expect((state as SignUpInvalid).field, SignUpField.invitationCode);
          expect(state.message, 'Enter the code from your invitation.');
          expect(repository.submitted, isEmpty);
        },
      );
    }

    for (final mode in [
      SignUpMode.inviteOnly,
      SignUpMode.openWithInvites,
      SignUpMode.unknown,
    ]) {
      test('Given mode ${mode.name} and a code of 65 characters '
          'When the form is submitted '
          'Then the code field is refused and nothing is sent '
          '(UC-48 AF-03)', () async {
        final repository = inMode(mode);
        final container = containerWith(repository);
        await start(container);

        final state = await submit(container, invitationCode: 'A' * 65);

        expect(state, isA<SignUpInvalid>());
        expect((state as SignUpInvalid).field, SignUpField.invitationCode);
        expect(state.message, 'Use the code as it appears in your invitation.');
        expect(repository.submitted, isEmpty);
      });
    }

    test('Given a code of 64 characters inside spaces '
        'When the form is submitted '
        'Then it is sent trimmed', () async {
      final repository = inMode(SignUpMode.inviteOnly);
      final container = containerWith(repository);
      await start(container);

      await submit(container, invitationCode: '  ${'A' * 64}  ');

      expect(repository.submitted.single.invitationCode, 'A' * 64);
    });

    test('Given a code with surrounding spaces '
        'When the form is submitted '
        'Then the code is sent trimmed (UC-48 step 7)', () async {
      final repository = inMode(SignUpMode.openWithInvites);
      final container = containerWith(repository);
      await start(container);

      await submit(container, invitationCode: '  ABCD-1234 ');

      expect(repository.submitted.single.invitationCode, 'ABCD-1234');
    });

    test('Given an instance open with invitations and no code '
        'When the form is submitted '
        'Then it is sent without one (UC-48 AF-13)', () async {
      final repository = inMode(SignUpMode.openWithInvites);
      final container = containerWith(repository);
      await start(container);

      final state = await submit(container, invitationCode: '  ');

      expect(state, isA<SignUpAccepted>());
      expect(repository.submitted.single.invitationCode, isNull);
    });

    for (final mode in [SignUpMode.closed, SignUpMode.openWithoutInvites]) {
      test('Given an instance in mode ${mode.name} and a code '
          'When the form is submitted '
          'Then the code is not sent, whatever its length '
          '(UC-48 AF-10, AF-11)', () async {
        final repository = inMode(mode);
        final container = containerWith(repository);
        await start(container);

        await submit(container, invitationCode: 'ABCD-1234');
        await submit(container, invitationCode: 'A' * 65);

        expect(repository.submitted.map((s) => s.invitationCode), [null, null]);
      });
    }

    test(
      'Given a code the API accepts '
      'When it answers 201 '
      'Then the account is ready, with the API message (UC-48 step 8)',
      () async {
        final repository = inMode(
          SignUpMode.inviteOnly,
          () => const Success(
            SignUpAnswer(
              message: 'Your account is ready. You can sign in now.',
              accountCreated: true,
            ),
          ),
        );
        final container = containerWith(repository);
        await start(container);

        final state = await submit(container, invitationCode: 'ABCD-1234');

        expect(state, isA<SignUpAccountReady>());
        expect(state.message, 'Your account is ready. You can sign in now.');
        expect(state.isBusy, isFalse);
      },
    );

    test(
      'Given a 202 that reads like an account-ready message '
      'When it answers '
      'Then the status decides: the request is only accepted (FR-SE-33)',
      () async {
        final repository = inMode(
          SignUpMode.openWithInvites,
          () => const Success(
            SignUpAnswer(
              message: 'Your account is ready. You can sign in now.',
              accountCreated: false,
            ),
          ),
        );
        final container = containerWith(repository);
        await start(container);

        final state = await submit(container, invitationCode: 'ABCD-1234');

        expect(state, isA<SignUpAccepted>());
      },
    );

    test(
      'Given a sign-up that carried a code '
      'When the API refuses it with 400 '
      'Then its message is shown under the code field (UC-48 AF-05)',
      () async {
        final repository = inMode(SignUpMode.inviteOnly, () => codeRefused);
        final container = containerWith(repository);
        await start(container);

        final state = await submit(container, invitationCode: 'ABCD-1234');

        expect(state, isA<SignUpRefused>());
        expect((state as SignUpRefused).field, SignUpField.invitationCode);
        expect(state.message, 'This invitation code is not valid.');
      },
    );

    test('Given a sign-up that carried no code '
        'When the API refuses it with 400 '
        'Then its message is shown under no field', () async {
      final repository = inMode(SignUpMode.openWithInvites, () => codeRefused);
      final container = containerWith(repository);
      await start(container);

      final state = await submit(container);

      expect((state as SignUpRefused).field, isNull);
    });

    for (final failure in [
      const Failure<SignUpAnswer>(
        message: 'This scope accepts registrations by invitation only.',
        kind: FailureKind.forbidden,
      ),
      const Failure<SignUpAnswer>(
        message: 'This address already has an account. Sign in instead.',
        kind: FailureKind.conflict,
      ),
    ]) {
      test('Given a sign-up that carried a code '
          'When the API answers ${failure.kind.name} '
          'Then its message is shown as worded, under no field '
          '(UC-48 AF-06, AF-09)', () async {
        final repository = inMode(SignUpMode.openWithInvites, () => failure);
        final container = containerWith(repository);
        await start(container);

        final state = await submit(container, invitationCode: 'ABCD-1234');

        expect(state, isA<SignUpRefused>());
        expect((state as SignUpRefused).field, isNull);
        expect(state.message, failure.message);
      });
    }
  });

  group('SignUpController.checkCode', () {
    test(
      'Given a code the API finds valid '
      'When it is checked '
      'Then the status says until when, in the local date and time',
      () async {
        final repository = inMode(SignUpMode.inviteOnly)
          ..checkAnswer = (_) =>
              Success(InvitationCodeCheck(valid: true, expiresAt: validUntil));
        final container = containerWith(repository);

        final state = await checkCode(container, 'ABCD-1234');

        final status = state.codeStatus;
        expect(status, isA<InvitationCodeValid>());
        expect((status as InvitationCodeValid).expiresAt, validUntil);
        // The app's date-and-time format, as the audit trail and the import
        // jobs show an instant: the reader's own day and hour.
        final local = DateFormat.yMMMd('en_US')
            .add_Hm()
            .format(validUntil.toLocal());
        expect(status.messageIn('en_US'), 'This code is valid until $local.');
        expect(repository.checkedCodes, ['ABCD-1234']);
      },
    );

    test(
      'Given a code the API finds not valid '
      'When it is checked '
      "Then the status says so, in the API's wording for a refused code",
      () async {
        final repository = inMode(SignUpMode.inviteOnly)
          ..checkAnswer = (_) =>
              const Success(InvitationCodeCheck(valid: false));

        final state = await checkCode(containerWith(repository), 'ABCD-1234');

        expect(state.codeStatus, isA<InvitationCodeInvalid>());
        expect(
          state.codeStatus.messageIn('en_US'),
          'This invitation code is not valid.',
        );
      },
    );

    test('Given a valid answer that names no expiry '
        'When it is checked '
        'Then the check is taken as not completed', () async {
      final repository = inMode(SignUpMode.inviteOnly)
        ..checkAnswer = (_) => const Success(InvitationCodeCheck(valid: true));

      final state = await checkCode(containerWith(repository), 'ABCD-1234');

      expect(state.codeStatus, isA<InvitationCodeUnreachable>());
      expect(state.codeStatus.messageIn('en_US'), instanceUnreachableMessage);
    });

    for (final failure in [
      const Failure<InvitationCodeCheck>(
        message: 'The instance did not respond in time.',
        kind: FailureKind.unreachable,
      ),
      // The repository's own text for an answer with no verdict in it.
      const Failure<InvitationCodeCheck>(
        message: 'The instance did not answer the code check.',
        kind: FailureKind.unreachable,
      ),
    ]) {
      test('Given a check that gets no answer of the API\'s own '
          '("${failure.message}") '
          'When it fails '
          'Then the usual unreachable text is shown (UC-48 AF-04)', () async {
        final repository = inMode(SignUpMode.inviteOnly)
          ..checkAnswer = (_) => failure;

        final state = await checkCode(containerWith(repository), 'ABCD-1234');

        expect(state.codeStatus, isA<InvitationCodeUnreachable>());
        expect(
          state.codeStatus.messageIn('en_US'),
          'The instance could not be reached.',
        );
      });
    }

    test(
      "Given a reverse proxy's 502 page while the API is down "
      'When a code is checked '
      'Then the usual unreachable text is shown (UC-48 AF-04, #156)',
      () async {
        final stub = ApiStub(
          (_) => ResponseBody.fromString(
            '<html><body><h1>502 Bad Gateway</h1></body></html>',
            502,
            headers: {
              Headers.contentTypeHeader: ['text/html'],
            },
          ),
        );
        final container = ProviderContainer(
          overrides: [
            registrationRepositoryProvider.overrideWithValue(
              HttpRegistrationRepository.fromDio(stub.dio),
            ),
          ],
        );
        addTearDown(container.dispose);

        final state = await checkCode(container, 'ABCD-1234');

        expect(stub.request.path, '/api/auth/invitations/check');
        expect(state.codeStatus, isA<InvitationCodeUnreachable>());
        expect(state.codeStatus.messageIn('en_US'), instanceUnreachableMessage);
      },
    );

    for (final failure in [
      const Failure<InvitationCodeCheck>(
        message: 'Too many requests. Try again in a minute.',
        kind: FailureKind.serverError,
      ),
      const Failure<InvitationCodeCheck>(
        message: 'The invitation service is unavailable.',
        kind: FailureKind.serverError,
      ),
    ]) {
      test('Given a check the API declines ("${failure.message}") '
          'When it fails '
          'Then the API message is shown as worded and the form is free '
          '(UC-48 AF-04)', () async {
        final repository = inMode(SignUpMode.inviteOnly)
          ..checkAnswer = (_) => failure;

        final state = await checkCode(containerWith(repository), 'ABCD-1234');

        expect(state.codeStatus, isA<InvitationCodeUnreachable>());
        expect(state.codeStatus.messageIn('en_US'), failure.message);
        expect(state.isBusy, isFalse);
        expect(state.message, isNull);
      });
    }

    test('Given a code with surrounding spaces '
        'When it is checked '
        'Then the check is handed the code trimmed', () async {
      final repository = inMode(SignUpMode.inviteOnly);

      await checkCode(containerWith(repository), '  ABCD-1234  ');

      expect(repository.checkedCodes, ['ABCD-1234']);
    });

    for (final code in ['', '   ', 'A' * 65]) {
      test(
        'Given a code that is ${code.trim().isEmpty ? 'blank' : '65 characters'} '
        'When it is checked '
        'Then nothing is sent and no outcome is shown',
        () async {
          final repository = inMode(SignUpMode.inviteOnly);
          final container = containerWith(repository);
          await checkCode(container, 'ABCD-1234');

          final state = await checkCode(container, code);

          expect(repository.checkedCodes, ['ABCD-1234']);
          // The earlier outcome was about another code.
          expect(state.codeStatus, isA<InvitationCodeUnchecked>());
        },
      );
    }

    test('Given a code already checked '
        'When it is checked again, spaces aside '
        'Then no second request is made and the outcome stands', () async {
      final repository = inMode(SignUpMode.inviteOnly)
        ..checkAnswer = (_) =>
            Success(InvitationCodeCheck(valid: true, expiresAt: validUntil));
      final container = containerWith(repository);
      await checkCode(container, 'ABCD-1234');

      final state = await checkCode(container, ' ABCD-1234 ');

      expect(repository.checkedCodes, ['ABCD-1234']);
      expect(state.codeStatus, isA<InvitationCodeValid>());
    });

    for (final failure in [
      const Failure<InvitationCodeCheck>(
        message: 'Too many requests. Try again in a minute.',
        kind: FailureKind.serverError,
      ),
      const Failure<InvitationCodeCheck>(
        message: 'Service unavailable.',
        kind: FailureKind.serverError,
      ),
      const Failure<InvitationCodeCheck>(
        message: instanceUnreachableMessage,
        kind: FailureKind.unreachable,
      ),
    ]) {
      test(
        'Given a code whose check could not complete '
        '("${failure.message}") '
        'When the same code is checked again '
        'Then it is sent again: the failure said nothing of the code',
        () async {
          final repository = inMode(SignUpMode.inviteOnly)
            ..checkAnswer = (_) => failure;
          final container = containerWith(repository);
          await checkCode(container, 'ABCD-1234');

          repository.checkAnswer = (_) =>
              Success(InvitationCodeCheck(valid: true, expiresAt: validUntil));
          final state = await checkCode(container, 'ABCD-1234');

          expect(repository.checkedCodes, ['ABCD-1234', 'ABCD-1234']);
          expect(state.codeStatus, isA<InvitationCodeValid>());
        },
      );
    }

    test('Given a code the API answered is not valid '
        'When the same code is checked again '
        'Then no second request is made: the answer stands', () async {
      final repository = inMode(SignUpMode.inviteOnly)
        ..checkAnswer = (_) => const Success(InvitationCodeCheck(valid: false));
      final container = containerWith(repository);
      await checkCode(container, 'ABCD-1234');

      final state = await checkCode(container, 'ABCD-1234');

      expect(repository.checkedCodes, ['ABCD-1234']);
      expect(state.codeStatus, isA<InvitationCodeInvalid>());
    });

    test('Given a check that failed after a newer code was checked '
        'When the newer code is checked again '
        'Then it is not sent again: its own answer stands', () async {
      final repository = _GatedRegistration();
      final container = containerWith(repository);
      final notifier = container.read(signUpControllerProvider.notifier);

      final older = notifier.checkCode('OLD-CODE');
      final newer = notifier.checkCode('NEW-CODE');
      await Future<void>.delayed(Duration.zero);
      repository.checks['NEW-CODE']!.complete(
        const Success(InvitationCodeCheck(valid: false)),
      );
      await newer;
      repository.checks['OLD-CODE']!.complete(
        const Failure(
          message: 'Too many requests. Try again in a minute.',
          kind: FailureKind.serverError,
        ),
      );
      await older;

      await notifier.checkCode('NEW-CODE');

      expect(repository.checkedCodes, ['OLD-CODE', 'NEW-CODE']);
    });

    test('Given a code already checked '
        'When a different one is checked '
        'Then it is checked too', () async {
      final repository = inMode(SignUpMode.inviteOnly);
      final container = containerWith(repository);
      await checkCode(container, 'ABCD-1234');

      await checkCode(container, 'WXYZ-9876');

      expect(repository.checkedCodes, ['ABCD-1234', 'WXYZ-9876']);
    });

    test('Given a code cleared after its check '
        'When it is entered and checked again '
        'Then it is checked again, its outcome having gone', () async {
      final repository = inMode(SignUpMode.inviteOnly);
      final container = containerWith(repository);
      await checkCode(container, 'ABCD-1234');
      await checkCode(container, '');

      await checkCode(container, 'ABCD-1234');

      expect(repository.checkedCodes, ['ABCD-1234', 'ABCD-1234']);
    });

    test('Given a check in flight '
        'When the state is read '
        'Then it is checking, and the form is not busy', () async {
      final repository = _GatedRegistration();
      final container = containerWith(repository);

      final checking = container
          .read(signUpControllerProvider.notifier)
          .checkCode('ABCD-1234');
      await Future<void>.delayed(Duration.zero);

      final state = container.read(signUpControllerProvider);
      expect(state.codeStatus, isA<InvitationCodeChecking>());
      expect(state.isBusy, isFalse);

      // The same code again while it is in flight sends nothing more.
      await container
          .read(signUpControllerProvider.notifier)
          .checkCode('ABCD-1234');
      expect(repository.checkedCodes, ['ABCD-1234']);

      repository.checks['ABCD-1234']!.complete(
        Success(InvitationCodeCheck(valid: true, expiresAt: validUntil)),
      );
      await checking;
      expect(
        container.read(signUpControllerProvider).codeStatus,
        isA<InvitationCodeValid>(),
      );
    });

    test('Given a check in flight for an older code '
        'When a newer code is checked and the older answer arrives last '
        'Then the older answer is dropped', () async {
      final repository = _GatedRegistration();
      final container = containerWith(repository);
      final notifier = container.read(signUpControllerProvider.notifier);

      final older = notifier.checkCode('OLD-CODE');
      final newer = notifier.checkCode('NEW-CODE');
      await Future<void>.delayed(Duration.zero);

      repository.checks['NEW-CODE']!.complete(
        const Success(InvitationCodeCheck(valid: false)),
      );
      await newer;
      repository.checks['OLD-CODE']!.complete(
        Success(InvitationCodeCheck(valid: true, expiresAt: validUntil)),
      );
      await older;

      expect(
        container.read(signUpControllerProvider).codeStatus,
        isA<InvitationCodeInvalid>(),
      );
    });

    test('Given a check in flight '
        'When the form is submitted and accepted '
        'Then the answer to the check does not undo the acceptance', () async {
      final repository = _GatedRegistration();
      final container = containerWith(repository);
      final checking = container
          .read(signUpControllerProvider.notifier)
          .checkCode('ABCD-1234');
      await Future<void>.delayed(Duration.zero);

      await submit(container, invitationCode: 'ABCD-1234');
      repository.checks['ABCD-1234']!.complete(
        const Success(InvitationCodeCheck(valid: false)),
      );
      await checking;

      final state = container.read(signUpControllerProvider);
      expect(state, isA<SignUpAccepted>());
      expect(state.codeStatus, isA<InvitationCodeInvalid>());
    });

    for (final mode in [SignUpMode.closed, SignUpMode.openWithoutInvites]) {
      test('Given an instance in mode ${mode.name} '
          'When a code is checked '
          'Then nothing is sent: the mode takes no code', () async {
        final repository = inMode(mode);
        final container = containerWith(repository);
        await start(container);

        final state = await checkCode(container, 'ABCD-1234');

        expect(repository.checkedCodes, isEmpty);
        expect(state.codeStatus, isA<InvitationCodeUnchecked>());
      });
    }

    test('Given a check in flight '
        'When the provider is disposed and the answer arrives '
        'Then nothing is written to it and nothing throws', () async {
      final repository = _GatedRegistration();
      final container = ProviderContainer(
        overrides: [
          registrationRepositoryProvider.overrideWithValue(repository),
        ],
      );
      final checking = container
          .read(signUpControllerProvider.notifier)
          .checkCode('ABCD-1234');
      await Future<void>.delayed(Duration.zero);

      container.dispose();
      repository.checks['ABCD-1234']!.complete(
        const Success(InvitationCodeCheck(valid: false)),
      );

      await expectLater(checking, completes);
    });

    test('Given a visit that is started afresh '
        'When a code checked in the last visit is checked again '
        'Then it is checked: nothing of the last visit is kept', () async {
      final repository = inMode(SignUpMode.inviteOnly);
      final container = containerWith(repository);
      await checkCode(container, 'ABCD-1234');

      container.invalidate(signUpControllerProvider);
      final state = await checkCode(container, 'ABCD-1234');

      expect(repository.checkedCodes, ['ABCD-1234', 'ABCD-1234']);
      expect(state.codeStatus, isA<InvitationCodeValid>());
    });

    test(
      'Given a check in flight in the last visit '
      'When a visit started afresh checks a code and the old answer '
      'arrives last '
      "Then the old answer is dropped: it is about the last visit's code",
      () async {
        final repository = _GatedRegistration();
        final container = containerWith(repository);
        final notifier = container.read(signUpControllerProvider.notifier);
        final older = notifier.checkCode('OLD-CODE');
        await Future<void>.delayed(Duration.zero);

        container.invalidate(signUpControllerProvider);
        container.read(signUpControllerProvider);
        final newer = notifier.checkCode('NEW-CODE');
        await Future<void>.delayed(Duration.zero);
        repository.checks['NEW-CODE']!.complete(
          const Success(InvitationCodeCheck(valid: false)),
        );
        await newer;
        repository.checks['OLD-CODE']!.complete(
          Success(InvitationCodeCheck(valid: true, expiresAt: validUntil)),
        );
        await older;

        expect(
          container.read(signUpControllerProvider).codeStatus,
          isA<InvitationCodeInvalid>(),
        );
      },
    );
  });
}

/// Holds its answer until the test releases it.
class _HeldRegistration implements RegistrationRepository {
  _HeldRegistration(this.answer);

  final Future<Result<SignUpAnswer>> answer;

  @override
  Future<Result<SignUpAnswer>> register({
    required String name,
    required String email,
    required String password,
    String? invitationCode,
  }) => answer;

  @override
  Future<Result<SignUpMode>> registrationMode() async =>
      const Success(SignUpMode.openWithoutInvites);

  @override
  Future<Result<InvitationCodeCheck>> checkInvitationCode(String code) async =>
      const Success(InvitationCodeCheck(valid: true));
}

/// Holds the mode lookup and each code check until the test answers them.
class _GatedRegistration extends FakeRegistration {
  final mode = Completer<Result<SignUpMode>>();
  final checks = <String, Completer<Result<InvitationCodeCheck>>>{};

  @override
  Future<Result<SignUpMode>> registrationMode() {
    modeLookups++;
    return mode.future;
  }

  @override
  Future<Result<InvitationCodeCheck>> checkInvitationCode(String code) {
    checkedCodes.add(code);
    return (checks[code] = Completer()).future;
  }
}
