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
/// replaces is saved** where the user chose, and a save the user closes — or,
/// on the web, does not confirm — changes nothing. A `replace` into the core
/// comes after the device's own archive is saved; a `replace` on the server
/// after the server's archive is. Just before each `replace`, and before the
/// question is recorded as answered, the server account and the instance are
/// checked again: a move begun for one account never writes into another.
///
/// The core is reached through a short-lived [LocalCoreSession], never the
/// main dispatcher: the server session and the local data never share a
/// transport. A session is closed — its core shut down — before the device
/// is switched to local mode, whose own core then starts: the core is one per
/// process natively, and on the web the session's worker lets the Web Lock
/// go as it stops.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/time/clock.dart';
import '../../../core/web/storage_safety.dart';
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
  switchingToDevice('Switching this device to local mode…'),
  returningToDevice('Returning this device to local mode…');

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

/// This device's copy is offered after subscribing again (UC-50 AF-03),
/// captured when the subscription was confirmed.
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
/// 5) before anything else is done with it. The move waits on
/// [DataMoveController.confirmCodesKept]; leaving moves nothing.
final class DataMoveCodesShown extends DataMoveState {
  const DataMoveCodesShown(this.kind, this.account);

  @override
  final DataMoveKind kind;
  final CreatedLocalAccount account;
}

/// On the web a save is a download the browser reports nothing about: the
/// user confirms they have [fileName] before the move goes on
/// ([DataMoveController.confirmSaved]); declining or leaving changes nothing.
final class DataMoveConfirmSave extends DataMoveState {
  const DataMoveConfirmSave(this.kind, this.fileName);

  @override
  final DataMoveKind kind;
  final String fileName;
}

/// The move is complete. [message] says what is left to do, if anything.
final class DataMoveDone extends DataMoveState {
  const DataMoveDone(this.kind, {this.message});

  @override
  final DataMoveKind kind;
  final String? message;
}

/// The move stopped before replacing anything — a closed or unconfirmed
/// save, or the account changed under it: the offer stays (UC-53 AF-02).
final class DataMoveNothingChanged extends DataMoveState {
  const DataMoveNothingChanged(this.kind, this.reason);

  @override
  final DataMoveKind kind;
  final String reason;
}

/// The move stopped, with the reason. When [outcomeUnknown], a `replace` was
/// sent and its end could not be learnt: the archive saved before it is what
/// the user keeps.
final class DataMoveFailed extends DataMoveState {
  const DataMoveFailed(this.kind, this.reason, {this.outcomeUnknown = false});

  @override
  final DataMoveKind kind;
  final String reason;
  final bool outcomeUnknown;
}

/// A move up that failed returned the device to local mode, with its data as
/// it was (Review Focus 3, UC-50 AF-06). The bytes are those of an
/// `attachment-quota` refusal (UC-52 AF-05), when it was one.
final class DataMoveReturnedToLocal extends DataMoveState {
  const DataMoveReturnedToLocal(
    this.reason, {
    this.storedBytes,
    this.allowedBytes,
  });

  @override
  DataMoveKind get kind => DataMoveKind.moveUp;
  final String reason;
  final int? storedBytes;
  final int? allowedBytes;
}

/// Taking the data down put the server's data into the core, and the switch
/// to local mode then failed: the data is on this device, which is not in
/// local mode yet.
final class DataMoveReplacedNotSwitched extends DataMoveState {
  const DataMoveReplacedNotSwitched(this.reason);

  @override
  DataMoveKind get kind => DataMoveKind.takeDown;
  final String reason;
}

/// What this device's own data asks of the server account signed in.
enum LocalDataDecisionKind {
  /// Nothing: no question, no offer.
  none,

  /// FR-BL-15: save this device's data before using the account.
  join,

  /// FR-BL-14: the account admits the server and holds nothing yet: offer to
  /// bring this device's data up.
  moveUp,

  /// A move up's server import was accepted and its end is not known yet:
  /// it is read again before anything else is offered.
  pendingImport,

  /// It could not be decided (the subscription or the core could not be
  /// read): the screens wait for it, with *Try again* and *Go back to local
  /// mode*.
  unknown,
}

@immutable
class LocalDataDecision {
  const LocalDataDecision(this.kind, {this.reason});

  static const none = LocalDataDecision(LocalDataDecisionKind.none);

  final LocalDataDecisionKind kind;

  /// Why it is [LocalDataDecisionKind.unknown].
  final String? reason;
}

/// Whether the app may take a save's success as the file being saved. On the
/// web it may not: file_saver's web save is a download that reports success
/// at once, whether the browser saved it, asked and was refused, or blocked
/// it. A provider so a test stands in for either.
final archiveSaveUnconfirmedProvider = Provider<bool>(
  (ref) => ref.watch(isWebProvider),
);

/// How long the server's archive may take to be made before the move stops
/// (a failure the user retries).
const serverExportTimeout = Duration(hours: 2);

/// How often the server's export is read while it is made.
const _serverExportPollInterval = Duration(seconds: 3);

/// How long the local sign-in waits, between attempts, for the web core's
/// lock to be let go by the session's worker.
const _lockReleaseDelay = Duration(milliseconds: 500);
const _localSignInAttempts = 3;

const _needsServerSession =
    "Sign in to your account on Fortuna's server to move your data.";

const _moveUpOutcomeUnknown =
    'The server accepted your data, but Fortuna could not learn whether it '
    'finished importing it.';

/// What the gate shows for a move up in flight, from an earlier run.
const moveUpPendingReason = _moveUpPending;

const _moveUpPending =
    'Your data was sent to the server, and Fortuna has not yet learnt '
    'whether it finished importing it.';

const _accountChanged =
    'Your account or server changed during the move, so it stopped. '
    'Nothing was replaced.';

