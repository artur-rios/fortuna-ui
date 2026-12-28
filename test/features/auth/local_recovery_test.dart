import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter/services.dart';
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
import 'package:fortuna_ui/features/auth/data/local_account_repository.dart';
import 'package:fortuna_ui/features/auth/state/local_recovery_controller.dart';
import 'package:fortuna_ui/features/auth/ui/local_recovery_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/core_session_token.dart';

class FakeLocalAccounts implements LocalAccountRepository {
  FakeLocalAccounts({
    this.onRecover,
    this.onRegenerate,
    this.onCreate,
    this.existence = const Success(true),
  });

  /// What the core answers when asked whether an account exists.
  Result<bool> existence;

  Result<CreatedLocalAccount> Function()? onCreate;

  Result<RecoveredLocalAccount> Function(
    String name,
    String code,
    String newSecret,
  )?
  onRecover;
  Result<CreatedLocalAccount> Function(String secret)? onRegenerate;

  final List<({String name, String code, String newSecret})> recoveries = [];
  final List<String> regenerations = [];

  @override
  Future<Result<bool>> exists() async => existence;

  @override
  Future<Result<CreatedLocalAccount>> create({
    required String displayName,
    required String secret,
  }) async =>
      onCreate?.call() ??
      const Failure(message: 'n/a', kind: FailureKind.serverError);

  @override
  Future<Result<String>> authenticate({
    required String name,
    required String secret,
  }) async => const Failure(message: 'n/a', kind: FailureKind.serverError);

  @override
  Future<Result<RecoveredLocalAccount>> recover({
    required String name,
    required String recoveryCode,
    required String newSecret,
  }) async {
    recoveries.add((name: name, code: recoveryCode, newSecret: newSecret));
    return onRecover?.call(name, recoveryCode, newSecret) ??
        const Failure(message: 'n/a', kind: FailureKind.unauthenticated);
  }

  @override
  Future<Result<CreatedLocalAccount>> regenerateRecoveryCodes({
    required String secret,
  }) async {
    regenerations.add(secret);
    return onRegenerate?.call(secret) ??
        const Failure(message: 'n/a', kind: FailureKind.serverError);
  }
}

/// A recovery as the core answers it: its session token is opaque.
Result<RecoveredLocalAccount> recovered({int remaining = 4}) => Success(
  RecoveredLocalAccount(
    token: coreSessionToken,
    remainingRecoveryCodes: remaining,
  ),
);

