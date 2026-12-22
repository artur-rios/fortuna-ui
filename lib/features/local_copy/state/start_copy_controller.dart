/// Keeping a copy of the user's data on this device (UC-55, FR-SY-02), and
/// taking a fresh one when the server no longer serves the copy's cursor
/// (contract section 4, *Taking a fresh copy*).
///
/// **Starting** a copy reaches the core through a short-lived
/// [LocalCoreSession], as moving data does: the device holds no copy yet, so
/// the core is not the app's. The device key is made and stored before the
/// core is asked to start, and the copy's marker is written only once the
/// core has finished restoring the server's archive. A start that fails
/// leaves the core as it was (the core undoes it), so the device stays server
/// only and the key is cleared (AF-02) — unless the start's end could not be
/// learnt, when the key is kept: the copy may be there, and the next start
/// opens it with that key before anything else (Review Focus 4).
///
/// **Refreshing** happens only with an empty outbox, in the app's own core:
/// the server's archive is downloaded whole before the copy is ended, and
/// started again with it and the same key.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/device_key_store.dart';
import '../../../core/storage/secure_storage_health.dart';
import '../../../core/storage/token_store.dart';
import '../../../core/time/clock.dart';
import '../../../core/web/storage_safety.dart';
import '../../billing/data/data_import_repository.dart';
import '../../billing/data/local_core_session.dart';
import '../../billing/state/data_move_controller.dart';
import '../../privacy/data/archive_saver.dart';
import '../../privacy/data/personal_export_repository.dart';
import '../data/replica_providers.dart';
import '../domain/identifiers.dart';
import '../ui/local_copy_texts.dart';
import 'device_mode.dart';
import 'eligibility.dart';
import 'sync_timers.dart';

/// Where a start has got to, for its progress.
enum StartStep {
  checking(stepCheckingText),
  savingDeviceData(stepSavingDeviceDataText),
  makingServerCopy(stepMakingServerCopyText),
  downloading(stepDownloadingText),
  puttingOnDevice(stepPuttingOnDeviceText);

  const StartStep(this.label);

  final String label;
}

@immutable
sealed class StartCopyState {
  const StartCopyState();
}

/// Nothing started, or the last outcome dismissed.
final class StartIdle extends StartCopyState {
  const StartIdle();
}

/// The core holds this device's own account: its password is needed to
/// erase it, and with [saveFirst], to save its data first (AF-01).
final class StartNeedsPassword extends StartCopyState {
  const StartNeedsPassword({required this.saveFirst, this.error});

  final bool saveFirst;

  /// The core's words for a wrong name or password.
  final String? error;
}

/// On the web: the user confirms [fileName] is saved before this device's
/// data is erased ([StartCopyController.confirmSaved]).
final class StartConfirmSave extends StartCopyState {
  const StartConfirmSave(this.fileName);

  final String fileName;
}

/// Under way. On the web, [storagePersistent] is whether the browser keeps
/// this site's storage, once it has answered (FR-SY-02).
final class StartWorking extends StartCopyState {
  const StartWorking(this.step, {this.storagePersistent});

  final StartStep step;
  final bool? storagePersistent;
}

/// The device keeps a complete copy.
final class StartDone extends StartCopyState {
  const StartDone();
}

/// The start stopped before anything changed: [reason] says why.
final class StartNothingChanged extends StartCopyState {
  const StartNothingChanged(this.reason);

  final String reason;
}

/// The core holds data no key or account on this device opens: a copy
/// whose key is gone, or what an earlier copy left behind. The start can't
/// go on until it is discarded ([StartCopyController.discardUnownedData]);
/// [discardFailed] says the last discard was refused. Nothing was
/// downloaded.
@immutable
final class StartBlockedByUnownedData extends StartCopyState {
  const StartBlockedByUnownedData({this.discardFailed = false});

  final bool discardFailed;

  @override
  bool operator ==(Object other) =>
      other is StartBlockedByUnownedData &&
      other.discardFailed == discardFailed;

  @override
  int get hashCode => discardFailed.hashCode;
}

/// The core keeps the data of an earlier copy, kept as local data and
/// waiting for its local account (`keptData`): never offered for
/// discarding. [StartCopyController.useThisDeviceOnly] opens it in local
/// mode, where the local account created next adopts it. [error] says why
/// the last attempt did not.
@immutable
final class StartKeepsKeptData extends StartCopyState {
  const StartKeepsKeptData({this.error});

