/// The platform's `ExternalPageOpener`, chosen at compile time.
library;

export 'platform_external_page_opener_io.dart'
    if (dart.library.js_interop) 'platform_external_page_opener_web.dart';
