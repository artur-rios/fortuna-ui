// The screens the screenshot harness draws, and the data they are drawn with.
//
// Every screen is the real `FortunaApp`, routed to an address, signed in as
// the screen needs. What the API would answer comes from fakes of the
// repositories (and of the plans' offer), all built from one fixed set of
// data: the same accounts, cards and categories on every screen, at a fixed
// time (`fixedNow`), so a capture changes only when the app does. Any request
// that still reaches the network layer, and any repository call the fakes do
// not answer, is listed by `unansweredCalls` and fails the capture.
import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/app.dart';
import 'package:fortuna_ui/app/navigation_shell.dart';
import 'package:fortuna_ui/app/router.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/format/money.dart';
import 'package:fortuna_ui/core/navigation/document_navigator.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/administration/data/health_repository.dart';
import 'package:fortuna_ui/features/audit/data/audit_repository.dart';
import 'package:fortuna_ui/features/auth/data/credentials_repository.dart';
import 'package:fortuna_ui/features/auth/data/registration_repository.dart';
import 'package:fortuna_ui/features/auth/data/two_factor_repository.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/billing_users.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/plans_controller.dart';
import 'package:fortuna_ui/features/categories/data/category_repository.dart';
import 'package:fortuna_ui/features/data_safety/state/backup_reminder_state.dart';
import 'package:fortuna_ui/features/holdings/data/account_repository.dart';
import 'package:fortuna_ui/features/holdings/data/credit_card_repository.dart';
import 'package:fortuna_ui/features/holdings/data/investment_repository.dart';
import 'package:fortuna_ui/features/holdings/data/statement_repository.dart';
import 'package:fortuna_ui/features/ingestion/data/connection_repository.dart';
import 'package:fortuna_ui/features/ingestion/data/data_source_repository.dart';
import 'package:fortuna_ui/features/ingestion/data/import_job_repository.dart';
import 'package:fortuna_ui/features/insight/data/aggregation_repository.dart';
import 'package:fortuna_ui/features/insight/data/projection_repository.dart';
import 'package:fortuna_ui/features/labels/data/label_repository.dart';
import 'package:fortuna_ui/features/lifecycle/data/deleted_record_repository.dart';
import 'package:fortuna_ui/features/planning/data/budget_repository.dart';
import 'package:fortuna_ui/features/planning/data/goal_repository.dart';
import 'package:fortuna_ui/features/preferences/data/currency_repository.dart';
import 'package:fortuna_ui/features/privacy/data/consent_repository.dart';
import 'package:fortuna_ui/features/recurring/data/recurring_repository.dart';
import 'package:fortuna_ui/features/transactions/data/transaction_repository.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/api_stub.dart';

/// The time every capture is drawn at: the app's clock is pinned to it.
final DateTime fixedNow = DateTime(2026, 12, 15, 10, 30);

/// One screen of the set: where it is, who is signed in, and what the person
/// does once it is drawn.
class Screen {
  const Screen(
    this.name, {
    required this.at,
    this.session = owner,
    this.configured = true,
    this.core = CoreLibraryAvailability.absent,
    this.overrides = const <Override>[],
    this.repositories = _repositories,
    this.settles = true,
    this.act,
    required this.expects,
  });

  /// The capture's name, as the file names it.
  final String name;

  /// The address the router is sent to.
  final String at;

  /// Who is signed in: [owner], [administrator], a pending second factor, or
  /// [SignedOut].
  final SessionState session;

  /// Whether the build names an instance. Without one, every address leads to
  /// setup.
  final bool configured;

  /// Whether this device has the core that keeps data on it. Absent on every
  /// screen but setup, whatever this machine has built: the captures are the
  /// same everywhere, and nothing signed in opens it.
  final CoreLibraryAvailability core;

  /// What this screen alone answers differently.
  final List<Override> overrides;

  /// The repositories it is drawn with: the fixtures', or the fixtures' with
  /// one answering differently. A provider is overridden once per container,
  /// so a repository the fixtures hold is changed here, not in [overrides].
  final List<Override> Function() repositories;

  /// Whether the screen comes to rest. One showing work in progress (an
  /// import still running) animates for as long as it is shown, and is drawn
  /// after a fixed second instead.
  final bool settles;

  /// What the person does before the shot, once the screen is drawn.
  final Future<void> Function(WidgetTester tester)? act;

  /// Texts the screen shows only when it is drawn with its data (a row's
  /// name, a figure), never its title: each is looked for once the screen
  /// and its [act] are done, and a capture without one fails. An empty list,
  /// a stuck loading state or an error in place of the data is not drawn as
  /// if it were the screen.
  final List<String> expects;
}

const SessionState owner = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'owner',
);

const SessionState administrator = SignedIn(
  role: Role.instanceAdministrator,
  mode: AppMode.connected,
  subjectReference: 'admin',
);

final SessionState _challenged = ChallengePending(
  challengeToken: 'challenge-token',
  methods: const <String>['app', 'email'],
  expiresAt: fixedNow.add(const Duration(minutes: 4, seconds: 30)),
);

/// The main screens, at three widths.
final List<Screen> mainScreens = <Screen>[
  // "Create an account" is offered only once the instance is known to be a
  // server, which is what the fixtures answer.
  const Screen(
    'sign-in',
    at: '/sign-in',
    session: SignedOut(),
    expects: <String>['New to Fortuna? Create an account'],
  ),
  // On a desktop, which offers this device as well as an instance.
  const Screen(
    'setup',
    at: '/setup',
    session: SignedOut(),
    configured: false,
    core: CoreLibraryAvailability.available,
    expects: <String>['Use this device only'],
  ),
  const Screen(
    'overview',
    at: '/',
    expects: <String>[r'R$51,203.84', r'$4,227.40'],
  ),
  const Screen(
    'insight',
    at: '/insight',
    expects: <String>[r'R$4,986.65', 'Not converted'],
  ),
  const Screen(
    'transactions',
    at: '/transactions',
    expects: <String>[r'R$412.87', '37 records'],
  ),
  // The form, not the notice that there is nothing to record against.
  const Screen(
    'transaction-new',
    at: '/transactions/new',
    expects: <String>['Account or card', 'Dec 15, 2026'],
  ),
  const Screen(
    'budgets',
    at: '/budgets',
    expects: <String>[r'R$612.87', 'Over the budget'],
  ),
  const Screen(
    'goals',
    at: '/goals',
    expects: <String>['Emergency fund: six months of expenses'],
  ),
  const Screen(
    'accounts',
    at: '/accounts',
    expects: <String>[r'R$8,420.37', r'-R$1,180.90'],
  ),
  const Screen(
    'credit-cards',
    at: '/credit-cards',
    expects: <String>[_longCard, r'R$250.40'],
  ),
  const Screen(
    'statement',
    at: '/credit-cards/c1/statements/s1',
    expects: <String>[r'R$4,288.36', 'Nov 4, 2026'],
  ),
  const Screen(
    'investments',
    at: '/investments',
    expects: <String>['Tesouro IPCA+ 2035'],
  ),
  const Screen(
    'settings',
    at: '/settings',
    expects: <String>['BRL — Brazilian real'],
  ),
  const Screen(
    'billing',
    at: '/settings/billing',
    expects: <String>['Sync + Open Finance', '2 of 5'],
  ),
  const Screen(
    'plans',
    at: '/plans',
    expects: <String>['Your plan', r'Monthly: $7.99'],
  ),
  // "Investments" is in the compact bar's sheet only once it is open, and in
  // the sidebar always.
  const Screen(
    'more-sheet',
    at: '/',
    act: _openMore,
    expects: <String>['Investments'],
  ),
];

