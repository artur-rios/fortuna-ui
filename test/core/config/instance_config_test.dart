import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';

class _OrderedStore extends InMemoryPreferencesStore {
  final List<String> calls = [];

  @override
  Future<void> write(PreferenceKey key, String value) {
    calls.add('write ${key.name}');
    return super.write(key, value);
  }

  @override
  Future<void> remove(PreferenceKey key) {
    calls.add('remove ${key.name}');
    return super.remove(key);
  }
}

/// A browser whose persistent-storage prompt stays open: Firefox's, when the
/// user dismisses the panel without answering it.
class _UnansweredStorageSafety implements StorageSafety {
  var requested = 0;

  @override
  Future<bool> requestPersistentStorage() {
    requested++;
    return Completer<bool>().future;
  }

  @override
  Future<bool> isStoragePersistent() async => false;

  @override
  Future<({int usage, int quota})?> storageEstimate() async => null;
}

void main() {
  group('InstanceConfigController.isWellFormedAddress', () {
    test('Given a well-formed http or https address '
        'When it is validated '
        'Then it is accepted', () {
      for (final address in [
        'https://fortuna.example',
        'http://localhost:5000',
        'https://fortuna.example:8443/api',
      ]) {
        expect(
          InstanceConfigController.isWellFormedAddress(address),
          isTrue,
          reason: '$address should be accepted',
        );
      }
    });

    test(
      'Given a malformed address '
      'When it is validated '
      'Then it is rejected before any request is attempted (UC-01 AF-01)',
      () {
        for (final address in [
          '',
          '   ',
          'fortuna.example',
          'ftp://fortuna.example',
          'https://',
          'not a url',
        ]) {
          expect(
            InstanceConfigController.isWellFormedAddress(address),
            isFalse,
            reason: '"$address" should be rejected',
          );
        }
      },
    );
  });

  group('InstanceConfig', () {
    test('Given a connected instance with an address '
        'When it is asked whether it is resolved '
        'Then it is', () {
      const config = InstanceConfig(
        address: 'https://fortuna.example',
        mode: AppMode.connected,
        coreLibrary: CoreLibraryAvailability.absent,
      );

      expect(config.isResolved, isTrue);
    });

    test('Given a connected instance with no address '
        'When it is asked whether it is resolved '
        'Then it is not, and the user is sent to setup', () {
      const config = InstanceConfig(
        address: '',
        mode: AppMode.connected,
        coreLibrary: CoreLibraryAvailability.absent,
      );

      expect(config.isResolved, isFalse);
    });

    test(
      'Given local mode '
      'When it is asked whether it is resolved '
      'Then it is, despite having no address — there is nothing to address',
      () {
        const config = InstanceConfig(
          address: '',
          mode: AppMode.local,
          coreLibrary: CoreLibraryAvailability.available,
        );

        expect(config.isResolved, isTrue);
      },
    );

    test('Given a resolved instance '
        'When only one of its fields is replaced '
        'Then the others are kept, the core library included', () {
      const config = InstanceConfig(
        address: 'https://fortuna.example',
        mode: AppMode.connected,
        coreLibrary: CoreLibraryAvailability.failedToLoad,
      );

      final moved = config.copyWith(address: 'https://mine.example');
      final remoded = config.copyWith(mode: AppMode.selfHosted);

      expect(
        (moved.address, moved.mode, moved.coreLibrary),
        (
          'https://mine.example',
          AppMode.connected,
          CoreLibraryAvailability.failedToLoad,
        ),
      );
      expect(
        (remoded.address, remoded.mode, remoded.coreLibrary),
        (
          'https://fortuna.example',
          AppMode.selfHosted,
          CoreLibraryAvailability.failedToLoad,
        ),
      );
    });
  });

  group('InstanceConfigController.restore', () {
    const http = AppConfig(
      apiBaseUrl: '',
      googleClientId: '',
      transport: Transport.http,
      databasePath: '',
    );

    const withBuildAddress = AppConfig(
      apiBaseUrl: 'https://build.example',
      googleClientId: '',
      transport: Transport.http,
      databasePath: '',
    );

    ProviderContainer containerFor(
      CoreLibraryAvailability core,
      InMemoryPreferencesStore preferences, {
      AppConfig config = http,
    }) {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(config),
          preferencesStoreProvider.overrideWithValue(preferences),
          coreLibraryProbeProvider.overrideWithValue(
            FixedCoreLibraryProbe(core),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('Given a new installation where the core loads '
        'When the app starts '
        'Then it starts in local mode', () async {
      final container = containerFor(
        CoreLibraryAvailability.available,
        InMemoryPreferencesStore(),
      );

      await container.read(instanceConfigProvider.notifier).restore();

      final instance = container.read(instanceConfigProvider);
      expect(instance.mode, AppMode.local);
      expect(instance.isResolved, isTrue);
    });

    test('Given a stored instance address '
        'When the app starts '
        'Then it stays self-hosted even though the core loads', () async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(
        PreferenceKey.instanceAddress,
        'https://fortuna.example',
      );
      final container = containerFor(
        CoreLibraryAvailability.available,
        preferences,
      );

      await container.read(instanceConfigProvider.notifier).restore();

      final instance = container.read(instanceConfigProvider);
      expect(instance.mode, AppMode.selfHosted);
      expect(instance.address, 'https://fortuna.example');
    });

    test('Given a build naming a default instance and a core that loads '
        'When the app starts '
        'Then it is connected to the build\'s instance', () async {
      final container = containerFor(
        CoreLibraryAvailability.available,
        InMemoryPreferencesStore(),
        config: withBuildAddress,
      );

      await container.read(instanceConfigProvider.notifier).restore();

      final instance = container.read(instanceConfigProvider);
      expect(instance.mode, AppMode.connected);
      expect(instance.address, 'https://build.example');
    });

    test('Given a build address and a stored local mode whose core no '
        'longer loads '
        'When the app starts '
        'Then it shows setup with the failure notice, not the build\'s '
        'instance', () async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(PreferenceKey.instanceMode, 'local');
      final container = containerFor(
        CoreLibraryAvailability.failedToLoad,
        preferences,
        config: withBuildAddress,
      );

      await container.read(instanceConfigProvider.notifier).restore();

      final instance = container.read(instanceConfigProvider);
      expect(instance.mode, isNot(AppMode.local));
      expect(instance.offlineFailed, isTrue);
      expect(instance.isResolved, isFalse);
    });

    test(
      'Given local mode chosen earlier '
      'When an instance is chosen '
      'Then the stored local mode is removed before the address is written',
      () async {
        final preferences = _OrderedStore();
        final container = ProviderContainer(
          overrides: [
            appConfigProvider.overrideWithValue(http),
            preferencesStoreProvider.overrideWithValue(preferences),
            coreLibraryProbeProvider.overrideWithValue(
              const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(instanceConfigProvider.notifier)
            .useInstance('https://fortuna.example');

        expect(preferences.calls, [
          'remove instanceMode',
          'write instanceAddress',
        ]);
      },
    );

    test('Given local mode chosen earlier '
        'When the app restarts '
        'Then it starts in local mode', () async {
      final preferences = InMemoryPreferencesStore();
      final first = containerFor(
        CoreLibraryAvailability.available,
        preferences,
      );
      await first
          .read(instanceConfigProvider.notifier)
          .useInstance('https://fortuna.example');
      expect(
        await first.read(instanceConfigProvider.notifier).useLocalMode(),
        isTrue,
      );

      final second = containerFor(
        CoreLibraryAvailability.available,
        preferences,
      );
      await second.read(instanceConfigProvider.notifier).restore();

      expect(second.read(instanceConfigProvider).mode, AppMode.local);
    });

    test('Given a local mode chosen earlier and a core that no longer loads '
        'When the app starts '
        'Then it shows setup with the failure notice', () async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(PreferenceKey.instanceMode, 'local');
      final container = containerFor(
        CoreLibraryAvailability.failedToLoad,
        preferences,
      );

      await container.read(instanceConfigProvider.notifier).restore();

      final instance = container.read(instanceConfigProvider);
      expect(instance.mode, isNot(AppMode.local));
      expect(instance.offlineFailed, isTrue);
      expect(instance.isResolved, isFalse);
    });

    test('Given a local mode chosen earlier and a core reported absent '
        '(Android, where a failed load is reported so) '
        'When the app starts '
        'Then it shows setup with the failure notice', () async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(PreferenceKey.instanceMode, 'local');
      final container = containerFor(
        CoreLibraryAvailability.absent,
        preferences,
      );

      await container.read(instanceConfigProvider.notifier).restore();

      final instance = container.read(instanceConfigProvider);
      expect(instance.mode, isNot(AppMode.local));
      expect(instance.offlineFailed, isTrue);
      expect(instance.isResolved, isFalse);
    });

    test(
      'Given a web core that could not be reached and no local mode '
      'chosen earlier '
      'When the app starts '
      'Then no failure is reported and the core is reported unreachable',
      () async {
        final container = containerFor(
          CoreLibraryAvailability.unreachable,
          InMemoryPreferencesStore(),
        );

        await container.read(instanceConfigProvider.notifier).restore();

        final instance = container.read(instanceConfigProvider);
        expect(instance.offlineFailed, isFalse);
        expect(instance.offlineUnreachable, isTrue);
        expect(instance.offlineAvailable, isFalse);
      },
    );

    test('Given an absent core and no local mode chosen earlier '
        'When the app starts '
        'Then no failure is reported', () async {
      final container = containerFor(
        CoreLibraryAvailability.absent,
        InMemoryPreferencesStore(),
      );

      await container.read(instanceConfigProvider.notifier).restore();

      expect(container.read(instanceConfigProvider).offlineFailed, isFalse);
    });

    test('Given local mode chosen earlier '
        'When an instance is chosen and the app restarts '
        'Then it starts self-hosted', () async {
      final preferences = InMemoryPreferencesStore();
      final first = containerFor(
        CoreLibraryAvailability.available,
        preferences,
      );
      await first.read(instanceConfigProvider.notifier).useLocalMode();
      await first
          .read(instanceConfigProvider.notifier)
          .useInstance('https://fortuna.example');

      final second = containerFor(
        CoreLibraryAvailability.available,
        preferences,
      );
      await second.read(instanceConfigProvider.notifier).restore();

      expect(second.read(instanceConfigProvider).mode, AppMode.selfHosted);
    });

    test('Given a core that cannot run '
        'When local mode is chosen '
        'Then it is refused and nothing is stored', () async {
      final preferences = InMemoryPreferencesStore();
      final container = containerFor(
        CoreLibraryAvailability.absent,
        preferences,
      );

      final entered = await container
          .read(instanceConfigProvider.notifier)
          .useLocalMode();

      expect(entered, isFalse);
      expect(await preferences.read(PreferenceKey.instanceMode), isNull);
    });

    test('Given the web and a persistent-storage prompt the user never answers '
        'When local mode is chosen '
        'Then local mode is entered without waiting for the answer', () async {
      final preferences = InMemoryPreferencesStore();
      final storage = _UnansweredStorageSafety();
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(http),
          preferencesStoreProvider.overrideWithValue(preferences),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
          isWebProvider.overrideWithValue(true),
          storageSafetyProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final entered = await container
          .read(instanceConfigProvider.notifier)
          .useLocalMode()
          .timeout(const Duration(seconds: 1));

      expect(entered, isTrue);
      expect(storage.requested, 1);
      expect(container.read(instanceConfigProvider).mode, AppMode.local);
      expect(await preferences.read(PreferenceKey.instanceMode), 'local');
    });
  });

  group('preferencesStoreProvider', () {
    test('Given a start-up that forgot to supply the platform store '
        'When the store is asked for '
        'Then it fails loudly rather than silently storing nothing', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        () => container.read(preferencesStoreProvider),
        throwsA(
          isA<Object>().having(
            (error) => error.toString(),
            'error',
            contains('preferencesStoreProvider must be overridden'),
          ),
        ),
      );
    });
  });

  group('AppConfig', () {
    test('Given a build with no API address '
        'When the configuration is read '
        'Then it names no default instance rather than failing', () {
      const config = AppConfig(
        apiBaseUrl: '',
        googleClientId: '',
        transport: Transport.http,
        databasePath: '',
      );

      expect(config.hasDefaultInstance, isFalse);
      expect(config.supportsGoogleSignIn, isFalse);
      expect(config.isOffline, isFalse);
    });

    test('Given a build wired for FFI '
        'When the configuration is read '
        'Then it reports itself as offline', () {
      const config = AppConfig(
        apiBaseUrl: '',
        googleClientId: '',
        transport: Transport.ffi,
        databasePath: '',
      );

      expect(config.isOffline, isTrue);
    });
  });

  group('InstanceConfigController.useDefaultInstance', () {
    test('Given local mode and a build instance '
        'When the default instance is used '
        'Then only the two instance preferences change', () async {
      final store = _OrderedStore();
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: 'https://build.example',
              googleClientId: '',
              transport: Transport.http,
              databasePath: '',
            ),
          ),
          preferencesStoreProvider.overrideWithValue(store),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
        ],
      );
      addTearDown(container.dispose);
      final instances = container.read(instanceConfigProvider.notifier);
      await instances.useLocalMode();
      store.calls.clear();

      await instances.useDefaultInstance();

      expect(store.calls, ['remove instanceMode', 'remove instanceAddress']);
      final config = container.read(instanceConfigProvider);
      expect(config.mode, AppMode.connected);
      expect(config.address, 'https://build.example');
    });

    test('Given a build with no default instance '
        'When the default instance is used '
        'Then it is refused and local mode stays', () async {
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
          preferencesStoreProvider.overrideWithValue(_OrderedStore()),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
        ],
      );
      addTearDown(container.dispose);
      final instances = container.read(instanceConfigProvider.notifier);
      await instances.useLocalMode();

      await expectLater(instances.useDefaultInstance(), throwsStateError);
      expect(container.read(instanceConfigProvider).mode, AppMode.local);
    });
  });

  group('InstanceConfigController local copy', () {
    const build = AppConfig(
      apiBaseUrl: 'https://build.example',
      googleClientId: '',
      transport: Transport.http,
      databasePath: '',
    );

    ProviderContainer containerWith(
      PreferencesStore store, {
      CoreLibraryAvailability core = CoreLibraryAvailability.available,
    }) {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(build),
          preferencesStoreProvider.overrideWithValue(store),
          coreLibraryProbeProvider.overrideWithValue(
            FixedCoreLibraryProbe(core),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    Future<InMemoryPreferencesStore> storeWith(LocalCopyMarker marker) async {
      final store = InMemoryPreferencesStore();
      await store.write(PreferenceKey.localCopy, jsonEncode(marker.toJson()));
      return store;
    }

    const here = LocalCopyMarker(
      address: 'https://build.example',
      subject: 'user-1',
    );

    test('GivenMarkerForThisAddress_WhenRestored_ThenHoldsLocalCopy', () async {
      final container = containerWith(await storeWith(here));

      await container.read(instanceConfigProvider.notifier).restore();

      final config = container.read(instanceConfigProvider);
      expect(config.holdsLocalCopy, isTrue);
      expect(config.localCopy?.subject, 'user-1');
    });

    test(
      'GivenMarkerForAnotherAddress_WhenRestored_ThenNoCopyAndMarkerRemoved',
      () async {
        final store = await storeWith(
          const LocalCopyMarker(address: 'https://other.example', subject: 's'),
        );
        final container = containerWith(store);

        await container.read(instanceConfigProvider.notifier).restore();

        expect(container.read(instanceConfigProvider).holdsLocalCopy, isFalse);
        expect(container.read(instanceConfigProvider).localCopy, isNull);
        expect(await store.read(PreferenceKey.localCopy), isNull);
      },
    );

    test('GivenLocalModeAndMarker_WhenRestored_ThenNoCopy', () async {
      final store = await storeWith(here);
      await store.write(PreferenceKey.instanceMode, 'local');
      final container = containerWith(store);

      await container.read(instanceConfigProvider.notifier).restore();

      final config = container.read(instanceConfigProvider);
      expect(config.mode, AppMode.local);
      expect(config.holdsLocalCopy, isFalse);
    });

    test('GivenCopy_WhenLeft_ThenMarkerRemovedAndNoCopy', () async {
      final store = InMemoryPreferencesStore();
      final container = containerWith(store);
      final instances = container.read(instanceConfigProvider.notifier);

      await instances.useLocalCopy(here);
      expect(container.read(instanceConfigProvider).holdsLocalCopy, isTrue);
      expect(await store.read(PreferenceKey.localCopy), isNotNull);

      await instances.leaveLocalCopy();

      expect(container.read(instanceConfigProvider).holdsLocalCopy, isFalse);
      expect(container.read(instanceConfigProvider).localCopy, isNull);
      expect(await store.read(PreferenceKey.localCopy), isNull);
    });

    test('GivenCopy_WhenLeftForLocalMode_ThenMarkerGoneAndLocalModeIn'
        'OneWrite (UC-61, A62)', () async {
      final store = await storeWith(here);
      final container = containerWith(store);
      final instances = container.read(instanceConfigProvider.notifier);
      await instances.restore();

      expect(await instances.leaveLocalCopyForLocalMode(), isTrue);

      final config = container.read(instanceConfigProvider);
      expect(config.mode, AppMode.local);
      expect(config.localCopy, isNull);
      expect(await store.read(PreferenceKey.instanceMode), 'local');
      expect(await store.read(PreferenceKey.localCopy), isNull);
    });

    test('GivenModeWriteFails_WhenLeftForLocalMode_ThenFalseAndMarker'
        'Kept (UC-61, A62)', () async {
      final store = _FailingStore({PreferenceKey.instanceMode});
      await store.write(PreferenceKey.localCopy, jsonEncode(here.toJson()));
      final container = containerWith(store);
      final instances = container.read(instanceConfigProvider.notifier);
      await instances.restore();

      expect(await instances.leaveLocalCopyForLocalMode(), isFalse);

      final config = container.read(instanceConfigProvider);
      expect(config.holdsLocalCopy, isTrue, reason: 'neither part happened');
      expect(config.mode, isNot(AppMode.local));
      expect(await store.read(PreferenceKey.localCopy), isNotNull);
      expect(await store.read(PreferenceKey.instanceMode), isNull);
    });

    test('GivenLocalModeWrittenMarkerNotRemoved_WhenRestored_ThenMarker'
        'Removed (UC-61, A62)', () async {
      final store = await storeWith(here);
      await store.write(PreferenceKey.instanceMode, 'local');
      final container = containerWith(store);

      await container.read(instanceConfigProvider.notifier).restore();

      expect(container.read(instanceConfigProvider).mode, AppMode.local);
      expect(container.read(instanceConfigProvider).localCopy, isNull);
      expect(
        await store.read(PreferenceKey.localCopy),
        isNull,
        reason: 'local mode written is the combined write done',
      );
    });

    test('GivenCopy_WhenUseInstance_ThenRefused', () async {
      final store = InMemoryPreferencesStore();
      final container = containerWith(store);
      final instances = container.read(instanceConfigProvider.notifier);
      await instances.useLocalCopy(here);

      await expectLater(
        instances.useInstance('https://fortuna.example'),
        throwsStateError,
      );
      await expectLater(instances.useDefaultInstance(), throwsStateError);
      await expectLater(instances.useLocalMode(), throwsStateError);
      expect(container.read(instanceConfigProvider).address, build.apiBaseUrl);
      expect(await store.read(PreferenceKey.instanceAddress), isNull);
    });

    test('GivenCopy_WhenEndingMarked_ThenRestoredMarkerCarriesIt', () async {
      final store = InMemoryPreferencesStore();
      final first = containerWith(store);
      final instances = first.read(instanceConfigProvider.notifier);
      await instances.useLocalCopy(here);

      await instances.markLocalCopyEnding(LocalCopyEnding.erase);

      expect(
        first.read(instanceConfigProvider).localCopy?.ending,
        LocalCopyEnding.erase,
      );
      final second = containerWith(store);
      await second.read(instanceConfigProvider.notifier).restore();
      expect(
        second.read(instanceConfigProvider).localCopy?.ending,
        LocalCopyEnding.erase,
      );
      expect(second.read(instanceConfigProvider).holdsLocalCopy, isTrue);
    });

    test('GivenNoCopy_WhenEndingMarked_ThenStateError', () async {
      final container = containerWith(InMemoryPreferencesStore());

      await expectLater(
        container
            .read(instanceConfigProvider.notifier)
            .markLocalCopyEnding(LocalCopyEnding.keep),
        throwsStateError,
      );
    });

    test('GivenReloadReadTheMarkerBeforeASameTabWrite_WhenItEnds_ThenThe'
        'NewerMarkerIsKept (A74)', () async {
      final store = _HeldReadStore();
      final container = containerWith(store);
      final instances = container.read(instanceConfigProvider.notifier);
      await instances.useLocalCopy(here);

      // The reload reads the marker as it was, and waits before using it.
      final hold = store.hold = Completer<void>();
      final reload = instances.reloadLocalCopy();
      await store.read$;
      await instances.markLocalCopyEnding(LocalCopyEnding.eraseAccount);
      hold.complete();
      await reload;

      expect(
        container.read(instanceConfigProvider).localCopy?.ending,
        LocalCopyEnding.eraseAccount,
        reason: 'the write came after the reload read the marker',
      );
    });

    test('GivenMarkerWithoutEnding_WhenRestored_ThenEndingNull', () async {
      final store = InMemoryPreferencesStore();
      await store.write(
        PreferenceKey.localCopy,
        '{"address":"https://build.example","subject":"user-1"}',
      );
      final container = containerWith(store);

      await container.read(instanceConfigProvider.notifier).restore();

      final marker = container.read(instanceConfigProvider).localCopy;
      expect(marker, isNotNull);
      expect(marker!.ending, isNull);
      expect(marker.toJson().containsKey('ending'), isFalse);
    });

    test('GivenMarkerWithUnknownEnding_WhenRestored_ThenMarkerKeptEnding'
        'Null (T2)', () async {
      final store = InMemoryPreferencesStore();
      await store.write(
        PreferenceKey.localCopy,
        '{"address":"https://build.example","subject":"user-1",'
        '"ending":"somethingNewer"}',
      );
      final container = containerWith(store);

      await container.read(instanceConfigProvider.notifier).restore();

      final marker = container.read(instanceConfigProvider).localCopy;
      expect(marker, here, reason: 'the copy is not forgotten for it');
    });

    test('GivenCopy_WhenMarkedAccountErased_ThenWrittenAndRestoredMarker'
        'CarriesIt (FR-SY-18)', () async {
      final store = InMemoryPreferencesStore();
      final first = containerWith(store);
      final instances = first.read(instanceConfigProvider.notifier);
      await instances.useLocalCopy(here);

      await instances.markLocalCopyAccountErased(here.subject);

      expect(first.read(instanceConfigProvider).localCopy?.accountErased, true);
      final stored = jsonDecode(
        (await store.read(PreferenceKey.localCopy))!,
      ) as Map<String, Object?>;
      expect(stored['accountErased'], true);
      final second = containerWith(store);
      await second.read(instanceConfigProvider.notifier).restore();
      final marker = second.read(instanceConfigProvider).localCopy;
      expect(marker?.accountErased, isTrue);
      expect(second.read(instanceConfigProvider).holdsLocalCopy, isTrue);
    });

    test('GivenAnotherAccountsCopyOrNone_WhenMarkedAccountErased_ThenNothing'
        'Written (FR-SY-18)', () async {
      final store = InMemoryPreferencesStore();
      final container = containerWith(store);
      final instances = container.read(instanceConfigProvider.notifier);

      await instances.markLocalCopyAccountErased(here.subject);
      expect(await store.read(PreferenceKey.localCopy), isNull);

      await instances.useLocalCopy(here);
      await instances.markLocalCopyAccountErased('another-subject');

      expect(container.read(instanceConfigProvider).localCopy, here);
      expect(
        await store.read(PreferenceKey.localCopy),
        jsonEncode(here.toJson()),
      );
    });

    test('GivenAccountErasedMarker_WhenEndingMarkedThenCleared_ThenStill'
        'AccountErased (FR-SY-18)', () async {
      final container = containerWith(InMemoryPreferencesStore());
      final instances = container.read(instanceConfigProvider.notifier);
      await instances.useLocalCopy(here);
      await instances.markLocalCopyAccountErased(here.subject);

      await instances.markLocalCopyEnding(LocalCopyEnding.erase);
      final ending = container.read(instanceConfigProvider).localCopy!;
      expect(ending.ending, LocalCopyEnding.erase);
      expect(ending.accountErased, isTrue);
      expect(ending.withoutEnding().ending, isNull);
      expect(ending.withoutEnding().accountErased, isTrue);
    });

    test('GivenOlderMarkerWithoutAccountErased_WhenRestored_ThenFalseAndNot'
        'Written (FR-SY-18)', () async {
      final store = InMemoryPreferencesStore();
      await store.write(
        PreferenceKey.localCopy,
        '{"address":"https://build.example","subject":"user-1"}',
      );
      final container = containerWith(store);

      await container.read(instanceConfigProvider.notifier).restore();

      final marker = container.read(instanceConfigProvider).localCopy;
      expect(marker, here);
      expect(marker!.accountErased, isFalse);
      expect(marker.toJson().containsKey('accountErased'), isFalse);
    });

    test('GivenMarkerWithAnUnreadableAccountErased_WhenRestored_ThenFalse'
        'AndTheMarkerKept', () async {
      final store = InMemoryPreferencesStore();
      await store.write(
        PreferenceKey.localCopy,
        '{"address":"https://build.example","subject":"user-1",'
        '"accountErased":"yes"}',
      );
      final container = containerWith(store);

      await container.read(instanceConfigProvider.notifier).restore();

      expect(container.read(instanceConfigProvider).localCopy, here);
    });

    test('GivenCopy_WhenConfigCopied_ThenMarkerIsCarried', () async {
      final container = containerWith(InMemoryPreferencesStore());
      await container.read(instanceConfigProvider.notifier).useLocalCopy(here);

      final copy = container
          .read(instanceConfigProvider)
          .copyWith(localModeLost: true);

      expect(copy.localCopy, here);
    });
  });
}

/// Writes that fail for [failing] keys, as storage can.
/// A store whose next read of the marker takes the value as stored, then
/// waits on [hold] before answering it: a reload overtaken by a write.
class _HeldReadStore extends InMemoryPreferencesStore {
  Completer<void>? hold;
  final _read = Completer<void>();

  /// Completes once the held read has taken its value.
  Future<void> get read$ => _read.future;

  @override
  Future<String?> read(PreferenceKey key) async {
    final value = await super.read(key);
    final waiting = hold;
    if (key == PreferenceKey.localCopy && waiting != null) {
      hold = null;
      _read.complete();
      await waiting.future;
    }
    return value;
  }
}

class _FailingStore extends InMemoryPreferencesStore {
  _FailingStore(this.failing);

  final Set<PreferenceKey> failing;

  @override
  Future<void> write(PreferenceKey key, String value) {
    if (failing.contains(key)) throw StateError('storage failed');
    return super.write(key, value);
  }
}
