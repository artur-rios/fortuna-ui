import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/setup/data/instance_probe.dart';
import 'package:fortuna_ui/features/setup/state/setup_controller.dart';
import 'package:fortuna_ui/features/setup/ui/setup_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/copy_instance.dart';

class FakeProbe implements InstanceProbe {
  FakeProbe(this.answer);

  Result<InstanceIdentity> Function(String address) answer;
  final List<String> probed = [];

  @override
  Future<Result<InstanceIdentity>> probe(String address) async {
    probed.add(address);
    return answer(address);
  }
}

/// Answers the browser's storage questions from memory, and records the
/// request.
class FakeStorageSafety implements StorageSafety {
  FakeStorageSafety({this.grants = false, this.throws = false});

  final bool grants;

  /// Whether the request fails, as a browser without the Storage API does.
  final bool throws;
  var requested = 0;

  @override
  Future<bool> requestPersistentStorage() async {
    requested++;
    if (throws) throw StateError('navigator.storage is not available');
    return grants;
  }

  @override
  Future<bool> isStoragePersistent() async => grants;

  @override
  Future<({int usage, int quota})?> storageEstimate() async => null;
}

Result<InstanceIdentity> reachable({String? version = 'v1'}) =>
    Success(InstanceIdentity(contractVersion: version, service: 'Fortuna API'));

