/// Fakes for moving data between the device and the server (Task 7): the
/// core session, the server's import and export, the save dialog and the
/// local sign-in, all writing into one list of events so a test can prove the
/// order of the steps.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/auth/data/local_account_repository.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/data/local_core_session.dart';
import 'package:fortuna_ui/features/billing/domain/billing_users.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/privacy/data/archive_saver.dart';
import 'package:fortuna_ui/features/privacy/data/personal_export_repository.dart';

/// The bytes of this device's local data, as the core exports them.
final localBytes = Uint8List.fromList([1, 1, 1]);

/// The bytes of the server's data, as the server's archive holds them.
final serverBytes = Uint8List.fromList([2, 2, 2]);

const serverSubject = 'subject-1';

/// The server the rig's device uses (the configured default).
const instanceAddress = 'https://fortuna.example';

const serverSession = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: serverSubject,
);

/// The core's own message for a wrong name or secret.
const coreWrongSecret = 'The account name or secret is incorrect.';

/// The core's local account and data, behind a [LocalCoreSession].
class FakeCore {
  FakeCore(this.events);

  final List<String> events;

  bool accountExists = true;
  String name = 'Ana';
  String secret = 'correct horse';

  /// What the core holds: the archive it would export.
  Uint8List data = localBytes;

  /// Set to refuse every open (another copy holds the database).
  Failure<LocalCoreSession>? openRefusal;

  /// Set to refuse an open while another session is open, as the web core's
  /// lock and the native single-session guard do.
  bool oneSessionAtATime = false;

  /// Set to hold "does a local account exist" until it completes.
  Future<void>? existsHold;

  /// What an import answers; by default the import completes.
  Result<ImportOutcome> importResult = const Success(ImportOutcome());

  int opens = 0;
  int openSessions = 0;
  final List<ArchiveImportMode> imports = [];

  /// What erasing the local account answers; by default it is erased.
  Result<void> erasure = const Success(null);

  /// The copy the core holds, opened with [copyKey]: `null` when it holds
  /// none (`409 not-a-replica`).
  ReplicaState? copy;
  String? copyKey;

  /// What opening the copy answers instead, when set.
  Failure<ReplicaState>? openReplicaFailure;

  /// What the core holds with no copy and no local account, as its vacancy
  /// says it (`keptData`, `leftovers`); `null` when it holds nothing else.
  CoreVacancy? holds;

  /// What asking the vacancy answers instead, when set.
  Failure<CoreVacancy>? vacancyFailure;

  /// What the next askings of the vacancy answer, in order, before
  /// [vacancy] does again: a core that changed in between.
  final List<CoreVacancy> vacancyAnswers = [];

  /// What forgetting answers instead, when set.
  Failure<void>? forgetFailure;

  /// How many times `forget` cleared something.
  int forgets = 0;

  /// What `GET /api/replica/vacancy` answers, in the core's precedence.
  CoreVacancy get vacancy => copy != null
      ? CoreVacancy.replica
      : accountExists
      ? CoreVacancy.localAccount
      : holds ?? CoreVacancy.vacant;

  /// What a start answers; by default the copy is made.
  Result<ImportOutcome> startResult = const Success(ImportOutcome());

  /// Each start's request, as the core got it.
  final List<
    ({
      String serverAddress,
      String subject,
      String deviceKey,
      PersonalArchive archive,
    })
  >
  starts = [];

  /// Set to hold a start until it completes.
  Future<void>? startHold;

  Future<Result<LocalCoreSession>> open() async {
    opens++;
    events.add('core.open');
    final refusal = openRefusal;
    if (refusal != null) return refusal;
    if (oneSessionAtATime && openSessions > 0) {
      events.add('core.open refused');
      return const Failure(
        message: "Another move of this device's data is under way.",
        kind: FailureKind.conflict,
        code: openElsewhereCode,
      );
    }
    openSessions++;
    return Success(_FakeCoreSession(this));
  }
}

class _FakeCoreSession implements LocalCoreSession {
  _FakeCoreSession(this.core);

  final FakeCore core;
  bool _unlocked = false;
  bool _closed = false;

  @override
  Future<Result<bool>> localAccountExists() async {
    core.events.add('core.exists');
    await core.existsHold;
    return Success(core.accountExists);
  }