  final String? error;

  @override
  bool operator ==(Object other) =>
      other is StartKeepsKeptData && other.error == error;

  @override
  int get hashCode => error.hashCode;
}

/// The start failed; the device stays server only. A [failure] coded
/// [importOutcomeUnknownCode] is a start whose end is not known.
final class StartFailed extends StartCopyState {
  const StartFailed(this.failure);

  final Failure<Object?> failure;
}

const _notOffered =
    'Keeping a copy on this device is not available for this account here.';

const _alreadyKept = "This device already keeps a copy of someone's data.";

const _accountChanged =
    'Your account or server changed, so the copy was not taken. Nothing was '
    'changed.';

const _anotherAccountsCopy = Failure<Object?>(
  message:
      "This device already holds a copy of another account's data. Nothing "
      'was changed.',
  kind: FailureKind.conflict,
);

/// The core's vacancy answered `core-not-empty`: a start's import is still
/// pending or running there. Said before anything is downloaded.
const _coreHoldsACopy = Failure<Object?>(
  message: _alreadyKept,
  kind: FailureKind.conflict,
  code: coreNotEmptyCode,
);

const _outboxNotEmpty = Failure<void>(
  message: "This device's changes have not all reached the server yet.",
  kind: FailureKind.conflict,
  code: 'outbox-not-empty',
);

const _conflictsUnresolved = Failure<void>(
  message: resolveConflictsToCatchUp,
  kind: FailureKind.conflict,
  code: 'conflicts-unresolved',
);

const _needsSignIn = Failure<void>(
  message: freshCopyNeedsSignIn,
  kind: FailureKind.unauthenticated,
);

const _copyBusy = Failure<void>(
  message: copyBusyTryAgain,
  kind: FailureKind.unreachable,
);

const _noCopyToRefresh = Failure<void>(
  message: "This device's copy could not be opened.",
  kind: FailureKind.conflict,
);

/// How long a refresh waits for the requests already on their way to the
/// copy before it gives up and leaves the copy as it was (A45).
const refreshDrainBound = drainBound;

final startCopyControllerProvider =
    NotifierProvider<StartCopyController, StartCopyState>(
      StartCopyController.new,
    );

/// The account and instance a start began under.
typedef _Origin = ({String address, String subject});

class StartCopyController extends Notifier<StartCopyState> {
  /// The core's session, open from the check until the start ends; kept
  /// while the password is asked.
  LocalCoreSession? _session;

  _Origin? _origin;

  /// The account and instance the start shown began under, and so the one
  /// its outcome is for (A52).
  _Origin? _startedFor;

  /// What the start waits on: a web save confirmed.
  Completer<bool>? _answer;

  bool _busy = false;

  /// The browser's answer about keeping this site's storage, once given.
  bool? _storagePersistent;

  Future<Result<void>>? _refreshing;

  Future<void>? _choosing;

  @override
  StartCopyState build() {
    ref.onDispose(() {
      _reply(false);
      unawaited(_closeSession());
    });
    // A question left open must not hold the core's session past the
    // account it was asked for.
    ref.listen(sessionProvider, (_, _) {
      final origin = _origin;
      final waiting = state is StartNeedsPassword || state is StartConfirmSave;
      if (waiting && origin != null && _currentOrigin() != origin) cancel();
      // A52: one account's outcome is never shown to another, nor left to
      // hold back the start on its sign-in.
      if (_outcomeShown && _currentOrigin() != _startedFor) {
        _origin = null;
        _set(const StartIdle());
      }
    });
    return const StartIdle();
  }

  /// UC-55: keeps a copy of the account's data on this device.
  Future<void> start() async {
    if (_busy || state is StartNeedsPassword || state is StartConfirmSave) {
      return;
    }
    // FR-SY-02: asked within the user's gesture, before anything is awaited.
    final storage = ref.read(isWebProvider)
        ? ref.read(persistentStorageRequestProvider).request()
        : null;
    _busy = true;
    _storagePersistent = null;
    _startedFor = _currentOrigin();
    try {
      _working(StartStep.checking);
      if (storage != null) unawaited(storage.then(_storageAnswered));
      await _check();
    } finally {
      _busy = false;
      if (!ref.mounted || state is! StartNeedsPassword) await _closeSession();
    }
  }