/// Whether [state] is a move up whose end is unknown, or its check running.
bool isMoveUpRecheck(DataMoveState state) => switch (state) {
  DataMoveFailed(kind: DataMoveKind.moveUp, outcomeUnknown: true) => true,
  DataMoveWorking(kind: DataMoveKind.moveUp, step: DataMoveStep.checking) =>
    true,
  _ => false,
};

final dataMoveControllerProvider =
    NotifierProvider<DataMoveController, DataMoveState>(DataMoveController.new);

/// [state] as shown to the server account [subject] (`null` off the server):
/// an offer, a prompt or an outcome of a move made for another account
/// ([DataMoveController.moveSubject]) is nothing to it. A move under way is
/// always shown: it changes the session itself.
DataMoveState moveStateShownTo(
  DataMoveState state, {
  required String? movedBy,
  required String? subject,
}) {
  final underWay = switch (state) {
    DataMoveIdle() ||
    DataMoveWorking() ||
    DataMoveCodesShown() ||
    DataMoveConfirmSave() => true,
    _ => false,
  };
  return underWay || movedBy == null || movedBy == subject
      ? state
      : const DataMoveIdle();
}

/// What this device's own data asks of the server account signed in, from
/// what is stored — so it holds across navigation and restarts:
///
/// - signed in to a server (Heimdall), on a device with a core, and the
///   question not yet answered here for this subject
///   ([localDataSettledSubjects]);
/// - the subscription read, and only one that admits the server: with data
///   it asks [LocalDataDecisionKind.join] (FR-BL-15), without it offers
///   [LocalDataDecisionKind.moveUp] (FR-BL-14);
/// - and only then, a local account on this device.
///
/// An instance that takes no payments (`404`), an account that has no
/// subscription of its own (`403`) and one whose subscription does not
/// admit the server (never subscribed, or ended) ask nothing. A subscription that cannot
/// be read is [LocalDataDecisionKind.unknown] on a device with a local
/// account, and nothing on one without; a core that cannot be read is
/// unknown. The gate fails closed on unknown.
final localDataDecisionProvider = FutureProvider<LocalDataDecision>((
  ref,
) async {
  final session = ref.watch(sessionProvider);
  if (session is! SignedIn || session.mode == AppMode.local) {
    return LocalDataDecision.none;
  }
  final instance = ref.watch(instanceConfigProvider);
  if (instance.mode == AppMode.local || !instance.offlineAvailable) {
    return LocalDataDecision.none;
  }
  // The copy's core is not a local account to move up, and is not opened.
  if (instance.holdsLocalCopy) return LocalDataDecision.none;

  final settled = await localDataSettledSubjects(
    ref.read(preferencesStoreProvider),
    instance.address,
  );
  if (settled.contains(session.subjectReference)) {
    return LocalDataDecision.none;
  }
  // A move up in flight is read again before anything is offered: a second
  // upload would race the first.
  final pending = await pendingDataImports(
    ref.read(preferencesStoreProvider),
    instance.address,
  );
  if (pending.containsKey(session.subjectReference)) {
    return const LocalDataDecision(LocalDataDecisionKind.pendingImport);
  }

  final read = await ref.read(billingRepositoryProvider).subscription();
  final LocalDataDecisionKind asks;
  switch (read) {
    case Failure(kind: FailureKind.notFound || FailureKind.forbidden):
      return LocalDataDecision.none;
    case Failure():
      // Not known — but it matters only to a device with an account of its
      // own, which the core says below. The server's words are not shown:
      // whether payments are on is not known either.
      asks = LocalDataDecisionKind.unknown;
    // Only a subscription that admits the server asks anything: one that
    // ended with its data kept has the gate's *Take my data* instead, and
    // one that never was has the gate alone.
    case Success(:final value) when !value.admitsServer:
      return LocalDataDecision.none;
    case Success(:final value):
      asks = value.holdsData
          ? LocalDataDecisionKind.join
          : LocalDataDecisionKind.moveUp;
  }
  if (asks == LocalDataDecisionKind.none) return LocalDataDecision.none;

  final opened = await ref.read(localCoreSessionOpenerProvider)();
  final LocalCoreSession core;
  switch (opened) {
    case Failure(:final message):
      return LocalDataDecision(LocalDataDecisionKind.unknown, reason: message);
    case Success(:final value):
      core = value;
  }
  final Result<bool> exists;
  try {
    exists = await core.localAccountExists();
  } finally {
    await core.close();
  }
  return switch (exists) {
    Failure(:final message) => LocalDataDecision(
      LocalDataDecisionKind.unknown,
      reason: message,
    ),
    Success(value: true) => LocalDataDecision(asks),
    Success() => LocalDataDecision.none,
  };
}, retry: (_, _) => null);

// What is stored about this device's data and the server accounts it has
// met is keyed by the instance's address, then by subject: a subject is an
// account of one identity provider, and the same one on another instance is
// another account, whose question and imports are its own.

/// A stored JSON object, or an empty one when there is none or it cannot be
/// read — which asks again, and loses nothing.
Future<Map<String, Object?>> _storedObject(
  PreferencesStore store,
  PreferenceKey key,
) async {
  final stored = await store.read(key);
  if (stored == null || stored.isEmpty) return <String, Object?>{};
  try {
    final decoded = jsonDecode(stored);
    return decoded is Map ? decoded.cast<String, Object?>() : {};
  } on FormatException {
    return <String, Object?>{};
  }
}

/// The server accounts (subjects) on the instance at [address] whose question
/// about this device's data is answered here: one account answering does not
/// ask another again.
Future<Set<String>> localDataSettledSubjects(
  PreferencesStore store,
  String address,
) async {
  final all = await _storedObject(store, PreferenceKey.localDataSettledFor);
  final subjects = all[address];
  return subjects is List ? {...subjects.whereType<String>()} : <String>{};
}

