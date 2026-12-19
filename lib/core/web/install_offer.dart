/// Installing Fortuna from the browser (FR-CF-13).
///
/// An installed web app keeps its data better than a tab: Safari's 7-day
/// clean-up does not apply to a Home Screen app, and an installed app is
/// more likely to be granted persistent storage. Browsers that can install
/// fire `beforeinstallprompt`, which `web/index.html` holds in
/// `window.fortunaInstallPrompt` before Flutter starts, so it is not missed;
/// Safari on an iPhone or iPad cannot be prompted and is told how instead.
///
/// The browser is reached behind a conditional import, as the storage is:
/// off the web nothing can be installed, and nothing is offered.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'install_offer_unsupported.dart'
    if (dart.library.js_interop) 'install_offer_web.dart'
    as platform;

/// What the browser offers for installing Fortuna.
abstract interface class InstallOffer {
  /// Whether the browser's install prompt can be shown.
  bool get canPrompt;

  /// Shows the browser's install prompt, and returns whether the user
  /// accepted. A prompt is shown once: afterwards [canPrompt] is false.
  Future<bool> prompt();

  /// Whether Fortuna is running as an installed app.
  bool get isInstalled;

  /// Whether this is an iPhone or iPad, where Safari installs from Share,
  /// Add to Home Screen, and cannot be prompted.
  bool get isAppleMobile;
}

/// The browser's answers.
class BrowserInstallOffer implements InstallOffer {
  const BrowserInstallOffer();

  @override
  bool get canPrompt => platform.platformCanPromptInstall();

  @override
  Future<bool> prompt() => platform.platformPromptInstall();

  @override
  bool get isInstalled => platform.platformIsInstalled();

  @override
  bool get isAppleMobile => platform.platformIsAppleMobile();
}

/// The browser's install offer. Overridden in tests.
final installOfferProvider = Provider<InstallOffer>(
  (ref) => const BrowserInstallOffer(),
);