  /// The password of this device's own account: its data is saved first
  /// when not settled (AF-01), then the account is erased and the copy taken.
  Future<void> submitPassword({
    required String name,
    required String password,
  }) async {
    final asked = state;
    final session = _session;
    final origin = _origin;
    if (_busy || asked is! StartNeedsPassword) return;
    if (session == null || origin == null) {
      _set(const StartIdle());
      return;
    }
    _busy = true;
    try {
      if (!_unchanged(origin)) {
        _set(const StartNothingChanged(_accountChanged));
        return;
      }
      if (_blockedByStorage()) return;
      _working(StartStep.checking);
      final unlocked = await session.unlock(name: name, password: password);
      if (unlocked case Failure(:final message, :final kind, :final code)) {
        _set(
          kind == FailureKind.unauthenticated ||
                  kind == FailureKind.invalidInput
              ? StartNeedsPassword(saveFirst: asked.saveFirst, error: message)
              : StartFailed(Failure(message: message, kind: kind, code: code)),
        );
        return;
      }

      if (asked.saveFirst) {
        _working(StartStep.savingDeviceData);
        final exported = await session.exportArchive();
        final PersonalArchive archive;
        switch (exported) {
          case Failure():
            _set(StartFailed(_widened(exported)));
            return;
          case Success(:final value):
            archive = value;
        }
        if (!await _saved(archive)) return;
        if (!_unchanged(origin)) {
          _set(const StartNothingChanged(_accountChanged));
          return;
        }
        await settleLocalDataFor(
          ref.read(preferencesStoreProvider),
          origin.address,
          origin.subject,
        );
        if (ref.mounted) ref.invalidate(localDataDecisionProvider);
      }

      final erased = await session.eraseLocalAccount();
      if (erased case Failure()) {
        _set(StartFailed(_widened(erased)));
        return;
      }
      // Asked again: the erase leaves the core empty unless something else
      // is there, which the core's start would refuse after the download.
      await _fromVacancy(session, origin);
    } finally {
      _busy = false;
      _reply(false);
      if (!ref.mounted || state is! StartNeedsPassword) await _closeSession();
    }
  }

  /// On the web: the user has this device's archive in hand.
  void confirmSaved() {
    if (state is StartConfirmSave) _reply(true);
  }

  /// On the web: the archive was not saved; nothing changes.
  void declineSaved() {
    if (state is StartConfirmSave) _reply(false);
  }

  /// Leaves a question (declining it) or an outcome.
  void cancel() {
    if (_answer != null) {
      _reply(false);
      return;
    }
    if (_busy) return;
    unawaited(_closeSession());
    _origin = null;
    state = const StartIdle();
  }

  /// The screen asking is left: a question still open is declined (its
  /// core session let go); work under way and an outcome stay.
  void leaveIfWaiting() {
    if (!ref.mounted) return;
    if (state is StartNeedsPassword || state is StartConfirmSave) cancel();
  }

  /// Discards what blocks the start ([StartBlockedByUnownedData]): the core
  /// forgets it (`replica/forget`), and the start goes on from the question
  /// of what the core holds.
  ///
  /// What was found may be stale: on the web another tab of this account
  /// may have discarded it and taken a copy since. So the marker is read
  /// again (one there: this device keeps a copy, and nothing is forgotten),
  /// the key the device holds now is tried as a start tries it, and the
  /// core is asked again: only leftovers, or a copy no key here opens, are
  /// forgotten. A forget that finds nothing to forget goes on from the
  /// question; one refused, or a core that can't be reached, is said, with
  /// the discard offered again.
  Future<void> discardUnownedData() async {
    final origin = _origin;
    if (_busy || state is! StartBlockedByUnownedData) return;
    if (origin == null || !_unchanged(origin)) {
      _origin = null;
      _set(const StartIdle());
      return;
    }
    if (_blockedByStorage()) return;
    _busy = true;
    const notDiscarded = StartBlockedByUnownedData(discardFailed: true);
    try {
      _working(StartStep.checking);
      await ref.read(instanceConfigProvider.notifier).reloadLocalCopy();
      if (!ref.mounted) return;
      if (ref.read(instanceConfigProvider).localCopy != null) {
        _set(const StartNothingChanged(_alreadyKept));
        return;
      }
      final opened = await ref.read(localCoreSessionOpenerProvider)();
      final LocalCoreSession session;
      switch (opened) {
        case Failure():
          _set(notDiscarded);
          return;
        case Success(:final value):
          session = value;
      }
      _session = session;
      if (!ref.mounted) return;
      if (await _openedWithStoredKey(
        session,
        origin,
        failed: (_) => notDiscarded,
      )) {
        return;
      }
      final vacancy = await session.replicaVacancy();
      if (!ref.mounted) return;
      switch (vacancy) {
        case Success(value: CoreVacancy.replica || CoreVacancy.leftovers):
          break;
        case Failure(:final code) when code != coreNotEmptyCode:
          _set(notDiscarded);
          return;
        default:
          await _onVacancy(session, origin, vacancy);
          return;
      }
      final forgotten = await session.forgetReplica();
      if (!ref.mounted) return;
      if (forgotten case Failure(:final code) when code != notAReplicaCode) {
        _set(notDiscarded);
        return;
      }
      if (!_unchanged(origin)) {
        _set(const StartNothingChanged(_accountChanged));
        return;
      }
      await _fromVacancy(session, origin);
    } finally {
      _busy = false;
      if (!ref.mounted || state is! StartNeedsPassword) await _closeSession();
    }
  }

