/// The core-library probe on a target with no `dart:ffi` — the web (UC-01).
///
/// Selected by the conditional import in `core_library.dart`. There is no
/// offline mode on the web at all (`FR-CF-05`), so the answer is a constant
/// rather than a search that could not succeed.
library;

import 'core_library.dart';

/// Always reports [CoreLibraryAvailability.unsupportedPlatform], and never a
/// path — there is nothing here to open.
/// No executable to sit beside: offline mode is not offered here.
String platformExecutableDirectory() => '';

String platformPathSeparator() => '/';

/// No documents directory for the core's database: there is no core here.
String? platformDocumentsDirectory() => null;

/// No name is dictated: the platform's own resolution applies.
String? platformFixedDatabasePath() => null;

Future<void> platformPrepareDirectories() async {}

CoreLibraryProbe platformCoreLibraryProbe() =>
    const FixedCoreLibraryProbe(CoreLibraryAvailability.unsupportedPlatform);
