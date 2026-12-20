/// This device's own data, reached while the app uses a server (FR-BL-14 …
/// FR-BL-17).
///
/// Moving data between the device and Fortuna's server needs both at once:
/// the server through the session the user signed in with, and the local
/// account in the core. They never share a transport. A [LocalCoreSession]
/// is a core of its own, built as `coreDispatcherProvider` builds the main one
/// (the same library, database path and configuration, and on the web the
/// same worker), behind a `dio` built as the offline one is, signed in to the
/// local account with a token held in memory only. It is opened for one move
/// and closed again, which shuts the core down and releases the database.
///
/// Only one may be open, and never in local mode: there the main dispatcher
/// holds the database's lock, so opening fails as [openElsewhereCode].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bindings/core_dispatcher.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/ffi_transport.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/storage/token_store.dart';
import '../../auth/data/local_account_repository.dart';
import '../../privacy/data/personal_export_repository.dart';
import 'data_import_repository.dart';

/// The [Failure.code] of a session that cannot open because something else
/// holds this device's database: local mode's own core, another session, or
/// (natively) another copy of Fortuna, or (on the web) another tab.
const openElsewhereCode = 'open-elsewhere';

/// How often the core's export and import jobs are read.
const _coreJobPollInterval = Duration(milliseconds: 250);

abstract interface class LocalCoreSession {
  /// Opens a session on this device's core, or answers why it cannot.
  static Future<Result<LocalCoreSession>> open(Ref ref) =>
      _CoreLocalSession.open(ref);

  /// Whether this device has its local account (UC-07 AF-04).
  Future<Result<bool>> localAccountExists();

  /// Signs in to the local account, for this session only. A wrong name or
  /// password is the core's refusal, in its words.
  Future<Result<void>> unlock({required String name, required String password});

  /// Creates the local account (UC-06's request). Its recovery codes are in
  /// the answer, and only there.
  Future<Result<CreatedLocalAccount>> createLocalAccount({
    required String displayName,
    required String secret,
  });

  /// The local account's personal-data archive: the core's
  /// `POST /api/me/data-export`, then its job until the archive is made.
  Future<Result<PersonalArchive>> exportArchive();

  /// Restores [zip] into the local account in [mode]: the core's
  /// `POST /api/me/data-import` with the archive as base64 `content`, then
  /// its job until it has completed or failed. A `413` is an archive larger
  /// than this device's core accepts, with the core's message.
  Future<Result<ImportOutcome>> importArchive(
    Uint8List zip,
    ArchiveImportMode mode,
  );

  /// Forgets the token, shuts the core down and releases the database. Safe
  /// to call more than once.
  Future<void> close();
}

/// Opens a [LocalCoreSession]. Overridden in tests.
typedef LocalCoreSessionOpener = Future<Result<LocalCoreSession>> Function();

final localCoreSessionOpenerProvider = Provider<LocalCoreSessionOpener>(
  (ref) =>
      () => LocalCoreSession.open(ref),
);

/// Builds the dispatcher beneath a session, over the library at a path: the
/// platform's, as the main one (natively it takes the database's lock file).
/// Overridden in tests.
final localCoreDispatcherFactoryProvider =
    Provider<CoreDispatcher Function(String libraryPath)>(
      (ref) =>
          (libraryPath) => createCoreDispatcher(libraryPath: libraryPath),
    );

/// Whether a session is open, so that only one ever is.
class _OpenSessions {
  bool open = false;
}

final _openSessionsProvider = Provider<_OpenSessions>((ref) => _OpenSessions());

class _CoreLocalSession implements LocalCoreSession {
  _CoreLocalSession._(
    this._dispatcher,
    this._dio,
    this._tokens,
    this._guard,
    this._wait,
  ) : _accounts = HttpLocalAccountRepository.fromDio(_dio);

  final CoreDispatcher _dispatcher;
  final Dio _dio;
  final TokenStore _tokens;
  final _OpenSessions _guard;
  final Future<void> Function(Duration) _wait;
  final LocalAccountRepository _accounts;
  bool _closed = false;

  static Future<Result<LocalCoreSession>> open(Ref ref) async {
    final instance = ref.read(instanceConfigProvider);
    if (instance.mode == AppMode.local) {
      return const Failure(
        message:
            "This device's data is open in local mode. It can be moved only "
            'while the app uses a server.',
        kind: FailureKind.conflict,
        code: openElsewhereCode,
      );
    }

    final guard = ref.read(_openSessionsProvider);
    if (guard.open) {
      return const Failure(
        message: "Another move of this device's data is under way.",
        kind: FailureKind.conflict,
        code: openElsewhereCode,
      );
    }

    final libraryPath = ref.read(coreLibraryProbeProvider).libraryPath;
    if (!instance.offlineAvailable || libraryPath == null) {
      return const Failure(
        message: 'This device cannot keep data of its own here.',
        kind: FailureKind.unavailableOffline,
      );
    }

    guard.open = true;
    final dispatcher = ref.read(localCoreDispatcherFactoryProvider)(
      libraryPath,
    );
    final configuration = coreConfigurationJson(
      ref.read(databasePathResolverProvider)(
        ref.read(appConfigProvider).databasePath,
      ),
    );

    Failure<LocalCoreSession>? refused;
    try {
      final response = await dispatcher.initialize(configuration);
      // 409 is "already initialized": a success, as for the main dispatcher.
      if (response.status >= 400 && response.status != 409) {
        refused = Failure(
          message:
              'The Fortuna core could not be started '
              '(${response.status}).',
          kind: FailureKind.serverError,
        );
      }
    } on CoreUnavailable catch (error) {
      refused = Failure(
        message: coreUnavailableMessage(error),
        kind: error.kind == CoreUnavailableKind.openElsewhere
            ? FailureKind.conflict
            : FailureKind.unavailableOffline,
        code: error.kind == CoreUnavailableKind.openElsewhere
            ? openElsewhereCode
            : null,
      );
    }

    if (refused != null) {
      try {
        await dispatcher.dispose();
      } finally {
        guard.open = false;
      }
      return refused;
    }

    final tokens = InMemoryTokenStore();
    final dio = ApiClientFactory(
      // As the offline dio: nothing leaves the process, and a request that
      // somehow escaped would fail visibly rather than reach a host.
      baseUrl: 'core://fortuna/',
      tokenStore: tokens,
      offlineDispatcher: dispatcher,
    ).create();

    return Success(
      _CoreLocalSession._(
        dispatcher,
        dio,
        tokens,
        guard,
        ref.read(dataMoveWaitProvider),
      ),
    );
  }