  /// Opens the data an earlier copy kept ([StartKeepsKeptData]) in local
  /// mode: signs out of the server and enters local mode, as the sign-in's
  /// *Use this device only* does. The local account created there adopts
  /// the data. Answers whether local mode was entered; a sign-out that
  /// failed is said, and the device stays as it was.
  Future<bool> useThisDeviceOnly() async {
    final asked = state;
    if (_busy || asked is! StartKeepsKeptData) return false;
    final instance = ref.read(instanceConfigProvider);
    if (!instance.offlineAvailable || instance.localCopy != null) {
      return false;
    }
    _busy = true;
    try {
      await _closeSession();
      final signedOut = await ref.read(sessionProvider.notifier).signOut();
      if (!ref.mounted) return false;
      if (signedOut case SignOutFailed(:final message)) {
        state = StartKeepsKeptData(error: message);
        return false;
      }
      _origin = null;
      state = const StartIdle();
      return await ref.read(instanceConfigProvider.notifier).useLocalMode();
    } finally {
      _busy = false;
    }
  }

  /// UC-60 AF-05: on a device that chose to keep a copy and holds none, the
  /// copy is taken for the account signed in, when it is eligible and the
  /// core holds no local account (that one's password is the user's to
  /// give). Anything else the core holds stops the start before anything
  /// is downloaded, as a start the user asks for does, and is shown on the
  /// device's screen; what only the user changes (data no account here
  /// opens, or an earlier copy's kept data) stays said until the user acts.
  Future<void> startIfChosen() {
    final running = _choosing;
    if (running != null) return running;
    late final Future<void> started;
    started = _startIfChosen().whenComplete(() {
      if (identical(_choosing, started)) _choosing = null;
    });
    return _choosing = started;
  }

  Future<void> _startIfChosen() async {
    // A52: an outcome nobody dismissed gives way to the next attempt.
    if (_busy || !_retryable) return;
    final session = ref.read(sessionProvider);
    if (session is! SignedIn || session.mode == AppMode.local) return;
    if (await ref.read(deviceModeProvider.future) != DeviceMode.keepCopy) {
      return;
    }
    if (!ref.mounted || ref.read(instanceConfigProvider).localCopy != null) {
      return;
    }
    if (!await _eligible()) return;
    if (!ref.mounted) return;

    final opened = await ref.read(localCoreSessionOpenerProvider)();
    final LocalCoreSession core;
    switch (opened) {
      case Failure():
        return;
      case Success(:final value):
        core = value;
    }
    final Result<bool> exists;
    try {
      exists = await core.localAccountExists();
    } finally {
      await core.close();
    }
    if (exists case Success(value: false)) {
      if (ref.mounted && _retryable) await start();
    }
  }

  /// Takes a fresh copy, for a cursor the server no longer serves (contract
  /// section 4). Only with an empty outbox and no conflicts: otherwise it
  /// answers `outbox-not-empty` or `conflicts-unresolved` and touches
  /// nothing.
  ///
  /// After the copy is ended, a fresh start that fails leaves the device
  /// without a copy: the marker keeps `ending: refresh`, and the answer says
  /// so.
  Future<Result<void>> refresh() {
    final running = _refreshing;
    if (running != null) return running;
    late final Future<Result<void>> started;
    started = _refresh().whenComplete(() {
      if (identical(_refreshing, started)) _refreshing = null;
    });
    return _refreshing = started;
  }