/// The other screens, at the narrowest and the widest.
final List<Screen> extraScreens = <Screen>[
  const Screen(
    'sign-up',
    at: '/sign-up',
    session: SignedOut(),
    expects: <String>['Invitation code (optional)'],
  ),
  // Its first step, opened from the sign-in: a framed screen with a bar and
  // a back button of its own.
  const Screen(
    'password-recovery',
    at: '/sign-in',
    session: SignedOut(),
    act: _openPasswordRecovery,
    expects: <String>[
      'Recover your password',
      'Enter the address for your account and we will send a reset link.',
    ],
  ),
  Screen(
    'two-factor',
    at: '/sign-in/two-factor',
    session: _challenged,
    expects: const <String>['authenticator app or the code we emailed'],
  ),
  // The owner's own second factor, as one who has never turned it on sees it.
  const Screen(
    'security',
    at: '/settings/security',
    expects: <String>[
      'Two-factor authentication is off.',
      'Set up two-factor authentication',
    ],
  ),
  const Screen(
    'recurring',
    at: '/recurring',
    expects: <String>['Streaming bundle — video, music and cloud storage plan'],
  ),
  const Screen(
    'categories',
    at: '/categories',
    expects: <String>['Condominium fees and building maintenance'],
  ),
  const Screen(
    'labels',
    at: '/labels',
    expects: <String>['vacation-2027-lisbon-and-porto-trip-planning'],
  ),
  // An import still running, on its own and under its connection.
  const Screen(
    'imports',
    at: '/imports',
    settles: false,
    expects: <String>['112 rows read so far', 'Retry this import'],
  ),
  const Screen(
    'connections',
    at: '/connections',
    settles: false,
    expects: <String>['Nubank — personal checking and credit card'],
  ),
  const Screen(
    'data-sources',
    at: '/sources',
    expects: <String>['Card statement (PDF)'],
  ),
  const Screen(
    'deleted',
    at: '/deleted',
    expects: <String>[
      'Duplicate import of the November condominium fee payment',
    ],
  ),
  const Screen(
    'audit',
    at: '/audit',
    expects: <String>['still used by 14 transactions'],
  ),
  const Screen(
    'privacy',
    at: '/privacy',
    expects: <String>['Open banking connections'],
  ),
  // Without the core: the screen's own answer for a device that has none.
  const Screen(
    'device',
    at: '/settings/device',
    expects: <String>['Fortuna has no local database here'],
  ),
  const Screen(
    'admin-health',
    at: '/admin',
    session: administrator,
    expects: <String>['import-queue'],
  ),
  const Screen(
    'admin-users',
    at: '/admin/users',
    session: administrator,
    expects: <String>['Bruno Carvalho de Oliveira Filho'],
  ),
  Screen(
    'category-dialog',
    at: '/categories',
    act: (tester) => _tap(tester, find.byTooltip('Edit Groceries')),
    expects: const <String>['Edit Groceries'],
  ),
  // The categories' own confirmation, of a category with others beneath it.
  Screen(
    'delete-confirm',
    at: '/categories',
    act: (tester) => _tap(tester, find.byTooltip('Delete Housing')),
    expects: const <String>['It has 3 categories beneath it.'],
  ),
  Screen(
    'date-picker',
    at: '/transactions/new',
    act: (tester) =>
        _tap(tester, find.byKey(const Key('recordTransaction.date'))),
    expects: const <String>['Select date', 'December 2026'],
  ),
  const Screen(
    'not-found',
    at: '/reports/2026/annual-summary',
    expects: <String>['No screen at /reports/2026/annual-summary'],
  ),
  Screen(
    'overlay-backup',
    at: '/',
    // The reminder shows only in local mode on the web; here it is made due
    // over the connected overview, which is what it is drawn over.
    overrides: <Override>[
      backupReminderProvider.overrideWith(_DueReminder.new),
    ],
    expects: const <String>['Last archive saved: Dec 1, 2026.', r'R$51,203.84'],
  ),
  // The sign-in after a refused attempt: its notice.
  Screen(
    'sign-in-refused',
    at: '/sign-in',
    session: const SignedOut(),
    overrides: <Override>[
      credentialsRepositoryProvider.overrideWithValue(_RefusingCredentials()),
    ],
    act: _signInRefused,
    expects: const <String>[_refusal],
  ),
  // A list that could not be read: Bifrost's error state and its retry.
  Screen(
    'audit-failed',
    at: '/audit',
    repositories: _auditUnreadable,
    expects: const <String>[_unreachable, 'Retry'],
  ),
  // A list with nothing in it yet: Bifrost's empty state and its first step.
  Screen(
    'accounts-empty',
    at: '/accounts',
    repositories: _noAccounts,
    expects: const <String>['No accounts yet', 'Add an account'],
  ),
];

/// The texts of [screen]'s `expects` that are nowhere in the tree now. Call
/// it before the shot.
List<String> missingExpectations(Screen screen) => <String>[
  for (final text in screen.expects)
    if (find.textContaining(text, findRichText: true).evaluate().isEmpty) text,
];

/// Of [missing], the texts that are not further down the screen either:
/// each vertical scrollable is scrolled until the text is built and in view,
/// or to its end. A lazy list builds only what is near the window (the
/// currency list under Settings at 360 is never built until it is scrolled
/// to), so this is what tells such a list from an empty one. Call it after
/// the shot: it moves the screen.
Future<List<String>> stillMissing(
  WidgetTester tester,
  List<String> missing,
) async {
  final absent = <String>[];
  for (final text in missing) {
    final target = find.textContaining(text, findRichText: true);
    final scrollables = find
        .byType(Scrollable)
        .evaluate()
        .where(
          (element) =>
              axisDirectionToAxis(
                (element.widget as Scrollable).axisDirection,
              ) ==
              Axis.vertical,
        )
        .toList();
    for (final scrollable in scrollables) {
      if (target.evaluate().isNotEmpty) break;
      try {
        await tester.scrollUntilVisible(
          target,
          200,
          scrollable: find.byElementPredicate(
            (element) => identical(element, scrollable),
          ),
          maxScrolls: 40,
        );
      } on Object {
        // Not in this one, or it cannot scroll: the next one is tried.
      }
    }
    if (target.evaluate().isEmpty) absent.add(text);
  }
  return absent;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// From the sign-in, its link to the first step of password recovery.
Future<void> _openPasswordRecovery(WidgetTester tester) =>
    _tap(tester, find.byKey(const Key('signIn.recover')));

/// Signs in with a password the fixtures refuse.
Future<void> _signInRefused(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('signIn.email')),
    'ana.souza@example.com',
  );
  await tester.enterText(
    find.byKey(const Key('signIn.password')),
    'not-the-password',
  );
  await _tap(tester, find.byKey(const Key('signIn.submit')));
}

