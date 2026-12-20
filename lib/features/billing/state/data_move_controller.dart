/// Moving a person's data between this device and Fortuna's server
/// (FR-BL-14 … FR-BL-17, UC-50 step 5 and AF-02/03/05/06, UC-53).
///
/// Four moves, each whole (BR-46):
///
/// - **up** — this device's local data into an empty server account;
/// - **join** — before using a server account that holds data, this device's
///   own data is saved as an archive where the user chooses;
/// - **down** — the server's data into this device, which then works in local
///   mode;
/// - **this device's copy** — on subscribing again, the server's data is
///   replaced by this device's.
///
/// The one rule every move keeps: **nothing is replaced before what it
/// replaces is saved** where the user chose, and a save the user closes
/// changes nothing. A `replace` into the core comes after the device's own
/// archive is saved; a `replace` on the server after the server's archive is.
///
/// The core is reached through a short-lived [LocalCoreSession], never the
/// main dispatcher: the server session and the local data never share a
/// transport. A session is closed — the core shut down and the database
/// released — before the device is switched to local mode, whose own core
/// takes the database.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/time/clock.dart';
import '../../auth/data/local_account_repository.dart';
import '../../auth/state/local_sign_in_controller.dart';
import '../../privacy/data/archive_saver.dart';
import '../../privacy/data/personal_export_repository.dart';
import '../data/billing_repository.dart';
import '../data/data_import_repository.dart';
import '../data/local_core_session.dart';
import '../domain/subscription.dart';

/// Which move.
enum DataMoveKind {
  /// FR-BL-14: this device's data up to an empty server account.
  moveUp,

  /// FR-BL-15: this device's data saved before using a server account that
  /// holds data.
  join,

  /// FR-BL-16: the server's data into this device, in local mode.
  takeDown,

  /// FR-BL-17: the server's data replaced by this device's.
  replaceServer,
}

/// Where a move has got to, for the progress screen.
enum DataMoveStep {
  checking("Checking this device's data…"),
  unlocking("Signing in to this device's account…"),
  creatingAccount("Creating this device's account…"),
  exportingDevice("Making an archive of this device's data…"),
  savingDevice("Saving this device's data…"),
  downloadingServer('Getting your data from the server…'),
  savingServer("Saving the server's data…"),
  uploading('Importing your data on the server…'),
  importingDevice('Importing your data on this device…'),
  switchingToDevice('Switching this device to local mode…');

  const DataMoveStep(this.label);

  final String label;
}

@immutable
sealed class DataMoveState {
  const DataMoveState();

  /// The move this state belongs to; `null` when nothing is under way.
  DataMoveKind? get kind;
}

/// Nothing offered and nothing under way.
final class DataMoveIdle extends DataMoveState {
  const DataMoveIdle();

  @override
  DataMoveKind? get kind => null;
}

/// A move is offered after subscribing (UC-50 step 5, AF-03), captured when
/// the subscription was confirmed.
final class DataMoveOffered extends DataMoveState {
  const DataMoveOffered(this.kind);

  @override
  final DataMoveKind kind;
}

/// The local account's name and password are needed: to unlock it, or (for
/// [createsAccount]) to create it (UC-06). [error] is the last refusal, in the
/// core's words; the user may try again.
final class DataMoveNeedsCredentials extends DataMoveState {
  const DataMoveNeedsCredentials(
    this.kind, {
    this.createsAccount = false,
    this.error,
  });

  @override
  final DataMoveKind kind;
  final bool createsAccount;
  final String? error;
}

final class DataMoveWorking extends DataMoveState {
  const DataMoveWorking(this.kind, this.step);

  @override
  final DataMoveKind kind;
  final DataMoveStep step;
}

/// The device's new local account's recovery codes, shown once (UC-06 step
/// 5) before anything else is done with it.
final class DataMoveCodesShown extends DataMoveState {
  const DataMoveCodesShown(this.kind, this.account);

  @override
  final DataMoveKind kind;
  final CreatedLocalAccount account;
}

/// The move is complete. [message] says what is left to do, if anything.
final class DataMoveDone extends DataMoveState {
  const DataMoveDone(this.kind, {this.message});

  @override
  final DataMoveKind kind;
  final String? message;
}

