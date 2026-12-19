/// The dispatcher on a target with neither `dart:ffi` nor the browser's
/// workers (UC-02).
///
/// Selected by the conditional import in `core_dispatcher.dart` where neither
/// `core_dispatcher_native.dart` nor `core_dispatcher_web.dart` applies. No
/// platform the app ships on reaches it; it keeps such a build compiling.
library;

import 'core_dispatcher.dart';

class UnsupportedCoreDispatcher implements CoreDispatcher {
  const UnsupportedCoreDispatcher();

  static const _reason =
      'This build has no FFI boundary, so the Fortuna core cannot be reached '
      'in process. Connect to an instance instead.';

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      throw const CoreUnavailable(_reason);

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async =>
      throw const CoreUnavailable(_reason);

  @override
  Future<void> dispose() async {}
}

CoreDispatcher platformCoreDispatcher({required String libraryPath}) =>
    const UnsupportedCoreDispatcher();