/// Below the app's wide layout, **More** opens the rest of the destinations;
/// from it, the sidebar holds them all, and is scrolled to its last one.
Future<void> _openMore(WidgetTester tester) async {
  final view = tester.view;
  final width = view.physicalSize.width / view.devicePixelRatio;
  if (width < wideLayoutWidth) {
    await _tap(tester, find.text('More'));
    return;
  }

  // Whatever draws the sidebar: the nearest scrollable around the first
  // destination's label. The last one's is not built until the list is
  // scrolled near it, so it cannot be the way to the list.
  final last = find.text(ownerDestinations.last.label);
  final listElement = find
      .ancestor(
        of: find.text(ownerDestinations.first.label),
        matching: find.byType(Scrollable),
      )
      .evaluate()
      .first;
  final list = find.byElementPredicate(
    (element) => identical(element, listElement),
  );
  await tester.scrollUntilVisible(last, 100, scrollable: list);
  await tester.pumpAndSettle();

  final shown = tester.getRect(last);
  final viewport = tester.getRect(list);
  if (!viewport.contains(shown.topLeft) ||
      !viewport.contains(shown.bottomRight - const Offset(1, 1))) {
    throw StateError(
      'The sidebar was scrolled, but its last destination '
      '"${ownerDestinations.last.label}" is not in view ($shown, the list '
      'is $viewport).',
    );
  }
}

/// What the fakes were asked and could not answer, and what reached the
/// network layer: each is a capture drawn with data missing.
final List<String> unansweredCalls = <String>[];

/// The providers [screen] is drawn with: the fixtures, the pinned clock, and
/// a network layer that answers nothing. The caller disposes it once the tree
/// is gone.
ProviderContainer screenContainer(Screen screen) {
  final api = ApiStub((request) {
    unansweredCalls.add('${request.method} ${request.path}');
    return refusal(404, <String>['Not in the screenshot fixtures.']);
  });

  return ProviderContainer(
    overrides: <Override>[
      appConfigProvider.overrideWithValue(
        AppConfig(
          apiBaseUrl: screen.configured ? stubBaseUrl : '',
          googleClientId: '',
          transport: Transport.http,
          databasePath: '',
        ),
      ),
      coreLibraryProbeProvider.overrideWithValue(
        FixedCoreLibraryProbe(screen.core),
      ),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      deviceKeyStoreProvider.overrideWithValue(InMemoryDeviceKeyStore()),
      documentNavigatorProvider.overrideWithValue(null),
      clockProvider.overrideWithValue(() => fixedNow),
      dioProvider.overrideWithValue(api.dio),
      serverDioProvider.overrideWithValue(api.dio),
      ...screen.repositories(),
      ...screen.overrides,
    ],
  );
}

/// Pumps the app over [container], signed in as [screen] needs, at its
/// address, in a window of [size].
Future<void> pumpScreen(
  WidgetTester tester,
  Screen screen,
  ProviderContainer container,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  switch (screen.session) {
    case final SignedIn session:
      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: session);
    case final ChallengePending pending:
      container.read(sessionProvider.notifier).challenge(pending);
    case _:
  }

  container.read(routerProvider).go(screen.at);

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const FortunaApp()),
  );
  if (screen.settles) {
    await tester.pumpAndSettle();
  } else {
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

// --- The repositories -------------------------------------------------------

List<Override> _repositories({
  AccountRepository? accounts,
  AuditRepository? audit,
}) => <Override>[
  accountRepositoryProvider.overrideWithValue(accounts ?? _Accounts()),
  creditCardRepositoryProvider.overrideWithValue(_CreditCards()),
  statementRepositoryProvider.overrideWithValue(_Statements()),
  investmentRepositoryProvider.overrideWithValue(_Investments()),
  transactionRepositoryProvider.overrideWithValue(_Transactions()),
  categoryRepositoryProvider.overrideWithValue(_Categories()),
  labelRepositoryProvider.overrideWith((ref, kind) => _Labels(kind)),
  budgetRepositoryProvider.overrideWithValue(_Budgets()),
  goalRepositoryProvider.overrideWithValue(_Goals()),
  recurringRepositoryProvider.overrideWithValue(_Recurring()),
  projectionRepositoryProvider.overrideWithValue(_Projections()),
  aggregationRepositoryProvider.overrideWithValue(_Aggregations()),
  importJobRepositoryProvider.overrideWithValue(_ImportJobs()),
  connectionRepositoryProvider.overrideWithValue(_Connections()),
  dataSourceRepositoryProvider.overrideWithValue(_DataSources()),
  deletedRecordRepositoryProvider.overrideWithValue(_DeletedRecords()),
  auditRepositoryProvider.overrideWithValue(audit ?? _Audit()),
  consentRepositoryProvider.overrideWithValue(_Consents()),
  currencyRepositoryProvider.overrideWithValue(_Currencies()),
  healthRepositoryProvider.overrideWithValue(_Health()),
  registrationRepositoryProvider.overrideWithValue(_Registration()),
  twoFactorRepositoryProvider.overrideWithValue(_TwoFactor()),
  billingRepositoryProvider.overrideWithValue(_Billing()),
  plansRepositoryProvider.overrideWithValue(_Billing()),
  offerProvider.overrideWith((ref) async => _offer),
];

/// The fixtures, with an audit trail that cannot be read.
List<Override> _auditUnreadable() => _repositories(audit: _UnreadableAudit());

/// The fixtures, with no accounts yet.
List<Override> _noAccounts() => _repositories(accounts: _NoAccounts());

/// Answers whatever a fake does not by listing it in [unansweredCalls] and
/// failing it, so a screen that asks for more than the fixtures hold is
/// noticed rather than drawn half empty.
mixin _Unanswered {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    unansweredCalls.add('$runtimeType.$name');
    throw UnsupportedError('$runtimeType does not answer $name.');
  }
}

Money _brl(String amount, {bool projected = false}) =>
    Money.parse(amount, 'BRL', isProjected: projected);

Money _usd(String amount) => Money.parse(amount, 'USD');

DateTime _day(int month, int day, {int year = 2026}) =>
    DateTime(year, month, day);

const String _longAccount =
    'Emergency reserve — Banco do Brasil high-yield savings';
const String _longCard = 'Nubank Ultravioleta Mastercard Black (family card)';

final List<FinancialAccount> _accounts = <FinancialAccount>[
  FinancialAccount(
    id: 'a1',
    name: 'Nubank checking',
    type: AccountType.checking,
    currencyCode: 'BRL',
    openingBalance: _brl('2500.00'),
    institution: 'Nubank',
  ),
  FinancialAccount(
    id: 'a2',
    name: _longAccount,
    type: AccountType.savings,
    currencyCode: 'BRL',
    openingBalance: _brl('20000.00'),
    institution: 'Banco do Brasil',
  ),
  FinancialAccount(
    id: 'a3',
    name: 'Wallet',
    type: AccountType.cash,
    currencyCode: 'BRL',
    openingBalance: _brl('0.00'),
  ),
  FinancialAccount(
    id: 'a4',
    name: 'Wise USD',
    type: AccountType.checking,
    currencyCode: 'USD',
    openingBalance: _usd('500.00'),
    institution: 'Wise',
  ),
  FinancialAccount(
    id: 'a5',
    name: 'Itaú overdraft',
    type: AccountType.other,
    currencyCode: 'BRL',
    openingBalance: _brl('0.00'),
    institution: 'Itaú',
  ),
];

final Map<String, Money> _balances = <String, Money>{
  'a1': _brl('8420.37'),
  'a2': _brl('25310.00'),
  'a3': _brl('312.50'),
  'a4': _usd('1240.00'),
  'a5': _brl('-1180.90'),
};

class _Accounts with _Unanswered implements AccountRepository {
  @override
  Future<Result<List<FinancialAccount>>> list() async => Success(_accounts);

