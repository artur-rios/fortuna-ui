import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/data/local_core_session.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/privacy/data/personal_export_repository.dart';

import '../support/data_move_rig.dart';

String _envelope(Object? data, {List<String> errors = const []}) => jsonEncode({
  'success': errors.isEmpty,
  'data': data,
  'messages': const <String>[],
  'errors': errors,
});

/// The core behind the session: answers each export as fortuna-core does.
class _ScriptedCore implements CoreDispatcher, AbandonableCoreDispatcher {
  final calls = <(String, Map<String, Object?>)>[];
  CoreUnavailable? refuseStart;
  CoreResponse? importAnswer;

  /// What `initialize` answers; 200 by default.
  int startStatus = 200;

  /// Thrown by `initialize`, as an unexpected error would be.
  Object? startError;

  /// Whether the export or import job never finishes.
  bool jobsNeverFinish = false;

  /// What a read of the import job answers, instead of completing.
  CoreResponse? importReadAnswer;

  /// What `replica/start`, `replica/open` and the erasure answer, instead of
  /// accepting.
  CoreResponse? replicaStartAnswer;
  CoreResponse? replicaOpenAnswer;
  CoreResponse? erasureAnswer;

  /// What `replica/vacancy` and `replica/forget` answer, instead of an
  /// empty core and a forget done.
  CoreResponse? vacancyAnswer;
  CoreResponse? forgetAnswer;

  /// The copy's cursor, as `GET /api/replica` answers it: `null` while the
  /// start's import runs.
  String? replicaCursor = 'c1';
  int exportReads = 0;
  int importReads = 0;
  bool disposed = false;
  String? configuration;

  @override
  Future<CoreResponse> initialize(String requestJson) async {
    configuration = requestJson;
    final refusal = refuseStart;
    if (refusal != null) throw refusal;
    final error = startError;
    if (error != null) throw error;
    return CoreResponse(status: startStatus, body: '');
  }

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    final request = jsonDecode(requestJson) as Map<String, Object?>;
    calls.add((symbol, request));
    final body = request['body'] as Map<String, Object?>?;
    switch (symbol) {
      case 'fortuna_api_local_accounts_status_get':
        return CoreResponse(status: 200, body: _envelope({'exists': true}));
      case 'fortuna_api_local_accounts_authenticate_post':
        if (body?['secret'] != 'correct horse') {
          return CoreResponse(
            status: 401,
            body: _envelope(null, errors: [coreWrongSecret]),
          );
        }
        return CoreResponse(status: 200, body: _envelope({'token': 'tok'}));
      case 'fortuna_api_me_data_export_post':
        return CoreResponse(
          status: 202,
          body: _envelope({'jobId': 'e1', 'status': 1, 'progress': 0}),
        );
      case 'fortuna_api_me_data_export_by_job_id_get':
        exportReads++;
        return CoreResponse(
          status: 200,
          body: _envelope(
            exportReads < 2 || jobsNeverFinish
                ? {'jobId': 'e1', 'status': 2, 'progress': 50}
                : {
                    'jobId': 'e1',
                    'status': 3,
                    'progress': 100,
                    'fileName': 'fortuna-personal-data.zip',
                    'contentType': 'application/zip',
                    'contentBase64': base64Encode(localBytes),
                  },
          ),
        );
      case 'fortuna_api_me_data_import_post':
        return importAnswer ??
            CoreResponse(
              status: 202,
              body: _envelope({
                'jobId': 'i1',
                'mode': body?['mode'],
                'status': 1,
              }),
            );
      case 'fortuna_api_me_erasure_post':
        // Synchronous in the core: the account is erased when it answers.
        return erasureAnswer ??
            CoreResponse(status: 200, body: _envelope({'erased': true}));
      case 'fortuna_replica_start':
        return replicaStartAnswer ??
            CoreResponse(
              status: 202,
              body: _envelope({'jobId': 'r1', 'token': 'copy-token'}),
            );
      case 'fortuna_replica_open':
        return replicaOpenAnswer ??
            CoreResponse(
              status: 200,
              body: _envelope({
                'token': 'open-token',
                'expiresAt': '2026-12-20T11:00:00Z',
              }),
            );
      case 'fortuna_replica_vacancy':
        return vacancyAnswer ??
            CoreResponse(status: 200, body: _envelope({'holds': null}));
      case 'fortuna_replica_forget':
        return forgetAnswer ?? CoreResponse(status: 200, body: _envelope(null));
      case 'fortuna_replica_state':
        return CoreResponse(
          status: 200,
          body: _envelope({
            'serverAddress': instanceAddress,
            'subject': serverSubject,
            'cursor': replicaCursor,
            'pending': 0,
            'conflicts': 0,
            'missingAttachments': 0,
            'toRefresh': const <String>[],
          }),
        );
      case 'fortuna_api_me_data_import_by_job_id_get':
        importReads++;
        final answer = importReadAnswer;
        if (answer != null) return answer;
        return CoreResponse(
          status: 200,
          body: _envelope({
            'jobId': 'i1',
            'status': jobsNeverFinish ? 2 : 3,
            'counts': {'transactions': 4},
          }),
        );
    }
    return CoreResponse(status: 501, body: _envelope(null, errors: [symbol]));
  }

  /// Stopped without the core's shutdown: the core is someone else's.
  bool abandoned = false;

  @override
  Future<void> dispose() async => disposed = true;

  @override
  Future<void> abandon() async => abandoned = true;
}

