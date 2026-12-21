import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/session/session.dart';

const copyAddress = 'https://fortuna.example';

/// An instance that holds a local copy of [subject]'s data.
class CopyInstance extends InstanceConfigController {
  CopyInstance([this.subject = 'subject-1']);

  final String subject;

  @override
  InstanceConfig build() => InstanceConfig(
    address: copyAddress,
    mode: AppMode.connected,
    coreLibrary: CoreLibraryAvailability.available,
    localCopy: LocalCopyMarker(address: copyAddress, subject: subject),
  );

  /// The fixture's marker is not in preferences, and no other tab changes
  /// it: it is kept as built (A72's re-read is tested on a real store).
  @override
  Future<void> reloadLocalCopy() async {}
}