  @override
  Future<Result<FinancialAccount>> read(String id) async =>
      Success(_accounts.firstWhere((account) => account.id == id));

  @override
  Future<Result<AccountBalance>> balance(String id) async =>
      Success(AccountBalance(balance: _balances[id]!, asOf: _day(12, 15)));
}

/// What the API says to a password it refuses, in the sign-in-refused
/// capture.
const String _refusal = 'The email or password is not correct.';

/// What a list that could not be read says, in the audit-failed capture.
const String _unreachable =
    'The instance could not be reached. Check the connection and try again.';

class _RefusingCredentials with _Unanswered implements CredentialsRepository {
  @override
  Future<Result<SignInOutcome>> signIn({
    required String email,
    required String password,
  }) async =>
      const Failure(message: _refusal, kind: FailureKind.unauthenticated);
}

class _UnreadableAudit with _Unanswered implements AuditRepository {
  @override
  Future<Result<PagedList<AuditEntry>>> read(AuditFilter filter) async =>
      const Failure(message: _unreachable, kind: FailureKind.unreachable);
}

class _NoAccounts with _Unanswered implements AccountRepository {
  @override
  Future<Result<List<FinancialAccount>>> list() async =>
      const Success(<FinancialAccount>[]);
}

final List<CreditCard> _cards = <CreditCard>[
  CreditCard(
    id: 'c1',
    name: _longCard,
    currencyCode: 'BRL',
    creditLimit: _brl('15000.00'),
    usedAmount: _brl('4321.09'),
    availableAmount: _brl('10678.91'),
    overageAmount: _brl('0.00'),
    closingDay: 3,
    dueDay: 10,
    issuer: 'Nubank',
    lastFourDigits: '4821',
  ),
  CreditCard(
    id: 'c2',
    name: 'Itaú Click Visa',
    currencyCode: 'BRL',
    creditLimit: _brl('3000.00'),
    usedAmount: _brl('3250.40'),
    availableAmount: _brl('0.00'),
    overageAmount: _brl('250.40'),
    closingDay: 20,
    dueDay: 28,
    issuer: 'Itaú',
    lastFourDigits: '0937',
  ),
  CreditCard(
    id: 'c3',
    name: 'Amex travel',
    currencyCode: 'USD',
    creditLimit: _usd('5000.00'),
    usedAmount: _usd('0.00'),
    availableAmount: _usd('5000.00'),
    overageAmount: _usd('0.00'),
    closingDay: 25,
    dueDay: 5,
  ),
];

class _CreditCards with _Unanswered implements CreditCardRepository {
  @override
  Future<Result<List<CreditCard>>> list() async => Success(_cards);

  @override
  Future<Result<CreditCard>> read(String id) async =>
      Success(_cards.firstWhere((card) => card.id == id));
}

final CardStatement _statement = CardStatement(
  id: 's1',
  creditCardId: 'c1',
  currencyCode: 'BRL',
  status: StatementStatus.closed,
  periodStart: _day(11, 4),
  periodEnd: _day(12, 3),
  closingDate: _day(12, 3),
  dueDate: _day(12, 10),
  previousBalance: _brl('3874.12'),
  purchaseTotal: _brl('4321.09'),
  paymentsReceived: _brl('-3874.12'),
  foreignTaxTotal: _brl('12.27'),
  otherEntries: _brl('-45.00'),
  amountDue: _brl('4288.36'),
  charges: <StatementCharge>[
    StatementCharge(
      id: 'ch1',
      occurredOn: _day(11, 5),
      amount: _brl('289.90'),
      isLateArriving: false,
      direction: 'expense',
    ),
    StatementCharge(
      id: 'ch2',
      occurredOn: _day(11, 12),
      amount: _brl('350.55'),
      isLateArriving: false,
      direction: 'expense',
      originalAmount: _usd('64.53'),
      appliedRate: '5.4324',
      rateDate: _day(11, 12),
    ),
    StatementCharge(
      id: 'ch3',
      occurredOn: _day(11, 18),
      amount: _brl('1899.00'),
      isLateArriving: false,
      direction: 'expense',
    ),
    StatementCharge(
      id: 'ch4',
      occurredOn: _day(11, 21),
      amount: _brl('-45.00'),
      isLateArriving: false,
      direction: 'earning',
    ),
    StatementCharge(
      id: 'ch5',
      occurredOn: _day(11, 29),
      amount: _brl('1781.64'),
      isLateArriving: true,
      direction: 'expense',
    ),
  ],
);

class _Statements with _Unanswered implements StatementRepository {
  @override
  Future<Result<List<CardStatement>>> listForCard(String creditCardId) async =>
      Success(<CardStatement>[_statement]);

  @override
  Future<Result<CardStatement>> read(String statementId) async =>
      Success(_statement);
}

final List<Investment> _investments = <Investment>[
  Investment(
    id: 'i1',
    instrument: 'Tesouro IPCA+ 2035',
    currencyCode: 'BRL',
    type: InvestmentType.fixedIncome,
    position: _brl('18450.00'),
    isIndependentlyValued: true,
    institution: 'Tesouro Direto',
    latestValuation: RecordedValuation(
      value: _brl('19032.77'),
      asOf: _day(12, 12),
    ),
  ),
  Investment(
    id: 'i2',
    instrument: 'Vanguard Total World Stock ETF (VT) — long-term holding',
    currencyCode: 'USD',
    type: InvestmentType.equity,
    position: _usd('3200.00'),
    isIndependentlyValued: true,
    institution: 'Avenue',
    latestValuation: RecordedValuation(
      value: _usd('2987.40'),
      asOf: _day(12, 13),
    ),
  ),
  Investment(
    id: 'i3',
    instrument: 'CDB Liquidez Diária',
    currencyCode: 'BRL',
    type: InvestmentType.fund,
    position: _brl('5000.00'),
    isIndependentlyValued: false,
    institution: 'Nubank',
  ),
];

class _Investments with _Unanswered implements InvestmentRepository {
  @override
  Future<Result<List<Investment>>> list() async => Success(_investments);

  @override
  Future<Result<Investment>> read(String id) async =>
      Success(_investments.firstWhere((investment) => investment.id == id));

  @override
  Future<Result<List<RecordedValuation>>> valuations(
    String investmentId,
  ) async => const Success(<RecordedValuation>[]);
}

final CategoryTree _tree = CategoryTree(
  roots: <Category>[
    const Category(
      id: 'housing',
      name: 'Housing',
      children: <Category>[
        Category(id: 'rent', name: 'Rent', parentId: 'housing', children: []),
        Category(
          id: 'utilities',
          name: 'Utilities',
          parentId: 'housing',
          children: [],
        ),
        Category(
          id: 'condo',
          name: 'Condominium fees and building maintenance',
          parentId: 'housing',
          children: [],
        ),
      ],
    ),
    const Category(
      id: 'food',
      name: 'Food',
      children: <Category>[
        Category(
          id: 'groceries',
          name: 'Groceries',
          parentId: 'food',
          children: [],
        ),
        Category(
          id: 'restaurants',
          name: 'Restaurants',
          parentId: 'food',
          children: [],
        ),
      ],
    ),
    const Category(id: 'transport', name: 'Transport', children: []),
    const Category(id: 'health', name: 'Health', children: []),
    const Category(id: 'leisure', name: 'Leisure and travel', children: []),
    const Category(id: 'salary', name: 'Salary', children: []),
  ],
);

