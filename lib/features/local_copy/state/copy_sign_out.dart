/// Signing out of a device that keeps a local copy (UC-60, FR-SY-16), and
/// another account's sign-in held over the copy (UC-60 AF-04, FR-SE-36).
///
/// The copy and its device key are erased before the session ends; the
/// device keeps its choice (*Keep a copy on this device*), so the next
/// sign-in takes a copy again (AF-05). Changes that have not reached the
/// server are never erased unseen: the user is told how many, conflicts
/// included, and chooses to send them, save the copy as an archive, or stay
/// signed in.
///
/// A copy that can't be erased keeps the session (BR-50): on a shared device
/// a sign-out that left the copy behind would leave its data to the next
/// person.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/clock.dart';
import '../../billing/data/data_import_repository.dart';
import '../../billing/data/local_core_session.dart'
    show exportCoreArchive, notAReplicaCode;
import '../../billing/state/data_move_controller.dart'
    show archiveSaveUnconfirmedProvider;
import '../../privacy/data/archive_saver.dart';
import '../../privacy/data/personal_export_repository.dart';
import '../data/replica_providers.dart';
import '../domain/sync_status.dart';
import '../ui/local_copy_texts.dart';
import 'held_sign_in.dart';
import 'local_copy_eraser.dart';
import 'lost_copy.dart';
import 'sync_controller.dart';

@immutable
sealed class CopySignOutState {
  const CopySignOutState();
}

/// Nothing asked, or the sign-out done or left.
final class CopySignOutIdle extends CopySignOutState {
  const CopySignOutIdle();
}

/// AF-01: [unsent] changes, conflicts included, have not reached the server.
/// *Send them* is offered only when [canSend], and never [forAnotherSubject]
/// (AF-04). [reason] says why the question is asked again, when it is.
final class CopySignOutAsk extends CopySignOutState {
  const CopySignOutAsk({
    required this.unsent,
    required this.canSend,
    required this.forAnotherSubject,
    this.reason,
  });

  final int unsent;
  final bool canSend;
  final bool forAnotherSubject;
  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is CopySignOutAsk &&
      other.unsent == unsent &&
      other.canSend == canSend &&
      other.forAnotherSubject == forAnotherSubject &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(unsent, canSend, forAnotherSubject, reason);
}

/// Sending, saving or erasing.
final class CopySignOutWorking extends CopySignOutState {
  const CopySignOutWorking();
}

/// On the web: the user confirms [fileName] is saved before the copy is
/// erased ([CopySignOutController.confirmSaved]).
final class CopySignOutConfirmSave extends CopySignOutState {
  const CopySignOutConfirmSave(this.fileName);

  final String fileName;
}

/// A69: the core holds the copy and its key is gone: it can't be sent,
/// saved or erased, only discarded ([CopySignOutController.discardLost
/// AndSignOut]) after a warning.
final class CopySignOutKeyLost extends CopySignOutState {
  const CopySignOutKeyLost();
}

/// The copy could not be erased, or the session could not be ended: the
/// session is kept (BR-50), and [reason] says why.
final class CopySignOutFailed extends CopySignOutState {
  const CopySignOutFailed(this.reason);

  final String reason;
}

final copySignOutControllerProvider =
    NotifierProvider<CopySignOutController, CopySignOutState>(
      CopySignOutController.new,
    );

class CopySignOutController extends Notifier<CopySignOutState> {
  /// The unsent figure the user chose on (A56).
  int _seen = 0;

  /// The outbox's tail when that figure was read (A56, A57).
  int _mark = 0;

  /// Whether the question is asked for a held sign-in (AF-04).
  bool _forAnother = false;

  /// What the save waits on: a web save confirmed.
  Completer<bool>? _answer;

  @override
  CopySignOutState build() {
    ref.onDispose(() => _reply(false));
    // A held sign-in forgotten elsewhere takes its question with it.
    ref.listen(heldSignInProvider, (_, next) {
      if (next == null &&
          _forAnother &&
          (state is CopySignOutAsk || state is CopySignOutFailed)) {
        _forAnother = false;
        state = const CopySignOutIdle();
      }
    });
    return const CopySignOutIdle();
  }

