import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/auth/data/registration_repository.dart';
import 'package:fortuna_ui/features/auth/state/sign_up_controller.dart';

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

  /// What a code check answers, and the codes it was handed.
  Result<InvitationCodeCheck> Function(String code) checkAnswer = (_) =>
      const Success(InvitationCodeCheck(valid: true));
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
}) async {
  await container
      .read(signUpControllerProvider.notifier)
      .submit(name: name, email: email, password: password);
  return container.read(signUpControllerProvider);
}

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
