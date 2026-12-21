/// Syncing a local copy while the app is open (FR-SY-08 to FR-SY-14).
///
/// A cycle ([SyncCycle]) is started at start-up, on resume, a few seconds
/// after the last local write and every five minutes. One runs at a time: a
/// request during a cycle runs one more after it. A cycle runs only while the
/// copy is open and the session is the copy's own subject, verified by the
/// server (FR-SE-36, BR-49). What a cycle comes to becomes the [SyncStatus]
/// the status line shows, and the next try.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/device_key_store.dart';
import '../../billing/data/data_import_repository.dart'
    show importOutcomeUnknownCode;
import '../../session/state/session_restore_controller.dart';
import '../data/replica_providers.dart';
import '../data/sync_server_repository.dart';
import '../domain/replica.dart';
import '../domain/sync_status.dart';
import '../ui/local_copy_texts.dart';
import 'device_mode.dart';
import 'start_copy_controller.dart';
import 'sync_cycle.dart';
import 'sync_timers.dart';

export 'sync_timers.dart';

/// How long after the last local write its cycle starts.
const syncDebounce = Duration(seconds: 3);

/// How often a cycle starts while nothing else starts one.
const syncInterval = Duration(minutes: 5);

/// The first wait after a cycle the server or the core stopped; it doubles
/// with each stop after it, up to [maxBackoff], and a completed cycle resets
/// it.
const firstBackoff = Duration(seconds: 5);
const maxBackoff = Duration(minutes: 5);

const _outboxNotEmpty = 'outbox-not-empty';
const _conflictsUnresolved = 'conflicts-unresolved';

/// What the last fresh copy that failed came to (A71), shown until it is
/// dismissed, a copy opens, or the session leaves the account it is for.
final freshCopyFailureProvider = NotifierProvider<FreshCopyFailure, String?>(
  FreshCopyFailure.new,
);

class FreshCopyFailure extends Notifier<String?> {
  /// The account the text is for.
  String? _for;

  @override
  String? build() {
    ref
      ..listen(localCopyAccessProvider, (previous, next) {
        if (next is CopyAccessOpen && previous is! CopyAccessOpen) dismiss();
      })
      ..listen(sessionProvider, (_, next) {
        if (next is! SignedIn || next.subjectReference != _for) dismiss();
      });
    return null;
  }

  /// Shows [text] for the account [subject].
  void show(String text, {required String subject}) {
    _for = subject;
    state = text;
  }

  void dismiss() {
    _for = null;
    if (state != null) state = null;
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);

/// Marks the zone of a body [SyncController] runs under its lock, to catch
/// a body that waits on the lock itself (it would never end).
final _underLock = Object();

/// What a cycle leaves for the loop to do.
enum _Then { nothing, refresh }

class SyncController extends Notifier<SyncStatus> {
  late SyncTimers _timers;
  void Function()? _debounce;
  void Function()? _retry;
  Duration _nextBackoff = firstBackoff;

  /// The end of the last cycle or work queued: each waits for the one
  /// before it, so only one ever runs.
  Future<void> _tail = Future<void>.value();

  /// The loop that runs requested cycles, while one runs.
  Future<void>? _cycling;

  /// A cycle was requested and has not started yet.
  bool _wanted = false;

  /// Exclusive work queued or running: no cycle starts meanwhile.
  int _exclusive = 0;

  /// [sendNow] calls queued and not started yet.
  int _sendsWaiting = 0;

  /// Exclusive work finished without the copy being opened again or reset:
  /// no cycle starts until it is.
  bool _held = false;

  /// Counts the access opening afresh or being reset.
  int _reopened = 0;

  /// The server asked for a sign-in: nothing is tried until the copy's
  /// subject is verified again.
  bool _pausedForSignIn = false;

  /// FR-SY-18: the server said the copy belongs to an account that was
  /// erased. No cycle runs, and the copy is never taken fresh, until the
  /// copy ends (kept as local data, or erased by a sign-out). Held here as
  /// well as in the marker ([_erased]), where the marker's write failed.
  bool _accountErased = false;

  /// The cycle itself is asking the server about the session.
  bool _reverifying = false;

  /// The last refresh succeeded and no cycle has completed since (A48): a
  /// cursor lost again backs off instead of taking another fresh copy.
  bool _refreshedSinceDone = false;