  @override
  Future<Result<void>> unlock({
    required String name,
    required String password,
  }) async {
    core.events.add('core.unlock');
    if (!core.accountExists || name != core.name || password != core.secret) {
      return const Failure(
        message: coreWrongSecret,
        kind: FailureKind.unauthenticated,
      );
    }
    _unlocked = true;
    return const Success(null);
  }

  @override
  Future<Result<CreatedLocalAccount>> createLocalAccount({
    required String displayName,
    required String secret,
  }) async {
    core.events.add('core.create');
    core
      ..accountExists = true
      ..name = displayName
      ..secret = secret
      ..data = Uint8List(0);
    return Success(
      CreatedLocalAccount(
        displayName: displayName,
        recoveryCodes: const ['AAAA-BBBB', 'CCCC-DDDD'],
      ),
    );
  }

  @override
  Future<Result<PersonalArchive>> exportArchive() async {
    core.events.add('core.export');
    if (!_unlocked) {
      return const Failure(
        message: 'Not signed in to the core.',
        kind: FailureKind.unauthenticated,
      );
    }
    return Success(
      PersonalArchive(
        bytes: core.data,
        fileName: 'fortuna-personal-data.zip',
        contentType: 'application/zip',
      ),
    );
  }

  @override
  Future<Result<ImportOutcome>> importArchive(
    Uint8List zip,
    ArchiveImportMode mode,
  ) async {
    core.events.add('core.import:${mode.name}');
    if (!_unlocked) {
      return const Failure(
        message: 'Not signed in to the core.',
        kind: FailureKind.unauthenticated,
      );
    }
    core.imports.add(mode);
    final result = core.importResult;
    if (result is Success<ImportOutcome>) core.data = zip;
    return result;
  }

  @override
  Future<Result<void>> eraseLocalAccount() async {
    core.events.add('core.erase');
    if (!_unlocked) {
      return const Failure(
        message: 'Not signed in to the core.',
        kind: FailureKind.unauthenticated,
      );
    }
    final result = core.erasure;
    if (result is Success<void>) {
      core
        ..accountExists = false
        ..data = Uint8List(0);
    }
    return result;
  }

  @override
  Future<Result<ReplicaState>> openReplica(String deviceKey) async {
    core.events.add('core.replicaOpen');
    final refused = core.openReplicaFailure;
    if (refused != null) return refused;
    final copy = core.copy;
    if (copy == null) {
      return const Failure(
        message: 'This core holds no local copy.',
        kind: FailureKind.conflict,
        code: notAReplicaCode,
      );
    }
    if (deviceKey != core.copyKey) {
      return const Failure(
        message: 'The device key is not this copy\'s.',
        kind: FailureKind.unauthenticated,
      );
    }
    return Success(copy);
  }

  @override
  Future<Result<CoreVacancy>> replicaVacancy() async {
    core.events.add('core.vacancy');
    final refused = core.vacancyFailure;
    if (refused != null) return refused;
    if (core.vacancyAnswers.isNotEmpty) {
      return Success(core.vacancyAnswers.removeAt(0));
    }
    return Success(core.vacancy);
  }

  @override
  Future<Result<void>> forgetReplica() async {
    core.events.add('core.forget');
    final refused = core.forgetFailure;
    if (refused != null) return refused;
    switch (core.vacancy) {
      case CoreVacancy.replica:
        core
          ..copy = null
          ..copyKey = null;
      case CoreVacancy.leftovers:
        core.holds = null;
      // Kept data, a local account or nothing: not the core's to forget.
      case CoreVacancy.keptData ||
          CoreVacancy.localAccount ||
          CoreVacancy.vacant:
        return const Failure(
          message: 'This core holds no local copy.',
          kind: FailureKind.conflict,
          code: notAReplicaCode,
        );
    }
    core.forgets++;
    return const Success(null);
  }

