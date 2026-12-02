import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:web/web.dart' as web;

import 'document_navigator.dart';

/// The window's location.
DocumentNavigator? platformDocumentNavigator() => const _WindowNavigator();

class _WindowNavigator implements DocumentNavigator {
  const _WindowNavigator();

  // Through the URL strategy, as the engine writes the address bar, so a
  // build served under a base path other than `/` loads its own page.
  @override
  void replace(String location) => web.window.location.replace(
    urlStrategy?.prepareExternalUrl(location) ?? location,
  );
}