(DataMoveRig, _ScriptedCore) _rig() {
  final core = _ScriptedCore();
  final rig = DataMoveRig(
    realCoreSession: true,
    libraryPath: '/opt/fortuna/libfortuna_core.so',
    dispatcherFactory: (_) => core,
  );
  addTearDown(rig.container.dispose);
  return (rig, core);
}

Future<LocalCoreSession> _open(DataMoveRig rig) async {
  final opened = await rig.container.read(localCoreSessionOpenerProvider)();
  return (opened as Success<LocalCoreSession>).value;
}

Future<Result<ImportOutcome>> _startReplica(LocalCoreSession session) =>
    session.startReplica(
      serverAddress: instanceAddress,
      subject: serverSubject,
      deviceKey: 'a2V5',
      archive: PersonalArchive(
        bytes: serverBytes,
        fileName: 'fortuna-personal-data.zip',
        contentType: 'application/zip',
      ),
    );

void main() {
  group('LocalCoreSession', () {
    test('GivenServerMode_WhenOpened_ThenCoreStartedOnTheDatabase', () async {
      final (rig, core) = _rig();

      final session = await _open(rig);
      addTearDown(session.close);

      final configuration = jsonDecode(core.configuration!) as Map;
      expect(configuration['localAuthEnabled'], isTrue);
      expect(configuration.containsKey('databasePath'), isTrue);
      expect(await session.localAccountExists(), const Success(true));
    });

    test(
      'GivenCopyHeld_WhenLocalCoreSessionOpened_ThenOpenElsewhere',
      () async {
        final (rig, core) = _rig();
        await rig.container
            .read(instanceConfigProvider.notifier)
            .useLocalCopy(
              const LocalCopyMarker(address: instanceAddress, subject: 's1'),
            );

        final opened = await rig.container.read(
          localCoreSessionOpenerProvider,
        )();

        expect((opened as Failure).code, openElsewhereCode);
        expect(core.configuration, isNull, reason: 'no core was started');
      },
    );

    test('GivenOneOpen_WhenAnotherOpened_ThenRefusedOpenElsewhere', () async {
      final (rig, _) = _rig();
      final first = await _open(rig);

      final second = await rig.container.read(localCoreSessionOpenerProvider)();

      expect((second as Failure).code, openElsewhereCode);
      await first.close();
      final third = await _open(rig);
      await third.close();
    });

    test('GivenAnotherCopyHoldsTheLock_WhenOpened_ThenOpenElsewhere', () async {
      final (rig, core) = _rig();
      core.refuseStart = const CoreUnavailable(
        'Another copy of Fortuna has this database open.',
        kind: CoreUnavailableKind.openElsewhere,
      );

      final opened = await rig.container.read(localCoreSessionOpenerProvider)();

      expect((opened as Failure).code, openElsewhereCode);
      expect(core.disposed, isTrue, reason: 'nothing is left holding it');
    });

    test('GivenWrongSecret_WhenUnlocked_ThenCoreMessage', () async {
      final (rig, _) = _rig();
      final session = await _open(rig);
      addTearDown(session.close);

      final unlocked = await session.unlock(name: 'Ana', password: 'wrong');

      expect((unlocked as Failure).message, coreWrongSecret);
      expect(unlocked.kind, FailureKind.unauthenticated);
    });

    test('GivenUnlocked_WhenExported_ThenArchiveFromTheJobWithToken', () async {
      final (rig, core) = _rig();
      final session = await _open(rig);
      addTearDown(session.close);
      await session.unlock(name: 'Ana', password: 'correct horse');

      final exported = await session.exportArchive();

      final archive = (exported as Success<PersonalArchive>).value;
      expect(archive.bytes, localBytes);
      expect(core.exportReads, 2, reason: 'read until completed');
      final (_, request) = core.calls.last;
      expect(request['token'], 'tok');
      expect(await rig.tokens.read(), isNull, reason: 'held in memory only');
    });

    test('GivenArchive_WhenImported_ThenContentBase64AndMode', () async {
      final (rig, core) = _rig();
      final session = await _open(rig);
      addTearDown(session.close);
      await session.unlock(name: 'Ana', password: 'correct horse');

      final imported = await session.importArchive(
        serverBytes,
        ArchiveImportMode.replace,
      );

      expect(imported, isA<Success<ImportOutcome>>());
      expect((imported as Success<ImportOutcome>).value.counts, {
        'transactions': 4,
      });
      final post = core.calls.firstWhere(
        (call) => call.$1 == 'fortuna_api_me_data_import_post',
      );
      final body = post.$2['body']! as Map;
      expect(body['mode'], 'replace');
      expect(base64Decode(body['content']! as String), serverBytes);
    });

    test(
      'GivenArchiveOverCoreLimit_WhenImported_ThenTooLargeWithCoreMessage',
      () async {
        final (rig, core) = _rig();
        const message =
            'The archive exceeds the configured size limit of 134217728 bytes.';
        core.importAnswer = CoreResponse(
          status: 413,
          body: _envelope(null, errors: [message]),
        );
        final session = await _open(rig);
        addTearDown(session.close);
        await session.unlock(name: 'Ana', password: 'correct horse');

        final imported = await session.importArchive(
          Uint8List(8),
          ArchiveImportMode.empty,
        );

        expect((imported as Failure<ImportOutcome>).kind, FailureKind.tooLarge);
        expect(imported.message, message);
      },
    );

    test(
      'GivenCoreAlreadyStarted_WhenOpened_ThenOpenElsewhere (409)',
      () async {
        final (rig, core) = _rig();
        core.startStatus = 409;

        final opened = await rig.container.read(
          localCoreSessionOpenerProvider,
        )();

        expect(opened, isA<Failure<LocalCoreSession>>());
        expect((opened as Failure<LocalCoreSession>).code, openElsewhereCode);
        expect(opened.kind, FailureKind.conflict);
        expect(core.disposed, isFalse, reason: 'no fortuna_shutdown (N3)');
        expect(core.abandoned, isTrue, reason: 'the worker is stopped');
        core
          ..startStatus = 200
          ..abandoned = false;
        final next = await _open(rig);
        await next.close();
      },
    );

    test(
      'GivenUnexpectedErrorAtStart_WhenOpened_ThenFailureAndGuardLetGo',
      () async {
        final (rig, core) = _rig();
        core.startError = StateError('the isolate died');

        final opened = await rig.container.read(
          localCoreSessionOpenerProvider,
        )();

        expect(opened, isA<Failure<LocalCoreSession>>());
        expect((opened as Failure).code, isNot(openElsewhereCode));
        expect(core.disposed, isTrue);
        core.startError = null;
        final next = await _open(rig);
        await next.close();
      },
    );

    test(
      'GivenExportNeverFinishes_WhenExported_ThenRetryableAfterBound',
      () async {
        final (rig, core) = _rig();
        core.jobsNeverFinish = true;
        final session = await _open(rig);
        addTearDown(session.close);
        await session.unlock(name: 'Ana', password: 'correct horse');

        final exported = await session.exportArchive();

        expect(exported, isA<Failure<PersonalArchive>>());
        expect((exported as Failure).kind, FailureKind.unreachable);
        // 15 minutes, read every 250 ms.
        expect(core.exportReads, 3600);
      },
    );

    test(
      'GivenImportNeverFinishes_WhenImported_ThenOutcomeUnknownAfterBound',
      () async {
        final (rig, core) = _rig();
        core.jobsNeverFinish = true;
        final session = await _open(rig);
        addTearDown(session.close);
        await session.unlock(name: 'Ana', password: 'correct horse');

        final imported = await session.importArchive(
          serverBytes,
          ArchiveImportMode.replace,
        );

        expect(
          (imported as Failure<ImportOutcome>).code,
          importOutcomeUnknownCode,
        );
        expect(imported.message, contains('Keep the archive'));
        expect(core.importReads, 3600);
      },
    );

    test('GivenImportJobUnreadable_WhenImported_ThenOutcomeUnknown', () async {
      final (rig, core) = _rig();
      core.importReadAnswer = const CoreResponse(status: 200, body: '{nope');
      final session = await _open(rig);
      addTearDown(session.close);
      await session.unlock(name: 'Ana', password: 'correct horse');

      final imported = await session.importArchive(
        serverBytes,
        ArchiveImportMode.replace,
      );

      expect((imported as Failure).code, importOutcomeUnknownCode);
    });

    test(
      'GivenUnreadableAnswerToImport_WhenImported_ThenFailureNotThrow',
      () async {
        final (rig, core) = _rig();
        core.importAnswer = const CoreResponse(status: 202, body: '{nope');
        final session = await _open(rig);
        addTearDown(session.close);
        await session.unlock(name: 'Ana', password: 'correct horse');

        final imported = await session.importArchive(
          serverBytes,
          ArchiveImportMode.empty,
        );

        expect(imported, isA<Failure<ImportOutcome>>());
        expect((imported as Failure).code, isNot(importOutcomeUnknownCode));
      },
    );

    test(
      'GivenUnlocked_WhenLocalAccountErased_ThenErasureConfirmedWithToken',
      () async {
        final (rig, core) = _rig();
        final session = await _open(rig);
        addTearDown(session.close);
        await session.unlock(name: 'Ana', password: 'correct horse');

        final erased = await session.eraseLocalAccount();

        expect(erased, isA<Success<void>>());
        final (symbol, request) = core.calls.last;
        expect(symbol, 'fortuna_api_me_erasure_post');
        expect(request['token'], 'tok');
        expect(request['body'], {'confirmation': 'ERASE'});
      },
    );

    test(
      'GivenArchive_WhenReplicaStarted_ThenStartedAndPolledWithItsToken',
      () async {
        final (rig, core) = _rig();
        final session = await _open(rig);
        addTearDown(session.close);

        final started = await session.startReplica(
          serverAddress: instanceAddress,
          subject: serverSubject,
          deviceKey: 'a2V5',
          archive: PersonalArchive(
            bytes: serverBytes,
            fileName: 'fortuna-personal-data.zip',
            contentType: 'application/zip',
          ),
        );

        expect(started, isA<Success<ImportOutcome>>());
        final (_, start) = core.calls.firstWhere(
          (call) => call.$1 == 'fortuna_replica_start',
        );
        expect(start['token'], '', reason: 'the start needs no session');
        final body = start['body']! as Map;
        expect(body['serverAddress'], instanceAddress);
        expect(body['subject'], serverSubject);
        expect(body['deviceKey'], 'a2V5');
        final archive = body['archive']! as Map;
        expect(archive['fileName'], 'fortuna-personal-data.zip');
        expect(archive['contentType'], 'application/zip');
        expect(base64Decode(archive['content']! as String), serverBytes);
        final (poll, read) = core.calls.last;
        expect(poll, 'fortuna_api_me_data_import_by_job_id_get');
        expect((read['route']! as Map)['jobId'], 'r1');
        expect(read['token'], 'copy-token');
        expect(await rig.tokens.read(), isNull, reason: 'held in memory only');
      },
    );

    test('GivenCoreNotEmpty_WhenReplicaStarted_ThenCoreWordsAndCode', () async {
      final (rig, core) = _rig();
      const words = 'This core already holds data.';
      core.replicaStartAnswer = CoreResponse(
        status: 409,
        body: jsonEncode({
          'success': false,
          'data': {'code': 'core-not-empty'},
          'messages': const <String>[],
          'errors': [words],
        }),
      );
      final session = await _open(rig);
      addTearDown(session.close);

      final started = await _startReplica(session);

      expect((started as Failure<ImportOutcome>).code, 'core-not-empty');
      expect(started.message, words);
      expect(core.importReads, 0);
    });

    test(
      'GivenStartUndone_WhenItsPollAnswers404_ThenImportFailed (A7)',
      () async {
        final (rig, core) = _rig();
        core.importReadAnswer = CoreResponse(
          status: 404,
          body: _envelope(
            null,
            errors: ['The personal data archive import was not found.'],
          ),
        );
        final session = await _open(rig);
        addTearDown(session.close);

        final started = await _startReplica(session);

        expect((started as Failure<ImportOutcome>).code, importFailedCode);
      },
    );

    test('GivenStartJobFails_WhenReplicaStarted_ThenImportFailed', () async {
      final (rig, core) = _rig();
      core.importReadAnswer = CoreResponse(
        status: 200,
        body: _envelope({'jobId': 'r1', 'status': 4, 'reason': 'Bad zip.'}),
      );
      final session = await _open(rig);
      addTearDown(session.close);

      final started = await _startReplica(session);

      expect((started as Failure<ImportOutcome>).code, importFailedCode);
      expect(started.message, 'Bad zip.');
    });

    test(
      'GivenStartPollUnreadable_WhenReplicaStarted_ThenOutcomeUnknown',
      () async {
        final (rig, core) = _rig();
        core.importReadAnswer = const CoreResponse(status: 200, body: '{nope');
        final session = await _open(rig);
        addTearDown(session.close);

        final started = await _startReplica(session);

        expect(
          (started as Failure<ImportOutcome>).code,
          importOutcomeUnknownCode,
        );
      },
    );

    test('GivenCopyInCore_WhenReplicaOpened_ThenItsServerAndSubject', () async {
      final (rig, core) = _rig();
      final session = await _open(rig);
      addTearDown(session.close);

      final opened = await session.openReplica('a2V5');

      final copy = (opened as Success<ReplicaState>).value;
      expect(copy.serverAddress, instanceAddress);
      expect(copy.subject, serverSubject);
      final (_, open) = core.calls.firstWhere(
        (call) => call.$1 == 'fortuna_replica_open',
      );
      expect(open['body'], {'deviceKey': 'a2V5'});
      final (state, read) = core.calls.last;
      expect(state, 'fortuna_replica_state');
      expect(read['token'], 'open-token');
    });

    test(
      'GivenStartStillImporting_WhenReplicaOpened_ThenCopyNotReady',
      () async {
        final (rig, core) = _rig();
        core.replicaCursor = null;
        final session = await _open(rig);
        addTearDown(session.close);

        final opened = await session.openReplica('a2V5');

        expect((opened as Success<ReplicaState>).value.ready, isFalse);
        core.replicaCursor = 'c1';
        final again = await session.openReplica('a2V5');
        expect((again as Success<ReplicaState>).value.ready, isTrue);
      },
    );

    test('GivenNoCopyInCore_WhenReplicaOpened_ThenNotAReplica', () async {
      final (rig, core) = _rig();
      core.replicaOpenAnswer = CoreResponse(
        status: 409,
        body: jsonEncode({
          'success': false,
          'data': {'code': 'not-a-replica'},
          'messages': const <String>[],
          'errors': ['This core holds no local copy.'],
        }),
      );
      final session = await _open(rig);
      addTearDown(session.close);

      final opened = await session.openReplica('a2V5');

      expect((opened as Failure).code, 'not-a-replica');
    });

    test('GivenEachHolding_WhenVacancyAsked_ThenItsValue', () async {
      final (rig, core) = _rig();
      final session = await _open(rig);
      addTearDown(session.close);
      const holdings = {
        null: CoreVacancy.vacant,
        'replica': CoreVacancy.replica,
        'localAccount': CoreVacancy.localAccount,
        'keptData': CoreVacancy.keptData,
        'leftovers': CoreVacancy.leftovers,
      };

      for (final MapEntry(:key, :value) in holdings.entries) {
        core.vacancyAnswer = CoreResponse(
          status: 200,
          body: _envelope({'holds': key}),
        );

        final vacancy = await session.replicaVacancy();

        expect((vacancy as Success<CoreVacancy>).value, value, reason: key);
      }
      final (symbol, request) = core.calls.last;
      expect(symbol, 'fortuna_replica_vacancy');
      expect(request['token'], anyOf(isNull, isEmpty));
    });

    test('GivenAnImportRunning_WhenVacancyAsked_ThenCoreNotEmpty', () async {
      final (rig, core) = _rig();
      core.vacancyAnswer = CoreResponse(
        status: 409,
        body: jsonEncode({
          'success': false,
          'data': {'code': 'core-not-empty'},
          'messages': const <String>[],
          'errors': ['A start is under way.'],
        }),
      );
      final session = await _open(rig);
      addTearDown(session.close);

      final vacancy = await session.replicaVacancy();

      expect((vacancy as Failure).code, coreNotEmptyCode);
    });

    test('GivenAnAnswerItDoesNotKnow_WhenVacancyAsked_ThenAFailure', () async {
      final (rig, core) = _rig();
      core.vacancyAnswer = CoreResponse(
        status: 200,
        body: _envelope({'holds': 'somethingNew'}),
      );
      final session = await _open(rig);
      addTearDown(session.close);

      final vacancy = await session.replicaVacancy();

      expect((vacancy as Failure).kind, FailureKind.serverError);
    });

    test('GivenLeftovers_WhenForgotten_ThenTheCoresForgetIsAsked', () async {
      final (rig, core) = _rig();
      final session = await _open(rig);
      addTearDown(session.close);

      final forgotten = await session.forgetReplica();

      expect(forgotten, isA<Success<void>>());
      final (symbol, request) = core.calls.last;
      expect(symbol, 'fortuna_replica_forget');
      expect(request['body'], <String, Object?>{});
    });

    test('GivenKeptData_WhenForgotten_ThenNotAReplica', () async {
      final (rig, core) = _rig();
      core.forgetAnswer = CoreResponse(
        status: 409,
        body: jsonEncode({
          'success': false,
          'data': {'code': 'not-a-replica'},
          'messages': const <String>[],
          'errors': ['This core holds no local copy.'],
        }),
      );
      final session = await _open(rig);
      addTearDown(session.close);

      final forgotten = await session.forgetReplica();

      expect((forgotten as Failure).code, notAReplicaCode);
    });

    test('GivenOpen_WhenClosed_ThenCoreShutDown', () async {
      final (rig, core) = _rig();
      final session = await _open(rig);

      await session.close();

      expect(core.disposed, isTrue);
    });
  });
}
