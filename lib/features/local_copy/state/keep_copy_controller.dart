/// Keeping this device's copy as a local account when the subscription ends
/// (UC-61, FR-SY-17).
///
/// In order:
/// 1. The unsent changes are counted and told ([KeepCopyTold]): the pending
///    ones stay in this device's data and never reach the server; the
///    conflicts are told apart, since the end drops them (fortuna-docs #24
///    Q7). Nothing is dropped yet.
/// 2. The local account's form is checked, as UC-06 checks it.
/// 3. Under `SyncController.exclusive` (A15): the marker is marked
///    `ending: keep` (A8a), the copy's gate closed and drained (A54), the
///    unsent changes counted again (the figures follow the recount), and
///    `replica.end(keep: true)` asked. It drops the outbox, the conflicts,
///    the marker in the core and the key's hash, and keeps the records.
/// 4. `POST /api/local-accounts` on a plain core `dio` over the main
///    dispatcher (F1): the end ended every session of the copy, so the
///    copy's own `dio` would renew through `replica/open`, which answers
///    `not-a-replica`. Then the codes ([KeepCopyCodesShown]), once.
/// 5. Once the codes are kept, that is written first (`ending: kept`, A63);
///    then the device's choice is server only, the key cleared, and the
///    marker removed with local mode in one write (A62); then the server's
///    session is signed out (the plain sign-out: with the marker gone
///    nothing is erased).
/// 6. The local sign-in with the same name and secret, as a move down does
///    it.
///
/// A refused account leaves [KeepCopyNeedsAccount] with the reason; trying
/// again only creates the account, unless the core says one exists. A start
/// that finds the core no longer a copy comes back ([needsAccount],
/// [codesKept]): with `ending: keep` to the form, or, where the account was
/// made and its codes never confirmed, to its name and secret, which get it
/// new codes, shown once ([KeepCopyNeedsSecret], A63); with `ending: kept`
/// straight to the hand-over, never with new codes.
///
/// A66: a user who forgot the secret is never held there. A saved recovery
/// code and a new secret get the new codes as well, as UC-08 recovers
/// ([KeepCopyNeedsRecovery]); and, once told plainly what it means
/// ([KeepCopyConfirmWithoutCodes]), the hand-over finishes without new
/// codes and leaves the user at the local sign-in, whose recovery is there.
///
/// An end whose answer says nothing of it (a throw, a failure with no code)
/// asks the core's state: not a copy is the end done; a state that can't be
/// read either leaves `ending: keep` for the next start to tell.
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
import '../../../core/storage/token_store.dart';
import '../../auth/data/local_account_repository.dart';
import '../../auth/state/local_sign_in_controller.dart';
import '../../billing/data/data_import_repository.dart'
    show dataMoveWaitProvider;
import '../../billing/data/local_core_session.dart' show notAReplicaCode;
import '../data/replica_providers.dart';
import '../ui/local_copy_texts.dart';
import 'device_mode.dart';
import 'local_copy_eraser.dart' show EndOutcome, endOutcome;
import 'sync_controller.dart';

@immutable
sealed class KeepCopyState {
  const KeepCopyState();
}

/// Nothing asked, or the last outcome dismissed.
final class KeepCopyIdle extends KeepCopyState {
  const KeepCopyIdle();
}

/// Step 1: [unsent] changes made on this device won't reach the server and
/// stay in its data; [conflicts], changes the server refused, won't be kept
/// (the end drops them). The form for the local account; nothing is dropped
/// yet. [reason] says why the form was not taken.
@immutable
final class KeepCopyTold extends KeepCopyState {
  const KeepCopyTold(this.unsent, {this.conflicts = 0, this.reason});

  /// The pending changes: they stay on this device.
  final int unsent;

  /// The conflicts: dropped by the end (fortuna-docs #24 Q7).
  final int conflicts;
  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is KeepCopyTold &&
      other.unsent == unsent &&
      other.conflicts == conflicts &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(unsent, conflicts, reason);
}

/// The copy ended keeping its records, and has no local account yet:
/// [reason] says why the last one was refused.
@immutable
final class KeepCopyNeedsAccount extends KeepCopyState {
  const KeepCopyNeedsAccount({this.reason});

  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is KeepCopyNeedsAccount && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;
}

/// The local account was made and its codes were never confirmed (the app
/// stopped while they were shown, A63): its name and secret get it new
/// codes. [reason] is the core's words for the last attempt.
@immutable
final class KeepCopyNeedsSecret extends KeepCopyState {
  const KeepCopyNeedsSecret({this.reason});

  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is KeepCopyNeedsSecret && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;
}

