/// Opening Moneta's pages (checkout, customer area) and the public pages
/// outside the application.
///
/// A browser only lets a click open a tab, and the address arrives from the
/// API later: the tab is opened blank in the click handler ([begin]) and
/// navigated once the address is known ([PendingExternalPage.open]), or closed
/// again if it never is ([PendingExternalPage.abandon]). Elsewhere [begin]
/// opens nothing and [PendingExternalPage.open] launches the system browser.
///
/// Behind a provider so that a test can stand in for the browser.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'platform_external_page_opener.dart';

abstract interface class ExternalPageOpener {
  /// Call synchronously in the click handler.
  PendingExternalPage begin();
}

abstract interface class PendingExternalPage {
  /// Shows [address]; false when it is refused (see
  /// [isAllowedExternalAddress]) or the browser or system would not open it.
  Future<bool> open(Uri address);

  /// Gives up: closes the blank tab, if one was opened.
  void abandon();
}

/// Only `https` with a host name, and the host a name: not an IP literal
/// (Moneta and the public pages are served by name, so a literal is a local
/// or internal address, in any numeric form), and no userinfo (`https://trusted@evil/` shows the
/// wrong host to the eye).
bool isAllowedExternalAddress(Uri address) {
  if (address.scheme != 'https') return false;
  if (address.host.isEmpty || address.userInfo.isNotEmpty) return false;
  if (address.host.contains(':')) return false; // IPv6 literal
  if (_ipv4.hasMatch(address.host)) return false;
  // Browsers read a host whose last label is all digits, or `0x` hex, as an
  // address (`2130706433`, `0x7f.0.0.1`, `127.1`, `0177.0.0.1`). A trailing
  // dot (`host.`) is ignored when finding the last label.
  final labels = address.host.split('.');
  if (labels.last.isEmpty && labels.length > 1) labels.removeLast();
  if (_numericLabel.hasMatch(labels.last)) return false;
  return true;
}

final _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
final _numericLabel = RegExp(r'^(\d+|0[xX][0-9a-fA-F]*)$');

final externalPageOpenerProvider = Provider<ExternalPageOpener>(
  (ref) => platformExternalPageOpener(),
);
