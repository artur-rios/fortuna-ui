import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/auth/data/credentials_repository.dart';
import 'package:fortuna_ui/features/auth/data/google_identity.dart';
import 'package:fortuna_ui/features/auth/state/sign_in_controller.dart';
import 'package:fortuna_ui/features/auth/ui/sign_in_screen.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import 'sign_in_controller_test.dart' show FakeCredentials, tokenFor;

/// The platform's Google sign-in, without its platform channel.
class _MockGoogleSignIn extends Mock implements GoogleSignIn {}

/// An account the platform sign-in hands back.
class _MockGoogleAccount extends Mock implements GoogleSignInAccount {}

/// Answers as the platform sheet would, without one.
class FakeGoogle implements GoogleIdentityService {
  FakeGoogle(this.outcome);

  GoogleIdentityOutcome outcome;
  int attempts = 0;

  @override
  Future<GoogleIdentityOutcome> obtainIdToken() async {
    attempts++;
    return outcome;
  }
}

/// Builds the overrides these tests share.
///
/// Inlined at each use rather than returned from a helper: Riverpod's
/// `Override` is sealed and not exported, so a shared list cannot be typed.
ProviderContainer containerWith({
  required FakeCredentials credentials,
  GoogleIdentityService? google,
  String googleClientId = 'client-id.apps.googleusercontent.com',
}) {
  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(
        AppConfig(
          apiBaseUrl: 'https://fortuna.example',
          googleClientId: googleClientId,
          transport: Transport.http,
          databasePath: '',
        ),
      ),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      coreLibraryProbeProvider.overrideWithValue(
        const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
      ),
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      credentialsRepositoryProvider.overrideWithValue(credentials),
      if (google != null)
        googleIdentityServiceProvider.overrideWithValue(google),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> pumpSignIn(
  WidgetTester tester, {
  required FakeCredentials credentials,
  GoogleIdentityService? google,
  String googleClientId = 'client-id.apps.googleusercontent.com',
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(
          AppConfig(
            apiBaseUrl: 'https://fortuna.example',
            googleClientId: googleClientId,
            transport: Transport.http,
            databasePath: '',
          ),
        ),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
        ),
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        credentialsRepositoryProvider.overrideWithValue(credentials),
        if (google != null)
          googleIdentityServiceProvider.overrideWithValue(google),
      ],
      child: const MaterialApp(home: SignInScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('googleIdentityServiceProvider', () {
    test(
      'Given a build with no Google client configured '
      'When the service is asked for '
      'Then there is none, so the option cannot be offered (UC-05 AF-04)',
      () {
        final container = containerWith(
          credentials: FakeCredentials(
            (_, _) =>
                const Failure(message: 'x', kind: FailureKind.serverError),
          ),
          googleClientId: '',
        );

        expect(container.read(googleIdentityServiceProvider), isNull);
      },
    );

    test('Given a build carrying a Google client id '
        'When the service is asked for '
        'Then one exists', () {
      final container = containerWith(
        credentials: FakeCredentials(
          (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
        ),
      );

      expect(container.read(googleIdentityServiceProvider), isNotNull);
    });
  });

  group('PlatformGoogleIdentityService.obtainIdToken', () {
    late _MockGoogleSignIn signIn;

    setUp(() {
      signIn = _MockGoogleSignIn();
      when(() => signIn.initialize(clientId: any(named: 'clientId')))
          .thenAnswer((_) async {});
    });

    PlatformGoogleIdentityService service() => PlatformGoogleIdentityService(
      clientId: 'client-id.apps.googleusercontent.com',
      signIn: signIn,
    );

    void signsInWith(String? idToken) {
      final account = _MockGoogleAccount();
      when(() => account.authentication)
          .thenReturn(GoogleSignInAuthentication(idToken: idToken));
      when(() => signIn.authenticate()).thenAnswer((_) async => account);
    }

    void refusesWith(GoogleSignInException exception) =>
        when(() => signIn.authenticate()).thenThrow(exception);

    test('Given Google completes the sign-in with an ID token '
        'When a token is asked for '
        'Then that token is obtained, after initializing with the client id '
        '(UC-05 main flow)', () async {
      signsInWith('google-id-token');

      final outcome = await service().obtainIdToken();

      expect(
        outcome,
        isA<GoogleIdentityObtained>().having(
          (obtained) => obtained.idToken,
          'idToken',
          'google-id-token',
        ),
      );
      verify(
        () =>
            signIn.initialize(clientId: 'client-id.apps.googleusercontent.com'),
      ).called(1);
    });

    test('Given a sign-in that already ran '
        'When a token is asked for again '
        'Then Google is not initialized a second time', () async {
      signsInWith('google-id-token');
      final google = service();

      await google.obtainIdToken();
      await google.obtainIdToken();

      verify(() => signIn.initialize(clientId: any(named: 'clientId')))
          .called(1);
      verify(() => signIn.authenticate()).called(2);
    });

    test('Given Google completes the sign-in without a usable ID token '
        'When a token is asked for '
        'Then Google is unavailable, rather than an empty token being sent '
        '(UC-05 AF-02)', () async {
      for (final idToken in [null, '']) {
        signsInWith(idToken);

        final outcome = await service().obtainIdToken();

        expect(
          outcome,
          isA<GoogleIdentityUnavailable>().having(
            (unavailable) => unavailable.reason,
            'reason',
            'Google did not return a usable sign-in token.',
          ),
        );
      }
    });

    test('Given the user closes the Google sheet '
        'When a token is asked for '
        'Then it is a cancellation, not a failure, and the next attempt needs '
        'no new initialization (UC-05 AF-01)', () async {
      refusesWith(
        const GoogleSignInException(code: GoogleSignInExceptionCode.canceled),
      );
      final google = service();

      final outcome = await google.obtainIdToken();
      await google.obtainIdToken();

      expect(outcome, isA<GoogleIdentityCancelled>());
      verify(() => signIn.initialize(clientId: any(named: 'clientId')))
          .called(1);
    });

    test('Given Google refuses for any other reason '
        'When a token is asked for '
        "Then Google is unavailable with Google's description, and the next "
        'attempt initializes again (UC-05 AF-02)', () async {
      refusesWith(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.clientConfigurationError,
          description: 'The client id is not configured for this app.',
        ),
      );
      final google = service();

      final outcome = await google.obtainIdToken();
      await google.obtainIdToken();

      expect(
        outcome,
        isA<GoogleIdentityUnavailable>().having(
          (unavailable) => unavailable.reason,
          'reason',
          'The client id is not configured for this app.',
        ),
      );
      verify(() => signIn.initialize(clientId: any(named: 'clientId')))
          .called(2);
    });

    test('Given Google refuses without a description '
        'When a token is asked for '
        'Then Google is unavailable with a plain sentence', () async {
      refusesWith(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.unknownError,
        ),
      );

      final outcome = await service().obtainIdToken();

      expect(
        outcome,
        isA<GoogleIdentityUnavailable>().having(
          (unavailable) => unavailable.reason,
          'reason',
          'Google sign-in could not be completed.',
        ),
      );
    });

    test('Given Google cannot even be initialized '
        'When a token is asked for '
        'Then Google is unavailable with the error, and the next attempt '
        'initializes again rather than staying stuck', () async {
      var initializations = 0;
      when(() => signIn.initialize(clientId: any(named: 'clientId')))
          .thenAnswer((_) async {
            initializations++;
            if (initializations == 1) throw StateError('no platform plugin');
          });
      signsInWith('google-id-token');
      final google = service();

      final first = await google.obtainIdToken();
      final second = await google.obtainIdToken();

      expect(
        first,
        isA<GoogleIdentityUnavailable>().having(
          (unavailable) => unavailable.reason,
          'reason',
          'Google sign-in could not be completed '
              '(Bad state: no platform plugin).',
        ),
      );
      expect(second, isA<GoogleIdentityObtained>());
      expect(initializations, 2);
    });
  });

  group('SignInController.signInWithGoogle', () {
    test(
      'Given Google returns an ID token the API accepts '
      'When it is exchanged '
      'Then a session is held and the token stored (UC-05 main flow)',
      () async {
        final token = tokenFor(subject: 'google-owner');
        final credentials =
            FakeCredentials(
                (_, _) =>
                    const Failure(message: 'x', kind: FailureKind.serverError),
              )
              ..googleAnswer = (_) =>
                  Success(SignInGranted(token: token, emailVerified: true));

        final container = containerWith(
          credentials: credentials,
          google: FakeGoogle(const GoogleIdentityObtained('google-id-token')),
        );

        await container
            .read(signInControllerProvider.notifier)
            .signInWithGoogle();

        expect(container.read(signInControllerProvider), isA<SignInDone>());
        // FR-SE-22: exactly the token Google issued, submitted to the API and
        // nowhere else.
        expect(credentials.exchangedIdTokens, ['google-id-token']);

        final session = container.read(sessionProvider);
        expect(session, isA<SignedIn>());
        expect((session as SignedIn).subjectReference, 'google-owner');
        expect(await container.read(tokenStoreProvider).read(), token);
      },
    );

    test('Given the user closes the Google sheet '
        'When nothing comes of it '
        'Then the screen returns to ready with no error and nothing changed '
        '(UC-05 AF-01)', () async {
      final credentials = FakeCredentials(
        (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
      );
      final container = containerWith(
        credentials: credentials,
        google: FakeGoogle(const GoogleIdentityCancelled()),
      );

      await container
          .read(signInControllerProvider.notifier)
          .signInWithGoogle();

      final state = container.read(signInControllerProvider);
      expect(state, isA<SignInReady>());
      // The point of AF-01: a cancellation is never shown as a failure.
      expect(state.message, isNull);
      expect(credentials.exchangedIdTokens, isEmpty);
      expect(container.read(sessionProvider), isA<SignedOut>());
    });

    test(
      'Given Google returns no usable token '
      'When sign-in is attempted '
      'Then it is reported and nothing is sent to the API (UC-05 AF-02)',
      () async {
        final credentials = FakeCredentials(
          (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
        );
        final container = containerWith(
          credentials: credentials,
          google: FakeGoogle(
            const GoogleIdentityUnavailable(
              'Google did not return a usable sign-in token.',
            ),
          ),
        );

        await container
            .read(signInControllerProvider.notifier)
            .signInWithGoogle();

        final state = container.read(signInControllerProvider);
        expect(state, isA<SignInRefused>());
        expect(state.message, 'Google did not return a usable sign-in token.');
        expect(credentials.exchangedIdTokens, isEmpty);
      },
    );

    test('Given the API rejects the Google token '
        'When it answers '
        'Then its own reason is presented (UC-05 AF-03)', () async {
      const reason = 'That Google account is not permitted on this instance.';
      final credentials =
          FakeCredentials(
              (_, _) =>
                  const Failure(message: 'x', kind: FailureKind.serverError),
            )
            ..googleAnswer = (_) =>
                const Failure(message: reason, kind: FailureKind.forbidden);

      final container = containerWith(
        credentials: credentials,
        google: FakeGoogle(const GoogleIdentityObtained('google-id-token')),
      );

      await container
          .read(signInControllerProvider.notifier)
          .signInWithGoogle();

      final state = container.read(signInControllerProvider);
      expect(state, isA<SignInRefused>());
      expect(state.message, reason);
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
    });

    test('Given the instance cannot be reached '
        'When the Google token is exchanged '
        'Then a lost connection is reported, as a failure of the Google '
        'attempt (UC-05 AF-06, #159)', () async {
      final credentials =
          FakeCredentials(
              (_, _) =>
                  const Failure(message: 'x', kind: FailureKind.serverError),
            )
            ..googleAnswer = (_) => const Failure(
              message: 'The instance could not be reached.',
              kind: FailureKind.unreachable,
            );
      final container = containerWith(
        credentials: credentials,
        google: FakeGoogle(const GoogleIdentityObtained('google-id-token')),
      );

      await container
          .read(signInControllerProvider.notifier)
          .signInWithGoogle();

      final state = container.read(signInControllerProvider);
      expect(
        state,
        isA<SignInUnreachable>().having(
          (unreachable) => unreachable.attempt,
          'attempt',
          SignInAttempt.google,
        ),
      );
      expect(state.message, 'The instance could not be reached.');
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
      // Nothing is replayed by itself (UC-05 AF-06).
      expect(credentials.exchangedIdTokens, ['google-id-token']);
      expect(credentials.submitted, isEmpty);
    });

    test(
      'Given the account already has a password and will not be linked '
      'When the API refuses '
      'Then its reason stands and the credential path remains (UC-05 AF-05)',
      () async {
        const reason =
            'This address already has a password. Sign in with it instead.';
        final credentials =
            FakeCredentials(
                (_, _) =>
                    const Failure(message: 'x', kind: FailureKind.serverError),
              )
              ..googleAnswer = (_) =>
                  const Failure(message: reason, kind: FailureKind.conflict);

        final container = containerWith(
          credentials: credentials,
          google: FakeGoogle(const GoogleIdentityObtained('google-id-token')),
        );

        await container
            .read(signInControllerProvider.notifier)
            .signInWithGoogle();

        expect(container.read(signInControllerProvider).message, reason);
      },
    );

    test('Given a build that cannot offer Google sign-in '
        'When it is asked for anyway '
        'Then nothing happens (UC-05 AF-04)', () async {
      final credentials = FakeCredentials(
        (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
      );
      final container = containerWith(
        credentials: credentials,
        googleClientId: '',
      );

      await container
          .read(signInControllerProvider.notifier)
          .signInWithGoogle();

      expect(container.read(signInControllerProvider), isA<SignInReady>());
      expect(credentials.exchangedIdTokens, isEmpty);
    });

    // UC-48 AF-07: Google started from the sign-up screen carries the
    // invitation field's code, under the form's rules (FR-SE-34).
    for (final (given, code, sent) in [
      ('surrounding spaces', '  ABCD-1234 ', 'ABCD-1234'),
      ('no code', null, null),
      ('a blank code', '   ', null),
      ('a code of 64 characters', 'A' * 64, 'A' * 64),
    ]) {
      test(
        'Given $given '
        'When Google sign-in is chosen '
        'Then the exchange carries ${sent == null ? 'no code' : 'it trimmed'}',
        () async {
          final credentials =
              FakeCredentials(
                  (_, _) => const Failure(
                    message: 'x',
                    kind: FailureKind.serverError,
                  ),
                )
                ..googleAnswer = (_) => Success(
                  SignInGranted(token: tokenFor(), emailVerified: true),
                );
          final container = containerWith(
            credentials: credentials,
            google: FakeGoogle(const GoogleIdentityObtained('google-id-token')),
          );

          await container
              .read(signInControllerProvider.notifier)
              .signInWithGoogle(invitationCode: code);

          expect(credentials.exchangedIdTokens, ['google-id-token']);
          expect(credentials.exchangedInvitationCodes, [sent]);
          expect(container.read(signInControllerProvider), isA<SignInDone>());
        },
      );
    }

    test('Given a code of 65 characters '
        'When Google sign-in is chosen '
        'Then it is refused in the form and Google is not asked', () async {
      final credentials = FakeCredentials(
        (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
      );
      final google = FakeGoogle(
        const GoogleIdentityObtained('google-id-token'),
      );
      final container = containerWith(credentials: credentials, google: google);

      await container
          .read(signInControllerProvider.notifier)
          .signInWithGoogle(invitationCode: 'A' * 65);

      final state = container.read(signInControllerProvider);
      expect(state, isA<SignInInvalid>());
      expect(state.message, 'Use the code as it appears in your invitation.');
      expect(google.attempts, 0);
      expect(credentials.exchangedIdTokens, isEmpty);
    });

    for (final (kind, reason) in [
      (FailureKind.invalidInput, 'This invitation code is not valid.'),
      (
        FailureKind.forbidden,
        'This scope accepts registrations by invitation only.',
      ),
      (FailureKind.conflict, 'A person with this email already exists.'),
    ]) {
      test('Given a code Google sign-in carried '
          'When the API refuses it (${kind.name}) '
          "Then its message is shown where Google's failures show "
          '(UC-48 AF-05, AF-08, AF-09)', () async {
        final credentials = FakeCredentials(
          (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
        )..googleAnswer = (_) => Failure(message: reason, kind: kind);
        final container = containerWith(
          credentials: credentials,
          google: FakeGoogle(const GoogleIdentityObtained('google-id-token')),
        );

        await container
            .read(signInControllerProvider.notifier)
            .signInWithGoogle(invitationCode: 'ABCD-1234');

        final state = container.read(signInControllerProvider);
        expect(state, isA<SignInRefused>());
        expect(state.message, reason);
        expect(container.read(sessionProvider).isAuthenticated, isFalse);
      });
    }
  });

  group('SignInScreen with Google', () {
    testWidgets('Given an instance with Google enabled '
        'When the screen is shown '
        'Then the Google option is offered', (tester) async {
      await pumpSignIn(
        tester,
        credentials: FakeCredentials(
          (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
        ),
        google: FakeGoogle(const GoogleIdentityCancelled()),
      );

      expect(find.byKey(const Key('signIn.google')), findsOneWidget);
    });

    testWidgets('Given an instance without Google enabled '
        'When the screen is shown '
        'Then the option is not offered at all (UC-05 AF-04)', (tester) async {
      await pumpSignIn(
        tester,
        credentials: FakeCredentials(
          (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
        ),
        googleClientId: '',
      );

      expect(find.byKey(const Key('signIn.google')), findsNothing);
      // The credential path is unaffected.
      expect(find.byKey(const Key('signIn.submit')), findsOneWidget);
    });

    testWidgets('Given the user cancels the Google sheet '
        'When it closes '
        'Then no error is shown and the credential path is still there '
        '(UC-05 AF-01)', (tester) async {
      await pumpSignIn(
        tester,
        credentials: FakeCredentials(
          (_, _) => const Failure(message: 'x', kind: FailureKind.serverError),
        ),
        google: FakeGoogle(const GoogleIdentityCancelled()),
      );

      await tester.tap(find.byKey(const Key('signIn.google')));
      await tester.pumpAndSettle();

      expect(find.byType(TextButton), findsWidgets);
      expect(find.textContaining('could not'), findsNothing);
      expect(find.byKey(const Key('signIn.submit')), findsOneWidget);
    });

    testWidgets('Given a Google sign-in that could not reach the instance '
        'When the retry is used '
        'Then Google is asked again and the password form is not submitted '
        '(UC-05 AF-06, #159)', (tester) async {
      final google = FakeGoogle(
        const GoogleIdentityObtained('google-id-token'),
      );
      final credentials =
          FakeCredentials(
              (_, _) =>
                  const Failure(message: 'x', kind: FailureKind.serverError),
            )
            ..googleAnswer = (_) => const Failure(
              message: 'The instance could not be reached.',
              kind: FailureKind.unreachable,
            );
      await pumpSignIn(tester, credentials: credentials, google: google);

      await tester.tap(find.byKey(const Key('signIn.google')));
      await tester.pumpAndSettle();
      expect(find.text('The instance could not be reached.'), findsOneWidget);
      // Nothing is retried until the user asks.
      expect(google.attempts, 1);

      await tester.tap(find.byKey(const Key('signIn.retry')));
      await tester.pumpAndSettle();

      expect(google.attempts, 2);
      expect(credentials.exchangedIdTokens, [
        'google-id-token',
        'google-id-token',
      ]);
      expect(credentials.submitted, isEmpty);
      expect(
        find.textContaining('email address for your account'),
        findsNothing,
      );
      expect(find.text('The instance could not be reached.'), findsOneWidget);
    });
  });
}
