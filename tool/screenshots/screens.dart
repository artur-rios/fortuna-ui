// The screens the screenshot harness draws.
//
// Every screen is the real `FortunaApp`, routed to an address, signed in as
// the screen needs. What the API would answer comes from the fixtures in
// `test/support/app_fixtures.dart`: fakes of the repositories built from one
// fixed set of data, at a fixed time (`fixedNow`), so a capture changes only
// when the app does. Any request that still reaches the network layer, and
// any repository call the fakes do not answer, is listed by `unansweredCalls`
// and fails the capture.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/navigation_shell.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/features/auth/data/credentials_repository.dart';
import 'package:fortuna_ui/features/data_safety/state/backup_reminder_state.dart';
import 'package:fortuna_ui/features/local_copy/state/keep_copy_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/app_fixtures.dart';

export '../../test/support/app_fixtures.dart' show unansweredCalls;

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
    this.repositories = fixtureRepositories,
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
    expects: <String>[longCardName, r'R$250.40'],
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

/// The other screens, at the narrowest and the widest (and a few in more
/// windows: see `capture_test.dart`).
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
  // The form of a purchase paid in installments. No "before": added to see
  // its title in the band from 840 px.
  const Screen(
    'installment-new',
    at: '/installments/new',
    expects: <String>['Number of installments', 'Dec 15, 2026'],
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
  // The form before a file is chosen: the two sources, each with its button.
  const Screen(
    'import-file',
    at: '/imports/new',
    expects: <String>['Accepts .xlsx or .xls'],
  ),
  // What a finished import took in: a record per outcome, under the
  // read-only notice.
  const Screen(
    'imported-records',
    at: '/imports/job-6c21/records',
    expects: <String>['NU-2026-12-10-000231', 'Already present'],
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
  // A form dialog other than the category editor, with five fields: full
  // screen on a phone, its actions at the bottom, and a centred dialog on a
  // desktop. No "before": added with the dialogs' redesign.
  Screen(
    'account-editor',
    at: '/accounts',
    act: (tester) => _tap(tester, find.byKey(const Key('accounts.add'))),
    expects: const <String>['New account'],
  ),
  // The longest form, whose title takes two lines of the full-screen bar on
  // a phone. No "before": added with the dialogs' redesign.
  Screen(
    'recurring-editor',
    at: '/recurring',
    act: (tester) => _tap(tester, find.byKey(const Key('recurring.add'))),
    expects: const <String>['New recurring commitment'],
  ),
  // The plans with no one signed in: the page bar with no shell around it.
  // No "before".
  const Screen(
    'plans-signed-out',
    at: '/plans',
    session: SignedOut(),
    expects: <String>[r'Monthly: $7.99'],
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
      backupReminderProvider.overrideWith(DueBackupReminder.new),
    ],
    expects: const <String>['Last archive saved: Dec 1, 2026.', r'R$51,203.84'],
  ),
  // A subscription that ended: the gate stands in for the owner's screens,
  // in the entry screens' frame.
  const Screen(
    'subscription-gate',
    at: '/',
    repositories: subscriptionEnded,
    expects: <String>['Everything else in Fortuna is free on this device.'],
  ),
  // From the billing settings of that subscription, taking the data down: a
  // data-move screen, in the same frame.
  Screen(
    'data-move',
    at: '/settings/billing',
    repositories: subscriptionEnded,
    act: (tester) =>
        _tap(tester, find.byKey(const Key('billing.settings.takeData'))),
    expects: const <String>['Take your data into this device'],
  ),
  // The same move from the gate, pushed over the whole window: the entry
  // screens' frame.
  Screen(
    'data-move-gate',
    at: '/',
    repositories: subscriptionEnded,
    act: (tester) =>
        _tap(tester, find.byKey(const Key('billing.notice.takeData'))),
    expects: const <String>['Take your data into this device'],
  ),
  // Keeping this device's copy, over every screen: the entry screens' frame.
  Screen(
    'keep-copy',
    at: '/',
    overrides: <Override>[
      keepCopyControllerProvider.overrideWith(KeepingCopy.new),
    ],
    expects: const <String>["Keep this device's copy"],
  ),
  // The sign-in after a refused attempt: its notice.
  Screen(
    'sign-in-refused',
    at: '/sign-in',
    session: const SignedOut(),
    overrides: <Override>[
      credentialsRepositoryProvider.overrideWithValue(RefusingCredentials()),
    ],
    act: _signInRefused,
    expects: const <String>[refusedSignInMessage],
  ),
  // A list that could not be read: Bifrost's error state and its retry.
  Screen(
    'audit-failed',
    at: '/audit',
    repositories: auditUnreadable,
    expects: const <String>[unreachableMessage, 'Retry'],
  ),
  // A list with nothing in it yet: Bifrost's empty state and its first step.
  Screen(
    'accounts-empty',
    at: '/accounts',
    repositories: noAccounts,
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

/// The providers [screen] is drawn with: the fixtures, the pinned clock, and
/// a network layer that answers nothing. The caller disposes it once the tree
/// is gone.
ProviderContainer screenContainer(Screen screen) => fixtureContainer(
  configured: screen.configured,
  core: screen.core,
  repositories: screen.repositories(),
  overrides: screen.overrides,
);

/// Pumps the app over [container], signed in as [screen] needs, at its
/// address, in a window of [size].
Future<void> pumpScreen(
  WidgetTester tester,
  Screen screen,
  ProviderContainer container,
  Size size,
) => pumpFixtureApp(
  tester,
  container,
  at: screen.at,
  session: screen.session,
  size: size,
  settles: screen.settles,
);