  @override
  Future<Result<ImportOutcome>> startReplica({
    required String serverAddress,
    required String subject,
    required String deviceKey,
    required PersonalArchive archive,
  }) async {
    core.events.add('core.replicaStart');
    // As the core does: a start only in a core whose vacancy is vacant. A
    // refused start takes nothing, so it is not among [FakeCore.starts].
    if (core.vacancy != CoreVacancy.vacant) {
      return const Failure(
        message: 'A local copy starts only in an empty core.',
        kind: FailureKind.conflict,
        code: coreNotEmptyCode,
      );
    }
    core.starts.add((
      serverAddress: serverAddress,
      subject: subject,
      deviceKey: deviceKey,
      archive: archive,
    ));
    await core.startHold;
    final result = core.startResult;
    if (result is Success<ImportOutcome>) {
      core
        ..copyKey = deviceKey
        ..copy = ReplicaState(
          serverAddress: serverAddress,
          subject: subject,
          cursor: 'c1',
          pending: 0,
          conflicts: 0,
          missingAttachments: 0,
        );
    }
    return result;
  }

  @override
  Future<Result<void>> endReplica() async {
    core.events.add('core.replicaEnd');
    core
      ..copy = null
      ..copyKey = null;
    return const Success(null);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    core.openSessions--;
    core.events.add('core.close');
  }
}

/// The server's `POST /api/me/data-import` and its job.
class FakeServerImports implements DataImportRepository {
  FakeServerImports(this.events);

  final List<String> events;
  Result<ImportOutcome> result = const Success(ImportOutcome());
  final List<(Uint8List, ArchiveImportMode)> received = [];

  /// The id the server gives the job it accepts.
  String jobId = 'job-1';

  /// What a read of a job by id answers.
  Result<ImportJobState> job = const Success(ImportJobState.running);
  final List<String> jobsRead = [];

  /// Set to hold the import running until it completes.
  Future<void>? hold;

  @override
  Future<Result<ImportOutcome>> importArchive(
    Uint8List zip,
    ArchiveImportMode mode, {
    Future<void> Function(String jobId)? onQueued,
  }) async {
    events.add('server.import:${mode.name}');
    received.add((zip, mode));
    final accepted = switch (result) {
      Success() => true,
      Failure(:final code) =>
        code == importOutcomeUnknownCode || code == importFailedCode,
    };
    if (accepted) await onQueued?.call(jobId);
    await hold;
    return result;
  }

  @override
  Future<Result<ImportJobState>> readJob(String jobId) async {
    jobsRead.add(jobId);
    return job;
  }
}

/// The server's personal-data export (UC-43's flow).
class FakeServerExports implements PersonalExportRepository {
  FakeServerExports(this.events);

  final List<String> events;
  Result<PersonalExport> requested = const Success(
    PersonalExport(
      jobId: 'export-1',
      status: PersonalExportStatus.pending,
      progress: 0,
    ),
  );

  @override
  Future<Result<PersonalExport>> request() async {
    events.add('server.export');
    return requested;
  }

  /// Whether the archive is never made: every read says it is running.
  bool neverFinishes = false;
  int reads = 0;

  @override
  Future<Result<PersonalExport>> read(String jobId) async {
    reads++;
    return Success(
      PersonalExport(
        jobId: jobId,
        status: neverFinishes
            ? PersonalExportStatus.running
            : PersonalExportStatus.completed,
        progress: 100,
        fileName: 'fortuna-personal-data.zip',
        contentType: 'application/zip',
      ),
    );
  }

  @override
  Future<Result<PersonalArchive>> download(PersonalExport export) async {
    events.add('server.download');
    return Success(
      PersonalArchive(
        bytes: serverBytes,
        fileName: export.fileName ?? 'fortuna-personal-data.zip',
        contentType: 'application/zip',
      ),
    );
  }
}

/// The platform's save dialog.
class FakeSaver implements ArchiveSaver {
  FakeSaver(this.events);

  final List<String> events;

  /// Whether the user closes the dialog instead of saving.
  bool closes = false;
  final List<PersonalArchive> saved = [];

  /// Set to hold the dialog open until it completes.
  Future<void>? hold;

  @override
  Future<Result<String>> save(PersonalArchive archive) async {
    events.add('save:${archive.bytes.first}');
    await hold;
    if (closes) {
      return const Failure(
        message: 'Nothing was saved.',
        kind: FailureKind.invalidInput,
      );
    }
    saved.add(archive);
    return Success('/home/ana/${archive.fileName}');
  }
}

/// The local account as the main dispatcher reaches it once the device is in
/// local mode: what the local sign-in calls.
class FakeLocalAccounts implements LocalAccountRepository {
  FakeLocalAccounts(this.events, this.core);