/// A66: the codes never confirmed, and the secret forgotten: the name, a
/// saved recovery code and a new secret get new codes, as UC-08 recovers.
/// [reason] is the core's words for the last attempt.
@immutable
final class KeepCopyNeedsRecovery extends KeepCopyState {
  const KeepCopyNeedsRecovery({this.reason});

  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is KeepCopyNeedsRecovery && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;
}

/// A66: about to finish without new codes; the user is told first what
/// that means.
@immutable
final class KeepCopyConfirmWithoutCodes extends KeepCopyState {
  const KeepCopyConfirmWithoutCodes();

  @override
  bool operator ==(Object other) => other is KeepCopyConfirmWithoutCodes;

  @override
  int get hashCode => (KeepCopyConfirmWithoutCodes).hashCode;
}

/// Under way.
final class KeepCopyWorking extends KeepCopyState {
  const KeepCopyWorking();
}

/// The local account is made: its recovery codes, shown once.
final class KeepCopyCodesShown extends KeepCopyState {
  const KeepCopyCodesShown(this.account);

  final CreatedLocalAccount account;
}

/// The copy is the local account's, in local mode. [message], when given,
/// says what is left to do (the local sign-in did not happen on its own).
@immutable
final class KeepCopyDone extends KeepCopyState {
  const KeepCopyDone({this.message});

  final String? message;

  @override
  bool operator ==(Object other) =>
      other is KeepCopyDone && other.message == message;

  @override
  int get hashCode => message.hashCode;
}

/// What could not be done. With [retry], the local account is made and the
/// handing over is tried again ([KeepCopyController.retry]); without it,
/// the copy is as it was.
final class KeepCopyFailed extends KeepCopyState {
  const KeepCopyFailed(this.failure, {this.retry = false});

  final Failure<Object?> failure;
  final bool retry;
}

/// How far the keep has got in the core.
enum _Stage {
  /// Nothing ended: the copy is as it was.
  before,

  /// `end(keep: true)` ran: the records wait for their local account.
  ended,

  /// The local account owns the records.
  created,
}

const _lockReleaseDelay = Duration(milliseconds: 500);
const _localSignInAttempts = 3;

final keepCopyControllerProvider =
    NotifierProvider<KeepCopyController, KeepCopyState>(KeepCopyController.new);

class KeepCopyController extends Notifier<KeepCopyState> {
  _Stage _stage = _Stage.before;
  bool _busy = false;

  /// Asked to stop before the end (AF-01, a cancel while counting).
  bool _cancelled = false;

  int _unsent = 0;
  int _conflicts = 0;

  /// The local account's name and secret, from its creation to the local
  /// sign-in; held in memory only.
  String? _name;
  String? _secret;

  /// The unsent changes told, as the recount right before the end found
  /// them (A15). They stay in this device's data.
  int get unsent => _unsent;

  /// The conflicts told, recounted as [unsent] is: the end drops them, so
  /// they are not kept (fortuna-docs #24 Q7).
  int get conflicts => _conflicts;

  @override
  KeepCopyState build() {
    // A keep not begun in the core is the copy's account's only.
    ref.listen(sessionProvider, (_, next) {
      if (_stage != _Stage.before || state is KeepCopyIdle) return;
      if (!_isCopyAccount(next)) cancel();
    });
    return const KeepCopyIdle();
  }

  /// UC-61 step 1: *Keep this device's copy* chosen on the gate.
  Future<void> begin() async {
    if (_busy || !_mayBegin) return;
    final instance = ref.read(instanceConfigProvider);
    final marker = instance.localCopy;
    if (!instance.holdsLocalCopy || marker == null) return;
    if (!_isCopyAccount(ref.read(sessionProvider))) return;
    switch (marker.ending) {
      case null:
        break;
      // A keep under way: the start-up resolver goes on with it.
      case LocalCopyEnding.keep || LocalCopyEnding.kept:
        return;
      // M6: another ending whose end wasn't known holds the copy until the
      // next start finishes it: said, not silently ignored.
      case LocalCopyEnding.erase ||
          LocalCopyEnding.refresh ||
          LocalCopyEnding.eraseAccount:
        state = const KeepCopyFailed(
          Failure(message: keepBlockedByEnding, kind: FailureKind.conflict),
        );
        return;
    }
    _busy = true;
    _cancelled = false;
    _stage = _Stage.before;
    state = const KeepCopyWorking();
    try {
      final counted = await ref.read(replicaRepositoryProvider).state();
      if (!ref.mounted) return;
      if (_cancelled) {
        state = const KeepCopyIdle();
        return;
      }
      switch (counted) {
        case Success(:final value):
          _unsent = value.pending;
          _conflicts = value.conflicts;
          state = KeepCopyTold(_unsent, conflicts: _conflicts);
        case Failure():
          state = KeepCopyFailed(_notKept(counted));
      }
    } finally {
      _busy = false;
    }
  }

