import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/ingestion/data/connection_repository.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:fortuna_ui/features/privacy/data/consent_repository.dart';
import 'package:fortuna_ui/features/privacy/data/erasure_repository.dart';
import 'package:fortuna_ui/features/privacy/state/erasure_controller.dart';
import 'package:fortuna_ui/features/privacy/ui/privacy_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/copy_instance.dart';
import '../../support/look_expectations.dart';
import '../local_copy/support/fake_sync_timers.dart';
import '../local_copy/support/replica_rig.dart';
import 'consent_test.dart' show FakeConnections, FakeConsents;

class FakeErasure implements ErasureRepository {
  FakeErasure({this.answer});

  Result<ErasureReport> Function(String confirmation)? answer;
  final List<String> attempts = [];

  @override
  Future<Result<ErasureReport>> erase(String confirmation) async {
    attempts.add(confirmation);
    return answer?.call(confirmation) ??
        const Success(
          ErasureReport(
            erased: {'transactions': 12, 'accounts': 2},
            revokedConnections: 1,
          ),
        );
  }
}

/// Preferences that can't be written: the copy's marker can't change.
class _FailingPreferences extends InMemoryPreferencesStore {
  @override
  Future<void> write(PreferenceKey key, String value) async =>
      throw StateError('preferences failed');

  @override
  Future<void> remove(PreferenceKey key) async =>
      throw StateError('preferences failed');
}

/// Sync's lock as it is, saying when work runs under it.
class _LoggingSync extends SyncController {
  _LoggingSync(this.log);

  final List<String> log;

  @override
  Future<T> exclusive<T>(Future<T> Function() work) =>
      super.exclusive(() async {
        log.add('lock:in');
        try {
          return await work();
        } finally {
          log.add('lock:out');
        }
      });
}