/// Records [subject]'s question, on the instance at [address], as answered.
Future<void> settleLocalDataFor(
  PreferencesStore store,
  String address,
  String subject,
) async {
  final all = await _storedObject(store, PreferenceKey.localDataSettledFor);
  final settled = await localDataSettledSubjects(store, address);
  if (!settled.add(subject)) return;
  all[address] = settled.toList()..sort();
  await store.write(PreferenceKey.localDataSettledFor, jsonEncode(all));
}

/// Asks [subject]'s question again on the instance at [address]: after a
/// take-down this device's data is the live copy, so the next subscription
/// offers to bring it up (FR-BL-14).
Future<void> forgetLocalDataSettledFor(
  PreferencesStore store,
  String address,
  String subject,
) async {
  final all = await _storedObject(store, PreferenceKey.localDataSettledFor);
  final settled = await localDataSettledSubjects(store, address);
  if (!settled.remove(subject)) return;
  if (settled.isEmpty) {
    all.remove(address);
  } else {
    all[address] = settled.toList()..sort();
  }
  await store.write(PreferenceKey.localDataSettledFor, jsonEncode(all));
}

/// The server imports a move up started on the instance at [address] and has
/// not seen end, by subject.
Future<Map<String, String>> pendingDataImports(
  PreferencesStore store,
  String address,
) async {
  final all = await _storedObject(store, PreferenceKey.pendingDataImport);
  final pending = all[address];
  if (pending is! Map) return <String, String>{};
  return {
    for (final MapEntry(:key, :value) in pending.entries)
      if (key is String && value is String) key: value,
  };
}

/// Stores [jobId] as [subject]'s import in flight on the instance at
/// [address].
Future<void> rememberPendingDataImport(
  PreferencesStore store,
  String address,
  String subject,
  String jobId,
) async {
  final all = await _storedObject(store, PreferenceKey.pendingDataImport);
  all[address] = (await pendingDataImports(store, address))..[subject] = jobId;
  await store.write(PreferenceKey.pendingDataImport, jsonEncode(all));
}

/// Forgets [subject]'s import in flight on the instance at [address]: its end
/// is known.
Future<void> forgetPendingDataImport(
  PreferencesStore store,
  String address,
  String subject,
) async {
  final all = await _storedObject(store, PreferenceKey.pendingDataImport);
  final pending = await pendingDataImports(store, address);
  if (pending.remove(subject) == null) return;
  if (pending.isEmpty) {
    all.remove(address);
  } else {
    all[address] = pending;
  }
  await store.write(PreferenceKey.pendingDataImport, jsonEncode(all));
}