  // ---------------------------------------------------------------------

  /// Steps 2 to 5: eligibility, a key left by an earlier start, and what
  /// the core holds.
  Future<void> _check() async {
    if (!await _eligible()) {
      _set(const StartNothingChanged(_notOffered));
      return;
    }
    if (!ref.mounted) return;
    final origin = _currentOrigin();
    if (origin == null) {
      _set(const StartNothingChanged(_notOffered));
      return;
    }
    if (ref.read(instanceConfigProvider).localCopy != null) {
      _set(const StartNothingChanged(_alreadyKept));
      return;
    }
    if (_blockedByStorage()) return;

    final opened = await ref.read(localCoreSessionOpenerProvider)();
    final LocalCoreSession session;
    switch (opened) {
      case Failure():
        _set(StartFailed(_widened(opened)));
        return;
      case Success(:final value):
        session = value;
    }
    _session = session;
    _origin = origin;
    if (!ref.mounted) return;

    if (await _openedWithStoredKey(
      session,
      origin,
      failed: (failure) => StartFailed(failure),
    )) {
      return;
    }
    await _fromVacancy(session, origin);
  }

  /// Review Focus 4: a key without a marker is a start that did not finish
  /// here — or one that finished just before its marker was written. The
  /// core tells which. Answers whether that decided the start (the copy
  /// kept, or the state set; a failure as [failed] says); otherwise what
  /// the core holds decides.
  Future<bool> _openedWithStoredKey(
    LocalCoreSession session,
    _Origin origin, {
    required StartCopyState Function(Failure<Object?> failure) failed,
  }) async {
    final keys = ref.read(deviceKeyStoreProvider);
    final String? stored;
    try {
      stored = await keys.read();
    } on Object {
      _set(failed(_keyNotKept));
      return true;
    }
    if (stored == null || stored.isEmpty) return false;
    switch (await session.openReplica(stored)) {
      case Success(:final value):
        if (value.serverAddress != origin.address ||
            value.subject != origin.subject) {
          _set(const StartFailed(_anotherAccountsCopy));
          return true;
        }
        // Opened while its import still runs, or before an interrupted one
        // was undone: not a copy yet. The key stays for next time.
        if (!value.ready) {
          _set(
            const StartFailed(
              Failure(
                message: copyStartNotFinished,
                kind: FailureKind.unreachable,
                code: importOutcomeUnknownCode,
              ),
            ),
          );
          return true;
        }
        await _closeSession();
        await _finish(origin);
        return true;
      case Failure(code: notAReplicaCode):
        await _clearKey(keys);
        return false;
      // The core holds a copy the key doesn't open: not this device's, so
      // it is what the core holds that decides. The key stays until a start
      // replaces it.
      case Failure(kind: FailureKind.unauthenticated):
        return false;
      case final Failure<Object?> failure:
        _set(failed(failure));
        return true;
    }
  }

  /// A74: the token store reset the secure storage in this run, which
  /// dropped any device key; the reset's options hold until the app ends,
  /// and a key written now could be wiped by the next error. Or the storage
  /// can't be used at all in this run (UC-11 AF-04), and no key can be kept
  /// in it. Either way a restart learns the storage again. Said before the
  /// core is asked anything or anything is downloaded; answers whether the
  /// start stopped. Signing in, the server and local mode go on.
  bool _blockedByStorage() {
    final health = ref.read(secureStorageHealthProvider);
    if (!health.resetThisRun && health.usable) return false;
    _set(const StartNothingChanged(startBlockedAfterStorageReset));
    return true;
  }

  /// The device key's storage failed a read or a write during a start: the
  /// start fails, nothing downloaded, and may be tried again.
  static const _keyNotKept = Failure<Object?>(
    message: startBlockedAfterStorageReset,
    kind: FailureKind.unreachable,
  );

  /// Clears the device key, as far as the storage lets it: a key left
  /// behind is one the next start tries first, and clears when the core
  /// holds no copy for it.
  static Future<void> _clearKey(DeviceKeyStore keys) async {
    try {
      await keys.clear();
    } on Object {
      // Left for the next start.
    }
  }

  /// What the core holds decides, before anything is downloaded: the core
  /// refuses a start (`core-not-empty`) for anything but an empty core, and
  /// only once the server's archive is in hand.
  Future<void> _fromVacancy(LocalCoreSession session, _Origin origin) async {
    final vacancy = await session.replicaVacancy();
    if (!ref.mounted) return;
    await _onVacancy(session, origin, vacancy);
  }

