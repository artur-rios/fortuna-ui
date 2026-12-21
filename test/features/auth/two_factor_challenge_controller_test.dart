import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/auth/data/credentials_repository.dart';
import 'package:fortuna_ui/features/auth/state/two_factor_challenge_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/held_sign_in.dart';

import '../../support/copy_instance.dart';
import 'sign_in_controller_test.dart'
    show FakeCredentials, containerWith, tokenFor;

final issued = DateTime.utc(2026, 12, 18, 12);

ProviderContainer challenged(
  FakeCredentials credentials, {
  List<String> methods = const ['app', 'email'],
  DateTime? now,
  DateTime Function()? clock,
  List<Override> extra = const [],
}) {
  final container = containerWith(
    credentials,
    clock: clock ?? () => now ?? issued,
    extra: extra,
  );
  container
      .read(sessionProvider.notifier)
      .challenge(
        ChallengePending(
          challengeToken: 'challenge-token',
          methods: methods,
          expiresAt: issued.add(const Duration(minutes: 5)),
        ),
      );
  return container;
}

FakeCredentials credentials() => FakeCredentials(
  (_, _) => const Failure(message: 'not used', kind: FailureKind.serverError),
);

TwoFactorChallengeController controllerOf(ProviderContainer container) {
  // Kept alive for the test, as the screen keeps it while it is shown.
  container.listen(twoFactorChallengeControllerProvider, (_, _) {});
  return container.read(twoFactorChallengeControllerProvider.notifier);
}