/// The server's archive, as Privacy's export makes it (UC-43's flow), read
/// for at most [serverExportTimeout].
///
/// Through [exports] when given, else the app's own export repository. A
/// local copy passes the server's ([serverDioProvider]): in a copy the
/// app's own one reaches the core, whose archive is no server's.
/// [onReady] is told once the archive is made, before it is downloaded.
Future<Result<PersonalArchive>> downloadServerArchive(
  Ref ref, {
  PersonalExportRepository? exports,
  void Function()? onReady,
}) async {
  final PersonalExportRepository from =
      exports ?? ref.read(personalExportRepositoryProvider);
  final wait = ref.read(dataMoveWaitProvider);
  final requested = await from.request();
  if (requested case Failure(:final message, :final kind)) {
    return Failure(message: message, kind: kind);
  }
  var job = requested.valueOrNull!;
  var waited = Duration.zero;
  while (!job.status.isFinished) {
    if (job.status == PersonalExportStatus.unknown) {
      return const Failure(
        message:
            'The server reported its archive in a state this app does '
            'not know.',
        kind: FailureKind.serverError,
      );
    }
    if (waited >= serverExportTimeout) {
      return const Failure(
        message:
            'The server took too long to make the archive. Nothing was '
            'changed; try again.',
        kind: FailureKind.unreachable,
      );
    }
    await wait(_serverExportPollInterval);
    waited += _serverExportPollInterval;
    final read = await from.read(job.jobId);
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
  onReady?.call();
  return from.download(job);
}

/// The account and instance a move began under.
typedef _Origin = ({String subject, AppMode mode, String address});

class DataMoveController extends Notifier<DataMoveState> {
  /// The session open during a step; closed before a step returns, except
  /// while the user is asked something mid-move.
  LocalCoreSession? _session;

  /// What the move waits on: the recovery codes kept, a web save confirmed.
  Completer<bool>? _answer;

  /// The subject whose server archive is already saved in this move
  /// (FR-BL-17), so that a wrong password does not ask for it again.
  String? _serverArchiveSavedFor;

  /// The server subject the offer or the prompt belongs to.
  String? _subject;

  bool _busy = false;

  /// The server subject the state shown belongs to, or `null` when it
  /// belongs to none: a notice about a move must not follow the user to
  /// another account.
  String? get moveSubject => _subject;

  @override
  DataMoveState build() {
    ref.onDispose(() {
      _reply(false);
      unawaited(_closeSession());
      _forget();
    });
    // An offer or a prompt belongs to the account it was made for: another
    // sign-in (or a sign-out) withdraws it. A move under way changes the
    // session itself, and the outcomes the user still has to read stay.
    ref.listen(sessionProvider, (previous, next) {
      if (_busy) return;
      final current = state;
      // What leaving the server ended in is over once the device is on one
      // side again: a take-down once its local sign-in lands, a refused move
      // up once a server session begins (it is not in local mode then).
      final local = next is SignedIn && next.mode == AppMode.local;
      final server = next is SignedIn && next.mode != AppMode.local;
      if ((local &&
              current is DataMoveDone &&
              current.kind == DataMoveKind.takeDown) ||
          (server && current is DataMoveReturnedToLocal)) {
        _withdraw();
        return;
      }
      final withdrawable =
          current is DataMoveOffered ||
          current is DataMoveNeedsCredentials ||
          current is DataMoveNothingChanged ||
          (current is DataMoveFailed && !current.outcomeUnknown) ||
          // A move up's unknown end is the account's own: it is not shown to
          // another one.
          isMoveUpRecheck(current);
      if (withdrawable && _serverSubject() != _subject) _withdraw();
    });
    return const DataMoveIdle();
  }

  /// Hands over from a confirmed subscription (UC-50 step 5, AF-03). The
  /// move-up offer is [localDataDecisionProvider]'s, read again here; this
  /// device's copy is offered now, captured, since the subscription's own
  /// state does not outlive a session change.
  Future<void> offerAfterSubscribing(SubscriptionStatus status) async {
    ref.invalidate(localDataDecisionProvider);
    if (!status.holdsData || _busy || state is! DataMoveIdle) return;
    final subject = _serverSubject();
    if (subject == null) return;

    // The decision reads the core too, now, for the gate: the core takes one
    // session at a time, so this one waits for it, and tries once more if
    // the core is still being let go.
    try {
      await ref.read(localDataDecisionProvider.future);
    } on Object {
      // Its own screen says why; the offer does not depend on it.
    }
    if (!ref.mounted) return;
    var opened = await ref.read(localCoreSessionOpenerProvider)();
    if (opened case Failure(code: openElsewhereCode)) {
      await ref.read(dataMoveWaitProvider)(_lockReleaseDelay);
      if (!ref.mounted) return;
      opened = await ref.read(localCoreSessionOpenerProvider)();
    }
    if (opened is! Success<LocalCoreSession>) return;
    final bool? exists;
    try {
      exists = (await opened.value.localAccountExists()).valueOrNull;
    } finally {
      await opened.value.close();
    }
    if (!ref.mounted || _busy || state is! DataMoveIdle) return;
    if (exists != true || _serverSubject() != subject) return;

    _subject = subject;
    state = const DataMoveOffered(DataMoveKind.replaceServer);
  }

  /// Asks for the local account's name and password for [kind]; for a
  /// take-down, after finding whether this device has an account to unlock or
  /// one to create.
  Future<void> prepare(DataMoveKind kind) async {
    if (_busy) return;
    // FR-BL-17's choice comes first: the join question follows it once the
    // server's copy is kept, and never takes its place.
    if (kind == DataMoveKind.join &&
        state is DataMoveOffered &&
        state.kind == DataMoveKind.replaceServer) {
      return;
    }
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
      final session = await _open();
      switch (session) {
        case Failure(:final message):
          _set(DataMoveFailed(kind, message));
        case Success(:final value):
          final exists = await value.localAccountExists();
          await _closeSession();
          _set(switch (exists) {
            Failure<bool>(:final message) => DataMoveFailed(kind, message),
            Success<bool>(:final value) => DataMoveNeedsCredentials(
              kind,
              createsAccount: !value,
            ),
          });
      }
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
  /// written. A wrong password asks again; any other failure returns the
  /// device to local mode with its data (Review Focus 3, AF-06); a server
  /// account that turns out to hold data asks the join question instead.
  Future<void> moveUp({required String name, required String password}) =>
      _move(DataMoveKind.moveUp, (origin) async {
        const kind = DataMoveKind.moveUp;
        final preferences = ref.read(preferencesStoreProvider);
        if ((await pendingDataImports(
          preferences,
          origin.address,
        )).containsKey(origin.subject)) {
          // One upload at a time: the one in flight is read again first.
          _set(
            const DataMoveFailed(kind, _moveUpPending, outcomeUnknown: true),
          );
          return;
        }
        final exported = await _exportDevice(kind, name, password);
        if (exported case _Stopped(:final failure?)) {
          if (failure.code == openElsewhereCode) {
            // Held by another session for a moment (the gate's own check,
            // another move): a retry, never a reason to leave the server.
            _set(DataMoveFailed(kind, failure.message));
          } else {
            await _returnToLocal(failure);
          }
          return;
        }
        if (exported is! _Exported) return;
        if (!_unchanged(origin)) return _stopUnchanged(kind);

        _set(const DataMoveWorking(kind, DataMoveStep.uploading));
        final imported = await ref
            .read(dataImportRepositoryProvider)
            .importArchive(
              exported.release().bytes,
              ArchiveImportMode.empty,
              onQueued: (jobId) => rememberPendingDataImport(
                preferences,
                origin.address,
                origin.subject,
                jobId,
              ),
            );
        // Its end is known — unless it is not, and the job id stays stored
        // for [recheckMoveUp].
        final unknown = switch (imported) {
          Failure(code: importOutcomeUnknownCode) => true,
          _ => false,
        };
        if (!unknown) {
          await forgetPendingDataImport(
            preferences,
            origin.address,
            origin.subject,
          );
        }
        switch (imported) {
          case Failure(code: 'account-not-empty'):
            // The account holds data after all: FR-BL-15's question, not a
            // retry that cannot succeed.
            ref.invalidate(localDataDecisionProvider);
            _set(
              const DataMoveNothingChanged(
                DataMoveKind.join,
                'Your account on the server already holds data. Save this '
                "device's data before you use it.",
              ),
            );
          case Failure(code: importOutcomeUnknownCode):
            // Accepted, and then its end could not be learnt: the server may
            // still finish it. The device stays on the server until a check
            // tells which ([recheckMoveUp]); the gate's decision now finds
            // the job stored.
            ref.invalidate(localDataDecisionProvider);
            _set(
              const DataMoveFailed(
                kind,
                _moveUpOutcomeUnknown,
                outcomeUnknown: true,
              ),
            );
          case Failure():
            await _returnToLocal(imported);
          case Success():
            await _finishOnServer(kind, origin);
        }
      });

  /// After a move up whose end is unknown — in this run, or stored from an
  /// earlier one: reads the import job by its stored id. Running: it stays
  /// unknown, on the server. Completed: the question is answered. Failed:
  /// the device returns to local mode — the restore is one transaction, so
  /// nothing reached the server. Only when the job is gone (not found or
  /// expired) does the subscription's `holdsData` decide: true answers the
  /// question, false returns to local mode. Anything unread leaves it
  /// unknown, the job id kept.
  Future<void> recheckMoveUp() async {
    const kind = DataMoveKind.moveUp;
    final current = state;
    final unknown =
        current is DataMoveFailed &&
        current.kind == kind &&
        current.outcomeUnknown;
    if (_busy || !(unknown || current is DataMoveIdle)) return;
    final subject = _serverSubject();
    if (subject == null || (_subject != null && subject != _subject)) {
      state = const DataMoveFailed(
        kind,
        'Sign in to the account your data was moved to, to check it.',
        outcomeUnknown: true,
      );
      return;
    }

    await _move(kind, (origin) async {
      final preferences = ref.read(preferencesStoreProvider);
      _set(const DataMoveWorking(kind, DataMoveStep.checking));
      final jobId = (await pendingDataImports(
        preferences,
        origin.address,
      ))[origin.subject];
      final job = jobId == null
          ? const Success(ImportJobState.gone)
          : await ref.read(dataImportRepositoryProvider).readJob(jobId);
      if (!_unchanged(origin)) return _stillUnknown(_moveUpOutcomeUnknown);

      switch (job) {
        case Failure(:final message):
          _stillUnknown('$_moveUpOutcomeUnknown $message');
        case Success(value: ImportJobState.running):
          _stillUnknown(
            'The server is still importing your data. Check again in a '
            'little while.',
          );
        case Success(value: ImportJobState.completed):
          await _settle(origin.address, origin.subject);
          _set(const DataMoveDone(kind));
        case Success(value: ImportJobState.failed):
          await forgetPendingDataImport(
            preferences,
            origin.address,
            origin.subject,
          );
          await _returnToLocal(
            const Failure<Object?>(
              message: 'The server could not import your data.',
              kind: FailureKind.serverError,
            ),
          );
        case Success(value: ImportJobState.unknowable):
          // The server will not say (402 once the subscription stops
          // admitting it, or a status this app does not know). An account
          // that holds data answers it; an empty one proves nothing — the
          // job may still run — so the id is kept.
          final read = await ref.read(billingRepositoryProvider).subscription();
          if (!_unchanged(origin)) return _stillUnknown(_moveUpOutcomeUnknown);
          switch (read) {
            case Success(value: SubscriptionStatus(holdsData: true)):
              await _settle(origin.address, origin.subject);
              _set(const DataMoveDone(kind));
            case Failure(:final message):
              _stillUnknown('$_moveUpOutcomeUnknown $message');
            case Success():
              _stillUnknown(_moveUpOutcomeUnknown);
          }
        case Success(value: ImportJobState.gone):
          final read = await ref.read(billingRepositoryProvider).subscription();
          if (!_unchanged(origin)) return _stillUnknown(_moveUpOutcomeUnknown);
          switch (read) {
            case Failure(:final message):
              _stillUnknown('$_moveUpOutcomeUnknown $message');
            case Success(value: SubscriptionStatus(holdsData: true)):
              await _settle(origin.address, origin.subject);
              _set(const DataMoveDone(kind));
            case Success():
              await forgetPendingDataImport(
                preferences,
                origin.address,
                origin.subject,
              );
              await _returnToLocal(
                const Failure<Object?>(
                  message: 'The server did not finish importing your data.',
                  kind: FailureKind.serverError,
                ),
              );
          }
      }
    });
  }

  void _stillUnknown(String reason) =>
      _set(DataMoveFailed(DataMoveKind.moveUp, reason, outcomeUnknown: true));

  /// Join (FR-BL-15): unlock → export → save where the user chooses (and on
  /// the web, confirmed) → record the question answered. A save not made
  /// leaves it asked.
  Future<void> saveLocalBeforeJoining({
    required String name,
    required String password,
  }) => _move(DataMoveKind.join, (origin) async {
    const kind = DataMoveKind.join;
    final exported = await _exportDevice(kind, name, password);
    if (exported case _Stopped(:final failure?)) {
      _set(DataMoveFailed(kind, failure.message));
      return;
    }
    if (exported is! _Exported) return;

    _set(const DataMoveWorking(kind, DataMoveStep.savingDevice));
    if (!await _saved(kind, exported.release(), fromServer: false)) return;
    if (!_unchanged(origin)) return _stopUnchanged(kind);
    await _settle(origin.address, origin.subject);
    _set(const DataMoveDone(kind));
  });

  /// Down (FR-BL-16, UC-53): download the server's archive → with a local
  /// account, unlock, export and **save** this device's data, then import in
  /// `replace`; without one, create it, show its recovery codes, then import
  /// in `empty` → close the core → sign out of the server → local mode →
  /// sign in locally with the same password.
  ///
  /// Any failure before the import leaves the device on the server (AF-03);
  /// a save not made changes nothing (AF-02).
  Future<void> takeDown({required String name, required String password}) =>
      _move(DataMoveKind.takeDown, (origin) async {
        const kind = DataMoveKind.takeDown;
        _set(const DataMoveWorking(kind, DataMoveStep.downloadingServer));
        final server = await _serverBytes(kind);
        if (server == null) return;

        _set(const DataMoveWorking(kind, DataMoveStep.checking));
        final opened = await _open();
        final LocalCoreSession session;
        switch (opened) {
          case Failure(:final message):
            _set(DataMoveFailed(kind, message));
            return;
          case Success(:final value):
            session = value;
        }
        final exists = await session.localAccountExists();
        if (exists case Failure(:final message)) {
          _set(DataMoveFailed(kind, message));
          return;
        }

        final ArchiveImportMode mode;
        if (exists.valueOrNull == false) {
          if (!await _createAccount(session, name, password)) return;
          mode = ArchiveImportMode.empty;
        } else {
          final exported = await _exportDevice(
            kind,
            name,
            password,
            session: session,
          );
          if (exported case _Stopped(:final failure?)) {
            _set(DataMoveFailed(kind, failure.message));
            return;
          }
          if (exported is! _Exported) return;

          // AF-01: this device's own data is saved before anything replaces
          // it. A save not made stops here, with nothing changed (AF-02).
          _set(const DataMoveWorking(kind, DataMoveStep.savingDevice));
          if (!await _saved(kind, exported.release(), fromServer: false)) {
            return;
          }
          mode = ArchiveImportMode.replace;
        }

        if (!_unchanged(origin)) return _stopUnchanged(kind);
        _set(const DataMoveWorking(kind, DataMoveStep.importingDevice));
        final imported = await session.importArchive(server.release(), mode);
        if (imported case Failure(:final message, :final code)) {
          // AF-03: the restore is all or nothing, so the core holds what it
          // held — unless its end could not be learnt.
          _set(
            DataMoveFailed(
              kind,
              message,
              outcomeUnknown: code == importOutcomeUnknownCode,
            ),
          );
          return;
        }
        // The server's data is this device's now: the question about it
        // is asked again when a subscription next admits the server.
        await forgetLocalDataSettledFor(
          ref.read(preferencesStoreProvider),
          origin.address,
          origin.subject,
        );
        await _switchToDevice(name, password);
      });

  /// UC-53 step 3: the user kept the recovery codes; the move goes on.
  void confirmCodesKept() {
    if (state is DataMoveCodesShown) _reply(true);
  }

  /// The user left the recovery codes: nothing is imported, the session
  /// closes and the password is forgotten.
  void leaveCodes() {
    if (state is DataMoveCodesShown) _reply(false);
  }

  /// On the web: the user has the archive in hand; the move goes on.
  void confirmSaved() {
    if (state is DataMoveConfirmSave) _reply(true);
  }

  /// On the web: the archive was not saved; nothing changes.
  void declineSaved() {
    if (state is DataMoveConfirmSave) _reply(false);
  }

  /// This device's copy (FR-BL-17, UC-50 AF-03): download and **save** the
  /// server's archive → unlock, export and upload in `replace`. A save not
  /// made uploads nothing.
  Future<void> replaceServerWithThisDevice({
    required String name,
    required String password,
  }) => _move(DataMoveKind.replaceServer, (origin) async {
    const kind = DataMoveKind.replaceServer;
    if (_serverArchiveSavedFor != origin.subject) {
      _set(const DataMoveWorking(kind, DataMoveStep.downloadingServer));
      final server = await _serverBytes(kind);
      if (server == null) return;
      _set(const DataMoveWorking(kind, DataMoveStep.savingServer));
      final saved = await _saved(
        kind,
        PersonalArchive(
          bytes: server.release(),
          fileName: 'fortuna-personal-data.zip',
          contentType: 'application/zip',
        ),
        fromServer: true,
      );
      if (!saved) return;
      _serverArchiveSavedFor = origin.subject;
    }

    final exported = await _exportDevice(kind, name, password);
    if (exported case _Stopped(:final failure?)) {
      _set(DataMoveFailed(kind, failure.message));
      return;
    }
    if (exported is! _Exported) return;

    if (!_unchanged(origin)) return _stopUnchanged(kind);
    _set(const DataMoveWorking(kind, DataMoveStep.uploading));
    final imported = await ref
        .read(dataImportRepositoryProvider)
        .importArchive(exported.release().bytes, ArchiveImportMode.replace);
    if (imported case Failure(:final message, :final code)) {
      _set(
        DataMoveFailed(
          kind,
          message,
          outcomeUnknown: code == importOutcomeUnknownCode,
        ),
      );
      return;
    }
    _serverArchiveSavedFor = null;
    await _finishOnServer(kind, origin);
  });

  /// UC-50 AF-05: the user starts with an empty server. This device's data
  /// stays where it is, unused; the question is answered for this account.
  Future<void> startEmpty() async {
    if (_busy) return;
    final subject = _serverSubject();
    if (subject != null) {
      await _settle(ref.read(instanceConfigProvider).address, subject);
    }
    if (!ref.mounted) return;
    _forget();
    state = const DataMoveIdle();
  }

  /// UC-50 AF-03: the server's copy is kept. Nothing moves.
  void keepServerCopy() => dismiss();

  /// Back to this device's own data (FR-BL-15's alternative): the server
  /// session ends first — its token must never reach the core — then the
  /// device returns to local mode, whose sign-in follows. Answers whether it
  /// did.
  Future<bool> goBackToLocalMode() async {
    if (_busy) return false;
    final kind = state.kind ?? DataMoveKind.join;
    _busy = true;
    try {
      final failure = await _leaveForLocalMode();
      if (!ref.mounted) return false;
      if (failure != null) {
        state = DataMoveFailed(kind, failure);
        return false;
      }
      _forget();
      state = const DataMoveIdle();
      return true;
    } finally {
      _busy = false;
    }
  }

  /// The screen asking the user something went away (back, a pop): the move
  /// is left as declining leaves it.
  void leaveIfWaiting() {
    if (!ref.mounted) return;
    if (state is DataMoveCodesShown || state is DataMoveConfirmSave) {
      _reply(false);
    }
  }

  /// Leaves an offer, a prompt or an outcome. A move waiting on the user (the
  /// recovery codes, a web save) is left as declining does.
  void dismiss() {
    if (_answer != null) {
      _reply(false);
      return;
    }
    if (_busy) return;
    unawaited(_closeSession());
    _forget();
    state = const DataMoveIdle();
  }

  // ---------------------------------------------------------------------

  Future<void> _move(
    DataMoveKind kind,
    Future<void> Function(_Origin origin) body,
  ) async {
    if (_busy) return;
    final subject = _serverSubject();
    if (subject == null) {
      state = DataMoveFailed(kind, _needsServerSession);
      return;
    }
    if (_subject != subject) _serverArchiveSavedFor = null;
    _subject = subject;
    final instance = ref.read(instanceConfigProvider);
    _busy = true;
    try {
      await body((
        subject: subject,
        mode: instance.mode,
        address: instance.address,
      ));
    } finally {
      _busy = false;
      _reply(false);
      await _closeSession();
    }
  }

  /// UC-53 step 3: creates the local account, signs in to it and shows its
  /// codes, waiting for the user to keep them. Answers whether the move goes
  /// on; when not, the state says why.
  Future<bool> _createAccount(
    LocalCoreSession session,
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
        return false;
      case Success(:final value):
        final unlocked = await session.unlock(name: name, password: password);
        if (unlocked case Failure(:final message)) {
          _set(DataMoveFailed(kind, message));
          return false;
        }
        if (!await _ask(DataMoveCodesShown(kind, value))) {
          _set(
            const DataMoveFailed(
              kind,
              "This device's account was created, but the recovery codes "
              'were not confirmed, so no data was moved. This device stays '
              'on the server.',
            ),
          );
          return false;
        }
        return true;
    }
  }

  /// Unlocks and exports this device's data. A wrong name or password goes
  /// back to the prompt with the core's message (Review Focus 3) and answers
  /// [_Stopped] without a failure; any other failure is for the caller.
  /// Unless a [session] is given (kept open by the caller), the session is
  /// closed before this answers.
  Future<_ExportOutcome> _exportDevice(
    DataMoveKind kind,
    String name,
    String password, {
    LocalCoreSession? session,
  }) async {
    final keepOpen = session != null;
    _set(DataMoveWorking(kind, DataMoveStep.unlocking));
    final LocalCoreSession core;
    if (session != null) {
      core = session;
    } else {
      switch (await _open()) {
        case Failure(:final message, :final kind, :final code):
          return _Stopped(Failure(message: message, kind: kind, code: code));
        case Success(:final value):
          core = value;
      }
    }

    final unlocked = await core.unlock(name: name, password: password);
    if (unlocked case Failure(:final message, kind: final failureKind)) {
      await _closeSession();
      if (failureKind == FailureKind.unauthenticated ||
          failureKind == FailureKind.invalidInput) {
        _set(DataMoveNeedsCredentials(kind, error: message));
        return const _Stopped(null);
      }
      return _Stopped(Failure(message: message, kind: failureKind));
    }

    _set(DataMoveWorking(kind, DataMoveStep.exportingDevice));
    final exported = await core.exportArchive();
    if (!keepOpen) await _closeSession();
    return switch (exported) {
      Failure(:final message, :final kind, :final code) => _Stopped(
        Failure(message: message, kind: kind, code: code),
      ),
      Success(:final value) => _Exported(value),
    };
  }

  Future<Result<LocalCoreSession>> _open() async {
    final opened = await ref.read(localCoreSessionOpenerProvider)();
    if (opened case Success(:final value)) _session = value;
    return opened;
  }

  Future<void> _closeSession() async {
    final session = _session;
    _session = null;
    await session?.close();
  }

  /// A refused move up (Review Focus 3, UC-50 AF-06): the device goes back
  /// to local mode on its own, its data as it was.
  Future<void> _returnToLocal(Failure<Object?> failure) async {
    _set(
      const DataMoveWorking(
        DataMoveKind.moveUp,
        DataMoveStep.returningToDevice,
      ),
    );
    final left = await _leaveForLocalMode();
    if (!ref.mounted) return;
    if (left != null) {
      state = DataMoveFailed(DataMoveKind.moveUp, '${failure.message} $left');
      return;
    }
    final details = failure.code == 'attachment-quota'
        ? failure.details
        : const <String, Object?>{};
    state = DataMoveReturnedToLocal(
      failure.message,
      storedBytes: _intOf(details['storedBytes']),
      allowedBytes: _intOf(details['allowedBytes']),
    );
  }

  /// Closes the session, signs out of the server and enters local mode.
  /// Answers why it could not, or `null`.
  Future<String?> _leaveForLocalMode() async {
    await _closeSession();
    final signedOut = await ref.read(sessionProvider.notifier).signOut();
    if (!ref.mounted) return null;
    if (signedOut is SignOutFailed) return signedOut.message;
    final switched = await ref
        .read(instanceConfigProvider.notifier)
        .useLocalMode();
    if (!switched) {
      return 'This device cannot use local mode. Sign in again to use the '
          'server.';
    }
    return null;
  }

  /// The server's archive, held to be handed on once; when it cannot be had,
  /// `null` and the state says why.
  Future<_Bytes?> _serverBytes(DataMoveKind kind) async {
    switch (await downloadServerArchive(ref)) {
      case Failure(:final message):
        _set(DataMoveFailed(kind, message));
        return null;
      case Success(:final value):
        return _Bytes(value.bytes);
    }
  }

  /// Saves [archive] where the user chooses, named for whose data it is; on
  /// the web the user then confirms it. Answers whether it is saved; when
  /// not, the state is [DataMoveNothingChanged].
  Future<bool> _saved(
    DataMoveKind kind,
    PersonalArchive archive, {
    required bool fromServer,
  }) {
    final day = ref.now().toUtc().toIso8601String().substring(0, 10);
    final fileName = fromServer
        ? 'fortuna-server-data-$day.zip'
        : 'fortuna-this-device-data-$day.zip';
    // Not `async`: the archive is let go once the saver is done with it, not
    // held while the user confirms.
    return ref
        .read(archiveSaverProvider)
        .save(
          PersonalArchive(
            bytes: archive.bytes,
            fileName: fileName,
            contentType: archive.contentType,
          ),
        )
        .then((saved) => _confirmedSaved(kind, saved, fileName));
  }

  Future<bool> _confirmedSaved(
    DataMoveKind kind,
    Result<String> saved,
    String fileName,
  ) async {
    if (saved case Failure(:final message)) {
      _set(DataMoveNothingChanged(kind, message));
      return false;
    }
    if (ref.mounted && ref.read(archiveSaveUnconfirmedProvider)) {
      if (!await _ask(DataMoveConfirmSave(kind, fileName))) {
        _set(DataMoveNothingChanged(kind, '$fileName was not saved.'));
        return false;
      }
    }
    return true;
  }

  /// The last steps down: the session's core is shut down first, so local
  /// mode's own core can start; the server session ends, so its token never
  /// reaches the core; then local mode, and the local sign-in with the
  /// password the user gave — tried again briefly, since on the web the
  /// session's worker lets the Web Lock go only as it stops.
  Future<void> _switchToDevice(String name, String password) async {
    const kind = DataMoveKind.takeDown;
    _set(const DataMoveWorking(kind, DataMoveStep.switchingToDevice));
    final left = await _leaveForLocalMode();
    if (!ref.mounted) return;
    if (left != null) {
      state = DataMoveReplacedNotSwitched(left);
      return;
    }

    final wait = ref.read(dataMoveWaitProvider);
    for (var attempt = 1; ; attempt++) {
      await ref
          .read(localSignInControllerProvider.notifier)
          .submit(name: name, secret: password);
      if (!ref.mounted) return;
      final signIn = ref.read(localSignInControllerProvider);
      if (signIn is! LocalSignInUnusable || attempt >= _localSignInAttempts) {
        break;
      }
      await wait(_lockReleaseDelay);
      if (!ref.mounted) return;
      // A new core, as the core problem notice's "Try again" starts one.
      ref.invalidate(coreDispatcherProvider);
    }
    if (ref.read(localSignInControllerProvider) is LocalSignInDone) {
      // Signed in to this device's account: the move is over, and nothing
      // of it is left to show (or to offer the next Take my data).
      _forget();
      state = const DataMoveIdle();
      return;
    }
    // Told over the sign-in ([DataMoveOutcomeNotice]) until it lands.
    state = const DataMoveDone(
      kind,
      message:
          "Your data is on this device. Sign in to this device's account "
          'to use it.',
    );
  }

  Future<void> _settle(String address, String subject) async {
    final preferences = ref.read(preferencesStoreProvider);
    await settleLocalDataFor(preferences, address, subject);
    await forgetPendingDataImport(preferences, address, subject);
    if (ref.mounted) ref.invalidate(localDataDecisionProvider);
  }

  /// Whether the server account and the instance are still those the move
  /// began under.
  bool _unchanged(_Origin origin) {
    if (!ref.mounted) return false;
    final instance = ref.read(instanceConfigProvider);
    return _serverSubject() == origin.subject &&
        instance.mode == origin.mode &&
        instance.address == origin.address;
  }

  /// The server's import is done: the question is recorded as answered —
  /// unless the session or the instance changed meanwhile (a sign-out,
  /// another account, another server). The import went to the account it
  /// was sent for, so this is no "nothing changed"; it is only not recorded,
  /// and that account is asked again when it is next used here.
  Future<void> _finishOnServer(DataMoveKind kind, _Origin origin) async {
    if (!_unchanged(origin)) {
      _set(
        DataMoveDone(
          kind,
          message:
              'Your data was moved to the server, but this app signed out '
              'of that account, or changed to another account or server, '
              'before Fortuna could record it. Fortuna may ask about this '
              "device's data again when you next use that account here.",
        ),
      );
      return;
    }
    await _settle(origin.address, origin.subject);
    _set(DataMoveDone(kind));
  }

  void _stopUnchanged(DataMoveKind kind) =>
      _set(DataMoveNothingChanged(kind, _accountChanged));

  Future<bool> _ask(DataMoveState question) {
    final answer = Completer<bool>();
    _answer = answer;
    _set(question);
    return answer.future;
  }

  void _reply(bool yes) {
    final answer = _answer;
    _answer = null;
    if (answer != null && !answer.isCompleted) answer.complete(yes);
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
    _serverArchiveSavedFor = null;
    _subject = null;
  }

  void _set(DataMoveState next) {
    if (ref.mounted) state = next;
  }

  static int? _intOf(Object? value) => switch (value) {
    final int count => count,
    final num count => count.toInt(),
    _ => null,
  };
}

/// What exporting this device's data came to.
sealed class _ExportOutcome {
  const _ExportOutcome();
}

/// The archive, held until it is handed on: [release] gives it once and lets
/// go of it, so a large archive is not kept alive through the rest of the
/// move.
final class _Exported extends _ExportOutcome {
  _Exported(PersonalArchive archive) : _archive = archive;

  PersonalArchive? _archive;

  PersonalArchive release() {
    final archive = _archive!;
    _archive = null;
    return archive;
  }
}

/// It stopped: with a [failure] for the caller to handle, or without one
/// when the prompt asks again.
final class _Stopped extends _ExportOutcome {
  const _Stopped(this.failure);

  final Failure<Object?>? failure;
}

/// Bytes held until handed on once (see [_Exported]).
class _Bytes {
  _Bytes(this._bytes);

  Uint8List? _bytes;

  Uint8List release() {
    final bytes = _bytes!;
    _bytes = null;
    return bytes;
  }
}