String _categoryName(String id) => _tree.find(id)!.name;

class _Categories with _Unanswered implements CategoryRepository {
  @override
  Future<Result<CategoryTree>> readTree() async => Success(_tree);
}

class _Labels with _Unanswered implements LabelRepository {
  _Labels(this.kind);

  @override
  final LabelKind kind;

  @override
  Future<Result<List<Label>>> list() async => Success(switch (kind) {
    LabelKind.tag => const <Label>[
      Label(id: 'tag1', name: 'reimbursable'),
      Label(id: 'tag2', name: 'family'),
      Label(id: 'tag3', name: 'vacation-2027-lisbon-and-porto-trip-planning'),
      Label(id: 'tag4', name: 'tax-deductible'),
    ],
    LabelKind.counterparty => const <Label>[
      Label(id: 'cp1', name: 'Pão de Açúcar'),
      Label(id: 'cp2', name: 'Acme Software Ltda.'),
      Label(id: 'cp3', name: 'Companhia de Saneamento Básico do Estado'),
      Label(id: 'cp4', name: 'Uber'),
    ],
  });
}

Transaction _transaction(
  String id, {
  required DateTime on,
  required Money amount,
  required String category,
  Direction direction = Direction.expense,
  String? account,
  String? card,
  String? description,
  String? counterparty,
  bool reconciled = false,
  bool transfer = false,
  TransactionSource source = TransactionSource.manual,
  List<String> tags = const <String>[],
}) => Transaction(
  id: id,
  occurredOn: on,
  amount: amount,
  direction: direction,
  categoryId: category,
  categoryName: _categoryName(category),
  financialAccountId: account,
  financialAccountName: account == null
      ? null
      : _accounts.firstWhere((a) => a.id == account).name,
  creditCardId: card,
  creditCardName: card == null
      ? null
      : _cards.firstWhere((c) => c.id == card).name,
  description: description,
  counterpartyName: counterparty,
  isReconciled: reconciled,
  isTransfer: transfer,
  source: source,
  tags: tags,
);

final List<Transaction> _transactions = <Transaction>[
  _transaction(
    't1',
    on: _day(12, 14),
    amount: _brl('412.87'),
    category: 'groceries',
    account: 'a1',
    description: 'Weekly groceries',
    counterparty: 'Pão de Açúcar',
    reconciled: true,
  ),
  _transaction(
    't2',
    on: _day(12, 13),
    amount: _brl('32.40'),
    category: 'transport',
    card: 'c1',
    description: 'Ride home',
    counterparty: 'Uber',
    source: TransactionSource.statementFile,
  ),
  _transaction(
    't3',
    on: _day(12, 12),
    amount: _usd('64.53'),
    category: 'leisure',
    account: 'a4',
    description: 'Museum tickets and audio guide, Lisbon trip deposit',
    tags: const <String>['vacation-2027-lisbon-and-porto-trip-planning'],
  ),
  _transaction(
    't4',
    on: _day(12, 10),
    amount: _brl('4288.36'),
    category: 'housing',
    account: 'a1',
    description: 'Card statement',
    transfer: true,
  ),
  _transaction(
    't5',
    on: _day(12, 5),
    amount: _brl('12850.00'),
    category: 'salary',
    direction: Direction.earning,
    account: 'a1',
    description: 'December salary',
    counterparty: 'Acme Software Ltda.',
    reconciled: true,
    source: TransactionSource.connection,
  ),
  _transaction(
    't6',
    on: _day(12, 5),
    amount: _brl('2900.00'),
    category: 'rent',
    account: 'a1',
    description: 'Rent',
    reconciled: true,
  ),
  _transaction(
    't7',
    on: _day(12, 4),
    amount: _brl('187.65'),
    category: 'utilities',
    account: 'a5',
    description: 'Water and sewage',
    counterparty: 'Companhia de Saneamento Básico do Estado',
    source: TransactionSource.spreadsheet,
  ),
  _transaction(
    't8',
    on: _day(12, 3),
    amount: _brl('148.00'),
    category: 'restaurants',
    card: 'c2',
    description: 'Dinner',
    tags: const <String>['family'],
  ),
  _transaction(
    't9',
    on: _day(12, 2),
    amount: _brl('45.00'),
    category: 'health',
    direction: Direction.earning,
    card: 'c1',
    description: 'Pharmacy refund',
    tags: const <String>['reimbursable'],
  ),
  _transaction(
    't10',
    on: _day(12, 1),
    amount: _brl('1899.00'),
    category: 'condo',
    account: 'a1',
    description: 'Condominium fee',
  ),
];

class _Transactions with _Unanswered implements TransactionRepository {
  @override
  Future<Result<TransactionPage>> search({
    DateTime? from,
    DateTime? to,
    String? financialAccountId,
    String? creditCardId,
    String? categoryId,
    String? tagId,
    String? counterpartyId,
    Direction? direction,
    String? minimumAmount,
    String? maximumAmount,
    String? text,
    String? sortBy,
    bool descending = true,
    int pageNumber = 1,
    int pageSize = 25,
  }) async => Success(
    TransactionPage(
      items: _transactions,
      pageNumber: 1,
      pageSize: pageSize,
      totalItems: 37,
      totalPages: 2,
    ),
  );

  @override
  Future<Result<Transaction>> read(String id) async =>
      Success(_transactions.firstWhere((transaction) => transaction.id == id));
}

Budget _budget(
  String id,
  List<String> categories, {
  required String amount,
  required String spent,
  BudgetPeriod period = BudgetPeriod.monthly,
  bool includeDescendants = false,
}) {
  final limit = Decimal.parse(amount);
  final used = Decimal.parse(spent);
  final exceeded = used > limit;
  return Budget(
    id: id,
    amount: _brl(amount),
    period: period,
    periodStart: _day(12, 1),
    categoryNames: <String>[for (final c in categories) _categoryName(c)],
    includeDescendants: includeDescendants,
    consumption: BudgetConsumption(
      periodStart: _day(12, 1),
      periodEnd: _day(12, 31),
      spent: _brl(spent),
      remaining: exceeded ? _brl('0.00') : _brl((limit - used).toString()),
      overage: exceeded ? _brl((used - limit).toString()) : null,
      isExceeded: exceeded,
    ),
  );
}

final List<Budget> _budgets = <Budget>[
  // Under.
  _budget('b1', <String>['groceries'], amount: '1500.00', spent: '612.87'),
  // Near.
  _budget(
    'b2',
    <String>['restaurants', 'leisure'],
    amount: '800.00',
    spent: '742.30',
  ),
  // Over.
  _budget('b3', <String>['transport'], amount: '300.00', spent: '388.15'),
  _budget(
    'b4',
    <String>['housing'],
    amount: '5400.00',
    spent: '4986.65',
    includeDescendants: true,
  ),
  // No figures yet.
  Budget(
    id: 'b5',
    amount: _brl('2400.00'),
    period: BudgetPeriod.yearly,
    periodStart: _day(1, 1),
    categoryNames: const <String>['Health'],
    includeDescendants: false,
  ),
];

class _Budgets with _Unanswered implements BudgetRepository {
  @override
  Future<Result<List<Budget>>> list() async => Success(_budgets);
}

