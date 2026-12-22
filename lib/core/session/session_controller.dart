/// The session provider (FR-SE-18, FR-SE-21, IR-03).
///
/// Owns the transitions of [SessionState] and nothing else: how a credential
/// becomes a session is each sign-in use case's business, and it calls
/// [SessionController.grant] with the outcome.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../config/instance_config.dart';
import '../network/local_copy_access.dart' show copyHeldElsewhereProvider;
import '../storage/token_store.dart';
import 'session.dart';
import 'session_teardown.dart';

/// Supplies the token store. Overridden in tests with an in-memory fake.
final tokenStoreProvider = Provider<TokenStore>(
  (ref) => throw UnimplementedError(
    'tokenStoreProvider must be overridden at start-up with the platform store',
  ),
);

/// The outcome of a deliberate sign-out (`UC-12`).
@immutable
sealed class SignOutOutcome {
  const SignOutOutcome();
}

/// The session ended and nothing of it remains.
@immutable
final class SignedOutCleanly extends SignOutOutcome {
  const SignedOutCleanly();
}

/// The token could not be removed, so the session did **not** end.
///
/// `AF-04`: the user is not presented as signed out while their token is still
/// on the device. Telling someone they have signed out when they have not is
/// the one outcome worse than refusing to sign them out.
@immutable
final class SignOutFailed extends SignOutOutcome {
  const SignOutFailed(this.message);

  final String message;
}

final sessionProvider = NotifierProvider<SessionController, SessionState>(
  SessionController.new,
);

class SessionController extends Notifier<SessionState> {
  @override
  SessionState build() => const SignedOut();

  /// The copy's session, set aside while a sign-in attempt replaces it, so a
  /// failed attempt gives it back (FR-SY-06).
  SignedIn? _aside;

  /// The copy's session in [candidate], where this device holds a copy and
  /// [candidate] is the copy's own subject's.
  SignedIn? _copySession(SessionState candidate) {
    final copy = ref.read(instanceConfigProvider);
    if (!copy.holdsLocalCopy || candidate is! SignedIn) return null;
    return candidate.subjectReference == copy.localCopy!.subject
        ? candidate
        : null;
  }

  void _setAside() {
    final copy = _copySession(state);
    if (copy != null) _aside = copy;
  }

  /// Opens the copy's session without a granted token: restored as unverified
  /// or ended, or verified again. With [clearToken] the stored token goes.
  ///
  /// Not where the copy is marked for its account's erasure (A68): a start
  /// that raced the erase is signed out instead, and the copy never opens
  /// without a password for an account that no longer exists.
  ///
  /// Where the copy is gone (discarded, its key lost), a session the server
  /// verified is still one (A74). One it didn't has no copy to stay open on,
  /// and ends, unless it already ended: as a refused token's does, with a
  /// reason, where the server refused it ([ServerSession.ended]); signed out
  /// with no reason and the token kept where the server was never reached
  /// ([ServerSession.unverified]), since it may still accept that token.
  Future<void> openCopySession(
    SignedIn session, {
    bool clearToken = false,
  }) async {
    if (clearToken) await _clearToken();
    final copy = ref.read(instanceConfigProvider);
    if (copy.localCopy?.ending == LocalCopyEnding.eraseAccount) {
      if (state is! SignedOut) state = const SignedOut();
      return;
    }
    if (!copy.holdsLocalCopy && session.server != ServerSession.verified) {
      if (state is SignedOut) return;
      if (session.server == ServerSession.unverified) {
        await _endKeepingToken();
      } else {
        await rejectedByApi();
      }
      return;
    }
    state = session;
  }

  Future<void> _clearToken() async {
    try {
      await ref.read(tokenStoreProvider).clear();
    } on Object {
      // The session ends regardless, as in [rejectedByApi].
    }
  }

  /// Restores a session at start-up (`UC-11`).
  ///
  /// [verify] asks the API whether the stored token is still good. The session
  /// is **never** granted on the presence of a token alone — an unverified
  /// token is exactly the case `AF-03` refuses to admit.
  ///
  /// A store that can't be read restores nothing: the user signs in, and the
  /// app is never stuck at start-up (`AF-04`).
  Future<void> restore({
    required Future<SignedIn?> Function(String token) verify,
  }) async {
    final store = ref.read(tokenStoreProvider);
    final String? token;
    try {
      token = await store.read();
    } on Object {
      state = const SignedOut();
      return;
    }

    if (token == null || token.isEmpty) {
      state = const SignedOut();
      return;
    }

    final verified = await verify(token);
    if (verified == null) {
      await store.clear();
      state = const SignedOut();
      return;
    }

    state = verified;
  }

