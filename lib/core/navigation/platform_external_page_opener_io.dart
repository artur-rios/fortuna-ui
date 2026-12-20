import 'package:url_launcher/url_launcher.dart';

import 'external_page_opener.dart';

/// Launches an address; a seam over `launchUrl` for tests.
typedef Launcher = Future<bool> Function(Uri address, LaunchMode mode);

Future<bool> _launch(Uri address, LaunchMode mode) =>
    launchUrl(address, mode: mode);

ExternalPageOpener platformExternalPageOpener() => const IoExternalPageOpener();

/// Opens the system browser.
class IoExternalPageOpener implements ExternalPageOpener {
  const IoExternalPageOpener({this.launch = _launch});

  final Launcher launch;

  @override
  PendingExternalPage begin() => _IoPendingPage(launch);
}

class _IoPendingPage implements PendingExternalPage {
  _IoPendingPage(this._launch);

  final Launcher _launch;

  @override
  Future<bool> open(Uri address) async {
    if (!isAllowedExternalAddress(address)) return false;
    try {
      return await _launch(address, LaunchMode.externalApplication);
    } on Object {
      return false;
    }
  }

  @override
  void abandon() {}
}