  @override
  Future<Result<bool>> localAccountExists() => _accounts.exists();

  @override
  Future<Result<void>> unlock({
    required String name,
    required String password,
  }) async {
    final result = await _accounts.authenticate(
      name: name.trim(),
      secret: password,
    );
    switch (result) {
      case Failure<String>(:final message, :final kind, :final code):
        return Failure(message: message, kind: kind, code: code);
      case Success<String>(:final value):
        await _tokens.write(value);
        return const Success(null);
    }
  }

  @override
  Future<Result<CreatedLocalAccount>> createLocalAccount({
    required String displayName,
    required String secret,
  }) => _accounts.create(displayName: displayName.trim(), secret: secret);

  @override
  Future<Result<PersonalArchive>> exportArchive() async {
    // Read as plain JSON: the core's job carries the archive as
    // `contentBase64`, which the API's contract does not declare.
    try {
      final queued = await _dio.post<Object?>('/api/me/data-export');
      final jobId = _dataOf(queued.data)?['jobId'];
      if (jobId is! String || jobId.isEmpty) {
        return const Failure(
          message: "The core did not start this device's archive.",
          kind: FailureKind.serverError,
        );
      }

      while (true) {
        await _wait(_coreJobPollInterval);
        final read = await _dio.get<Object?>('/api/me/data-export/$jobId');
        final job = _dataOf(read.data);
        switch (job?['status']) {
          case 3:
            final content = job?['contentBase64'];
            if (content is! String) {
              return const Failure(
                message:
                    "The core made this device's archive without its "
                    'content.',
                kind: FailureKind.serverError,
              );
            }
            return Success(
              PersonalArchive(
                bytes: base64Decode(content),
                fileName:
                    (job?['fileName'] as String?) ??
                    'fortuna-personal-data.zip',
                contentType:
                    (job?['contentType'] as String?) ?? 'application/zip',
              ),
            );
          case 4:
            return Failure(
              message:
                  (job?['failureReason'] as String?) ??
                  "This device's archive could not be made.",
              kind: FailureKind.serverError,
            );
          case 1 || 2:
            continue;
          default:
            return const Failure(
              message:
                  "The core reported this device's archive in a state "
                  'this app does not know.',
              kind: FailureKind.serverError,
            );
        }
      }
    } on DioException catch (exception) {
      return failureFromDioException<PersonalArchive>(exception);
    } on FormatException {
      return const Failure(
        message: "The core's archive could not be read.",
        kind: FailureKind.serverError,
      );
    }
  }

  @override
  Future<Result<ImportOutcome>> importArchive(
    Uint8List zip,
    ArchiveImportMode mode,
  ) async {
    try {
      final queued = await _dio.post<Object?>(
        '/api/me/data-import',
        data: {'mode': mode.name, 'content': base64Encode(zip)},
      );
      final jobId = _dataOf(queued.data)?['jobId'];
      if (jobId is! String || jobId.isEmpty) {
        return const Failure(
          message: 'The core did not start the import.',
          kind: FailureKind.serverError,
        );
      }

      while (true) {
        await _wait(_coreJobPollInterval);
        final read = await _dio.get<Object?>('/api/me/data-import/$jobId');
        final job = _dataOf(read.data);
        switch (job?['status']) {
          case 3:
            final counts = job?['counts'];
            return Success(
              ImportOutcome(
                counts: counts is Map
                    ? {
                        for (final entry in counts.entries)
                          if (entry.value is int)
                            '${entry.key}': entry.value as int,
                      }
                    : const {},
              ),
            );
          case 4:
            // Also an import the process stopping interrupted: the core
            // fails it as "interrupted" and does not run it again.
            return Failure(
              message: (job?['reason'] as String?) ?? 'The import failed.',
              kind: FailureKind.invalidInput,
              code: importFailedCode,
            );
          case 1 || 2:
            continue;
          default:
            return const Failure(
              message:
                  'The core reported the import in a state this app '
                  'does not know.',
              kind: FailureKind.serverError,
            );
        }
      }
    } on DioException catch (exception) {
      // A 413 is FORTUNA_STATUS_PAYLOAD_TOO_LARGE: the archive is larger than
      // this device's core accepts. Its message says the limit.
      return failureFromDioException<ImportOutcome>(exception);
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _tokens.clear();
      _dio.close(force: true);
      await _dispatcher.dispose();
    } finally {
      _guard.open = false;
    }
  }

  static Map<String, Object?>? _dataOf(Object? body) {
    final envelope = body is String ? jsonDecode(body) : body;
    if (envelope is! Map) return null;
    final data = envelope['data'];
    return data is Map ? data.cast<String, Object?>() : null;
  }
}