  /// UC-60 step 1: the user signs out, or (AF-04) another account's sign-in
  /// is held. With nothing unsent the copy is erased and the session ended
  /// at once (step 2); otherwise, and always for a held sign-in, the user
  /// is asked (AF-01).
  Future<void> begin() async {
    final held = ref.read(heldSignInProvider) != null;
    if (state is CopySignOutWorking || state is CopySignOutConfirmSave) {
      // A sign-in held meanwhile makes the question under way its own:
      // without *Send them* (FR-SE-36).
      if (held) _forAnother = true;
      return;
    }
    await _begin(held: held);
  }

  /// [begin] past its guard: also where a discard found the copy opens.
  Future<void> _begin({required bool held}) async {
    if (!ref.read(instanceConfigProvider).holdsLocalCopy) {
      state = const CopySignOutIdle();
      return;
    }
    _forAnother = held;
    // A61: another tab keeps the copy; this tab can't sign out of it.
    if (_elsewhere) {
      state = const CopySignOutFailed(copyHeldElsewhere);
      return;
    }
    // A69: a copy whose key is lost can only be discarded, once warned.
    if (_keyLost) {
      state = const CopySignOutKeyLost();
      return;
    }
    state = const CopySignOutWorking();
    final unsent = await _unsent();
    if (!ref.mounted) return;
    switch (unsent) {
      case Failure() when _keyLost:
        state = const CopySignOutKeyLost();
      case Failure(:final message):
        state = CopySignOutFailed(_failureText(message));
      case Success(:final value) when value.count == 0 && !_forAnother:
        await _eraseAndSignOut(seen: 0, mark: value.tail);
      case Success(:final value):
        _ask(value.count, value.tail);
    }
  }

  /// AF-02: sends the outbox (UC-58); once nothing is waiting, the sign-out
  /// goes on. What is left is asked about again.
  Future<void> sendThem() async {
    final asked = state;
    if (asked is! CopySignOutAsk || !asked.canSend || asked.forAnotherSubject) {
      return;
    }
    // The tail the user was asked at: a write since moves it, whether this
    // tab or another made it.
    final mark = _mark;
    state = const CopySignOutWorking();
    // Outside the lock, then the lock: never one inside the other (A15).
    final SyncStatus? sent;
    try {
      sent = await ref.read(syncControllerProvider.notifier).sendNow();
    } on Object catch (error, stack) {
      _report(error, stack);
      if (ref.mounted) await _askAgain(mark, reason: copyCouldNotBeOpened);
      return;
    }
    if (!ref.mounted) return;
    if (sent == null) {
      // Nothing was sent: work on the copy holds it (A15).
      await _askAgain(mark, reason: turnOffNotSent);
      return;
    }
    final reason = switch (sent.phase) {
      SyncPhase.offline => sendingNeedsConnection,
      SyncPhase.serverProblem => syncStoppedText(sent.message),
      SyncPhase.pausedSignIn => pausedSignInText,
      SyncPhase.pausedPayment => pausedPaymentText,
      SyncPhase.failed => copyCouldNotBeOpened,
      SyncPhase.elsewhere => copyHeldElsewhere,
      SyncPhase.accountErased => copyAccountErasedText,
      _ => null,
    };
    final left = sent.pending + sent.conflicts;
    // Nothing left, whatever stopped the send: the sign-out goes on, and
    // the erase asks the core again before anything goes (A56).
    if (left == 0) {
      await _eraseAndSignOut(seen: 0, mark: mark);
      return;
    }
    _ask(left, mark, reason: reason);
  }

  /// AF-03: the whole copy saved as a personal-data archive where the user
  /// chooses, then erased, then the session ended; for a held sign-in
  /// (AF-04), the held account is then signed in.
  Future<void> saveAndSignOut() async {
    final asked = state;
    if (asked is! CopySignOutAsk) return;
    final seen = _seen;
    final mark = _mark;
    state = const CopySignOutWorking();

    final exported = await exportCoreArchive(
      ref.read(replicaDioProvider),
      ref.read(dataMoveWaitProvider),
    );
    if (!ref.mounted) return;
    final PersonalArchive archive;
    switch (exported) {
      case Failure(:final message):
        _ask(seen, mark, reason: message);
        return;
      case Success(:final value):
        archive = value;
    }

    final day = ref.now().toUtc().toIso8601String().substring(0, 10);
    final fileName = 'fortuna-this-device-copy-$day.zip';
    final saved = await ref
        .read(archiveSaverProvider)
        .save(
          PersonalArchive(
            bytes: archive.bytes,
            fileName: fileName,
            contentType: archive.contentType,
          ),
        );
    if (!ref.mounted) return;
    if (saved case Failure(:final message)) {
      _ask(seen, mark, reason: message);
      return;
    }
    if (ref.read(archiveSaveUnconfirmedProvider)) {
      final answer = Completer<bool>();
      _answer = answer;
      state = CopySignOutConfirmSave(fileName);
      final confirmed = await answer.future;
      if (!ref.mounted) return;
      if (!confirmed) {
        _ask(seen, mark, reason: '$fileName was not saved.');
        return;
      }
      state = const CopySignOutWorking();
    }

    // The archive holds what the copy held at the export: a write since is
    // in neither the archive nor the server, and the erase refuses (A56).
    await _eraseAndSignOut(seen: seen, mark: mark);
  }

