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
/// Only one may be open, and never in local mode, where the main dispatcher
/// has this device's core: opening there is refused as [openElsewhereCode]
/// without trying. Were it tried anyway:
///
/// - natively, the lock file keeps *other copies* of Fortuna out, but it is
///   shared within this process (see `acquireDatabaseFileLock`), so a session
///   and the main dispatcher would both get it. The core library is one per
///   process, though, and answers `409` to a second `initialize`: a session
///   that meets it is refused as [openElsewhereCode] too;
/// - on the web, each runs in a worker of its own, and the workers share the
///   Web Lock as two tabs do: the second is refused as [openElsewhereCode].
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
import '../../local_copy/domain/replica.dart';
import '../../privacy/data/personal_export_repository.dart';
import 'data_import_repository.dart';

/// The [Failure.code] of a session that cannot open because something else
/// holds this device's database: local mode's own core, another session, or
/// (natively) another copy of Fortuna, or (on the web) another tab.
const openElsewhereCode = 'open-elsewhere';

/// How often the core's export and import jobs are read.
const _coreJobPollInterval = Duration(milliseconds: 250);

/// How long the core's export or import is read before it is given up on: a
/// retryable failure for the export, an unknown end for the import.
const coreJobTimeout = Duration(minutes: 15);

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

  /// Erases the local account and its data: the core's
  /// `POST /api/me/erasure` with `{confirmation: 'ERASE'}`, signed in through
  /// [unlock].
  Future<Result<void>> eraseLocalAccount();

  /// Opens the local copy the core may hold with [deviceKey] and reads whose
  /// it is (`replica/open`, then `GET /api/replica`). A core without a copy
  /// answers `409` `not-a-replica` ([Failure.code]).
  Future<Result<ReplicaState>> openReplica(String deviceKey);

  /// What this core holds before a start (`GET /api/replica/vacancy`), by
  /// the rule the core's start refuses a core with: a start is accepted
  /// only for [CoreVacancy.vacant]. A start's import still pending or
  /// running answers `409` `core-not-empty` ([Failure.code]).
  Future<Result<CoreVacancy>> replicaVacancy();

  /// Forgets what the core holds that no key or account here opens
  /// (`POST /api/replica/forget`, no token): a copy, as its `end` with
  /// `keep: false, discardPending: true` would, or [CoreVacancy.leftovers].
  /// Kept data, a local account and an empty core answer `409`
  /// `not-a-replica` ([Failure.code]), untouched.
  Future<Result<void>> forgetReplica();

  /// Makes this core a local copy of [subject] on [serverAddress], restored
  /// from the server's [archive] (contract section 4,
  /// [startCoreReplica]).
  Future<Result<ImportOutcome>> startReplica({
    required String serverAddress,
    required String subject,
    required String deviceKey,
    required PersonalArchive archive,
  });

  /// Ends the copy [startReplica] just made, its data erased
  /// (`replica/end` with `keep: false`), with the token the start left.
  Future<Result<void>> endReplica();

  /// Forgets the token, shuts the core down and releases the database. Safe
  /// to call more than once.
  Future<void> close();
}

/// The [Failure.code] of a core that holds no local copy.
const notAReplicaCode = 'not-a-replica';

/// What a core holds before a start (`GET /api/replica/vacancy`), the
/// first that applies.
enum CoreVacancy {
  /// Nothing: no copy, local account, profile, record or copy's work row.
  /// The only answer a start is not refused for.
  vacant,

  /// A local copy (its marker).
  replica,

  /// A local account.
  localAccount,

  /// What a copy kept as local data leaves (`end` with `keep: true`): one
  /// profile and no copy's work row. The local account created next adopts
  /// it, so it is the user's, never discarded from a start.
  keptData,

  /// Data no account here can open: a copy's work rows, or profiles or
  /// records the next local account would not adopt. Forget clears it.
  leftovers;

  /// The core's `holds`, or `null` for a value it does not know.
  static CoreVacancy? fromHolds(Object? holds) => switch (holds) {
    null => vacant,
    'replica' => replica,
    'localAccount' => localAccount,
    'keptData' => keptData,
    'leftovers' => leftovers,
    _ => null,
  };
}