/// The user closed a save (or the platform refused the place): nothing was
/// replaced, and the move is still offered (UC-53 AF-02).
final class DataMoveNothingChanged extends DataMoveState {
  const DataMoveNothingChanged(this.kind, this.reason);

  @override
  final DataMoveKind kind;
  final String reason;
}

/// The move stopped, with the reason; each side holds what it held.
final class DataMoveFailed extends DataMoveState {
  const DataMoveFailed(this.kind, this.reason);

  @override
  final DataMoveKind kind;
  final String reason;
}

const _needsServerSession =
    "Sign in to your account on Fortuna's server to move your data.";

/// How often the server's export is read while it is made.
const _serverExportPollInterval = Duration(seconds: 3);

final dataMoveControllerProvider =
    NotifierProvider<DataMoveController, DataMoveState>(DataMoveController.new);

/// Whether this device's own data must be saved before the server account
/// signed in is used (FR-BL-15, UC-50 AF-02): signed in to a server (Heimdall)
/// whose copy holds data, a local account on this device, and the question
/// not yet answered here for this subject.
///
/// Read again whenever the session changes, so it is asked after every
/// sign-in and restored session; `false` whenever it cannot be known (a
/// server that takes no payments, a core that cannot be opened).
final localDataQuestionProvider = FutureProvider<bool>((ref) async {
  final session = ref.watch(sessionProvider);
  if (session is! SignedIn || session.mode == AppMode.local) return false;
  final instance = ref.watch(instanceConfigProvider);
  if (instance.mode == AppMode.local || !instance.offlineAvailable) {
    return false;
  }

  final settled = await ref
      .read(preferencesStoreProvider)
      .read(PreferenceKey.localDataSettledFor);
  if (settled == session.subjectReference) return false;

  final subscription = await ref.read(billingRepositoryProvider).subscription();
  if (subscription.valueOrNull?.holdsData != true) return false;

  return await _localAccountExists(ref.read(localCoreSessionOpenerProvider)) ??
      false;
});

/// Whether this device has a local account, or `null` when the core cannot
/// say. The session is closed again before this answers.
Future<bool?> _localAccountExists(LocalCoreSessionOpener open) async {
  final opened = await open();
  if (opened is! Success<LocalCoreSession>) return null;
  final session = opened.value;
  try {
    return (await session.localAccountExists()).valueOrNull;
  } finally {
    await session.close();
  }
}

class DataMoveController extends Notifier<DataMoveState> {
  /// The session open across the recovery codes (UC-53 step 3); otherwise
  /// every session is closed before a step returns.
  LocalCoreSession? _session;

  /// The server's archive, held between creating the local account and
  /// importing it.
  PersonalArchive? _serverArchive;

  /// The name and password the user gave, held only while the take-down
  /// waits on the recovery codes, to sign in locally afterwards.
  ({String name, String password})? _credentials;

  /// The subject whose server archive is already saved in this move
  /// (FR-BL-17), so that a wrong password does not ask for it again.
  String? _serverArchiveSavedFor;

  /// The server subject the offer or the move belongs to.
  String? _subject;

  bool _busy = false;

  @override
  DataMoveState build() {
    ref.onDispose(() {
      unawaited(_closeSession());
      _forget();
    });
    // An offer or a question belongs to the account it was made for: another
    // sign-in (or a sign-out) withdraws it. A move under way changes the
    // session itself, and the recovery codes are shown once, whatever
    // happens: neither is withdrawn.
    ref.listen(sessionProvider, (previous, next) {
      if (_busy || state is DataMoveCodesShown || state is DataMoveIdle) {
        return;
      }
      if (_serverSubject() != _subject) _withdraw();
    });
    return const DataMoveIdle();
  }

  /// Hands over from a confirmed subscription (UC-50 step 5, AF-03): captures
  /// what the offer needs now, since the subscription's own state does not
  /// outlive a session change.
  Future<void> offerAfterSubscribing(SubscriptionStatus status) async {
    if (_busy || state is! DataMoveIdle) return;
    final subject = _serverSubject();
    if (subject == null) return;

    final exists = await _localAccountExists(
      ref.read(localCoreSessionOpenerProvider),
    );
    if (!ref.mounted || _busy || state is! DataMoveIdle) return;
    if (exists != true || _serverSubject() != subject) return;

    _subject = subject;
    state = DataMoveOffered(
      status.holdsData ? DataMoveKind.replaceServer : DataMoveKind.moveUp,
    );
  }

