/// The platform's `DocumentNavigator`, chosen at compile time.
///
/// Only a browser has a document to replace; on every other target there is
/// none.
library;

export 'platform_document_navigator_io.dart'
    if (dart.library.js_interop) 'platform_document_navigator_web.dart';