final List<Goal> _goals = <Goal>[
  Goal(
    id: 'g1',
    name: 'Emergency fund: six months of expenses',
    targetAmount: _brl('36000.00'),
    targetDate: _day(6, 30, year: 2027),
    accountNames: const <String>[_longAccount],
    investmentNames: const <String>['CDB Liquidez Diária'],
    accountIds: const <String>['a2'],
    investmentIds: const <String>['i3'],
    progress: GoalProgress(
      currentAmount: _brl('30310.00'),
      remaining: _brl('5690.00'),
      proportionReached: Decimal.parse('0.842'),
      isReached: false,
    ),
  ),
  Goal(
    id: 'g2',
    name: 'Lisbon trip',
    targetAmount: _brl('12000.00'),
    targetDate: _day(4, 1, year: 2027),
    accountNames: const <String>['Nubank checking'],
    investmentNames: const <String>[],
    accountIds: const <String>['a1'],
    progress: GoalProgress(
      currentAmount: _brl('3100.00'),
      remaining: _brl('8900.00'),
      proportionReached: Decimal.parse('0.258'),
      isReached: false,
    ),
  ),
  Goal(
    id: 'g3',
    name: 'New laptop',
    targetAmount: _brl('9000.00'),
    targetDate: _day(11, 30),
    accountNames: const <String>['Nubank checking'],
    investmentNames: const <String>[],
    accountIds: const <String>['a1'],
    progress: GoalProgress(
      currentAmount: _brl('9420.00'),
      remaining: _brl('0.00'),
      proportionReached: Decimal.parse('1.0467'),
      isReached: true,
    ),
  ),
  Goal(
    id: 'g4',
    name: 'Retirement top-up',
    targetAmount: _usd('10000.00'),
    targetDate: _day(12, 31, year: 2030),
    accountNames: const <String>[],
    investmentNames: const <String>[
      'Vanguard Total World Stock ETF (VT) — long-term holding',
    ],
    investmentIds: const <String>['i2'],
  ),
];

class _Goals with _Unanswered implements GoalRepository {
  @override
  Future<Result<List<Goal>>> list() async => Success(_goals);
}

final List<RecurringRule> _rules = <RecurringRule>[
  RecurringRule(
    id: 'r1',
    amount: _brl('2900.00'),
    direction: Direction.expense,
    categoryId: 'rent',
    frequency: Frequency.monthly,
    startsOn: _day(1, 5, year: 2025),
    financialAccountId: 'a1',
    description: 'Rent',
    lastMaterializedOn: _day(12, 5),
    nextOccurrences: <DateTime>[_day(1, 5, year: 2027)],
  ),
  RecurringRule(
    id: 'r2',
    amount: _brl('12850.00'),
    direction: Direction.earning,
    categoryId: 'salary',
    frequency: Frequency.monthly,
    startsOn: _day(3, 5, year: 2024),
    financialAccountId: 'a1',
    description: 'Salary',
    counterpartyName: 'Acme Software Ltda.',
    lastMaterializedOn: _day(12, 5),
    nextOccurrences: <DateTime>[_day(1, 5, year: 2027)],
  ),
  RecurringRule(
    id: 'r3',
    amount: _brl('55.90'),
    direction: Direction.expense,
    categoryId: 'leisure',
    frequency: Frequency.monthly,
    startsOn: _day(2, 18, year: 2026),
    creditCardId: 'c1',
    description: 'Streaming bundle — video, music and cloud storage plan',
    nextOccurrences: <DateTime>[_day(12, 18)],
  ),
  RecurringRule(
    id: 'r4',
    amount: _usd('99.00'),
    direction: Direction.expense,
    categoryId: 'leisure',
    frequency: Frequency.yearly,
    startsOn: _day(3, 1, year: 2026),
    endsOn: _day(3, 1, year: 2028),
    financialAccountId: 'a4',
    description: 'Domain and hosting',
    nextOccurrences: <DateTime>[_day(3, 1, year: 2027)],
  ),
];

class _Recurring with _Unanswered implements RecurringRepository {
  @override
  Future<Result<List<RecurringRule>>> list() async => Success(_rules);
}

class _Projections with _Unanswered implements ProjectionRepository {
  @override
  Future<Result<NetPosition>> netPosition({
    String? displayCurrencyCode,
  }) async => Success(
    NetPosition(
      asOf: _day(12, 15),
      isFullyConverted: false,
      byCurrency: <PositionInCurrency>[
        PositionInCurrency(
          net: _brl('51203.84'),
          accounts: _brl('32861.97'),
          creditCards: _brl('-7571.49'),
          investments: _brl('25913.36'),
        ),
        PositionInCurrency(
          net: _usd('4227.40'),
          accounts: _usd('1240.00'),
          creditCards: _usd('0.00'),
          investments: _usd('2987.40'),
        ),
      ],
    ),
  );

  @override
  Future<Result<CashFlowProjection>> cashFlow({
    required int horizonDays,
    String? displayCurrencyCode,
  }) async {
    final closings = <String>['47320.11', '53198.40', '49960.25'];
    var opening = '51203.84';
    return Success(
      CashFlowProjection(
        asOf: _day(12, 15),
        through: _day(3, 15, year: 2027),
        startingBalance: _brl('51203.84'),
        displayCurrencyCode: 'BRL',
        periods: <ProjectedPeriod>[
          for (var i = 0; i < closings.length; i++)
            ProjectedPeriod(
              periodStart: DateTime(2027, i + 1),
              periodEnd: DateTime(2027, i + 2, 0),
              openingBalance: _brl(opening, projected: true),
              closingBalance: _brl(opening = closings[i], projected: true),
            ),
        ],
      ),
    );
  }

  @override
  Future<Result<CommittedObligations>> obligations({
    required int horizonDays,
    String? displayCurrencyCode,
  }) async => Success(
    CommittedObligations(
      asOf: _day(12, 15),
      through: _day(3, 15, year: 2027),
      isFullyConverted: true,
      displayCurrencyCode: 'BRL',
      total: _brl('7570.12', projected: true),
      items: <CommittedObligation>[
        CommittedObligation(
          id: 'o1',
          kind: ObligationKind.statement,
          amount: _brl('3250.40', projected: true),
          dueDate: _day(12, 8),
          isOverdue: true,
          daysOverdue: 7,
        ),
        CommittedObligation(
          id: 'o2',
          kind: ObligationKind.installment,
          amount: _brl('633.00', projected: true),
          dueDate: _day(1, 10, year: 2027),
          isOverdue: false,
          daysOverdue: 0,
        ),
        CommittedObligation(
          id: 'o3',
          kind: ObligationKind.statement,
          amount: _brl('3686.72', projected: true),
          dueDate: _day(1, 10, year: 2027),
          isOverdue: false,
          daysOverdue: 0,
        ),
      ],
    ),
  );
}

AggregationBucket _bucket(
  String label,
  String total,
  String share, {
  String? key,
  DateTime? start,
  DateTime? end,
}) => AggregationBucket(
  label: label,
  total: _brl(total),
  share: Decimal.parse(share),
  isFullyConverted: true,
  unconverted: const <UnconvertedAmount>[],
  drillDownKey: key ?? label.toLowerCase(),
  periodStart: start,
  periodEnd: end,
);