  /// Asks for the local account's name and password for [kind]; for a
  /// take-down, after finding whether this device has an account to unlock or
  /// one to create.
  Future<void> prepare(DataMoveKind kind) async {
    if (_busy) return;
    final subject = _serverSubject();
    if (subject == null) {
      state = DataMoveFailed(kind, _needsServerSession);
      return;
    }
    _subject = subject;
    if (kind != DataMoveKind.takeDown) {
      state = DataMoveNeedsCredentials(kind);
      return;
    }

    _busy = true;
    try {
      state = DataMoveWorking(kind, DataMoveStep.checking);
      final session = await _open(kind);
      if (session == null) return;
      final exists = await session.localAccountExists();
      await _closeSession();
      _set(switch (exists) {
        Failure<bool>(:final message) => DataMoveFailed(kind, message),
        Success<bool>(:final value) => DataMoveNeedsCredentials(
          kind,
          createsAccount: !value,
        ),
      });
    } finally {
      _busy = false;
    }
  }

  /// The prompt's answer: runs the move it was asked for.
  Future<void> submit({required String name, required String password}) {
    final current = state;
    if (current is! DataMoveNeedsCredentials || _busy) return Future.value();
    if (name.trim().isEmpty || password.isEmpty) {
      state = DataMoveNeedsCredentials(
        current.kind,
        createsAccount: current.createsAccount,
        error: name.trim().isEmpty
            ? 'Enter the account name.'
            : 'Enter the secret.',
      );
      return Future.value();
    }
    return switch (current.kind) {
      DataMoveKind.moveUp => moveUp(name: name, password: password),
      DataMoveKind.join => saveLocalBeforeJoining(
        name: name,
        password: password,
      ),
      DataMoveKind.takeDown => takeDown(name: name, password: password),
      DataMoveKind.replaceServer => replaceServerWithThisDevice(
        name: name,
        password: password,
      ),
    };
  }

  /// Up (FR-BL-14): unlock → export from the core → upload in `empty` → on
  /// completion, record the question answered. Nothing on the device is
  /// written: a refusal (AF-06) leaves it as it was.
  Future<void> moveUp({required String name, required String password}) =>
      _move(DataMoveKind.moveUp, (subject) async {
        const kind = DataMoveKind.moveUp;
        final device = await _exportDevice(kind, name, password);
        if (device == null) return;

        _set(const DataMoveWorking(kind, DataMoveStep.uploading));
        final imported = await ref
            .read(dataImportRepositoryProvider)
            .importArchive(device.bytes, ArchiveImportMode.empty);
        if (imported case Failure(:final message)) {
          _set(DataMoveFailed(kind, message));
          return;
        }
        await _settle(subject);
        _set(const DataMoveDone(kind));
      });

  /// Join (FR-BL-15): unlock → export → save where the user chooses → record
  /// the question answered. A closed save leaves it asked.
  Future<void> saveLocalBeforeJoining({
    required String name,
    required String password,
  }) => _move(DataMoveKind.join, (subject) async {
    const kind = DataMoveKind.join;
    final device = await _exportDevice(kind, name, password);
    if (device == null) return;

    _set(const DataMoveWorking(kind, DataMoveStep.savingDevice));
    final saved = await _save(device, fromServer: false);
    if (saved case Failure(:final message)) {
      _set(DataMoveNothingChanged(kind, message));
      return;
    }
    await _settle(subject);
    _set(const DataMoveDone(kind));
  });

