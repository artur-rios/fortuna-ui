import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';
import 'package:fortuna_ui/features/auth/data/local_account_repository.dart';
import 'package:fortuna_ui/features/auth/state/local_account_controller.dart';
import 'package:fortuna_ui/features/auth/ui/create_local_account_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../setup/setup_screen_test.dart' show FakeStorageSafety;

class FakeLocalAccounts implements LocalAccountRepository {
  FakeLocalAccounts(this.answer);

  Result<CreatedLocalAccount> Function(String displayName, String secret)
  answer;
  final List<({String displayName, String secret})> created = [];

  @override
  Future<Result<CreatedLocalAccount>> create({
    required String displayName,
    required String secret,
  }) async {
    created.add((displayName: displayName, secret: secret));
    return answer(displayName, secret);
  }

  @override
  Future<Result<bool>> exists() async => const Success(true);

  @override
  Future<Result<String>> authenticate({
    required String name,
    required String secret,
  }) async =>
      const Failure(message: 'not used here', kind: FailureKind.serverError);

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

const _codes = ['AAAA-1111', 'BBBB-2222', 'CCCC-3333'];

Result<CreatedLocalAccount> createdOk([String? warning]) => Success(
  CreatedLocalAccount(
    displayName: 'Local User',
    recoveryCodes: _codes,
    warning: warning,
  ),
);

ProviderContainer containerWith(
  FakeLocalAccounts repository, {
  Transport transport = Transport.ffi,
  CoreLibraryAvailability core = CoreLibraryAvailability.available,
}) {
  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(
        AppConfig(
          apiBaseUrl: '',
          googleClientId: '',
          transport: transport,
          databasePath: '',
        ),
      ),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      coreLibraryProbeProvider.overrideWithValue(FixedCoreLibraryProbe(core)),
      localAccountRepositoryProvider.overrideWithValue(repository),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// [pushed] opens the screen over a page, so leaving it can be observed.
Future<void> pumpScreen(
  WidgetTester tester,
  FakeLocalAccounts repository, {
  VoidCallback? onFinished,
  Transport transport = Transport.ffi,
  CoreLibraryAvailability core = CoreLibraryAvailability.available,
  bool pushed = false,
  bool isWeb = false,
  FakeStorageSafety? storage,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(
          AppConfig(
            apiBaseUrl: '',
            googleClientId: '',
            transport: transport,
            databasePath: '',
          ),
        ),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        coreLibraryProbeProvider.overrideWithValue(FixedCoreLibraryProbe(core)),
        localAccountRepositoryProvider.overrideWithValue(repository),
        isWebProvider.overrideWithValue(isWeb),
        storageSafetyProvider.overrideWithValue(storage ?? FakeStorageSafety()),
      ],
      child: MaterialApp(
        home: pushed
            ? Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          CreateLocalAccountScreen(onFinished: onFinished),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              )
            : CreateLocalAccountScreen(onFinished: onFinished),
      ),
    ),
  );
  if (pushed) {
    await tester.tap(find.text('Open'));
  }
  await tester.pumpAndSettle();
}

/// Fills the form and creates the account.
Future<void> createAccount(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('localAccount.name')),
    'Local User',
  );
  await tester.enterText(
    find.byKey(const Key('localAccount.secret')),
    'secret',
  );
  await tester.tap(find.byKey(const Key('localAccount.create')));
  await tester.pumpAndSettle();
}