  /// Steps 2 to 4: the form, the end (once) and the local account.
  Future<void> keep({required String name, required String secret}) async {
    final asked = state;
    if (_busy || (asked is! KeepCopyTold && asked is! KeepCopyNeedsAccount)) {
      return;
    }
    final invalid = name.trim().isEmpty
        ? enterAccountName
        : secret.isEmpty
        ? enterAccountSecret
        : null;
    if (invalid != null) {
      state = asked is KeepCopyTold
          ? KeepCopyTold(
              asked.unsent,
              conflicts: asked.conflicts,
              reason: invalid,
            )
          : KeepCopyNeedsAccount(reason: invalid);
      return;
    }

    _busy = true;
    _cancelled = false;
    try {
      state = const KeepCopyWorking();
      if (_stage == _Stage.before) {
        final stopped = await ref
            .read(syncControllerProvider.notifier)
            .exclusive(_endKeeping);
        if (!ref.mounted) return;
        if (stopped != null) {
          state = stopped;
          return;
        }
        _stage = _Stage.ended;
      }
      await _create(name.trim(), secret);
    } finally {
      _busy = false;
    }
  }

  /// Step 5 onwards, once the codes are kept.
  Future<void> confirmCodes() async {
    if (_busy || state is! KeepCopyCodesShown) return;
    await _finish();
  }

  /// The handing over again, after it failed with the account made.
  Future<void> retry() async {
    final failed = state;
    if (_busy || failed is! KeepCopyFailed || !failed.retry) return;
    await _finish();
  }

  /// Leaves the keep while nothing is ended, or an outcome.
  void cancel() {
    if (_stage != _Stage.before) return;
    if (_busy) {
      _cancelled = true;
      return;
    }
    if (state is! KeepCopyIdle) state = const KeepCopyIdle();
  }

  /// AF-01: the subscription admits the server again. A keep not ended in
  /// the core is left, and sync goes on.
  void subscribedAgain() {
    cancel();
    if (ref.read(instanceConfigProvider).holdsLocalCopy) {
      unawaited(ref.read(syncControllerProvider.notifier).requestCycle());
    }
  }

  /// FR-SY-17: a start found the marker at `ending: keep` and the core no
  /// longer a copy, so the end ran and the account is still to be made. One
  /// made before the app stopped is used as it is: the local sign-in takes
  /// its name and secret.
  Future<void> needsAccount() async {
    if (_busy || _stage != _Stage.before) return;
    _stage = _Stage.ended;
    _unsent = 0;
    _conflicts = 0;
    // Working until the core says: no form shows before it is known.
    state = const KeepCopyWorking();
    _busy = true;
    final Result<bool> exists;
    try {
      exists = await _withCoreAccounts((accounts, _) => accounts.exists());
    } finally {
      _busy = false;
    }
    if (!ref.mounted) return;
    state = exists is Success<bool> && exists.value
        ? const KeepCopyNeedsSecret()
        : const KeepCopyNeedsAccount();
  }

  /// A start found `ending: kept`: the account was made and its codes
  /// confirmed. The hand-over is finished, with no new codes (A63).
  Future<void> codesKept() async {
    if (_busy || _stage != _Stage.before) return;
    _stage = _Stage.created;
    _unsent = 0;
    _conflicts = 0;
    await _finish();
  }