ProviderContainer containerWith({
  required FakeErasure erasure,
  FakeConnections? connections,
  bool copy = false,
  FakeReplica? replica,
  DeviceKeyStore? keys,
  PreferencesStore? preferences,
  List<Override> extra = const [],
}) {
  final container = ProviderContainer(
    overrides: [
      if (copy) ...[
        instanceConfigProvider.overrideWith(CopyInstance.new),
        replicaRepositoryProvider.overrideWithValue(replica ?? FakeReplica([])),
        deviceKeyStoreProvider.overrideWithValue(
          keys ?? InMemoryDeviceKeyStore(),
        ),
        syncTimersProvider.overrideWithValue(FakeSyncTimers()),
      ],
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
      erasureRepositoryProvider.overrideWithValue(erasure),
      connectionRepositoryProvider.overrideWithValue(
        connections ?? FakeConnections(const Success([])),
      ),
      ...extra,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> pumpPrivacy(
  WidgetTester tester, {
  required FakeErasure erasure,
  FakeConnections? connections,
}) async {
  // The privacy screen is long and its ListView builds lazily, so a
  // phone-sized surface leaves the erasure section unbuilt. A tall window
  // tests the screen rather than the scroll physics.
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(
          const AppConfig(
            apiBaseUrl: 'https://fortuna.example',
            googleClientId: '',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
        ),
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        erasureRepositoryProvider.overrideWithValue(erasure),
        consentRepositoryProvider.overrideWithValue(
          FakeConsents(onList: () => const Success(<Consent>[])),
        ),
        connectionRepositoryProvider.overrideWithValue(
          connections ?? FakeConnections(const Success([])),
        ),
      ],
      child: const MaterialApp(home: PrivacyScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  Future<ProviderContainer> erasedInCopy(
    FakeReplica replica,
    DeviceKeyStore keys,
  ) async {
    final container = containerWith(
      erasure: FakeErasure(),
      copy: true,
      replica: replica,
      keys: keys,
    );
    await keys.write('k1');
    await container
        .read(sessionProvider.notifier)
        .grant(
          token: 't',
          session: const SignedIn(
            role: Role.accountOwner,
            mode: AppMode.connected,
            subjectReference: 'subject-1',
          ),
        );
    return container;
  }

  test('GivenCopy_WhenAccountErased_ThenCopyErasedAndSignedOut (UC-44, '
      'FR-SY-03, A16)', () async {
    final log = <String>[];
    final replica = FakeReplica(log);
    final keys = InMemoryDeviceKeyStore();
    final container = await erasedInCopy(replica, keys);
    container.listen(
      instanceConfigProvider.select((i) => i.localCopy),
      (_, next) => log.add(
        next == null ? 'marker:none' : 'marker:${next.ending?.name ?? 'set'}',
      ),
    );

    await container.read(erasureControllerProvider.notifier).finish();

    expect(log, ['marker:eraseAccount', 'end keep:false', 'marker:none']);
    expect(await keys.read(), isNull, reason: 'the device key is cleared');
    expect(container.read(instanceConfigProvider).localCopy, isNull);
    final session = container.read(sessionProvider);
    expect(session, isA<SignedOut>());
    expect(
      (session as SignedOut).reason,
      'Your account was erased. Nothing of it remains here.',
    );
  });

  test('GivenCopyEndFails_WhenAccountErased_ThenSignedOutSaysSoAndErase'
      'LeftForTheNextStart (UC-44, A16)', () async {
    final replica = FakeReplica([])
      ..endFailure = const Failure(
        message: 'The core could not end the copy.',
        kind: FailureKind.serverError,
      );
    final keys = InMemoryDeviceKeyStore();
    final container = await erasedInCopy(replica, keys);

    await container.read(erasureControllerProvider.notifier).finish();

    final session = container.read(sessionProvider);
    expect(session, isA<SignedOut>(), reason: 'the account is gone');
    expect((session as SignedOut).reason, accountErasedCopyNotYet);
    expect(
      container.read(instanceConfigProvider).localCopy?.ending,
      LocalCopyEnding.eraseAccount,
      reason: 'the next start finishes the erase, unsent or not (A8a, A68)',
    );
    expect(await keys.read(), 'k1', reason: 'the end still needs the key');
  });

  test('GivenCopyWriteInFlight_WhenAccountErased_ThenItIsWaitedForBefore'
      'TheEnd (UC-44, A54)', () async {
    final log = <String>[];
    final keys = InMemoryDeviceKeyStore();
    final container = await erasedInCopy(FakeReplica(log), keys);
    final access = container.read(localCopyAccessProvider.notifier)
      ..gatedRequestStarted();

    final finishing = container
        .read(erasureControllerProvider.notifier)
        .finish();
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(log, isEmpty, reason: 'not ended while a write is on its way');
    expect(access.closing, isTrue, reason: 'no new write gets through');

    access.gatedRequestEnded();
    await finishing;

    expect(log, ['end keep:false']);
    expect(container.read(sessionProvider), isA<SignedOut>());
  });

  test('GivenCopy_WhenAccountErased_ThenTheCopyIsMarkedUnderTheSyncLock '
      '(A74)', () async {
    final log = <String>[];
    final keys = InMemoryDeviceKeyStore();
    final container = containerWith(
      erasure: FakeErasure(),
      copy: true,
      replica: FakeReplica([]),
      keys: keys,
      extra: [syncControllerProvider.overrideWith(() => _LoggingSync(log))],
    );
    await keys.write('k1');
    container.listen(
      instanceConfigProvider.select((i) => i.localCopy),
      (_, next) => log.add('marker:${next?.ending?.name ?? 'set'}'),
    );

    await container.read(erasureControllerProvider.notifier).erase('ERASE');

    // Inside the lock: a cycle or an ending that holds it (and rewrites
    // the marker) runs wholly before the mark, never across it.
    expect(log, ['lock:in', 'marker:eraseAccount', 'lock:out']);
    expect(container.read(erasureControllerProvider), isA<ErasureDone>());
  });

  test(
    'GivenMarkingFails_WhenAccountErased_ThenStillSignedOut (UC-44, A16)',
    () async {
      final replica = FakeReplica([]);
      final keys = InMemoryDeviceKeyStore();
      final container = containerWith(
        erasure: FakeErasure(),
        copy: true,
        replica: replica,
        keys: keys,
        preferences: _FailingPreferences(),
      );
      await keys.write('k1');

      await container.read(erasureControllerProvider.notifier).finish();

      final session = container.read(sessionProvider);
      expect(session, isA<SignedOut>(), reason: 'the account is gone');
      expect((session as SignedOut).reason, accountErasedCopyNotYet);
    },
  );

  group('ErasureController.isConfirmed', () {
    test('Given the exact word the API demands '
        'When it is checked '
        'Then it confirms', () {
      expect(ErasureController.isConfirmed('ERASE'), isTrue);
    });

    test('Given anything else, including a different case '
        'When it is checked '
        'Then it does not confirm', () {
      for (final typed in ['', 'erase', 'Erase', ' ERASE', 'ERASE ', 'yes']) {
        expect(
          ErasureController.isConfirmed(typed),
          isFalse,
          reason: '"$typed" must not confirm',
        );
      }
    });
  });

  group('ErasureController', () {
    test(
      'Given live connections '
      'When erasure begins '
      'Then they are named before anything is confirmed (UC-44 AF-04)',
      () async {
        final container = containerWith(
          erasure: FakeErasure(),
          connections: FakeConnections(
            Success([
              Connection(
                id: 'a',
                state: BankConnectionState.active,
                connectedAt: DateTime(2026),
                externalReference: 'Bank A',
              ),
              Connection(
                id: 'b',
                state: BankConnectionState.revoked,
                connectedAt: DateTime(2026),
              ),
            ]),
          ),
        );

        await container.read(erasureControllerProvider.notifier).begin();

        final state = container.read(erasureControllerProvider);
        expect(state, isA<ErasureConfirming>());
        expect((state as ErasureConfirming).liveConnections.map((c) => c.id), [
          'a',
        ]);
      },
    );

    test('Given the confirmation is not the required word '
        'When erasure is attempted '
        'Then nothing is sent (UC-44 AF-01)', () async {
      final erasure = FakeErasure();
      final container = containerWith(erasure: erasure);

      await container.read(erasureControllerProvider.notifier).erase('erase');

      expect(erasure.attempts, isEmpty);
      expect(container.read(erasureControllerProvider), isA<ErasureRefused>());
    });

    test('Given the user backs out '
        'When they cancel '
        'Then nothing was erased (UC-44 AF-01)', () async {
      final erasure = FakeErasure();
      final container = containerWith(erasure: erasure);
      final controller = container.read(erasureControllerProvider.notifier);

      await controller.begin();
      controller.cancel();

      expect(container.read(erasureControllerProvider), isA<ErasureIdle>());
      expect(erasure.attempts, isEmpty);
    });

    test('Given the exact confirmation '
        'When erasure succeeds '
        'Then what was erased is reported (UC-44 step 6)', () async {
      final erasure = FakeErasure();
      final container = containerWith(erasure: erasure);

      await container.read(erasureControllerProvider.notifier).erase('ERASE');

      final state = container.read(erasureControllerProvider);
      expect(state, isA<ErasureDone>());
      final report = (state as ErasureDone).report;
      expect(report.erased['transactions'], 12);
      expect(report.totalRecords, 14);
      expect(report.revokedConnections, 1);
      expect(erasure.attempts, ['ERASE']);
    });

    test('Given the erasure fails partway '
        'When it is reported '
        'Then the user is told the account is intact (UC-44 AF-02)', () async {
      final container = containerWith(
        erasure: FakeErasure(
          answer: (_) => const Failure(
            message: 'The erasure could not be completed.',
            kind: FailureKind.serverError,
          ),
        ),
      );

      await container.read(erasureControllerProvider.notifier).erase('ERASE');

      final state = container.read(erasureControllerProvider);
      expect(state, isA<ErasureRefused>());
      // The part that matters: not just that it failed, but where they stand.
      expect(state.message, contains('your account is intact'));
    });

    test('Given the API refuses the erasure '
        'When it answers '
        "Then the API's reason is presented (UC-44 AF-03)", () async {
      final container = containerWith(
        erasure: FakeErasure(
          answer: (_) => const Failure(
            message: 'This account cannot be erased while an import runs.',
            kind: FailureKind.conflict,
          ),
        ),
      );

      await container.read(erasureControllerProvider.notifier).erase('ERASE');

      expect(
        container.read(erasureControllerProvider).message,
        contains('cannot be erased while an import runs'),
      );
    });

    test(
      'Given the erasure completed '
      'When the user closes it '
      'Then the session ends and the token is cleared (UC-44 step 6)',
      () async {
        final container = containerWith(erasure: FakeErasure());
        await container.read(tokenStoreProvider).write('a-token');
        final controller = container.read(erasureControllerProvider.notifier);

        await controller.erase('ERASE');
        await controller.finish();

        expect(container.read(sessionProvider).isAuthenticated, isFalse);
        expect(await container.read(tokenStoreProvider).read(), isNull);
      },
    );
  });

  group('Erasure on the privacy screen', () {
    testWidgets('Given erasure is begun '
        'When the consequences are shown '
        'Then it says it is irreversible and unlike a record deletion '
        '(UC-44 step 2, FR-PR-08)', (tester) async {
      await pumpPrivacy(tester, erasure: FakeErasure());

      await tester.tap(find.byKey(const Key('erasure.begin')));
      await tester.pumpAndSettle();

      expect(find.textContaining('irreversible'), findsOneWidget);
      expect(find.textContaining('restore a record from'), findsOneWidget);
      // FR-PR-08: the audit trail survives, without identifying them.
      expect(find.textContaining('no longer identify you'), findsOneWidget);
    });

    testWidgets('Given the erasure section '
        'When it is drawn '
        "Then its title is the text theme's, as the other sections' are, and "
        "the final button is in the error's colours", (tester) async {
      await pumpPrivacy(tester, erasure: FakeErasure());

      final title = find.text('Erase this account');
      expect(
        tester.widget<Text>(title).style,
        Theme.of(tester.element(title)).textTheme.titleMedium,
      );

      await tester.tap(find.byKey(const Key('erasure.begin')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('erasure.confirmation')),
        ErasureController.requiredWord,
      );
      await tester.pump();

      final confirm = find.byKey(const Key('erasure.confirm'));
      final colors = BifrostColors.of(tester.element(confirm));
      final style = tester.widget<FilledButton>(confirm).style!;
      expect(style.backgroundColor!.resolve({}), colors.error);
      expect(style.foregroundColor!.resolve({}), colors.onError);
    });

    testWidgets('Given a wide window '
        'When erasure is begun '
        "Then the confirmation's field and buttons, and the export's button, "
        "are at most a form's width on the keyline", (tester) async {
      await pumpPrivacy(tester, erasure: FakeErasure());

      final request = find.byKey(const Key('export.request'));
      final inset = pageInsetAt(tester, request);
      expect(tester.getRect(request).left, inset);
      expect(tester.getRect(request).width, BifrostSizes.formMax);

      final begin = find.byKey(const Key('erasure.begin'));
      expect(tester.getRect(begin).width, BifrostSizes.formMax);

      await tester.tap(begin);
      await tester.pumpAndSettle();

      for (final key in [
        'erasure.confirmation',
        'erasure.confirm',
        'erasure.cancel',
      ]) {
        final rect = tester.getRect(find.byKey(Key(key)));
        expect(rect.left, inset, reason: key);
        expect(rect.width, BifrostSizes.formMax, reason: key);
      }
    });

    testWidgets('Given erasure is begun '
        'When the consequences are shown '
        'Then the export is offered first (UC-44 step 3)', (tester) async {
      await pumpPrivacy(tester, erasure: FakeErasure());

      await tester.tap(find.byKey(const Key('erasure.begin')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('erasure.exportFirst')), findsOneWidget);
    });

    testWidgets('Given the confirmation field is empty or wrong '
        'When it is inspected '
        'Then erasing is not possible (UC-44 step 4, FR-PR-07)', (
      tester,
    ) async {
      await pumpPrivacy(tester, erasure: FakeErasure());

      await tester.tap(find.byKey(const Key('erasure.begin')));
      await tester.pumpAndSettle();

      FilledButton confirm() =>
          tester.widget<FilledButton>(find.byKey(const Key('erasure.confirm')));

      expect(confirm().onPressed, isNull);

      await tester.enterText(
        find.byKey(const Key('erasure.confirmation')),
        'erase',
      );
      await tester.pumpAndSettle();
      expect(confirm().onPressed, isNull);

      await tester.enterText(
        find.byKey(const Key('erasure.confirmation')),
        'ERASE',
      );
      await tester.pumpAndSettle();
      expect(confirm().onPressed, isNotNull);
    });

    testWidgets('Given live connections '
        'When the confirmation is shown '
        'Then they are named (UC-44 AF-04)', (tester) async {
      await pumpPrivacy(
        tester,
        erasure: FakeErasure(),
        connections: FakeConnections(
          Success([
            Connection(
              id: 'a',
              state: BankConnectionState.active,
              connectedAt: DateTime(2026),
              externalReference: 'Bank A',
            ),
          ]),
        ),
      );

      await tester.tap(find.byKey(const Key('erasure.begin')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('erasure.connection.a')), findsOneWidget);
    });

    testWidgets('Given a completed erasure '
        'When it is reported '
        'Then what went is listed before the session ends (UC-44 step 6)', (
      tester,
    ) async {
      await pumpPrivacy(tester, erasure: FakeErasure());

      await tester.tap(find.byKey(const Key('erasure.begin')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('erasure.confirmation')),
        'ERASE',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('erasure.confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('erasure.done')), findsOneWidget);
      expect(find.textContaining('12 transactions'), findsOneWidget);
    });
    testWidgets('Given the API refuses the erasure '
        'When it answers '
        'Then the screen says the account is intact and erasure can be begun '
        'again (UC-44 AF-02)', (tester) async {
      await pumpPrivacy(
        tester,
        erasure: FakeErasure(
          answer: (_) => const Failure(
            message: 'The erasure could not be completed.',
            kind: FailureKind.serverError,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('erasure.begin')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('erasure.confirmation')),
        'ERASE',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('erasure.confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('erasure.refused')), findsOneWidget);
      expect(
        find.text(
          'The erasure could not be completed. Nothing was erased and your '
          'account is intact.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('erasure.begin')), findsOneWidget);
    });

    testWidgets('Given the erasure report '
        'When the user closes it '
        'Then the session ends, saying why (UC-44 step 6)', (tester) async {
      await pumpPrivacy(tester, erasure: FakeErasure());
      await tester.tap(find.byKey(const Key('erasure.begin')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('erasure.confirmation')),
        'ERASE',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('erasure.confirm')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('erasure.finish')));
      await tester.pumpAndSettle();

      final session = ProviderScope.containerOf(
        tester.element(find.byType(PrivacyScreen)),
      ).read(sessionProvider);
      expect(session, isA<SignedOut>());
      expect(
        (session as SignedOut).reason,
        'Your account was erased. Nothing of it remains here.',
      );
    });
  });
}