  /// A71: the next try of a start, after a fresh copy that failed once the
  /// copy was ended, and the wait before the one after it.
  void Function()? _startRetry;
  Duration _nextStartBackoff = firstBackoff;

  @override
  SyncStatus build() {
    _timers = ref.read(syncTimersProvider);
    final stopInterval = _timers.every(syncInterval, () {
      // A backoff's own retry governs while one is waiting.
      if (_retry == null) unawaited(requestCycle());
    });
    ref.onDispose(() {
      stopInterval();
      _debounce?.call();
      _retry?.call();
      _startRetry?.call();
    });
    ref.listen(localCopyAccessProvider, _accessChanged);
    ref.listen(copyHeldElsewhereProvider, (_, elsewhere) {
      if (elsewhere) {
        _toElsewhere();
      } else if (state.phase == SyncPhase.elsewhere) {
        _erased ? _paused(SyncPhase.accountErased) : _idle();
      }
    });
    ref.listen(sessionProvider, _sessionChanged);
    // A copy gone takes what sync knew of it: the next copy, maybe another
    // account's, starts afresh (UC-60 AF-04, AF-05). So does one replaced by
    // another account's with none in between, as another tab's (A74).
    ref.listen(instanceConfigProvider.select((i) => i.localCopy), (
      previous,
      next,
    ) {
      if (next == null ||
          (previous != null && next.subject != previous.subject)) {
        _forgetCopy();
      }
    });
    return const SyncStatus(SyncPhase.idle);
  }

  /// Runs a cycle, or one more after the cycle running.
  Future<void> requestCycle() {
    _wanted = true;
    return _pump();
  }

  /// The send phase only (UC-56, UC-60): after the cycle running, if any.
  /// Answers the status it left, or `null` when nothing was sent because
  /// exclusive work holds the copy (A15).
  Future<SyncStatus?> sendNow() {
    _sendsWaiting++;
    return _serial(() async {
      _sendsWaiting--;
      if (_held || !ref.mounted) return null;
      await _cycle(sendOnly: true);
      return ref.mounted ? state : null;
    });
  }

  /// The core accepted a write: a cycle starts [syncDebounce] after the
  /// last of several.
  void localWrite() {
    _debounce?.call();
    _debounce = _timers.after(syncDebounce, () {
      _debounce = null;
      unawaited(requestCycle());
    });
  }

  /// The app came back to the foreground.
  void resumed() => unawaited(requestCycle());

  /// FR-SY-18: a send outside the cycle (a Redo) was told the copy belongs
  /// to an account that was erased. Sync stops at once, as a cycle's would;
  /// the stop is kept with the copy under the lock (A15), after the work
  /// running, so that an end or an ending being written is never undone.
  ///
  /// Never from work under the lock: it waits on the lock.
  Future<void> stopForErasedAccount() async {
    if (!ref.mounted) return;
    final subject = _stopForErasedAccount();
    if (subject == null) return;
    await serially(() => _keepErasedStop(subject));
  }

  /// Runs [work] alone: after the cycle running, if any, and with none
  /// started while it runs. Afterwards no cycle starts until the copy is
  /// opened again or reset (A15): ending a copy runs through here.
  ///
  /// [work] must end its hold itself, with `LocalCopyAccess.reset` or an
  /// open, and must never wait on [exclusive] or [sendNow]: they queue
  /// behind it.
  Future<T> exclusive<T>(Future<T> Function() work) =>
      _exclusively(work, hold: true);

  /// Runs [work] alone, as [exclusive] does, without holding the copy
  /// afterwards: for work that writes to a copy that stays open, which a
  /// cycle must not interleave with (a Redo's conflict settle), and that
  /// ends no copy. The same rules hold: [work] must never wait on
  /// [exclusive], [serially] or [sendNow].
  Future<T> serially<T>(Future<T> Function() work) =>
      _exclusively(work, hold: false);

  /// Whether exclusive work left the copy held: no cycle starts until it
  /// is opened again or reset.
  @visibleForTesting
  bool get held => _held;

  // ---------------------------------------------------------------------