  /// A63: new codes for the account made, whose codes were never confirmed.
  /// The core asks for a session of the account (its name and secret) and
  /// the secret again.
  Future<void> renewCodes({
    required String name,
    required String secret,
  }) async {
    if (_busy || state is! KeepCopyNeedsSecret) return;
    final invalid = name.trim().isEmpty
        ? enterAccountName
        : secret.isEmpty
        ? enterAccountSecret
        : null;
    if (invalid != null) {
      state = KeepCopyNeedsSecret(reason: invalid);
      return;
    }
    _busy = true;
    state = const KeepCopyWorking();
    try {
      final renewed = await _withCoreAccounts((accounts, tokens) async {
        final session = await accounts.authenticate(
          name: name.trim(),
          secret: secret,
        );
        switch (session) {
          case Failure(:final message, :final kind, :final code):
            return Failure<CreatedLocalAccount>(
              message: message,
              kind: kind,
              code: code,
            );
          case Success(:final value):
            await tokens.write(value);
        }
        return accounts.regenerateRecoveryCodes(secret: secret);
      });
      if (!ref.mounted) return;
      switch (renewed) {
        case Failure(:final message):
          state = KeepCopyNeedsSecret(reason: message);
        case Success(:final value):
          _stage = _Stage.created;
          _name = name.trim();
          _secret = secret;
          state = KeepCopyCodesShown(value);
      }
    } finally {
      _busy = false;
    }
  }

  /// A66: the codes' form with a saved recovery code, in place of the
  /// secret.
  void useRecoveryCode() {
    if (_busy) return;
    if (state is KeepCopyNeedsSecret || state is KeepCopyConfirmWithoutCodes) {
      state = const KeepCopyNeedsRecovery();
    }
  }

  /// A66: back to the codes' form with the secret.
  void useSecret() {
    if (_busy) return;
    if (state is KeepCopyNeedsRecovery ||
        state is KeepCopyConfirmWithoutCodes) {
      state = const KeepCopyNeedsSecret();
    }
  }

  /// A66: the warning before finishing without new codes.
  void askContinueWithoutCodes() {
    if (_busy) return;
    if (state is KeepCopyNeedsSecret || state is KeepCopyNeedsRecovery) {
      state = const KeepCopyConfirmWithoutCodes();
    }
  }

  /// A66: the hand-over without new codes, once warned. `ending: kept` is
  /// written, local mode chosen, and the user left at the local sign-in.
  Future<void> continueWithoutCodes() async {
    if (_busy || state is! KeepCopyConfirmWithoutCodes) return;
    _stage = _Stage.created;
    _name = null;
    _secret = null;
    await _finish();
  }

  /// A66: new codes through a saved recovery code, as UC-08 recovers: the
  /// code is spent and the secret replaced, then the codes regenerated with
  /// the new secret in the recovered session, and shown once.
  Future<void> recoverWithCode({
    required String name,
    required String recoveryCode,
    required String newSecret,
  }) async {
    if (_busy || state is! KeepCopyNeedsRecovery) return;
    final invalid = name.trim().isEmpty
        ? enterTheAccountName
        : recoveryCode.trim().isEmpty
        ? enterRecoveryCode
        : newSecret.isEmpty
        ? chooseNewSecret
        : null;
    if (invalid != null) {
      state = KeepCopyNeedsRecovery(reason: invalid);
      return;
    }
    _busy = true;
    state = const KeepCopyWorking();
    var recovered = false;
    try {
      final renewed = await _withCoreAccounts((accounts, tokens) async {
        final session = await accounts.recover(
          name: name.trim(),
          recoveryCode: recoveryCode.trim(),
          newSecret: newSecret,
        );
        switch (session) {
          case Failure(:final message, :final kind, :final code):
            return Failure<CreatedLocalAccount>(
              message: message,
              kind: kind,
              code: code,
            );
          case Success(:final value):
            recovered = true;
            await tokens.write(value.token);
        }
        return accounts.regenerateRecoveryCodes(secret: newSecret);
      });
      if (!ref.mounted) return;
      switch (renewed) {
        // Recovered, and no new codes: the secret is the new one now, and
        // the secret's form gets the codes with it. Said plainly (T15): the
        // code is spent and the secret changed, whatever the core said.
        case Failure() when recovered:
          state = const KeepCopyNeedsSecret(reason: recoveredNoNewCodes);
        case Failure(:final message):
          state = KeepCopyNeedsRecovery(reason: message);
        case Success(:final value):
          _stage = _Stage.created;
          _name = name.trim();
          _secret = newSecret;
          state = KeepCopyCodesShown(value);
      }
    } finally {
      _busy = false;
    }
  }

  // ---------------------------------------------------------------------

  bool get _mayBegin => switch (state) {
    _ when _stage != _Stage.before => false,
    KeepCopyIdle() || KeepCopyDone() => true,
    KeepCopyFailed(:final retry) => !retry,
    _ => false,
  };

  bool _isCopyAccount(SessionState session) {
    final marker = ref.read(instanceConfigProvider).localCopy;
    return session is SignedIn &&
        session.mode != AppMode.local &&
        marker != null &&
        session.subjectReference == marker.subject;
  }