void main() {
  group('TwoFactorChallengeController', () {
    test('Given an outstanding challenge '
        'When the code is accepted '
        'Then a session replaces the challenge and its token is stored '
        '(UC-04 main flow)', () async {
      final fake = credentials()
        ..verifyAnswer = () =>
            Success(SignInGranted(token: tokenFor(), emailVerified: true));
      final container = challenged(fake);

      await controllerOf(container)
          .submit(' 123456 ', answer: ChallengeAnswer.code);

      expect(fake.verified.single, (
        challengeToken: 'challenge-token',
        code: '123456',
        recoveryCode: null,
      ));
      expect(container.read(sessionProvider), isA<SignedIn>());
      expect(await container.read(tokenStoreProvider).read(), tokenFor());
    });

    test('Given a recovery code typed with its dashes and in lower case '
        'When it is submitted '
        'Then it goes as the recovery code, the code left out', () async {
      final fake = credentials()
        ..verifyAnswer = () =>
            Success(SignInGranted(token: tokenFor(), emailVerified: true));
      final container = challenged(fake);

      await controllerOf(container)
          .submit('abcd-efgh-jkmn-pqrs', answer: ChallengeAnswer.recoveryCode);

      expect(fake.verified.single.recoveryCode, 'abcd-efgh-jkmn-pqrs');
      expect(fake.verified.single.code, isNull);
      expect(container.read(sessionProvider), isA<SignedIn>());
    });

    test('Given an empty or malformed code '
        'When it is submitted '
        'Then the form refuses it and nothing is sent (AF-01)', () async {
      final fake = credentials();
      final container = challenged(fake);
      final controller = controllerOf(container);

      for (final (value, answer, reason) in [
        ('  ', ChallengeAnswer.code, 'Enter the code.'),
        (
          '12345',
          ChallengeAnswer.code,
          'The code is the six digits your app or email shows.',
        ),
        (
          '12a456',
          ChallengeAnswer.code,
          'The code is the six digits your app or email shows.',
        ),
        (' - ', ChallengeAnswer.recoveryCode, 'Enter a recovery code.'),
        (
          'abcd-efg',
          ChallengeAnswer.recoveryCode,
          'Use a recovery code as it was given to you.',
        ),
        (
          'abcd-efgh-!jkm-pqrs',
          ChallengeAnswer.recoveryCode,
          'Use a recovery code as it was given to you.',
        ),
      ]) {
        await controller.submit(value, answer: answer);

        expect(
          container.read(twoFactorChallengeControllerProvider),
          isA<ChallengeInvalid>().having((s) => s.reason, 'reason', reason),
          reason: value,
        );
      }
      expect(fake.verified, isEmpty);
      expect(container.read(sessionProvider), isA<ChallengePending>());
    });

    test('Given a wrong, expired or spent code '
        'When the API refuses it '
        'Then its single message is shown and the challenge stays usable '
        '(AF-02)', () async {
      final fake = credentials()
        ..verifyAnswer = () => const Failure(
          message: 'The code is invalid or has expired.',
          kind: FailureKind.unauthenticated,
        );
      final container = challenged(fake);
      final controller = controllerOf(container);

      await controller.submit('123456', answer: ChallengeAnswer.code);

      expect(
        container.read(twoFactorChallengeControllerProvider),
        isA<ChallengeRefused>().having(
          (s) => s.reason,
          'reason',
          'The code is invalid or has expired.',
        ),
      );
      expect(container.read(sessionProvider), isA<ChallengePending>());

      fake.verifyAnswer = () =>
          Success(SignInGranted(token: tokenFor(), emailVerified: true));
      await controller.submit('654321', answer: ChallengeAnswer.code);
      expect(container.read(sessionProvider), isA<SignedIn>());
    });

    test('Given the challenge has expired '
        'When a code is submitted '
        'Then the challenge is discarded with the reason, and nothing is '
        'sent (AF-03)', () async {
      final fake = credentials();
      final container = challenged(
        fake,
        now: issued.add(const Duration(minutes: 6)),
      );

      await controllerOf(container)
          .submit('123456', answer: ChallengeAnswer.code);

      expect(fake.verified, isEmpty);
      expect(
        container.read(sessionProvider),
        isA<SignedOut>().having((s) => s.reason, 'reason', challengeExpired),
      );
    });

    test('Given an outstanding challenge '
        'When a fresh emailed code is asked for '
        "Then it is requested for this challenge and the API's word shown "
        '(AF-05)', () async {
      final fake = credentials()
        ..resendAnswer = () => const Success('A new code is on its way.');
      final container = challenged(fake);

      await controllerOf(container).resend();

      expect(fake.resent, ['challenge-token']);
      expect(
        container.read(twoFactorChallengeControllerProvider),
        isA<ChallengeReady>().having(
          (s) => s.notice,
          'notice',
          'A new code is on its way.',
        ),
      );
      expect(container.read(sessionProvider), isA<ChallengePending>());
    });

    test('Given an outstanding challenge '
        'When the user starts over '
        'Then the challenge is discarded and the session is signed out', () {
      final container = challenged(credentials());

      controllerOf(container).startOver();

      expect(container.read(sessionProvider), isA<SignedOut>());
    });

    test('Given no challenge is held '
        'When a code is submitted '
        'Then nothing is sent', () async {
      final fake = credentials();
      final container = containerWith(fake);

      await controllerOf(container)
          .submit('123456', answer: ChallengeAnswer.code);

      expect(fake.verified, isEmpty);
    });
  });

  group('TwoFactorChallengeController in a copy', () {
    final copyOfUser1 = instanceConfigProvider.overrideWith(
      () => CopyInstance('user-1'),
    );

    test('GivenCopyOfA_WhenBAnswersTheChallenge_ThenHeldNotGranted '
        '(UC-60 AF-04)', () async {
      final fake = credentials()
        ..verifyAnswer = () => Success(
          SignInGranted(
            token: tokenFor(subject: 'user-2'),
            emailVerified: true,
          ),
        );
      final container = challenged(fake, extra: [copyOfUser1]);

      await controllerOf(container)
          .submit('123456', answer: ChallengeAnswer.code);

      expect(
        container.read(twoFactorChallengeControllerProvider),
        isA<ChallengeHeldByCopy>(),
      );
      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(container.read(heldSignInProvider)!.subject, 'user-2');
      expect(await container.read(tokenStoreProvider).read(), isNull);
    });

    test('GivenCopyOfA_WhenAAnswersTheChallenge_ThenGrantedVerified', () async {
      final fake = credentials()
        ..verifyAnswer = () => Success(
          SignInGranted(
            token: tokenFor(subject: 'user-1'),
            emailVerified: true,
          ),
        );
      final container = challenged(fake, extra: [copyOfUser1]);

      await controllerOf(container)
          .submit('123456', answer: ChallengeAnswer.code);

      final session = container.read(sessionProvider) as SignedIn;
      expect(session.server, ServerSession.verified);
    });

    test(
      'GivenCopyEndedAndChallenge_WhenStartedOver_ThenCopySessionKept',
      () async {
        final container = containerWith(
          credentials(),
          clock: () => issued,
          extra: [copyOfUser1],
        );
        final session = container.read(sessionProvider.notifier);
        await session.grant(
          token: 't',
          session: const SignedIn(
            role: Role.accountOwner,
            mode: AppMode.connected,
            subjectReference: 'user-1',
            server: ServerSession.ended,
          ),
        );
        session.beginAuthentication();
        session.challenge(
          ChallengePending(
            challengeToken: 'challenge-token',
            methods: const ['app'],
            expiresAt: issued.add(const Duration(minutes: 5)),
          ),
        );

        controllerOf(container).startOver();

        expect(
          (container.read(sessionProvider) as SignedIn).server,
          ServerSession.ended,
        );
      },
    );
  });
}
