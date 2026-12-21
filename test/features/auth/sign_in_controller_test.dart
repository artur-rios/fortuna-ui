import 'dart:convert';

import 'package:dio/dio.dart' show Headers, ResponseBody;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart'
    show instanceUnreachableMessage;
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/auth/data/credentials_repository.dart';
import 'package:fortuna_ui/features/auth/data/google_identity.dart';
import 'package:fortuna_ui/features/auth/state/sign_in_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/held_sign_in.dart';

import '../../support/api_stub.dart' show ApiStub;
import '../../support/copy_instance.dart';

/// When every [tokenFor] token expires: one fixed instant, far ahead of any
/// clock a test runs on, so two tokens made for the same claims are equal
/// (a token's `exp` read from the wall clock differed across a second).
final _tokenExpiry = DateTime.utc(2100);

/// A token the client can actually read, so `grant` reaches a real session.
String tokenFor({int role = 1, String subject = 'user-1'}) {
  String segment(Map<String, Object?> claims) =>
      base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');

  return '${segment({'alg': 'none'})}.'
      '${segment({'id': subject, 'role': role, 'exp': _tokenExpiry.millisecondsSinceEpoch ~/ 1000})}.signature';
}

class FakeCredentials implements CredentialsRepository {
  FakeCredentials(this.answer);

  Result<SignInOutcome> Function(String email, String password) answer;
  final List<({String email, String password})> submitted = [];

  @override
  Future<Result<SignInOutcome>> signIn({
    required String email,
    required String password,
  }) async {
    submitted.add((email: email, password: password));
    return answer(email, password);
  }

  /// What the Google exchange answers, and what it was handed.
  Result<SignInGranted> Function(String idToken) googleAnswer = (_) =>
      const Failure(message: 'not used here', kind: FailureKind.serverError);
  final List<String> exchangedIdTokens = [];

  /// The invitation code each exchange carried, in the same order.
  final List<String?> exchangedInvitationCodes = [];

  @override
  Future<Result<SignInGranted>> exchangeGoogleIdToken(
    String idToken, {
    String? invitationCode,
  }) async {
    exchangedIdTokens.add(idToken);
    exchangedInvitationCodes.add(invitationCode);
    return googleAnswer(idToken);
  }

  @override
  Future<Result<SignInGranted>> verifyTwoFactor({
    required String challengeToken,
    String? code,
    String? recoveryCode,
  }) async {
    verified.add((
      challengeToken: challengeToken,
      code: code,
      recoveryCode: recoveryCode,
    ));
    return verifyAnswer();
  }

  /// What a second factor is answered with, and what each submission carried.
  Result<SignInGranted> Function() verifyAnswer = () =>
      const Failure(message: 'not used here', kind: FailureKind.serverError);
  final List<({String challengeToken, String? code, String? recoveryCode})>
  verified = [];

  /// What a resend is answered with, and the challenges it was asked for.
  Result<String> Function() resendAnswer = () =>
      const Success('A new code was sent to your email.');
  final List<String> resent = [];

  @override
  Future<Result<String>> resendChallengeCode({
    required String challengeToken,
  }) async {
    resent.add(challengeToken);
    return resendAnswer();
  }
}

/// Answers as the platform's Google sheet would, without one.
class FixedGoogleIdentity implements GoogleIdentityService {
  const FixedGoogleIdentity(this.outcome);

  final GoogleIdentityOutcome outcome;

  @override
  Future<GoogleIdentityOutcome> obtainIdToken() async => outcome;
}

