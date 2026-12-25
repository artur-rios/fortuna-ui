import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/features/auth/ui/sign_in_screen.dart'
    show useThisDeviceOnlyLabel;
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';
import 'package:fortuna_ui/features/local_copy/state/eligibility.dart';
import 'package:fortuna_ui/features/local_copy/state/lost_copy.dart';
import 'package:fortuna_ui/features/local_copy/state/start_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/turn_off_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/device_screen.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/copy_instance.dart';
import '../../../support/look_expectations.dart';
import '../support/fake_controllers.dart';

const _owner = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'subject-1',
);

const _connected = InstanceConfig(
  address: copyAddress,
  mode: AppMode.connected,
  coreLibrary: CoreLibraryAvailability.available,
);

class _Instance extends InstanceConfigController {
  _Instance(this.config);

  final InstanceConfig config;

  @override
  InstanceConfig build() => config;
}

class _Screen {
  _Screen(
    this.container,
    this.start,
    this.sync,
    this.preferences,
    this.turnOff,
  );

  final ProviderContainer container;
  final FakeStart start;
  final FakeSync sync;
  final FakeTurnOff turnOff;
  final InMemoryPreferencesStore preferences;

  Future<DeviceMode> get deviceMode =>
      container.read(deviceModeProvider.future);
}

Future<_Screen> _pump(
  WidgetTester tester, {
  SessionState session = _owner,
  InstanceConfig instance = _connected,
  bool holdsCopy = false,
  bool eligible = true,
  Future<bool> Function()? readEligibility,
  ServerOffer? offer = const ServerOffer(
    paymentsEnabled: true,
    plans: [],
    localCopies: true,
  ),
  StartCopyState startState = const StartIdle(),
  SyncStatus status = const SyncStatus(SyncPhase.synced),
  InMemoryPreferencesStore? preferences,
  TurnOffState turnOffState = const TurnOffIdle(),
  CopyAccessState access = const CopyAccessNone(),
  _LostCopy? lost,
}) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final start = FakeStart(startState);
  final sync = FakeSync(status);
  final turnOff = FakeTurnOff(turnOffState);
  final store = preferences ?? InMemoryPreferencesStore();
  final container = ProviderContainer(
    overrides: [
      sessionProvider.overrideWith(() => FixedSession(session)),
      instanceConfigProvider.overrideWith(
        holdsCopy ? CopyInstance.new : () => _Instance(instance),
      ),
      preferencesStoreProvider.overrideWithValue(store),
      localCopyEligibilityProvider.overrideWith(
        (ref) => readEligibility?.call() ?? Future.value(eligible),
      ),
      offerProvider.overrideWith((ref) async => offer),
      startCopyControllerProvider.overrideWith(() => start),
      syncControllerProvider.overrideWith(() => sync),
      turnOffControllerProvider.overrideWith(() => turnOff),
      localCopyAccessProvider.overrideWith(() => _Access(access)),
      if (lost != null) lostCopyProvider.overrideWith(lost.bind),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: DeviceScreen()),
    ),
  );
  // Not settled: a start under way spins for as long as it is shown. Two
  // frames take in the eligibility and the offer.
  await tester.pump();
  await tester.pump();
  return _Screen(container, start, sync, store, turnOff);
}

Finder _key(String name) => find.byKey(Key('localCopy.$name'));

/// The copy's access, in the state the test gives.
class _Access extends LocalCopyAccess {
  _Access(this.initial);

  final CopyAccessState initial;

  @override
  CopyAccessState build() => initial;
}

/// Discarding a copy whose key is lost, counted.
class _LostCopy {
  int discards = 0;

  /// What the discard answers.
  LostCopyDiscard answer = LostCopyDiscard.discarded;

  LostCopy bind(Ref ref) => _CountingLostCopy(ref, this);
}

class _CountingLostCopy extends LostCopy {
  _CountingLostCopy(super.ref, this.counter);

  final _LostCopy counter;

  @override
  Future<LostCopyDiscard> discard() async {
    counter.discards++;
    return counter.answer;
  }
}

RadioGroup<DeviceMode> _modes(WidgetTester tester) =>
    tester.widget<RadioGroup<DeviceMode>>(
      find.descendant(
        of: _key('mode'),
        matching: find.byType(RadioGroup<DeviceMode>),
      ),
    );

