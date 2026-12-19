import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';
import 'package:fortuna_ui/features/auth/data/local_account_repository.dart';
import 'package:fortuna_ui/features/auth/state/local_sign_in_controller.dart';
import 'package:fortuna_ui/features/auth/ui/local_sign_in_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/core_session_token.dart';
import '../data_safety/core_problem_notice_test.dart'
    show FakeProblemDispatcher;
import '../setup/setup_screen_test.dart' show FakeStorageSafety;
import 'sign_in_controller_test.dart' show tokenFor;

class FakeLocalAccounts implements LocalAccountRepository {
  FakeLocalAccounts({this.onAuthenticate});

  Result<String> Function(String name, String secret)? onAuthenticate;
  final List<({String name, String secret})> attempts = [];

  @override
  Future<Result<CreatedLocalAccount>> create({
    required String displayName,
    required String secret,
  }) async =>
      const Failure(message: 'not used here', kind: FailureKind.serverError);

  @override
  Future<Result<bool>> exists() async => const Success(true);

  @override
  Future<Result<String>> authenticate({
    required String name,
    required String secret,
  }) async {
    attempts.add((name: name, secret: secret));
    return onAuthenticate?.call(name, secret) ??
        const Failure(message: 'no answer', kind: FailureKind.serverError);
  }

  @override
  Future<Result<RecoveredLocalAccount>> recover({
    required String name,
    required String recoveryCode,
    required String newSecret,
  }) async => const Failure(message: 'n/a', kind: FailureKind.serverError);

  @override
  Future<Result<CreatedLocalAccount>> regenerateRecoveryCodes({
    required String secret,
  }) async => const Failure(message: 'n/a', kind: FailureKind.serverError);
}

/// A container in core local mode, or, with [connected], pointed at an
/// instance whose API serves its own local accounts.
/// A core that answers a sign-in only when the test says so.
class PendingLocalAccounts extends FakeLocalAccounts {
  final answer = Completer<Result<String>>();

  @override
  Future<Result<String>> authenticate({
    required String name,
    required String secret,
  }) => answer.future;
}