  /// Records that credentials have been submitted.
  void beginAuthentication() {
    _setAside();
    state = const Authenticating();
  }

  /// Records that the API answered with a two-factor challenge (`UC-04`).
  void challenge(ChallengePending pending) {
    _setAside();
    state = pending;
  }

  /// Returns to signed out from an authentication that did not complete.
  ///
  /// Every sign-in failure ends here, and so does an abandoned or expired
  /// challenge (`UC-04 AF-03`). Named for what it means rather than reusing
  /// [signOut], which tears down caches and view state that a failed sign-in
  /// never built.
  ///
  /// Where a copy's session was set aside, it comes back instead: a failed
  /// sign-in does not end the copy's offline session (FR-SY-06).
  void challengeAbandoned({String? reason}) {
    // Only an attempt can be abandoned: a session is not one (a second call
    // must not end a copy's session).
    if (state is! Authenticating && state is! ChallengePending) return;
    final aside = _aside;
    _aside = null;
    state = aside ?? SignedOut(reason: reason);
  }

  /// Grants a session and persists its token.
  Future<void> grant({required String token, required SignedIn session}) async {
    await ref.read(tokenStoreProvider).write(token);
    _aside = null;
    state = session;
  }

  /// Ends the session for good, copy or not: the token goes, everything is
  /// torn down and the session is signed out with [reason]. For an account
  /// that no longer exists, where keeping a copy's session open would be
  /// wrong ([rejectedByApi] keeps it).
  Future<void> endSession({String? reason}) async {
    await _clearToken();
    await ref.read(sessionTeardownProvider).runAll();
    _aside = null;
    state = SignedOut(reason: reason);
  }

  /// Ends this tab's session where another tab of this browser took a copy
  /// of another account's data (A74): everything is torn down and the
  /// session signed out with [reason], and the stored token is left alone.
  /// Shared by the tabs, it is the other tab's now, whose session still
  /// needs it.
  Future<void> endTabSession({String? reason}) => _endKeepingToken(reason);

  /// Tears everything down and signs out with [reason], leaving the stored
  /// token as it is.
  Future<void> _endKeepingToken([String? reason]) async {
    await ref.read(sessionTeardownProvider).runAll();
    _aside = null;
    state = SignedOut(reason: reason);
  }

  /// Signs out deliberately (`UC-12` main flow).
  ///
  /// Clears the token first and only then the caches and view state, so that a
  /// failure to remove the token leaves everything intact rather than
  /// half-cleared — see `AF-04`.
  Future<SignOutOutcome> signOut() async {
    try {
      await ref.read(tokenStoreProvider).clear();
    } on Object {
      return const SignOutFailed(
        'Your session could not be ended on this device. '
        'Please try again.',
      );
    }

    await ref.read(sessionTeardownProvider).runAll();
    _aside = null;
    state = const SignedOut();
    return const SignedOutCleanly();
  }

  /// Ends the session because the API rejected the token mid-flight
  /// (`FR-SE-19`, `UC-12 AF-01`).
  ///
  /// Unlike [signOut] this always ends the session, even if the token cannot be
  /// removed: a token the API has rejected is worthless, and staying signed in
  /// on it would offer a session that cannot do anything. Any token left behind
  /// is discarded at the next start-up, where `UC-11 AF-02` refuses it.
  ///
  /// Deliberately does not retry, refresh, or replay the interrupted action:
  /// silently replaying a financial write the user cannot see is how an action
  /// happens twice (`FR-SE-20`, `AF-02`).
  Future<void> rejectedByApi({
    String reason = 'Your session expired. Please sign in again.',
  }) async {
    await _clearToken();

    // A copy outlives the server session (FR-SY-07): the token goes and the
    // session ends on the server's side only, with nothing torn down. While a
    // sign-in attempt holds the copy's session aside, that one ends instead.
    // An ended session stays the instance it was: a new one would wake what
    // watches the session, which asks the server again, which refuses again.
    // A72: a tab where another tab holds the copy holds none: its session
    // ends as one without a copy does.
    final elsewhere = ref.read(copyHeldElsewhereProvider);
    final copy = elsewhere ? null : _copySession(state);
    if (copy != null) {
      if (copy.server != ServerSession.ended) {
        state = copy.copyWith(server: ServerSession.ended);
      }
      return;
    }
    final aside = _aside;
    if (!elsewhere && aside != null && state is! SignedIn) {
      _aside = aside.copyWith(server: ServerSession.ended);
      return;
    }

    _aside = null;
    await ref.read(sessionTeardownProvider).runAll();
    state = SignedOut(reason: reason);
  }
}