  final List<String> events;
  final FakeCore core;

  /// How many sign-ins find the core still held (the web worker letting its
  /// lock go).
  int unavailableTimes = 0;

  @override
  Future<Result<String>> authenticate({
    required String name,
    required String secret,
  }) async {
    events.add('localSignIn');
    if (unavailableTimes > 0) {
      unavailableTimes--;
      return const Failure(
        message: 'Fortuna is open in another tab.',
        kind: FailureKind.unavailableOffline,
      );
    }
    return name == core.name && secret == core.secret
        ? const Success('core-token')
        : const Failure(
            message: coreWrongSecret,
            kind: FailureKind.unauthenticated,
          );
  }

  @override
  Future<Result<bool>> exists() async => Success(core.accountExists);

  @override
  Future<Result<CreatedLocalAccount>> create({
    required String displayName,
    required String secret,
  }) => throw UnimplementedError();

  @override
  Future<Result<RecoveredLocalAccount>> recover({
    required String name,
    required String recoveryCode,
    required String newSecret,
  }) => throw UnimplementedError();

  @override
  Future<Result<CreatedLocalAccount>> regenerateRecoveryCodes({
    required String secret,
  }) => throw UnimplementedError();
}

class FakeBilling implements BillingRepository {
  int reads = 0;
  Result<SubscriptionStatus> status = const Success(
    SubscriptionStatus(
      admitsServer: true,
      holdsData: true,
      cancelsAtPeriodEnd: false,
      connections: 0,
      attachmentBytes: 0,
    ),
  );

  /// Set to hold the subscription's read until it completes.
  Future<void>? hold;

  @override
  Future<Result<SubscriptionStatus>> subscription() async {
    reads++;
    await hold;
    return status;
  }

  @override
  Future<Result<ServerOffer>> offer() => throw UnimplementedError();

  @override
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();

  @override
  Future<Result<PlanChange>> changePlan(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();

  @override
  Future<Result<DateTime>> cancel() => throw UnimplementedError();

  @override
  Future<Result<Uri>> customerArea() => throw UnimplementedError();

  @override
  Future<Result<PagedList<UserSummary>>> users({int page = 1}) =>
      throw UnimplementedError();

  @override
  Future<Result<void>> grant(String userId, PlanId plan, DateTime? until) =>
      throw UnimplementedError();

  @override
  Future<Result<DateTime?>> removeGrant(String userId) =>
      throw UnimplementedError();
}

class _Session extends SessionController {
  _Session(this.initial, this.rig);

  final SessionState initial;
  final DataMoveRig rig;

  @override
  SessionState build() => initial;

  @override
  Future<SignOutOutcome> signOut() async {
    final refusal = rig.signOutRefusal;
    if (refusal != null) return refusal;
    return super.signOut();
  }