  /// Step 3, under the lock: answers what stopped the keep, or `null` once
  /// the copy has ended keeping its records. Whatever comes of it, it ends
  /// with [LocalCopyAccess.reset], which ends the hold and opens the gate;
  /// after the end the access is opened again, and says `not-a-replica`.
  Future<KeepCopyState?> _endKeeping() async {
    final instance = ref.read(instanceConfigProvider);
    final marker = instance.localCopy;
    if (!instance.holdsLocalCopy || marker == null) return const KeepCopyIdle();
    final markers = ref.read(instanceConfigProvider.notifier);
    final access = ref.read(localCopyAccessProvider.notifier);
    final replica = ref.read(replicaRepositoryProvider);
    final timers = ref.read(syncTimersProvider);
    var ended = false;

    // The marker as it was before the ending was marked.
    Future<void> unmark() async {
      try {
        await markers.useLocalCopy(marker);
      } on Object catch (error, stack) {
        _report(error, stack);
      }
    }

    try {
      await markers.markLocalCopyEnding(LocalCopyEnding.keep);
      access.beginClosing();
      if (!await drainedWithin(access, timers, drainBound)) {
        await unmark();
        return const KeepCopyFailed(
          Failure(message: keepCopyBusy, kind: FailureKind.unreachable),
        );
      }

      // Counted again: a write may have landed since the user was told.
      final again = await replica.state();
      switch (again) {
        case Success(:final value):
          // Under the lock, with the gate drained: what the end acts on.
          // A write since the user was told is counted, and a change the
          // server refused meanwhile moves to the conflicts.
          _unsent = value.pending;
          _conflicts = value.conflicts;
        // The core holds no copy: an end already ran.
        case Failure(:final code) when code == notAReplicaCode:
          ended = true;
          return null;
        case Failure():
          await unmark();
          return KeepCopyFailed(_notKept(again));
      }
      if (_cancelled || !ref.mounted) {
        await unmark();
        return const KeepCopyIdle();
      }

      Result<void> answer;
      var unclear = false;
      try {
        answer = await replica.end(keep: true);
      } on Object catch (error, stack) {
        _report(error, stack);
        unclear = true;
        answer = const Failure(
          message: copyCouldNotBeOpened,
          kind: FailureKind.serverError,
        );
      }
      if (answer case Failure(:final code) when code != notAReplicaCode) {
        // An answer that says nothing of the end (a throw, no code): the
        // core says whether it ran before the marker is unmarked.
        final outcome = unclear || code == null
            ? await endOutcome(ref)
            : EndOutcome.notEnded;
        switch (outcome) {
          case EndOutcome.ended:
            ended = true;
            return null;
          // Not known: `ending: keep` stays, and the next start tells.
          case EndOutcome.unknown:
            return const KeepCopyFailed(
              Failure(
                message: keepCopyEndUnknown,
                kind: FailureKind.unreachable,
              ),
            );
          case EndOutcome.notEnded:
            await unmark();
            return KeepCopyFailed(_notKept(answer));
        }
      }
      ended = true;
      return null;
    } on Object catch (error, stack) {
      // Storage that failed. After the end, the marker keeps `ending: keep`
      // for the account to be made, now or at the next start.
      _report(error, stack);
      if (ended) return null;
      await unmark();
      return const KeepCopyFailed(
        Failure(message: keepCopyNotKept, kind: FailureKind.serverError),
      );
    } finally {
      if (ref.mounted) {
        access.reset();
        if (ended) await access.open();
      }
    }
  }

  /// Step 4: the local account, on a plain core `dio` (F1).
  Future<void> _create(String name, String secret) async {
    final created = await _withCoreAccounts(
      (accounts, _) => accounts.create(displayName: name, secret: secret),
    );
    if (!ref.mounted) return;
    switch (created) {
      case Failure(:final message):
        // One made already (an earlier attempt whose answer was lost) is
        // used: its codes are asked for again (A63).
        final exists = await _withCoreAccounts(
          (accounts, _) => accounts.exists(),
        );
        if (!ref.mounted) return;
        state = exists is Success<bool> && exists.value
            ? const KeepCopyNeedsSecret()
            : KeepCopyNeedsAccount(reason: message);
      case Success(:final value):
        _stage = _Stage.created;
        _name = name;
        _secret = secret;
        state = KeepCopyCodesShown(value);
    }
  }

