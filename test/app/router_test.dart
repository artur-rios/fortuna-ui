/// The guard, exercised through real navigation rather than as a function.
///
/// `route_guard_test.dart` proves the decision; this proves it is actually
/// applied — to a typed URL, to a deep link, and again on every navigation
/// rather than once at sign-in.
library;

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/app.dart';
import 'package:fortuna_ui/app/entry_location.dart';
import 'package:fortuna_ui/app/navigation_shell.dart';
import 'package:fortuna_ui/app/router.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/navigation/document_navigator.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/administration/data/health_repository.dart';
import 'package:fortuna_ui/features/auth/data/account_recovery_repository.dart';
import 'package:fortuna_ui/features/auth/data/credentials_repository.dart';
import 'package:fortuna_ui/features/auth/data/local_account_repository.dart';
import 'package:fortuna_ui/features/auth/data/registration_repository.dart';
import 'package:fortuna_ui/features/auth/data/two_factor_repository.dart';
import 'package:fortuna_ui/features/auth/ui/create_local_account_screen.dart';
import 'package:fortuna_ui/features/auth/ui/local_recovery_screen.dart';
import 'package:fortuna_ui/features/auth/ui/local_sign_in_screen.dart';
import 'package:fortuna_ui/features/auth/ui/sign_in_screen.dart';
import 'package:fortuna_ui/features/auth/ui/two_factor_screen.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/data/local_core_session.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';
import 'package:fortuna_ui/features/billing/ui/plans_screen.dart';
import 'package:fortuna_ui/features/insight/ui/projections_screen.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/turn_off_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/conflicts_screen.dart';
import 'package:fortuna_ui/features/local_copy/ui/device_screen.dart';
import 'package:fortuna_ui/features/preferences/data/currency_repository.dart';
import 'package:fortuna_ui/features/preferences/ui/settings_screen.dart';
import 'package:fortuna_ui/features/recurring/ui/recurring_screen.dart';
import 'package:fortuna_ui/features/setup/data/instance_probe.dart';
import 'package:fortuna_ui/features/setup/ui/setup_screen.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/auth/account_recovery_test.dart' show FakeRecovery;
import '../features/auth/local_recovery_test.dart'
    show FakeLocalAccounts, recovered;
import '../features/auth/sign_in_controller_test.dart'
    show FakeCredentials, tokenFor;
import '../features/auth/sign_up_controller_test.dart' show inMode;
import '../features/auth/two_factor_test.dart' show FakeTwoFactor;
import '../features/billing/support/data_move_rig.dart'
    show FakeBilling, FakeCore, FakeServerImports, serverSubject;
import '../features/local_copy/support/fake_controllers.dart'
    show FakeSync, FakeTurnOff;
import '../features/local_copy/support/replica_rig.dart'
    show FakeConflict, ReplicaRig;
import '../support/copy_instance.dart';
import '../support/fake_document_navigator.dart';

class _Health implements HealthRepository {
  @override
  Future<Result<InstanceHealth>> readDetailed() async => const Success(
    InstanceHealth(
      status: HealthStatus.healthy,
      rawStatus: 'Healthy',
      services: [],
    ),
  );
}

class _Probe implements InstanceProbe {
  @override
  Future<Result<InstanceIdentity>> probe(String address) async => const Success(
    InstanceIdentity(contractVersion: 'v1', service: 'Fortuna API'),
  );
}

class _Currencies implements CurrencyRepository {
  @override
  Future<Result<List<SupportedCurrency>>> listSupported() async =>
      const Success([]);
}

const _owner = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'owner',
);

const _admin = SignedIn(
  role: Role.instanceAdministrator,
  mode: AppMode.connected,
  subjectReference: 'admin',
);

Future<(ProviderContainer, GoRouter)> pumpApp(
  WidgetTester tester, {
  SessionState session = const SignedOut(),
  String? at,
  String? openedAt,
  RegistrationRepository? registration,
  AccountRecoveryRepository? recovery,
  DocumentNavigator? document,
  bool offline = false,
  LocalAccountRepository? localAccounts,
  TwoFactorRepository? twoFactor,
  CredentialsRepository? credentials,
  InstanceProbe? instanceProbe,
  PreferencesStore? preferences,
  CoreLibraryAvailability? core,
  List<Override> extra = const [],
  bool wholeApp = false,
}) async {
  final container = ProviderContainer(
    overrides: [
      ...extra,
      if (openedAt != null)
        entryLocationProvider.overrideWithValue(EntryLocation.opened(openedAt)),
      appConfigProvider.overrideWithValue(
        AppConfig(
          apiBaseUrl: offline ? '' : 'https://fortuna.example',
          googleClientId: '',
          transport: offline ? Transport.ffi : Transport.http,
          databasePath: '',
        ),
      ),
      if (offline || core != null)
        coreLibraryProbeProvider.overrideWithValue(
          FixedCoreLibraryProbe(core ?? CoreLibraryAvailability.available),
        ),
      if (localAccounts != null)
        localAccountRepositoryProvider.overrideWithValue(localAccounts),
      if (twoFactor != null)
        twoFactorRepositoryProvider.overrideWithValue(twoFactor),
      if (credentials != null)
        credentialsRepositoryProvider.overrideWithValue(credentials),
      if (instanceProbe != null)
        instanceProbeProvider.overrideWithValue(instanceProbe),
      preferencesStoreProvider.overrideWithValue(
        preferences ?? InMemoryPreferencesStore(),
      ),
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      healthRepositoryProvider.overrideWithValue(_Health()),
      currencyRepositoryProvider.overrideWithValue(_Currencies()),
      registrationRepositoryProvider.overrideWithValue(
        registration ?? inMode(SignUpMode.openWithInvites),
      ),
      if (recovery != null)
        accountRecoveryRepositoryProvider.overrideWithValue(recovery),
      // None unless a test is in a browser: these tests run on the VM.
      documentNavigatorProvider.overrideWithValue(document),
    ],
  );
  addTearDown(container.dispose);

  if (session is SignedIn) {
    await container
        .read(sessionProvider.notifier)
        .grant(token: 'a-token', session: session);
  }

  final router = container.read(routerProvider);
  if (at != null) router.go(at);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      // The application itself, with its theme and what its builder puts
      // above the router, where a test is about those.
      child: wholeApp
          ? const FortunaApp()
          : MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();

  return (container, router);
}