ProviderContainer containerWith(
  CredentialsRepository credentials, {
  GoogleIdentityService? google,
  Clock? clock,
  List<Override> extra = const [],
  PreferencesStore? preferences,
}) {
  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(
        const AppConfig(
          apiBaseUrl: 'https://fortuna.example',
          googleClientId: '',
          transport: Transport.http,
          databasePath: '',
        ),
      ),
      preferencesStoreProvider.overrideWithValue(
        preferences ?? InMemoryPreferencesStore(),
      ),
      coreLibraryProbeProvider.overrideWithValue(
        const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
      ),
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      credentialsRepositoryProvider.overrideWithValue(credentials),
      if (google != null)
        googleIdentityServiceProvider.overrideWithValue(google),
      if (clock != null) clockProvider.overrideWithValue(clock),
      ...extra,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('SignInController.isPlausibleEmail', () {
    test('Given an address that could be real '
        'When it is checked '
        'Then it is accepted, because the API decides and not this client '
        '(FR-DA-15)', () {
      for (final email in [
        'someone@example.com',
        'a+tag@sub.domain.example',
        'x@y.z',
      ]) {
        expect(SignInController.isPlausibleEmail(email), isTrue, reason: email);
      }
    });

    test('Given something that cannot be an address '
        'When it is checked '
        'Then it is rejected in the form (UC-03 AF-01)', () {
      for (final email in [
        '',
        '   ',
        'someone',
        '@example.com',
        'a@',
        'a@b c',
      ]) {
        expect(
          SignInController.isPlausibleEmail(email),
          isFalse,
          reason: '"$email"',
        );
      }
    });
  });

  group('SignInController.submit', () {
    test(
      'Given a malformed address '
      'When it is submitted '
      'Then it is rejected and nothing reaches the API (UC-03 AF-01)',
      () async {
        final credentials = FakeCredentials(
          (_, _) =>
              Success(SignInGranted(token: tokenFor(), emailVerified: true)),
        );
        final container = containerWith(credentials);

        await container
            .read(signInControllerProvider.notifier)
            .submit(email: 'nonsense', password: 'secret');

        expect(container.read(signInControllerProvider), isA<SignInInvalid>());
        expect(credentials.submitted, isEmpty);
      },
    );

    test(
      'Given an empty password '
      'When it is submitted '
      'Then it is rejected and nothing reaches the API (UC-03 AF-01)',
      () async {
        final credentials = FakeCredentials(
          (_, _) =>
              Success(SignInGranted(token: tokenFor(), emailVerified: true)),
        );
        final container = containerWith(credentials);

        await container
            .read(signInControllerProvider.notifier)
            .submit(email: 'someone@example.com', password: '');

        expect(container.read(signInControllerProvider), isA<SignInInvalid>());
        expect(credentials.submitted, isEmpty);
      },
    );

    test(
      'Given valid credentials the API accepts '
      'When they are submitted '
      'Then a session is held and the token is stored (UC-03 main flow)',
      () async {
        final token = tokenFor(subject: 'owner-7');
        final container = containerWith(
          FakeCredentials(
            (_, _) => Success(SignInGranted(token: token, emailVerified: true)),
          ),
        );

        await container
            .read(signInControllerProvider.notifier)
            .submit(email: '  someone@example.com ', password: 'secret');

        expect(container.read(signInControllerProvider), isA<SignInDone>());

        final session = container.read(sessionProvider);
        expect(session, isA<SignedIn>());
        expect((session as SignedIn).subjectReference, 'owner-7');
        expect(session.isAuthenticated, isTrue);
        expect(await container.read(tokenStoreProvider).read(), token);
      },
    );

    test('Given an address with surrounding spaces '
        'When it is submitted '
        'Then the API receives it trimmed', () async {
      final credentials = FakeCredentials(
        (_, _) =>
            Success(SignInGranted(token: tokenFor(), emailVerified: true)),
      );
      final container = containerWith(credentials);

      await container
          .read(signInControllerProvider.notifier)
          .submit(email: '  someone@example.com  ', password: 'secret');

      expect(credentials.submitted.single.email, 'someone@example.com');
    });

    test('Given the API refuses the credentials '
        'When it answers '
        'Then its single message is shown and no cause is distinguished '
        '(UC-03 AF-02, FR-SE-23)', () async {
      const refusal =
          'That email address and password do not match an account.';
      final container = containerWith(
        FakeCredentials(
          (_, _) => const Failure(
            message: refusal,
            kind: FailureKind.unauthenticated,
          ),
        ),
      );

      await container
          .read(signInControllerProvider.notifier)
          .submit(email: 'someone@example.com', password: 'wrong');

      final state = container.read(signInControllerProvider);
      expect(state, isA<SignInRefused>());
      // Exactly what the API said, unaltered.
      expect(state.message, refusal);
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
    });

    test(
      'Given the account has two-factor active '
      'When the API answers with a challenge '
      'Then the challenge is held and grants nothing (UC-03 AF-03, BR-19)',
      () async {
        final expiry = DateTime.now().add(const Duration(minutes: 5));
        final container = containerWith(
          FakeCredentials(
            (_, _) => Success(
              SignInChallenged(
                challengeToken: 'challenge-abc',
                methods: const ['authenticator', 'email'],
                expiresAt: expiry,
              ),
            ),
          ),
        );

        await container
            .read(signInControllerProvider.notifier)
            .submit(email: 'someone@example.com', password: 'secret');

        final session = container.read(sessionProvider);
        expect(session, isA<ChallengePending>());
        expect((session as ChallengePending).challengeToken, 'challenge-abc');
        expect(session.methods, ['authenticator', 'email']);
        // The whole point: a challenge is not a session.
        expect(session.isAuthenticated, isFalse);
        expect(await container.read(tokenStoreProvider).read(), isNull);
      },
    );

    test('Given the instance cannot be reached '
        'When credentials are submitted '
        'Then a lost connection is reported and a retry is possible '
        '(UC-03 AF-04)', () async {
      final container = containerWith(
        FakeCredentials(
          (_, _) => const Failure(
            message: 'The instance could not be reached.',
            kind: FailureKind.unreachable,
          ),
        ),
      );

      await container
          .read(signInControllerProvider.notifier)
          .submit(email: 'someone@example.com', password: 'secret');

      final state = container.read(signInControllerProvider);
      expect(
        state,
        isA<SignInUnreachable>().having(
          (unreachable) => unreachable.attempt,
          'attempt',
          SignInAttempt.password,
        ),
      );
      expect(state.message, 'The instance could not be reached.');
    });

    test("Given a reverse proxy's 502 page while the API is down "
        'When credentials are submitted '
        'Then it reads as an unreachable instance, and a retry is possible '
        '(UC-03 AF-04, #156)', () async {
      final stub = ApiStub(
        (_) => ResponseBody.fromString(
          '<html><body><h1>502 Bad Gateway</h1></body></html>',
          502,
          headers: {
            Headers.contentTypeHeader: ['text/html'],
          },
        ),
      );
      final container = containerWith(
        HttpCredentialsRepository.fromDio(stub.dio),
      );

      await container
          .read(signInControllerProvider.notifier)
          .submit(email: 'someone@example.com', password: 'secret');

      final state = container.read(signInControllerProvider);
      expect(stub.request.path, '/api/auth/login');
      expect(
        state,
        isA<SignInUnreachable>().having(
          (unreachable) => unreachable.attempt,
          'attempt',
          SignInAttempt.password,
        ),
      );
      expect(state.message, instanceUnreachableMessage);
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
    });

    test("Given a reverse proxy's 502 page while the API is down "
        'When a Google sign-in is exchanged '
        'Then it reads as an unreachable instance, and the retry is of Google '
        '(UC-05 AF-06, #156, #159)', () async {
      final stub = ApiStub(
        (_) => ResponseBody.fromString(
          '<html><body><h1>502 Bad Gateway</h1></body></html>',
          502,
          headers: {
            Headers.contentTypeHeader: ['text/html'],
          },
        ),
      );
      final container = containerWith(
        HttpCredentialsRepository.fromDio(stub.dio),
        google: const FixedGoogleIdentity(
          GoogleIdentityObtained('google-id-token'),
        ),
      );

      await container
          .read(signInControllerProvider.notifier)
          .signInWithGoogle();

      final state = container.read(signInControllerProvider);
      expect(stub.request.path, '/api/auth/google');
      expect(
        state,
        isA<SignInUnreachable>().having(
          (unreachable) => unreachable.attempt,
          'attempt',
          SignInAttempt.google,
        ),
      );
      expect(state.message, instanceUnreachableMessage);
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
    });

    test('Given the API refuses because the address is unverified '
        'When it answers '
        'Then its reason is shown and the verification path is offered '
        '(UC-03 AF-06)', () async {
      const reason = 'Verify your email address before signing in.';
      final container = containerWith(
        FakeCredentials(
          (_, _) => const Failure(message: reason, kind: FailureKind.forbidden),
        ),
      );

      await container
          .read(signInControllerProvider.notifier)
          .submit(email: 'someone@example.com', password: 'secret');

      final state = container.read(signInControllerProvider);
      expect(state, isA<SignInNeedsVerification>());
      expect(state.message, reason);
    });

    test(
      'Given a failed sign-in '
      'When it has been reported '
      'Then the session is signed out rather than left authenticating',
      () async {
        final container = containerWith(
          FakeCredentials(
            (_, _) => const Failure(
              message: 'No.',
              kind: FailureKind.unauthenticated,
            ),
          ),
        );

        await container
            .read(signInControllerProvider.notifier)
            .submit(email: 'someone@example.com', password: 'secret');

        expect(container.read(sessionProvider), isA<SignedOut>());
      },
    );

    test('Given the API issues a token this client cannot read '
        'When it is granted '
        'Then it is refused rather than half-accepted', () async {
      final container = containerWith(
        FakeCredentials(
          (_, _) => const Success(
            SignInGranted(token: 'not-a-jwt', emailVerified: true),
          ),
        ),
      );

      await container
          .read(signInControllerProvider.notifier)
          .submit(email: 'someone@example.com', password: 'secret');

      expect(container.read(signInControllerProvider), isA<SignInRefused>());
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
      expect(await container.read(tokenStoreProvider).read(), isNull);
    });

    test('Given a rejection is showing '
        'When the user edits a field '
        'Then it clears so the correction is not masked', () async {
      final container = containerWith(
        FakeCredentials(
          (_, _) =>
              const Failure(message: 'No.', kind: FailureKind.unauthenticated),
        ),
      );
      final controller = container.read(signInControllerProvider.notifier);

      await controller.submit(email: 'someone@example.com', password: 'x');
      expect(container.read(signInControllerProvider), isA<SignInRefused>());

      controller.reset();
      expect(container.read(signInControllerProvider), isA<SignInReady>());
    });
  });

  group('SignInController in a copy', () {
    final copyOfUser1 = instanceConfigProvider.overrideWith(
      () => CopyInstance('user-1'),
    );

    SignInController signInOf(ProviderContainer container) {
      container.listen(signInControllerProvider, (_, _) {});
      return container.read(signInControllerProvider.notifier);
    }

    FakeCredentials signingInAs(String subject) => FakeCredentials(
      (_, _) => Success(
        SignInGranted(token: tokenFor(subject: subject), emailVerified: true),
      ),
    );

    test('GivenCopyOfA_WhenASignsIn_ThenGrantedVerified (FR-SE-36)', () async {
      final container = containerWith(
        signingInAs('user-1'),
        extra: [copyOfUser1],
      );

      await signInOf(container)
          .submit(email: 'a@example.com', password: 'secret');

      final session = container.read(sessionProvider) as SignedIn;
      expect(session.server, ServerSession.verified);
      expect(session.subjectReference, 'user-1');
      expect(container.read(signInControllerProvider), isA<SignInDone>());
      expect(container.read(heldSignInProvider), isNull);
    });

    test(
      'GivenCopyOfA_WhenBSignsIn_ThenHeldNotGranted (UC-60 AF-04)',
      () async {
        final writes = <PreferenceKey>[];
        final container = containerWith(
          signingInAs('user-2'),
          extra: [copyOfUser1],
          preferences: _RecordingPreferences(writes),
        );

        await signInOf(container)
            .submit(email: 'b@example.com', password: 'secret');

        final state = container.read(signInControllerProvider);
        expect(state, isA<SignInHeldByCopy>());
        expect(state.message, isNotEmpty);
        expect(container.read(sessionProvider), isA<SignedOut>());
        final held = container.read(heldSignInProvider)!;
        expect(held.subject, 'user-2');
        expect(held.token, tokenFor(subject: 'user-2'));
        // In memory only: nothing reached the token store or the preferences.
        expect(await container.read(tokenStoreProvider).read(), isNull);
        expect(writes, isEmpty);
      },
    );

    test(
      'GivenCopyEndedAndBSignsIn_WhenHeld_ThenCopySessionKept (UC-60 AF-04)',
      () async {
        final container = containerWith(
          signingInAs('user-2'),
          extra: [copyOfUser1],
        );
        await container
            .read(sessionProvider.notifier)
            .grant(
              token: 't',
              session: const SignedIn(
                role: Role.accountOwner,
                mode: AppMode.connected,
                subjectReference: 'user-1',
                server: ServerSession.ended,
              ),
            );
        await container.read(tokenStoreProvider).clear();

        await signInOf(container)
            .submit(email: 'b@example.com', password: 'secret');

        expect(
          container.read(signInControllerProvider),
          isA<SignInHeldByCopy>(),
        );
        final session = container.read(sessionProvider) as SignedIn;
        expect(session.server, ServerSession.ended);
        expect(session.subjectReference, 'user-1');
      },
    );

    test(
      'GivenCopyEnded_WhenSignInRefused_ThenCopySessionKept (FR-SY-06)',
      () async {
        final container = containerWith(
          FakeCredentials(
            (_, _) => const Failure(
              message: 'Nope.',
              kind: FailureKind.unauthenticated,
            ),
          ),
          extra: [copyOfUser1],
        );
        await container
            .read(sessionProvider.notifier)
            .grant(
              token: 't',
              session: const SignedIn(
                role: Role.accountOwner,
                mode: AppMode.connected,
                subjectReference: 'user-1',
                server: ServerSession.ended,
              ),
            );
        await container.read(tokenStoreProvider).clear();

        await signInOf(container)
            .submit(email: 'a@example.com', password: 'wrong');

        expect(container.read(signInControllerProvider), isA<SignInRefused>());
        final session = container.read(sessionProvider) as SignedIn;
        expect(session.server, ServerSession.ended);
      },
    );

    test('GivenHeldSignIn_WhenDropped_ThenForgotten (UC-60 AF-04)', () async {
      final container = containerWith(
        signingInAs('user-2'),
        extra: [copyOfUser1],
      );
      await signInOf(container)
          .submit(email: 'b@example.com', password: 'secret');

      container.read(heldSignInProvider.notifier).drop();

      expect(container.read(heldSignInProvider), isNull);
    });

    test('GivenHeldSignIn_WhenReleasedWithTheCopyStanding_ThenHeldAgain (UC-60 AF-04)', () async {
      final container = containerWith(
        signingInAs('user-2'),
        extra: [copyOfUser1],
      );
      await signInOf(container)
          .submit(email: 'b@example.com', password: 'secret');

      expect(
        await container.read(heldSignInProvider.notifier).release(),
        isFalse,
      );

      expect(container.read(heldSignInProvider), isNotNull);
      expect(container.read(sessionProvider), isA<SignedOut>());
    });

    test(
      'GivenHeldSignIn_WhenReleasedWithTheCopyGone_ThenGranted (UC-60 AF-04)',
      () async {
        final container = containerWith(signingInAs('user-2'));
        container
            .read(heldSignInProvider.notifier)
            .hold(
              HeldSignIn(
                token: tokenFor(subject: 'user-2'),
                subject: 'user-2',
              ),
            );

        expect(
          await container.read(heldSignInProvider.notifier).release(),
          isTrue,
        );

        expect(container.read(heldSignInProvider), isNull);
        expect(
          (container.read(sessionProvider) as SignedIn).subjectReference,
          'user-2',
        );
        expect(
          await container.read(tokenStoreProvider).read(),
          tokenFor(subject: 'user-2'),
        );
      },
    );
  });
}

class _RecordingPreferences extends InMemoryPreferencesStore {
  _RecordingPreferences(this.writes);

  final List<PreferenceKey> writes;

  @override
  Future<void> write(PreferenceKey key, String value) async {
    writes.add(key);
    await super.write(key, value);
  }
}
