/// What this device does with the user's data (`FR-SY-01`).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/storage/preferences_store.dart';

/// Whether this device works on the server only or keeps a copy.
enum DeviceMode { serverOnly, keepCopy }

final deviceModeProvider =
    AsyncNotifierProvider<DeviceModeController, DeviceMode>(
      DeviceModeController.new,
    );

/// Keeps the choice in preferences, past sign-out. Absent means server only.
class DeviceModeController extends AsyncNotifier<DeviceMode> {
  static const _keepCopy = 'keepCopy';

  @override
  Future<DeviceMode> build() async {
    final stored = await ref
        .read(preferencesStoreProvider)
        .read(PreferenceKey.deviceMode);
    return stored == _keepCopy ? DeviceMode.keepCopy : DeviceMode.serverOnly;
  }

  Future<void> choose(DeviceMode mode) async {
    final preferences = ref.read(preferencesStoreProvider);
    switch (mode) {
      case DeviceMode.keepCopy:
        await preferences.write(PreferenceKey.deviceMode, _keepCopy);
      case DeviceMode.serverOnly:
        await preferences.remove(PreferenceKey.deviceMode);
    }
    state = AsyncData(mode);
  }
}