  /// Down (FR-BL-16, UC-53): download the server's archive → with a local
  /// account, unlock, export and **save** this device's data, then import in
  /// `replace`; without one, create it, show its recovery codes, then import
  /// in `empty` ([confirmCodesKept]) → close the core → sign out of the
  /// server → local mode → sign in locally with the same password.
  ///
  /// Any failure before the switch leaves the device on the server (AF-03);
  /// a closed save changes nothing (AF-02).
  Future<void> takeDown({required String name, required String password}) =>
      _move(DataMoveKind.takeDown, (subject) async {
        const kind = DataMoveKind.takeDown;
        _set(const DataMoveWorking(kind, DataMoveStep.downloadingServer));
        final downloaded = await _downloadServerArchive();
        final PersonalArchive server;
        switch (downloaded) {
          case Failure(:final message):
            _set(DataMoveFailed(kind, message));
            return;
          case Success(:final value):
            server = value;
        }

        _set(const DataMoveWorking(kind, DataMoveStep.checking));
        final session = await _open(kind);
        if (session == null) return;
        final exists = await session.localAccountExists();
        if (exists case Failure(:final message)) {
          _set(DataMoveFailed(kind, message));
          return;
        }

        if (exists.valueOrNull == false) {
          await _createAccountThenShowCodes(session, server, name, password);
          return;
        }

        final device = await _exportDevice(
          kind,
          name,
          password,
          session: session,
        );
        if (device == null) return;

        // AF-01: this device's own data is saved before anything replaces
        // it. A closed dialog stops here, with nothing changed (AF-02).
        _set(const DataMoveWorking(kind, DataMoveStep.savingDevice));
        final saved = await _save(device, fromServer: false);
        if (saved case Failure(:final message)) {
          _set(DataMoveNothingChanged(kind, message));
          return;
        }

        _set(const DataMoveWorking(kind, DataMoveStep.importingDevice));
        final imported = await session.importArchive(
          server.bytes,
          ArchiveImportMode.replace,
        );
        if (imported case Failure(:final message)) {
          // AF-03: the restore is all or nothing, so the core holds what it
          // held; the device stays on the server.
          _set(DataMoveFailed(kind, message));
          return;
        }
        await _switchToDevice(name, password);
      });

  /// UC-53 step 3, after the codes: the user kept them; the server's archive
  /// goes into the new, empty account and the device switches.
  Future<void> confirmCodesKept() async {
    final current = state;
    if (current is! DataMoveCodesShown || _busy) return;
    final session = _session;
    final server = _serverArchive;
    final credentials = _credentials;
    const kind = DataMoveKind.takeDown;
    if (session == null || server == null || credentials == null) {
      _set(const DataMoveFailed(kind, 'The move was interrupted. Try again.'));
      return;
    }

    _busy = true;
    try {
      _set(const DataMoveWorking(kind, DataMoveStep.importingDevice));
      final imported = await session.importArchive(
        server.bytes,
        ArchiveImportMode.empty,
      );
      if (imported case Failure(:final message)) {
        _set(DataMoveFailed(kind, message));
        return;
      }
      await _switchToDevice(credentials.name, credentials.password);
    } finally {
      _busy = false;
      await _closeSession();
      _forget();
    }
  }

  /// This device's copy (FR-BL-17, UC-50 AF-03): download and **save** the
  /// server's archive → unlock, export and upload in `replace`. A closed save
  /// uploads nothing.
  Future<void> replaceServerWithThisDevice({
    required String name,
    required String password,
  }) => _move(DataMoveKind.replaceServer, (subject) async {
    const kind = DataMoveKind.replaceServer;
    if (_serverArchiveSavedFor != subject) {
      _set(const DataMoveWorking(kind, DataMoveStep.downloadingServer));
      final downloaded = await _downloadServerArchive();
      final PersonalArchive server;
      switch (downloaded) {
        case Failure(:final message):
          _set(DataMoveFailed(kind, message));
          return;
        case Success(:final value):
          server = value;
      }

      _set(const DataMoveWorking(kind, DataMoveStep.savingServer));
      final saved = await _save(server, fromServer: true);
      if (saved case Failure(:final message)) {
        _set(DataMoveNothingChanged(kind, message));
        return;
      }
      _serverArchiveSavedFor = subject;
    }

    final device = await _exportDevice(kind, name, password);
    if (device == null) return;

    _set(const DataMoveWorking(kind, DataMoveStep.uploading));
    final imported = await ref
        .read(dataImportRepositoryProvider)
        .importArchive(device.bytes, ArchiveImportMode.replace);
    if (imported case Failure(:final message)) {
      _set(DataMoveFailed(kind, message));
      return;
    }
    _serverArchiveSavedFor = null;
    await _settle(subject);
    _set(const DataMoveDone(kind));
  });

  /// UC-50 AF-05: the user starts with an empty server. This device's data
  /// stays where it is, unused; the question is answered for this account.
  Future<void> startEmpty() async {
    if (_busy) return;
    final subject = _serverSubject();
    if (subject != null) await _settle(subject);
    if (!ref.mounted) return;
    _forget();
    state = const DataMoveIdle();
  }

  /// UC-50 AF-03: the server's copy is kept. Nothing moves.
  void keepServerCopy() => dismiss();

