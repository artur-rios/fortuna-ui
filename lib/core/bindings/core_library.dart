/// Whether this installation carries a loadable Fortuna core (UC-01, IR-13).
///
/// Step 2 of `UC-01`'s main flow asks a narrow question — *can this
/// installation run local mode at all?* — and three of its
/// alternative flows turn on the answer. The question is answered here rather
/// than in the setup screen because answering it needs `dart:ffi`, which
/// `IR-13` confines to this directory.
///
/// This is deliberately **only** the probe. Binding the core's operations is
/// `UC-02`, which builds the transport on top of the library this file has
/// established is there.
///
/// The actual `dlopen` lives behind a conditional import: `dart:ffi` does not
/// exist on the web, so importing it unconditionally would break the web build
/// of an application that offers no offline mode there anyway (`FR-CF-05`).
library;

import 'package:meta/meta.dart';

import 'core_library_unsupported.dart'
    if (dart.library.js_interop) 'core_library_web.dart'
    if (dart.library.ffi) 'core_library_native.dart';

/// What this installation can do about local mode.
enum CoreLibraryAvailability {
  /// A platform that cannot host the core: a browser without `Worker`,
  /// `WebAssembly` or the origin-private file system, or any other platform
  /// with no core to load. Offline mode is not offered at all (`AF-03`). A
  /// browser that has all three offers local mode when the core is served.
  unsupportedPlatform,

  /// A desktop or Android installation that simply does not ship the core
  /// (`AF-03`).
  absent,

  /// The core is there and will not load — a wrong architecture, a missing
  /// system dependency, a corrupt file.
  ///
  /// Distinct from [absent] because the two say different things to a user:
  /// one installation was never meant to work offline, the other was and
  /// cannot (`AF-04`).
  failedToLoad,

  /// The web core is served with the page, and the check for it failed or took
  /// longer than its timeout: a slow or broken connection, most often.
  ///
  /// Distinct from [failedToLoad] because nothing is wrong with the
  /// installation: a reload that reaches the core runs local mode again, so
  /// the user is told to check the connection, not that the core is broken.
  unreachable,

  /// Present, loadable, and offline mode can be offered.
  available;

  /// Whether local mode may be offered on the strength of this.
  bool get canRunOffline => this == CoreLibraryAvailability.available;

  /// Whether the user should be told something went wrong.
  ///
  /// Only [failedToLoad]. An installation that never carried the core has
  /// nothing to apologize for, and saying so would advertise a mode that was
  /// never on offer.
  bool get isFailure => this == CoreLibraryAvailability.failedToLoad;
}

/// The core library's file name on [isWindows].
///
/// Android loads the same `libfortuna_core.so` as Linux, packaged in the APK
/// for each ABI (`jniLibs/<abi>/`).
///
/// The name matches what `fortuna-api` publishes — it builds `fortuna_core`,
/// so that is what this side looks for. Vendoring is `UC-02`'s job; agreeing on
/// the name is this one's, because the probe cannot look for a file nobody has
/// named.
String coreLibraryFileName({required bool isWindows}) =>
    isWindows ? 'fortuna_core.dll' : 'libfortuna_core.so';

/// The offline database's file name when `FORTUNA_DB_PATH` names none.
const defaultDatabaseFileName = 'fortuna.db';

/// The database path handed to the core (#113).
///
/// [configured] is `FORTUNA_DB_PATH`. Empty means beside the executable, which
/// is what keeps a portable installation's data with it; the core requires an
/// actual path, so that default is resolved here rather than left empty.
///
/// [documentsDirectory] is the application's documents directory where the
/// platform gives it one that the data must live in — Android, whose
/// executable directory is the read-only installation. When it is given, the
/// default is `fortuna.db` there, which survives an update of the app.
///
/// [fixedPath] is a name the platform dictates, which wins over everything:
/// on the web the database lives in the browser's origin-private file system
/// under a plain name, and there is no directory to put in front of it.
String resolveDatabasePath({
  required String configured,
  required String executableDirectory,
  required String separator,
  String? documentsDirectory,
  String? fixedPath,
}) {
  if (fixedPath != null) return fixedPath;
  if (configured.isNotEmpty) return configured;
  final base = documentsDirectory ?? executableDirectory;
  final directory = base.endsWith(separator) ? base : '$base$separator';
  return '$directory$defaultDatabaseFileName';
}

/// [resolveDatabasePath] on this platform.
///
/// On Android this needs [preparePlatformDirectories] to have run first, which
/// `main` does before anything can ask for the core.
String platformDatabasePath(String configured) => resolveDatabasePath(
  configured: configured,
  executableDirectory: platformExecutableDirectory(),
  documentsDirectory: platformDocumentsDirectory(),
  fixedPath: platformFixedDatabasePath(),
  separator: platformPathSeparator(),
);