class _Aggregations with _Unanswered implements AggregationRepository {
  @override
  Future<Result<Aggregation>> aggregate({
    required Grouping grouping,
    required DateTime from,
    required DateTime to,
    Granularity? granularity,
    String? displayCurrencyCode,
    Direction? direction,
    String? financialAccountId,
    String? categoryId,
    String? counterpartyId,
    bool rollUpSmallest = false,
  }) async => Success(
    Aggregation(
      grouping: grouping,
      from: from,
      to: to,
      isFullyConverted: false,
      displayCurrencyCode: displayCurrencyCode,
      buckets: grouping.isTemporal
          ? <AggregationBucket>[
              for (final (month, total) in <(int, String)>[
                (7, '6120.40'),
                (8, '7342.18'),
                (9, '5893.02'),
                (10, '8104.77'),
                (11, '6655.90'),
                (12, '4974.62'),
              ])
                _bucket(
                  'Month $month',
                  total,
                  '0.16',
                  key: '2026-$month',
                  start: _day(month, 1),
                  end: DateTime(2026, month + 1, 0),
                ),
            ]
          : <AggregationBucket>[
              _bucket('Housing', '4986.65', '0.52'),
              _bucket('Groceries', '1612.87', '0.17'),
              _bucket('Restaurants', '1148.00', '0.12'),
              _bucket('Transport', '388.15', '0.04'),
              _bucket(
                'Condominium fees and building maintenance',
                '899.00',
                '0.09',
              ),
              AggregationBucket(
                label: 'Leisure and travel',
                isFullyConverted: false,
                unconverted: <UnconvertedAmount>[
                  UnconvertedAmount(
                    amount: _usd('64.53'),
                    reason: 'No USD to BRL rate for 2026-12-12.',
                  ),
                ],
                total: _brl('583.20'),
                share: Decimal.parse('0.06'),
                drillDownKey: 'leisure',
              ),
            ],
    ),
  );
}

final List<ImportJob> _jobs = <ImportJob>[
  ImportJob(
    id: 'job-7f3a',
    state: JobState.running,
    processed: 112,
    imported: 104,
    duplicates: 8,
    rejected: 0,
    startedAt: DateTime(2026, 12, 15, 10, 22),
    connectionId: 'conn1',
  ),
  ImportJob(
    id: 'job-6c21',
    state: JobState.completed,
    processed: 248,
    imported: 231,
    duplicates: 12,
    rejected: 5,
    startedAt: DateTime(2026, 12, 10, 8, 4),
  ),
  ImportJob(
    id: 'job-5b90',
    state: JobState.failed,
    processed: 0,
    imported: 0,
    duplicates: 0,
    rejected: 0,
    startedAt: DateTime(2026, 12, 2, 19, 41),
    failureReason:
        'The spreadsheet has no column for the amount. Name one "Amount" '
        'and import it again.',
  ),
  ImportJob(
    id: 'job-4a18',
    state: JobState.completed,
    processed: 61,
    imported: 61,
    duplicates: 0,
    rejected: 0,
    startedAt: DateTime(2026, 11, 28, 14, 12),
  ),
];

class _ImportJobs with _Unanswered implements ImportJobRepository {
  @override
  Future<Result<PagedList<ImportJob>>> page(int pageNumber) async => Success(
    PagedList<ImportJob>(
      items: _jobs,
      pageNumber: 1,
      totalItems: _jobs.length,
      totalPages: 1,
    ),
  );

  @override
  Future<Result<List<ImportJob>>> unfinished() async => Success(<ImportJob>[
    for (final job in _jobs)
      if (!job.isFinished) job,
  ]);

  @override
  Future<Result<ImportJob>> read(String id) async =>
      Success(_jobs.firstWhere((job) => job.id == id));
}

class _Connections with _Unanswered implements ConnectionRepository {
  @override
  Future<Result<List<Connection>>> list() async => Success(<Connection>[
    Connection(
      id: 'conn1',
      state: BankConnectionState.active,
      connectedAt: DateTime(2026, 6, 2, 9, 15),
      externalReference: 'Nubank — personal checking and credit card',
    ),
    Connection(
      id: 'conn2',
      state: BankConnectionState.requiresReauthentication,
      connectedAt: DateTime(2026, 3, 18, 20, 40),
      externalReference: 'Itaú',
    ),
    Connection(
      id: 'conn3',
      state: BankConnectionState.revoked,
      connectedAt: DateTime(2025, 11, 7, 11, 5),
      externalReference: 'Banco do Brasil',
    ),
  ]);
}

class _DataSources with _Unanswered implements DataSourceRepository {
  @override
  Future<Result<List<DataSource>>> list() async => const Success(<DataSource>[
    DataSource(
      name: 'pluggy',
      displayName: 'Open Finance (Pluggy)',
      kind: SourceKind.network,
      isAvailable: true,
      isNetworkBacked: true,
      requiredInputs: <String>['itemId'],
    ),
    DataSource(
      name: 'excel',
      displayName: 'Spreadsheet (.xlsx)',
      kind: SourceKind.file,
      isAvailable: true,
      isNetworkBacked: false,
    ),
    DataSource(
      name: 'pdf',
      displayName: 'Card statement (PDF)',
      kind: SourceKind.file,
      isAvailable: false,
      isNetworkBacked: false,
      unavailableReason:
          'Reading PDF statements is not configured on this instance.',
    ),
  ]);
}

class _DeletedRecords with _Unanswered implements DeletedRecordRepository {
  @override
  Future<Result<List<DeletedRecord>>> list() async => Success(<DeletedRecord>[
    DeletedRecord(
      id: 'd1',
      kind: RecordKind.transaction,
      label: 'Duplicate import of the November condominium fee payment',
      detail: 'Nubank checking',
      amount: _brl('1899.00'),
      occurredOn: _day(11, 1),
    ),
    DeletedRecord(
      id: 'd2',
      kind: RecordKind.transaction,
      label: 'Coffee',
      detail: 'Wallet',
      amount: _brl('-14.50'),
      occurredOn: _day(12, 9),
    ),
    const DeletedRecord(
      id: 'd3',
      kind: RecordKind.account,
      label: 'Old savings',
      detail: 'Savings · BRL',
    ),
    const DeletedRecord(
      id: 'd4',
      kind: RecordKind.category,
      label: 'Gym',
      stillUsedBy: 14,
    ),
  ]);
}

class _Audit with _Unanswered implements AuditRepository {
  @override
  Future<Result<PagedList<AuditEntry>>> read(AuditFilter filter) async {
    const operations = <(String, String)>[
      ('RecordTransaction', 'Transaction'),
      ('UpdateBudget', 'Budget'),
      ('DeleteCategory', 'Category'),
      ('SignIn', 'Session'),
      ('ExportPersonalData', 'PersonalExport'),
      ('ConnectInstitution', 'Connection'),
    ];
    return Success(
      PagedList<AuditEntry>(
        items: <AuditEntry>[
          for (var i = 0; i < 9; i++)
            AuditEntry(
              occurredAt: DateTime(2026, 12, 15 - i, 9 + i, 5 * i),
              operation: operations[i % operations.length].$1,
              entityType: operations[i % operations.length].$2,
              result: i == 2 ? AuditResult.refused : AuditResult.succeeded,
              entityId: '3f2c9a1e-7b4d-4e0a-9c55-0000000000${10 + i}',
              reason: i == 2
                  ? 'The category is still used by 14 transactions; '
                        'reassign them first.'
                  : null,
            ),
        ],
        pageNumber: 1,
        totalItems: 42,
        totalPages: 5,
      ),
    );
  }
}

