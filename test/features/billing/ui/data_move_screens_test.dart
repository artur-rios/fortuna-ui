import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';
import 'package:fortuna_ui/features/billing/ui/data_move_screens.dart';
import 'package:material_ui/material_ui.dart';

import '../support/data_move_rig.dart';

Future<DataMoveRig> _pump(
  WidgetTester tester,
  Widget home, {
  DataMoveRig? rig,
  bool settle = true,
}) async {
  final moving = rig ?? DataMoveRig();
  addTearDown(moving.container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: moving.container,
      child: MaterialApp(home: home),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return moving;
}

const _gate = LocalDataGate(child: Text('screens', key: Key('screens')));

const _gib = 1024 * 1024 * 1024;

Future<void> _credentials(
  WidgetTester tester, {
  required String name,
  required String password,
}) async {
  await tester.enterText(find.byKey(const Key('billing.move.name')), name);
  await tester.enterText(
    find.byKey(const Key('billing.move.password')),
    password,
  );
  await tester.tap(find.byKey(const Key('billing.move.submit')));
  await tester.pumpAndSettle();
}

void main() {
  group('Data move screens', () {
    testWidgets('GivenServerHoldsDataAndLocalAccount_WhenShellShown_Then'
        'QuestionInPlaceOfScreens (FR-BL-15)', (tester) async {
      final rig = await _pump(
        tester,
        const LocalDataGate(child: Text('screens', key: Key('screens'))),
      );

      expect(find.byKey(const Key('screens')), findsNothing);
      expect(find.byKey(const Key('billing.move.saveLocal')), findsOneWidget);
      expect(find.byKey(const Key('billing.move.backToLocal')), findsOneWidget);

      await tester.tap(find.byKey(const Key('billing.move.saveLocal')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'correct horse');

      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
      expect(rig.saver.saved.single.bytes, localBytes);

      await tester.tap(find.byKey(const Key('billing.move.continue')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('screens')), findsOneWidget);
    });

    testWidgets('GivenQuestion_WhenBackToLocalChosen_ThenLocalMode', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const LocalDataGate(child: Text('screens', key: Key('screens'))),
      );

      await tester.tap(find.byKey(const Key('billing.move.backToLocal')));
      await tester.pumpAndSettle();

      expect(rig.mode, AppMode.local);
      expect(rig.session, isA<SignedOut>());
    });

    testWidgets('GivenWrongPassword_WhenMovingUp_ThenCoreMessageAndPrompt'
        'Again (Review Focus 3)', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.moveUp),
      );

      await tester.tap(find.byKey(const Key('billing.move.moveUp')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'wrong');

      expect(find.byKey(const Key('billing.move.error')), findsOneWidget);
      expect(find.text(coreWrongSecret), findsOneWidget);
      expect(find.byKey(const Key('billing.move.password')), findsOneWidget);

      await _credentials(tester, name: 'Ana', password: 'correct horse');

      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
      expect(rig.serverImports.received, hasLength(1));
    });

    testWidgets('GivenImportRunning_WhenMovingUp_ThenProgressShown', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.moveUp),
      );
      final hold = Completer<void>();
      rig.serverImports.hold = hold.future;

      await tester.tap(find.byKey(const Key('billing.move.moveUp')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('billing.move.name')), 'Ana');
      await tester.enterText(
        find.byKey(const Key('billing.move.password')),
        'correct horse',
      );
      await tester.tap(find.byKey(const Key('billing.move.submit')));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('billing.move.progress')), findsOneWidget);

      hold.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
    });

    testWidgets('GivenServerRefusesQuota_WhenMovingUp_ThenBackInLocalMode'
        'WithBytesShown (AF-06, UC-52 AF-05)', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveOutcomeNotice(
          child: DataMoveScreen(kind: DataMoveKind.moveUp),
        ),
      );
      rig.serverImports.result = const Failure(
        message: 'The archive needs more storage than your plan has.',
        kind: FailureKind.tooLarge,
        code: 'attachment-quota',
        details: {'storedBytes': 2 * _gib, 'allowedBytes': _gib},
      );

      await tester.tap(find.byKey(const Key('billing.move.moveUp')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'correct horse');

      expect(rig.mode, AppMode.local, reason: 'without a Go back tap');
      final notice = find.byKey(const Key('billing.move.outcomeNotice'));
      expect(notice, findsOneWidget);
      final text = tester.widget<Text>(notice).data!;
      expect(text, contains('The archive needs more storage'));
      expect(text, contains('holds 2 GB of attachments'));
      expect(text, contains('your plan stores 1 GB'));
      expect(text, contains('back in local mode'));

      await tester.tap(find.byKey(const Key('billing.move.outcomeDismiss')));
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
    });

    testWidgets('GivenNoLocalAccount_WhenTakingDown_ThenRecoveryCodesShown'
        'BeforeLocalMode (UC-53 step 3)', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.takeDown),
      );
      rig.core.accountExists = false;

      await tester.tap(find.byKey(const Key('billing.move.takeDown')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billing.move.createsAccount')), findsOne);
      await _credentials(tester, name: 'Bia', password: 'new secret');

      expect(find.byKey(const Key('localAccount.codes')), findsOneWidget);
      expect(find.textContaining('AAAA-BBBB'), findsOneWidget);
      expect(rig.mode, AppMode.connected);

      await tester.tap(find.byKey(const Key('localAccount.kept')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('localAccount.continue')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
      expect(rig.mode, AppMode.local);
    });

    testWidgets('GivenSaveDialogClosed_WhenTakingDown_ThenNothingChangedAnd'
        'OfferStays (Review Focus 4)', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.takeDown),
      );
      rig.saver.closes = true;

      await tester.tap(find.byKey(const Key('billing.move.takeDown')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'correct horse');

      expect(find.byKey(const Key('billing.move.nothingChanged')), findsOne);
      expect(find.byKey(const Key('billing.move.takeDown')), findsOneWidget);
      expect(rig.mode, AppMode.connected);
      expect(rig.core.imports, isEmpty);
    });

    testWidgets('GivenWebSave_WhenTakingDown_ThenReplacedOnlyAfterConfirmed', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.takeDown),
        rig: DataMoveRig(saveUnconfirmed: true),
      );

      await tester.tap(find.byKey(const Key('billing.move.takeDown')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'correct horse');

      final confirm = find.byKey(const Key('billing.move.savedConfirm'));
      expect(confirm, findsOneWidget);
      expect(
        find.text('I have saved fortuna-this-device-data-2026-12-20.zip'),
        findsOneWidget,
      );
      expect(rig.core.imports, isEmpty);

      await tester.tap(confirm);
      await tester.pumpAndSettle();

      expect(rig.core.imports, hasLength(1));
      expect(rig.mode, AppMode.local);
    });

    testWidgets('GivenWebSave_WhenNotSaved_ThenNothingChanged', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.takeDown),
        rig: DataMoveRig(saveUnconfirmed: true),
      );

      await tester.tap(find.byKey(const Key('billing.move.takeDown')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'correct horse');
      await tester.tap(find.byKey(const Key('billing.move.savedDecline')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('billing.move.nothingChanged')), findsOne);
      expect(rig.core.imports, isEmpty);
      expect(rig.mode, AppMode.connected);
    });

    testWidgets('GivenCodesShown_WhenScreenPopped_ThenSessionClosedAndNothing'
        'Imported', (tester) async {
      final rig = DataMoveRig();
      rig.core.accountExists = false;
      await _pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    const DataMoveScreen(kind: DataMoveKind.takeDown),
              ),
            ),
            child: const Text('open'),
          ),
        ),
        rig: rig,
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('billing.move.takeDown')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Bia', password: 'new secret');
      expect(find.byKey(const Key('localAccount.codes')), findsOneWidget);
      expect(rig.core.openSessions, 1);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();

      expect(rig.core.openSessions, 0);
      expect(rig.core.imports, isEmpty);
      expect(rig.mode, AppMode.connected);
    });

    testWidgets('GivenOutcomeUnknown_WhenReplacingServerFails_ThenKeepArchive'
        'NotAsItWas', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.replaceServer),
      );
      rig.serverImports.result = importOutcomeUnknown(
        'The server could not be reached.',
      );

      await rig.controller.replaceServerWithThisDevice(
        name: 'Ana',
        password: 'correct horse',
      );
      await tester.pumpAndSettle();

      final where = tester
          .widget<Text>(find.byKey(const Key('billing.move.failedWhere')))
          .data!;
      expect(where, contains('Keep the archive'));
      expect(where, isNot(contains('as it was')));
    });

    testWidgets('GivenSwitchFailed_WhenTakenDown_ThenDataOnDeviceKeepArchive', (
      tester,
    ) async {
      final rig = DataMoveRig()
        ..signOutRefusal = const SignOutFailed('The session stayed.');
      await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.takeDown),
        rig: rig,
      );

      await rig.controller.takeDown(name: 'Ana', password: 'correct horse');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('billing.move.outcome')), findsOneWidget);
      expect(
        find.textContaining('now on this device', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('Keep the archive'), findsOneWidget);
      expect(find.textContaining('Nothing was replaced'), findsNothing);
    });
    testWidgets('GivenMoveUpOutcomeUnknown_WhenCheckedAgain_ThenDone', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.moveUp),
      );
      rig.serverImports.result = importOutcomeUnknown('No answer.');
      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');
      await tester.pumpAndSettle();
      rig.serverImports.job = const Success(ImportJobState.completed);

      final where = tester
          .widget<Text>(find.byKey(const Key('billing.move.failedWhere')))
          .data!;
      expect(where, contains('still on this device'));
      expect(where, isNot(contains('archive')));
      expect(find.byKey(const Key('billing.move.retry')), findsNothing);

      await tester.tap(find.byKey(const Key('billing.move.recheck')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
    });
  });

  group('The gate (fails closed)', () {
    testWidgets('GivenPendingImportStored_WhenRestarted_ThenScreensWithNotice'
        'NotMoveUp', (tester) async {
      final rig = DataMoveRig();
      rig.billing.status = const Success(
        SubscriptionStatus(
          admitsServer: true,
          holdsData: false,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
        ),
      );
      await rig.rememberPendingImport(serverSubject, 'job-1');
      await _pump(tester, _gate, rig: rig);

      expect(find.byKey(const Key('screens')), findsOneWidget);
      expect(find.byKey(const Key('billing.move.pendingNotice')), findsOne);
      expect(find.byKey(const Key('billing.move.moveUp')), findsNothing);

      rig.serverImports.job = const Success(ImportJobState.completed);
      await tester.tap(find.byKey(const Key('billing.move.recheck')));
      await tester.pumpAndSettle();

      expect(await rig.settled, {serverSubject});
      expect(rig.serverImports.received, isEmpty, reason: 'no second upload');
    });

    testWidgets('GivenPendingImportAndJobUnreachable_WhenRechecked_Then'
        'ScreensStillReachable', (tester) async {
      final rig = DataMoveRig();
      rig.billing.status = const Failure(
        message: 'Your plan does not include the server.',
        kind: FailureKind.paymentRequired,
      );
      rig.serverImports.job = const Failure(
        message: 'The server could not be reached.',
        kind: FailureKind.unreachable,
      );
      await rig.rememberPendingImport(serverSubject, 'job-1');
      await _pump(tester, _gate, rig: rig);

      await tester.tap(find.byKey(const Key('billing.move.recheck')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('billing.move.recheck')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('screens')), findsOneWidget);
      expect(find.byKey(const Key('billing.move.pendingNotice')), findsOne);
      expect(find.byKey(const Key('billing.move.failed')), findsNothing);
      expect(await rig.pendingImports, {serverSubject: 'job-1'});
    });

    testWidgets('GivenMoveUpOutcomeUnknownThisRun_WhenShellShown_ThenScreens'
        'WithNotice', (tester) async {
      final rig = await _pump(tester, _gate);
      rig.serverImports.result = importOutcomeUnknown(
        'No answer.',
        jobId: 'job-1',
      );

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('screens')), findsOneWidget);
      expect(find.byKey(const Key('billing.move.pendingNotice')), findsOne);
    });

    testWidgets('GivenMoveUpOutcomeUnknown_WhenAnotherAccountSignsIn_Then'
        'NoNoticeForIt', (tester) async {
      final rig = await _pump(tester, _gate);
      rig.serverImports.result = importOutcomeUnknown(
        'No answer.',
        jobId: 'job-1',
      );
      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billing.move.pendingNotice')), findsOne);

      // The user signs out and signs in to another account of the server.
      rig.becomeSession(
        const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.connected,
          subjectReference: 'subject-2',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('billing.move.pendingNotice')), findsNothing);
      expect(find.byKey(const Key('billing.move.failed')), findsNothing);
      expect(find.byKey(const Key('billing.move.recheck')), findsNothing);
    });

    testWidgets('GivenDecisionPending_WhenShellShown_ThenProgressNotScreens', (
      tester,
    ) async {
      final rig = DataMoveRig();
      final read = Gate();
      rig.billing.hold = read.future;
      await _pump(tester, _gate, rig: rig, settle: false);
      await tester.pump();

      expect(find.byKey(const Key('billing.move.deciding')), findsOneWidget);
      expect(find.byKey(const Key('screens')), findsNothing);

      read.open();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billing.move.saveLocal')), findsOneWidget);
    });

    testWidgets('GivenSubscriptionUnreadable_WhenShellShown_ThenTryAgainAnd'
        'BackToLocalNotScreens', (tester) async {
      final rig = DataMoveRig();
      rig.billing.status = const Failure(
        message: 'The server could not be reached.',
        kind: FailureKind.unreachable,
      );
      await _pump(tester, _gate, rig: rig);

      expect(find.byKey(const Key('screens')), findsNothing);
      expect(find.byKey(const Key('billing.move.undecided')), findsOneWidget);
      expect(
        find.textContaining(
          RegExp('subscri|plan|pay|billing', caseSensitive: false),
        ),
        findsNothing,
        reason: 'payments unknown: no billing text',
      );
      expect(find.byKey(const Key('billing.move.backToLocal')), findsOneWidget);

      rig.billing.status = const Success(
        SubscriptionStatus(
          admitsServer: true,
          holdsData: true,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
        ),
      );
      await tester.tap(find.byKey(const Key('billing.move.decideAgain')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('billing.move.saveLocal')), findsOneWidget);
    });

    testWidgets('GivenCoreCannotOpen_WhenShellShown_ThenBackToLocalOffered', (
      tester,
    ) async {
      final rig = DataMoveRig();
      rig.core.openRefusal = const Failure(
        message: 'Another copy of Fortuna has this database open.',
        kind: FailureKind.conflict,
      );
      await _pump(tester, _gate, rig: rig);

      expect(find.byKey(const Key('screens')), findsNothing);
      await tester.tap(find.byKey(const Key('billing.move.backToLocal')));
      await tester.pumpAndSettle();
      expect(rig.mode, AppMode.local);
    });

    testWidgets('GivenPaymentsOff_WhenShellShown_ThenScreens', (tester) async {
      final rig = DataMoveRig();
      rig.billing.status = const Failure(
        message: 'Not found.',
        kind: FailureKind.notFound,
      );
      await _pump(tester, _gate, rig: rig);

      expect(find.byKey(const Key('screens')), findsOneWidget);
    });

    testWidgets('GivenAdmittedEmptyServer_WhenShellShown_ThenMoveUpOffered '
        '(after a restart)', (tester) async {
      final rig = DataMoveRig();
      rig.billing.status = const Success(
        SubscriptionStatus(
          admitsServer: true,
          holdsData: false,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
        ),
      );
      await _pump(tester, _gate, rig: rig);

      expect(find.byKey(const Key('billing.move.moveUp')), findsOneWidget);

      await tester.tap(find.byKey(const Key('billing.move.startEmpty')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('screens')), findsOneWidget);
    });
  });

  group('formatBytes', () {
    test('GivenWholeAndFractionalSizes_WhenFormatted_ThenMbOrGbForLocale', () {
      expect(formatBytes(2 * _gib, 'en_US'), '2 GB');
      expect(formatBytes(_gib + _gib ~/ 2, 'en_US'), '1.5 GB');
      expect(formatBytes(_gib + _gib ~/ 2, 'pt_BR'), '1,5 GB');
      expect(formatBytes(500 * 1024 * 1024, 'en_US'), '500 MB');
    });
  });
}