  Future<void> _onVacancy(
    LocalCoreSession session,
    _Origin origin,
    Result<CoreVacancy> vacancy,
  ) async {
    switch (vacancy) {
      // A start's import is still pending or running in the core.
      case Failure(code: coreNotEmptyCode):
        _set(const StartFailed(_coreHoldsACopy));
      case Failure():
        _set(StartFailed(_widened(vacancy)));
      case Success(value: CoreVacancy.vacant):
        await _take(session, origin);
      case Success(value: CoreVacancy.localAccount):
        final settled = await localDataSettledSubjects(
          ref.read(preferencesStoreProvider),
          origin.address,
        );
        _set(StartNeedsPassword(saveFirst: !settled.contains(origin.subject)));
      // What a copy kept as local data left, for the local account made
      // next to adopt: the user's, so never offered for discarding.
      case Success(value: CoreVacancy.keptData):
        _set(const StartKeepsKeptData());
      // A copy this device has no key for (the key it holds was tried
      // first), or what no account here opens.
      case Success(value: CoreVacancy.replica || CoreVacancy.leftovers):
        _set(const StartBlockedByUnownedData());
    }
  }

  /// Steps 6 to 11: the key, the server's archive, the core's start, the
  /// marker and the device's choice. Any failure after the key is written
  /// clears it, except a start whose end is unknown.
  Future<void> _take(LocalCoreSession session, _Origin origin) async {
    if (!ref.mounted) return;
    // Never a key written into a storage reset in this run.
    if (_blockedByStorage()) return;
    final keys = ref.read(deviceKeyStoreProvider);
    final key = newDeviceKey();
    try {
      await keys.write(key);
    } on Object {
      // Nothing written, and nothing downloaded.
      _set(StartFailed(_keyNotKept));
      return;
    }

    _working(StartStep.makingServerCopy);
    if (!ref.mounted) return _clearKey(keys);
    final downloaded = await downloadServerArchive(
      ref,
      // Explicitly the server's: never the core's archive.
      exports: HttpPersonalExportRepository.fromDio(
        ref.read(serverDioProvider),
      ),
      onReady: () => _working(StartStep.downloading),
    );
    final PersonalArchive archive;
    switch (downloaded) {
      case Failure():
        await _clearKey(keys);
        _set(StartFailed(_widened(downloaded)));
        return;
      case Success(:final value):
        archive = value;
    }
    if (!_unchanged(origin)) {
      await _clearKey(keys);
      _set(const StartNothingChanged(_accountChanged));
      return;
    }

    _working(StartStep.puttingOnDevice);
    final started = await session.startReplica(
      serverAddress: origin.address,
      subject: origin.subject,
      deviceKey: key,
      archive: archive,
    );
    // M4, BR-50: the account or server changed while the core started. The
    // copy just made is the earlier account's: ended with the token the
    // start left, before the session closes, and never marked.
    if (started is Success && !_unchanged(origin)) {
      final ended = await session.endReplica();
      await _closeSession();
      // Not ended: the key stays, so the next start finds the leftover.
      if (ended is Success) await _clearKey(keys);
      _set(const StartNothingChanged(_accountChanged));
      return;
    }
    await _closeSession();
    if (started case Failure(:final code)) {
      // A refused or failed start left the core as it was. One whose end is
      // unknown may have made the copy: its key opens it next time.
      if (code != importOutcomeUnknownCode) await _clearKey(keys);
      _set(StartFailed(_widened(started)));
      return;
    }
    await _finish(origin);
  }

  /// The copy is complete: its marker, then the device's choice.
  Future<void> _finish(_Origin origin) async {
    if (!ref.mounted) return;
    // M4: never a marker for an account no longer signed in.
    if (!_unchanged(origin)) {
      _set(const StartNothingChanged(_accountChanged));
      return;
    }
    final instance = ref.read(instanceConfigProvider.notifier);
    final mode = ref.read(deviceModeProvider.notifier);
    await instance.useLocalCopy(
      LocalCopyMarker(address: origin.address, subject: origin.subject),
    );
    await mode.choose(DeviceMode.keepCopy);
    _set(const StartDone());
  }