  /// Back to this device's own data (FR-BL-15's alternative, UC-50 AF-06):
  /// the server session ends first — its token must never reach the core —
  /// then the device returns to local mode, whose sign-in follows. Answers
  /// whether it did.
  Future<bool> goBackToLocalMode() async {
    if (_busy) return false;
    final kind = state.kind ?? DataMoveKind.join;
    _busy = true;
    try {
      await _closeSession();
      final signedOut = await ref.read(sessionProvider.notifier).signOut();
      if (!ref.mounted) return false;
      if (signedOut is SignOutFailed) {
        state = DataMoveFailed(kind, signedOut.message);
        return false;
      }
      final switched = await ref
          .read(instanceConfigProvider.notifier)
          .useLocalMode();
      if (!ref.mounted) return false;
      if (!switched) {
        state = DataMoveFailed(
          kind,
          'This device cannot use local mode. Sign in again to use the '
          'server.',
        );
        return false;
      }
      _forget();
      state = const DataMoveIdle();
      return true;
    } finally {
      _busy = false;
    }
  }

  /// Leaves an offer, a prompt or an outcome. The recovery codes are not
  /// left this way: they are shown once.
  void dismiss() {
    if (_busy || state is DataMoveCodesShown) return;
    unawaited(_closeSession());
    _forget();
    state = const DataMoveIdle();
  }

  // ---------------------------------------------------------------------

  Future<void> _move(
    DataMoveKind kind,
    Future<void> Function(String subject) body,
  ) async {
    if (_busy) return;
    final subject = _serverSubject();
    if (subject == null) {
      state = DataMoveFailed(kind, _needsServerSession);
      return;
    }
    if (_subject != subject) _serverArchiveSavedFor = null;
    _subject = subject;
    _busy = true;
    try {
      await body(subject);
    } finally {
      _busy = false;
      // Closed on every path but the recovery codes', which go on from here.
      if (!ref.mounted || state is! DataMoveCodesShown) await _closeSession();
    }
  }

  Future<void> _createAccountThenShowCodes(
    LocalCoreSession session,
    PersonalArchive server,
    String name,
    String password,
  ) async {
    const kind = DataMoveKind.takeDown;
    _set(const DataMoveWorking(kind, DataMoveStep.creatingAccount));
    final created = await session.createLocalAccount(
      displayName: name,
      secret: password,
    );
    switch (created) {
      case Failure(:final message, kind: final failureKind):
        _set(
          failureKind == FailureKind.invalidInput
              ? DataMoveNeedsCredentials(
                  kind,
                  createsAccount: true,
                  error: message,
                )
              : DataMoveFailed(kind, message),
        );
        return;
      case Success(:final value):
        final unlocked = await session.unlock(name: name, password: password);
        if (unlocked case Failure(:final message)) {
          _set(DataMoveFailed(kind, message));
          return;
        }
        _serverArchive = server;
        _credentials = (name: name.trim(), password: password);
        _set(DataMoveCodesShown(kind, value));
    }
  }

  /// Unlocks and exports this device's data. Answers `null` with the state
  /// set: back to the prompt with the core's message for a wrong name or
  /// password (Review Focus 3), a failure otherwise. Unless a [session] is
  /// given (kept open by the caller), the session is closed before this
  /// answers.
  Future<PersonalArchive?> _exportDevice(
    DataMoveKind kind,
    String name,
    String password, {
    LocalCoreSession? session,
  }) async {
    final keepOpen = session != null;
    _set(DataMoveWorking(kind, DataMoveStep.unlocking));
    final core = session ?? await _open(kind);
    if (core == null) return null;

    final unlocked = await core.unlock(name: name, password: password);
    if (unlocked case Failure(:final message, kind: final failureKind)) {
      await _closeSession();
      _set(
        failureKind == FailureKind.unauthenticated ||
                failureKind == FailureKind.invalidInput
            ? DataMoveNeedsCredentials(kind, error: message)
            : DataMoveFailed(kind, message),
      );
      return null;
    }

    _set(DataMoveWorking(kind, DataMoveStep.exportingDevice));
    final exported = await core.exportArchive();
    if (!keepOpen) await _closeSession();
    switch (exported) {
      case Failure(:final message):
        _set(DataMoveFailed(kind, message));
        return null;
      case Success(:final value):
        return value;
    }
  }