void main() {
  group('Settings → This device (UC-55, FR-SY-01, FR-SY-02)', () {
    testWidgets('GivenServerOnly_WhenKeepCopyChosen_ThenStartRunsAndSteps'
        'Shown (UC-55 main flow)', (tester) async {
      final screen = await _pump(tester);
      screen.start.onStart = (start) =>
          start.become(const StartWorking(StartStep.checking));

      expect(find.text(thisDeviceTitle), findsOneWidget);
      expect(_key('mode'), findsOneWidget);
      expect(find.text('Server only'), findsOneWidget);
      expect(find.text('Keep a copy on this device'), findsOneWidget);
      expect(_modes(tester).groupValue, DeviceMode.serverOnly);

      await tester.tap(_key('mode.keepCopy'));
      await tester.pump();

      expect(screen.start.calls, ['start']);
      expect(_key('step'), findsOneWidget);
      expect(find.text("Checking this device's data…"), findsOneWidget);
      expect(_modes(tester).groupValue, DeviceMode.keepCopy);

      screen.start.become(const StartWorking(StartStep.downloading));
      await tester.pump();

      expect(find.text('Downloading your data…'), findsOneWidget);
      expect(find.text("Checking this device's data…"), findsNothing);
    });

    test('GivenEachStep_WhenLabelled_ThenItsTextIsTheSharedOne (UC-55 '
        'step 4)', () {
      expect(StartStep.values.map((step) => step.label), [
        stepCheckingText,
        stepSavingDeviceDataText,
        stepMakingServerCopyText,
        stepDownloadingText,
        stepPuttingOnDeviceText,
      ]);
    });

    testWidgets('GivenEachStep_WhenWorking_ThenItsOwnText (UC-55 step 4)', (
      tester,
    ) async {
      final screen = await _pump(tester);

      for (final step in StartStep.values) {
        screen.start.become(StartWorking(step));
        await tester.pump();

        expect(
          tester.widget<Text>(_key('step')).data,
          step.label,
          reason: step.name,
        );
      }
    });

    testWidgets('GivenStartUnderWay_WhenShown_ThenChoiceCannotChange (UC-55)', (
      tester,
    ) async {
      final screen = await _pump(
        tester,
        startState: const StartWorking(StartStep.downloading),
      );

      await tester.tap(_key('mode.serverOnly'));
      await tester.pump();

      expect(screen.start.calls, isEmpty);
      expect(_modes(tester).groupValue, DeviceMode.keepCopy);
    });

    testWidgets('GivenWebStorageRefused_WhenStarting_ThenSaysNotKeptAndGoesOn '
        '(FR-SY-02)', (tester) async {
      final screen = await _pump(
        tester,
        startState: const StartWorking(
          StartStep.makingServerCopy,
          storagePersistent: false,
        ),
      );

      expect(tester.widget<Text>(_key('storage')).data, storageNotKeptText);
      expect(find.text(StartStep.makingServerCopy.label), findsOneWidget);

      screen.start.become(
        const StartWorking(StartStep.downloading, storagePersistent: false),
      );
      await tester.pump();

      expect(find.text(StartStep.downloading.label), findsOneWidget);
      expect(tester.widget<Text>(_key('storage')).data, storageNotKeptText);
    });

    testWidgets('GivenWebStorageGranted_WhenStarting_ThenSaysKept (FR-SY-02)', (
      tester,
    ) async {
      await _pump(
        tester,
        startState: const StartWorking(
          StartStep.downloading,
          storagePersistent: true,
        ),
      );

      expect(tester.widget<Text>(_key('storage')).data, storageKeptText);
    });

    testWidgets(
      'GivenNoBrowserAnswer_WhenStarting_ThenNothingAboutStorage (FR-SY-02)',
      (tester) async {
        await _pump(
          tester,
          startState: const StartWorking(StartStep.downloading),
        );

        expect(_key('storage'), findsNothing);
      },
    );

    testWidgets('GivenCoreHoldsUnsettledData_WhenStarting_ThenPasswordForm'
        'SaysSavedFirst (UC-55 AF-01)', (tester) async {
      final screen = await _pump(tester);
      screen.start.onStart = (start) =>
          start.become(const StartNeedsPassword(saveFirst: true));

      await tester.tap(_key('mode.keepCopy'));
      await tester.pump();

      expect(_key('passwordForm'), findsOneWidget);
      expect(tester.widget<Text>(_key('savedFirst')).data, passwordSavesFirst);
      expect(_key('name'), findsOneWidget);
      expect(_key('password'), findsOneWidget);
    });

    testWidgets('GivenCoreHoldsSettledData_WhenPasswordAsked_ThenNothingSaid'
        'AboutSaving (UC-55 AF-01)', (tester) async {
      await _pump(
        tester,
        startState: const StartNeedsPassword(saveFirst: false),
      );

      expect(_key('savedFirst'), findsNothing);
      expect(find.text(passwordErasesSettled), findsOneWidget);
    });

    testWidgets('GivenPasswordAsked_WhenShown_ThenTheSameLabelsAsKeeping'
        'TheCopy (M7)', (tester) async {
      await _pump(
        tester,
        startState: const StartNeedsPassword(saveFirst: false),
      );

      expect(find.widgetWithText(TextField, accountNameLabel), findsOneWidget);
      expect(
        find.widgetWithText(TextField, accountSecretLabel),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, continueLabel), findsOneWidget);
      expect(find.widgetWithText(TextButton, cancelLabel), findsOneWidget);
    });

    testWidgets(
      'GivenPasswordForm_WhenSubmitted_ThenNameAndPasswordSent (UC-55 AF-01)',
      (tester) async {
        final screen = await _pump(
          tester,
          startState: const StartNeedsPassword(saveFirst: true),
        );

        await tester.enterText(_key('name'), 'Ana');
        await tester.enterText(_key('password'), 'correct horse');
        await tester.tap(_key('submit'));
        await tester.pump();

        expect(screen.start.calls, ['submit:Ana:correct horse']);
      },
    );

    testWidgets('GivenWrongPassword_WhenAnswered_ThenTheCoresWordsUnderThe'
        'Form', (tester) async {
      await _pump(
        tester,
        startState: const StartNeedsPassword(
          saveFirst: false,
          error: 'The name or the secret is not right.',
        ),
      );

      expect(
        tester.widget<Text>(_key('error')).data,
        'The name or the secret is not right.',
      );
      expect(_key('passwordForm'), findsOneWidget);
    });

    testWidgets('Given a wrong password '
        'When the form says so '
        "Then it is an error line: the error's icon beside words in another "
        "colour, and the form is at most a form's width on the keyline", (
      tester,
    ) async {
      await _pump(
        tester,
        startState: const StartNeedsPassword(
          saveFirst: false,
          error: 'The name or the secret is not right.',
        ),
      );

      expectErrorLine(tester, _key('error'));
      final form = tester.getRect(_key('passwordForm'));
      expect(form.left, pageInsetAt(tester, _key('passwordForm')));
      expect(form.width, BifrostSizes.formMax);
    });

    testWidgets(
      'GivenPasswordForm_WhenCancelled_ThenStartCancelled (UC-55 AF-01)',
      (tester) async {
        final screen = await _pump(
          tester,
          startState: const StartNeedsPassword(saveFirst: false),
        );

        await tester.tap(_key('cancel'));
        await tester.pump();

        expect(screen.start.calls, ['cancel']);
        expect(_key('passwordForm'), findsNothing);
      },
    );

    testWidgets('GivenWebSaveUnconfirmed_WhenAsked_ThenTheSaveQuestionAnd'
        'ItsAnswers (UC-55 AF-01, FR-BL-15)', (tester) async {
      final screen = await _pump(
        tester,
        startState: const StartConfirmSave('fortuna-this-device-data.zip'),
      );

      expect(_key('confirmSave'), findsOneWidget);
      expect(
        find.text(confirmSaveText('fortuna-this-device-data.zip')),
        findsOneWidget,
      );

      await tester.tap(_key('savedConfirm'));
      await tester.tap(_key('savedDecline'));
      await tester.pump();

      expect(screen.start.calls, ['confirmSaved', 'declineSaved']);
    });

    testWidgets('GivenNothingChanged_WhenShown_ThenTheReasonAndDismissed'
        'ToIdle', (tester) async {
      final screen = await _pump(
        tester,
        startState: const StartNothingChanged(
          'fortuna-this-device-data.zip was not saved.',
        ),
      );

      expect(
        tester.widget<Text>(_key('nothingChanged')).data,
        'fortuna-this-device-data.zip was not saved.',
      );

      await tester.tap(_key('dismiss'));
      await tester.pump();

      expect(screen.start.calls, ['cancel']);
      expect(_key('nothingChanged'), findsNothing);
      expect(_modes(tester).groupValue, DeviceMode.serverOnly);
    });

    testWidgets('GivenStartFailed_WhenShown_ThenTheMessageServerOnlyAnd'
        'Dismissed (UC-55 AF-02)', (tester) async {
      final screen = await _pump(
        tester,
        startState: const StartFailed(
          Failure(
            message: 'The server could not be reached.',
            kind: FailureKind.unreachable,
          ),
        ),
      );

      expect(
        tester.widget<Text>(_key('failed')).data,
        'The server could not be reached.',
      );
      expect(find.text(startFailedStaysServerOnly), findsOneWidget);

      await tester.tap(_key('dismiss'));
      await tester.pump();

      expect(screen.start.calls, ['cancel']);
      expect(_key('failed'), findsNothing);
    });

    testWidgets('GivenBlockedByUnownedData_WhenShown_ThenSaidAndDiscarded'
        'AfterTheWarning', (tester) async {
      final screen = await _pump(
        tester,
        startState: const StartBlockedByUnownedData(),
      );

      expect(
        tester.widget<Text>(_key('unownedData')).data,
        deviceHoldsUnownedData,
      );
      expect(find.text(copyNotDiscarded), findsNothing);

      await tester.tap(_key('discardUnowned'));
      await tester.pumpAndSettle();
      expect(find.text(discardLostCopyWarning), findsOneWidget);
      expect(screen.start.calls, isEmpty, reason: 'warned first');

      await tester.tap(_key('discardUnowned.cancel'));
      await tester.pumpAndSettle();
      expect(screen.start.calls, isEmpty);

      await tester.tap(_key('discardUnowned'));
      await tester.pumpAndSettle();
      await tester.tap(_key('discardUnowned.confirm'));
      await tester.pumpAndSettle();
      expect(screen.start.calls, ['discardUnownedData']);
    });

    testWidgets('GivenTheDiscardRefused_WhenShown_ThenCopyNotDiscardedSaid'
        'AndOfferedAgain', (tester) async {
      final screen = await _pump(
        tester,
        startState: const StartBlockedByUnownedData(discardFailed: true),
      );

      expect(find.text(copyNotDiscarded), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, discardLostCopyLabel),
        findsOneWidget,
      );

      await tester.tap(_key('dismiss'));
      await tester.pump();

      expect(screen.start.calls, ['cancel']);
      expect(_key('unownedData'), findsNothing);
    });

    testWidgets('GivenKeptData_WhenTheStartStops_ThenItsMessageUseThis'
        'DeviceOnlyAndNoDiscard (M4)', (tester) async {
      final screen = await _pump(
        tester,
        startState: const StartKeepsKeptData(),
      );

      expect(tester.widget<Text>(_key('keptData')).data, deviceKeepsKeptData);
      expect(find.text(discardLostCopyLabel), findsNothing);

      await tester.tap(find.text(useThisDeviceOnlyLabel));
      await tester.pump();

      expect(screen.start.calls, ['useThisDeviceOnly']);
    });

    testWidgets('GivenKeptDataWhoseSignOutFailed_WhenShown_ThenTheReason'
        '(M4)', (tester) async {
      await _pump(
        tester,
        startState: const StartKeepsKeptData(error: 'Not signed out.'),
      );

      expect(find.text('Not signed out.'), findsOneWidget);
      expect(find.text(useThisDeviceOnlyLabel), findsOneWidget);
    });

    testWidgets('GivenLocalModeEntered_WhenUseThisDeviceOnly_ThenTheLocal'
        'SignIn (M4)', (tester) async {
      final start = FakeStart(const StartKeepsKeptData())
        ..entersLocalMode = true;
      final container = ProviderContainer(
        overrides: [
          sessionProvider.overrideWith(() => FixedSession(_owner)),
          instanceConfigProvider.overrideWith(() => _Instance(_connected)),
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          localCopyEligibilityProvider.overrideWith((ref) async => true),
          offerProvider.overrideWith(
            (ref) async => const ServerOffer(
              paymentsEnabled: true,
              plans: [],
              localCopies: true,
            ),
          ),
          startCopyControllerProvider.overrideWith(() => start),
          syncControllerProvider.overrideWith(
            () => FakeSync(const SyncStatus(SyncPhase.synced)),
          ),
          turnOffControllerProvider.overrideWith(FakeTurnOff.new),
          localCopyAccessProvider.overrideWith(
            () => _Access(const CopyAccessNone()),
          ),
        ],
      );
      addTearDown(container.dispose);
      final router = GoRouter(
        initialLocation: Routes.settingsDevice,
        routes: [
          GoRoute(
            path: Routes.settingsDevice,
            builder: (_, _) => const DeviceScreen(),
          ),
          GoRoute(
            path: Routes.localSignIn,
            builder: (_, _) => const Text('local sign-in'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(find.text(useThisDeviceOnlyLabel));
      await tester.pumpAndSettle();

      expect(start.calls, ['useThisDeviceOnly']);
      expect(find.text('local sign-in'), findsOneWidget);
    });

    testWidgets('GivenStartWhoseEndIsUnknown_WhenFailed_ThenNotSaidServer'
        'Only', (tester) async {
      await _pump(
        tester,
        startState: const StartFailed(
          Failure(
            message: copyStartNotFinished,
            kind: FailureKind.unreachable,
            code: importOutcomeUnknownCode,
          ),
        ),
      );

      expect(tester.widget<Text>(_key('failed')).data, copyStartNotFinished);
      expect(find.text(startFailedStaysServerOnly), findsNothing);
    });

    testWidgets('GivenStartDone_WhenShown_ThenSaidAndDismissedToIdle', (
      tester,
    ) async {
      final screen = await _pump(
        tester,
        holdsCopy: true,
        startState: const StartDone(),
      );

      expect(find.text(copyKeptText), findsOneWidget);

      await tester.tap(_key('dismiss'));
      await tester.pump();

      expect(screen.start.calls, ['cancel']);
      expect(_key('done'), findsNothing);
      expect(_modes(tester).groupValue, DeviceMode.keepCopy);
    });

    for (final (name, question) in [
      ('PasswordAsked', const StartNeedsPassword(saveFirst: true)),
      ('WebSaveAsked', const StartConfirmSave('a.zip')),
    ]) {
      testWidgets('Given${name}_WhenScreenLeft_ThenStartCancelled (A9: the '
          "core's session is let go)", (tester) async {
        final screen = await _pump(tester, startState: question);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: screen.container,
            child: const MaterialApp(home: Text('elsewhere')),
          ),
        );
        await tester.pump();

        expect(screen.start.calls, ['cancel']);
      });
    }

    for (final (name, state) in [
      ('Working', const StartWorking(StartStep.downloading)),
      (
        'Failed',
        const StartFailed(
          Failure(message: 'No.', kind: FailureKind.unreachable),
        ),
      ),
      ('Done', const StartDone()),
    ]) {
      testWidgets('Given${name}_WhenScreenLeft_ThenNotCancelled', (
        tester,
      ) async {
        final screen = await _pump(tester, startState: state);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: screen.container,
            child: const MaterialApp(home: Text('elsewhere')),
          ),
        );
        await tester.pump();

        expect(screen.start.calls, isEmpty);
      });
    }

    testWidgets('GivenCopyHeld_WhenShown_ThenKeepSelectedWithTheStatusAnd'
        'SeeConflicts (FR-SY-11, UC-59)', (tester) async {
      final screen = await _pump(
        tester,
        holdsCopy: true,
        eligible: false,
        status: const SyncStatus(SyncPhase.waiting, pending: 3, conflicts: 2),
      );

      expect(_modes(tester).groupValue, DeviceMode.keepCopy);
      expect(tester.widget<Text>(_key('status')).data, '3 changes waiting');
      expect(find.text('2 conflicts'), findsOneWidget);
      expect(_key('seeConflicts'), findsOneWidget);
      expect(find.text('See conflicts'), findsOneWidget);

      screen.sync.become(const SyncStatus(SyncPhase.synced));
      await tester.pump();

      expect(tester.widget<Text>(_key('status')).data, 'Synced');
      expect(_key('seeConflicts'), findsNothing);
    });

    testWidgets('GivenNoCopy_WhenShown_ThenNoStatus', (tester) async {
      await _pump(tester);

      expect(_key('status'), findsNothing);
      expect(_key('seeConflicts'), findsNothing);
    });

    testWidgets('GivenEligibilityUnchecked_WhenShown_ThenSaysItCouldNotCheck'
        'AndTriesAgain (UC-55 AF-03)', (tester) async {
      var reads = 0;
      var reachable = false;
      final screen = await _pump(
        tester,
        readEligibility: () async {
          reads++;
          if (!reachable) throw const LocalCopyEligibilityUnknown();
          return true;
        },
      );

      expect(tester.widget<Text>(_key('notOffered')).data, notOfferedUnchecked);
      expect(_key('mode'), findsNothing);

      reachable = true;
      await tester.tap(_key('recheck'));
      await tester.pump();
      await tester.pump();

      expect(reads, 2);
      expect(_key('notOffered'), findsNothing);
      expect(_key('mode'), findsOneWidget);
      expect(screen.start.calls, isEmpty);
    });

    testWidgets('GivenNotEligible_WhenShown_ThenNoTryAgain (UC-55 AF-03)', (
      tester,
    ) async {
      await _pump(tester, eligible: false);

      expect(_key('notOffered'), findsOneWidget);
      expect(_key('recheck'), findsNothing);
    });

    group('Not offered, and no copy (UC-55 AF-03)', () {
      for (final (name, session, instance, offer, why) in [
        (
          'LocalMode',
          const SignedIn(
            role: Role.accountOwner,
            mode: AppMode.local,
            subjectReference: 'local',
          ),
          const InstanceConfig(
            address: '',
            mode: AppMode.local,
            coreLibrary: CoreLibraryAvailability.available,
          ),
          const ServerOffer(
            paymentsEnabled: true,
            plans: [],
            localCopies: true,
          ),
          notOfferedInLocalMode,
        ),
        (
          'SessionNotVerified',
          const SignedIn(
            role: Role.accountOwner,
            mode: AppMode.connected,
            subjectReference: 'subject-1',
            server: ServerSession.unverified,
          ),
          _connected,
          const ServerOffer(
            paymentsEnabled: true,
            plans: [],
            localCopies: true,
          ),
          notOfferedUntilVerified,
        ),
        (
          'NoCore',
          _owner,
          const InstanceConfig(
            address: copyAddress,
            mode: AppMode.connected,
            coreLibrary: CoreLibraryAvailability.absent,
          ),
          const ServerOffer(
            paymentsEnabled: true,
            plans: [],
            localCopies: true,
          ),
          notOfferedWithoutCore,
        ),
        (
          'NoLocalCopies',
          _owner,
          _connected,
          const ServerOffer(paymentsEnabled: true, plans: []),
          notOfferedByServer,
        ),
        (
          'NotAdmitted',
          _owner,
          _connected,
          const ServerOffer(
            paymentsEnabled: true,
            plans: [],
            localCopies: true,
          ),
          notOfferedWithoutAdmission,
        ),
      ]) {
        testWidgets('Given${name}_WhenShown_ThenSaysWhyAndOffersNoChoice', (
          tester,
        ) async {
          await _pump(
            tester,
            session: session,
            instance: instance,
            offer: offer,
            eligible: false,
          );

          expect(tester.widget<Text>(_key('notOffered')).data, why);
          expect(_key('mode'), findsNothing);
          expect(find.text('Keep a copy on this device'), findsNothing);
        });
      }
    });
  });

  group('Settings → This device: a copy whose key is lost (C2, A69)', () {
    testWidgets('GivenKeyLost_WhenShown_ThenTruthfulTextAndDiscardAfter'
        'Warning', (tester) async {
      final lost = _LostCopy();
      await _pump(
        tester,
        holdsCopy: true,
        access: const CopyAccessKeyLost(),
        status: const SyncStatus(SyncPhase.keyLost),
        lost: lost,
      );

      expect(find.text(copyKeyLostText), findsOneWidget);
      await tester.tap(_key('discardLost'));
      await tester.pumpAndSettle();
      expect(find.text(discardLostCopyWarning), findsOneWidget);
      expect(lost.discards, 0, reason: 'warned first');

      await tester.tap(_key('discardLost.cancel'));
      await tester.pumpAndSettle();
      expect(lost.discards, 0);

      await tester.tap(_key('discardLost'));
      await tester.pumpAndSettle();
      await tester.tap(_key('discardLost.confirm'));
      await tester.pumpAndSettle();
      expect(lost.discards, 1);
    });

    testWidgets('GivenDiscardFails_WhenConfirmed_ThenCopyNotDiscardedSaid '
        '(A74)', (tester) async {
      final lost = _LostCopy()..answer = LostCopyDiscard.failed;
      await _pump(
        tester,
        holdsCopy: true,
        access: const CopyAccessKeyLost(),
        status: const SyncStatus(SyncPhase.keyLost),
        lost: lost,
      );
      expect(find.text(copyNotDiscarded), findsNothing);

      await tester.tap(_key('discardLost'));
      await tester.pumpAndSettle();
      await tester.tap(_key('discardLost.confirm'));
      await tester.pumpAndSettle();

      expect(lost.discards, 1);
      expect(find.text(copyNotDiscarded), findsOneWidget);
      expect(_key('discardLost'), findsOneWidget, reason: 'offered again');

      // Tried again and done: the failure is no longer said.
      lost.answer = LostCopyDiscard.discarded;
      await tester.tap(_key('discardLost'));
      await tester.pumpAndSettle();
      await tester.tap(_key('discardLost.confirm'));
      await tester.pumpAndSettle();
      expect(find.text(copyNotDiscarded), findsNothing);
    });

    testWidgets('GivenAnotherTabHoldsTheCopy_WhenTheDiscardIsConfirmed_Then'
        'HeldElsewhereSaid (A61)', (tester) async {
      final lost = _LostCopy()..answer = LostCopyDiscard.elsewhere;
      await _pump(
        tester,
        holdsCopy: true,
        access: const CopyAccessKeyLost(),
        status: const SyncStatus(SyncPhase.keyLost),
        lost: lost,
      );
      expect(find.text(copyHeldElsewhere), findsNothing);

      await tester.tap(_key('discardLost'));
      await tester.pumpAndSettle();
      await tester.tap(_key('discardLost.confirm'));
      await tester.pumpAndSettle();

      expect(lost.discards, 1);
      expect(find.text(copyHeldElsewhere), findsOneWidget);
      expect(find.text(copyNotDiscarded), findsNothing);
    });

    testWidgets('GivenTheKeyBackBeforeTheDiscard_WhenConfirmed_ThenNothing'
        'Said (A74)', (tester) async {
      // The copy opens instead: whatever the access shows a moment later,
      // the discard's own answer decides what is said.
      final lost = _LostCopy()..answer = LostCopyDiscard.opened;
      await _pump(
        tester,
        holdsCopy: true,
        access: const CopyAccessKeyLost(),
        status: const SyncStatus(SyncPhase.keyLost),
        lost: lost,
      );

      await tester.tap(_key('discardLost'));
      await tester.pumpAndSettle();
      await tester.tap(_key('discardLost.confirm'));
      await tester.pumpAndSettle();

      expect(lost.discards, 1);
      expect(find.text(copyNotDiscarded), findsNothing);
    });

    testWidgets('GivenTurnOffKeyLost_WhenShown_ThenDiscardAfterWarning', (
      tester,
    ) async {
      final screen = await _pump(
        tester,
        holdsCopy: true,
        access: const CopyAccessKeyLost(),
        status: const SyncStatus(SyncPhase.keyLost),
        turnOffState: const TurnOffKeyLost(),
      );

      expect(_key('discardLost'), findsOneWidget, reason: 'offered once');
      await tester.tap(_key('discardLost'));
      await tester.pumpAndSettle();
      await tester.tap(_key('discardLost.confirm'));
      await tester.pumpAndSettle();

      expect(screen.turnOff.calls, ['discardLostCopy']);
    });
  });

  group('Settings → This device: back to server only (UC-56, FR-SY-03)', () {
    testWidgets('GivenCopyHeld_WhenServerOnlyChosen_ThenTurnedOffWhileThe'
        'ChoiceWaits (UC-56 main flow)', (tester) async {
      final screen = await _pump(tester, holdsCopy: true, eligible: false);
      screen.turnOff.onTurnOff = (turnOff) =>
          turnOff.become(const TurnOffSending());

      await tester.tap(_key('mode.serverOnly'));
      await tester.pump();

      expect(screen.turnOff.calls, ['turnOff']);
      expect(screen.start.calls, isEmpty);
      expect(_key('turningOff'), findsOneWidget);
      expect(_modes(tester).groupValue, DeviceMode.keepCopy);
      expect(
        tester
            .widget<RadioListTile<DeviceMode>>(_key('mode.serverOnly'))
            .enabled,
        isFalse,
      );
    });

    testWidgets('GivenTurnedOff_WhenShown_ThenSaidAndDismissed (UC-56)', (
      tester,
    ) async {
      final screen = await _pump(tester, turnOffState: const TurnOffDone());

      expect(
        tester.widget<Text>(_key('turnOff.reason')).data,
        "This device's copy was erased. It works on the server only.",
      );
      expect(_modes(tester).groupValue, DeviceMode.serverOnly);

      await tester.tap(_key('turnOff.dismiss'));
      await tester.pump();

      expect(screen.turnOff.calls, ['dismiss']);
      expect(_key('turnOff.reason'), findsNothing);
    });

    testWidgets('GivenOffline_WhenServerOnlyChosen_ThenSendingNeedsA'
        'Connection (UC-56 AF-01)', (tester) async {
      await _pump(
        tester,
        holdsCopy: true,
        eligible: false,
        turnOffState: const TurnOffNeedsConnection(),
      );

      expect(
        tester.widget<Text>(_key('turnOff.reason')).data,
        'Sending your changes needs a connection.',
      );
      expect(_modes(tester).groupValue, DeviceMode.keepCopy);
    });

    testWidgets('GivenSendingStopped_WhenShown_ThenTheReasonAndTheStatus '
        '(UC-56 AF-03)', (tester) async {
      await _pump(
        tester,
        holdsCopy: true,
        eligible: false,
        status: const SyncStatus(SyncPhase.pausedPayment, pending: 1),
        turnOffState: const TurnOffStopped('Paused — payment'),
      );

      expect(
        tester.widget<Text>(_key('turnOff.reason')).data,
        'Paused — payment',
      );
      expect(tester.widget<Text>(_key('status')).data, 'Paused — payment');
    });

    testWidgets('GivenEndFailed_WhenShown_ThenTheReason (UC-56)', (
      tester,
    ) async {
      await _pump(
        tester,
        holdsCopy: true,
        eligible: false,
        turnOffState: const TurnOffFailed('The core could not end the copy.'),
      );

      expect(
        tester.widget<Text>(_key('turnOff.reason')).data,
        'The core could not end the copy.',
      );
    });

    testWidgets('GivenConflictsRemain_WhenShown_ThenSeeConflictsOrKeepThe'
        'Copy (UC-56 AF-02)', (tester) async {
      final screen = await _pump(
        tester,
        holdsCopy: true,
        eligible: false,
        turnOffState: const TurnOffConflicts(2),
      );

      expect(
        find.descendant(
          of: _key('turnOff.conflicts'),
          matching: find.text('2 conflicts'),
        ),
        findsOneWidget,
      );
      expect(find.text(turnOffResolveConflicts), findsOneWidget);
      expect(_key('turnOff.seeConflicts'), findsOneWidget);
      expect(find.text('Keep the copy'), findsOneWidget);

      await tester.tap(_key('turnOff.keepCopy'));
      await tester.pump();

      expect(screen.turnOff.calls, ['dismiss']);
      expect(_key('turnOff.conflicts'), findsNothing);
      expect(_modes(tester).groupValue, DeviceMode.keepCopy);
    });

    testWidgets('GivenKeepCopyChosenAndNoCopy_WhenShown_ThenNextSignInSaid'
        'AndStayServerOnlyClearsIt (UC-56, UC-60 AF-05)', (tester) async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(PreferenceKey.deviceMode, 'keepCopy');
      final screen = await _pump(tester, preferences: preferences);

      expect(_modes(tester).groupValue, DeviceMode.serverOnly);
      expect(
        find.text('This device will take a copy at the next sign-in.'),
        findsOneWidget,
      );

      await tester.tap(_key('stayServerOnly'));
      await tester.pump();
      await tester.pump();

      expect(await screen.deviceMode, DeviceMode.serverOnly);
      expect(await preferences.read(PreferenceKey.deviceMode), isNull);
      expect(_key('stayServerOnly'), findsNothing);
      expect(screen.turnOff.calls, isEmpty, reason: 'no copy to turn off');
    });

    testWidgets('GivenKeepCopyChosenNotOffered_WhenShown_ThenStayServerOnly'
        'StillOffered (UC-60 AF-05)', (tester) async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(PreferenceKey.deviceMode, 'keepCopy');
      final screen = await _pump(
        tester,
        preferences: preferences,
        eligible: false,
      );

      expect(_key('mode'), findsNothing);
      expect(find.text(copyAtNextSignInText), findsOneWidget);

      await tester.tap(_key('stayServerOnly'));
      await tester.pump();
      await tester.pump();

      expect(await screen.deviceMode, DeviceMode.serverOnly);
    });

    testWidgets('GivenTurningOff_WhenCopyLeftBeforeTheChoice_ThenNoNextSign'
        'InLine (UC-56)', (tester) async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(PreferenceKey.deviceMode, 'keepCopy');
      await _pump(
        tester,
        preferences: preferences,
        turnOffState: const TurnOffSending(),
      );

      expect(find.text(copyAtNextSignInText), findsNothing);
      expect(_key('turningOff'), findsOneWidget);
    });

    testWidgets('GivenStartOutcomeShown_WhenServerOnlyChosen_ThenOutcome'
        'DismissedAndTurnedOff (UC-56)', (tester) async {
      final screen = await _pump(
        tester,
        holdsCopy: true,
        eligible: false,
        startState: const StartDone(),
      );
      expect(_key('done'), findsOneWidget);

      await tester.tap(_key('mode.serverOnly'));
      await tester.pump();

      expect(screen.start.calls, ['cancel']);
      expect(screen.turnOff.calls, ['turnOff']);
      expect(_key('done'), findsNothing);
    });

    for (final shown in const [
      StartBlockedByUnownedData(),
      StartKeepsKeptData(),
    ]) {
      testWidgets('Given${shown.runtimeType}AndACopyTakenElsewhere_WhenServer'
          'OnlyChosen_ThenDismissedAndTurnedOff (I1)', (tester) async {
        final screen = await _pump(
          tester,
          holdsCopy: true,
          eligible: false,
          startState: shown,
        );

        await tester.tap(_key('mode.serverOnly'));
        await tester.pump();

        expect(screen.start.calls, ['cancel']);
        expect(screen.turnOff.calls, ['turnOff']);
      });
    }

    testWidgets('GivenServerOnlyChosen_WhenShown_ThenNoNextSignInLine', (
      tester,
    ) async {
      await _pump(tester);

      expect(_key('stayServerOnly'), findsNothing);
    });
  });
}