  Future<Result<void>> _refresh() async {
    final instance = ref.read(instanceConfigProvider);
    final marker = instance.localCopy;
    if (!instance.holdsLocalCopy || marker == null) return _noCopyToRefresh;
    // FR-SE-36, BR-49: only for the copy's own account, verified.
    if (!_copyAccountVerified(marker)) return _needsSignIn;
    final replica = ref.read(replicaRepositoryProvider);
    final access = ref.read(localCopyAccessProvider.notifier);
    final markers = ref.read(instanceConfigProvider.notifier);
    final keys = ref.read(deviceKeyStoreProvider);
    final wait = ref.read(dataMoveWaitProvider);
    final timers = ref.read(syncTimersProvider);
    final dispatcher = ref.read(coreDispatcherProvider);
    final exports = HttpPersonalExportRepository.fromDio(
      ref.read(serverDioProvider),
    );

    // What the fresh start needs, before anything is downloaded or ended.
    final key = await keys.read();
    if (key == null || key.isEmpty || dispatcher == null) {
      return _noCopyToRefresh;
    }

    // 1. Only with nothing left to send.
    final before = await replica.state();
    switch (before) {
      case Failure():
        return _widened(before);
      case Success(:final value) when value.pending != 0:
        return _outboxNotEmpty;
      // A44: conflicts are the device's writes held for Redo; `end` would
      // delete them.
      case Success(:final value) when value.conflicts != 0:
        return _conflictsUnresolved;
      case Success():
    }

    // 2. The server's archive, whole, before anything is ended.
    if (!ref.mounted) return _noCopyToRefresh;
    final downloaded = await downloadServerArchive(ref, exports: exports);
    final PersonalArchive archive;
    switch (downloaded) {
      case Failure():
        return _widened(downloaded);
      case Success(:final value):
        archive = value;
    }
    if (!_copyAccountVerified(marker)) return _needsSignIn;

    // 3. Marked, then closed to writes (beginRefresh), then drained of the
    // gated requests already past the gate, and only then checked again: a
    // write that reached the core is seen here. `end` itself does not look
    // at the outbox. The refresh's own calls go through the ungated
    // replicaDio, so they are not counted and are not held.
    await markers.markLocalCopyEnding(LocalCopyEnding.refresh);
    access.beginRefresh();
    Future<Result<void>> keep(Failure<void> why) async {
      await access.endRefresh();
      await _clearEnding(markers, marker);
      return why;
    }

    // A45: bounded, so a core call that never ends can't keep the copy
    // closed. What is still on its way lands in the copy kept as it was.
    if (!await drainedWithin(access, timers, refreshDrainBound)) {
      return keep(_copyBusy);
    }

    final again = await replica.state();
    switch (again) {
      case Failure():
        return keep(_widened(again));
      case Success(:final value) when value.pending != 0:
        return keep(_outboxNotEmpty);
      case Success(:final value) when value.conflicts != 0:
        return keep(_conflictsUnresolved);
      case Success():
    }
    if (!_copyAccountVerified(marker)) return keep(_needsSignIn);

    // 4. Ended: one transaction in the core, so a refusal leaves the copy as
    // it was.
    final ended = await replica.end(keep: false, discardPending: false);
    if (ended case Failure(:final code) when code == _outboxNotEmpty.code) {
      // A write landed since the state read: send first, as before.
      return keep(_outboxNotEmpty);
    }
    if (ended case Failure(:final kind, :final code)) {
      return keep(Failure(message: freshCopyNotTaken, kind: kind, code: code));
    }

    // 5. Started again in the app's own core, with the same key: not through
    // the copy's session, which ended with it.
    final tokens = InMemoryTokenStore();
    final coreDio = ApiClientFactory(
      baseUrl: 'core://fortuna/',
      tokenStore: tokens,
      offlineDispatcher: dispatcher,
    ).create();
    final Result<ImportOutcome> started;
    try {
      started = await startCoreReplica(
        coreDio,
        tokens,
        wait,
        serverAddress: marker.address,
        subject: marker.subject,
        deviceKey: key,
        archive: archive,
      );
    } finally {
      await tokens.clear();
      coreDio.close(force: true);
    }

    // 6. Opened again, whatever came of it. The marker keeps `ending:
    // refresh` until the fresh copy is open and complete.
    await access.endRefresh();
    final opened =
        ref.mounted && ref.read(localCopyAccessProvider) is CopyAccessOpen;
    switch (started) {
      case Failure(:final kind, :final code)
          when code == importOutcomeUnknownCode:
        // Its end is not known: an open copy with a cursor finished.
        final now = opened ? await replica.state() : null;
        if (now case Success(:final value) when value.ready) break;
        return Failure(
          message: freshCopyOutcomeUnknown,
          kind: kind,
          code: code,
        );
      case Failure(:final message, :final kind, :final code):
        return Failure(
          message: '$freshCopyFailed $message',
          kind: kind,
          code: code,
        );
      case Success():
        if (!opened) return _noCopyToRefresh;
    }
    await _clearEnding(markers, marker);
    return const Success(null);
  }