ProviderContainer containerWith(
  FakeLocalAccounts repository, {
  bool connected = false,
  List<Override> extra = const [],
}) {
  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(
        connected
            ? const AppConfig(
                apiBaseUrl: 'https://fortuna.example',
                googleClientId: '',
                transport: Transport.http,
                databasePath: '',
              )
            : const AppConfig(
                apiBaseUrl: '',
                googleClientId: '',
                transport: Transport.ffi,
                databasePath: '',
              ),
      ),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      coreLibraryProbeProvider.overrideWithValue(
        const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
      ),
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      localAccountRepositoryProvider.overrideWithValue(repository),
      ...extra,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> pumpScreen(
  WidgetTester tester,
  FakeLocalAccounts repository, {
  bool accountExists = true,
  VoidCallback? onRecover,
  VoidCallback? onCreateAccount,
  bool isWeb = false,
  FakeStorageSafety? storage,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(
          const AppConfig(
            apiBaseUrl: '',
            googleClientId: '',
            transport: Transport.ffi,
            databasePath: '',
          ),
        ),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
        ),
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        localAccountRepositoryProvider.overrideWithValue(repository),
        isWebProvider.overrideWithValue(isWeb),
        storageSafetyProvider.overrideWithValue(storage ?? FakeStorageSafety()),
      ],
      child: MaterialApp(
        home: LocalSignInScreen(
          accountExists: accountExists,
          onRecover: onRecover,
          onCreateAccount: onCreateAccount,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('LocalSignInController.submit', () {
    test(
      'Given an empty field '
      'When it is submitted '
      'Then it is rejected and nothing reaches the core (UC-07 AF-01)',
      () async {
        final repository = FakeLocalAccounts();
        final container = containerWith(repository);
        final controller = container.read(
          localSignInControllerProvider.notifier,
        );

        await controller.submit(name: '  ', secret: 'secret');
        expect(
          container.read(localSignInControllerProvider),
          isA<LocalSignInInvalid>(),
        );

        await controller.submit(name: 'Local User', secret: '');
        expect(
          container.read(localSignInControllerProvider),
          isA<LocalSignInInvalid>(),
        );

        expect(repository.attempts, isEmpty);
      },
    );

    test('Given correct credentials '
        'When the core authenticates them with its opaque session token '
        'Then a session is held carrying the account owner role and the local '
        'subject marker (UC-07 main flow)', () async {
      // The core's token carries no claims (fortuna-api NFR-33): the session
      // is built from the mode, not read out of the token.
      const token = coreSessionToken;
      final container = containerWith(
        FakeLocalAccounts(onAuthenticate: (_, _) => const Success(token)),
      );
      expect(container.read(instanceConfigProvider).mode, AppMode.local);

      await container
          .read(localSignInControllerProvider.notifier)
          .submit(name: '  Local User  ', secret: 'secret');

      expect(
        container.read(localSignInControllerProvider),
        isA<LocalSignInDone>(),
      );

      final session = container.read(sessionProvider);
      expect(session, isA<SignedIn>());
      // Step 4: always the account owner. There is no administrator offline.
      expect((session as SignedIn).role, Role.accountOwner);
      expect(session.mode, AppMode.local);
      expect(session.subjectReference, localSubjectReference);
      expect(await container.read(tokenStoreProvider).read(), token);
    });

    test('Given a token issued for the administrator role '
        'When a local session is granted '
        'Then it still carries the account owner role (UC-07 step 4)', () async {
      // The core has no administrator to issue, but the client must not depend
      // on that: offline, the role is a property of the mode.
      final container = containerWith(
        FakeLocalAccounts(onAuthenticate: (_, _) => Success(tokenFor(role: 2))),
      );

      await container
          .read(localSignInControllerProvider.notifier)
          .submit(name: 'Local User', secret: 'secret');

      final session = container.read(sessionProvider) as SignedIn;
      expect(session.role, Role.accountOwner);
    });

    test('Given wrong credentials '
        'When the core refuses '
        'Then its single message is shown for name and secret alike '
        '(UC-07 AF-02)', () async {
      const refusal = 'That name and secret do not match a local account.';
      final container = containerWith(
        FakeLocalAccounts(
          onAuthenticate: (_, _) => const Failure(
            message: refusal,
            kind: FailureKind.unauthenticated,
          ),
        ),
      );

      await container
          .read(localSignInControllerProvider.notifier)
          .submit(name: 'Local User', secret: 'wrong');

      final state = container.read(localSignInControllerProvider);
      expect(state, isA<LocalSignInRefused>());
      expect(state.message, refusal);
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
    });

    test('Given the core cannot be reached or initialized '
        'When sign-in is attempted '
        'Then the installation is reported unusable rather than the '
        'credentials blamed (UC-07 AF-05)', () async {
      for (final kind in [
        FailureKind.unreachable,
        FailureKind.serverError,
        // A core that does not implement sign-in is no fault of the secret.
        FailureKind.unavailableOffline,
      ]) {
        final container = containerWith(
          FakeLocalAccounts(
            onAuthenticate: (_, _) => Failure(
              message: 'The Fortuna core could not be loaded.',
              kind: kind,
            ),
          ),
        );

        await container
            .read(localSignInControllerProvider.notifier)
            .submit(name: 'Local User', secret: 'secret');

        expect(
          container.read(localSignInControllerProvider),
          isA<LocalSignInUnusable>(),
          reason: '$kind should read as a broken installation',
        );
      }
    });

    test('Given a sign-in found the core open in another tab '
        'When the core is started again ("Try again") '
        'Then the form is ready, without the old core\'s error', () async {
      final container = containerWith(
        FakeLocalAccounts(
          onAuthenticate: (_, _) => const Failure(
            message:
                'Fortuna is open in another tab or window. Close it there, then '
                'select Try again.',
            kind: FailureKind.unreachable,
          ),
        ),
        extra: [
          coreDispatcherProvider.overrideWith((ref) {
            final dispatcher = FakeProblemDispatcher();
            ref.onDispose(dispatcher.dispose);
            return dispatcher;
          }),
        ],
      );
      final controller = container.read(localSignInControllerProvider.notifier);
      await controller.submit(name: 'Local User', secret: 'secret');
      expect(
        container.read(localSignInControllerProvider),
        isA<LocalSignInUnusable>(),
      );

      container.invalidate(coreDispatcherProvider);

      expect(
        container.read(localSignInControllerProvider),
        isA<LocalSignInReady>(),
      );
    });

    test('Given a sign-in waiting on the core '
        'When the core is replaced before it answers '
        'Then the answer is dropped, the form is ready and no session is '
        'held', () async {
      final repository = PendingLocalAccounts();
      final container = containerWith(
        repository,
        extra: [
          coreDispatcherProvider.overrideWith((ref) {
            final dispatcher = FakeProblemDispatcher();
            ref.onDispose(dispatcher.dispose);
            return dispatcher;
          }),
        ],
      );
      final submitted = container
          .read(localSignInControllerProvider.notifier)
          .submit(name: 'Local User', secret: 'secret');

      container.invalidate(coreDispatcherProvider);
      expect(
        container.read(localSignInControllerProvider),
        isA<LocalSignInReady>(),
      );
      repository.answer.complete(const Success(coreSessionToken));
      await submitted;

      expect(
        container.read(localSignInControllerProvider),
        isA<LocalSignInReady>(),
      );
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
      expect(container.read(sessionProvider), isA<SignedOut>());
    });

    test('Given a connected instance whose API issues a token this client '
        'cannot read '
        'When it is granted '
        'Then no session is held, since only the core issues opaque '
        'tokens', () async {
      final container = containerWith(
        FakeLocalAccounts(onAuthenticate: (_, _) => const Success('not-a-jwt')),
        connected: true,
      );
      expect(container.read(instanceConfigProvider).mode, isNot(AppMode.local));

      await container
          .read(localSignInControllerProvider.notifier)
          .submit(name: 'Local User', secret: 'secret');

      expect(
        container.read(localSignInControllerProvider),
        isA<LocalSignInUnusable>(),
      );
      expect(container.read(sessionProvider).isAuthenticated, isFalse);
      expect(await container.read(tokenStoreProvider).read(), isNull);
    });
  });

  group('LocalSignInScreen', () {
    testWidgets('Given a local installation '
        'When sign-in is shown '
        'Then no identity-provider path is offered (UC-07 main flow step 1)', (
      tester,
    ) async {
      await pumpScreen(tester, FakeLocalAccounts());

      expect(find.byKey(const Key('localSignIn.name')), findsOneWidget);
      // Not hidden — absent. There is no network to reach either through.
      expect(find.textContaining('Google'), findsNothing);
      expect(find.textContaining('Email address'), findsNothing);
    });

    testWidgets('Given the user asks to reset the secret '
        'When there is no reset to give '
        'Then the reason is explained and recovery is offered '
        '(UC-07 AF-03, FR-SE-09)', (tester) async {
      var recovered = false;
      await pumpScreen(
        tester,
        FakeLocalAccounts(),
        onRecover: () => recovered = true,
      );

      await tester.tap(find.byKey(const Key('localSignIn.forgot')));
      await tester.pumpAndSettle();

      expect(find.textContaining('no such channel'), findsOneWidget);
      expect(find.byKey(const Key('localSignIn.resetRecover')), findsOneWidget);

      await tester.tap(find.byKey(const Key('localSignIn.resetRecover')));
      await tester.pumpAndSettle();

      expect(recovered, isTrue);
    });

    testWidgets('Given native local mode '
        'When there is no reset to give '
        'Then it says the account exists only on this device', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts());

      await tester.tap(find.byKey(const Key('localSignIn.forgot')));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('This account exists only on this device and '),
        findsOneWidget,
      );
    });

    testWidgets('Given web local mode '
        'When there is no reset to give '
        'Then it says the account exists only in this browser', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts(), isWeb: true);

      await tester.tap(find.byKey(const Key('localSignIn.forgot')));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('This account exists only in this browser and '),
        findsOneWidget,
      );
    });

    testWidgets('Given no local account exists '
        'When sign-in is shown '
        'Then creation is offered instead (UC-07 AF-04)', (tester) async {
      var creating = false;
      await pumpScreen(
        tester,
        FakeLocalAccounts(),
        accountExists: false,
        onCreateAccount: () => creating = true,
      );

      expect(find.byKey(const Key('localSignIn.submit')), findsNothing);
      expect(find.byKey(const Key('localSignIn.create')), findsOneWidget);

      await tester.tap(find.byKey(const Key('localSignIn.create')));
      await tester.pumpAndSettle();

      expect(creating, isTrue);
    });

    testWidgets('Given the core refuses the credentials '
        'When it answers '
        'Then its message is shown (UC-07 AF-02)', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts(
          onAuthenticate: (_, _) => const Failure(
            message: 'That name and secret do not match a local account.',
            kind: FailureKind.unauthenticated,
          ),
        ),
      );

      await tester.enterText(
        find.byKey(const Key('localSignIn.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localSignIn.secret')),
        'wrong',
      );
      await tester.tap(find.byKey(const Key('localSignIn.submit')));
      await tester.pumpAndSettle();

      expect(
        find.text('That name and secret do not match a local account.'),
        findsOneWidget,
      );
    });
    testWidgets('Given web local mode '
        'When the local sign-in is shown '
        'Then the risk statement is shown (FR-CF-16)', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts(), isWeb: true);

      final risk = find.byKey(const Key('auth.webRisk'));
      expect(risk, findsOneWidget);
      expect(
        find.descendant(
          of: risk,
          matching: find.text(
            'On the web, your data stays in this browser only. Clearing this '
            "site's data, or in Safari not opening Fortuna for 7 days, can "
            'delete it. Install Fortuna and save an archive regularly to keep '
            'it safe.',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given native local mode '
        'When the local sign-in is shown '
        'Then no risk statement', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts());

      expect(find.byKey(const Key('localSignIn.name')), findsOneWidget);
      expect(find.byKey(const Key('auth.webRisk')), findsNothing);
    });

    testWidgets('Given web local mode '
        'When the local sign-in is shown '
        'Then it does not say the installation works offline', (tester) async {
      // The web app is loaded from its server, so it cannot start offline.
      await pumpScreen(tester, FakeLocalAccounts(), isWeb: true);

      expect(find.textContaining('works offline'), findsNothing);
      expect(find.textContaining('never leaves'), findsNothing);
    });

    testWidgets('Given native local mode '
        'When the local sign-in is shown '
        'Then it says the installation works offline', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts());

      expect(
        find.text(
          'This installation works offline. Your data never leaves '
          'this device.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given web local mode and a browser whose storage request '
        'fails '
        'When the user signs in, twice '
        'Then persistent storage is requested once and both sign-ins go '
        'ahead (FR-CF-13)', (tester) async {
      final repository = FakeLocalAccounts();
      final storage = FakeStorageSafety(throws: true);
      await pumpScreen(tester, repository, isWeb: true, storage: storage);

      await tester.enterText(
        find.byKey(const Key('localSignIn.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localSignIn.secret')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('localSignIn.submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('localSignIn.submit')));
      await tester.pumpAndSettle();

      expect(storage.requested, 1);
      expect(repository.attempts, hasLength(2));
    });

    testWidgets('Given native local mode '
        'When the user signs in '
        'Then persistent storage is not requested', (tester) async {
      final storage = FakeStorageSafety();
      await pumpScreen(tester, FakeLocalAccounts(), storage: storage);

      await tester.enterText(
        find.byKey(const Key('localSignIn.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localSignIn.secret')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('localSignIn.submit')));
      await tester.pumpAndSettle();

      expect(storage.requested, 0);
    });
  });
}