/// Resolves, once, the platform directories [platformDatabasePath] reads
/// synchronously: Android's documents directory comes from an asynchronous
/// platform call. Does nothing where there is none to resolve.
Future<void> preparePlatformDirectories() => platformPrepareDirectories();

/// Classifies an installation from facts about it, without touching the
/// platform.
///
/// Pulled out as a pure function so every branch — including the two that need
/// a broken library to reproduce — is reachable from a unit test.
///
/// [locatedAt] is the path the library was found at, or `null` when the search
/// found nothing. [open] attempts to load it and reports whether that worked.
///
/// [locatedByLoader] says [locatedAt] is a bare name for the platform's loader
/// to search for (Android, where the core sits in the APK's native library
/// directory), not a file found on disk. Then a failed open is the loader not
/// finding it — an APK built without the core, which is [absent] — since the
/// APK carries no ABI the core is not built for.
CoreLibraryAvailability classifyCoreLibrary({
  required bool platformSupportsOffline,
  required String? locatedAt,
  required bool Function(String path) open,
  bool locatedByLoader = false,
}) {
  if (!platformSupportsOffline) {
    return CoreLibraryAvailability.unsupportedPlatform;
  }
  if (locatedAt == null || locatedAt.isEmpty) {
    return CoreLibraryAvailability.absent;
  }
  if (open(locatedAt)) return CoreLibraryAvailability.available;
  return locatedByLoader
      ? CoreLibraryAvailability.absent
      : CoreLibraryAvailability.failedToLoad;
}

/// Where the web build serves the core from, relative to the page.
const webCoreLibraryPath = 'core/';

/// The web core's WebAssembly module, under [webCoreLibraryPath].
const webCoreModulePath = '${webCoreLibraryPath}fortuna_core_bg.wasm';

/// What a HEAD request for the web core's module answered: its status and its
/// `Content-Type`, or `null` where it sent none.
typedef WebCoreHead = ({int status, String? contentType});

/// The media types a server may send the web core's module with.
///
/// `application/wasm` is the module's own type, which lets the browser compile
/// it as it downloads. A server whose types do not know `.wasm` sends it as a
/// generic binary, and the core's loader (wasm-bindgen's) then falls back to
/// compiling it from its bytes, which works the same, only a little slower.
const webCoreModuleContentTypes = {
  'application/wasm',
  'application/octet-stream',
  'binary/octet-stream',
};

/// Whether the web core can run here, from facts about the browser.
///
/// [supported] is `Worker`, `WebAssembly` and the origin-private file system
/// all being present. [head] sends a HEAD request and returns its status and
/// content type; the module is checked because a deployment that does not
/// ship the core answers 404 for it, which is
/// [CoreLibraryAvailability.absent], not a failure. Only a 200 sent as one of
/// [webCoreModuleContentTypes] counts: a server that answers a missing file
/// with the app's page (a single-page-app fallback) sends `text/html`, and the
/// core would then fail on every request. Any exception, or a request still
/// pending after [timeout], is [CoreLibraryAvailability.unreachable], so a
/// hanging server cannot hold up the start of the app, and a slow connection
/// is not reported as a missing core.
Future<CoreLibraryAvailability> probeWebCore({
  required bool supported,
  required Future<WebCoreHead> Function(String url) head,
  Duration timeout = const Duration(seconds: 3),
}) async {
  if (!supported) return CoreLibraryAvailability.unsupportedPlatform;
  try {
    final answer = await head(webCoreModulePath).timeout(timeout);
    return answer.status == 200 && _isWasm(answer.contentType)
        ? CoreLibraryAvailability.available
        : CoreLibraryAvailability.absent;
  } on Object {
    return CoreLibraryAvailability.unreachable;
  }
}

/// Whether [contentType]'s media type, without its parameters and in any case,
/// is one of [webCoreModuleContentTypes].
bool _isWasm(String? contentType) =>
    contentType != null &&
    webCoreModuleContentTypes.contains(
      contentType.split(';').first.trim().toLowerCase(),
    );

/// Reports what this installation carries.
abstract interface class CoreLibraryProbe {
  CoreLibraryAvailability probe();

  /// Where the library was found, or `null` when there is none to open.
  ///
  /// The transport needs the path the probe already resolved; making it look
  /// again would be a second search that could disagree with the first.
  String? get libraryPath;
}

/// A probe that reports whatever it was told to. For tests, and for overriding
/// the answer in a build that should not go looking.
@immutable
class FixedCoreLibraryProbe implements CoreLibraryProbe {
  const FixedCoreLibraryProbe(this._availability, {this.libraryPath});

  final CoreLibraryAvailability _availability;

  @override
  final String? libraryPath;

  @override
  CoreLibraryAvailability probe() => _availability;
}

/// The probe for the platform this build runs on.
///
/// Resolves to the `dart:ffi` implementation where there is one, and to a
/// permanently-unsupported answer on the web.
CoreLibraryProbe defaultCoreLibraryProbe() => platformCoreLibraryProbe();
