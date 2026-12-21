/// Restoring a session at start-up (UC-11).
///
/// The order is the whole point: read, parse, **verify**, then admit. A token
/// is never trusted for being present — `AF-03` is explicit that an unreachable
/// API means the user is not admitted, rather than admitted optimistically and
/// corrected later on a screen showing their money.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../core/bindings/core_dispatcher.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/network/ffi_transport.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/token_claims.dart';
import '../data/session_repository.dart';

/// Where start-up has got to.
@immutable
sealed class SessionRestoreState {
  const SessionRestoreState();
}

/// Reading and verifying. Nothing that depends on a session is shown yet.
@immutable
final class SessionRestoreInProgress extends SessionRestoreState {
  const SessionRestoreInProgress();
}

/// Finished — with a session or without one. Either way the application may
/// proceed, and the router decides where to.
@immutable
final class SessionRestoreComplete extends SessionRestoreState {
  const SessionRestoreComplete();
}

/// Restoration could not be completed, and the user is **not** admitted.
///
/// Distinct from "no session": the difference between "you are signed out" and
/// "we could not tell" matters to the person looking at the screen, and only
/// one of them is worth offering a retry for.
@immutable
final class SessionRestoreFailed extends SessionRestoreState {
  const SessionRestoreFailed({
    required this.message,
    required this.canRetry,
    this.openElsewhere = false,
  });

  final String message;

  /// Whether the web core is held by another tab (`FR-CF-12`): the message
  /// then asks the user to "select Try again", so the retry must be named so.
  final bool openElsewhere;

  /// Whether retrying could plausibly help. True for an unreachable instance
  /// (`AF-03`), false for storage this platform cannot provide (`AF-04`).
  final bool canRetry;
}

final sessionRestoreProvider =
    NotifierProvider<SessionRestoreController, SessionRestoreState>(
      SessionRestoreController.new,
    );

class SessionRestoreController extends Notifier<SessionRestoreState> {
  @override
  SessionRestoreState build() => const SessionRestoreInProgress();

  /// Runs the restore. Safe to call again — that is what `AF-03`'s retry does.
  Future<void> restore() async {
    state = const SessionRestoreInProgress();

    final String? token;
    try {
      token = await ref.read(tokenStoreProvider).read();
    } on Object {
      // AF-04. The platform cannot give us secure storage — on the web with
      // site data blocked, for instance. Reported honestly, and not retried:
      // it will fail identically next time.
      state = const SessionRestoreFailed(
        message:
            'This device cannot store a session securely, so a previous one '
            'could not be restored. Please sign in.',
        canRetry: false,
      );
      return;
    }

    // AF-01. No token is the ordinary case on a first run, and is not a
    // failure — the router sends them to sign in.
    final instance = ref.read(instanceConfigProvider);
    final marker = instance.holdsLocalCopy ? instance.localCopy : null;

    if (token == null || token.isEmpty) {
      // A copy stays open without a token: its session is the server's
      // having ended, and signing in again verifies it (FR-SY-06).
      if (marker != null) {
        await ref
            .read(sessionProvider.notifier)
            .openCopySession(_copySession(marker, ServerSession.ended));
      }
      state = const SessionRestoreComplete();
      return;
    }

    // In the instance's local mode the token is the core's, opaque by design
    // (fortuna-api NFR-33): there is nothing in it to read, so only the core
    // can say whether it still stands, and it forgets every session when it
    // shuts down. Its session is always the account owner's.
    final mode = ref.read(instanceConfigProvider).mode;
    final fromCore = mode == AppMode.local;

    // AF-05, and a malformed token besides. Discarded rather than sent to the
    // API, since a token this client cannot read is one it could not act on
    // even if the API accepted it.
    final claims = fromCore ? null : TokenClaims.tryParse(token);

    // A copy's device holds another account's token: the copy is what
    // there is to open, as if there were no token (FR-SY-06). Even a token
    // the server accepts is not this copy's to use, and is dropped.
    if (marker != null && claims != null && claims.subject != marker.subject) {
      await ref
          .read(sessionProvider.notifier)
          .openCopySession(
            _copySession(marker, ServerSession.ended),
            // Left in the store the bearer interceptor would send it for
            // the copy owner's server-bound requests, as someone else.
            clearToken: true,
          );
      state = const SessionRestoreComplete();
      return;
    }
    if (!fromCore && claims == null) {
      await _discard(
        reason: 'The stored session could not be read. Please sign in again.',
      );
      return;
    }

    // The copy's own subject holds the token (FR-SY-06): what the server
    // cannot say leaves the copy open instead of keeping the user out.
    final ofCopy = marker != null && claims?.subject == marker.subject;

    final result = await ref
        .read(sessionRepositoryProvider)
        .verifyCurrentToken();

    switch (result) {
      case Success<VerifiedProfile>():
        // Only here — after the API confirmed it — does a session exist.
        await ref
            .read(sessionProvider.notifier)
            .grant(
              token: token,
              session: SignedIn(
                // The mode is the installation's, not the token's: it is what
                // UC-01 resolved. The token's `fortuna_local` claim only says
                // the identity is a local one, which is a consequence of the
                // mode rather than a second opinion about it.
                role: claims?.role ?? Role.accountOwner,
                mode: mode,
                subjectReference: claims?.subject ?? localSubjectReference,
              ),
            );
        state = const SessionRestoreComplete();

      case Failure<VerifiedProfile>(:final kind)
          when ofCopy && _isUnconfirmed(kind):
        await ref
            .read(sessionProvider.notifier)
            .openCopySession(_copySession(marker, ServerSession.unverified));
        state = const SessionRestoreComplete();

      // FR-SY-07: the server refused the token, the copy stays.
      case Failure<VerifiedProfile>(:final kind)
          when ofCopy &&
              (kind == FailureKind.unauthenticated ||
                  kind == FailureKind.forbidden):
        await ref
            .read(sessionProvider.notifier)
            .openCopySession(
              _copySession(marker, ServerSession.ended),
              clearToken: true,
            );
        state = const SessionRestoreComplete();

      case Failure<VerifiedProfile>(:final kind, :final message):
        switch (kind) {
          // AF-02. The API rejected it: discard and sign in again.
          case FailureKind.unauthenticated:
          case FailureKind.forbidden:
            await _discard();

          // AF-03. We could not reach the instance, so we do not know whether
          // the token is good — and an unknown token admits nobody. The token
          // is kept, because it may well still be valid.
          case FailureKind.unreachable:
          case FailureKind.serverError:
          // A billing refusal or a size refusal says nothing about the
          // token, so it is kept and the API's reason is shown.
          case FailureKind.paymentRequired:
          case FailureKind.tooLarge:
            state = SessionRestoreFailed(
              message: message,
              canRetry: true,
              // The core's problem reaches here only as its message, which
              // the transport words with coreProblemMessage.
              openElsewhere:
                  message ==
                  coreProblemMessage(CoreUnavailableKind.openElsewhere),
            );

          case FailureKind.invalidInput:
          case FailureKind.notFound:
          case FailureKind.conflict:
            await _discard();

          // The offline core cannot verify a token at all. Retrying would be
          // refused identically, and keeping the token would stop at this
          // screen on every start, so it is discarded with the core's reason
          // and the user signs in again.
          case FailureKind.unavailableOffline:
            await _discard(reason: message);
        }
    }
  }

