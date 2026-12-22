/// The route table, as constants rather than string literals scattered through
/// the application.
///
/// The full surface is specified in System Requirements §5. Routes are added
/// here by the use case that implements the screen behind them; the guard in
/// `router.dart` needs no change when one is, because it classifies by prefix
/// and by [anonymous] membership rather than by enumerating every route.
library;

abstract final class Routes {
  // Anonymous.
  static const setup = '/setup';
  static const signIn = '/sign-in';

  /// Creating an account with a name, an address and a password, or with
  /// Google (`UC-47`), and by invitation (`UC-48`). Anonymous for the obvious
  /// reason.
  static const signUp = '/sign-up';

  /// The query parameter an invitation's link carries its code in (`UC-48`).
  /// The link may also carry a `scope`, which is ignored: the API attaches the
  /// instance's own.
  static const invitationCodeParameter = 'code';

  /// The second-factor challenge (`UC-04`). Anonymous because a challenge
  /// grants nothing — until it is satisfied the application is signed out
  /// (`BR-19`).
  static const twoFactor = '/sign-in/two-factor';

  /// Recovering a password and verifying an address (`UC-09`).
  static const passwordRecovery = '/password-recovery';

  /// Where a reset link lands, carrying its token in the query string.
  static const passwordReset = '/password-reset';
  static const verifyEmail = '/verify-email';

  /// Signing in to the desktop local account (`UC-07`): offline, the sign-in.
  ///
  /// The local-account routes exist only in local mode; the guard
  /// sends a signed-out user here instead of [signIn] there, and refuses all
  /// three elsewhere (`FR-CF-07`).
  static const localSignIn = '$signIn/local';

  /// Creating the desktop local account (`UC-06`).
  static const createLocalAccount = '$localSignIn/create';

  /// Recovering the desktop local account with a code (`UC-08`).
  ///
  /// Reachable signed out **and** signed in: recovery signs the user in before
  /// it shows what it cost and offers new codes, so the guard must not send
  /// them away from the screen at the moment it signs them in.
  static const localRecovery = '$localSignIn/recover';

  /// The routes of the desktop local account.
  static const Set<String> localAccount = {
    localSignIn,
    createLocalAccount,
    localRecovery,
  };

  /// The query parameter a reset or verification link carries its token in.
  static const tokenParameter = 'token';

  // Account owner.
  static const home = '/';

  /// Reachable by both roles: presentation choices are not financial data.
  static const settings = '/settings';

  /// Data rights: consents, complete export and erasure (`UC-42` … `UC-44`).
  static const privacy = '/privacy';

  /// Managing the second factor (`UC-10`): the owner's, under settings. Not
  /// offline: a local account has no second factor.
  static const twoFactorSettings = '$settings/security';

  /// Holdings (`UC-14` … `UC-18`).
  static const accounts = '/accounts';
  static const creditCards = '/credit-cards';

  /// A card's billing cycles, and one statement within them (`UC-16`).
  ///
  /// Nested under the card because a statement has no meaning apart from it,
  /// and because the guard classifies by prefix — a route under an owner route
  /// needs no separate entry to be protected.
  static const cardStatements = '$creditCards/:id/statements';
  static const cardStatement = '$creditCards/:id/statements/:statementId';

  /// The concrete path for one card's cycles.
  static String statementsOf(String creditCardId) =>
      '$creditCards/$creditCardId/statements';

  /// The concrete path for one statement.
  static String statementOf({
    required String creditCardId,
    required String statementId,
  }) => '$creditCards/$creditCardId/statements/$statementId';

  /// Investments and one investment (`UC-17`, `UC-18`).
  static const investments = '/investments';
  static const investment = '$investments/:id';

  /// The concrete path for one investment.
  static String investmentOf(String id) => '$investments/$id';

  /// Recording and editing money movement (`UC-19`, `UC-20`).
  static const transactions = '/transactions';
  static const recordTransaction = '$transactions/new';
  static const transaction = '$transactions/:id';

  /// The concrete path for one transaction.
  static String transactionOf(String id) => '$transactions/$id';

  /// Recording a transfer (`UC-21`).
  static const recordTransfer = '/transfers/new';

  /// Recording an installment purchase (`UC-22`).
  static const recordInstallment = '/installments/new';

  /// Recurring commitments, as rules (`UC-23`).
  static const recurring = '/recurring';

  /// Budgets and goals (`UC-28`, `UC-29`).
  static const budgets = '/budgets';
  static const goals = '/goals';

  static const categories = '/categories';
  static const labels = '/labels';
  static const imports = '/imports';

  /// The raw records one import job took in (`UC-34`).
  static const importRecords = '$imports/:id/records';

  /// The concrete path for one job's records.
  static String importRecordsOf(String jobId) => '$imports/$jobId/records';
  static const importFile = '/imports/new';
  static const connections = '/connections';

  /// Data sources and connecting an institution (`UC-30`).
  static const dataSources = '/sources';

  /// Charts and drill-down (`UC-36`, `UC-37`).
  static const insight = '/insight';

  /// Projections and committed obligations (`UC-38`).
  static const projections = '$insight/projections';

  /// Deleted records: restore or remove permanently (`UC-40`).
  static const deleted = '/deleted';

  static const audit = '/audit';

  /// Plans and prices: read before anyone signs in, and by owners too.
  static const plans = '/plans';

  /// Where Moneta sends the browser back to: after paying, after closing the
  /// checkout, and after leaving its portal. They read nothing and call
  /// nothing, so a browser that never set Fortuna up may open them.
  static const billingSubscribed = '/billing/subscribed';
  static const billingCheckoutClosed = '/billing/checkout-closed';
  static const billingDone = '/billing/done';

  /// The three return pages.
  static const Set<String> billingReturns = {
    billingSubscribed,
    billingCheckoutClosed,
    billingDone,
  };

  /// The owner's subscription, under settings (owners only: [settings] is
  /// shared, but only by exact match).
  static const settingsBilling = '$settings/billing';

  /// This device: server only, or a copy kept on it (`UC-55`), and the
  /// copy's sync status. Owners only: [settings] is shared, but only by
  /// exact match.
  static const settingsDevice = '$settings/device';

  /// The changes the server refused, waiting for Redo or Discard (`UC-59`).
  static const settingsDeviceConflicts = '$settingsDevice/conflicts';

  // Instance administrator.
  static const admin = '/admin';

  /// The instance's users and their grants (administrators only, by prefix).
  static const adminUsers = '$admin/users';

  /// The query parameter carrying where the user was going before sign-in
  /// (`UC-46 AF-02`).
  static const destinationParameter = 'from';

  /// Routes an authenticated user of **either** role may reach.
  static const Set<String> sharedByBothRoles = {settings, privacy};

  /// Routes reachable without a session.
  ///
  /// Membership of this set is the *only* thing that makes a route anonymous —
  /// which is what stops a new screen being reachable by having forgotten to
  /// guard it. ([localRecovery] is the one route reachable either way, and the
  /// guard names it.)
  static const Set<String> anonymous = {
    setup,
    signIn,
    signUp,
    twoFactor,
    passwordRecovery,
    passwordReset,
    verifyEmail,
    localSignIn,
    createLocalAccount,
  };
}