  Future<T> _exclusively<T>(
    Future<T> Function() work, {
    required bool hold,
  }) async {
    _exclusive++;
    try {
      return await _serial(() async {
        final reopened = _reopened;
        try {
          return await work();
        } finally {
          // Only an open from not open, or a reset, ends it: a token renewed
          // in place (Open to Open) is the same copy.
          if (hold && ref.mounted && _reopened == reopened) _held = true;
        }
      });
    } finally {
      _exclusive--;
      if (_wanted && ref.mounted) unawaited(_pump());
    }
  }

  /// Queues [body] after everything queued before it.
  Future<T> _serial<T>(Future<T> Function() body) {
    assert(
      !identical(Zone.current[_underLock], this),
      'A body run under the sync lock waited on the lock: it would never '
      'end. Work given to exclusive() must not call exclusive() or '
      'sendNow().',
    );
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return previous
        .then((_) => runZoned(body, zoneValues: {_underLock: this}))
        .whenComplete(done.complete);
  }

  bool get _mayCycle => ref.mounted && _exclusive == 0 && !_held;

  /// Whether work waits behind the cycle running (A70): a cycle asked for,
  /// exclusive work, or a [sendNow]. The attachment step gives way to it
  /// between files, and the next cycle goes on with the rest.
  bool _workWaiting() =>
      !ref.mounted || _wanted || _exclusive > 0 || _sendsWaiting > 0;

  Future<void> _pump() {
    final running = _cycling;
    if (running != null) return running;
    final done = Completer<void>();
    _cycling = done.future;
    // Not the caller's lock zone: the loop only queues behind the caller.
    runZoned(() => unawaited(_loop(done)), zoneValues: {_underLock: null});
    return done.future;
  }

