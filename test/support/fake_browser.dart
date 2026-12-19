/// The browser's storage and install prompt, standing in for the real ones
/// in a test.
library;

import 'package:fortuna_ui/core/web/install_offer.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';

/// Storage the browser keeps or not, and that a request can change.
class FakeBrowserStorage implements StorageSafety {
  FakeBrowserStorage({this.persistent = false, this.grants = false});

  /// Whether the browser keeps the site's storage now.
  bool persistent;

  /// Whether a request is granted.
  final bool grants;
  var requested = 0;

  @override
  Future<bool> requestPersistentStorage() async {
    requested++;
    if (grants) persistent = true;
    return grants;
  }

  @override
  Future<bool> isStoragePersistent() async => persistent;

  @override
  Future<({int usage, int quota})?> storageEstimate() async => null;
}

/// An install prompt the test sets up.
class FakeInstallOffer implements InstallOffer {
  FakeInstallOffer({
    this.canPrompt = false,
    this.isInstalled = false,
    this.isAppleMobile = false,
    this.accepts = true,
  });

  @override
  bool canPrompt;

  @override
  bool isInstalled;

  @override
  final bool isAppleMobile;

  /// Whether the user accepts the browser's prompt.
  final bool accepts;
  var prompted = 0;

  @override
  Future<bool> prompt() async {
    prompted++;
    canPrompt = false;
    if (accepts) isInstalled = true;
    return accepts;
  }
}