/// A container in core local mode, or, with [connected], pointed at an
/// instance whose API serves its own local accounts.
ProviderContainer containerWith(
  FakeLocalAccounts repository, {
  bool connected = false,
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
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> pumpScreen(
  WidgetTester tester,
  FakeLocalAccounts repository, {
  VoidCallback? onFinished,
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
      ],
      child: MaterialApp(home: LocalRecoveryScreen(onFinished: onFinished)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> submitRecovery(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('recovery.name')), 'Local User');
  await tester.enterText(find.byKey(const Key('recovery.code')), 'AAAA-1111');
  await tester.enterText(
    find.byKey(const Key('recovery.secret')),
    'new-secret',
  );
  await tester.tap(find.byKey(const Key('recovery.submit')));
  await tester.pumpAndSettle();
}

const _newCodes = Success(
  CreatedLocalAccount(displayName: '', recoveryCodes: ['NEW-1', 'NEW-2']),
);

void main() {
  group('LocalRecoveryController.recover', () {
    test('Given core local mode '
        'When recovery succeeds with the core\'s opaque session token '
        'Then a session is held as the account owner with the local subject '
        'marker (UC-08 step 4)', () async {
      final container = containerWith(
        FakeLocalAccounts(onRecover: (_, _, _) => recovered()),
      );

      await container
          .read(localRecoveryControllerProvider.notifier)
          .recover(
            name: 'Local User',
            recoveryCode: 'AAAA-1111',
            newSecret: 'new-secret',
          );

      expect(
        container.read(localRecoveryControllerProvider),
        isA<LocalRecoveryRecovered>(),
      );
      final session = container.read(sessionProvider);
      expect(session, isA<SignedIn>());
      expect((session as SignedIn).role, Role.accountOwner);
      expect(session.mode, AppMode.local);
      expect(session.subjectReference, localSubjectReference);
      expect(await container.read(tokenStoreProvider).read(), coreSessionToken);
    });

    test('Given a connected instance whose API answers with a session token '
        'this client cannot read '
        'When recovery succeeds '
        'Then it is refused and no session is held', () async {
      final container = containerWith(
        FakeLocalAccounts(
          onRecover: (_, _, _) => const Success(
            RecoveredLocalAccount(
              token: 'not-a-token',
              remainingRecoveryCodes: 4,
            ),
          ),
        ),
        connected: true,
      );

      await container
          .read(localRecoveryControllerProvider.notifier)
          .recover(
            name: 'Local User',
            recoveryCode: 'AAAA-1111',
            newSecret: 'new-secret',
          );

      final state = container.read(localRecoveryControllerProvider);
      expect(state, isA<LocalRecoveryRefused>());
      expect(
        state.message,
        'The core issued a session this application could not read.',
      );
      expect(container.read(sessionProvider), isNot(isA<SignedIn>()));
    });

    test('Given a refusal is on screen '
        'When the form is reset '
        'Then it is ready again, and a ready form stays ready', () async {
      final container = containerWith(FakeLocalAccounts());
      final controller = container.read(
        localRecoveryControllerProvider.notifier,
      );

      await controller.recover(
        name: 'Local User',
        recoveryCode: 'wrong',
        newSecret: 'new-secret',
      );
      expect(
        container.read(localRecoveryControllerProvider),
        isA<LocalRecoveryRefused>(),
      );

      controller.reset();
      expect(
        container.read(localRecoveryControllerProvider),
        isA<LocalRecoveryReady>(),
      );

      controller.reset();
      expect(
        container.read(localRecoveryControllerProvider),
        isA<LocalRecoveryReady>(),
      );
    });

    test('Given an empty field '
        'When recovery is attempted '
        'Then it is rejected and nothing reaches the core', () async {
      final repository = FakeLocalAccounts();
      final container = containerWith(repository);
      final controller = container.read(
        localRecoveryControllerProvider.notifier,
      );

      await controller.recover(name: '', recoveryCode: 'c', newSecret: 's');
      expect(
        container.read(localRecoveryControllerProvider),
        isA<LocalRecoveryInvalid>(),
      );

      await controller.recover(name: 'n', recoveryCode: ' ', newSecret: 's');
      expect(
        container.read(localRecoveryControllerProvider),
        isA<LocalRecoveryInvalid>(),
      );

      await controller.recover(name: 'n', recoveryCode: 'c', newSecret: '');
      expect(
        container.read(localRecoveryControllerProvider),
        isA<LocalRecoveryInvalid>(),
      );

      expect(repository.recoveries, isEmpty);
    });

    test('Given a valid recovery code '
        'When it is accepted '
        'Then a session is held and the remaining count is reported '
        '(UC-08 main flow, step 4)', () async {
      final container = containerWith(
        FakeLocalAccounts(onRecover: (_, _, _) => recovered(remaining: 4)),
      );

      await container
          .read(localRecoveryControllerProvider.notifier)
          .recover(
            name: 'Local User',
            recoveryCode: 'AAAA-1111',
            newSecret: 'new-secret',
          );

      final state = container.read(localRecoveryControllerProvider);
      expect(state, isA<LocalRecoveryRecovered>());
      expect((state as LocalRecoveryRecovered).remaining, 4);
      expect(state.isLastCode, isFalse);

      final session = container.read(sessionProvider);
      expect(session, isA<SignedIn>());
      expect((session as SignedIn).role, Role.accountOwner);
      expect(session.mode, AppMode.local);
    });

    test('Given the last recovery code is spent '
        'When recovery succeeds '
        'Then that is stated without implying a path that does not exist '
        '(UC-08 AF-02)', () async {
      final container = containerWith(
        FakeLocalAccounts(onRecover: (_, _, _) => recovered(remaining: 0)),
      );

      await container
          .read(localRecoveryControllerProvider.notifier)
          .recover(
            name: 'Local User',
            recoveryCode: 'AAAA-1111',
            newSecret: 'new-secret',
          );

      final state = container.read(
        localRecoveryControllerProvider,
      ) as LocalRecoveryRecovered;
      expect(state.remaining, 0);
      expect(state.isLastCode, isTrue);
    });

    test('Given a wrong code, a spent code, or an account that does not exist '
        'When the core refuses '
        'Then the same message is shown for all three (UC-08 AF-01, AF-02, '
        'AF-03)', () async {
      const single = 'That name and recovery code do not match an account.';

      for (final kind in [
        FailureKind.unauthenticated,
        FailureKind.notFound,
        FailureKind.conflict,
      ]) {
        final container = containerWith(
          FakeLocalAccounts(
            onRecover: (_, _, _) => Failure(message: single, kind: kind),
          ),
        );

        await container
            .read(localRecoveryControllerProvider.notifier)
            .recover(
              name: 'Local User',
              recoveryCode: 'wrong',
              newSecret: 'new-secret',
            );

        final state = container.read(localRecoveryControllerProvider);
        expect(state, isA<LocalRecoveryRefused>());
        // The whole point: nothing about the failure distinguishes the causes,
        // so this screen cannot be used to discover which accounts exist.
        expect(state.message, single);
      }
    });
  });

  group('LocalRecoveryController.regenerateCodes', () {
    test('Given new codes are showing '
        'When they are confirmed as kept '
        'Then the flow is finished and the new count is carried', () async {
      final container = containerWith(
        FakeLocalAccounts(
          onRecover: (_, _, _) => recovered(remaining: 1),
          onRegenerate: (_) => _newCodes,
        ),
      );
      final controller = container.read(
        localRecoveryControllerProvider.notifier,
      );

      await controller.recover(
        name: 'Local User',
        recoveryCode: 'AAAA-1111',
        newSecret: 'new-secret',
      );
      await controller.regenerateCodes();
      controller.confirmCodesKept();

      final state = container.read(localRecoveryControllerProvider);
      expect(state, isA<LocalRecoveryFinished>());
      expect((state as LocalRecoveryFinished).remaining, 2);
    });

    test('Given no new codes were issued '
        'When keeping them is confirmed '
        'Then nothing changes', () async {
      final container = containerWith(
        FakeLocalAccounts(onRecover: (_, _, _) => recovered()),
      );
      final controller = container.read(
        localRecoveryControllerProvider.notifier,
      );

      await controller.recover(
        name: 'Local User',
        recoveryCode: 'AAAA-1111',
        newSecret: 'new-secret',
      );
      controller.confirmCodesKept();

      expect(
        container.read(localRecoveryControllerProvider),
        isA<LocalRecoveryRecovered>(),
      );
    });

    test('Given a recovered account '
        'When new codes are issued '
        'Then they are presented once (UC-08 step 6)', () async {
      final container = containerWith(
        FakeLocalAccounts(
          onRecover: (_, _, _) => recovered(),
          onRegenerate: (_) => const Success(
            CreatedLocalAccount(
              displayName: '',
              recoveryCodes: ['NEW-1', 'NEW-2'],
            ),
          ),
        ),
      );
      final controller = container.read(
        localRecoveryControllerProvider.notifier,
      );

      await controller.recover(
        name: 'Local User',
        recoveryCode: 'AAAA-1111',
        newSecret: 'new-secret',
      );
      await controller.regenerateCodes();

      final state = container.read(localRecoveryControllerProvider);
      expect(state, isA<LocalRecoveryCodesIssued>());
      expect((state as LocalRecoveryCodesIssued).account.recoveryCodes, [
        'NEW-1',
        'NEW-2',
      ]);
    });

    test('Given the new secret was just set '
        'When codes are regenerated '
        'Then it is reused rather than asked for again', () async {
      final repository = FakeLocalAccounts(
        onRecover: (_, _, _) => recovered(),
        onRegenerate: (_) => const Success(
          CreatedLocalAccount(displayName: '', recoveryCodes: ['NEW-1']),
        ),
      );
      final container = containerWith(repository);
      final controller = container.read(
        localRecoveryControllerProvider.notifier,
      );

      await controller.recover(
        name: 'Local User',
        recoveryCode: 'AAAA-1111',
        newSecret: 'the-new-secret',
      );
      await controller.regenerateCodes();

      expect(repository.regenerations, ['the-new-secret']);
    });

    test('Given regeneration fails '
        'When it is reported '
        'Then the old codes are said to still stand (UC-08 AF-05)', () async {
      final container = containerWith(
        FakeLocalAccounts(
          onRecover: (_, _, _) => recovered(remaining: 3),
          onRegenerate: (_) => const Failure(
            message: 'The credential store could not be written.',
            kind: FailureKind.serverError,
          ),
        ),
      );
      final controller = container.read(
        localRecoveryControllerProvider.notifier,
      );

      await controller.recover(
        name: 'Local User',
        recoveryCode: 'AAAA-1111',
        newSecret: 'new-secret',
      );
      await controller.regenerateCodes();

      final state = container.read(localRecoveryControllerProvider);
      expect(state, isA<LocalRecoveryRegenerationFailed>());
      // The count survives the failure, because the codes did.
      expect((state as LocalRecoveryRegenerationFailed).remaining, 3);
      expect(state.message, 'The credential store could not be written.');
    });

    test('Given the user declines to regenerate '
        'When they finish '
        'Then the remaining codes stand and the count is carried '
        '(UC-08 AF-04)', () async {
      final repository = FakeLocalAccounts(
        onRecover: (_, _, _) => recovered(remaining: 2),
      );
      final container = containerWith(repository);
      final controller = container.read(
        localRecoveryControllerProvider.notifier,
      );

      await controller.recover(
        name: 'Local User',
        recoveryCode: 'AAAA-1111',
        newSecret: 'new-secret',
      );
      controller.declineRegeneration();

      final state = container.read(localRecoveryControllerProvider);
      expect(state, isA<LocalRecoveryFinished>());
      expect((state as LocalRecoveryFinished).remaining, 2);
      expect(repository.regenerations, isEmpty);
    });
  });

  group('LocalRecoveryScreen', () {
    testWidgets('Given a successful recovery '
        'When it settles '
        'Then the code is said to be spent and the remainder counted '
        '(UC-08 step 4)', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts(onRecover: (_, _, _) => recovered(remaining: 4)),
      );
      await submitRecovery(tester);

      expect(find.textContaining('now used up'), findsOneWidget);
      expect(find.textContaining('4 codes left'), findsOneWidget);
    });

    testWidgets('Given the last code was used '
        'When it settles '
        'Then the screen says there is no way back, and offers none '
        '(UC-08 AF-02)', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts(onRecover: (_, _, _) => recovered(remaining: 0)),
      );
      await submitRecovery(tester);

      expect(find.textContaining('it was your last one'), findsOneWidget);
      expect(find.textContaining('no way back'), findsOneWidget);
    });

    testWidgets('Given regeneration fails '
        'When it is reported '
        'Then the screen says explicitly that the old codes are still valid '
        '(UC-08 AF-05)', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts(
          onRecover: (_, _, _) => recovered(remaining: 3),
          onRegenerate: (_) => const Failure(
            message: 'The credential store could not be written.',
            kind: FailureKind.serverError,
          ),
        ),
      );
      await submitRecovery(tester);

      await tester.tap(find.byKey(const Key('recovery.regenerate')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Nothing changed'), findsOneWidget);
      expect(find.textContaining('still valid'), findsOneWidget);
    });

    testWidgets('Given new codes are issued '
        'When they are shown '
        'Then finishing is gated on confirming they were kept', (tester) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts(
          onRecover: (_, _, _) => recovered(),
          onRegenerate: (_) => const Success(
            CreatedLocalAccount(
              displayName: '',
              recoveryCodes: ['NEW-1', 'NEW-2'],
            ),
          ),
        ),
      );
      await submitRecovery(tester);

      await tester.tap(find.byKey(const Key('recovery.regenerate')));
      await tester.pumpAndSettle();

      expect(find.textContaining('NEW-1'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('recovery.done')))
            .onPressed,
        isNull,
      );

      await tester.tap(find.byKey(const Key('recovery.kept')));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('recovery.done')))
            .onPressed,
        isNotNull,
      );
    });
    testWidgets('Given new codes are issued '
        'When they are shown '
        "Then they are set in the design system's monospace face", (
      tester,
    ) async {
      await pumpScreen(
        tester,
        FakeLocalAccounts(
          onRecover: (_, _, _) => recovered(),
          onRegenerate: (_) => _newCodes,
        ),
      );
      await submitRecovery(tester);
      await tester.tap(find.byKey(const Key('recovery.regenerate')));
      await tester.pumpAndSettle();

      final codes = tester.widget<SelectableText>(
        find.descendant(
          of: find.byKey(const Key('recovery.newCodes')),
          matching: find.byType(SelectableText),
        ),
      );

      expect(codes.style?.fontFamily, BifrostTextStyles.mono.fontFamily);
    });

    testWidgets('Given the core refuses the recovery '
        'When it answers '
        'Then its message is shown under the form, and editing clears it '
        '(UC-08 AF-01)', (tester) async {
      const single = 'That name and recovery code do not match an account.';
      await pumpScreen(
        tester,
        FakeLocalAccounts(
          onRecover: (_, _, _) =>
              const Failure(message: single, kind: FailureKind.unauthenticated),
        ),
      );
      await submitRecovery(tester);

      expect(find.text(single), findsOneWidget);

      await tester.enterText(find.byKey(const Key('recovery.code')), 'BBBB');
      await tester.pumpAndSettle();

      expect(find.text(single), findsNothing);
    });

    testWidgets('Given a filled form '
        'When the new secret is submitted from the keyboard '
        'Then recovery is attempted with the trimmed name and code', (
      tester,
    ) async {
      final repository = FakeLocalAccounts(onRecover: (_, _, _) => recovered());
      await pumpScreen(tester, repository);

      await tester.enterText(
        find.byKey(const Key('recovery.name')),
        ' Local User ',
      );
      await tester.enterText(
        find.byKey(const Key('recovery.code')),
        ' AAAA-1111 ',
      );
      await tester.enterText(
        find.byKey(const Key('recovery.secret')),
        'new-secret',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(repository.recoveries.single, (
        name: 'Local User',
        code: 'AAAA-1111',
        newSecret: 'new-secret',
      ));
      expect(find.textContaining('now used up'), findsOneWidget);
    });

    testWidgets('Given regeneration failed '
        'When the user tries again and it succeeds '
        'Then the new codes are shown (UC-08 AF-05)', (tester) async {
      var attempts = 0;
      final repository = FakeLocalAccounts(
        onRecover: (_, _, _) => recovered(remaining: 3),
        onRegenerate: (_) => attempts++ == 0
            ? const Failure(
                message: 'The credential store could not be written.',
                kind: FailureKind.serverError,
              )
            : _newCodes,
      );
      await pumpScreen(tester, repository);
      await submitRecovery(tester);
      await tester.tap(find.byKey(const Key('recovery.regenerate')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('recovery.retryRegenerate')));
      await tester.pumpAndSettle();

      expect(repository.regenerations, ['new-secret', 'new-secret']);
      expect(find.byKey(const Key('recovery.newCodes')), findsOneWidget);
    });

    testWidgets('Given new codes are showing '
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
      await pumpScreen(
        tester,
        FakeLocalAccounts(
          onRecover: (_, _, _) => recovered(),
          onRegenerate: (_) => _newCodes,
        ),
      );
      await submitRecovery(tester);
      await tester.tap(find.byKey(const Key('recovery.regenerate')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('recovery.copy')));
      await tester.pumpAndSettle();

      expect(copied, ['NEW-1\nNEW-2']);
      expect(find.text('Copied to the clipboard.'), findsOneWidget);
    });

    testWidgets('Given new codes are showing '
        'When the user confirms keeping them and finishes '
        'Then the screen reports it is finished', (tester) async {
      var finished = 0;
      await pumpScreen(
        tester,
        FakeLocalAccounts(
          onRecover: (_, _, _) => recovered(),
          onRegenerate: (_) => _newCodes,
        ),
        onFinished: () => finished++,
      );
      await submitRecovery(tester);
      await tester.tap(find.byKey(const Key('recovery.regenerate')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('recovery.kept')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recovery.done')));
      await tester.pumpAndSettle();

      expect(finished, 1);
    });
  });
}
