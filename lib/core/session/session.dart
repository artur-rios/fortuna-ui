/// Session state (FR-SE-04, FR-SE-18, FR-SE-19, BR-19).
///
/// The states are a sealed hierarchy so the router's guard must handle every
/// one of them exhaustively — a new state cannot be added without the compiler
/// pointing at the guard.
///
/// [ChallengePending] deliberately holds nothing a session holds. Until a
/// second factor is accepted the application is in the same state as signed
/// out: a half-authenticated session is an authenticated session with extra
/// steps.
library;

import 'package:meta/meta.dart';

/// What the signed-in identity may do (`FR-AD-01`, `FR-AD-05`).
/// Resolved from the token's `role` claim, which the API writes as a **numeric**
/// role id rather than a name. The mapping lives in `TokenClaims`, next to the
/// parsing that produces it, so there is one place that knows the API's
/// vocabulary.
enum Role { accountOwner, instanceAdministrator }

/// Which shape this installation runs in (`FR-CF-03`).
enum AppMode { connected, selfHosted, local }

/// The application's session, in exactly one state at a time.
@immutable
sealed class SessionState {
  const SessionState();

  /// Whether a screen holding financial data may be shown. True for
  /// [SignedIn] and nothing else.
  bool get isAuthenticated => this is SignedIn;
}

/// Nobody is signed in. The starting state, and the one every failure and
/// sign-out returns to.
@immutable
final class SignedOut extends SessionState {
  const SignedOut({this.reason});

  /// Why the session ended, where there is something worth telling the user —
  /// an expired token, for instance. `null` on a deliberate sign-out.
  final String? reason;
}

/// Credentials have been submitted and the API has not yet answered.
@immutable
final class Authenticating extends SessionState {
  const Authenticating();
}

/// The first factor was accepted and a second is required.
///
/// Grants nothing: [SessionState.isAuthenticated] is false here, so the guard
/// treats it exactly as [SignedOut] (`BR-19`).
@immutable
final class ChallengePending extends SessionState {
  const ChallengePending({
    required this.challengeToken,
    required this.methods,
    required this.expiresAt,
  });

  /// Held in memory only, never written to storage — it is a credential.
  final String challengeToken;

  /// Which second factors this account accepts.
  final List<String> methods;

  final DateTime expiresAt;

  bool hasExpired({required DateTime now}) => now.isAfter(expiresAt);
}

/// The [SignedIn.subjectReference] of a session the Fortuna core issued.
///
/// The core's session token is opaque by design (fortuna-api `NFR-33`: it is
/// kept only as a hash, in memory, until it expires or the core shuts down),
/// so it names no subject. The reference is never read, and a local
/// installation has one account, so a fixed marker stands in for it.
const localSubjectReference = 'local';

/// What the server says of a session (FR-SE-18, FR-SY-06).
///
/// Only a device that holds a local copy ever sees anything but [verified]:
/// there the copy stays open while the server cannot vouch for the session.
enum ServerSession {
  /// The server accepted the token.
  verified,

  /// The server could not be asked (offline, or it failed), so the stored
  /// token is neither confirmed nor refused.
  unverified,

  /// The server refused the token, or there is none. The copy stays open.
  ended,
}

/// A verified session.
@immutable
final class SignedIn extends SessionState {
  const SignedIn({
    required this.role,
    required this.mode,
    required this.subjectReference,
    this.server = ServerSession.verified,
  });

  /// What the server says of this session.
  final ServerSession server;

  SignedIn copyWith({ServerSession? server}) => SignedIn(
    role: role,
    mode: mode,
    subjectReference: subjectReference,
    server: server ?? this.server,
  );

  final Role role;
  final AppMode mode;

  /// The opaque subject the token names. Never displayed as an identity.
  final String subjectReference;
}
