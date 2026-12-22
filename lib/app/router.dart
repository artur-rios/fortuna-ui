/// Routing, and the wiring of **the** route guard (IR-03, FR-AD-06).
///
/// The guard's decision itself lives in `route_guard.dart` as a pure function,
/// so it is tested on its inputs rather than through a pumped router.
///
/// There is exactly one redirect in this application, and every route passes
/// through it — a typed web URL, a deep link, a restored session, an ordinary
/// tap. A guard applied per screen is a guard somebody forgets on the screen
/// that mattered.
///
/// Hiding a control is never the protection (`FR-AD-07`). This redirect and the
/// API both refuse; concealment is a courtesy to the user.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext, Router;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/config/instance_config.dart';
import '../core/navigation/document_navigator.dart';
import '../core/session/session_controller.dart';
import '../features/administration/ui/instance_health_screen.dart';
import '../features/administration/ui/users_screen.dart';
import '../features/audit/ui/audit_trail_screen.dart';
import '../features/auth/state/local_account_status.dart';
import '../features/auth/ui/create_local_account_screen.dart';
import '../features/auth/ui/local_recovery_screen.dart';
import '../features/auth/ui/local_sign_in_gate.dart';
import '../features/auth/ui/password_recovery_screen.dart';
import '../features/auth/ui/sign_in_screen.dart';
import '../features/auth/ui/sign_up_screen.dart';
import '../features/auth/ui/two_factor_challenge_screen.dart';
import '../features/auth/ui/two_factor_screen.dart';
import '../features/billing/ui/billing_settings_screen.dart';
import '../features/billing/ui/data_move_screens.dart';
import '../features/billing/ui/return_page.dart';
import '../features/billing/ui/subscribe_flow.dart';
import '../features/billing/ui/subscription_notice.dart';
import '../features/categories/ui/categories_screen.dart';
import '../features/holdings/ui/accounts_screen.dart';
import '../features/holdings/ui/card_statements_screen.dart';
import '../features/holdings/ui/credit_cards_screen.dart';
import '../features/holdings/ui/investment_screen.dart';
import '../features/holdings/ui/investments_screen.dart';
import '../features/holdings/ui/statement_screen.dart';
import '../features/ingestion/ui/connections_screen.dart';
import '../features/ingestion/ui/data_sources_screen.dart';
import '../features/ingestion/ui/import_file_screen.dart';
import '../features/ingestion/ui/import_jobs_screen.dart';
import '../features/ingestion/ui/imported_records_screen.dart';
import '../features/insight/ui/insight_screen.dart';
import '../features/insight/ui/projections_screen.dart';
import '../features/labels/ui/labels_screen.dart';
import '../features/lifecycle/ui/deleted_records_screen.dart';
import '../features/local_copy/ui/conflicts_screen.dart';
import '../features/local_copy/ui/device_screen.dart';
import '../features/local_copy/ui/sync_status_line.dart';
import '../features/planning/ui/budgets_screen.dart';
import '../features/planning/ui/goals_screen.dart';
import '../features/preferences/ui/settings_screen.dart';
import '../features/privacy/ui/privacy_screen.dart';
import '../features/recurring/ui/recurring_screen.dart';
import '../features/setup/ui/setup_screen.dart';
import '../features/transactions/ui/record_installment_screen.dart';
import '../features/transactions/ui/record_transaction_screen.dart';
import '../features/transactions/ui/record_transfer_screen.dart';
import '../features/transactions/ui/transaction_screen.dart';
import '../features/transactions/ui/transactions_screen.dart';
import 'entry_location.dart';
import 'navigation_shell.dart';
import 'route_guard.dart';
import 'routes.dart';
import 'shell.dart';