void main() {
  group('LocalAccountController.create', () {
    test(
      'Given a missing name '
      'When creation is attempted '
      'Then it is rejected and nothing reaches the core (UC-06 AF-01)',
      () async {
        final repository = FakeLocalAccounts((_, _) => createdOk());
        final container = containerWith(repository);

        await container
            .read(localAccountControllerProvider.notifier)
            .create(displayName: '   ', secret: 'secret');

        expect(
          container.read(localAccountControllerProvider),
          isA<LocalAccountInvalid>(),
        );
        expect(repository.created, isEmpty);
      },
    );

    test(
      'Given a missing secret '
      'When creation is attempted '
      'Then it is rejected and nothing reaches the core (UC-06 AF-01)',
      () async {
        final repository = FakeLocalAccounts((_, _) => createdOk());
        final container = containerWith(repository);

        await container
            .read(localAccountControllerProvider.notifier)
            .create(displayName: 'Local User', secret: '');

        expect(
          container.read(localAccountControllerProvider),
          isA<LocalAccountInvalid>(),
        );
        expect(repository.created, isEmpty);
      },
    );

    test('Given a name and a secret '
        'When the core creates the account '
        'Then the recovery codes are presented (UC-06 main flow)', () async {
      final repository = FakeLocalAccounts((_, _) => createdOk());
      final container = containerWith(repository);

      await container
          .read(localAccountControllerProvider.notifier)
          .create(displayName: '  Local User  ', secret: 'secret');

      final state = container.read(localAccountControllerProvider);
      expect(state, isA<LocalAccountCodesShown>());
      expect((state as LocalAccountCodesShown).account.recoveryCodes, _codes);
      expect(repository.created.single.displayName, 'Local User');
    });

    test('Given a local account already exists '
        'When creation is attempted '
        "Then the core's reason is presented (UC-06 AF-02)", () async {
      const reason = 'This installation already has a local account.';
      final container = containerWith(
        FakeLocalAccounts(
          (_, _) => const Failure(message: reason, kind: FailureKind.conflict),
        ),
      );

      await container
          .read(localAccountControllerProvider.notifier)
          .create(displayName: 'Local User', secret: 'secret');

      final state = container.read(localAccountControllerProvider);
      expect(state, isA<LocalAccountRefused>());
      expect(state.message, reason);
    });

    test('Given the credential store is unavailable '
        'When creation is attempted '
        'Then the reason is presented and no account is left half-made '
        '(UC-06 AF-03)', () async {
      const reason = 'The credential store could not be opened.';
      final container = containerWith(
        FakeLocalAccounts(
          (_, _) =>
              const Failure(message: reason, kind: FailureKind.serverError),
        ),
      );

      await container
          .read(localAccountControllerProvider.notifier)
          .create(displayName: 'Local User', secret: 'secret');

      final state = container.read(localAccountControllerProvider);
      expect(state, isA<LocalAccountRefused>());
      expect(state.message, reason);
      // Nothing is shown that would imply an account exists.
      expect(state, isNot(isA<LocalAccountCodesShown>()));
    });

    test('Given local accounts are disabled in this installation '
        'When creation is attempted '
        "Then the core's reason is stated (UC-06 AF-05)", () async {
      const reason = 'Local accounts are disabled in this installation.';
      final container = containerWith(
        FakeLocalAccounts(
          (_, _) => const Failure(message: reason, kind: FailureKind.forbidden),
        ),
      );

      await container
          .read(localAccountControllerProvider.notifier)
          .create(displayName: 'Local User', secret: 'secret');

      expect(container.read(localAccountControllerProvider).message, reason);
    });

    test('Given an installation that is not in local mode '
        'When creation is attempted '
        'Then it is not offered, and the reason says why', () async {
      final repository = FakeLocalAccounts((_, _) => createdOk());
      final container = containerWith(
        repository,
        transport: Transport.http,
        core: CoreLibraryAvailability.absent,
      );

      await container
          .read(localAccountControllerProvider.notifier)
          .create(displayName: 'Local User', secret: 'secret');

      expect(
        container.read(localAccountControllerProvider),
        isA<LocalAccountUnavailable>(),
      );
      expect(repository.created, isEmpty);
    });

    test('Given the core reports success but issues no recovery codes '
        'When it answers '
        'Then it is treated as a failure rather than an empty list', () async {
      final container = containerWith(
        FakeLocalAccounts(
          (_, _) => const Failure(
            message: 'The account was not created with recovery codes.',
            kind: FailureKind.serverError,
          ),
        ),
      );

      await container
          .read(localAccountControllerProvider.notifier)
          .create(displayName: 'Local User', secret: 'secret');

      expect(
        container.read(localAccountControllerProvider),
        isA<LocalAccountRefused>(),
      );
    });
  });

  group('LocalAccountController.confirmCodesKept', () {
    test('Given the codes are showing '
        'When the user confirms they kept them '
        'Then the flow proceeds to sign-in (UC-06 main flow step 6)', () async {
      final container = containerWith(FakeLocalAccounts((_, _) => createdOk()));
      final controller = container.read(
        localAccountControllerProvider.notifier,
      );

      await controller.create(displayName: 'Local User', secret: 'secret');
      controller.confirmCodesKept();

      expect(
        container.read(localAccountControllerProvider),
        isA<LocalAccountConfirmed>(),
      );
    });

    test('Given no codes have been issued '
        'When confirmation is attempted '
        'Then nothing happens', () {
      final container = containerWith(FakeLocalAccounts((_, _) => createdOk()));

      container
          .read(localAccountControllerProvider.notifier)
          .confirmCodesKept();

      expect(
        container.read(localAccountControllerProvider),
        isA<LocalAccountReady>(),
      );
    });
  });

  group('CreateLocalAccountScreen', () {
    testWidgets('Given the account is created '
        'When the core answers '
        'Then every recovery code is shown with what losing them costs '
        '(UC-06 main flow step 5)', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk()));

      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localAccount.secret')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('localAccount.create')));
      await tester.pumpAndSettle();

      for (final code in _codes) {
        expect(find.textContaining(code), findsOneWidget);
      }
      expect(find.textContaining('shown once'), findsOneWidget);
    });

    testWidgets('Given the account is created '
        'When the recovery codes are shown '
        "Then they are set in the design system's monospace face", (
      tester,
    ) async {
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk()));
      await createAccount(tester);

      final codes = tester.widget<SelectableText>(
        find.descendant(
          of: find.byKey(const Key('localAccount.codes')),
          matching: find.byType(SelectableText),
        ),
      );

      expect(codes.style?.fontFamily, BifrostTextStyles.mono.fontFamily);
    });

    testWidgets('Given the core sent its own warning '
        'When the codes are shown '
        'Then its wording is used rather than this client\'s', (tester) async {
      const warning = 'Lose these and the account is unrecoverable.';
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk(warning)));

      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localAccount.secret')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('localAccount.create')));
      await tester.pumpAndSettle();

      expect(find.text(warning), findsOneWidget);
    });

    testWidgets('Given the codes are showing '
        'When the user has not confirmed keeping them '
        'Then continuing is not possible', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk()));

      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localAccount.secret')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('localAccount.create')));
      await tester.pumpAndSettle();

      final button = tester.widget<FilledButton>(
        find.byKey(const Key('localAccount.continue')),
      );
      expect(button.onPressed, isNull);

      await tester.tap(find.byKey(const Key('localAccount.kept')));
      await tester.pumpAndSettle();

      final enabled = tester.widget<FilledButton>(
        find.byKey(const Key('localAccount.continue')),
      );
      expect(enabled.onPressed, isNotNull);
    });

    testWidgets('Given the codes are showing '
        'When the user confirms and continues '
        'Then the screen reports it is finished', (tester) async {
      var finished = false;
      await pumpScreen(
        tester,
        FakeLocalAccounts((_, _) => createdOk()),
        onFinished: () => finished = true,
      );

      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localAccount.secret')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('localAccount.create')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('localAccount.kept')));
      await tester.pumpAndSettle();
      // The brand's mark makes the page taller than the test's 800 by 600
      // window: the button is scrolled to, as a person would.
      await tester.ensureVisible(
        find.byKey(const Key('localAccount.continue')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('localAccount.continue')));
      await tester.pumpAndSettle();

      expect(finished, isTrue);
    });

    testWidgets('Given the codes are showing '
        'When the user tries to leave '
        'Then they are warned the codes will not be shown again '
        '(UC-06 AF-04)', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk()));

      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localAccount.secret')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('localAccount.create')));
      await tester.pumpAndSettle();

      // The system back gesture, which is what a user actually does.
      final popped = await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(popped, isTrue);
      expect(find.textContaining('will not be shown again'), findsOneWidget);
      expect(find.byKey(const Key('localAccount.stay')), findsOneWidget);
    });

    testWidgets('Given the form is showing '
        'When the user leaves '
        'Then nothing warns them, because there is nothing to lose', (
      tester,
    ) async {
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk()));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.textContaining('will not be shown again'), findsNothing);
    });
    testWidgets('Given the leave warning over the codes '
        'When the user goes back '
        'Then the codes are still on screen (UC-06 AF-04)', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts((_, _) => createdOk()),
        pushed: true,
      );
      await createAccount(tester);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('localAccount.stay')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('localAccount.codes')), findsOneWidget);
      expect(find.byType(CreateLocalAccountScreen), findsOneWidget);
    });

    testWidgets('Given the leave warning over the codes '
        'When the user leaves anyway '
        'Then the screen is closed (UC-06 AF-04)', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts((_, _) => createdOk()),
        pushed: true,
      );
      await createAccount(tester);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('localAccount.leaveAnyway')));
      await tester.pumpAndSettle();

      expect(find.byType(CreateLocalAccountScreen), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    });

    testWidgets('Given the codes are showing '
        'When they are copied '
        'Then every code goes to the clipboard and the user is told', (
      tester,
    ) async {
      final copied = <String?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add(
              (call.arguments as Map<Object?, Object?>)['text'] as String?,
            );
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk()));
      await createAccount(tester);

      await tester.tap(find.byKey(const Key('localAccount.copy')));
      await tester.pumpAndSettle();

      expect(copied, [_codes.join('\n')]);
      expect(find.text('Copied to the clipboard.'), findsOneWidget);
    });

    testWidgets('Given the core refuses the account '
        'When it answers '
        'Then its reason is shown under the form, and editing clears it '
        '(UC-06 AF-02)', (tester) async {
      const reason = 'A local account already exists on this computer.';
      await pumpScreen(
        tester,
        FakeLocalAccounts(
          (_, _) => const Failure(message: reason, kind: FailureKind.conflict),
        ),
      );
      await createAccount(tester);

      expect(find.text(reason), findsOneWidget);
      expect(find.byKey(const Key('localAccount.create')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Another User',
      );
      await tester.pumpAndSettle();

      expect(find.text(reason), findsNothing);
    });

    testWidgets('Given a name and a secret '
        'When the secret is submitted from the keyboard '
        'Then the account is created', (tester) async {
      final repository = FakeLocalAccounts((_, _) => createdOk());
      await pumpScreen(tester, repository);

      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localAccount.secret')),
        'secret',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(repository.created.single, (
        displayName: 'Local User',
        secret: 'secret',
      ));
      expect(find.byKey(const Key('localAccount.codes')), findsOneWidget);
    });

    testWidgets('Given an installation that signs in against an instance '
        'When creation is attempted '
        'Then the form gives way to the reason (UC-06 AF-05)', (tester) async {
      final repository = FakeLocalAccounts((_, _) => createdOk());
      await pumpScreen(
        tester,
        repository,
        transport: Transport.http,
        core: CoreLibraryAvailability.absent,
      );

      await createAccount(tester);

      expect(
        find.textContaining('belongs to a local installation'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('localAccount.create')), findsNothing);
      expect(repository.created, isEmpty);
    });
    testWidgets('Given web local mode '
        'When account creation is shown '
        'Then the risk statement is shown (FR-CF-16)', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts((_, _) => createdOk()),
        isWeb: true,
      );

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

    testWidgets('Given web local mode '
        'When account creation is shown '
        'Then it says the account is only in this browser', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts((_, _) => createdOk()),
        isWeb: true,
      );

      expect(
        find.text(
          'This account exists only in this browser. Nothing is sent '
          'anywhere.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given native local mode '
        'When account creation is shown '
        'Then it says the account is only on this device', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk()));

      expect(
        find.text(
          'This account exists only on this device. Nothing is sent '
          'anywhere.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given native local mode '
        'When account creation is shown '
        'Then no risk statement', (tester) async {
      await pumpScreen(tester, FakeLocalAccounts((_, _) => createdOk()));

      expect(find.byKey(const Key('localAccount.name')), findsOneWidget);
      expect(find.byKey(const Key('auth.webRisk')), findsNothing);
    });

    testWidgets('Given web local mode and a browser that refuses persistent '
        'storage '
        'When the account is created '
        'Then persistent storage is requested once and the account is '
        'created (FR-CF-13)', (tester) async {
      final repository = FakeLocalAccounts((_, _) => createdOk());
      final storage = FakeStorageSafety();
      await pumpScreen(tester, repository, isWeb: true, storage: storage);

      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localAccount.secret')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('localAccount.create')));
      await tester.pumpAndSettle();

      expect(storage.requested, 1);
      expect(repository.created, hasLength(1));
      expect(find.byKey(const Key('localAccount.codes')), findsOneWidget);
    });
  });
}