  Future<void> _loop(Completer<void> done) async {
    try {
      while (_wanted && _mayCycle) {
        _wanted = false;
        final then = await _serial(_cycle);
        if (then == _Then.refresh && ref.mounted) await _refreshCopy();
      }
    } on Object catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local copy sync',
          context: ErrorDescription('while running a sync cycle'),
        ),
      );
      if (ref.mounted) _backOff(SyncPhase.failed);
    } finally {
      // Cleared with no wait after the last check, so a request that comes
      // after it starts a loop of its own.
      _cycling = null;
      done.complete();
    }
  }

  /// One cycle, if the copy and the session allow it.
  Future<_Then> _cycle({bool sendOnly = false}) async {
    if (!ref.mounted || _held) return _Then.nothing;

    // The copy: open, and this tab's.
    final marker = _marker();
    if (marker == null) {
      _idle();
      return _Then.nothing;
    }
    if (_heldElsewhere) {
      _toElsewhere();
      return _Then.nothing;
    }
    final access = ref.read(localCopyAccessProvider.notifier);
    // A lost key is tried again: one only unreadable for a while opens.
    if (ref.read(localCopyAccessProvider)
        case CopyAccessNone() ||
            CopyAccessOpening() ||
            CopyAccessFailed() ||
            CopyAccessKeyLost()) {
      await access.open();
      if (!ref.mounted) return _Then.nothing;
    }
    if (_heldElsewhere) {
      _toElsewhere();
      return _Then.nothing;
    }
    switch (ref.read(localCopyAccessProvider)) {
      case CopyAccessOpen():
        break;
      case CopyAccessFailed():
        _backOff(SyncPhase.failed);
        return _Then.nothing;
      // A69: nothing to sync until the copy is discarded.
      case CopyAccessKeyLost():
        _paused(SyncPhase.keyLost);
        return _Then.nothing;
      // No copy open (not a copy any more, or being taken fresh): nothing
      // to sync, and nothing to retry.
      default:
        _idle();
        return _Then.nothing;
    }

    // FR-SY-18: nothing is sent or pulled until the copy ends, across
    // restarts. Only in the tab whose copy opens: another tab's hold and a
    // lost key say so first. The counts are the copy's now: discards and
    // local writes go on. Counts that can't be read are left as they were.
    if (_erased) {
      switch (await ref.read(replicaRepositoryProvider).state()) {
        case Success<ReplicaState>(:final value):
          _paused(
            SyncPhase.accountErased,
            pending: value.pending,
            conflicts: value.conflicts,
          );
        case Failure<ReplicaState>():
          _paused(SyncPhase.accountErased);
      }
      return _Then.nothing;
    }

    // The session: the copy's subject, verified (FR-SE-36, BR-49).
    if (_pausedForSignIn) {
      _paused(SyncPhase.pausedSignIn);
      return _Then.nothing;
    }
    SessionState session = ref.read(sessionProvider);
    if (session is SignedIn &&
        session.subjectReference == marker.subject &&
        session.server == ServerSession.unverified) {
      // FR-SY-06: asked again before anything is sent.
      _reverifying = true;
      try {
        await ref.read(sessionRestoreProvider.notifier).reverify();
      } finally {
        _reverifying = false;
      }
      if (!ref.mounted) return _Then.nothing;
      session = ref.read<SessionState>(sessionProvider);
    }
    if (session is! SignedIn ||
        session.subjectReference != marker.subject ||
        session.server == ServerSession.ended) {
      _paused(SyncPhase.pausedSignIn);
      return _Then.nothing;
    }
    if (session.server != ServerSession.verified) {
      _backOff(SyncPhase.offline);
      return _Then.nothing;
    }

    _set(SyncPhase.syncing);
    final outcome = await ref
        .read(syncCycleProvider)
        .run(sendOnly: sendOnly, yieldTo: _workWaiting);
    if (!ref.mounted) return _Then.nothing;

    // FR-SY-18: a stop reported while the cycle ran (a Redo's) holds,
    // whatever the cycle came to: never synced, and never taken fresh.
    if (_erased) {
      _paused(
        SyncPhase.accountErased,
        pending: switch (outcome) {
          CycleDone(:final pending) || CycleStopped(:final pending) => pending,
          _ => null,
        },
        conflicts: switch (outcome) {
          CycleDone(:final conflicts) ||
          CycleStopped(:final conflicts) ||
          CycleNeedsFreshCopy(:final conflicts) => conflicts,
          CycleFailed() => null,
        },
      );
      return _Then.nothing;
    }

    switch (outcome) {
      case CycleDone(:final pending, :final conflicts):
        _refreshedSinceDone = false;
        _retry?.call();
        _retry = null;
        _nextBackoff = firstBackoff;
        state = SyncStatus(
          pending == 0 ? SyncPhase.synced : SyncPhase.waiting,
          pending: pending,
          conflicts: conflicts,
        );
      case CycleStopped(
        :final reason,
        :final message,
        :final pending,
        :final conflicts,
      ):
        switch (reason) {
          case SyncStop.unreachable:
            _backOff(SyncPhase.offline, pending: pending, conflicts: conflicts);
          case SyncStop.serverProblem:
            _backOff(
              SyncPhase.serverProblem,
              pending: pending,
              conflicts: conflicts,
              message: message,
            );
          case SyncStop.signIn:
            _pausedForSignIn = true;
            _paused(
              SyncPhase.pausedSignIn,
              pending: pending,
              conflicts: conflicts,
            );
          case SyncStop.payment:
            // The next five-minute trigger tries again.
            _paused(
              SyncPhase.pausedPayment,
              pending: pending,
              conflicts: conflicts,
            );
          case SyncStop.accountErased:
            final subject = _stopForErasedAccount(
              pending: pending,
              conflicts: conflicts,
            );
            // Already under the lock.
            if (subject != null) await _keepErasedStop(subject);
        }
      // Only ever with an empty outbox. Conflicts wait for Redo or Discard:
      // a fresh copy would delete them (A44).
      case CycleNeedsFreshCopy(:final conflicts) when conflicts > 0:
        _paused(SyncPhase.freshCopyNeeded, pending: 0, conflicts: conflicts);
      // A48: a cursor lost again right after a fresh copy is not taken
      // fresh again until a cycle completes.
      case CycleNeedsFreshCopy() when _refreshedSinceDone:
        _backOff(SyncPhase.offline, pending: 0, conflicts: 0);
      case CycleNeedsFreshCopy():
        _set(SyncPhase.refreshing, pending: 0, conflicts: 0);
        return _Then.refresh;
      case CycleFailed():
        // Opened again: the core says whether another tab now holds it
        // (FR-SY-15) or the copy is gone, which a failed call can't say.
        await access.open();
        if (!ref.mounted) return _Then.nothing;
        if (_heldElsewhere) {
          _toElsewhere();
        } else if (ref.read(localCopyAccessProvider) is CopyAccessNotAReplica) {
          _idle();
        } else {
          _backOff(SyncPhase.failed);
        }
    }
    return _Then.nothing;
  }

  /// Takes the copy fresh, alone (A15), then cycles again.
  Future<void> _refreshCopy() async {
    final marker = _marker();
    final refreshed = _held
        ? null
        : await _exclusively(
            // Work queued before it may have held the copy: it may be ending.
            () async => _held || !ref.mounted
                ? null
                : await ref
                      .read(startCopyControllerProvider.notifier)
                      .refresh(),
            hold: false,
          );
    if (!ref.mounted) return;
    // T10: skipped for work that holds the copy: not left refreshing.
    if (refreshed == null) {
      if (state.phase == SyncPhase.refreshing) _idle();
      return;
    }
    switch (refreshed) {
      case Success():
        _refreshedSinceDone = true;
        _wanted = true;
      // A write came in meanwhile: sent first, by the next cycle.
      case Failure(:final code) when code == _outboxNotEmpty:
        _wanted = true;
      case Failure(:final code) when code == _conflictsUnresolved:
        _paused(SyncPhase.freshCopyNeeded);
      case Failure(:final message, :final code):
        final ended =
            ref.read(localCopyAccessProvider) is CopyAccessNotAReplica;
        // The core holds no copy: a fresh one whose end was not known was
        // not made after all.
        final text = ended && code == importOutcomeUnknownCode
            ? freshCopyFailed
            : message;
        if (marker != null) {
          ref
              .read(freshCopyFailureProvider.notifier)
              .show(text, subject: marker.subject);
        }
        if (ended) {
          // A71: ended and not started again. The copy is left at once, as
          // the start-up resolver leaves it, so the data path goes back to
          // the server; a start is tried again later.
          await _leaveEndedCopy();
        } else {
          _backOff(SyncPhase.offline);
        }
    }
  }

  /// The copy the core no longer holds is left: the marker (with its
  /// `ending: refresh`), then the key; then starts are tried with a backoff.
  Future<void> _leaveEndedCopy() async {
    try {
      await ref.read(instanceConfigProvider.notifier).leaveLocalCopy();
      await ref.read(deviceKeyStoreProvider).clear();
    } on Object catch (error, stack) {
      // Storage that failed: the start-up resolver leaves it next time.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local copy sync',
          context: ErrorDescription('while leaving a copy that ended'),
        ),
      );
    }
    if (!ref.mounted) return;
    ref.read(localCopyAccessProvider.notifier).reset();
    _nextStartBackoff = firstBackoff;
    _scheduleStart();
  }

  /// Tries `startIfChosen` after the backoff, which doubles up to
  /// [maxBackoff], until a copy is held again, or the device no longer
  /// chooses one, or nobody is signed in (A71).
  void _scheduleStart() {
    _startRetry?.call();
    final delay = _nextStartBackoff;
    final doubled = delay * 2;
    _nextStartBackoff = doubled > maxBackoff ? maxBackoff : doubled;
    _startRetry = _timers.after(delay, () {
      _startRetry = null;
      unawaited(_tryStart());
    });
  }

  Future<void> _tryStart() async {
    if (!ref.mounted || ref.read(instanceConfigProvider).localCopy != null) {
      return;
    }
    if (ref.read(sessionProvider) is! SignedIn) return;
    final DeviceMode mode;
    try {
      mode = await ref.read(deviceModeProvider.future);
    } on Object {
      return;
    }
    if (!ref.mounted || mode != DeviceMode.keepCopy) return;
    await ref.read(startCopyControllerProvider.notifier).startIfChosen();
    if (!ref.mounted) return;
    if (ref.read(instanceConfigProvider).localCopy == null) _scheduleStart();
  }

  void _accessChanged(CopyAccessState? previous, CopyAccessState next) {
    if ((next is CopyAccessOpen && previous is! CopyAccessOpen) ||
        next is CopyAccessNone) {
      _reopened++;
      if (_held) {
        _held = false;
        if (_wanted) unawaited(_pump());
      }
    }
    if (next is CopyAccessElsewhere) _toElsewhere();
    if (next is CopyAccessKeyLost) _paused(SyncPhase.keyLost);
    if (next is CopyAccessNone && _marker() == null) _forgetCopy();
  }

  /// No copy any more: its pause for a sign-in, its erased account, its
  /// backoff, its last refresh and its counts go with it.
  void _forgetCopy() {
    _pausedForSignIn = false;
    _accountErased = false;
    _nextBackoff = firstBackoff;
    _refreshedSinceDone = false;
    _idle();
  }

  void _sessionChanged(SessionState? previous, SessionState next) {
    if (_reverifying) return;
    final marker = _marker();
    if (marker == null) return;
    ServerSession? copySubject(SessionState? session) =>
        session is SignedIn && session.subjectReference == marker.subject
        ? session.server
        : null;
    final was = copySubject(previous);
    switch (copySubject(next)) {
      // Verified (again): what waited for it goes on.
      case ServerSession.verified:
        if (was == ServerSession.verified && !_pausedForSignIn) return;
        _pausedForSignIn = false;
        unawaited(requestCycle());
      // The copy's session, restored without the server (FR-SY-06): a cycle
      // asks the server again first.
      case ServerSession.unverified:
        if (was != null || _pausedForSignIn) return;
        unawaited(requestCycle());
      case ServerSession.ended || null:
        return;
    }
  }

  /// FR-SY-18: stops sync for the copy held, at once. Answers the copy's
  /// subject, for [_keepErasedStop], or `null` where no copy is held.
  String? _stopForErasedAccount({int? pending, int? conflicts}) {
    final marker = _marker();
    if (marker == null) return null;
    _accountErased = true;
    _paused(SyncPhase.accountErased, pending: pending, conflicts: conflicts);
    return marker.subject;
  }

  /// FR-SY-18: keeps the stop in the marker of [subject]'s copy. Run under
  /// the lock. The marker is read again first (another tab may have changed
  /// it, A72), and nothing is written once the copy stopped has gone, or
  /// another took its place: an end's removal is never undone, and the
  /// marker written is the one stored, its ending included (A8a). A marker
  /// that can't be written leaves the stop for as long as the app runs.
  Future<void> _keepErasedStop(String subject) async {
    try {
      final instances = ref.read(instanceConfigProvider.notifier);
      await instances.reloadLocalCopy();
      if (!ref.mounted || !_accountErased || _marker()?.subject != subject) {
        return;
      }
      await instances.markLocalCopyAccountErased(subject);
    } on Object catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local copy sync',
          context: ErrorDescription(
            "while keeping the erased account's stop with the copy",
          ),
        ),
      );
    }
  }

  /// FR-SY-18: whether sync is stopped for the copy of an erased account,
  /// told by the server while the app ran or kept in the copy's marker.
  bool get _erased => _accountErased || (_marker()?.accountErased ?? false);

  LocalCopyMarker? _marker() {
    final instance = ref.read(instanceConfigProvider);
    return instance.holdsLocalCopy ? instance.localCopy : null;
  }

  bool get _heldElsewhere =>
      ref.read(copyHeldElsewhereProvider) ||
      ref.read(localCopyAccessProvider) is CopyAccessElsewhere;

  void _set(SyncPhase phase, {int? pending, int? conflicts, String? message}) {
    if (!ref.mounted) return;
    state = SyncStatus(
      phase,
      pending: pending ?? state.pending,
      conflicts: conflicts ?? state.conflicts,
      message: message,
    );
  }

  /// A phase that waits for something other than time: no retry.
  void _paused(SyncPhase phase, {int? pending, int? conflicts}) {
    _retry?.call();
    _retry = null;
    _set(phase, pending: pending, conflicts: conflicts);
  }

  void _idle() {
    _retry?.call();
    _retry = null;
    if (ref.mounted) state = const SyncStatus(SyncPhase.idle);
  }

  void _toElsewhere() => _paused(SyncPhase.elsewhere);

  /// Tries again after the backoff, which doubles up to [maxBackoff].
  void _backOff(
    SyncPhase phase, {
    int? pending,
    int? conflicts,
    String? message,
  }) {
    _set(phase, pending: pending, conflicts: conflicts, message: message);
    _retry?.call();
    final delay = _nextBackoff;
    final doubled = delay * 2;
    _nextBackoff = doubled > maxBackoff ? maxBackoff : doubled;
    _retry = _timers.after(delay, () {
      _retry = null;
      unawaited(requestCycle());
    });
  }
}