  /// AF-04 with nothing unsent: the copy's changes have all reached the
  /// server, so it is erased without a save, and the held account signed in.
  Future<void> signOut() async {
    final asked = state;
    if (asked is! CopySignOutAsk || asked.unsent != 0) return;
    await _eraseAndSignOut(seen: 0, mark: _mark);
  }

  /// A69: the copy whose key is lost is discarded (its marker and key),
  /// then the session ended; for a held sign-in, the held account is then
  /// signed in. A discard that fails keeps the session (BR-50). A copy that
  /// opens instead (its key back, A74) is signed out of as one that opens:
  /// the sign-out starts over.
  Future<void> discardLostAndSignOut() async {
    if (state is! CopySignOutKeyLost) return;
    final forAnother = _forAnother;
    state = const CopySignOutWorking();
    var outcome = LostCopyDiscard.failed;
    try {
      outcome = await ref.read(lostCopyProvider).discard();
    } on Object catch (error, stack) {
      _report(error, stack);
    }
    if (!ref.mounted) return;
    switch (outcome) {
      case LostCopyDiscard.discarded:
        await _signOutOnceErased(forAnother: forAnother);
      case LostCopyDiscard.opened:
        await _begin(held: ref.read(heldSignInProvider) != null);
      case LostCopyDiscard.elsewhere:
        state = const CopySignOutFailed(copyHeldElsewhere);
      case LostCopyDiscard.failed:
        state = const CopySignOutFailed(copyNotDiscarded);
    }
  }

  /// On the web: the user has the archive in hand.
  void confirmSaved() {
    if (state is CopySignOutConfirmSave) _reply(true);
  }

  /// On the web: the archive was not saved; nothing changes.
  void declineSaved() {
    if (state is CopySignOutConfirmSave) _reply(false);
  }

  /// Leaves the question, or a failure: the copy and the session stay as
  /// they are. A held sign-in is forgotten (AF-04).
  void cancel() {
    if (state is CopySignOutConfirmSave) {
      _reply(false);
      return;
    }
    if (state is CopySignOutWorking) return;
    if (_forAnother) {
      _forAnother = false;
      ref.read(heldSignInProvider.notifier).drop();
    }
    state = const CopySignOutIdle();
  }

  // ---------------------------------------------------------------------

  /// Under the lock (A15), once the copy's gate is closed and drained: the
  /// core asked again, so that a change made since the user's choice ([seen]
  /// unsent, the outbox's tail at [mark]) is never erased unseen
  /// (A56). Then the copy erased, the session ended, and a held sign-in
  /// granted (AF-04). Any failure keeps the session (BR-50).
  Future<void> _eraseAndSignOut({required int seen, required int mark}) async {
    state = const CopySignOutWorking();
    final forAnother = _forAnother;
    int? grown;
    var grownTail = mark;
    String? unreadable;
    Result<void> erased;
    try {
      erased = await ref
          .read(syncControllerProvider.notifier)
          .exclusive(
            () => eraseLocalCopy(
              ref,
              mayEnd: () async {
                switch (await ref.read(replicaRepositoryProvider).state()) {
                  case Success(:final value):
                    final unsent = value.pending + value.conflicts;
                    // More than was seen, or as many with a write made since
                    // (a change sent and another made leave the count as it
                    // was; the outbox's tail moved, in this tab or another,
                    // A57): asked again.
                    if (unsent > seen ||
                        (unsent > 0 && value.outboxTail != mark)) {
                      grown = unsent;
                      grownTail = value.outboxTail;
                      return false;
                    }
                    return true;
                  // The core holds no copy any more: nothing to lose.
                  case Failure(:final code) when code == notAReplicaCode:
                    return true;
                  case Failure(:final message):
                    unreadable = message;
                    return false;
                }
              },
            ),
          );
    } on Object catch (error, stack) {
      _report(error, stack);
      erased = const Failure(
        message: copyNotErased,
        kind: FailureKind.serverError,
      );
    }
    if (!ref.mounted) return;
    final more = grown;
    if (more != null) {
      _ask(more, grownTail, reason: changedSinceAsked);
      return;
    }
    if (unreadable case final String why) {
      state = CopySignOutFailed(_failureText(why));
      return;
    }
    if (erased case Failure(:final message)) {
      state = CopySignOutFailed(_failureText(message));
      return;
    }
    await _signOutOnceErased(forAnother: forAnother);
  }