Future<void> pumpSetup(
  WidgetTester tester, {
  required FakeProbe probe,
  CoreLibraryAvailability core = CoreLibraryAvailability.unsupportedPlatform,
  PreferencesStore? preferences,
  bool isWeb = false,
  String apiBaseUrl = '',
  bool paymentsEnabled = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(
          AppConfig(
            apiBaseUrl: apiBaseUrl,
            googleClientId: '',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
        preferencesStoreProvider.overrideWithValue(
          preferences ?? InMemoryPreferencesStore(),
        ),
        coreLibraryProbeProvider.overrideWithValue(FixedCoreLibraryProbe(core)),
        instanceProbeProvider.overrideWithValue(probe),
        isWebProvider.overrideWithValue(isWeb),
        offerProvider.overrideWith(
          (ref) =>
              ServerOffer(paymentsEnabled: paymentsEnabled, plans: const []),
        ),
      ],
      child: const MaterialApp(home: SetupScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('SetupScreen', () {
    testWidgets('GivenThisDeviceHoldsACopy_WhenSetupIsShown_ThenLocalMode'
        'IsNotOffered (I4, A73)', (tester) async {
      final container = ProviderContainer(
        overrides: [
          instanceConfigProvider.overrideWith(CopyInstance.new),
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          instanceProbeProvider.overrideWithValue(
            FakeProbe((_) => reachable()),
          ),
          offerProvider.overrideWith(
            (ref) => const ServerOffer(paymentsEnabled: false, plans: []),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('setup.offline')), findsNothing);
      expect(find.byKey(const Key('setup.connect')), findsOneWidget);

      // Asked anyway, it changes nothing.
      await container.read(setupControllerProvider.notifier).useLocalMode();
      expect(container.read(instanceConfigProvider).holdsLocalCopy, isTrue);
      expect(
        container.read(setupControllerProvider),
        isNot(isA<SetupComplete>()),
      );
    });

    testWidgets('Given a default instance that takes payments '
        'When setup is shown '
        'Then See plans is offered (UC-49)', (tester) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        apiBaseUrl: 'https://fortuna.example',
        paymentsEnabled: true,
      );

      expect(find.byKey(const Key('setup.plans')), findsOneWidget);
      expect(find.text('See plans'), findsOneWidget);
    });

    testWidgets('Given a default instance with payments off '
        'When setup is shown '
        'Then See plans is not offered (FR-BL-02)', (tester) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        apiBaseUrl: 'https://fortuna.example',
      );

      expect(find.byKey(const Key('setup.plans')), findsNothing);
    });

    testWidgets('Given a build with no default instance '
        'When setup is shown '
        'Then See plans is not offered (UC-49 AF-04)', (tester) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        paymentsEnabled: true,
      );

      expect(find.byKey(const Key('setup.plans')), findsNothing);
    });

    testWidgets('Given the screen is shown '
        'When it settles '
        'Then the address field and the connect action are offered', (
      tester,
    ) async {
      await pumpSetup(tester, probe: FakeProbe((_) => reachable()));

      expect(find.text('Where to keep your data'), findsOneWidget);
      expect(find.byKey(const Key('setup.address')), findsOneWidget);
      expect(find.byKey(const Key('setup.connect')), findsOneWidget);
    });

    testWidgets('Given a malformed address '
        'When connect is pressed '
        'Then the field says so and nothing is probed (UC-01 AF-01)', (
      tester,
    ) async {
      final probe = FakeProbe((_) => reachable());
      await pumpSetup(tester, probe: probe);

      await tester.enterText(
        find.byKey(const Key('setup.address')),
        'fortuna.example',
      );
      await tester.tap(find.byKey(const Key('setup.connect')));
      await tester.pumpAndSettle();

      expect(find.textContaining('including http://'), findsOneWidget);
      expect(probe.probed, isEmpty);
    });

    testWidgets('Given an unreachable instance '
        'When connect is pressed '
        'Then the reason is shown and the user stays on setup (UC-01 AF-02)', (
      tester,
    ) async {
      await pumpSetup(
        tester,
        probe: FakeProbe(
          (_) => const Failure<InstanceIdentity>(
            message: 'The instance could not be reached.',
            kind: FailureKind.unreachable,
          ),
        ),
      );

      await tester.enterText(
        find.byKey(const Key('setup.address')),
        'https://nowhere.example',
      );
      await tester.tap(find.byKey(const Key('setup.connect')));
      await tester.pumpAndSettle();

      expect(find.text('The instance could not be reached.'), findsOneWidget);
      expect(find.byKey(const Key('setup.address')), findsOneWidget);
    });

    testWidgets('Given an instance speaking another contract '
        'When connect is pressed '
        'Then the incompatibility names both versions (UC-01 AF-05)', (
      tester,
    ) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable(version: 'v9')),
      );

      await tester.enterText(
        find.byKey(const Key('setup.address')),
        'https://fortuna.example',
      );
      await tester.tap(find.byKey(const Key('setup.connect')));
      await tester.pumpAndSettle();

      expect(find.textContaining('contract v9'), findsOneWidget);
      expect(find.textContaining('built for v1'), findsOneWidget);
    });

    testWidgets('Given a target that cannot run offline '
        'When the screen is shown '
        'Then the offline option is not offered at all (UC-01 AF-03)', (
      tester,
    ) async {
      for (final core in [
        CoreLibraryAvailability.unsupportedPlatform,
        CoreLibraryAvailability.absent,
      ]) {
        await pumpSetup(
          tester,
          probe: FakeProbe((_) => reachable()),
          core: core,
        );

        expect(
          find.byKey(const Key('setup.offline')),
          findsNothing,
          reason: '$core should not offer offline mode',
        );
      }
    });

    testWidgets('Given an installation whose core loads '
        'When the screen is shown '
        'Then local mode is offered', (tester) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        core: CoreLibraryAvailability.available,
      );

      expect(find.byKey(const Key('setup.offline')), findsOneWidget);
    });

    testWidgets('Given the core loads '
        'When setup is shown '
        'Then "Use this device only" comes first and "Connect to an instance" '
        'second', (tester) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        core: CoreLibraryAvailability.available,
      );

      final local = tester.getTopLeft(find.byKey(const Key('setup.offline')));
      final address = tester.getTopLeft(find.byKey(const Key('setup.address')));
      expect(local.dy, lessThan(address.dy));
      expect(find.text('Use this device only'), findsOneWidget);
      expect(find.text('Connect to an instance'), findsOneWidget);
      expect(
        find.text('Your data stays on this device. No server, no network.'),
        findsOneWidget,
      );
    });

    testWidgets('Given a core library that will not load '
        'When the screen is shown '
        'Then it says so and still offers the connected path (UC-01 AF-04)', (
      tester,
    ) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        core: CoreLibraryAvailability.failedToLoad,
      );

      expect(find.textContaining('could not be loaded'), findsOneWidget);
      // The point of AF-04: the connected paths remain available.
      expect(find.byKey(const Key('setup.connect')), findsOneWidget);
      expect(find.byKey(const Key('setup.offline')), findsNothing);
    });

    testWidgets('Given local mode chosen earlier and a core now reported '
        'absent '
        'When the app starts on setup '
        'Then it says local mode could not start and offers the connected '
        'path', (tester) async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(PreferenceKey.instanceMode, 'local');
      final container = ProviderContainer(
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
            const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
          ),
          instanceProbeProvider.overrideWithValue(
            FakeProbe((_) => reachable()),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(instanceConfigProvider.notifier).restore();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Local mode could not start'), findsOneWidget);
      expect(find.byKey(const Key('setup.connect')), findsOneWidget);
      expect(find.byKey(const Key('setup.offline')), findsNothing);
    });

    testWidgets('Given local mode chosen earlier and a web core that could '
        'not be reached in time '
        'When the app starts on setup '
        'Then it says to check the connection and reload, not that the core '
        'could not be loaded', (tester) async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(PreferenceKey.instanceMode, 'local');
      final container = ProviderContainer(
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
            const FixedCoreLibraryProbe(CoreLibraryAvailability.unreachable),
          ),
          instanceProbeProvider.overrideWithValue(
            FakeProbe((_) => reachable()),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(instanceConfigProvider.notifier).restore();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Local mode could not start: Fortuna could not reach its local core '
          'in time. Check your connection, then reload the page.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('could not be loaded'), findsNothing);
      expect(find.byKey(const Key('setup.connect')), findsOneWidget);
      // Nothing was forgotten: a reload that reaches the core is local again.
      expect(await preferences.read(PreferenceKey.instanceMode), 'local');
    });

    testWidgets('Given a reachable, compatible instance '
        'When connect is pressed '
        'Then the address is persisted and the instance resolves '
        '(UC-01 main flow)', (tester) async {
      final preferences = InMemoryPreferencesStore();
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        preferences: preferences,
      );

      await tester.enterText(
        find.byKey(const Key('setup.address')),
        'https://fortuna.example',
      );
      await tester.tap(find.byKey(const Key('setup.connect')));
      await tester.pumpAndSettle();

      expect(
        await preferences.read(PreferenceKey.instanceAddress),
        'https://fortuna.example',
      );
    });

    testWidgets('Given offline mode is offered '
        'When it is chosen '
        'Then the installation enters local mode', (tester) async {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: '',
              googleClientId: '',
              transport: Transport.http,
              databasePath: '',
            ),
          ),
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
          instanceProbeProvider.overrideWithValue(
            FakeProbe((_) => reachable()),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('setup.offline')));
      await tester.pumpAndSettle();

      expect(container.read(instanceConfigProvider).mode, AppMode.local);
    });
    testWidgets('Given the web with the core '
        'When setup is shown '
        'Then the risk statement is shown under "Use this device only" '
        '(FR-CF-16)', (tester) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        core: CoreLibraryAvailability.available,
        isWeb: true,
      );

      final risk = find.byKey(const Key('setup.webRisk'));
      expect(risk, findsOneWidget);
      expect(
        find.descendant(
          of: risk,
          matching: find.text(
            'On the web, your data stays in this browser only. Clearing this '
            "site's data, or in Safari not opening Fortuna for 7 days, can "
            'delete it. Install Fortuna and save an archive regularly to keep '
            'it safe.',
          ),
        ),
        findsOneWidget,
      );
      final button = tester.getTopLeft(find.byKey(const Key('setup.offline')));
      expect(tester.getTopLeft(risk).dy, greaterThan(button.dy));
    });

    testWidgets('Given a native platform '
        'When setup is shown '
        'Then no risk statement', (tester) async {
      await pumpSetup(
        tester,
        probe: FakeProbe((_) => reachable()),
        core: CoreLibraryAvailability.available,
      );

      expect(find.byKey(const Key('setup.offline')), findsOneWidget);
      expect(find.byKey(const Key('setup.webRisk')), findsNothing);
    });

    testWidgets('Given the web with the core and a browser that refuses '
        'persistent storage '
        'When "Use this device only" is chosen '
        'Then persistent storage is requested and local mode is entered '
        'anyway (FR-CF-13)', (tester) async {
      final storage = FakeStorageSafety();
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: '',
              googleClientId: '',
              transport: Transport.http,
              databasePath: '',
            ),
          ),
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
          instanceProbeProvider.overrideWithValue(
            FakeProbe((_) => reachable()),
          ),
          isWebProvider.overrideWithValue(true),
          storageSafetyProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('setup.offline')));
      await tester.pumpAndSettle();

      expect(storage.requested, 1);
      expect(container.read(instanceConfigProvider).mode, AppMode.local);
    });
  });
}
