/// The address the application was opened at, handed from start-up to the
/// router once (#154).
///
/// The router would otherwise ask the platform, and on the web that answer
/// lasts only until something first navigates: the engine then reports `/`.
/// The start-up gate's screens once did, before the router existed, and an
/// emailed link (`/verify-email?token=…`, `/password-reset?token=…`,
/// `/sign-up?code=…`) opened at `/`, without its token or code. They no longer
/// navigate (#162), but whatever is shown before the router still must not
/// decide where it starts. So `main` reads the address before anything else
/// runs, and the router takes it from here.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'routes.dart';

final class EntryLocation {
  /// The address as the platform reports it: a path with its query, or empty
  /// for none.
  EntryLocation.opened(String location) : _location = _normalised(location);

  String? _location;

  /// The address, once. Taken rather than read: a link's token or code is in
  /// it, and once the router has it nothing else keeps it (`FR-SE-30`). Home
  /// after that.
  String take() {
    final location = _location ?? Routes.home;
    _location = null;
    return location;
  }

  // As go_router reads the platform's default route: an empty path is home.
  static String _normalised(String location) {
    final uri = Uri.parse(location);
    return (uri.hasEmptyPath ? uri.replace(path: Routes.home) : uri).toString();
  }
}

/// Overridden in `main` with the address read at start-up. Home where nothing
/// was read, as in a test that navigates on its own.
final entryLocationProvider = Provider<EntryLocation>(
  (ref) => EntryLocation.opened(Routes.home),
);
