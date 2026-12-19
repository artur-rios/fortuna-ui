import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/auth/data/credentials_repository.dart';
import 'package:fortuna_ui/features/auth/state/two_factor_challenge_controller.dart';
import 'package:fortuna_ui/features/auth/ui/two_factor_challenge_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'sign_in_controller_test.dart'
    show FakeCredentials, containerWith, tokenFor;
import 'two_factor_challenge_controller_test.dart'
    show challenged, credentials, issued;

/// Holds every verification open until the test releases it.
class _SlowCredentials extends FakeCredentials {
  _SlowCredentials()
    : super(
        (_, _) =>
            const Failure(message: 'not used', kind: FailureKind.serverError),
      );

  final release = Completer<Result<SignInGranted>>();

  @override
  Future<Result<SignInGranted>> verifyTwoFactor({
    required String challengeToken,
    String? code,
    String? recoveryCode,
  }) => release.future;
}

Future<void> pumpChallenge(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: TwoFactorChallengeScreen()),
    ),
  );
  await tester.pump();
}

Finder byKey(String key) => find.byKey(Key(key));

void main() {
  group('TwoFactorChallengeScreen', () {
    testWidgets('Given a challenge naming the app and email '
        'When the screen is shown '
        'Then it asks for either code and offers to email a fresh one '
        '(main flow step 1)', (tester) async {
      await pumpChallenge(tester, challenged(credentials()));

      expect(byKey('twoFactorChallenge.code'), findsOneWidget);
      expect(byKey('twoFactorChallenge.submit'), findsOneWidget);
      expect(byKey('twoFactorChallenge.resend'), findsOneWidget);
      expect(
        find.text(
          'Enter the code from your authenticator app or the code we '
          'emailed you.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given a challenge naming only the app '
        'When the screen is shown '
        'Then no emailed code is offered', (tester) async {
      await pumpChallenge(
        tester,
        challenged(credentials(), methods: const ['app']),
      );

      expect(
        find.text('Enter the code from your authenticator app.'),
        findsOneWidget,
      );
      expect(byKey('twoFactorChallenge.resend'), findsNothing);
    });

    testWidgets('Given a code '
        'When it is submitted and the API has not answered '
        'Then the form shows it is busy and takes no more input (loading)', (
      tester,
    ) async {
      final slow = _SlowCredentials();
      await pumpChallenge(tester, challenged(slow));

      await tester.enterText(byKey('twoFactorChallenge.code'), '123456');
      await tester.tap(byKey('twoFactorChallenge.submit'));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.widget<TextField>(byKey('twoFactorChallenge.code')).enabled,
        isFalse,
      );

      slow.release.complete(
        Success(SignInGranted(token: tokenFor(), emailVerified: true)),
      );
      await tester.pump();
    });

    testWidgets('Given an empty code '
        'When it is submitted '
        'Then the form says so and nothing is sent (AF-01)', (tester) async {
      final fake = credentials();
      await pumpChallenge(tester, challenged(fake));

      await tester.tap(byKey('twoFactorChallenge.submit'));
      await tester.pump();

      expect(find.text('Enter the code.'), findsOneWidget);
      expect(fake.verified, isEmpty);
    });

    testWidgets('Given a code the API refuses '
        'When it is submitted '
        'Then its message is shown and another code can be tried '
        '(AF-02, failed)', (tester) async {
      final fake = credentials()
        ..verifyAnswer = () => const Failure(
          message: 'The code is invalid or has expired.',
          kind: FailureKind.unauthenticated,
        );
      await pumpChallenge(tester, challenged(fake));

      await tester.enterText(byKey('twoFactorChallenge.code'), '123456');
      await tester.tap(byKey('twoFactorChallenge.submit'));
      await tester.pump();

      expect(find.text('The code is invalid or has expired.'), findsOneWidget);
      expect(
        tester.widget<TextField>(byKey('twoFactorChallenge.code')).enabled,
        isTrue,
      );
    });

    testWidgets('Given the user holds a recovery code '
        'When they switch to it and submit '
        'Then it is sent as the recovery code', (tester) async {
      final fake = credentials()
        ..verifyAnswer = () =>
            Success(SignInGranted(token: tokenFor(), emailVerified: true));
      final container = challenged(fake);
      await pumpChallenge(tester, container);

      await tester.tap(byKey('twoFactorChallenge.useRecoveryCode'));
      await tester.pump();
      expect(find.text('Recovery code'), findsOneWidget);

      await tester.enterText(
        byKey('twoFactorChallenge.code'),
        'ABCD-EFGH-JKMN-PQRS',
      );
      await tester.tap(byKey('twoFactorChallenge.submit'));
      await tester.pump();

      expect(fake.verified.single.recoveryCode, 'ABCD-EFGH-JKMN-PQRS');
      expect(container.read(sessionProvider), isA<SignedIn>());
    });

    testWidgets('Given an emailed code went astray '
        'When a fresh one is asked for '
        "Then the API's word is shown, and nothing about the account (AF-05)", (
      tester,
    ) async {
      final fake = credentials()
        ..resendAnswer = () => const Success('A new code is on its way.');
      await pumpChallenge(tester, challenged(fake));

      await tester.tap(byKey('twoFactorChallenge.resend'));
      await tester.pump();

      expect(fake.resent, ['challenge-token']);
      expect(find.text('A new code is on its way.'), findsOneWidget);
    });

    testWidgets('Given the challenge is left to expire '
        'When its time runs out '
        'Then it is discarded with the reason (AF-03)', (tester) async {
      var now = issued;
      final container = challenged(credentials(), clock: () => now);
      await pumpChallenge(tester, container);

      now = issued.add(const Duration(minutes: 5, seconds: 1));
      await tester.pump(const Duration(minutes: 5, seconds: 1));

      expect(
        container.read(sessionProvider),
        isA<SignedOut>().having((s) => s.reason, 'reason', challengeExpired),
      );
    });

    testWidgets('Given an outstanding challenge '
        'When the user chooses to sign in again '
        'Then the challenge is discarded and nothing is reachable (AF-04)', (
      tester,
    ) async {
      final container = challenged(credentials());
      await pumpChallenge(tester, container);

      await tester.tap(byKey('twoFactorChallenge.startOver'));
      await tester.pump();

      expect(container.read(sessionProvider), isA<SignedOut>());
    });

    testWidgets('Given no challenge is held '
        'When the screen is shown '
        'Then it says so and offers sign-in, not a code field (empty)', (
      tester,
    ) async {
      await pumpChallenge(tester, containerWith(credentials()));

      expect(
        find.text('There is no sign-in waiting to be confirmed.'),
        findsOneWidget,
      );
      expect(byKey('twoFactorChallenge.code'), findsNothing);
      expect(byKey('twoFactorChallenge.startOver'), findsOneWidget);
    });
  });
}