  void become(SessionState next) => state = next;
}

/// The main dispatcher, which only local mode builds. Never called here: the
/// local sign-in goes through [FakeLocalAccounts].
class IdleDispatcher implements CoreDispatcher {
  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<void> dispose() async {}
}

/// Everything a data move touches, faked, on a device signed in to the server.
class DataMoveRig {
  DataMoveRig({
    SessionState session = serverSession,
    bool realCoreSession = false,
    String? libraryPath,
    CoreDispatcher Function(String libraryPath)? dispatcherFactory,
    bool saveUnconfirmed = false,
    List<Override> extraOverrides = const [],
  }) {
    core = FakeCore(events);
    serverImports = FakeServerImports(events);
    serverExports = FakeServerExports(events);
    saver = FakeSaver(events);
    localAccounts = FakeLocalAccounts(events, core);
    overrides = [
      sessionProvider.overrideWith(() => _Session(session, this)),
      archiveSaveUnconfirmedProvider.overrideWithValue(saveUnconfirmed),
      tokenStoreProvider.overrideWithValue(tokens),
      preferencesStoreProvider.overrideWithValue(preferences),
      billingRepositoryProvider.overrideWithValue(billing),
      if (!realCoreSession)
        localCoreSessionOpenerProvider.overrideWithValue(core.open),
      if (dispatcherFactory != null)
        localCoreDispatcherFactoryProvider.overrideWithValue(dispatcherFactory),
      dataImportRepositoryProvider.overrideWithValue(serverImports),
      personalExportRepositoryProvider.overrideWithValue(serverExports),
      platformArchiveSaverProvider.overrideWithValue(saver),
      localAccountRepositoryProvider.overrideWithValue(localAccounts),
      dataMoveWaitProvider.overrideWithValue((_) async {}),
      clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 20, 10)),
      coreDispatcherProvider.overrideWith((ref) {
        final instance = ref.watch(instanceConfigProvider);
        if (instance.mode == AppMode.local) return dispatcher;
        // A local copy's own core, where a test gives one.
        return instance.holdsLocalCopy ? copyCore : null;
      }),
      coreLibraryProbeProvider.overrideWithValue(
        FixedCoreLibraryProbe(
          CoreLibraryAvailability.available,
          libraryPath: libraryPath,
        ),
      ),
      appConfigProvider.overrideWithValue(
        AppConfig(
          apiBaseUrl: instanceAddress,
          googleClientId: '',
          transport: Transport.http,
          databasePath: '',
        ),
      ),
      ...extraOverrides,
    ];
    container = ProviderContainer(overrides: overrides);
    // Every step a test asserts the order of, in one list.
    container
      ..listen(instanceConfigProvider, (previous, next) {
        if (previous?.mode != next.mode) events.add('mode:${next.mode.name}');
      })
      ..listen(sessionProvider, (previous, next) {
        events.add(switch (next) {
          SignedOut() => 'signedOut',
          SignedIn(:final mode) => 'signedIn:${mode.name}',
          _ => 'session:${next.runtimeType}',
        });
      })
      ..listen(dataMoveControllerProvider, (_, _) {});
  }

  final events = <String>[];
  final tokens = InMemoryTokenStore();
  final preferences = InMemoryPreferencesStore();
  final billing = FakeBilling();
  final dispatcher = IdleDispatcher();

  /// The main dispatcher while the device holds a local copy; none unless a
  /// test sets one.
  CoreDispatcher? copyCore;
  late final FakeCore core;
  late final FakeServerImports serverImports;
  late final FakeServerExports serverExports;
  late final FakeSaver saver;
  late final FakeLocalAccounts localAccounts;
  late final List<Override> overrides;
  late final ProviderContainer container;

  /// Set to make signing out fail.
  SignOutFailed? signOutRefusal;

  /// Another session, as a sign-out and a sign-in elsewhere in the app leave
  /// it.
  void becomeSession(SessionState next) =>
      (container.read(sessionProvider.notifier) as _Session).become(next);

  DataMoveController get controller =>
      container.read(dataMoveControllerProvider.notifier);

  DataMoveState get state => container.read(dataMoveControllerProvider);

  AppMode get mode => container.read(instanceConfigProvider).mode;

  SessionState get session => container.read(sessionProvider);

  /// The server accounts whose question is answered on this device.
  Future<Set<String>> get settled => settledOn(instanceAddress);

  /// The server accounts whose question is answered here, on [address].
  Future<Set<String>> settledOn(String address) =>
      localDataSettledSubjects(preferences, address);

  /// The server imports a move up started and has not seen end, by subject.
  Future<Map<String, String>> get pendingImports => pendingOn(instanceAddress);

  /// The same, on [address].
  Future<Map<String, String>> pendingOn(String address) =>
      pendingDataImports(preferences, address);

  /// Stores [jobId] as [subject]'s import in flight, as a move up does.
  Future<void> rememberPendingImport(
    String subject,
    String jobId, {
    String address = instanceAddress,
  }) => rememberPendingDataImport(preferences, address, subject, jobId);

  /// Records the question answered for [subject], as a move does.
  Future<void> settle(String subject, {String address = instanceAddress}) =>
      settleLocalDataFor(preferences, address, subject);

  /// Lets the move run until [reached] holds, or fails the test.
  Future<void> until(bool Function(DataMoveState state) reached) async {
    for (var turn = 0; turn < 200 && !reached(state); turn++) {
      await Future<void>.delayed(Duration.zero);
    }
    if (!reached(state)) {
      throw StateError('The move stopped at $state, in $events.');
    }
  }
}

/// A gate a fake holds shut until the test opens it.
class Gate {
  final _opened = Completer<void>();

  Future<void> get future => _opened.future;

  void open() => _opened.complete();
}
