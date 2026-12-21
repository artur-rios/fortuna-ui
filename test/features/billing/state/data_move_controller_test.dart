import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/data/local_core_session.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';
import 'package:fortuna_ui/features/privacy/data/personal_export_repository.dart';

import '../support/data_move_rig.dart';

const _quotaMessage =
    'The archive holds 2 GB of attachments; your plan stores 1 GB.';

const _status = SubscriptionStatus(
  admitsServer: true,
  holdsData: false,
  cancelsAtPeriodEnd: false,
  connections: 0,
  attachmentBytes: 0,
);

DataMoveRig _rig({SessionState session = serverSession}) {
  final rig = DataMoveRig(session: session);
  addTearDown(rig.container.dispose);
  return rig;
}

/// On the web: a save says nothing of whether the file was kept.
DataMoveRig _webRig() {
  final rig = DataMoveRig(saveUnconfirmed: true);
  addTearDown(rig.container.dispose);
  return rig;
}

void main() {
  group('Moving data up (FR-BL-14, UC-50 step 5)', () {
    test('GivenEmptyServerAndLocalAccount_WhenMoveUp_ThenExportedAndImported'
        'Empty', () async {
      final rig = _rig();

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveDone>());
      expect(rig.events, [
        'core.open',
        'core.unlock',
        'core.export',
        'core.close',
        'server.import:empty',
      ]);
      final (bytes, mode) = rig.serverImports.received.single;
      expect(bytes, localBytes, reason: "the device's archive goes up");
      expect(mode, ArchiveImportMode.empty);
      expect(await rig.settled, {serverSubject});
      expect(rig.core.imports, isEmpty, reason: 'the core is only read');
      expect(rig.core.openSessions, 0);
    });

    test('GivenWrongPassword_WhenMoveUp_ThenCoreMessageAndRetryPossible '
        '(Review Focus 3)', () async {
      final rig = _rig();

      await rig.controller.moveUp(name: 'Ana', password: 'wrong');

      final prompt = rig.state;
      expect(prompt, isA<DataMoveNeedsCredentials>());
      prompt as DataMoveNeedsCredentials;
      expect(prompt.error, coreWrongSecret, reason: 'as the core says it');
      expect(prompt.kind, DataMoveKind.moveUp);
      expect(rig.events, ['core.open', 'core.unlock', 'core.close']);
      expect(rig.serverImports.received, isEmpty);
      expect(await rig.settled, isEmpty);
      expect(rig.core.data, localBytes);
      expect(rig.mode, AppMode.connected, reason: 'a retry, not a return');
      expect(rig.session, serverSession);

      await rig.controller.submit(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveDone>());
      expect(rig.serverImports.received.single.$1, localBytes);
    });

    test('GivenServerRefusesQuota_WhenMoveUp_ThenStillLocalWithData '
        '(Review Focus 3, AF-06)', () async {
      final rig = _rig();
      rig.serverImports.result = const Failure(
        message: _quotaMessage,
        kind: FailureKind.tooLarge,
        code: 'attachment-quota',
        details: {'storedBytes': 2, 'allowedBytes': 1},
      );

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      final back = rig.state;
      expect(back, isA<DataMoveReturnedToLocal>(), reason: 'no Go back tap');
      back as DataMoveReturnedToLocal;
      expect(back.reason, _quotaMessage);
      expect(back.storedBytes, 2);
      expect(back.allowedBytes, 1);
      expect(rig.mode, AppMode.local);
      expect(rig.session, isA<SignedOut>(), reason: 'local sign-in follows');
      expect(await rig.tokens.read(), isNull, reason: 'no server token');
      expect(rig.core.imports, isEmpty, reason: 'nothing written locally');
      expect(rig.core.data, localBytes);
      expect(rig.core.openSessions, 0);
      expect(await rig.settled, isEmpty, reason: 'not switched');
      expect(rig.events.skipWhile((event) => event != 'server.import:empty'), [
        'server.import:empty',
        'signedOut',
        'mode:local',
      ], reason: 'the core is closed, then the server left, then local mode');
    });

    test('GivenCoreExportFails_WhenMoveUp_ThenBackInLocalMode', () async {
      final rig = _rig();
      rig.core.openRefusal = const Failure(
        message: 'The Fortuna core could not be started (500).',
        kind: FailureKind.serverError,
      );

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveReturnedToLocal>());
      expect(rig.mode, AppMode.local);
      expect(rig.serverImports.received, isEmpty);
    });

    test(
      'GivenCopyHeld_WhenLocalDataDecisionRead_ThenNoneAndCoreNotOpened',
      () async {
        final rig = _rig();
        await rig.container
            .read(instanceConfigProvider.notifier)
            .useLocalCopy(
              const LocalCopyMarker(address: instanceAddress, subject: 's1'),
            );
        final eventsBefore = rig.events.length;

        final decision = await rig.container.read(
          localDataDecisionProvider.future,
        );

        expect(decision.kind, LocalDataDecisionKind.none);
        expect(rig.events.skip(eventsBefore), isNot(contains('core.open')));
        expect(rig.core.openSessions, 0);
      },
    );

    test('GivenServerAccountNotEmpty_WhenMoveUp_ThenJoinQuestionAsked '
        '(no futile retry)', () async {
      final rig = _rig();
      rig.serverImports.result = const Failure(
        message: 'The account already holds data.',
        kind: FailureKind.conflict,
        code: 'account-not-empty',
      );
      final readsBefore = rig.billing.reads;

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(rig.state.kind, DataMoveKind.join);
      expect(rig.mode, AppMode.connected, reason: 'stays on the server');
      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.join,
      );
      expect(rig.billing.reads, greaterThan(readsBefore), reason: 're-read');
    });

    test(
      'GivenStartEmptyChosen_WhenDeclined_ThenSettledAndCoreUntouched (AF-05)',
      () async {
        final rig = _rig();

        await rig.controller.startEmpty();

        expect(await rig.settled, {serverSubject});
        expect(rig.core.opens, 0);
        expect(rig.serverImports.received, isEmpty);
        expect(rig.state, isA<DataMoveIdle>());
      },
    );

    test('GivenLocalMode_WhenMoveUp_ThenRefusedAndNothingRead', () async {
      final rig = _rig(
        session: const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.local,
          subjectReference: localSubjectReference,
        ),
      );

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveFailed>());
      expect(rig.core.opens, 0);
      expect(rig.serverImports.received, isEmpty);
    });
  });

  group('After subscribing (UC-50 step 5, AF-03)', () {
    test('GivenNoServerDataAndLocalAccount_WhenConfirmed_ThenMoveUpOffered'
        'FromStoredState', () async {
      final rig = _rig();
      rig.billing.status = const Success(_status);

      await rig.controller.offerAfterSubscribing(_status);

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.moveUp,
      );
      expect(rig.core.openSessions, 0);
    });

    test('GivenServerDataAndLocalAccount_WhenConfirmed_ThenThisDeviceOffered '
        '(AF-03)', () async {
      final rig = _rig();

      await rig.controller.offerAfterSubscribing(
        const SubscriptionStatus(
          admitsServer: true,
          holdsData: true,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
        ),
      );

      expect(rig.state.kind, DataMoveKind.replaceServer);
      expect(rig.core.openSessions, 0);
    });

    test('GivenNoLocalAccount_WhenConfirmed_ThenNothingOffered', () async {
      final rig = _rig();
      rig.core.accountExists = false;
      rig.billing.status = const Success(_status);

      await rig.controller.offerAfterSubscribing(_status);

      expect(rig.state, isA<DataMoveIdle>());
      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
      );
    });

    test('GivenOffered_WhenSessionChanges_ThenOfferWithdrawn', () async {
      final rig = _rig();
      await rig.controller.offerAfterSubscribing(
        const SubscriptionStatus(
          admitsServer: true,
          holdsData: true,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
        ),
      );

      await rig.container.read(sessionProvider.notifier).signOut();

      expect(rig.state, isA<DataMoveIdle>());
    });
  });

  group('The move-up offer, from what is stored (FR-BL-14)', () {
    test('GivenRestart_WhenServerAdmitsAndHoldsNothing_ThenMoveUpOffered '
        'Again', () async {
      // A new container: nothing of the subscribe flow survives.
      final rig = _rig();
      rig.billing.status = const Success(_status);

      final decision = await rig.container.read(
        localDataDecisionProvider.future,
      );

      expect(decision.kind, LocalDataDecisionKind.moveUp);
      expect(rig.core.openSessions, 0);
    });

    test('GivenSettled_WhenRestarted_ThenNoOffer', () async {
      final rig = _rig();
      rig.billing.status = const Success(_status);
      await rig.settle(serverSubject);

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
      );
    });

    test('GivenServerNotAdmitted_WhenSignedIn_ThenNoOffer', () async {
      final rig = _rig();
      rig.billing.status = const Success(
        SubscriptionStatus(
          admitsServer: false,
          holdsData: false,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
        ),
      );

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
      );
      expect(rig.core.opens, 0);
    });

    test('GivenPaymentsOff_WhenSignedIn_ThenNothingAsked', () async {
      final rig = _rig();
      rig.billing.status = const Failure(
        message: 'Not found.',
        kind: FailureKind.notFound,
      );

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
      );
    });

    test('GivenSubscriptionUnreadable_WhenSignedIn_ThenUndecided '
        '(fails closed)', () async {
      final rig = _rig();
      rig.billing.status = const Failure(
        message: 'The server could not be reached.',
        kind: FailureKind.unreachable,
      );

      final decision = await rig.container.read(
        localDataDecisionProvider.future,
      );

      expect(decision.kind, LocalDataDecisionKind.unknown);
      expect(
        decision.reason,
        isNull,
        reason: "payments unknown: the server's words are not shown",
      );
    });

    test('GivenServerUnreachableAndNoLocalAccount_WhenSignedIn_ThenNothing'
        'Asked (N2)', () async {
      final rig = _rig();
      rig.core.accountExists = false;
      rig.billing.status = const Failure(
        message: 'The server could not be reached.',
        kind: FailureKind.unreachable,
      );

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
      );
    });

    test('GivenCoreCannotOpen_WhenSignedIn_ThenUndecided', () async {
      final rig = _rig();
      rig.core.openRefusal = const Failure(
        message: 'Another copy of Fortuna has this database open.',
        kind: FailureKind.conflict,
        code: openElsewhereCode,
      );

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.unknown,
      );
    });
  });

  group('Joining a server that holds data (FR-BL-15, UC-50 AF-02)', () {
    test('GivenServerHoldsDataAndLocalAccount_WhenSignedIn_ThenSaveRequired'
        'BeforeUse', () async {
      final rig = _rig();

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.join,
      );

      await rig.controller.saveLocalBeforeJoining(
        name: 'Ana',
        password: 'correct horse',
      );

      expect(rig.state, isA<DataMoveDone>());
      expect(rig.saver.saved.single.bytes, localBytes);
      expect(await rig.settled, {serverSubject});
      expect(rig.core.imports, isEmpty);
      expect(rig.serverImports.received, isEmpty);
      expect(rig.core.openSessions, 0);
      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
        reason: 'asked once',
      );
    });

    test('GivenSaveClosed_WhenJoining_ThenStillAsked', () async {
      final rig = _rig();
      rig.saver.closes = true;

      await rig.controller.saveLocalBeforeJoining(
        name: 'Ana',
        password: 'correct horse',
      );

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(await rig.settled, isEmpty);
      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.join,
      );
    });

    test('GivenSettledForThisSubject_WhenSignedInAgain_ThenNotAsked', () async {
      final rig = _rig();
      await rig.settle(serverSubject);

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
      );
      expect(rig.core.opens, 0, reason: 'the core is not even opened');
    });

    test('GivenSettledForAnotherSubject_WhenSignedIn_ThenAsked', () async {
      final rig = _rig();
      await rig.settle('someone-else');

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.join,
      );
    });

    test('GivenServerHoldsNoData_WhenSignedIn_ThenNotAskedToJoin', () async {
      final rig = _rig();
      rig.billing.status = const Success(_status);

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        isNot(LocalDataDecisionKind.join),
      );
    });

    test('GivenNoLocalAccount_WhenSignedIn_ThenNotAsked', () async {
      final rig = _rig();
      rig.core.accountExists = false;

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
      );
      expect(rig.core.openSessions, 0);
    });

    test(
      'GivenQuestion_WhenBackToLocalChosen_ThenLocalModeAndSignedOut',
      () async {
        final rig = _rig();

        expect(await rig.controller.goBackToLocalMode(), isTrue);

        expect(rig.mode, AppMode.local);
        expect(rig.session, isA<SignedOut>());
        expect(
          rig.events.indexOf('signedOut'),
          lessThan(rig.events.indexOf('mode:local')),
          reason: 'the server token never reaches the core',
        );
      },
    );
  });

  group('Taking the data down (FR-BL-16, UC-53)', () {
    test('GivenNoLocalAccount_WhenTakeDown_ThenAccountCreatedImportedEmptyAnd'
        'LocalMode', () async {
      final rig = _rig();
      rig.core.accountExists = false;

      await rig.controller.prepare(DataMoveKind.takeDown);
      final prompt = rig.state as DataMoveNeedsCredentials;
      expect(prompt.createsAccount, isTrue);

      final moving = rig.controller.submit(name: 'Bia', password: 'new secret');
      await rig.until((state) => state is DataMoveCodesShown);

      final codes = rig.state as DataMoveCodesShown;
      expect(codes.account.recoveryCodes, isNotEmpty, reason: 'UC-06 step 5');
      expect(rig.core.imports, isEmpty, reason: 'codes before anything');
      expect(rig.mode, AppMode.connected);

      rig.controller.confirmCodesKept();
      await moving;

      // Signed in locally: nothing of the move is left to show (M4).
      expect(rig.state, isA<DataMoveIdle>());
      expect(rig.core.imports, [ArchiveImportMode.empty]);
      expect(rig.core.data, serverBytes);
      expect(rig.mode, AppMode.local);
      expect(rig.session, isA<SignedIn>());
      expect((rig.session as SignedIn).mode, AppMode.local);
      expect(await rig.tokens.read(), 'core-token');
      final tail = rig.events.sublist(rig.events.indexOf('core.import:empty'));
      expect(tail, [
        'core.import:empty',
        'core.close',
        'signedOut',
        'mode:local',
        'session:Authenticating',
        'localSignIn',
        'signedIn:local',
      ], reason: "the session's core stops before local mode's starts");
      expect(
        rig.events.indexOf('server.download'),
        lessThan(rig.events.indexOf('core.create')),
      );
    });

    test('GivenLocalData_WhenTakeDown_ThenSavedThenReplaced (AF-01)', () async {
      final rig = _rig();

      await rig.controller.prepare(DataMoveKind.takeDown);
      expect((rig.state as DataMoveNeedsCredentials).createsAccount, isFalse);
      await rig.controller.submit(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveIdle>());
      expect(rig.saver.saved.single.bytes, localBytes);
      expect(rig.core.imports, [ArchiveImportMode.replace]);
      expect(rig.core.data, serverBytes);
      final steps = rig.events.where((event) => !event.startsWith('session'));
      expect(steps.skipWhile((event) => event != 'server.download'), [
        'server.download',
        'core.open',
        'core.exists',
        'core.unlock',
        'core.export',
        'save:1',
        'core.import:replace',
        'core.close',
        'signedOut',
        'mode:local',
        'localSignIn',
        'signedIn:local',
      ]);
      expect(rig.mode, AppMode.local);
    });

    test('GivenSaveDialogClosed_WhenTakeDown_ThenNothingChanges '
        '(Review Focus 4, AF-02)', () async {
      final rig = _rig();
      rig.saver.closes = true;

      await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(rig.core.imports, isEmpty);
      expect(rig.core.data, localBytes);
      expect(rig.core.openSessions, 0);
      expect(rig.mode, AppMode.connected);
      expect(rig.session, serverSession);

      // The offer stays.
      await rig.controller.prepare(DataMoveKind.takeDown);
      expect(rig.state, isA<DataMoveNeedsCredentials>());
    });

    test('GivenImportFails_WhenTakeDown_ThenStaysOnServer (AF-03)', () async {
      final rig = _rig();
      rig.core.importResult = const Failure(
        message: 'The archive is not a personal-data archive.',
        kind: FailureKind.invalidInput,
        code: importFailedCode,
      );

      await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

      final failed = rig.state as DataMoveFailed;
      expect(failed.reason, 'The archive is not a personal-data archive.');
      expect(rig.core.data, localBytes, reason: 'the core holds what it held');
      expect(rig.core.openSessions, 0);
      expect(rig.mode, AppMode.connected);
      expect(rig.session, serverSession);
      expect(rig.saver.saved.single.bytes, localBytes);
    });

    test('GivenArchiveOverCoreLimit_WhenTakeDown_ThenCoreMessageAndStaysOn'
        'Server', () async {
      final rig = _rig();
      const tooLarge =
          'The archive exceeds the configured size limit of 134217728 bytes.';
      rig.core.importResult = const Failure(
        message: tooLarge,
        kind: FailureKind.tooLarge,
      );

      await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

      expect((rig.state as DataMoveFailed).reason, tooLarge);
      expect(rig.mode, AppMode.connected);
      expect(rig.session, serverSession);
      expect(rig.core.data, localBytes);
    });

    test(
      'GivenWrongPassword_WhenTakeDown_ThenCoreMessageAndNothingSaved',
      () async {
        final rig = _rig();

        await rig.controller.takeDown(name: 'Ana', password: 'wrong');

        final prompt = rig.state as DataMoveNeedsCredentials;
        expect(prompt.error, coreWrongSecret);
        expect(rig.saver.saved, isEmpty);
        expect(rig.core.imports, isEmpty);
        expect(rig.core.openSessions, 0);
      },
    );

    test(
      'GivenCoreOpenElsewhere_WhenTakeDown_ThenReasonAndStaysOnServer',
      () async {
        final rig = _rig();
        rig.core.openRefusal = const Failure(
          message: 'Another copy of Fortuna has this database open.',
          kind: FailureKind.conflict,
          code: openElsewhereCode,
        );

        await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

        expect(
          (rig.state as DataMoveFailed).reason,
          'Another copy of Fortuna has this database open.',
        );
        expect(rig.mode, AppMode.connected);
      },
    );
  });

  group('Subscribing again with this device (FR-BL-17, UC-50 AF-03)', () {
    test('GivenResubscribeWithThisDevice_WhenChosen_ThenServerArchiveSaved'
        'First', () async {
      final rig = _rig();

      await rig.controller.replaceServerWithThisDevice(
        name: 'Ana',
        password: 'correct horse',
      );

      expect(rig.state, isA<DataMoveDone>());
      expect(rig.saver.saved.single.bytes, serverBytes);
      final (bytes, mode) = rig.serverImports.received.single;
      expect(bytes, localBytes);
      expect(mode, ArchiveImportMode.replace);
      expect(
        rig.events.indexOf('save:2'),
        lessThan(rig.events.indexOf('server.import:replace')),
      );
      expect(rig.events.take(2), ['server.export', 'server.download']);
      expect(await rig.settled, {serverSubject});
      expect(rig.core.imports, isEmpty);
    });

    test('GivenServerSaveClosed_WhenReplacing_ThenNothingUploaded', () async {
      final rig = _rig();
      rig.saver.closes = true;

      await rig.controller.replaceServerWithThisDevice(
        name: 'Ana',
        password: 'correct horse',
      );

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(rig.serverImports.received, isEmpty);
      expect(rig.core.opens, 0);
    });

    test('GivenWrongPasswordAfterSave_WhenRetried_ThenServerArchiveNotAsked'
        'Again', () async {
      final rig = _rig();

      await rig.controller.replaceServerWithThisDevice(
        name: 'Ana',
        password: 'wrong',
      );
      expect((rig.state as DataMoveNeedsCredentials).error, coreWrongSecret);
      expect(rig.serverImports.received, isEmpty);

      await rig.controller.submit(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveDone>());
      expect(rig.saver.saved, hasLength(1), reason: 'saved once');
      expect(rig.serverImports.received.single.$2, ArchiveImportMode.replace);
    });
  });

  group('A save on the web, confirmed by the user (Review Focus 4)', () {
    test(
      'GivenWebSave_WhenTakeDown_ThenNothingReplacedUntilConfirmed',
      () async {
        final rig = _webRig();

        final moving = rig.controller.takeDown(
          name: 'Ana',
          password: 'correct horse',
        );
        await rig.until((state) => state is DataMoveConfirmSave);

        final asked = rig.state as DataMoveConfirmSave;
        expect(asked.fileName, 'fortuna-this-device-data-2026-12-20.zip');
        expect(rig.saver.saved.single.bytes, localBytes);
        expect(rig.core.imports, isEmpty, reason: 'the download said nothing');
        expect(rig.mode, AppMode.connected);

        rig.controller.confirmSaved();
        await moving;

        expect(rig.state, isA<DataMoveIdle>(), reason: 'signed in locally');
        expect(rig.core.imports, [ArchiveImportMode.replace]);
        expect(rig.mode, AppMode.local);
      },
    );

    test('GivenWebSave_WhenDeclined_ThenNothingChanges', () async {
      final rig = _webRig();

      final moving = rig.controller.takeDown(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.until((state) => state is DataMoveConfirmSave);
      rig.controller.declineSaved();
      await moving;

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(rig.core.imports, isEmpty);
      expect(rig.core.data, localBytes);
      expect(rig.core.openSessions, 0);
      expect(rig.mode, AppMode.connected);
      expect(rig.session, serverSession);
    });

    test('GivenWebSaveOfServerArchive_WhenLeft_ThenNothingUploaded', () async {
      final rig = _webRig();

      final moving = rig.controller.replaceServerWithThisDevice(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.until((state) => state is DataMoveConfirmSave);
      expect(
        (rig.state as DataMoveConfirmSave).fileName,
        'fortuna-server-data-2026-12-20.zip',
      );
      rig.controller.leaveIfWaiting();
      await moving;

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(rig.serverImports.received, isEmpty);
      expect(rig.core.opens, 0);
      expect(await rig.settled, isEmpty);
    });

    test('GivenWebSave_WhenJoiningAndDismissed_ThenStillAsked', () async {
      final rig = _webRig();

      final moving = rig.controller.saveLocalBeforeJoining(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.until((state) => state is DataMoveConfirmSave);
      expect(await rig.settled, isEmpty);
      rig.controller.dismiss();
      await moving;

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(await rig.settled, isEmpty);
    });

    test('GivenWebSave_WhenJoiningConfirmed_ThenSettled', () async {
      final rig = _webRig();

      final moving = rig.controller.saveLocalBeforeJoining(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.until((state) => state is DataMoveConfirmSave);
      rig.controller.confirmSaved();
      await moving;

      expect(rig.state, isA<DataMoveDone>());
      expect(await rig.settled, {serverSubject});
    });
  });

  group('The account checked again before replacing anything', () {
    const otherSession = SignedIn(
      role: Role.accountOwner,
      mode: AppMode.connected,
      subjectReference: 'subject-2',
    );

    test(
      'GivenSignOutAndSignInDuringSave_WhenTakeDown_ThenNothingReplaced',
      () async {
        final rig = _rig();
        final dialog = Gate();
        rig.saver.hold = dialog.future;

        final moving = rig.controller.takeDown(
          name: 'Ana',
          password: 'correct horse',
        );
        await rig.until((_) => rig.events.contains('save:1'));
        rig
          ..becomeSession(const SignedOut())
          ..becomeSession(otherSession);
        dialog.open();
        await moving;

        expect(rig.state, isA<DataMoveNothingChanged>());
        expect(rig.core.imports, isEmpty);
        expect(rig.core.data, localBytes);
        expect(rig.core.openSessions, 0);
        expect(rig.mode, AppMode.connected);
      },
    );

    test('GivenAnotherAccountDuringSave_WhenReplacingServer_ThenNothing'
        'Uploaded', () async {
      final rig = _rig();
      final dialog = Gate();
      rig.saver.hold = dialog.future;

      final moving = rig.controller.replaceServerWithThisDevice(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.until((_) => rig.events.contains('save:2'));
      rig
        ..becomeSession(const SignedOut())
        ..becomeSession(otherSession);
      dialog.open();
      await moving;

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(rig.serverImports.received, isEmpty);
      expect(await rig.settled, isEmpty);
    });

    test('GivenAnotherAccountDuringSave_WhenJoining_ThenNotSettled', () async {
      final rig = _rig();
      final dialog = Gate();
      rig.saver.hold = dialog.future;

      final moving = rig.controller.saveLocalBeforeJoining(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.until((_) => rig.events.contains('save:1'));
      rig.becomeSession(otherSession);
      dialog.open();
      await moving;

      expect(rig.state, isA<DataMoveNothingChanged>());
      expect(await rig.settled, isEmpty);
    });

    test(
      'GivenAnotherAccountDuringUpload_WhenMoveUp_ThenNotSettledForEither',
      () async {
        final rig = _rig();
        final upload = Gate();
        rig.serverImports.hold = upload.future;

        final moving = rig.controller.moveUp(
          name: 'Ana',
          password: 'correct horse',
        );
        await rig.until((_) => rig.events.contains('server.import:empty'));
        rig.becomeSession(otherSession);
        upload.open();
        await moving;

        expect(await rig.settled, isEmpty);
        expect(rig.state, isA<DataMoveDone>());
        expect((rig.state as DataMoveDone).message, isNotNull);
      },
    );

    test(
      'GivenSignOutDuringUpload_WhenMoveUp_ThenDoneSaysSoNotAnotherAccount',
      () async {
        final rig = _rig();
        final upload = Gate();
        rig.serverImports.hold = upload.future;

        final moving = rig.controller.moveUp(
          name: 'Ana',
          password: 'correct horse',
        );
        await rig.until((_) => rig.events.contains('server.import:empty'));
        rig.becomeSession(const SignedOut());
        upload.open();
        await moving;

        final message = (rig.state as DataMoveDone).message!;
        expect(message, contains('signed out'));
        expect(message, contains('server'));
        expect(await rig.settled, isEmpty);
      },
    );
  });

  group('A move up whose end is unknown (N1)', () {
    const holds = SubscriptionStatus(
      admitsServer: true,
      holdsData: true,
      cancelsAtPeriodEnd: false,
      connections: 0,
      attachmentBytes: 0,
    );

    Future<DataMoveRig> unknown() async {
      final rig = _rig();
      rig.serverImports.result = importOutcomeUnknown(
        'The server could not be reached.',
        jobId: 'job-1',
      );
      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');
      return rig;
    }

    test('GivenAcceptedJobThenReadFails_WhenMoveUp_ThenUnknownAndStaysOn'
        'Server', () async {
      final rig = await unknown();

      final failed = rig.state;
      expect(failed, isA<DataMoveFailed>());
      failed as DataMoveFailed;
      expect(failed.kind, DataMoveKind.moveUp);
      expect(failed.outcomeUnknown, isTrue);
      expect(failed.reason, isNot(contains('not moved')));
      expect(rig.mode, AppMode.connected, reason: 'not sent back to local');
      expect(rig.session, serverSession);
      expect(await rig.settled, isEmpty);
      expect(await rig.pendingImports, {serverSubject: 'job-1'});
    });

    test('GivenJobRunning_WhenRechecked_ThenStillImportingOnServer', () async {
      final rig = await unknown();
      rig.serverImports.job = const Success(ImportJobState.running);
      rig.billing.status = const Success(_status);

      await rig.controller.recheckMoveUp();

      final failed = rig.state as DataMoveFailed;
      expect(failed.outcomeUnknown, isTrue);
      expect(failed.reason, contains('still importing'));
      expect(rig.mode, AppMode.connected, reason: 'holdsData proves nothing');
      expect(rig.serverImports.jobsRead, ['job-1']);
      expect(await rig.pendingImports, {serverSubject: 'job-1'});
    });

    test('GivenJobCompleted_WhenRechecked_ThenSettledAndDone', () async {
      final rig = await unknown();
      rig.serverImports.job = const Success(ImportJobState.completed);

      await rig.controller.recheckMoveUp();

      expect(rig.state, isA<DataMoveDone>());
      expect(await rig.settled, {serverSubject});
      expect(await rig.pendingImports, isEmpty);
      expect(rig.mode, AppMode.connected);
    });

    test('GivenJobFailed_WhenRechecked_ThenBackInLocalMode', () async {
      final rig = await unknown();
      rig.serverImports.job = const Success(ImportJobState.failed);
      rig.billing.status = const Success(holds);

      await rig.controller.recheckMoveUp();

      expect(rig.state, isA<DataMoveReturnedToLocal>());
      expect(rig.mode, AppMode.local);
      expect(await rig.pendingImports, isEmpty);
      expect(await rig.settled, isEmpty);
    });

    test('GivenJobGoneAndServerHoldsData_WhenRechecked_ThenSettled', () async {
      final rig = await unknown();
      rig.serverImports.job = const Success(ImportJobState.gone);
      rig.billing.status = const Success(holds);

      await rig.controller.recheckMoveUp();

      expect(rig.state, isA<DataMoveDone>());
      expect(await rig.settled, {serverSubject});
      expect(await rig.pendingImports, isEmpty);
    });

    test(
      'GivenJobGoneAndServerEmpty_WhenRechecked_ThenBackInLocalMode',
      () async {
        final rig = await unknown();
        rig.serverImports.job = const Success(ImportJobState.gone);
        rig.billing.status = const Success(_status);

        await rig.controller.recheckMoveUp();

        expect(rig.state, isA<DataMoveReturnedToLocal>());
        expect(rig.mode, AppMode.local);
        expect(await rig.pendingImports, isEmpty);
      },
    );

    test('GivenJobUnknowable_WhenRecheckedAndServerHoldsData_ThenSettled '
        '(402 after the subscription ended)', () async {
      final rig = await unknown();
      rig.serverImports.job = const Success(ImportJobState.unknowable);
      rig.billing.status = const Success(holds);

      await rig.controller.recheckMoveUp();

      expect(rig.state, isA<DataMoveDone>());
      expect(await rig.settled, {serverSubject});
      expect(await rig.pendingImports, isEmpty);
    });

    test('GivenJobUnknowable_WhenRecheckedAndServerEmpty_ThenStillUnknown'
        'AndKept', () async {
      final rig = await unknown();
      rig.serverImports.job = const Success(ImportJobState.unknowable);
      rig.billing.status = const Success(_status);

      await rig.controller.recheckMoveUp();

      expect((rig.state as DataMoveFailed).outcomeUnknown, isTrue);
      expect(rig.mode, AppMode.connected, reason: 'empty proves nothing');
      expect(await rig.pendingImports, {serverSubject: 'job-1'});
      expect(await rig.settled, isEmpty);
    });

    test(
      'GivenJobUnknowable_WhenSubscriptionUnreadable_ThenStillUnknown',
      () async {
        final rig = await unknown();
        rig.serverImports.job = const Success(ImportJobState.unknowable);
        rig.billing.status = const Failure(
          message: 'The server could not be reached.',
          kind: FailureKind.unreachable,
        );

        await rig.controller.recheckMoveUp();

        expect((rig.state as DataMoveFailed).outcomeUnknown, isTrue);
        expect(await rig.pendingImports, {serverSubject: 'job-1'});
      },
    );

    test('GivenJobUnreadable_WhenRechecked_ThenStillUnknownAndKept', () async {
      final rig = await unknown();
      rig.serverImports.job = const Failure(
        message: 'The server could not be reached.',
        kind: FailureKind.unreachable,
      );

      await rig.controller.recheckMoveUp();

      expect((rig.state as DataMoveFailed).outcomeUnknown, isTrue);
      expect(rig.mode, AppMode.connected);
      expect(await rig.pendingImports, {serverSubject: 'job-1'});
    });

    test(
      'GivenPendingJobStored_WhenRestarted_ThenRecheckNotMoveUpOffered',
      () async {
        final rig = _rig();
        rig.billing.status = const Success(_status);
        await rig.rememberPendingImport(serverSubject, 'job-1');

        final decision = await rig.container.read(
          localDataDecisionProvider.future,
        );

        expect(decision.kind, LocalDataDecisionKind.pendingImport);
      },
    );

    test('GivenPendingJobStored_WhenMoveUpTried_ThenNoSecondUpload', () async {
      final rig = _rig();
      await rig.rememberPendingImport(serverSubject, 'job-1');

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      expect(rig.serverImports.received, isEmpty);
      expect((rig.state as DataMoveFailed).outcomeUnknown, isTrue);
    });

    test(
      'GivenPendingJobAfterRestart_WhenRechecked_ThenReadsStoredJob',
      () async {
        final rig = _rig();
        await rig.rememberPendingImport(serverSubject, 'job-1');
        rig.serverImports.job = const Success(ImportJobState.completed);

        await rig.controller.recheckMoveUp();

        expect(rig.serverImports.jobsRead, ['job-1']);
        expect(rig.state, isA<DataMoveDone>());
        expect(await rig.pendingImports, isEmpty);
      },
    );

    test('GivenMoveUpCompletes_WhenDone_ThenNoPendingJobLeft', () async {
      final rig = _rig();

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveDone>());
      expect(await rig.pendingImports, isEmpty);
    });
  });

  group('Stored state, per instance', () {
    const other = 'https://fortuna.other.example';

    test('GivenSameSubjectPendingOnAnotherInstance_WhenSignedInHere_ThenNot'
        'Pending', () async {
      final rig = _rig();
      await rig.rememberPendingImport(serverSubject, 'job-9', address: other);

      final decision = await rig.container.read(
        localDataDecisionProvider.future,
      );

      expect(decision.kind, isNot(LocalDataDecisionKind.pendingImport));
    });

    test('GivenSameSubjectOnAnotherInstance_WhenMovedUpAndSettledHere_Then'
        'OtherUntouched', () async {
      final rig = _rig();
      await rig.rememberPendingImport(serverSubject, 'job-9', address: other);

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveDone>());
      expect(await rig.settled, {serverSubject});
      expect(await rig.settledOn(other), isEmpty);
      expect(await rig.pendingOn(other), {serverSubject: 'job-9'});
    });

    test('GivenSettledOnAnotherInstance_WhenSignedInHere_ThenAsked', () async {
      final rig = _rig();
      await rig.settle(serverSubject, address: other);

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.join,
      );
    });
  });

  group('A session held elsewhere (N6)', () {
    test('GivenCoreHeldByAnotherSession_WhenMoveUp_ThenRetryableAndStaysOn'
        'Server', () async {
      final rig = _rig();
      rig.core.openRefusal = const Failure(
        message: "Another move of this device's data is under way.",
        kind: FailureKind.conflict,
        code: openElsewhereCode,
      );

      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveFailed>());
      expect((rig.state as DataMoveFailed).outcomeUnknown, isFalse);
      expect(rig.mode, AppMode.connected);
      expect(rig.session, serverSession);

      rig.core.openRefusal = null;
      await rig.controller.prepare(DataMoveKind.moveUp);
      await rig.controller.submit(name: 'Ana', password: 'correct horse');
      expect(rig.state, isA<DataMoveDone>());
    });
  });

  group('The question answered, per account on this device', () {
    test('GivenASettled_WhenBSettlesOnSameDevice_ThenANotAskedAgain', () async {
      final rig = _rig();
      await rig.controller.startEmpty();
      rig.becomeSession(
        const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.connected,
          subjectReference: 'subject-2',
        ),
      );
      await rig.controller.startEmpty();

      expect(await rig.settled, {serverSubject, 'subject-2'});
      rig.becomeSession(serverSession);
      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
      );
    });
  });

  group('What a failure says', () {
    test(
      'GivenSwitchFails_WhenTakeDownReplaced_ThenReplacedNotSwitched',
      () async {
        final rig = _rig();
        rig.signOutRefusal = const SignOutFailed(
          'Your session could not be ended on this device.',
        );

        await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

        final outcome = rig.state;
        expect(outcome, isA<DataMoveReplacedNotSwitched>());
        expect(
          (outcome as DataMoveReplacedNotSwitched).reason,
          'Your session could not be ended on this device.',
        );
        expect(rig.core.imports, [ArchiveImportMode.replace]);
        expect(rig.saver.saved.single.bytes, localBytes);
      },
    );

    test(
      'GivenServerImportOutcomeUnknown_WhenReplacingServer_ThenUnknown',
      () async {
        final rig = _rig();
        rig.serverImports.result = importOutcomeUnknown(
          'The server could not be reached.',
        );

        await rig.controller.replaceServerWithThisDevice(
          name: 'Ana',
          password: 'correct horse',
        );

        final failed = rig.state as DataMoveFailed;
        expect(failed.outcomeUnknown, isTrue);
        expect(failed.reason, contains('Keep the archive'));
        expect(await rig.settled, isEmpty);
      },
    );

    test(
      'GivenCoreImportOutcomeUnknown_WhenTakeDown_ThenUnknownAndOnServer',
      () async {
        final rig = _rig();
        rig.core.importResult = importOutcomeUnknown(
          'The core did not answer.',
        );

        await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

        expect((rig.state as DataMoveFailed).outcomeUnknown, isTrue);
        expect(rig.mode, AppMode.connected);
      },
    );

    test('GivenUnknownOutcome_WhenSessionChanges_ThenItStays', () async {
      final rig = _rig();
      rig.serverImports.result = importOutcomeUnknown('No answer.');
      await rig.controller.replaceServerWithThisDevice(
        name: 'Ana',
        password: 'correct horse',
      );

      await rig.container.read(sessionProvider.notifier).signOut();

      expect(rig.state, isA<DataMoveFailed>(), reason: 'still to be read');
    });
  });

  group('Leaving the recovery codes', () {
    test(
      'GivenCodesShown_WhenLeft_ThenNothingImportedAndSessionClosed',
      () async {
        final rig = _rig();
        rig.core.accountExists = false;

        final moving = rig.controller.takeDown(
          name: 'Bia',
          password: 'new secret',
        );
        await rig.until((state) => state is DataMoveCodesShown);
        expect(rig.core.openSessions, 1);

        rig.controller.leaveCodes();
        await moving;

        expect(rig.core.openSessions, 0, reason: 'the session is closed');
        expect(rig.core.imports, isEmpty);
        expect(rig.state, isA<DataMoveFailed>());
        expect(rig.mode, AppMode.connected);
        rig.controller.confirmCodesKept();
        expect(rig.core.imports, isEmpty, reason: 'the password is gone');
      },
    );
  });

  group('Bounded waits', () {
    test(
      'GivenServerArchiveNeverMade_WhenTakeDown_ThenStopsRetryable',
      () async {
        final rig = _rig();
        rig.serverExports.neverFinishes = true;

        await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

        expect(rig.state, isA<DataMoveFailed>());
        expect((rig.state as DataMoveFailed).outcomeUnknown, isFalse);
        expect(rig.serverExports.reads, 2400, reason: 'two hours, every 3 s');
        expect(rig.core.opens, 0);
      },
    );
  });

  group('Signing in locally after the switch', () {
    test(
      'GivenWorkerStillHoldsLock_WhenSwitched_ThenSignInTriedAgain',
      () async {
        final rig = _rig();
        rig.localAccounts.unavailableTimes = 1;

        await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

        expect(rig.state, isA<DataMoveIdle>(), reason: 'signed in locally');
        expect(
          rig.events.where((event) => event == 'localSignIn'),
          hasLength(2),
        );
        expect(rig.session, isA<SignedIn>());
      },
    );
  });

  group('After a take-down (I4, M4)', () {
    test('GivenMovedUpThenTakenDown_WhenServerLaterEmptyAndAdmitting_Then'
        'MoveUpOfferedAgain (FR-BL-14)', () async {
      final rig = _rig();
      // This device moved its data up once: the question is answered.
      await rig.settle(serverSubject);

      await rig.controller.takeDown(name: 'Ana', password: 'correct horse');
      expect(rig.mode, AppMode.local);
      expect(
        await rig.settled,
        isEmpty,
        reason: "this device's data is the live copy again",
      );

      // Subscribed again after the server deleted the data.
      rig.billing.status = const Success(_status);
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useDefaultInstance();
      rig.becomeSession(serverSession);

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.moveUp,
      );
    });

    test(
      'GivenTakenDownButNotSwitched_WhenDone_ThenSettledMarkForgotten',
      () async {
        final rig = _rig()
          ..signOutRefusal = const SignOutFailed('The session stayed.');
        await rig.settle(serverSubject);

        await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

        expect(rig.state, isA<DataMoveReplacedNotSwitched>());
        expect(await rig.settled, isEmpty);
      },
    );

    test('GivenTakeDownFailed_WhenDone_ThenSettledMarkKept', () async {
      final rig = _rig();
      await rig.settle(serverSubject);
      rig.core.importResult = const Failure(
        message: 'The archive is not a personal-data archive.',
        kind: FailureKind.invalidInput,
        code: importFailedCode,
      );

      await rig.controller.takeDown(name: 'Ana', password: 'correct horse');

      expect(rig.state, isA<DataMoveFailed>());
      expect(await rig.settled, {serverSubject});
    });

    test(
      'GivenTakenDownNotSignedIn_WhenLocalSignInLands_ThenOutcomeReset',
      () async {
        final rig = _rig();
        rig.localAccounts.unavailableTimes = 3;

        await rig.controller.takeDown(name: 'Ana', password: 'correct horse');
        final done = rig.state as DataMoveDone;
        expect(done.message, contains("Sign in to this device's account"));

        rig.becomeSession(
          const SignedIn(
            role: Role.accountOwner,
            mode: AppMode.local,
            subjectReference: localSubjectReference,
          ),
        );

        expect(rig.state, isA<DataMoveIdle>());
        expect(rig.controller.moveSubject, isNull);
      },
    );
  });

  group('A refused move up, once back on the server (M4)', () {
    test(
      'GivenReturnedToLocal_WhenServerSessionBegins_ThenOutcomeGone',
      () async {
        final rig = _rig();
        rig.serverImports.result = const Failure(
          message: _quotaMessage,
          kind: FailureKind.tooLarge,
          code: 'attachment-quota',
        );
        await rig.controller.moveUp(name: 'Ana', password: 'correct horse');
        expect(rig.state, isA<DataMoveReturnedToLocal>());

        rig.becomeSession(serverSession);

        expect(rig.state, isA<DataMoveIdle>());
      },
    );
  });

  group('The join question and the gate (M5)', () {
    test('GivenEndedAndKept_WhenSignedIn_ThenNoJoinQuestion', () async {
      final rig = _rig();
      rig.billing.status = const Success(
        SubscriptionStatus(
          admitsServer: false,
          holdsData: true,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
          source: SubscriptionSource.paid,
          state: SubscriptionStateKind.ended,
        ),
      );

      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.none,
        reason: "the gate's Take my data is the way, not the join question",
      );
      expect(rig.core.opens, 0);
    });

    test(
      'GivenNeverSubscribedHoldingData_WhenSignedIn_ThenNothingAsked',
      () async {
        final rig = _rig();
        // fortuna-api's answer for a profile that never subscribed.
        rig.billing.status = const Success(
          SubscriptionStatus(
            admitsServer: false,
            holdsData: true,
            cancelsAtPeriodEnd: false,
            connections: 0,
            attachmentBytes: 0,
          ),
        );

        expect(
          (await rig.container.read(localDataDecisionProvider.future)).kind,
          LocalDataDecisionKind.none,
        );
      },
    );

    test(
      'GivenThisDeviceOffered_WhenJoinPrepared_ThenOfferKept (FR-BL-17)',
      () async {
        final rig = _rig();
        await rig.controller.offerAfterSubscribing(
          const SubscriptionStatus(
            admitsServer: true,
            holdsData: true,
            cancelsAtPeriodEnd: false,
            connections: 0,
            attachmentBytes: 0,
          ),
        );
        expect(rig.state, isA<DataMoveOffered>());

        await rig.controller.prepare(DataMoveKind.join);

        expect(rig.state, isA<DataMoveOffered>());
        expect(rig.state.kind, DataMoveKind.replaceServer);
      },
    );
  });

  group('The offer after subscribing and the decision (M6)', () {
    test(
      'GivenGateWatchingDecision_WhenConfirmed_ThenBothMadeWithoutClash',
      () async {
        final rig = _rig();
        rig.core.oneSessionAtATime = true;
        rig.container.listen(localDataDecisionProvider, (_, _) {});
        expect(
          (await rig.container.read(localDataDecisionProvider.future)).kind,
          LocalDataDecisionKind.join,
        );

        // Each core read takes a moment, so the two would overlap.
        final hold = Completer<void>();
        rig.core.existsHold = hold.future;
        final offering = rig.controller.offerAfterSubscribing(
          const SubscriptionStatus(
            admitsServer: true,
            holdsData: true,
            cancelsAtPeriodEnd: false,
            connections: 0,
            attachmentBytes: 0,
          ),
        );
        for (var turn = 0; turn < 20; turn++) {
          await Future<void>.delayed(Duration.zero);
        }
        hold.complete();
        await offering;

        expect(rig.state.kind, DataMoveKind.replaceServer);
        expect(
          (await rig.container.read(localDataDecisionProvider.future)).kind,
          LocalDataDecisionKind.join,
        );
        expect(rig.events, isNot(contains('core.open refused')));
      },
    );
  });

  group("The server's archive", () {
    test(
      'GivenExportsGiven_WhenServerArchiveDownloaded_ThenThoseExportsUsed',
      () async {
        final rig = _rig();
        final elsewhere = FakeServerExports(<String>[]);
        final reached = <String>[];
        final download = FutureProvider<Result<PersonalArchive>>(
          (ref) => downloadServerArchive(
            ref,
            exports: elsewhere,
            onReady: () => reached.add('ready'),
          ),
        );

        final archive = await rig.container.read(download.future);

        expect((archive as Success<PersonalArchive>).value.bytes, serverBytes);
        expect(elsewhere.events, ['server.export', 'server.download']);
        expect(reached, ['ready'], reason: 'made, before it is downloaded');
        expect(
          rig.events,
          isEmpty,
          reason: "the app's own export repository is not asked",
        );
      },
    );
  });

  group('The core session', () {
    test('GivenLocalMode_WhenSessionOpened_ThenRefusedOpenElsewhere', () async {
      var built = 0;
      final rig = DataMoveRig(
        realCoreSession: true,
        libraryPath: '/opt/fortuna/libfortuna_core.so',
        dispatcherFactory: (path) {
          built++;
          return IdleDispatcher();
        },
      );
      addTearDown(rig.container.dispose);
      final container = rig.container;
      await container.read(instanceConfigProvider.notifier).useLocalMode();

      final opened = await container.read(localCoreSessionOpenerProvider)();

      expect(opened, isA<Failure<LocalCoreSession>>());
      expect((opened as Failure).code, openElsewhereCode);
      expect(built, 0, reason: 'refused before a core is started');
    });
  });
}