  /// Drops the stored token and finishes without a session.
  ///
  /// Uses the same path as a token the API rejected, because that is what this
  /// is: a token that will not be honoured. It ends the session even if the
  /// store cannot be cleared, since keeping a session on an unusable token
  /// helps nobody.
  Future<void> _discard({String? reason}) async {
    await ref
        .read(sessionProvider.notifier)
        .rejectedByApi(reason: reason ?? 'Please sign in again.');
    state = const SessionRestoreComplete();
  }

  static bool _isUnconfirmed(FailureKind kind) =>
      kind == FailureKind.unreachable || kind == FailureKind.serverError;

  /// The copy owner's session, as the account owner (the marker names no role).
  SignedIn _copySession(LocalCopyMarker marker, ServerSession server) =>
      SignedIn(
        role: Role.accountOwner,
        mode: ref.read(instanceConfigProvider).mode,
        subjectReference: marker.subject,
        server: server,
      );

  /// Asks the server again about a session that is [ServerSession.unverified]:
  /// accepted makes it verified, refused ends it, and anything else leaves it.
  Future<void> reverify() async {
    final session = ref.read(sessionProvider);
    if (session is! SignedIn || session.server != ServerSession.unverified) {
      return;
    }

    final result = await ref
        .read(sessionRepositoryProvider)
        .verifyCurrentToken();
    if (!ref.mounted) return;

    // The session may have moved on while the server was asked.
    final current = ref.read(sessionProvider);
    if (current is! SignedIn || current.server != ServerSession.unverified) {
      return;
    }

    switch (result) {
      case Success<VerifiedProfile>():
        await ref
            .read(sessionProvider.notifier)
            .openCopySession(current.copyWith(server: ServerSession.verified));
      case Failure<VerifiedProfile>(:final kind)
          when kind == FailureKind.unauthenticated ||
              kind == FailureKind.forbidden:
        await ref
            .read(sessionProvider.notifier)
            .openCopySession(
              current.copyWith(server: ServerSession.ended),
              clearToken: true,
            );
      case Failure<VerifiedProfile>():
        break;
    }
  }
}
