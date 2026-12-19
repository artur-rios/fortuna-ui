/// The core-library probe on the web (local mode in the browser).
///
/// Selected by the conditional import in `core_library.dart`. Thin on purpose:
/// the decision is `probeWebCore`'s, which a unit test reaches; this file only
/// reads the browser.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'core_library.dart';

/// No executable to sit beside: the core is served with the page.
String platformExecutableDirectory() => '';

String platformPathSeparator() => '/';

String? platformDocumentsDirectory() => null;

/// The database is a name in the origin-private file system.
String? platformFixedDatabasePath() => defaultDatabaseFileName;

CoreLibraryAvailability _availability = CoreLibraryAvailability.absent;

/// Probes the browser and the served core once, before anything asks.
Future<void> platformPrepareDirectories() async {
  _availability = await probeWebCore(supported: _supported(), head: _head);
}

bool _supported() =>
    globalContext.has('Worker') &&
    globalContext.has('WebAssembly') &&
    web.window.navigator.has('storage') &&
    (web.window.navigator.getProperty('storage'.toJS) as JSObject).has(
      'getDirectory',
    );

Future<WebCoreHead> _head(String url) async {
  final response = await web.window
      .fetch(url.toJS, web.RequestInit(method: 'HEAD'))
      .toDart;
  return (
    status: response.status,
    contentType: response.headers.get('content-type'),
  );
}

CoreLibraryProbe platformCoreLibraryProbe() =>
    FixedCoreLibraryProbe(_availability, libraryPath: webCoreLibraryPath);