/// The [Failure.code] of a core that refuses a start because it holds data.
const coreNotEmptyCode = 'core-not-empty';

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
    // A copy's core is the app's own while the copy is held (FR-SY-15).
    if (instance.holdsLocalCopy) {
      return const Failure(
        message: "This device's copy of your data is in use by the app.",
        kind: FailureKind.conflict,
        code: openElsewhereCode,
      );
    }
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
    CoreDispatcher? dispatcher;
    try {
      dispatcher = ref.read(localCoreDispatcherFactoryProvider)(libraryPath);
      final configuration = coreConfigurationJson(
        ref.read(databasePathResolverProvider)(
          ref.read(appConfigProvider).databasePath,
        ),
      );

      final refused = await _start(dispatcher, configuration);
      if (refused != null) {
        await _release(dispatcher, refused);
        guard.open = false;
        return refused;
      }
    } on Object catch (error) {
      // Whatever went wrong, the guard is let go: a session that never
      // opened must not keep every later one out.
      try {
        await dispatcher?.dispose();
      } on Object {
        // Already failing; the dispatcher's own state is past saving.
      }
      guard.open = false;
      return Failure(
        message: 'The Fortuna core could not be started: $error',
        kind: FailureKind.unavailableOffline,
      );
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

  /// The core of this process was already started (`409`): by local mode's
  /// own dispatcher, or a session left open.
  static const _alreadyStarted = Failure<LocalCoreSession>(
    message:
        "This device's data is already open in this app. Close what uses it, "
        'then try again.',
    kind: FailureKind.conflict,
    code: openElsewhereCode,
  );

  /// Lets go of a dispatcher whose start was [refused]. A `409` means the
  /// core in this process is someone else's: the worker is stopped without
  /// `fortuna_shutdown`, which would stop theirs.
  static Future<void> _release(
    CoreDispatcher dispatcher,
    Failure<LocalCoreSession> refused,
  ) async {
    if (!identical(refused, _alreadyStarted)) {
      await dispatcher.dispose();
    } else if (dispatcher is AbandonableCoreDispatcher) {
      await (dispatcher as AbandonableCoreDispatcher).abandon();
    }
  }

  /// Initializes the core, answering why it could not, or `null`.
  static Future<Failure<LocalCoreSession>?> _start(
    CoreDispatcher dispatcher,
    String configuration,
  ) async {
    try {
      final response = await dispatcher.initialize(configuration);
      // 409 is "already initialized": the core of this process is already
      // started by someone else — local mode's own dispatcher, or a session
      // left open — so this device's data is open elsewhere.
      if (response.status == 409) return _alreadyStarted;
      if (response.status >= 400) {
        return Failure(
          message:
              'The Fortuna core could not be started '
              '(${response.status}).',
          kind: FailureKind.serverError,
        );
      }
      return null;
    } on CoreUnavailable catch (error) {
      final elsewhere = error.kind == CoreUnavailableKind.openElsewhere;
      return Failure(
        message: coreUnavailableMessage(error),
        kind: elsewhere ? FailureKind.conflict : FailureKind.unavailableOffline,
        code: elsewhere ? openElsewhereCode : null,
      );
    }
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
  Future<Result<PersonalArchive>> exportArchive() =>
      exportCoreArchive(_dio, _wait);

  @override
  Future<Result<void>> eraseLocalAccount() async {
    try {
      await _dio.post<Object?>(
        '/api/me/erasure',
        data: {'confirmation': 'ERASE'},
      );
      return const Success(null);
    } on DioException catch (exception) {
      return failureFromDioException<void>(exception);
    }
  }

  @override
  Future<Result<ReplicaState>> openReplica(String deviceKey) async {
    try {
      final opened = await _dio.post<Object?>(
        '/api/replica/open',
        data: {'deviceKey': deviceKey},
      );
      final token = _dataOf(opened.data)?['token'];
      if (token is! String || token.isEmpty) {
        return const Failure(
          message: "The core did not open this device's copy.",
          kind: FailureKind.serverError,
        );
      }
      await _tokens.write(token);
      final read = _dataOf((await _dio.get<Object?>('/api/replica')).data);
      if (read == null) {
        return const Failure(
          message: "The core did not say whose this device's copy is.",
          kind: FailureKind.serverError,
        );
      }
      return Success(ReplicaState.fromJson(read));
    } on DioException catch (exception) {
      return failureFromDioException<ReplicaState>(exception);
    } on FormatException {
      return const Failure(
        message: "The core's answer could not be read.",
        kind: FailureKind.serverError,
      );
    }
  }

  @override
  Future<Result<CoreVacancy>> replicaVacancy() async {
    try {
      final data = _dataOf(
        (await _dio.get<Object?>('/api/replica/vacancy')).data,
      );
      final vacancy = data == null || !data.containsKey('holds')
          ? null
          : CoreVacancy.fromHolds(data['holds']);
      if (vacancy == null) {
        return const Failure(
          message: 'The core did not say what this device holds.',
          kind: FailureKind.serverError,
        );
      }
      return Success(vacancy);
    } on DioException catch (exception) {
      return failureFromDioException<CoreVacancy>(exception);
    } on FormatException {
      return const Failure(
        message: "The core's answer could not be read.",
        kind: FailureKind.serverError,
      );
    }
  }

  @override
  Future<Result<void>> forgetReplica() async {
    try {
      await _dio.post<Object?>('/api/replica/forget', data: const {});
      return const Success(null);
    } on DioException catch (exception) {
      return failureFromDioException<void>(exception);
    }
  }

  @override
  Future<Result<void>> endReplica() async {
    try {
      await _dio.post<Object?>('/api/replica/end', data: {'keep': false});
      return const Success(null);
    } on DioException catch (exception) {
      return failureFromDioException<void>(exception);
    }
  }

  @override
  Future<Result<ImportOutcome>> startReplica({
    required String serverAddress,
    required String subject,
    required String deviceKey,
    required PersonalArchive archive,
  }) => startCoreReplica(
    _dio,
    _tokens,
    _wait,
    serverAddress: serverAddress,
    subject: subject,
    deviceKey: deviceKey,
    archive: archive,
  );

  @override
  Future<Result<ImportOutcome>> importArchive(
    Uint8List zip,
    ArchiveImportMode mode,
  ) =>
      // Not `async`: only [_queueImport] holds the archive (and its base64
      // copy), and it lets them go once the core has them.
      _queueImport(zip, mode).then(
        (queued) => queued.refused == null
            ? _followCoreImport(_dio, queued.jobId!, _wait)
            : Future.value(queued.refused),
      );

  Future<ImportQueued> _queueImport(
    Uint8List zip,
    ArchiveImportMode mode,
  ) async {
    try {
      final queued = await _dio.post<Object?>(
        '/api/me/data-import',
        data: {'mode': mode.name, 'content': base64Encode(zip)},
      );
      final id = _dataOf(queued.data)?['jobId'];
      if (id is! String || id.isEmpty) {
        return (
          jobId: null,
          refused: const Failure<ImportOutcome>(
            message: 'The core did not start the import.',
            kind: FailureKind.serverError,
          ),
        );
      }
      return (jobId: id, refused: null);
    } on DioException catch (exception) {
      // A 413 is FORTUNA_STATUS_PAYLOAD_TOO_LARGE: the archive is larger than
      // this device's core accepts. Its message says the limit. Nothing was
      // started.
      return (
        jobId: null,
        refused: failureFromDioException<ImportOutcome>(exception),
      );
    } on FormatException {
      return (
        jobId: null,
        refused: const Failure<ImportOutcome>(
          message: "The core's answer to the import could not be read.",
          kind: FailureKind.serverError,
        ),
      );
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
}

/// The local account's personal-data archive, from the core behind
/// [coreDio] (signed in): `POST /api/me/data-export`, then its job, read
/// every 250 ms for at most [coreJobTimeout].
Future<Result<PersonalArchive>> exportCoreArchive(
  Dio coreDio,
  Future<void> Function(Duration) wait,
) async {
  // Read as plain JSON: the core's job carries the archive as
  // `contentBase64`, which the API's contract does not declare.
  try {
    final queued = await coreDio.post<Object?>('/api/me/data-export');
    final jobId = _dataOf(queued.data)?['jobId'];
    if (jobId is! String || jobId.isEmpty) {
      return const Failure(
        message: "The core did not start this device's archive.",
        kind: FailureKind.serverError,
      );
    }

    var waited = Duration.zero;
    while (true) {
      if (waited >= coreJobTimeout) {
        return const Failure(
          message:
              "This device's archive took too long to make. Nothing was "
              'changed; try again.',
          kind: FailureKind.unreachable,
        );
      }
      await wait(_coreJobPollInterval);
      waited += _coreJobPollInterval;
      final read = await coreDio.get<Object?>('/api/me/data-export/$jobId');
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
                  (job?['fileName'] as String?) ?? 'fortuna-personal-data.zip',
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

/// Makes the core behind [coreDio] a local copy of [subject] on
/// [serverAddress], restored from the server's [archive] (contract section
/// 4): `POST /api/replica/start` answers `{jobId, token}`; the token goes
/// into [tokens], the session [coreDio] sends, and the import job is read
/// with it until it has completed or failed.
///
/// A start the core refused is its own [Failure] (`409` `core-not-empty`
/// with the core's words, a `400` or a `413`): nothing was started. A job
/// that failed, or that the core no longer has because it undid the start
/// (`404`), is [importFailedCode]: the core is as it was. A job that cannot
/// be read, or does not finish in [coreJobTimeout], is
/// [importOutcomeUnknownCode].
Future<Result<ImportOutcome>> startCoreReplica(
  Dio coreDio,
  TokenStore tokens,
  Future<void> Function(Duration) wait, {
  required String serverAddress,
  required String subject,
  required String deviceKey,
  required PersonalArchive archive,
}) async {
  final String jobId;
  try {
    final started = await coreDio.post<Object?>(
      '/api/replica/start',
      data: {
        'serverAddress': serverAddress,
        'subject': subject,
        'deviceKey': deviceKey,
        'archive': {
          'fileName': archive.fileName,
          'contentType': archive.contentType,
          'content': base64Encode(archive.bytes),
        },
      },
    );
    final data = _dataOf(started.data);
    final id = data?['jobId'];
    final token = data?['token'];
    if (id is! String || id.isEmpty || token is! String || token.isEmpty) {
      return importOutcomeUnknown(
        'The core did not say how to follow the copy it started.',
      );
    }
    jobId = id;
    await tokens.write(token);
  } on DioException catch (exception) {
    // An answer is a refusal: nothing was started. No answer at all leaves
    // it unknown whether the core started anything.
    if (exception.response == null) {
      return importOutcomeUnknown(
        failureFromDioException<ImportOutcome>(exception).message,
      );
    }
    return failureFromDioException<ImportOutcome>(exception);
  } on FormatException {
    return importOutcomeUnknown("The core's answer could not be read.");
  }
  return _followCoreImport(coreDio, jobId, wait, goneMeansFailed: true);
}

Map<String, Object?>? _dataOf(Object? body) {
  final envelope = body is String ? jsonDecode(body) : body;
  if (envelope is! Map) return null;
  final data = envelope['data'];
  return data is Map ? data.cast<String, Object?>() : null;
}

/// Reads the core's import job [jobId] until it has completed or failed.
///
/// With [goneMeansFailed], a job the core no longer has (`404`) is a failed
/// import ([importFailedCode]): a local copy's start that fails is undone
/// with its job (contract section 4).
Future<Result<ImportOutcome>> _followCoreImport(
  Dio coreDio,
  String jobId,
  Future<void> Function(Duration) wait, {
  bool goneMeansFailed = false,
}) async {
  // Accepted: from here on, a job that cannot be read is an import whose
  // end is unknown, never one that did not happen.
  var waited = Duration.zero;
  while (true) {
    if (waited >= coreJobTimeout) {
      return importOutcomeUnknown(
        'This device took more than 15 minutes to import your data.',
      );
    }
    await wait(_coreJobPollInterval);
    waited += _coreJobPollInterval;
    final Map<String, Object?>? job;
    try {
      job = _dataOf(
        (await coreDio.get<Object?>('/api/me/data-import/$jobId')).data,
      );
    } on DioException catch (exception) {
      final failure = failureFromDioException<ImportOutcome>(exception);
      if (goneMeansFailed && failure.kind == FailureKind.notFound) {
        // The start was undone: the core is as it was before it.
        return Failure(
          message:
              'This device could not take the copy of your data. Nothing '
              'was kept on it; try again.',
          kind: FailureKind.invalidInput,
          code: importFailedCode,
        );
      }
      return importOutcomeUnknown(failure.message);
    } on FormatException {
      return importOutcomeUnknown("The core's answer could not be read.");
    }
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
        // Also an import the process stopping interrupted: the core fails
        // it as "interrupted" and does not run it again.
        return Failure(
          message: (job?['reason'] as String?) ?? 'The import failed.',
          kind: FailureKind.invalidInput,
          code: importFailedCode,
        );
      case 1 || 2:
        continue;
      default:
        return importOutcomeUnknown(
          'The core reported the import in a state this app does not know.',
        );
    }
  }
}
