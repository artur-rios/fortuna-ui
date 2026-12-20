/// Which instance this installation talks to, and in which mode (FR-CF-02 …
/// FR-CF-05).
///
/// Resolved from the build-time [AppConfig], what the installation carries, and
/// — where the user has set one — a stored address that overrides the build's.
/// The screen that lets them set it is `UC-01`; this is the state it reads and
/// writes.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../bindings/core_library.dart';
import '../session/session.dart';
import '../storage/preferences_store.dart';
import '../web/storage_safety.dart';
import 'app_config.dart';

/// Supplies the build-time configuration. Overridden in tests.
final appConfigProvider = Provider<AppConfig>(
  (ref) => AppConfig.fromEnvironment(),
);

/// Supplies the preferences store. Overridden at start-up and in tests.
final preferencesStoreProvider = Provider<PreferencesStore>(
  (ref) => throw UnimplementedError(
    'preferencesStoreProvider must be overridden at start-up',
  ),
);

/// Answers whether this installation carries a loadable core (`UC-01` step 2).
///
/// A provider rather than a direct call so that tests, and a build that should
/// not go looking, can answer it without a file system.
final coreLibraryProbeProvider = Provider<CoreLibraryProbe>(
  (ref) => defaultCoreLibraryProbe(),
);

/// The resolved instance and mode.
@immutable
class InstanceConfig {
  const InstanceConfig({
    required this.address,
    required this.mode,
    required this.coreLibrary,
    this.localModeLost = false,
  });

  /// Where the API is. Empty in local mode, and empty before the user
  /// has chosen an instance.
  final String address;

  final AppMode mode;

  /// What this installation carries, which is what decides whether offline mode
  /// can be offered at all (`FR-CF-04`, `FR-CF-05`).
  final CoreLibraryAvailability coreLibrary;

  /// Whether local mode was chosen earlier and could not start on this start,
  /// whatever the probe said about the core (`AF-09`). Android reports a core
  /// that will not load as [CoreLibraryAvailability.absent], so the probe
  /// alone cannot tell this installation's user that something went wrong.
  final bool localModeLost;

  /// Whether local mode can be offered (`AF-03`).
  bool get offlineAvailable => coreLibrary.canRunOffline;

  /// Whether the installation meant to run offline and cannot (`AF-04`): a
  /// core that will not load, or a remembered local mode that could not start.
  bool get offlineFailed => coreLibrary.isFailure || localModeLost;

  /// Whether the web core could not be reached in time, so local mode is not
  /// offered on this start; a reload may reach it.
  bool get offlineUnreachable =>
      coreLibrary == CoreLibraryAvailability.unreachable;

  /// Whether the application has somewhere to send requests. False sends the
  /// user to the setup screen rather than failing later (`UC-01`).
  bool get isResolved => mode == AppMode.local || address.isNotEmpty;

  InstanceConfig copyWith({
    String? address,
    AppMode? mode,
    bool? localModeLost,
  }) => InstanceConfig(
    address: address ?? this.address,
    mode: mode ?? this.mode,
    coreLibrary: coreLibrary,
    localModeLost: localModeLost ?? this.localModeLost,
  );
}

final instanceConfigProvider =
    NotifierProvider<InstanceConfigController, InstanceConfig>(
      InstanceConfigController.new,
    );

class InstanceConfigController extends Notifier<InstanceConfig> {
  @override
  InstanceConfig build() {
    final config = ref.watch(appConfigProvider);
    final coreLibrary = ref.watch(coreLibraryProbeProvider).probe();

    // AF-04: a build wired for offline mode whose core will not load does not
    // start in offline mode. It falls back to the connected shape, which sends
    // the user to setup, where the failure is reported and the connected paths
    // are offered — rather than into an application whose every request would
    // cross a boundary that is not there.
    final runsOffline = config.isOffline && coreLibrary.canRunOffline;

    return InstanceConfig(
      address: runsOffline ? '' : config.apiBaseUrl,
      mode: runsOffline ? AppMode.local : AppMode.connected,
      coreLibrary: coreLibrary,
    );
  }

