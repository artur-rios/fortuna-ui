/// Which instance this installation talks to, and in which mode (FR-CF-02 …
/// FR-CF-05).
///
/// Resolved from the build-time [AppConfig], what the installation carries, and
/// — where the user has set one — a stored address that overrides the build's.
/// The screen that lets them set it is `UC-01`; this is the state it reads and
/// writes.
library;

import 'dart:async';
import 'dart:convert';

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

/// How a local copy is being ended, written to its marker before the end
/// starts so that a crash in the middle can be told apart later.
///
/// [kept] follows [keep] once the local account that now owns the records
/// has had its recovery codes confirmed (UC-61, A63): what is left is only
/// to hand the device over to local mode.
enum LocalCopyEnding { keep, erase, refresh, kept, eraseAccount }

/// The mark of a complete local copy on this device: the instance it was taken
/// from and the account it belongs to.
@immutable
class LocalCopyMarker {
  const LocalCopyMarker({
    required this.address,
    required this.subject,
    this.ending,
    this.accountErased = false,
  });

  factory LocalCopyMarker.fromJson(Map<String, Object?> json) {
    final ending = json['ending'];
    return LocalCopyMarker(
      address: json['address']! as String,
      subject: json['subject']! as String,
      // An ending this build doesn't know (a newer build's) is none, rather
      // than the whole marker dropped with the copy it marks (T2).
      ending: ending is String
          ? LocalCopyEnding.values.asNameMap()[ending]
          : null,
      // Read as leniently: an older marker has none, and anything but `true`
      // is a copy whose account was not found erased.
      accountErased: json['accountErased'] == true,
    );
  }

  final String address;
  final String subject;

  /// How the copy is being ended, or `null` while it is not.
  final LocalCopyEnding? ending;

  /// FR-SY-18: the server said the copy belongs to an account that was
  /// erased. Kept with the copy, so sync stays stopped across restarts until
  /// the copy ends and its marker goes.
  final bool accountErased;

  LocalCopyMarker withEnding(LocalCopyEnding ending) => LocalCopyMarker(
    address: address,
    subject: subject,
    ending: ending,
    accountErased: accountErased,
  );

  /// The marker as it was before an ending that didn't happen.
  LocalCopyMarker withoutEnding() => LocalCopyMarker(
    address: address,
    subject: subject,
    accountErased: accountErased,
  );

  LocalCopyMarker withAccountErased() => LocalCopyMarker(
    address: address,
    subject: subject,
    ending: ending,
    accountErased: true,
  );

  Map<String, Object?> toJson() => {
    'address': address,
    'subject': subject,
    if (ending != null) 'ending': ending!.name,
    if (accountErased) 'accountErased': true,
  };

  @override
  bool operator ==(Object other) =>
      other is LocalCopyMarker &&
      other.address == address &&
      other.subject == subject &&
      other.ending == ending &&
      other.accountErased == accountErased;

  @override
  int get hashCode => Object.hash(address, subject, ending, accountErased);
}

/// The resolved instance and mode.
@immutable
class InstanceConfig {
  const InstanceConfig({
    required this.address,
    required this.mode,
    required this.coreLibrary,
    this.localModeLost = false,
    this.localCopy,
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

  /// The local copy this device holds, if any. Meaningful only while
  /// [holdsLocalCopy] says the copy is for the instance in use.
  final LocalCopyMarker? localCopy;

  /// Whether this device holds a local copy of the instance in use. Never in
  /// local mode, where the core is the data's only home.
  bool get holdsLocalCopy =>
      mode != AppMode.local && localCopy?.address == address;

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
    LocalCopyMarker? localCopy,
    bool clearLocalCopy = false,
  }) => InstanceConfig(
    address: address ?? this.address,
    mode: mode ?? this.mode,
    coreLibrary: coreLibrary,
    localModeLost: localModeLost ?? this.localModeLost,
    localCopy: clearLocalCopy ? null : localCopy ?? this.localCopy,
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
    await _resolveMode(preferences);
    await _restoreLocalCopy(preferences);
  }

  /// Reads the copy's marker once the address is resolved. A marker for
  /// another address is a copy of an instance this device no longer uses, and
  /// is removed; local mode holds none.
  Future<void> _restoreLocalCopy(PreferencesStore preferences) async {
    final stored = await preferences.read(PreferenceKey.localCopy);
    if (stored == null) return;
    if (state.mode == AppMode.local) {
      // Local mode holds no copy: a marker left here is one whose hand-over
      // to local mode was written and not finished (A62).
      await preferences.remove(PreferenceKey.localCopy);
      return;
    }

    LocalCopyMarker? marker;
    try {
      marker = LocalCopyMarker.fromJson(
        jsonDecode(stored) as Map<String, Object?>,
      );
    } on Object {
      marker = null;
    }
    if (marker == null || marker.address != state.address) {
      await preferences.remove(PreferenceKey.localCopy);
      return;
    }
    state = state.copyWith(localCopy: marker);
  }

