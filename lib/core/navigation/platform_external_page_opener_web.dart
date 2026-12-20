import 'package:web/web.dart' as web;

import 'external_page_opener.dart';

ExternalPageOpener platformExternalPageOpener() =>
    const WebExternalPageOpener();

/// Opens a blank tab in the click handler and navigates it later.
///
/// Not `noopener`: that makes `window.open` return null, and the handle is
/// what lets the tab be navigated and closed. Instead the opener reference is
/// cleared before navigating, so the page loaded cannot reach this one through
/// `window.opener`. `null` from `window.open` is a popup blocker: `open` is
/// then false.
class WebExternalPageOpener implements ExternalPageOpener {
  const WebExternalPageOpener();

  @override
  PendingExternalPage begin() => _WebPendingPage(web.window.open('', '_blank'));
}

class _WebPendingPage implements PendingExternalPage {
  _WebPendingPage(this._tab);

  final web.Window? _tab;

  @override
  Future<bool> open(Uri address) async {
    final tab = _tab;
    if (tab == null) return false;
    if (!isAllowedExternalAddress(address)) {
      tab.close();
      return false;
    }
    try {
      // Cut the new page off from this one before it loads.
      tab.opener = null;
    } on Object {
      // A cross-origin window may refuse; the navigation still proceeds.
    }
    tab.location.href = address.toString();
    return true;
  }

  @override
  void abandon() => _tab?.close();
}