  /// Resolves the mode a start-up opens in (`FR-CF-11`), in this order.
  ///
  /// A build wired for FFI is already local and stays so. Otherwise: local mode
  /// chosen earlier, when the core is available (when it is not, setup, with
  /// the failure notice, `AF-04`); a stored address, which is self-hosted; and
  /// nothing stored, when the core is available and the build names no
  /// instance, which is local because that is the default. Anything else is as
  /// [build] left it, which is the build's own instance (`UC-01` step 3).
  Future<void> restore() async {
    if (state.mode == AppMode.local) return;

    final preferences = ref.read(preferencesStoreProvider);
    final mode = await preferences.read(PreferenceKey.instanceMode);
    final stored = await preferences.read(PreferenceKey.instanceAddress);
    final hasAddress = stored != null && stored.isNotEmpty;

    if (mode == _localMode) {
      if (state.offlineAvailable) {
        _enterLocal();
      } else {
        // The user chose local mode and its core no longer loads, or is no
        // longer found (which is how Android reports one that will not load):
        // setup, with the failure notice, rather than a silent connection to
        // some instance they did not choose for this (`AF-09`).
        state = state.copyWith(
          address: '',
          mode: AppMode.connected,
          localModeLost: true,
        );
      }
    } else if (hasAddress) {
      state = state.copyWith(address: stored, mode: AppMode.selfHosted);
    } else if (state.offlineAvailable &&
        !ref.read(appConfigProvider).hasDefaultInstance) {
      // A build that names an instance keeps it (`UC-01` step 3).
      _enterLocal();
    }
  }

  /// Records the instance the user chose (`UC-01`).
  ///
  /// The address is validated **and probed** by the caller before it gets here.
  /// Nothing is persisted until an instance has answered and said it speaks a
  /// contract this build understands — `AF-02` requires that a bad address
  /// leave no trace to come back to on the next start.
  Future<void> useInstance(String address) async {
    final preferences = ref.read(preferencesStoreProvider);
    // Removed first: a crash between the two writes must not bring the
    // installation back in local mode.
    await preferences.remove(PreferenceKey.instanceMode);
    await preferences.write(PreferenceKey.instanceAddress, address);
    state = state.copyWith(
      address: address,
      mode: AppMode.selfHosted,
      localModeLost: false,
    );
  }

  /// Moves a local-mode installation to the build's default instance, for
  /// signing in or up there (`UC-50` AF-01).
  ///
  /// Forgets the two instance preferences and nothing else: the core's
  /// database and the local account are not touched, so [useLocalMode] brings
  /// the user back to them. Refuses where the build names no default instance.
  Future<void> useDefaultInstance() async {
    final config = ref.read(appConfigProvider);
    if (!config.hasDefaultInstance) {
      throw StateError('This build names no default instance.');
    }

    final preferences = ref.read(preferencesStoreProvider);
    await preferences.remove(PreferenceKey.instanceMode);
    await preferences.remove(PreferenceKey.instanceAddress);
    state = state.copyWith(
      address: config.apiBaseUrl,
      mode: AppMode.connected,
      localModeLost: false,
    );
  }

  /// Switches this installation to local mode and remembers it (`UC-01`
  /// step 6, `FR-CF-11`).
  ///
  /// Refuses where the core cannot run, so that the mode can never be entered
  /// by a caller that skipped the check (`AF-03`, `AF-04`).
  ///
  /// On the web it first asks the browser to keep this site's storage
  /// (`FR-CF-13`), while the choice is still the user's gesture. It does not
  /// wait for the answer: Firefox answers only when the user does, and a
  /// dismissed prompt never answers. A refusal does not stop local mode
  /// either: Privacy shows whether it was granted.
  Future<bool> useLocalMode() async {
    if (!state.offlineAvailable) return false;

    if (ref.read(isWebProvider)) {
      unawaited(ref.read(persistentStorageRequestProvider).request());
    }

    await ref
        .read(preferencesStoreProvider)
        .write(PreferenceKey.instanceMode, _localMode);
    _enterLocal();
    return true;
  }

  static const _localMode = 'local';

  void _enterLocal() {
    state = InstanceConfig(
      address: '',
      mode: AppMode.local,
      coreLibrary: state.coreLibrary,
    );
  }

  /// Whether [address] is a well-formed absolute http(s) URL (`FR-CF-02`).
  static bool isWellFormedAddress(String address) {
    final uri = Uri.tryParse(address.trim());
    return uri != null &&
        uri.hasScheme &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }
}
