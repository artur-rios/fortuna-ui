import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';

import '../../../support/api_stub.dart';

final _zip = Uint8List.fromList([80, 75, 3, 4]);

void main() {
  group('HttpDataImportRepository (FR-BL-14, FR-BL-17)', () {
    test(
      'GivenAccepted_WhenImported_ThenMultipartThenPolledUntilCompleted',
      () async {
        var reads = 0;
        final waits = <Duration>[];
        final stub = ApiStub((request) {
          if (request.method == 'POST') {
            return json(
              202,
              envelope({'jobId': 'job-1', 'mode': 'empty', 'status': 1}),
            );
          }
          reads++;
          return json(
            200,
            envelope({
              'jobId': 'job-1',
              'mode': 'empty',
              'status': reads < 3 ? 2 : 3,
              if (reads >= 3) 'counts': {'transactions': 12},
            }),
          );
        });
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (duration) async => waits.add(duration),
        );

        final result = await repository.importArchive(
          _zip,
          ArchiveImportMode.empty,
        );

        expect((result as Success<ImportOutcome>).value.counts, {
          'transactions': 12,
        });
        final post = stub.requests.first;
        expect(post.path, '/api/me/data-import');
        final form = post.data as FormData;
        // The contract's names for the form's `archive` and `mode` (ASP.NET
        // binds them in any case).
        expect(form.fields.single.key, 'Mode');
        expect(form.fields.single.value, 'empty');
        expect(form.files.single.key, 'Archive');
        expect(form.files.single.value.length, _zip.length);
        expect(stub.requests.last.path, '/api/me/data-import/job-1');
        expect(reads, 3);
        expect(waits, everyElement(const Duration(seconds: 2)));
      },
    );

    test('GivenFailedJob_WhenImported_ThenReason', () async {
      final stub = ApiStub(
        (request) => request.method == 'POST'
            ? json(
                202,
                envelope({'jobId': 'job-1', 'mode': 'replace', 'status': 1}),
              )
            : json(
                200,
                envelope({
                  'jobId': 'job-1',
                  'status': 4,
                  'reason': 'The archive is not a personal-data archive.',
                }),
              ),
      );
      final repository = HttpDataImportRepository.fromDio(
        stub.dio,
        wait: (_) async {},
      );

      final result = await repository.importArchive(
        _zip,
        ArchiveImportMode.replace,
      );

      final failure = result as Failure<ImportOutcome>;
      expect(failure.message, 'The archive is not a personal-data archive.');
      expect(failure.code, importFailedCode);
      final form = stub.requests.first.data as FormData;
      expect(form.fields.single.value, 'replace');
    });

    test(
      'GivenQuota_WhenImported_ThenTooLargeWithBytes (UC-52 AF-05)',
      () async {
        final stub = ApiStub(
          (_) => json(413, {
            'success': false,
            'data': {
              'code': 'attachment-quota',
              'storedBytes': 2000,
              'allowedBytes': 1000,
            },
            'messages': const <String>[],
            'errors': ['The archive needs more storage than your plan has.'],
          }),
        );
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (_) async {},
        );

        final result = await repository.importArchive(
          _zip,
          ArchiveImportMode.empty,
        );

        final failure = result as Failure<ImportOutcome>;
        expect(failure.kind, FailureKind.tooLarge);
        expect(failure.code, 'attachment-quota');
        expect(failure.details['allowedBytes'], 1000);
        expect(stub.requests, hasLength(1), reason: 'no job to read');
      },
    );

    test('GivenNotEmpty_WhenImported_ThenConflictWithCode', () async {
      final stub = ApiStub(
        (_) => json(409, {
          'success': false,
          'data': {'code': 'account-not-empty'},
          'messages': const <String>[],
          'errors': ['Your account on the server already holds data.'],
        }),
      );
      final repository = HttpDataImportRepository.fromDio(
        stub.dio,
        wait: (_) async {},
      );

      final result = await repository.importArchive(
        _zip,
        ArchiveImportMode.empty,
      );

      expect((result as Failure<ImportOutcome>).code, 'account-not-empty');
      expect(result.message, 'Your account on the server already holds data.');
    });

    test(
      'GivenJobReadFails_WhenImported_ThenOutcomeUnknownKeepArchive',
      () async {
        final stub = ApiStub(
          (request) => request.method == 'POST'
              ? json(
                  202,
                  envelope({'jobId': 'job-1', 'mode': 'replace', 'status': 1}),
                )
              : json(503, {
                  'success': false,
                  'data': null,
                  'messages': const <String>[],
                  'errors': ['The server is unavailable.'],
                }),
        );
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (_) async {},
        );

        final result = await repository.importArchive(
          _zip,
          ArchiveImportMode.replace,
        );

        final failure = result as Failure<ImportOutcome>;
        expect(failure.code, importOutcomeUnknownCode);
        expect(failure.message, contains('Keep the archive'));
        expect(failure.message, isNot(contains('as it was')));
      },
    );

    test(
      'GivenJobNeverFinishes_WhenImported_ThenOutcomeUnknownAfterTwoHours',
      () async {
        var reads = 0;
        final stub = ApiStub((request) {
          if (request.method == 'POST') {
            return json(
              202,
              envelope({'jobId': 'job-1', 'mode': 'empty', 'status': 1}),
            );
          }
          reads++;
          return json(200, envelope({'jobId': 'job-1', 'status': 2}));
        });
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (_) async {},
        );

        final result = await repository.importArchive(
          _zip,
          ArchiveImportMode.empty,
        );

        expect(
          (result as Failure<ImportOutcome>).code,
          importOutcomeUnknownCode,
        );
        expect(reads, 3600, reason: 'two hours, read every 2 s');
      },
    );

    test(
      'GivenJobReadFailsOnce_WhenImported_ThenReadAgainAndCompleted',
      () async {
        var reads = 0;
        final waits = <Duration>[];
        final stub = ApiStub((request) {
          if (request.method == 'POST') {
            return json(
              202,
              envelope({'jobId': 'job-1', 'mode': 'empty', 'status': 1}),
            );
          }
          reads++;
          return reads == 1
              ? json(503, {
                  'success': false,
                  'data': null,
                  'messages': const <String>[],
                  'errors': ['The server is unavailable.'],
                })
              : json(200, envelope({'jobId': 'job-1', 'status': 3}));
        });
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (duration) async => waits.add(duration),
        );

        final result = await repository.importArchive(
          _zip,
          ArchiveImportMode.empty,
        );

        expect(result, isA<Success<ImportOutcome>>());
        expect(reads, 2);
        expect(waits, contains(const Duration(seconds: 2)));
      },
    );

    test(
      'GivenJobReadKeepsFailing_WhenImported_ThenUnknownAfterRetries',
      () async {
        var reads = 0;
        final stub = ApiStub((request) {
          if (request.method == 'POST') {
            return json(
              202,
              envelope({'jobId': 'job-1', 'mode': 'empty', 'status': 1}),
            );
          }
          reads++;
          return json(503, {
            'success': false,
            'data': null,
            'messages': const <String>[],
            'errors': ['The server is unavailable.'],
          });
        });
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (_) async {},
        );

        final result = await repository.importArchive(
          _zip,
          ArchiveImportMode.empty,
        );

        expect(
          (result as Failure<ImportOutcome>).code,
          importOutcomeUnknownCode,
        );
        expect(reads, 1 + HttpDataImportRepository.readRetries);
      },
    );

    test(
      'GivenAccepted_WhenImported_ThenJobIdHandedOverBeforeReading',
      () async {
        final events = <String>[];
        final stub = ApiStub((request) {
          if (request.method == 'POST') {
            return json(
              202,
              envelope({'jobId': 'job-7', 'mode': 'empty', 'status': 1}),
            );
          }
          events.add('read');
          return json(200, envelope({'jobId': 'job-7', 'status': 3}));
        });
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (_) async {},
        );

        await repository.importArchive(
          _zip,
          ArchiveImportMode.empty,
          onQueued: (jobId) async => events.add('queued:$jobId'),
        );

        expect(events, ['queued:job-7', 'read']);
      },
    );

    test('GivenReadsFail_WhenImported_ThenUnknownCarriesJobId', () async {
      final stub = ApiStub(
        (request) => request.method == 'POST'
            ? json(
                202,
                envelope({'jobId': 'job-7', 'mode': 'empty', 'status': 1}),
              )
            : json(503, {
                'success': false,
                'data': null,
                'messages': const <String>[],
                'errors': ['The server is unavailable.'],
              }),
      );
      final repository = HttpDataImportRepository.fromDio(
        stub.dio,
        wait: (_) async {},
      );

      final result = await repository.importArchive(
        _zip,
        ArchiveImportMode.empty,
      );

      expect((result as Failure<ImportOutcome>).details['jobId'], 'job-7');
    });

    for (final (status, state) in [
      (1, ImportJobState.running),
      (2, ImportJobState.running),
      (3, ImportJobState.completed),
      (4, ImportJobState.failed),
    ]) {
      test('GivenJobStatus${status}_WhenRead_Then${state.name}', () async {
        final stub = ApiStub(
          (_) => json(200, envelope({'jobId': 'job-7', 'status': status})),
        );
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (_) async {},
        );

        expect(await repository.readJob('job-7'), Success(state));
        expect(stub.requests.single.path, '/api/me/data-import/job-7');
      });
    }

    test('GivenJobNotFoundOrExpired_WhenRead_ThenGone', () async {
      final stub = ApiStub(
        (_) => json(404, {
          'success': false,
          'data': null,
          'messages': const <String>[],
          'errors': ['The personal data archive import has expired.'],
        }),
      );
      final repository = HttpDataImportRepository.fromDio(
        stub.dio,
        wait: (_) async {},
      );

      expect(
        await repository.readJob('job-7'),
        const Success(ImportJobState.gone),
      );
    });

    test('GivenServerUnreachable_WhenJobRead_ThenFailure', () async {
      final stub = ApiStub(
        (_) => json(503, {
          'success': false,
          'data': null,
          'messages': const <String>[],
          'errors': ['The server is unavailable.'],
        }),
      );
      final repository = HttpDataImportRepository.fromDio(
        stub.dio,
        wait: (_) async {},
      );

      expect(await repository.readJob('job-7'), isA<Failure<ImportJobState>>());
    });

    for (final (status, label) in [
      (402, 'PaymentRequired'),
      (403, 'Forbidden'),
    ]) {
      test('GivenJobRead${label}_WhenRead_ThenUnknowable', () async {
        final stub = ApiStub(
          (_) => json(status, {
            'success': false,
            'data': null,
            'messages': const <String>[],
            'errors': ['Your plan does not include the server.'],
          }),
        );
        final repository = HttpDataImportRepository.fromDio(
          stub.dio,
          wait: (_) async {},
        );

        expect(
          await repository.readJob('job-7'),
          const Success(ImportJobState.unknowable),
        );
      });
    }

    test('GivenUnrecognisedJobStatus_WhenRead_ThenUnknowable', () async {
      final stub = ApiStub(
        (_) => json(200, envelope({'jobId': 'job-7', 'status': 9})),
      );
      final repository = HttpDataImportRepository.fromDio(
        stub.dio,
        wait: (_) async {},
      );

      expect(
        await repository.readJob('job-7'),
        const Success(ImportJobState.unknowable),
      );
    });
  });
}
