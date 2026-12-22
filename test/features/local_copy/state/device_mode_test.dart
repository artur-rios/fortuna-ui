import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';

ProviderContainer _container(PreferencesStore store) {
  final container = ProviderContainer(
    overrides: [preferencesStoreProvider.overrideWithValue(store)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('GivenNothingStored_WhenDeviceModeRead_ThenServerOnly', () async {
    final container = _container(InMemoryPreferencesStore());

    expect(
      await container.read(deviceModeProvider.future),
      DeviceMode.serverOnly,
    );
  });

  test('GivenKeepCopyChosen_WhenReadInNewContainer_ThenKeepCopy', () async {
    final store = InMemoryPreferencesStore();
    final first = _container(store);
    await first.read(deviceModeProvider.future);

    await first.read(deviceModeProvider.notifier).choose(DeviceMode.keepCopy);
    expect(await store.read(PreferenceKey.deviceMode), 'keepCopy');

    final second = _container(store);
    expect(await second.read(deviceModeProvider.future), DeviceMode.keepCopy);
  });

  test('GivenKeepCopy_WhenServerOnlyChosen_ThenPreferenceRemoved', () async {
    final store = InMemoryPreferencesStore();
    final container = _container(store);
    await container.read(deviceModeProvider.future);
    final controller = container.read(deviceModeProvider.notifier);

    await controller.choose(DeviceMode.keepCopy);
    await controller.choose(DeviceMode.serverOnly);

    expect(await store.read(PreferenceKey.deviceMode), isNull);
    expect(container.read(deviceModeProvider).value, DeviceMode.serverOnly);
  });
}