  /// The copy is gone: the session ended, and a held sign-in granted
  /// (AF-04).
  Future<void> _signOutOnceErased({required bool forAnother}) async {
    final outcome = await ref.read(sessionProvider.notifier).signOut();
    if (!ref.mounted) return;
    if (outcome case SignOutFailed(:final message)) {
      state = CopySignOutFailed(message);
      return;
    }
    _forAnother = false;
    if (forAnother || ref.read(heldSignInProvider) != null) {
      final granted = await ref.read(heldSignInProvider.notifier).release();
      if (!ref.mounted) return;
      // The held token could not be granted: the sign-in screen says so,
      // rather than the person here being left signed out unsaid.
      if (!granted && ref.read(sessionProvider) is SignedOut) {
        await ref
            .read(sessionProvider.notifier)
            .endSession(reason: heldSignInNotGranted);
      }
    }
    if (ref.mounted) state = const CopySignOutIdle();
  }

  /// Unsent changes, conflicts included, and the outbox's tail they were
  /// counted at; none where the core holds no copy.
  Future<Result<({int count, int tail})>> _unsent() async {
    final read = await ref.read(replicaRepositoryProvider).state();
    return switch (read) {
      Success(:final value) => Success((
        count: value.pending + value.conflicts,
        tail: value.outboxTail,
      )),
      Failure(:final code) when code == notAReplicaCode => const Success((
        count: 0,
        tail: 0,
      )),
      Failure(:final message, :final kind, :final code) => Failure(
        message: message,
        kind: kind,
        code: code,
      ),
    };
  }

  /// Asks again with the count the core gives now, kept against [mark], the
  /// tail the user last saw.
  Future<void> _askAgain(int mark, {required String reason}) async {
    final unsent = await _unsent();
    if (!ref.mounted) return;
    switch (unsent) {
      case Success(:final value):
        _ask(value.count, mark, reason: reason);
      case Failure(:final message):
        state = CopySignOutFailed(_failureText(message));
    }
  }

  /// Whether the copy can't be opened because its key is gone (A69).
  bool get _keyLost => ref.read(lostCopyProvider).keyLost;

  /// Whether another tab keeps the copy (FR-SY-15).
  bool get _elsewhere =>
      ref.read(copyHeldElsewhereProvider) ||
      ref.read(localCopyAccessProvider) is CopyAccessElsewhere;

  /// A core call that failed because another tab keeps the copy says so in
  /// the words the app uses for it (A61).
  String _failureText(String message) =>
      _elsewhere ? copyHeldElsewhere : message;

  void _ask(int unsent, int mark, {String? reason}) {
    _seen = unsent;
    _mark = mark;
    state = CopySignOutAsk(
      unsent: unsent,
      canSend: !_forAnother && _canSend(),
      forAnotherSubject: _forAnother,
      reason: reason,
    );
  }

  /// Sending needs the copy's own account verified by the server (FR-SE-36,
  /// BR-49), and sync neither offline, nor paused, nor stopped for an
  /// erased account (FR-SY-18).
  bool _canSend() {
    final marker = ref.read(instanceConfigProvider).localCopy;
    final session = ref.read(sessionProvider);
    if (marker == null ||
        session is! SignedIn ||
        session.subjectReference != marker.subject ||
        session.server != ServerSession.verified) {
      return false;
    }
    return switch (ref.read(syncControllerProvider).phase) {
      SyncPhase.offline ||
      SyncPhase.pausedPayment ||
      SyncPhase.pausedSignIn ||
      SyncPhase.accountErased => false,
      _ => true,
    };
  }

  void _reply(bool yes) {
    final answer = _answer;
    _answer = null;
    if (answer != null && !answer.isCompleted) answer.complete(yes);
  }

  static void _report(Object error, StackTrace stack) =>
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local copy',
          context: ErrorDescription('while signing out of a copy'),
        ),
      );
}
