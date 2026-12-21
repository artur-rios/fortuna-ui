/// The route guard's decision, as a pure function (IR-03, FR-AD-06).
///
/// Separated from `router.dart` so it can be tested directly on its inputs
/// rather than only by pumping a router: this is the rule that decides who
/// reaches what, and it deserves tests that state each case plainly.
library;

import '../core/config/instance_config.dart';
import '../core/session/session.dart';
import 'routes.dart';

/// Decides where a request for [location] should go.
///
/// Returns `null` to admit it, or the location to redirect to. Applied to
/// **every** route however it was reached — a typed URL, a deep link, a
/// restored session (`FR-AD-06`).
///
/// [destination] is the route the user was heading for before they were sent to
/// sign in, carried in the query string. It is a **suggestion**, not an
/// instruction: it is re-evaluated through this same function before being
/// honoured, so a remembered destination cannot be used to reach somewhere the
/// role may not go.
String? resolveRedirect({
  required InstanceConfig instance,
  required SessionState session,
  required String location,
  String? destination,
}) {
  // Moneta sends the browser back to these, and a browser that never set
  // Fortuna up may be the one it sends: they read nothing, so they come first.
  if (Routes.billingReturns.contains(location)) return null;

  // Nothing works without somewhere to send requests, so setup precedes even
  // sign-in (UC-01).
  if (!instance.isResolved) {
    return location == Routes.setup ? null : Routes.setup;
  }

  // Plans are read signed in or not, in every mode, once there is an instance
  // to ask. An owner on them is not sent home.
  if (location == Routes.plans) return null;

  final offline = instance.mode == AppMode.local;

  // A local account belongs to local mode (UC-06 … UC-08). Anywhere
  // else its screens would create or recover an identity nothing signs in as.
  if (Routes.localAccount.contains(location)) {
    if (!offline) {
      return session is SignedIn ? homeFor(session.role) : Routes.signIn;
    }
    // UC-08 signs the user in before it shows what recovery cost and offers
    // new codes, so this screen stays put on either side of that moment.
    if (location == Routes.localRecovery) return null;
  }

  if (!session.isAuthenticated) {
    // Offline the local account is the only way in (FR-CF-07), so the
    // connected sign-in hands over to it, remembered destination and all.
    if (offline && location == Routes.signIn) {
      return Uri(
        path: Routes.localSignIn,
        queryParameters: destination == null
            ? null
            : {Routes.destinationParameter: destination},
      ).toString();
    }

    // ChallengePending lands here too, deliberately: until the second factor is
    // accepted, the application is in the same state as signed out (BR-19).
    // What it adds is somewhere to answer the challenge (UC-04): the sign-in
    // form and every protected route lead there, the destination kept, while
    // the other anonymous screens stay reachable (AF-04).
    final challenged = session is ChallengePending;
    final remembered = destination == null || destination.isEmpty
        ? null
        : {Routes.destinationParameter: destination};
    if (challenged && location == Routes.signIn) {
      return Uri(
        path: Routes.twoFactor,
        queryParameters: remembered,
      ).toString();
    }
    // Without a challenge there is nothing to answer: sign-in starts over
    // (AF-03), going where it was going.
    if (!challenged && location == Routes.twoFactor) {
      return Uri(
        path: offline ? Routes.localSignIn : Routes.signIn,
        queryParameters: remembered,
      ).toString();
    }
    if (Routes.anonymous.contains(location)) return null;

    // AF-02: the destination is remembered, so signing in returns the user to
    // where they were going rather than dropping them on a home screen and
    // making them find it again. A path, never a token (FR-DA-12).
    return Uri(
      path: challenged
          ? Routes.twoFactor
          : offline
          ? Routes.localSignIn
          : Routes.signIn,
      queryParameters: {Routes.destinationParameter: location},
    ).toString();
  }

  final signedIn = session as SignedIn;

  // A copy stays open while the server session is unverified or ended; signing
  // in again is how it is verified, so sign-in stays reachable. The two-factor
  // screen answers a challenge, and a session has none pending (a challenge
  // is not a SignedIn).
  if (signedIn.server != ServerSession.verified) {
    if (location == Routes.signIn) return null;
    if (location == Routes.twoFactor) return Routes.signIn;
  }

  // An authenticated user has no business on the anonymous routes — but if they
  // arrived carrying a remembered destination, that is where they were going.
  if (Routes.anonymous.contains(location)) {
    final remembered = destination ?? '';
    if (remembered.isNotEmpty && remembered != location) {
      // Re-evaluated rather than trusted: a destination remembered before
      // sign-in may be one this role cannot reach, and an admitted-by-default
      // redirect would be a hole in the guard rather than a convenience.
      final wouldRefuse = resolveRedirect(
        instance: instance,
        session: session,
        location: remembered,
      );
      if (wouldRefuse == null) return remembered;
    }

    return homeFor(signedIn.role);
  }

  // Settings is presentation, not financial data, so both roles reach it —
  // which is why it is exempt from the split below rather than duplicated
  // under each role's tree.
  if (Routes.sharedByBothRoles.contains(location)) return null;

  // A local account has no second factor to manage (UC-10).
  if (offline && location == Routes.twoFactorSettings) return Routes.settings;

  final isAdminRoute =
      location == Routes.admin || location.startsWith('${Routes.admin}/');
  final isAdmin = signedIn.role == Role.instanceAdministrator;

  // Two refusals in one comparison. An account owner is redirected away from
  // the administrative area without being told it exists (FR-AD-05); an
  // administrator is kept out of the financial application entirely, because
  // running the instance is not a reason to read its contents (FR-AD-03).
  if (isAdminRoute != isAdmin) {
    return homeFor(signedIn.role);
  }

  return null;
}

/// Where a role belongs when it is redirected.
String homeFor(Role role) =>
    role == Role.instanceAdministrator ? Routes.admin : Routes.home;
