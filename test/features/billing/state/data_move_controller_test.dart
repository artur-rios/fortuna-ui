import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/data/local_core_session.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';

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
      expect(await rig.settledFor, serverSubject);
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
      expect(await rig.settledFor, isNull);
      expect(rig.core.data, localBytes);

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

      final failed = rig.state;
      expect(failed, isA<DataMoveFailed>());
      expect((failed as DataMoveFailed).reason, _quotaMessage);
      expect(rig.core.imports, isEmpty, reason: 'nothing written locally');
      expect(rig.core.data, localBytes);
      expect(rig.core.openSessions, 0);
      expect(await rig.settledFor, isNull, reason: 'not switched');

      // The user goes back: the device is in local mode with its data.
      expect(await rig.controller.goBackToLocalMode(), isTrue);

      expect(rig.mode, AppMode.local);
      expect(rig.session, isA<SignedOut>(), reason: 'local sign-in follows');
      expect(await rig.tokens.read(), isNull, reason: 'no server token');
      expect(rig.core.data, localBytes);
      expect(rig.state, isA<DataMoveIdle>());
    });

    test(
      'GivenStartEmptyChosen_WhenDeclined_ThenSettledAndCoreUntouched (AF-05)',
      () async {
        final rig = _rig();

        await rig.controller.startEmpty();

        expect(await rig.settledFor, serverSubject);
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
    test(
      'GivenNoServerDataAndLocalAccount_WhenConfirmed_ThenMoveUpOffered',
      () async {
        final rig = _rig();

        await rig.controller.offerAfterSubscribing(_status);

        expect(rig.state, isA<DataMoveOffered>());
        expect(rig.state.kind, DataMoveKind.moveUp);
        expect(rig.core.openSessions, 0);
      },
    );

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
    });

    test('GivenNoLocalAccount_WhenConfirmed_ThenNothingOffered', () async {
      final rig = _rig();
      rig.core.accountExists = false;

      await rig.controller.offerAfterSubscribing(_status);

      expect(rig.state, isA<DataMoveIdle>());
    });

    test('GivenOffered_WhenSessionChanges_ThenOfferWithdrawn', () async {
      final rig = _rig();
      await rig.controller.offerAfterSubscribing(_status);

      await rig.container.read(sessionProvider.notifier).signOut();

      expect(rig.state, isA<DataMoveIdle>());
    });
  });

  group('Joining a server that holds data (FR-BL-15, UC-50 AF-02)', () {
    test('GivenServerHoldsDataAndLocalAccount_WhenSignedIn_ThenSaveRequired'
        'BeforeUse', () async {
      final rig = _rig();

      expect(
        await rig.container.read(localDataQuestionProvider.future),
        isTrue,
      );

      await rig.controller.saveLocalBeforeJoining(
        name: 'Ana',
        password: 'correct horse',
      );

      expect(rig.state, isA<DataMoveDone>());
      expect(rig.saver.saved.single.bytes, localBytes);
      expect(await rig.settledFor, serverSubject);
      expect(rig.core.imports, isEmpty);
      expect(rig.serverImports.received, isEmpty);
      expect(rig.core.openSessions, 0);
      expect(
        await rig.container.read(localDataQuestionProvider.future),
        isFalse,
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
      expect(await rig.settledFor, isNull);
      expect(
        await rig.container.read(localDataQuestionProvider.future),
        isTrue,
      );
    });

    test('GivenSettledForThisSubject_WhenSignedInAgain_ThenNotAsked', () async {
      final rig = _rig();
      await rig.preferences.write(
        PreferenceKey.localDataSettledFor,
        serverSubject,
      );

      expect(
        await rig.container.read(localDataQuestionProvider.future),
        isFalse,
      );
      expect(rig.core.opens, 0, reason: 'the core is not even opened');
    });

    test('GivenSettledForAnotherSubject_WhenSignedIn_ThenAsked', () async {
      final rig = _rig();
      await rig.preferences.write(
        PreferenceKey.localDataSettledFor,
        'someone-else',
      );

      expect(
        await rig.container.read(localDataQuestionProvider.future),
        isTrue,
      );
    });

    test('GivenServerHoldsNoData_WhenSignedIn_ThenNotAsked', () async {
      final rig = _rig();
      rig.billing.status = const Success(_status);

      expect(
        await rig.container.read(localDataQuestionProvider.future),
        isFalse,
      );
    });

    test('GivenNoLocalAccount_WhenSignedIn_ThenNotAsked', () async {
      final rig = _rig();
      rig.core.accountExists = false;

      expect(
        await rig.container.read(localDataQuestionProvider.future),
        isFalse,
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

      await rig.controller.submit(name: 'Bia', password: 'new secret');

      final codes = rig.state;
      expect(codes, isA<DataMoveCodesShown>(), reason: 'UC-06 step 5');
      expect((codes as DataMoveCodesShown).account.recoveryCodes, isNotEmpty);
      expect(rig.core.imports, isEmpty, reason: 'codes before anything');
      expect(rig.mode, AppMode.connected);

      await rig.controller.confirmCodesKept();

      expect(rig.state, isA<DataMoveDone>());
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
      ], reason: 'the lock is released before local mode takes it');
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

      expect(rig.state, isA<DataMoveDone>());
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
      expect(await rig.settledFor, serverSubject);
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
      expect(built, 0, reason: 'the main dispatcher holds the lock');
    });
  });
}