class _Consents with _Unanswered implements ConsentRepository {
  @override
  Future<Result<List<Consent>>> list() async => Success(<Consent>[
    Consent(
      purpose: 'open-banking',
      currentVersion: '2026-09',
      grantedVersion: '2026-09',
      grantedAt: DateTime(2026, 9, 14, 16, 2),
      isCurrent: true,
    ),
    Consent(
      purpose: 'external-processing',
      currentVersion: '2026-11',
      grantedVersion: '2026-03',
      grantedAt: DateTime(2026, 3, 2, 11, 30),
    ),
  ]);
}

class _Currencies with _Unanswered implements CurrencyRepository {
  @override
  Future<Result<List<SupportedCurrency>>> listSupported() async =>
      const Success(<SupportedCurrency>[
        SupportedCurrency(
          code: 'BRL',
          name: 'Brazilian real',
          minorUnitDigits: 2,
        ),
        SupportedCurrency(code: 'USD', name: 'US dollar', minorUnitDigits: 2),
        SupportedCurrency(code: 'EUR', name: 'Euro', minorUnitDigits: 2),
      ]);
}

class _Health with _Unanswered implements HealthRepository {
  @override
  Future<Result<InstanceHealth>> readDetailed() async => const Success(
    InstanceHealth(
      status: HealthStatus.degraded,
      rawStatus: 'Degraded',
      services: <ServiceHealth>[
        ServiceHealth(
          name: 'database',
          status: HealthStatus.healthy,
          rawStatus: 'Healthy',
        ),
        ServiceHealth(
          name: 'heimdall',
          status: HealthStatus.healthy,
          rawStatus: 'Healthy',
        ),
        ServiceHealth(
          name: 'import-queue',
          status: HealthStatus.degraded,
          rawStatus: 'Degraded',
          queueDepth: 42,
          oldestPendingSeconds: 380,
        ),
        ServiceHealth(
          name: 'exchange-rates',
          status: HealthStatus.unhealthy,
          rawStatus: 'Unhealthy',
        ),
        ServiceHealth(
          name: 'pluggy',
          status: HealthStatus.notConfigured,
          rawStatus: 'NotConfigured',
        ),
      ],
    ),
  );
}

class _Registration with _Unanswered implements RegistrationRepository {
  @override
  Future<Result<SignUpMode>> registrationMode() async =>
      const Success(SignUpMode.openWithInvites);
}

class _TwoFactor with _Unanswered implements TwoFactorRepository {
  @override
  Future<Result<TwoFactorStatus>> status() async => const Success(
    TwoFactorStatus(
      isActive: false,
      appEnabled: false,
      emailEnabled: false,
      remainingRecoveryCodes: 0,
    ),
  );
}

final ServerOffer _offer = ServerOffer(
  paymentsEnabled: true,
  localCopies: true,
  plans: <PlanOffer>[
    PlanOffer(
      plan: PlanId.sync,
      attachmentBytes: 1024 * 1024 * 1024,
      connections: 0,
      prices: const <BillingPeriod, List<PlanPrice>>{
        BillingPeriod.monthly: <PlanPrice>[
          PlanPrice(minorUnits: 1490, currencyCode: 'BRL'),
          PlanPrice(minorUnits: 399, currencyCode: 'USD'),
        ],
        BillingPeriod.yearly: <PlanPrice>[
          PlanPrice(minorUnits: 14900, currencyCode: 'BRL'),
          PlanPrice(minorUnits: 3990, currencyCode: 'USD'),
        ],
      },
    ),
    PlanOffer(
      plan: PlanId.syncOpenFinance,
      attachmentBytes: 5 * 1024 * 1024 * 1024,
      connections: 5,
      prices: const <BillingPeriod, List<PlanPrice>>{
        BillingPeriod.monthly: <PlanPrice>[
          PlanPrice(minorUnits: 2990, currencyCode: 'BRL'),
          PlanPrice(minorUnits: 799, currencyCode: 'USD'),
        ],
        BillingPeriod.yearly: <PlanPrice>[
          PlanPrice(minorUnits: 29900, currencyCode: 'BRL'),
          PlanPrice(minorUnits: 7990, currencyCode: 'USD'),
        ],
      },
    ),
  ],
);

final SubscriptionStatus _subscription = SubscriptionStatus(
  admitsServer: true,
  holdsData: true,
  cancelsAtPeriodEnd: false,
  connections: 2,
  connectionsAllowed: 5,
  attachmentBytes: 1288490189,
  attachmentBytesAllowed: 5 * 1024 * 1024 * 1024,
  plan: PlanId.syncOpenFinance,
  period: BillingPeriod.monthly,
  source: SubscriptionSource.paid,
  state: SubscriptionStateKind.active,
  currentPeriodEndsAt: DateTime(2027, 1, 10, 12),
);

final List<UserSummary> _users = <UserSummary>[
  UserSummary(
    id: 'u1',
    email: 'ana.souza@example.com',
    displayName: 'Ana Souza',
    createdAt: DateTime(2026, 2, 3, 14),
    subscription: UserSubscription(
      plan: PlanId.syncOpenFinance,
      source: SubscriptionSource.paid,
      state: SubscriptionStateKind.active,
      endsAt: DateTime(2027, 1, 10, 12),
    ),
  ),
  UserSummary(
    id: 'u2',
    email: 'bruno.carvalho.de.oliveira.filho@example.com.br',
    displayName: 'Bruno Carvalho de Oliveira Filho',
    createdAt: DateTime(2026, 5, 20, 9),
    subscription: UserSubscription(
      plan: PlanId.sync,
      source: SubscriptionSource.grant,
      state: SubscriptionStateKind.active,
      endsAt: DateTime(2027, 6, 30),
    ),
  ),
  UserSummary(
    id: 'u3',
    email: 'carla@example.com',
    displayName: 'Carla Mendes',
    createdAt: DateTime(2026, 8, 1, 18),
    subscription: UserSubscription(
      plan: PlanId.sync,
      source: SubscriptionSource.paid,
      state: SubscriptionStateKind.pastDue,
      endsAt: DateTime(2026, 12, 12),
    ),
  ),
  UserSummary(
    id: 'u4',
    email: 'diego@example.com',
    displayName: 'Diego Lima',
    createdAt: DateTime(2026, 11, 29, 7),
    subscription: UserSubscription(
      plan: PlanId.sync,
      source: SubscriptionSource.paid,
      state: SubscriptionStateKind.ended,
      endsAt: DateTime(2026, 11, 30),
      dataDeletesAt: DateTime(2027, 2, 28),
    ),
  ),
  UserSummary(
    id: 'u5',
    email: 'elisa@example.com',
    displayName: 'Elisa Rocha',
    createdAt: DateTime(2026, 12, 14, 21),
  ),
];

class _Billing with _Unanswered implements BillingRepository {
  @override
  Future<Result<ServerOffer>> offer() async => Success(_offer);

  @override
  Future<Result<SubscriptionStatus>> subscription() async =>
      Success(_subscription);

  @override
  Future<Result<PagedList<UserSummary>>> users({int page = 1}) async => Success(
    PagedList<UserSummary>(
      items: _users,
      pageNumber: 1,
      totalItems: _users.length,
      totalPages: 1,
    ),
  );
}

/// The backup reminder, due: no archive saved for two weeks.
class _DueReminder extends BackupReminderNotifier {
  @override
  Future<BackupReminder> build() async =>
      BackupReminder(show: true, lastSaved: DateTime(2026, 12, 1, 12));
}