  /// Runs [call] against the local accounts of the app's own core, through
  /// a `dio` of its own over the main dispatcher, with no session.
  Future<Result<T>> _withCoreAccounts<T>(
    Future<Result<T>> Function(
      LocalAccountRepository accounts,
      TokenStore tokens,
    )
    call,
  ) async {
    final dispatcher = ref.read(coreDispatcherProvider);
    if (dispatcher == null) {
      return const Failure(
        message: copyCouldNotBeOpened,
        kind: FailureKind.unreachable,
      );
    }
    final tokens = InMemoryTokenStore();
    final dio = ApiClientFactory(
      baseUrl: 'core://fortuna/',
      tokenStore: tokens,
      offlineDispatcher: dispatcher,
    ).create();
    try {
      return await call(HttpLocalAccountRepository.fromDio(dio), tokens);
    } finally {
      await tokens.clear();
      dio.close(force: true);
    }
  }

  /// Steps 5 and 6. Each part that is done stays done, so a retry goes on
  /// from where this stopped.
  Future<void> _finish() async {
    _busy = true;
    state = const KeepCopyWorking();
    try {
      final markers = ref.read(instanceConfigProvider.notifier);
      final marker = ref.read(instanceConfigProvider).localCopy;
      // A63: the codes are confirmed, and that is kept before anything else,
      // so a start never makes new ones for codes already saved.
      if (marker != null && marker.ending != LocalCopyEnding.kept) {
        await markers.markLocalCopyEnding(LocalCopyEnding.kept);
      }
      if (ref.read(instanceConfigProvider).mode != AppMode.local) {
        await ref
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.serverOnly);
        await ref.read(deviceKeyStoreProvider).clear();
        // A62: the marker and local mode in one write. Refused, neither is
        // done, and the marker (`kept`, no key) is finished at the next start.
        if (!await markers.leaveLocalCopyForLocalMode()) {
          if (ref.mounted) {
            state = const KeepCopyFailed(
              Failure(
                message: keepCopyNoLocalMode,
                kind: FailureKind.serverError,
              ),
              retry: true,
            );
          }
          return;
        }
      }
      if (!ref.mounted) return;
      ref.read(localCopyAccessProvider.notifier).reset();

      // The server's session, signed out once the marker is gone: nothing
      // is erased.
      final session = ref.read(sessionProvider);
      if (session is SignedIn && session.mode != AppMode.local) {
        final signedOut = await ref.read(sessionProvider.notifier).signOut();
        if (!ref.mounted) return;
        if (signedOut case SignOutFailed(:final message)) {
          state = KeepCopyFailed(
            Failure(message: message, kind: FailureKind.serverError),
            retry: true,
          );
          return;
        }
      }

      final signedIn = await _signInLocally();
      if (!ref.mounted) return;
      _stage = _Stage.before;
      _unsent = 0;
      _conflicts = 0;
      _name = null;
      _secret = null;
      state = signedIn
          ? const KeepCopyDone()
          : const KeepCopyDone(message: keepCopySignInText);
    } on Object catch (error, stack) {
      _report(error, stack);
      if (ref.mounted) {
        // The records are the local account's already: the copy is not
        // "as it was".
        state = const KeepCopyFailed(
          Failure(message: keepCopyNotFinished, kind: FailureKind.serverError),
          retry: true,
        );
      }
    } finally {
      _busy = false;
    }
  }

  /// The local sign-in with the name and secret the account was made with,
  /// tried again briefly, as a move down does: on the web the copy's core
  /// lets its Web Lock go only as it stops.
  Future<bool> _signInLocally() async {
    final name = _name;
    final secret = _secret;
    if (name == null || secret == null) return false;
    final wait = ref.read(dataMoveWaitProvider);
    for (var attempt = 1; ; attempt++) {
      await ref
          .read(localSignInControllerProvider.notifier)
          .submit(name: name, secret: secret);
      if (!ref.mounted) return false;
      final signIn = ref.read(localSignInControllerProvider);
      if (signIn is! LocalSignInUnusable || attempt >= _localSignInAttempts) {
        return signIn is LocalSignInDone;
      }
      await wait(_lockReleaseDelay);
      if (!ref.mounted) return false;
      ref.invalidate(coreDispatcherProvider);
    }
  }

  static Failure<Object?> _notKept(Failure<Object?> why) => Failure(
    message: '$keepCopyNotKept ${why.message}',
    kind: why.kind,
    code: why.code,
  );

  static void _report(Object error, StackTrace stack) =>
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local copy',
          context: ErrorDescription("while keeping this device's copy"),
        ),
      );
}