final routerProvider = Provider<GoRouter>((ref) {
  // go_router refreshes on a Listenable; this bridges Riverpod's session state
  // to one without rebuilding the router and losing the navigation stack.
  final refresh = ValueNotifier<int>(0);
  ref
    ..listen(sessionProvider, (_, _) => refresh.value++)
    ..listen(instanceConfigProvider, (_, _) => refresh.value++)
    ..onDispose(refresh.dispose);

  // docker/nginx.conf serves the pages an emailed token lands on with
  // `Referrer-Policy: no-referrer`, and a browser keeps a page's policy for the
  // life of its document, whatever the address says after it (#157). So on the
  // web each way out of them loads its destination as a new document, which
  // gets the default policy Google sign-in needs; replacing the token page's
  // own history entry, so that going back does not open it, token and all,
  // again. Elsewhere there is no document, and the router goes.
  final document = ref.read(documentNavigatorProvider);
  void leaveTokenPage(BuildContext context, String location) =>
      document != null ? document.replace(location) : context.go(location);

  return GoRouter(
    // Where the application was opened, read at start-up rather than asked of
    // the platform here: on the web the platform has forgotten it by now (see
    // entry_location.dart).
    initialLocation: ref.read(entryLocationProvider).take(),
    overridePlatformDefaultLocation: true,
    refreshListenable: refresh,
    // AF-06: evaluated on every navigation, not once at sign-in. go_router
    // calls this for each redirect, and the refresh listenable above re-runs it
    // whenever the session or the instance changes.
    redirect: (context, state) => resolveRedirect(
      instance: ref.read(instanceConfigProvider),
      session: ref.read(sessionProvider),
      location: state.matchedLocation,
      destination: state.uri.queryParameters[Routes.destinationParameter],
    ),
    errorBuilder: (context, state) => NotFoundScreen(location: state.uri.path),
    routes: [
      GoRoute(
        path: Routes.setup,
        // Complete on an instance or on this device: the guard then sends
        // the user to the sign-in that fits the mode.
        builder: (context, state) =>
            SetupScreen(onComplete: () => context.go(Routes.signIn)),
      ),
      GoRoute(
        path: Routes.signIn,
        builder: (context, state) => const SignInScreen(),
      ),
      GoRoute(
        // Offline there is no instance to sign in to: the local account is
        // the one way in (UC-07), with creation and recovery a step away
        // (#110). Creation is pushed, so going back returns here. Recovery is
        // gone to instead: it signs the user in before it shows its codes, and
        // the guard would then move a sign-in page left underneath it — and
        // the codes with it — to the overview.
        path: Routes.localSignIn,
        builder: (context, state) => LocalSignInGate(
          onCreateAccount: () => context.push<void>(Routes.createLocalAccount),
          onRecover: () => context.go(Routes.localRecovery),
          onUseServer: () => context.go(Routes.setup),
        ),
      ),
      GoRoute(
        path: Routes.createLocalAccount,
        // UC-06 step 7: sign-in follows creation.
        builder: (context, state) => CreateLocalAccountScreen(
          onUseServer: () => context.go(Routes.setup),
          onFinished: () {
            // There is an account now: the sign-in asks again (UC-07 AF-04).
            ref.invalidate(localAccountExistsProvider);
            context.go(Routes.localSignIn);
          },
        ),
      ),
      GoRoute(
        path: Routes.localRecovery,
        // Recovery has signed the user in by the time it finishes (UC-08).
        builder: (context, state) => LocalRecoveryScreen(
          onBack: () => context.go(Routes.localSignIn),
          onFinished: () => context.go(Routes.home),
        ),
      ),
      GoRoute(
        // An invitation's link lands here with its code in the query string
        // (UC-48). The code is handed to the screen, and once the screen has
        // it the address becomes plain `/sign-up` again (FR-SE-30). Neglected
        // rather than navigated: the browser's current history entry — the
        // one holding the code — is replaced, not followed by a new one, so
        // neither the address bar nor going back shows the code. Elsewhere
        // there is no address bar and the replacement changes nothing.
        path: Routes.signUp,
        builder: (context, state) {
          final code =
              state.uri.queryParameters[Routes.invitationCodeParameter];
          // Sign-up reached from Plans (UC-50 AF-01) goes on to sign-in, and
          // from there back to Plans.
          final destination =
              state.uri.queryParameters[Routes.destinationParameter];
          final withDestination = destination == null || destination.isEmpty
              ? null
              : {Routes.destinationParameter: destination};
          return SignUpScreen(
            onSignIn: () => context.go(
              Uri(
                path: Routes.signIn,
                queryParameters: withDestination,
              ).toString(),
            ),
            initialInvitationCode: code,
            onInvitationCodeTaken: code == null
                ? null
                : () => Router.neglect(
                    context,
                    () => context.go(
                      Uri(
                        path: Routes.signUp,
                        queryParameters: withDestination,
                      ).toString(),
                    ),
                  ),
          );
        },
      ),
      GoRoute(
        path: Routes.twoFactor,
        builder: (context, state) => const TwoFactorChallengeScreen(),
      ),
      GoRoute(
        path: Routes.passwordRecovery,
        builder: (context, state) => const PasswordRecoveryScreen(),
      ),
      GoRoute(
        // The reset link carries its token in the query string, which is where
        // an emailed link can put one. It is read here and handed to the
        // screen rather than typed by a user who never chose it.
        path: Routes.passwordReset,
        builder: (context, state) => PasswordResetScreen(
          token: state.uri.queryParameters[Routes.tokenParameter] ?? '',
          onDone: () => leaveTokenPage(context, Routes.signIn),
        ),
      ),
      GoRoute(
        path: Routes.verifyEmail,
        builder: (context, state) => VerifyEmailScreen(
          token: state.uri.queryParameters[Routes.tokenParameter] ?? '',
          onSignIn: () => leaveTokenPage(context, Routes.signIn),
          onSignUp: () => leaveTokenPage(context, Routes.signUp),
        ),
      ),
      // Every signed-in screen, inside the navigation for the signed-in role
      // (#111). The guard above still decides who may open each one.
      //
      // A server account whose copy holds data is not used until this
      // device's own data is saved, or the user goes back to local mode
      // (FR-BL-15): the question stands in for the screens until then.
      ShellRoute(
        builder: (context, state, child) => LocalDataGate(
          // What the subscription allows (UC-52): the gate in place of the
          // owner's screens, or a banner over them, under this device's own
          // data question and its pending-import notice.
          child: SubscriptionNotice(
            location: state.uri.path,
            // Sync's state while this device keeps a copy (FR-SY-11).
            child: SyncStatusLine(
              child: NavigationShell(location: state.uri.path, child: child),
            ),
          ),
        ),
        routes: [
          // The overview is the net position, projections and obligations (UC-38).
          GoRoute(
            path: Routes.home,
            builder: (context, state) => const ProjectionsScreen(),
          ),
          GoRoute(
            path: Routes.accounts,
            builder: (context, state) => const AccountsScreen(),
          ),
          GoRoute(
            path: Routes.creditCards,
            builder: (context, state) => const CreditCardsScreen(),
          ),
          GoRoute(
            path: Routes.cardStatements,
            builder: (context, state) => CardStatementsScreen(
              creditCardId: state.pathParameters['id'] ?? '',
            ),
          ),
          GoRoute(
            path: Routes.cardStatement,
            builder: (context, state) => StatementScreen(
              creditCardId: state.pathParameters['id'] ?? '',
              statementId: state.pathParameters['statementId'] ?? '',
            ),
          ),
          GoRoute(
            path: Routes.investments,
            builder: (context, state) => const InvestmentsScreen(),
          ),
          GoRoute(
            path: Routes.investment,
            builder: (context, state) => InvestmentScreen(
              investmentId: state.pathParameters['id'] ?? '',
            ),
          ),
          GoRoute(
            path: Routes.transactions,
            builder: (context, state) => const TransactionsScreen(),
          ),
          GoRoute(
            path: Routes.recordTransaction,
            builder: (context, state) => const RecordTransactionScreen(),
          ),
          GoRoute(
            path: Routes.transaction,
            builder: (context, state) => TransactionScreen(
              transactionId: state.pathParameters['id'] ?? '',
            ),
          ),
          GoRoute(
            path: Routes.recordTransfer,
            builder: (context, state) => const RecordTransferScreen(),
          ),
          GoRoute(
            path: Routes.recordInstallment,
            builder: (context, state) => const RecordInstallmentScreen(),
          ),
          GoRoute(
            path: Routes.recurring,
            builder: (context, state) => const RecurringScreen(),
          ),
          GoRoute(
            path: Routes.budgets,
            builder: (context, state) => const BudgetsScreen(),
          ),
          GoRoute(
            path: Routes.goals,
            builder: (context, state) => const GoalsScreen(),
          ),
          GoRoute(
            path: Routes.categories,
            builder: (context, state) => const CategoriesScreen(),
          ),
          GoRoute(
            path: Routes.insight,
            builder: (context, state) => const InsightScreen(),
          ),
          GoRoute(
            path: Routes.projections,
            builder: (context, state) => const ProjectionsScreen(),
          ),
          GoRoute(
            path: Routes.deleted,
            builder: (context, state) => const DeletedRecordsScreen(),
          ),
          GoRoute(
            path: Routes.audit,
            builder: (context, state) => const AuditTrailScreen(),
          ),
          GoRoute(
            path: Routes.dataSources,
            builder: (context, state) => const DataSourcesScreen(),
          ),
          GoRoute(
            path: Routes.connections,
            builder: (context, state) => const ConnectionsScreen(),
          ),
          GoRoute(
            path: Routes.imports,
            builder: (context, state) => const ImportJobsScreen(),
          ),
          GoRoute(
            path: Routes.importRecords,
            builder: (context, state) =>
                ImportedRecordsScreen(jobId: state.pathParameters['id'] ?? ''),
          ),
          GoRoute(
            path: Routes.importFile,
            builder: (context, state) => const ImportFileScreen(),
          ),
          GoRoute(
            path: Routes.labels,
            builder: (context, state) => const LabelsScreen(),
          ),
          GoRoute(
            path: Routes.settings,
            builder: (context, state) => const SettingsScreen(),
          ),
          GoRoute(
            path: Routes.twoFactorSettings,
            builder: (context, state) => const TwoFactorScreen(),
          ),
          GoRoute(
            path: Routes.privacy,
            builder: (context, state) => const PrivacyScreen(),
          ),
          GoRoute(
            path: Routes.admin,
            builder: (context, state) => const InstanceHealthScreen(),
          ),
          // Billing. NavigationShell draws nothing around a signed-out
          // request, so Plans needs no second registration outside it.
          GoRoute(
            path: Routes.plans,
            builder: (context, state) => SubscribeFlow(
              onSignIn: () => context.go(
                Uri(
                  path: Routes.signIn,
                  queryParameters: {Routes.destinationParameter: Routes.plans},
                ).toString(),
              ),
              onSignUp: () => context.go(
                Uri(
                  path: Routes.signUp,
                  queryParameters: {Routes.destinationParameter: Routes.plans},
                ).toString(),
              ),
            ),
          ),
          GoRoute(
            path: Routes.settingsBilling,
            builder: (context, state) => const BillingSettingsScreen(),
          ),
          // This device (UC-55), and its conflict list (UC-59). Owners only,
          // by the guard: settings is shared only by exact match.
          GoRoute(
            path: Routes.settingsDevice,
            builder: (context, state) => const DeviceScreen(),
          ),
          GoRoute(
            path: Routes.settingsDeviceConflicts,
            builder: (context, state) => const ConflictsScreen(),
          ),
          GoRoute(
            path: Routes.adminUsers,
            builder: (context, state) => const UsersScreen(),
          ),
        ],
      ),
      // Moneta's return pages (FR-BL-07), outside the shell: they need no
      // session, read nothing and send nothing. On the web a return tab is a
      // second copy of the app with the session restored; inside the shell
      // it would run this device's data question, open the core the tab that
      // subscribed is using, and show a move in place of what happened.
      GoRoute(
        path: Routes.billingSubscribed,
        builder: (context, state) =>
            const BillingReturnPage(BillingReturnKind.subscribed),
      ),
      GoRoute(
        path: Routes.billingCheckoutClosed,
        builder: (context, state) =>
            const BillingReturnPage(BillingReturnKind.checkoutClosed),
      ),
      GoRoute(
        path: Routes.billingDone,
        builder: (context, state) =>
            const BillingReturnPage(BillingReturnKind.done),
      ),
    ],
  );
});