String locationOf(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri.toString();

/// The browser's history as the router's reports to the platform leave it:
/// a report that replaces overwrites the current entry, any other adds one.
///
/// Starts from [initial], the entry the browser holds for the address the
/// application was opened at.
class BrowserHistory {
  BrowserHistory(WidgetTester tester, {String? initial}) {
    if (initial != null) entries.add(initial);
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.navigation, (call) async {
        if (call.method == 'routeInformationUpdated') {
          final arguments = call.arguments as Map<Object?, Object?>;
          final uri = arguments['uri']! as String;
          if (arguments['replace'] == true && entries.isNotEmpty) {
            entries.last = uri;
          } else {
            entries.add(uri);
          }
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.navigation, null),
    );
  }

  final List<String> entries = [];
}

void main() {
  group('The router applies the guard', () {
    testWidgets('Given no session '
        'When an authenticated route is typed directly '
        'Then the guard sends them to sign-in with the destination remembered '
        '(UC-46 AF-02)', (tester) async {
      final (_, router) = await pumpApp(tester, at: Routes.settings);

      final uri = Uri.parse(locationOf(router));
      expect(uri.path, Routes.signIn);
      expect(uri.queryParameters[Routes.destinationParameter], Routes.settings);
    });

    testWidgets('Given an account owner '
        'When the administrative route is typed directly '
        'Then they land on their own home (UC-46 AF-01)', (tester) async {
      final (_, router) = await pumpApp(
        tester,
        session: _owner,
        at: Routes.admin,
      );

      expect(locationOf(router), Routes.home);
    });

    testWidgets('Given an instance administrator '
        'When a financial route is typed directly '
        'Then they land in the administrative area (FR-AD-03)', (tester) async {
      final (_, router) = await pumpApp(
        tester,
        session: _admin,
        at: Routes.home,
      );

      expect(locationOf(router), Routes.admin);
    });

    testWidgets('Given a route that does not exist '
        'When it is requested '
        'Then a not-found screen is shown inside the application, not a blank '
        'page (UC-46 AF-05)', (tester) async {
      await pumpApp(tester, session: _owner, at: '/nowhere');

      expect(find.text('Not found'), findsOneWidget);
      expect(find.textContaining('/nowhere'), findsOneWidget);
      // Reachable from it, rather than a dead end.
      expect(
        find.widgetWithText(FilledButton, 'Go to the overview'),
        findsOneWidget,
      );
    });

    testWidgets('Given a signed-in owner '
        'When the session ends '
        'Then the guard re-evaluates and moves them out (UC-46 AF-06)', (
      tester,
    ) async {
      final (container, router) = await pumpApp(tester, session: _owner);
      expect(locationOf(router), Routes.home);

      await container.read(sessionProvider.notifier).signOut();
      await tester.pumpAndSettle();

      expect(Uri.parse(locationOf(router)).path, Routes.signIn);
    });

    testWidgets('Given a signed-out user on sign-in '
        'When a session appears '
        'Then the guard re-evaluates and admits them (UC-46 AF-06)', (
      tester,
    ) async {
      final (container, router) = await pumpApp(tester);
      expect(Uri.parse(locationOf(router)).path, Routes.signIn);

      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _owner);
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.home);
    });

    testWidgets(
      'Given an owner who was sent away from the administrative area '
      'When they navigate again '
      'Then it is still refused — the refusal is not a one-off (UC-46 AF-04)',
      (tester) async {
        final (_, router) = await pumpApp(tester, session: _owner);

        for (var attempt = 0; attempt < 3; attempt++) {
          router.go(Routes.admin);
          await tester.pumpAndSettle();
          expect(locationOf(router), Routes.home);
        }
      },
    );
  });

  group('The address the application was opened at (#154)', () {
    // On the web the engine stops reporting the opening address as its
    // default route once anything has navigated, and the start-up gate's own
    // screen has by the time the router is built: here, the default route is
    // `/` as it would be by then.
    testWidgets('Given the application opened at a verification link '
        'When the router starts '
        'Then it starts there, token and all, not at home', (tester) async {
      final (_, router) = await pumpApp(
        tester,
        openedAt: '${Routes.verifyEmail}?token=abc',
      );

      expect(tester.binding.platformDispatcher.defaultRouteName, Routes.home);
      expect(locationOf(router), '${Routes.verifyEmail}?token=abc');
    });

    testWidgets('Given the application opened at an invitation link '
        'When the router starts '
        'Then the code is in the field and no history entry keeps it '
        '(UC-48, FR-SE-30)', (tester) async {
      const link = '/sign-up?code=ABCD-1234';
      final history = BrowserHistory(tester, initial: link);

      final (_, router) = await pumpApp(tester, openedAt: link);

      expect(locationOf(router), Routes.signUp);
      expect(history.entries, [Routes.signUp]);
      final field = tester.widget<TextField>(
        find.byKey(const Key('signUp.invitationCode')),
      );
      expect(field.controller!.text, 'ABCD-1234');
    });

    testWidgets('Given a signed-in owner who opened an invitation link '
        'When the router starts '
        'Then the guard routes them home over the entry that held the code '
        '(AF-15)', (tester) async {
      const link = '/sign-up?code=ABCD-1234';
      final history = BrowserHistory(tester, initial: link);

      final (_, router) = await pumpApp(
        tester,
        session: _owner,
        openedAt: link,
      );

      expect(locationOf(router), Routes.home);
      expect(history.entries, [Routes.home]);
    });

    testWidgets('Given a signed-out user who opened an authenticated route '
        'When the router starts '
        'Then the guard sends them to sign-in with that route remembered '
        '(UC-46 AF-02)', (tester) async {
      final (_, router) = await pumpApp(tester, openedAt: Routes.accounts);

      expect(locationOf(router), '/sign-in?from=%2Faccounts');
      final uri = Uri.parse(locationOf(router));
      expect(uri.path, Routes.signIn);
      expect(uri.queryParameters[Routes.destinationParameter], Routes.accounts);
    });
  });

  group('An invitation link to sign-up (UC-48)', () {
    const link = '/sign-up?code=ABCD-1234&scope=fortuna';

    testWidgets('Given a signed-out user '
        'When they open the invitation link '
        'Then the code is in the field and the address is /sign-up, with no '
        'history entry keeping the code (FR-SE-30)', (tester) async {
      final history = BrowserHistory(tester, initial: link);
      final registration = inMode(SignUpMode.openWithInvites);

      final (_, router) = await pumpApp(
        tester,
        at: link,
        registration: registration,
      );

      expect(locationOf(router), Routes.signUp);
      expect(history.entries, isNotEmpty);
      expect(history.entries.last, Routes.signUp);
      expect(history.entries.where((e) => e.contains('code')), isEmpty);
      final field = tester.widget<TextField>(
        find.byKey(const Key('signUp.invitationCode')),
      );
      expect(field.controller!.text, 'ABCD-1234');
      // Read once, checked once: taking the code out of the address does not
      // start the visit again.
      expect(registration.modeLookups, 1);
      expect(registration.checkedCodes, ['ABCD-1234']);
    });

    testWidgets('Given the sign-up screen opened from one invitation link '
        'When a second link arrives in the same tab '
        'Then its code replaces the first, is checked, and leaves no history '
        'entry with it', (tester) async {
      final history = BrowserHistory(tester, initial: link);
      final registration = inMode(SignUpMode.openWithInvites);
      final (_, router) = await pumpApp(
        tester,
        at: link,
        registration: registration,
      );

      router.go('/sign-up?code=WXYZ-5678');
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.signUp);
      expect(history.entries.last, Routes.signUp);
      expect(history.entries.where((e) => e.contains('code')), isEmpty);
      final field = tester.widget<TextField>(
        find.byKey(const Key('signUp.invitationCode')),
      );
      expect(field.controller!.text, 'WXYZ-5678');
      expect(registration.modeLookups, 1);
      expect(registration.checkedCodes, ['ABCD-1234', 'WXYZ-5678']);
    });

    testWidgets('Given a user already in the application '
        'When it navigates to the invitation link '
        'Then no history entry keeps the code', (tester) async {
      final history = BrowserHistory(tester);
      final (_, router) = await pumpApp(tester, at: Routes.signIn);

      router.go(link);
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.signUp);
      expect(history.entries.last, Routes.signUp);
      expect(history.entries.where((e) => e.contains('code')), isEmpty);
    });

    testWidgets('Given sign-up opened without a code '
        'When it settles '
        'Then the address is left as it is', (tester) async {
      final history = BrowserHistory(tester);
      final (_, router) = await pumpApp(tester, at: Routes.signUp);

      expect(locationOf(router), Routes.signUp);
      expect(history.entries, [Routes.signUp]);
    });

    testWidgets('Given sign-up opened from Plans '
        'When its Sign in link is chosen '
        'Then sign-in carries the destination back to Plans (UC-50 AF-01)', (
      tester,
    ) async {
      final (_, router) = await pumpApp(
        tester,
        at: '${Routes.signUp}?${Routes.destinationParameter}=${Routes.plans}',
      );

      await tester.ensureVisible(find.byKey(const Key('signUp.signIn')));
      await tester.tap(find.byKey(const Key('signUp.signIn')));
      await tester.pumpAndSettle();

      expect(
        locationOf(router),
        '${Routes.signIn}?${Routes.destinationParameter}=%2Fplans',
      );
    });

    testWidgets('Given a signed-in owner '
        'When they open the invitation link '
        'Then the guard routes them home and the form is never shown '
        '(AF-15)', (tester) async {
      final registration = inMode(SignUpMode.openWithInvites);
      final (_, router) = await pumpApp(
        tester,
        session: _owner,
        at: link,
        registration: registration,
      );

      expect(locationOf(router), Routes.home);
      expect(find.byKey(const Key('signUp.invitationCode')), findsNothing);
      expect(registration.checkedCodes, isEmpty);
    });
  });

  group('Navigation (#111)', () {
    void useWindow(WidgetTester tester, double width) {
      tester.view
        ..physicalSize = Size(width, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    testWidgets('Given a signed-in owner '
        'When the application opens '
        'Then the overview is the net position screen (UC-38), not a '
        'placeholder', (tester) async {
      await pumpApp(tester, session: _owner);

      expect(find.byType(ProjectionsScreen), findsOneWidget);
      expect(find.textContaining('is routed and guarded'), findsNothing);
    });

    testWidgets('Given an owner in a wide window '
        'When they choose a destination in the side navigation '
        'Then that screen opens', (tester) async {
      useWindow(tester, 1280);
      final (_, router) = await pumpApp(
        tester,
        session: _owner,
        at: Routes.accounts,
      );

      expect(find.byType(NavigationRail), findsOneWidget);
      // The list scrolls: the last destinations are built below the fold.
      for (final destination in ownerDestinations) {
        expect(find.text(destination.label, skipOffstage: false), findsWidgets);
      }

      await tester.tap(find.text('Budgets'));
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.budgets);
    });

    testWidgets('Given an owner in a compact window '
        'When they open More and choose a destination '
        'Then that screen opens', (tester) async {
      useWindow(tester, 400);
      final (_, router) = await pumpApp(tester, session: _owner);

      expect(find.byType(NavigationBar), findsOneWidget);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Labels'));
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.labels);
    });

    testWidgets('Given an instance administrator '
        'When the navigation is shown '
        'Then it offers the administrative area and no financial screen '
        '(FR-AD-03)', (tester) async {
      useWindow(tester, 1280);
      await pumpApp(tester, session: _admin);

      expect(find.text('Instance health'), findsWidgets);
      expect(find.text('Settings'), findsWidgets);
      expect(find.text('Transactions'), findsNothing);
    });
  });

  group('Settings → This device and the status line (UC-55, FR-SY-11)', () {
    testWidgets('GivenOwner_WhenThisDeviceOpened_ThenItsScreenInTheShell '
        '(UC-55)', (tester) async {
      final (_, router) = await pumpApp(
        tester,
        session: _owner,
        at: Routes.settingsDevice,
      );

      expect(locationOf(router), Routes.settingsDevice);
      expect(find.byType(DeviceScreen), findsOneWidget);
    });

    testWidgets('GivenAdministrator_WhenDeviceOpened_ThenSentHome', (
      tester,
    ) async {
      final (_, router) = await pumpApp(
        tester,
        session: _admin,
        at: Routes.settingsDevice,
      );

      expect(locationOf(router), Routes.admin);
      expect(find.byType(DeviceScreen), findsNothing);
    });

    testWidgets('GivenConflicts_WhenCountTapped_ThenConflictsOpened (UC-59, '
        'FR-SY-11)', (tester) async {
      final replica = ReplicaRig().replica;
      final entry = replica.write(route: '/api/goals');
      replica.pending.remove(entry);
      replica.conflictList.add(
        FakeConflict(
          entry: entry,
          status: 422,
          code: null,
          message: 'A goal needs a name.',
          dependsOn: null,
        ),
      );
      final (_, router) = await pumpApp(
        tester,
        session: _owner,
        at: Routes.settings,
        extra: [
          instanceConfigProvider.overrideWith(() => CopyInstance('owner')),
          syncControllerProvider.overrideWith(
            () => FakeSync(const SyncStatus(SyncPhase.synced, conflicts: 1)),
          ),
          replicaRepositoryProvider.overrideWithValue(replica),
        ],
      );

      await tester.tap(find.byKey(const Key('localCopy.conflicts')));
      await tester.pumpAndSettle();

      expect(find.byType(ConflictsScreen), findsOneWidget);
      expect(
        router.routerDelegate.currentConfiguration.last.matchedLocation,
        Routes.settingsDeviceConflicts,
      );
      expect(find.text('Added a goal'), findsOneWidget);
      // Inside the shell: the status line stays over it.
      expect(find.byKey(const Key('localCopy.statusLine')), findsOneWidget);
    });

    testWidgets('GivenConflictsKeptTheCopy_WhenSeeConflictsTapped_Then'
        'ConflictsOpened (UC-56 AF-02)', (tester) async {
      final (_, router) = await pumpApp(
        tester,
        session: _owner,
        at: Routes.settingsDevice,
        extra: [
          instanceConfigProvider.overrideWith(() => CopyInstance('owner')),
          syncControllerProvider.overrideWith(
            () => FakeSync(const SyncStatus(SyncPhase.synced, conflicts: 1)),
          ),
          replicaRepositoryProvider.overrideWithValue(ReplicaRig().replica),
          turnOffControllerProvider.overrideWith(
            () => FakeTurnOff(const TurnOffConflicts(1)),
          ),
        ],
      );

      await tester.tap(find.byKey(const Key('localCopy.turnOff.seeConflicts')));
      await tester.pumpAndSettle();

      expect(find.byType(ConflictsScreen), findsOneWidget);
      expect(
        router.routerDelegate.currentConfiguration.last.matchedLocation,
        Routes.settingsDeviceConflicts,
      );
    });

    testWidgets('GivenAdministrator_WhenConflictsOpened_ThenSentHome', (
      tester,
    ) async {
      final (_, router) = await pumpApp(
        tester,
        session: _admin,
        at: Routes.settingsDeviceConflicts,
      );

      expect(locationOf(router), Routes.admin);
      expect(find.byType(ConflictsScreen), findsNothing);
    });

    testWidgets('GivenNoCopy_WhenShellShown_ThenNoStatusLine (FR-SY-11)', (
      tester,
    ) async {
      await pumpApp(tester, session: _owner, at: Routes.settings);

      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byKey(const Key('localCopy.statusLine')), findsNothing);
    });

    testWidgets('GivenCopyHeld_WhenShellShown_ThenStatusLineOverTheScreens '
        '(FR-SY-11)', (tester) async {
      await pumpApp(
        tester,
        session: _owner,
        at: Routes.settings,
        extra: [
          instanceConfigProvider.overrideWith(() => CopyInstance('owner')),
          syncControllerProvider.overrideWith(
            () => FakeSync(const SyncStatus(SyncPhase.synced)),
          ),
        ],
      );

      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byKey(const Key('localCopy.statusLine')), findsOneWidget);
      expect(find.text('Synced'), findsOneWidget);
    });
  });

  group('The destination a location is in', () {
    test('Given a screen under a destination '
        'When its destination is looked up '
        'Then the destination is selected', () {
      final index = selectedIndexOf(
        ownerDestinations,
        Routes.statementOf(creditCardId: '7', statementId: '3'),
      );

      expect(ownerDestinations[index!].route, Routes.creditCards);
    });

    test('Given any address but the overview '
        'When its destination is looked up '
        'Then the overview is not selected', () {
      final index = selectedIndexOf(ownerDestinations, '/nowhere');

      expect(index, isNull);
      expect(
        ownerDestinations[selectedIndexOf(ownerDestinations, Routes.home)!]
            .route,
        Routes.home,
      );
    });
  });

  group('Leaving a page opened with a token (#157)', () {
    // docker/nginx.conf serves these pages with `Referrer-Policy: no-referrer`,
    // and the policy stays with the document. On the web, every way out of
    // them loads a new document so the next page gets the default policy that
    // Google sign-in needs; elsewhere there is no document and the router goes.
    const reset = '${Routes.passwordReset}?token=tok';
    const verify = '${Routes.verifyEmail}?token=tok';

    Future<void> submitReset(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('reset.password')), 'secret');
      await tester.enterText(
        find.byKey(const Key('reset.confirmation')),
        'secret',
      );
      await tester.tap(find.byKey(const Key('reset.submit')));
      await tester.pumpAndSettle();
    }

    FakeRecovery confirmed() => FakeRecovery(
      onVerify: (_, _) => const Success(VerifyEmailConfirmed('Verified.')),
    );

    FakeRecovery refused() => FakeRecovery(
      onVerify: (_, _) => const Failure(
        message: 'That link is no longer valid.',
        kind: FailureKind.invalidInput,
      ),
    );

    testWidgets('Given a password reset link opened in a browser '
        'When the reset succeeds '
        'Then sign-in is loaded as a new document, and the router stays', (
      tester,
    ) async {
      final document = FakeDocumentNavigator();
      final (_, router) = await pumpApp(
        tester,
        openedAt: reset,
        recovery: FakeRecovery(onReset: (_, _) => const Success('Updated.')),
        document: document,
      );
      expect(document.loaded, isEmpty);
      // No other way out: nothing to go back to inside the application.
      expect(find.byType(BackButton), findsNothing);

      await submitReset(tester);

      expect(document.loaded, [Routes.signIn]);
      expect(locationOf(router), reset);
    });

    testWidgets('Given a password reset link opened in a browser '
        'When the reset has succeeded and the new page is still loading '
        'Then the form is held, and another attempt sends nothing', (
      tester,
    ) async {
      final document = FakeDocumentNavigator();
      final recovery = FakeRecovery(
        onReset: (_, _) => const Success('Updated.'),
      );
      await pumpApp(
        tester,
        openedAt: reset,
        recovery: recovery,
        document: document,
      );

      await submitReset(tester);
      expect(recovery.resets, hasLength(1));

      final button = tester.widget<FilledButton>(
        find.byKey(const Key('reset.submit')),
      );
      expect(button.onPressed, isNull);
      for (final key in ['reset.password', 'reset.confirmation']) {
        expect(tester.widget<TextField>(find.byKey(Key(key))).enabled, false);
      }

      await tester.tap(find.byKey(const Key('reset.submit')));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(recovery.resets, hasLength(1));
      expect(document.loaded, [Routes.signIn]);
    });

    testWidgets('Given a password reset link opened in a browser '
        'When the reset is refused '
        'Then no new document is loaded', (tester) async {
      final document = FakeDocumentNavigator();
      await pumpApp(
        tester,
        openedAt: reset,
        recovery: FakeRecovery(
          onReset: (_, _) => const Failure(
            message: 'That reset link has expired.',
            kind: FailureKind.notFound,
          ),
        ),
        document: document,
      );

      await submitReset(tester);

      expect(document.loaded, isEmpty);
    });

    testWidgets('Given a password reset link opened outside a browser '
        'When the reset succeeds '
        'Then the router goes to sign-in', (tester) async {
      final (_, router) = await pumpApp(
        tester,
        openedAt: reset,
        recovery: FakeRecovery(onReset: (_, _) => const Success('Updated.')),
      );

      await submitReset(tester);

      expect(locationOf(router), Routes.signIn);
    });

    testWidgets('Given a verification link opened in a browser '
        'When the address is confirmed and "Sign in" is tapped '
        'Then sign-in is loaded as a new document, and only on the tap', (
      tester,
    ) async {
      final document = FakeDocumentNavigator();
      final recovery = confirmed();
      final (_, router) = await pumpApp(
        tester,
        openedAt: verify,
        recovery: recovery,
        document: document,
      );
      // The link was acted on by itself; leaving waits for the user.
      expect(recovery.verified, ['tok']);
      expect(document.loaded, isEmpty);
      expect(find.byType(BackButton), findsNothing);

      await tester.tap(find.byKey(const Key('verify.signIn')));
      await tester.pumpAndSettle();

      expect(document.loaded, [Routes.signIn]);
      expect(locationOf(router), verify);
    });

    for (final (key, destination) in [
      ('verify.signIn', Routes.signIn),
      ('verify.signUp', Routes.signUp),
    ]) {
      testWidgets('Given a refused verification link opened in a browser '
          'When "$key" is tapped '
          'Then $destination is loaded as a new document', (tester) async {
        final document = FakeDocumentNavigator();
        final (_, router) = await pumpApp(
          tester,
          openedAt: verify,
          recovery: refused(),
          document: document,
        );
        expect(document.loaded, isEmpty);

        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();

        expect(document.loaded, [destination]);
        expect(locationOf(router), verify);
      });

      testWidgets('Given a refused verification link opened outside a browser '
          'When "$key" is tapped '
          'Then the router goes to $destination', (tester) async {
        final (_, router) = await pumpApp(
          tester,
          openedAt: verify,
          recovery: refused(),
        );

        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();

        expect(locationOf(router), destination);
      });
    }

    testWidgets('Given a verification link opened outside a browser '
        'When the address is confirmed and "Sign in" is tapped '
        'Then the router goes to sign-in', (tester) async {
      final (_, router) = await pumpApp(
        tester,
        openedAt: verify,
        recovery: confirmed(),
      );

      await tester.tap(find.byKey(const Key('verify.signIn')));
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.signIn);
    });
  });

  group('Local-account and two-factor screens are routed (#110)', () {
    const localOwner = SignedIn(
      role: Role.accountOwner,
      mode: AppMode.local,
      subjectReference: 'local-1',
    );

    testWidgets('Given local mode and no session '
        'When the application opens '
        'Then it offers the local account, not the connected sign-in '
        '(UC-07)', (tester) async {
      final (_, router) = await pumpApp(tester, offline: true);

      expect(locationOf(router), startsWith(Routes.localSignIn));
      expect(find.byType(LocalSignInScreen), findsOneWidget);
      expect(find.byType(SignInScreen), findsNothing);
    });

    testWidgets('Given no local account on this installation '
        'When the local sign-in opens '
        'Then creation is offered instead of the form (UC-07 AF-04)', (
      tester,
    ) async {
      await pumpApp(
        tester,
        offline: true,
        localAccounts: FakeLocalAccounts(existence: const Success(false)),
      );

      expect(find.byKey(const Key('localSignIn.name')), findsNothing);
      await tester.tap(find.byKey(const Key('localSignIn.create')));
      await tester.pumpAndSettle();

      // Pushed over the sign-in, so going back returns to it.
      expect(find.byType(CreateLocalAccountScreen), findsOneWidget);
      expect(find.byType(BackButton), findsOneWidget);
    });

    testWidgets('Given local mode and the local sign-in '
        'When "Use a server instead" is chosen and an instance is connected '
        'Then setup opens, the instance is used, and the next start is '
        'self-hosted', (tester) async {
      final preferences = InMemoryPreferencesStore();
      final (container, router) = await pumpApp(
        tester,
        offline: true,
        localAccounts: FakeLocalAccounts(),
        preferences: preferences,
        instanceProbe: _Probe(),
      );

      await tester.tap(find.byKey(const Key('localSignIn.useServer')));
      await tester.pumpAndSettle();
      expect(find.byType(SetupScreen), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('setup.address')),
        'https://fortuna.example',
      );
      await tester.tap(find.byKey(const Key('setup.connect')));
      await tester.pumpAndSettle();

      expect(container.read(instanceConfigProvider).mode, AppMode.selfHosted);
      expect(locationOf(router), startsWith(Routes.signIn));
      expect(await preferences.read(PreferenceKey.instanceMode), isNull);

      final restarted = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: '',
              googleClientId: '',
              transport: Transport.http,
              databasePath: '',
            ),
          ),
          preferencesStoreProvider.overrideWithValue(preferences),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
        ],
      );
      addTearDown(restarted.dispose);
      await restarted.read(instanceConfigProvider.notifier).restore();
      expect(restarted.read(instanceConfigProvider).mode, AppMode.selfHosted);
    });

    testWidgets('Given local mode '
        'When the user goes to setup and back to this device twice, then '
        'chooses an instance '
        'Then every round trip completes', (tester) async {
      final (container, router) = await pumpApp(
        tester,
        offline: true,
        localAccounts: FakeLocalAccounts(),
        instanceProbe: _Probe(),
      );

      for (var round = 0; round < 2; round++) {
        await tester.tap(find.byKey(const Key('localSignIn.useServer')));
        await tester.pumpAndSettle();
        expect(locationOf(router), Routes.setup, reason: 'round $round');

        await tester.tap(find.byKey(const Key('setup.offline')));
        await tester.pumpAndSettle();
        expect(
          locationOf(router),
          startsWith(Routes.localSignIn),
          reason: 'round $round',
        );
      }

      await tester.tap(find.byKey(const Key('localSignIn.useServer')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('setup.address')),
        'https://fortuna.example',
      );
      await tester.tap(find.byKey(const Key('setup.connect')));
      await tester.pumpAndSettle();

      expect(container.read(instanceConfigProvider).mode, AppMode.selfHosted);
      expect(locationOf(router), startsWith(Routes.signIn));
    });

    testWidgets('Given a server sign-in on an installation whose core loads '
        'When "Use this device only" is chosen '
        'Then the local sign-in opens and the next start is local', (
      tester,
    ) async {
      final preferences = InMemoryPreferencesStore();
      final (container, router) = await pumpApp(
        tester,
        localAccounts: FakeLocalAccounts(),
        preferences: preferences,
        core: CoreLibraryAvailability.available,
      );
      expect(find.byType(SignInScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('signIn.useThisDevice')));
      await tester.pumpAndSettle();

      expect(find.byType(LocalSignInScreen), findsOneWidget);
      expect(locationOf(router), startsWith(Routes.localSignIn));
      expect(container.read(instanceConfigProvider).mode, AppMode.local);
      expect(await preferences.read(PreferenceKey.instanceMode), 'local');

      // The same build, started again: the build's instance does not win
      // over the mode the user chose.
      final restarted = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: 'https://fortuna.example',
              googleClientId: '',
              transport: Transport.http,
              databasePath: '',
            ),
          ),
          preferencesStoreProvider.overrideWithValue(preferences),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
        ],
      );
      addTearDown(restarted.dispose);
      await restarted.read(instanceConfigProvider.notifier).restore();
      expect(restarted.read(instanceConfigProvider).mode, AppMode.local);
    });

    testWidgets('GivenThisDeviceHoldsACopy_WhenTheSignInOpens_ThenUseThis'
        'DeviceOnlyIsNotOffered (I4, A73)', (tester) async {
      await pumpApp(
        tester,
        core: CoreLibraryAvailability.available,
        extra: [instanceConfigProvider.overrideWith(CopyInstance.new)],
      );

      expect(find.byType(SignInScreen), findsOneWidget);
      expect(find.byKey(const Key('signIn.useThisDevice')), findsNothing);
    });

    for (final core in [
      CoreLibraryAvailability.absent,
      CoreLibraryAvailability.failedToLoad,
      CoreLibraryAvailability.unsupportedPlatform,
    ]) {
      testWidgets('Given a server sign-in where the core is ${core.name} '
          'When the sign-in opens '
          'Then "Use this device only" is not offered', (tester) async {
        await pumpApp(tester, core: core);

        expect(find.byType(SignInScreen), findsOneWidget);
        expect(find.byKey(const Key('signIn.useThisDevice')), findsNothing);
      });
    }

    testWidgets('Given no local account '
        'When the creation screen offers "Use a server instead" '
        'Then it opens setup', (tester) async {
      await pumpApp(
        tester,
        offline: true,
        localAccounts: FakeLocalAccounts(existence: const Success(false)),
      );
      await tester.tap(find.byKey(const Key('localSignIn.create')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('localAccount.useServer')));
      await tester.pumpAndSettle();

      expect(find.byType(SetupScreen), findsOneWidget);
    });

    testWidgets('Given a local account on this installation '
        'When the local sign-in opens '
        'Then it is the form alone, with no offer to create another', (
      tester,
    ) async {
      await pumpApp(tester, offline: true, localAccounts: FakeLocalAccounts());

      expect(find.byKey(const Key('localSignIn.name')), findsOneWidget);
      expect(find.byKey(const Key('localSignIn.createAccount')), findsNothing);
      expect(find.byKey(const Key('localSignIn.create')), findsNothing);
    });

    testWidgets('Given a core that cannot say whether an account exists '
        'When the local sign-in opens '
        'Then both the form and creation are offered (#110)', (tester) async {
      await pumpApp(
        tester,
        offline: true,
        localAccounts: FakeLocalAccounts(
          existence: const Failure(
            message: 'Not available offline.',
            kind: FailureKind.unavailableOffline,
          ),
        ),
      );

      expect(find.byKey(const Key('localSignIn.name')), findsOneWidget);
      expect(
        find.byKey(const Key('localSignIn.createAccount')),
        findsOneWidget,
      );
    });

    testWidgets('Given no local account '
        'When the user creates one and keeps the codes '
        'Then the sign-in that follows is the form (UC-06 step 7)', (
      tester,
    ) async {
      final accounts = FakeLocalAccounts(
        existence: const Success(false),
        onCreate: () => const Success(
          CreatedLocalAccount(
            displayName: 'Local User',
            recoveryCodes: ['AAAA-1111'],
          ),
        ),
      );
      await pumpApp(tester, offline: true, localAccounts: accounts);

      await tester.tap(find.byKey(const Key('localSignIn.create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('localAccount.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('localAccount.secret')),
        'a-long-enough-secret',
      );
      await tester.tap(find.byKey(const Key('localAccount.create')));
      await tester.pumpAndSettle();
      accounts.existence = const Success(true);
      await tester.tap(find.byKey(const Key('localAccount.kept')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('localAccount.continue')));
      await tester.pumpAndSettle();

      expect(find.byType(LocalSignInScreen), findsOneWidget);
      expect(find.byKey(const Key('localSignIn.name')), findsOneWidget);
    });

    testWidgets('Given the local sign-in '
        'When the user recovers with a code '
        'Then what recovery cost stays on screen after it signs them in, '
        'and finishing opens the overview (UC-08)', (tester) async {
      final (container, router) = await pumpApp(
        tester,
        offline: true,
        localAccounts: FakeLocalAccounts(onRecover: (_, _, _) => recovered()),
      );

      await tester.tap(find.byKey(const Key('localSignIn.forgot')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('localSignIn.resetRecover')));
      await tester.pumpAndSettle();
      expect(find.byType(LocalRecoveryScreen), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('recovery.name')),
        'Local User',
      );
      await tester.enterText(
        find.byKey(const Key('recovery.code')),
        'AAAA-1111',
      );
      await tester.enterText(
        find.byKey(const Key('recovery.secret')),
        'new-secret',
      );
      await tester.tap(find.byKey(const Key('recovery.submit')));
      await tester.pumpAndSettle();

      expect(container.read(sessionProvider), isA<SignedIn>());
      // Signed in, and still on the screen that says what recovery cost.
      expect(find.byKey(const Key('recovery.spent')), findsOneWidget);
      expect(locationOf(router), Routes.localRecovery);

      await tester.tap(find.byKey(const Key('recovery.decline')));
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.home);
      expect(find.byType(ProjectionsScreen), findsOneWidget);
    });

    testWidgets('Given the recovery form '
        'When the user goes back '
        'Then the local sign-in opens again', (tester) async {
      await pumpApp(tester, offline: true, at: Routes.localRecovery);
      expect(find.byType(LocalRecoveryScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('recovery.back')));
      await tester.pumpAndSettle();

      expect(find.byType(LocalSignInScreen), findsOneWidget);
    });

    testWidgets('Given a connected instance '
        'When the local-account creation address is opened '
        'Then the connected sign-in opens instead', (tester) async {
      final (_, router) = await pumpApp(tester, at: Routes.createLocalAccount);

      expect(locationOf(router), Routes.signIn);
      expect(find.byType(SignInScreen), findsOneWidget);
    });

    testWidgets('Given a signed-in owner of a connected instance '
        'When they choose two-factor authentication in settings '
        'Then its management opens (UC-10)', (tester) async {
      await pumpApp(
        tester,
        session: _owner,
        at: Routes.settings,
        twoFactor: FakeTwoFactor(
          onStatus: () => const Success(
            TwoFactorStatus(
              isActive: false,
              appEnabled: false,
              emailEnabled: false,
              remainingRecoveryCodes: 0,
            ),
          ),
        ),
      );

      final tile = find.byKey(const Key('settings.twoFactor'));
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(find.byType(TwoFactorScreen), findsOneWidget);
    });

    testWidgets('Given an administrator '
        'When settings open '
        'Then two-factor authentication is not offered: it is the owner\'s '
        '(UC-10)', (tester) async {
      await pumpApp(tester, session: _admin, at: Routes.settings);

      expect(find.byKey(const Key('settings.twoFactor')), findsNothing);
    });

    testWidgets('Given a local account offline '
        'When settings open '
        'Then two-factor authentication is not offered', (tester) async {
      await pumpApp(
        tester,
        offline: true,
        session: localOwner,
        at: Routes.settings,
      );

      expect(find.byKey(const Key('settings.twoFactor')), findsNothing);
    });
  });
  group('UC-04 two-factor challenge', () {
    testWidgets('Given an account with a second factor heading for settings '
        'When the password is accepted with a challenge and the code is '
        'entered '
        'Then the challenge screen comes between, and the user lands where '
        'they were going (main flow)', (tester) async {
      final credentials =
          FakeCredentials(
              (_, _) => Success(
                SignInChallenged(
                  challengeToken: 'challenge-token',
                  methods: const ['app'],
                  expiresAt: DateTime.now().add(const Duration(minutes: 5)),
                ),
              ),
            )
            ..verifyAnswer = () =>
                Success(SignInGranted(token: tokenFor(), emailVerified: true));
      final (_, router) = await pumpApp(
        tester,
        at: Routes.settings,
        credentials: credentials,
      );

      await tester.enterText(
        find.byKey(const Key('signIn.email')),
        'someone@example.com',
      );
      await tester.enterText(find.byKey(const Key('signIn.password')), 'pw');
      await tester.tap(find.byKey(const Key('signIn.submit')));
      await tester.pumpAndSettle();

      expect(Uri.parse(locationOf(router)).path, Routes.twoFactor);
      expect(find.byKey(const Key('twoFactorChallenge.code')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('twoFactorChallenge.code')),
        '123456',
      );
      await tester.tap(find.byKey(const Key('twoFactorChallenge.submit')));
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.settings);
      expect(credentials.verified.single.code, '123456');
    });
  });
  group('UC-23 recurring commitments', () {
    testWidgets('Given an owner in a wide window '
        'When they choose Recurring '
        'Then the rules screen opens', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (_, router) = await pumpApp(
        tester,
        session: _owner,
        at: Routes.accounts,
      );

      await tester.tap(find.text('Recurring'));
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.recurring);
      expect(find.byType(RecurringScreen), findsOneWidget);
    });
  });

  group("Moneta's return pages (FR-BL-07)", () {
    testWidgets('Given a signed-in browser whose account is offered the move '
        'up When Moneta returns it to /billing/subscribed Then the return '
        'page shows and the core is not opened', (tester) async {
      final billing = FakeBilling()
        ..status = const Success(
          SubscriptionStatus(
            admitsServer: true,
            holdsData: false,
            cancelsAtPeriodEnd: false,
            connections: 0,
            attachmentBytes: 0,
          ),
        );
      final core = FakeCore([]);

      final (_, router) = await pumpApp(
        tester,
        session: const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.connected,
          subjectReference: serverSubject,
        ),
        at: Routes.billingSubscribed,
        core: CoreLibraryAvailability.available,
        extra: [
          billingRepositoryProvider.overrideWithValue(billing),
          localCoreSessionOpenerProvider.overrideWithValue(core.open),
        ],
      );

      expect(locationOf(router), Routes.billingSubscribed);
      expect(
        tester.widget<Text>(find.byKey(const Key('billing.return.text'))).data,
        'Payment received. Go back to Fortuna to continue.',
      );
      expect(find.byKey(const Key('billing.move.offer')), findsNothing);
      expect(core.opens, 0, reason: 'the first tab keeps the core');
      expect(billing.reads, 0, reason: 'a return page reads nothing');

      // The tab that subscribed is offered the move up as before.
      router.go(Routes.home);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billing.move.moveUp')), findsOneWidget);
    });
  });

  group('A move up whose end is unknown (FR-BL-14)', () {
    testWidgets('Given a pending import whose job cannot be read '
        'When Settings and then Plans are opened '
        'Then both show, under the notice', (tester) async {
      final preferences = InMemoryPreferencesStore();
      await rememberPendingDataImport(
        preferences,
        'https://fortuna.example',
        serverSubject,
        'job-1',
      );
      final billing = _EndedBilling()
        ..status = const Failure(
          message: 'Your plan does not include the server.',
          kind: FailureKind.paymentRequired,
        );
      final imports = FakeServerImports([])
        ..job = const Failure(
          message: 'Your plan does not include the server.',
          kind: FailureKind.paymentRequired,
        );

      final (_, router) = await pumpApp(
        tester,
        session: const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.connected,
          subjectReference: serverSubject,
        ),
        at: Routes.settings,
        preferences: preferences,
        core: CoreLibraryAvailability.available,
        extra: [
          billingRepositoryProvider.overrideWithValue(billing),
          dataImportRepositoryProvider.overrideWithValue(imports),
        ],
      );

      expect(find.byKey(const Key('billing.move.pendingNotice')), findsOne);
      expect(locationOf(router), Routes.settings);
      expect(find.byType(SettingsScreen), findsOneWidget);

      router.go(Routes.plans);
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.plans);
      expect(find.byType(PlansScreen), findsOneWidget);
      expect(find.byKey(const Key('billing.move.pendingNotice')), findsOne);
      expect(find.byKey(const Key('billing.move.offer')), findsNothing);
    });
  });
}

/// A subscription that has ended: the offer cannot be read either here.
class _EndedBilling extends FakeBilling {
  @override
  Future<Result<ServerOffer>> offer() async => const Failure(
    message: 'The server could not be reached.',
    kind: FailureKind.unreachable,
  );
}
