/// Restoring a personal-data archive into an account (UC-92 on the API,
/// FR-BL-14 and FR-BL-17 from this side): the server's
/// `POST /api/me/data-import` and its job.
///
/// The import is a job: the archive is accepted with `202` and restored in the
/// background, all or nothing, so the answer that matters is the job's. This
/// reads it every two seconds until it has completed or failed.
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fortuna_api_client/api.dart';
import 'package:meta/meta.dart';

import '../../../core/network/api_client.dart';
import '../../../core/result/result.dart';

/// How an archive meets the account it is restored into: `empty` refuses an
/// account that holds records (`409` `account-not-empty`), `replace` removes
/// them first. The wire value is the name.
enum ArchiveImportMode { empty, replace }

/// A finished import: how many records of each part it restored.
@immutable
class ImportOutcome {
  const ImportOutcome({this.counts = const {}});

  final Map<String, int> counts;
}

/// The [Failure.code] of an import whose job failed: the archive was accepted
/// and could not be restored. [Failure.message] is the job's reason.
const importFailedCode = 'import-failed';

/// Waits between two reads of a job. A provider so a test does not wait.
final dataMoveWaitProvider = Provider<Future<void> Function(Duration)>(
  (ref) =>
      (duration) => Future<void>.delayed(duration),
);

abstract interface class DataImportRepository {
  /// Sends [zip] to be restored in [mode], and waits for the restore.
  Future<Result<ImportOutcome>> importArchive(
    Uint8List zip,
    ArchiveImportMode mode,
  );
}

class HttpDataImportRepository implements DataImportRepository {
  HttpDataImportRepository(this._client, {required this._wait});

  factory HttpDataImportRepository.fromDio(
    Dio dio, {
    required Future<void> Function(Duration) wait,
  }) => HttpDataImportRepository(MeClient(dio), wait: wait);

  /// How often the job is read.
  static const pollInterval = Duration(seconds: 2);

  final MeClient _client;
  final Future<void> Function(Duration) _wait;

  @override
  Future<Result<ImportOutcome>> importArchive(
    Uint8List zip,
    ArchiveImportMode mode,
  ) async {
    final String jobId;
    try {
      final output = (await _client.postApiMeDataImport(
        archive: MultipartFile.fromBytes(
          zip,
          filename: 'fortuna-personal-data.zip',
          contentType: DioMediaType('application', 'zip'),
        ),
        mode: mode.name,
      )).data;
      final id = output?.jobId;
      if (id == null || id.isEmpty) {
        return const Failure(
          message: 'The server did not start the import.',
          kind: FailureKind.serverError,
        );
      }
      jobId = id;
    } on DioException catch (exception) {
      // `409` account-not-empty, `413` too large or attachment-quota (with
      // the bytes), the `402` codes: the API's reason and code, untouched.
      return failureFromDioException<ImportOutcome>(exception);
    } on Object catch (error, stackTrace) {
      return failureFromUnreadableAnswer<ImportOutcome>(error, stackTrace);
    }

    while (true) {
      await _wait(pollInterval);
      final PersonalDataImportQueryOutput? job;
      try {
        job = (await _client.getApiMeDataImportByJobId(jobId: jobId)).data;
      } on DioException catch (exception) {
        return failureFromDioException<ImportOutcome>(exception);
      } on Object catch (error, stackTrace) {
        return failureFromUnreadableAnswer<ImportOutcome>(error, stackTrace);
      }

      switch (job?.status) {
        case DataImportStatusKnown(value: DataImportStatusValue.completed):
          return Success(ImportOutcome(counts: job?.counts ?? const {}));
        case DataImportStatusKnown(value: DataImportStatusValue.failed):
          return Failure(
            message: job?.reason ?? 'The import failed.',
            kind: FailureKind.invalidInput,
            code: importFailedCode,
          );
        case DataImportStatusKnown(
          value: DataImportStatusValue.pending || DataImportStatusValue.running,
        ):
          continue;
        default:
          // Neither finished nor running: guessing either way would be
          // wrong, and "completed" would tell the user their data is there.
          return const Failure(
            message:
                'The server reported the import in a state this app '
                'does not know.',
            kind: FailureKind.serverError,
          );
      }
    }
  }
}

final dataImportRepositoryProvider = Provider<DataImportRepository>(
  (ref) => HttpDataImportRepository.fromDio(
    ref.watch(dioProvider),
    wait: ref.watch(dataMoveWaitProvider),
  ),
);
