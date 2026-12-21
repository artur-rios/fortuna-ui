/// Keeping this device's copy as a local account when the subscription ends
/// (UC-61, FR-SY-17).
///
/// In order:
/// 1. The unsent changes (pending and conflicts) are counted and told
///    ([KeepCopyTold]): they stay in this device's data and never reach the
///    server. Nothing is dropped yet.
/// 2. The local account's form is checked, as UC-06 checks it.
/// 3. Under `SyncController.exclusive` (A15): the marker is marked
///    `ending: keep` (A8a), the copy's gate closed and drained (A54), the
///    unsent changes counted again (the figure told grows if they did), and
///    `replica.end(keep: true)` asked. It drops the outbox, the conflicts,
///    the marker in the core and the key's hash, and keeps the records.
/// 4. `POST /api/local-accounts` on a plain core `dio` over the main
///    dispatcher (F1): the end ended every session of the copy, so the
///    copy's own `dio` would renew through `replica/open`, which answers
///    `not-a-replica`. Then the codes ([KeepCopyCodesShown]), once.
/// 5. Once the codes are kept: the device's choice is server only, the key
///    cleared, the marker removed, and the server's session signed out (the
///    plain sign-out: with the marker gone nothing is erased).
/// 6. Local mode, and the local sign-in with the same name and secret, as a
///    move down does it.
///
/// A refused account leaves [KeepCopyNeedsAccount] with the reason; trying
/// again only creates the account. A start that finds the marker at
/// `ending: keep` and the core no longer a copy comes back to the form
/// ([needsAccount]): the end ran.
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
import 'sync_controller.dart';

@immutable
sealed class KeepCopyState {
  const KeepCopyState();
}

/// Nothing asked, or the last outcome dismissed.
final class KeepCopyIdle extends KeepCopyState {
  const KeepCopyIdle();
}

/// Step 1: [unsent] changes made on this device won't reach the server.
/// The form for the local account; nothing is dropped yet. [reason] says why
/// the form was not taken.
@immutable
final class KeepCopyTold extends KeepCopyState {
  const KeepCopyTold(this.unsent, {this.reason});

  final int unsent;
  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is KeepCopyTold && other.unsent == unsent && other.reason == reason;

  @override
  int get hashCode => Object.hash(unsent, reason);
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

  /// The local account's name and secret, from its creation to the local
  /// sign-in; held in memory only.
  String? _name;
  String? _secret;

  /// The unsent changes told: grown when a recount right before the end
  /// found more (A15). They stay in this device's data.
  int get unsent => _unsent;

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
    if (!instance.holdsLocalCopy || marker == null || marker.ending != null) {
      return;
    }
    if (!_isCopyAccount(ref.read(sessionProvider))) return;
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
          _unsent = value.pending + value.conflicts;
          state = KeepCopyTold(_unsent);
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
          ? KeepCopyTold(asked.unsent, reason: invalid)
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
    state = const KeepCopyNeedsAccount();
    _busy = true;
    final Result<bool> exists;
    try {
      exists = await _withCoreAccounts((accounts) => accounts.exists());
    } finally {
      _busy = false;
    }
    if (!ref.mounted) return;
    if (exists case Success(value: true)) {
      _stage = _Stage.created;
      await _finish();
    }
  }

  // ---------------------------------------------------------------------

  bool get _mayBegin => switch (state) {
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
          final now = value.pending + value.conflicts;
          if (now > _unsent) _unsent = now;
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
      try {
        answer = await replica.end(keep: true);
      } on Object catch (error, stack) {
        _report(error, stack);
        answer = const Failure(
          message: copyCouldNotBeOpened,
          kind: FailureKind.serverError,
        );
      }
      if (answer case Failure(:final code) when code != notAReplicaCode) {
        await unmark();
        return KeepCopyFailed(_notKept(answer));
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
      (accounts) => accounts.create(displayName: name, secret: secret),
    );
    if (!ref.mounted) return;
    switch (created) {
      case Failure(:final message):
        state = KeepCopyNeedsAccount(reason: message);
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
    Future<Result<T>> Function(LocalAccountRepository accounts) call,
  ) async {
    final dispatcher = ref.read(coreDispatcherProvider);
    if (dispatcher == null) {
      return const Failure(
        message: copyCouldNotBeOpened,
        kind: FailureKind.unreachable,
      );
    }
    final dio = ApiClientFactory(
      baseUrl: 'core://fortuna/',
      tokenStore: InMemoryTokenStore(),
      offlineDispatcher: dispatcher,
    ).create();
    try {
      return await call(HttpLocalAccountRepository.fromDio(dio));
    } finally {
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
      if (ref.read(instanceConfigProvider).localCopy != null) {
        await ref
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.serverOnly);
        await ref.read(deviceKeyStoreProvider).clear();
        await markers.leaveLocalCopy();
      }
      if (!ref.mounted) return;
      ref.read(localCopyAccessProvider.notifier).reset();

      final instance = ref.read(instanceConfigProvider);
      if (instance.mode != AppMode.local) {
        if (ref.read(sessionProvider) is! SignedOut) {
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
        if (!await markers.useLocalMode()) {
          state = const KeepCopyFailed(
            Failure(
              message: keepCopyNoLocalMode,
              kind: FailureKind.serverError,
            ),
            retry: true,
          );
          return;
        }
      }
      if (!ref.mounted) return;

      final signedIn = await _signInLocally();
      if (!ref.mounted) return;
      _stage = _Stage.before;
      _unsent = 0;
      _name = null;
      _secret = null;
      state = signedIn
          ? const KeepCopyDone()
          : const KeepCopyDone(message: keepCopySignInText);
    } on Object catch (error, stack) {
      _report(error, stack);
      if (ref.mounted) {
        state = KeepCopyFailed(
          const Failure(
            message: keepCopyNotKept,
            kind: FailureKind.serverError,
          ),
          retry: _stage == _Stage.created,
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