  Future<void> _resolveMode(PreferencesStore preferences) async {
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
    _refuseWhileHoldingCopy();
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
    _refuseWhileHoldingCopy();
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
    _refuseWhileHoldingCopy();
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

  /// Reads the copy's marker again from preferences (A72): on the web,
  /// another tab of this browser may have written or removed it since this
  /// one read it. Nothing is written: a marker for another address, or one
  /// that can't be read, is no copy here. Never in local mode.
  ///
  /// A marker this tab writes while the re-read runs is newer than what the
  /// re-read found (A74): the re-read is then dropped.
  Future<void> reloadLocalCopy() async {
    if (state.mode == AppMode.local) return;
    final generation = _markerWrites;
    final preferences = ref.read(preferencesStoreProvider);
    await preferences.reload();
    final stored = await preferences.read(PreferenceKey.localCopy);
    if (!ref.mounted || generation != _markerWrites) return;
    LocalCopyMarker? marker;
    if (stored != null) {
      try {
        marker = LocalCopyMarker.fromJson(
          jsonDecode(stored) as Map<String, Object?>,
        );
      } on Object {
        marker = null;
      }
    }
    if (marker != null && marker.address != state.address) marker = null;
    if (marker == state.localCopy) return;
    state = marker == null
        ? state.copyWith(clearLocalCopy: true)
        : state.copyWith(localCopy: marker);
  }

  /// Bumped by every marker this tab writes, as its state is set, so a
  /// [reloadLocalCopy] that read the stored marker before cannot overwrite
  /// it (A74).
  int _markerWrites = 0;

  /// Records the copy this device now holds, once it is complete.
  Future<void> useLocalCopy(LocalCopyMarker marker) async {
    await ref
        .read(preferencesStoreProvider)
        .write(PreferenceKey.localCopy, jsonEncode(marker.toJson()));
    _markerWrites++;
    state = state.copyWith(localCopy: marker);
  }

  /// Forgets the copy, once it is erased or handed up.
  Future<void> leaveLocalCopy() async {
    await ref.read(preferencesStoreProvider).remove(PreferenceKey.localCopy);
    _markerWrites++;
    state = state.copyWith(clearLocalCopy: true);
  }

  /// Hands a copy kept as a local account over to local mode (UC-61, A62):
  /// the marker goes and local mode starts in one persisted write, the
  /// instance mode's. A marker still stored beside local mode is removed by
  /// [restore], so a stop in between is the hand-over done.
  ///
  /// Answers `false`, with neither part done, where local mode can't run or
  /// the write fails.
  Future<bool> leaveLocalCopyForLocalMode() async {
    if (!state.offlineAvailable) return false;
    if (ref.read(isWebProvider)) {
      unawaited(ref.read(persistentStorageRequestProvider).request());
    }
    final preferences = ref.read(preferencesStoreProvider);
    try {
      await preferences.write(PreferenceKey.instanceMode, _localMode);
    } on Object {
      return false;
    }
    try {
      await preferences.remove(PreferenceKey.localCopy);
    } on Object {
      // The next restore removes it: local mode holds no copy.
    }
    _markerWrites++;
    state = InstanceConfig(
      address: '',
      mode: AppMode.local,
      coreLibrary: state.coreLibrary,
    );
    return true;
  }

  /// Rewrites the stored marker with how the copy is being ended, before the
  /// end starts. Refuses where no copy is held.
  Future<void> markLocalCopyEnding(LocalCopyEnding ending) async {
    final marker = state.localCopy;
    if (marker == null) {
      throw StateError('This device holds no local copy.');
    }
    await useLocalCopy(marker.withEnding(ending));
  }

  /// FR-SY-18: rewrites the stored marker as a copy whose account was
  /// erased, so the stop is kept with the copy. Nothing is written where no
  /// copy of [subject]'s is held (it ended meanwhile), or where the marker
  /// says so already.
  Future<void> markLocalCopyAccountErased(String subject) async {
    final marker = state.localCopy;
    if (marker == null || marker.subject != subject || marker.accountErased) {
      return;
    }
    await useLocalCopy(marker.withAccountErased());
  }

  void _refuseWhileHoldingCopy() {
    if (state.holdsLocalCopy) {
      throw StateError(
        'This device holds a local copy of this instance; end it first.',
      );
    }
  }

  static const _localMode = 'local';

  void _enterLocal() {
    state = InstanceConfig(
      address: '',
      mode: AppMode.local,
      coreLibrary: state.coreLibrary,
      localCopy: state.localCopy,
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