  /// Whether the session is the copy's account, verified by the server.
  bool _copyAccountVerified(LocalCopyMarker marker) =>
      ref.mounted &&
      switch (ref.read(sessionProvider)) {
        SignedIn(:final server, :final subjectReference) =>
          server == ServerSession.verified &&
              subjectReference == marker.subject,
        _ => false,
      };

  /// Rewrites the marker as it was before the refresh.
  Future<void> _clearEnding(
    InstanceConfigController markers,
    LocalCopyMarker marker,
  ) => markers.useLocalCopy(marker.withoutEnding());

  Future<bool> _eligible() async {
    try {
      return await ref.refresh(localCopyEligibilityProvider.future);
    } on Object {
      return false;
    }
  }

  /// Saves this device's [archive] where the user chooses; on the web the
  /// user then confirms it. Answers whether it is saved; when not, the state
  /// is [StartNothingChanged].
  Future<bool> _saved(PersonalArchive archive) async {
    final day = ref.now().toUtc().toIso8601String().substring(0, 10);
    final fileName = 'fortuna-this-device-data-$day.zip';
    final saved = await ref
        .read(archiveSaverProvider)
        .save(
          PersonalArchive(
            bytes: archive.bytes,
            fileName: fileName,
            contentType: archive.contentType,
          ),
        );
    if (saved case Failure(:final message)) {
      _set(StartNothingChanged(message));
      return false;
    }
    if (ref.mounted && ref.read(archiveSaveUnconfirmedProvider)) {
      if (!await _ask(StartConfirmSave(fileName))) {
        _set(StartNothingChanged('$fileName was not saved.'));
        return false;
      }
    }
    return true;
  }

  _Origin? _currentOrigin() => switch (ref.read(sessionProvider)) {
    SignedIn(:final mode, :final subjectReference) when mode != AppMode.local =>
      (
        address: ref.read(instanceConfigProvider).address,
        subject: subjectReference,
      ),
    _ => null,
  };

  bool _unchanged(_Origin origin) => ref.mounted && _currentOrigin() == origin;

  void _storageAnswered(bool persistent) {
    _storagePersistent = persistent;
    final current = ref.mounted ? state : null;
    if (current is StartWorking) _working(current.step);
  }

  void _working(StartStep step) =>
      _set(StartWorking(step, storagePersistent: _storagePersistent));

  Future<bool> _ask(StartCopyState question) {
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

  Future<void> _closeSession() async {
    final session = _session;
    _session = null;
    await session?.close();
  }

  void _set(StartCopyState next) {
    if (!ref.mounted) return;
    // A52: an outcome reached after the session changed is the earlier
    // account's, not the one signed in now.
    if (_isOutcome(next) && _currentOrigin() != _startedFor) {
      _origin = null;
      state = const StartIdle();
      return;
    }
    state = next;
  }

  /// What a start came to is shown, until dismissed.
  bool get _outcomeShown => _isOutcome(state);

  /// Whether an automatic start may run: nothing shown, or an outcome the
  /// next attempt replaces. Not what only the user's action changes: data
  /// no account here opens, its discard refused or not (M3), or the data an
  /// earlier copy kept. Those wait until the user acts or dismisses them.
  bool get _retryable =>
      state is StartIdle ||
      (_outcomeShown &&
          state is! StartBlockedByUnownedData &&
          state is! StartKeepsKeptData);

  static bool _isOutcome(StartCopyState state) =>
      state is StartDone ||
      state is StartNothingChanged ||
      state is StartBlockedByUnownedData ||
      state is StartKeepsKeptData ||
      state is StartFailed;

  static Failure<T> _widened<T>(Failure<Object?> failure) => Failure<T>(
    message: failure.message,
    kind: failure.kind,
    code: failure.code,
    details: failure.details,
  );
}