  Future<LocalCoreSession?> _open(DataMoveKind kind) async {
    final opened = await ref.read(localCoreSessionOpenerProvider)();
    switch (opened) {
      case Failure(:final message):
        _set(DataMoveFailed(kind, message));
        return null;
      case Success(:final value):
        _session = value;
        return value;
    }
  }

  Future<void> _closeSession() async {
    final session = _session;
    _session = null;
    await session?.close();
  }

  /// The server's archive, as Privacy's export makes it (UC-43's flow).
  Future<Result<PersonalArchive>> _downloadServerArchive() async {
    final exports = ref.read(personalExportRepositoryProvider);
    final wait = ref.read(dataMoveWaitProvider);
    final requested = await exports.request();
    if (requested case Failure(:final message, :final kind)) {
      return Failure(message: message, kind: kind);
    }
    var job = requested.valueOrNull!;
    while (!job.status.isFinished) {
      if (job.status == PersonalExportStatus.unknown) {
        return const Failure(
          message:
              'The server reported its archive in a state this app does '
              'not know.',
          kind: FailureKind.serverError,
        );
      }
      await wait(_serverExportPollInterval);
      final read = await exports.read(job.jobId);
      if (read case Failure(:final message, :final kind)) {
        return Failure(message: message, kind: kind);
      }
      job = read.valueOrNull!;
    }
    if (job.status == PersonalExportStatus.failed) {
      return Failure(
        message: job.failureReason ?? 'The server could not make the archive.',
        kind: FailureKind.serverError,
      );
    }
    return exports.download(job);
  }

  /// Saves [archive] where the user chooses, named for whose data it is.
  Future<Result<String>> _save(
    PersonalArchive archive, {
    required bool fromServer,
  }) {
    final day = ref.now().toUtc().toIso8601String().substring(0, 10);
    return ref
        .read(archiveSaverProvider)
        .save(
          PersonalArchive(
            bytes: archive.bytes,
            fileName: fromServer
                ? 'fortuna-server-data-$day.zip'
                : 'fortuna-this-device-data-$day.zip',
            contentType: archive.contentType,
          ),
        );
  }

  /// The last steps down: the core is closed first, releasing the database
  /// that local mode's own core takes; the server session ends, so its token
  /// never reaches the core; then local mode, and the local sign-in with the
  /// password the user gave.
  Future<void> _switchToDevice(String name, String password) async {
    const kind = DataMoveKind.takeDown;
    _set(const DataMoveWorking(kind, DataMoveStep.switchingToDevice));
    await _closeSession();

    final signedOut = await ref.read(sessionProvider.notifier).signOut();
    if (!ref.mounted) return;
    if (signedOut is SignOutFailed) {
      state = DataMoveFailed(
        kind,
        '${signedOut.message} Your data is now on this device as well.',
      );
      return;
    }

    final switched = await ref
        .read(instanceConfigProvider.notifier)
        .useLocalMode();
    if (!ref.mounted) return;
    if (!switched) {
      state = const DataMoveFailed(
        kind,
        'Your data is on this device, but local mode could not be started.',
      );
      return;
    }

    await ref
        .read(localSignInControllerProvider.notifier)
        .submit(name: name, secret: password);
    if (!ref.mounted) return;
    state = DataMoveDone(
      kind,
      message: ref.read(localSignInControllerProvider) is LocalSignInDone
          ? null
          : "Your data is on this device. Sign in to this device's account "
                'to use it.',
    );
  }

  Future<void> _settle(String subject) async {
    await ref
        .read(preferencesStoreProvider)
        .write(PreferenceKey.localDataSettledFor, subject);
    if (ref.mounted) ref.invalidate(localDataQuestionProvider);
  }

  /// The subject of the server session, or `null` when there is none.
  String? _serverSubject() => switch (ref.read(sessionProvider)) {
    SignedIn(:final mode, :final subjectReference) when mode != AppMode.local =>
      subjectReference,
    _ => null,
  };

  void _withdraw() {
    unawaited(_closeSession());
    _forget();
    state = const DataMoveIdle();
  }

  void _forget() {
    _serverArchive = null;
    _credentials = null;
    _serverArchiveSavedFor = null;
    _subject = null;
  }

  void _set(DataMoveState next) {
    if (ref.mounted) state = next;
  }
}
