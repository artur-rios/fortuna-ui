import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';

void main() {
  group('coreLibraryFileName', () {
    test('Given each desktop platform '
        'When the core library is named '
        'Then it is the name fortuna-api publishes', () {
      expect(coreLibraryFileName(isWindows: true), 'fortuna_core.dll');
      expect(coreLibraryFileName(isWindows: false), 'libfortuna_core.so');
    });
  });

  group('probeWebCore', () {
    const wasm = (status: 200, contentType: 'application/wasm');

    test(
      'GivenAnUnsupportedBrowser_WhenProbed_ThenItIsUnsupportedPlatform',
      () async {
        final result = await probeWebCore(
          supported: false,
          head: (_) async => wasm,
        );
        expect(result, CoreLibraryAvailability.unsupportedPlatform);
      },
    );

    test('GivenTheCoreAssetsAreServed_WhenProbed_ThenItIsAvailable', () async {
      String? asked;
      final result = await probeWebCore(
        supported: true,
        head: (url) async {
          asked = url;
          return wasm;
        },
      );
      expect(result, CoreLibraryAvailability.available);
      expect(asked, 'core/fortuna_core_bg.wasm');
    });

    test('GivenTheModuleServedWithAContentTypeParameterOrInCapitals_'
        'WhenProbed_ThenItIsAvailable', () async {
      final result = await probeWebCore(
        supported: true,
        head: (_) async =>
            (status: 200, contentType: 'Application/WASM; charset=binary'),
      );
      expect(result, CoreLibraryAvailability.available);
    });

    test('GivenAServerThatServesTheModuleAsGenericBinary_'
        'WhenProbed_ThenItIsAvailable', () async {
      // A host whose types do not know .wasm sends it as a generic binary;
      // the core's loader then instantiates it from its bytes.
      for (final type in [
        'application/octet-stream',
        'binary/octet-stream',
        'Application/Octet-Stream; charset=binary',
      ]) {
        final result = await probeWebCore(
          supported: true,
          head: (_) async => (status: 200, contentType: type),
        );
        expect(result, CoreLibraryAvailability.available, reason: type);
      }
    });

    test('GivenAServerThatServesTheModuleAsText_'
        'WhenProbed_ThenItIsAbsent', () async {
      final result = await probeWebCore(
        supported: true,
        head: (_) async => (status: 200, contentType: 'text/plain'),
      );
      expect(result, CoreLibraryAvailability.absent);
    });

    test('GivenAServerAnsweringAMissingModuleWithItsHtmlPage_'
        'WhenProbed_ThenItIsAbsent', () async {
      // A single-page-app fallback answers every unknown path with
      // index.html, and 200.
      final result = await probeWebCore(
        supported: true,
        head: (_) async =>
            (status: 200, contentType: 'text/html; charset=utf-8'),
      );
      expect(result, CoreLibraryAvailability.absent);
    });

    test('GivenA200WithNoContentType_WhenProbed_ThenItIsAbsent', () async {
      final result = await probeWebCore(
        supported: true,
        head: (_) async => (status: 200, contentType: null),
      );
      expect(result, CoreLibraryAvailability.absent);
    });

    test('GivenTheCoreAssetsAre404_WhenProbed_ThenItIsAbsent', () async {
      final result = await probeWebCore(
        supported: true,
        head: (_) async => (status: 404, contentType: 'application/wasm'),
      );
      expect(result, CoreLibraryAvailability.absent);
    });

    test('GivenTheHeadRequestHangs_WhenProbed_ThenItIsUnreachable', () async {
      final result = await probeWebCore(
        supported: true,
        head: (_) => Completer<WebCoreHead>().future,
        timeout: const Duration(milliseconds: 10),
      );
      expect(result, CoreLibraryAvailability.unreachable);
    });

    test('GivenTheHeadRequestThrows_WhenProbed_ThenItIsUnreachable', () async {
      final result = await probeWebCore(
        supported: true,
        head: (_) async => throw Exception('offline'),
      );
      expect(result, CoreLibraryAvailability.unreachable);
    });
  });

  group('resolveDatabasePath', () {
    test('GivenAFixedPath_WhenResolved_ThenItWinsOverEverything', () {
      expect(
        resolveDatabasePath(
          configured: '/data/x.db',
          executableDirectory: '/app',
          separator: '/',
          fixedPath: 'fortuna.db',
        ),
        'fortuna.db',
      );
    });
  });

  group('classifyCoreLibrary', () {
    bool neverOpens(String path) => false;
    bool alwaysOpens(String path) => true;

    test('Given a platform that cannot host offline mode '
        'When the installation is classified '
        'Then the mode is not offered at all (UC-01 AF-03)', () {
      final availability = classifyCoreLibrary(
        platformSupportsOffline: false,
        locatedAt: '/anywhere/libfortuna_core.so',
        open: alwaysOpens,
      );

      expect(availability, CoreLibraryAvailability.unsupportedPlatform);
      expect(availability.canRunOffline, isFalse);
      // Nothing went wrong: the web was never going to offer this.
      expect(availability.isFailure, isFalse);
    });

    test('Given a desktop installation carrying no core library '
        'When it is classified '
        'Then the mode is absent rather than broken (UC-01 AF-03)', () {
      for (final located in [null, '']) {
        final availability = classifyCoreLibrary(
          platformSupportsOffline: true,
          locatedAt: located,
          open: alwaysOpens,
        );

        expect(availability, CoreLibraryAvailability.absent);
        expect(availability.canRunOffline, isFalse);
        expect(availability.isFailure, isFalse);
      }
    });

    test('Given a core library that is present and will not load '
        'When it is classified '
        'Then it is a failure the user is told about (UC-01 AF-04)', () {
      final availability = classifyCoreLibrary(
        platformSupportsOffline: true,
        locatedAt: '/opt/fortuna/libfortuna_core.so',
        open: neverOpens,
      );

      expect(availability, CoreLibraryAvailability.failedToLoad);
      expect(availability.canRunOffline, isFalse);
      expect(availability.isFailure, isTrue);
    });

    test('Given a core library that loads '
        'When it is classified '
        'Then local mode may be offered', () {
      final availability = classifyCoreLibrary(
        platformSupportsOffline: true,
        locatedAt: '/opt/fortuna/libfortuna_core.so',
        open: alwaysOpens,
      );

      expect(availability, CoreLibraryAvailability.available);
      expect(availability.canRunOffline, isTrue);
      expect(availability.isFailure, isFalse);
    });

    test('Given Android '
        'When the core library is classified with a library that opens '
        'Then it is available', () {
      // On Android the loader finds the library in the APK's native library
      // directory by its bare name, so that is what the probe hands over.
      final availability = classifyCoreLibrary(
        platformSupportsOffline: true,
        locatedAt: 'libfortuna_core.so',
        open: (_) => true,
      );

      expect(availability, CoreLibraryAvailability.available);
      expect(availability.canRunOffline, isTrue);
    });

    test('Given Android and an APK that does not carry the core '
        'When the core library is classified '
        'Then the mode is absent rather than broken (UC-01 AF-03)', () {
      // The bare name is handed to the loader, not found on disk, so a
      // failed open is the loader not finding it: an APK built without the
      // core (`flutter run`, a plain `flutter build apk`), not a broken one.
      final availability = classifyCoreLibrary(
        platformSupportsOffline: true,
        locatedAt: 'libfortuna_core.so',
        locatedByLoader: true,
        open: neverOpens,
      );

      expect(availability, CoreLibraryAvailability.absent);
      expect(availability.isFailure, isFalse);
    });

    test('Given an unsupported platform '
        'When it is classified '
        'Then loading is never attempted', () {
      var attempted = false;

      classifyCoreLibrary(
        platformSupportsOffline: false,
        locatedAt: '/anywhere/libfortuna_core.so',
        open: (_) {
          attempted = true;
          return true;
        },
      );

      expect(attempted, isFalse);
    });
  });

  group('FixedCoreLibraryProbe', () {
    test('Given a probe told what to report '
        'When it is asked '
        'Then it reports it', () {
      for (final availability in CoreLibraryAvailability.values) {
        expect(FixedCoreLibraryProbe(availability).probe(), availability);
      }
    });
  });

  group('resolveDatabasePath (#113)', () {
    test('Given no FORTUNA_DB_PATH '
        'When the database path is resolved '
        'Then it is fortuna.db beside the executable, absolute', () {
      expect(
        resolveDatabasePath(
          configured: '',
          executableDirectory: '/opt/fortuna',
          separator: '/',
        ),
        '/opt/fortuna/fortuna.db',
      );
      expect(
        resolveDatabasePath(
          configured: '',
          executableDirectory: r'C:\Fortuna',
          separator: r'\',
        ),
        r'C:\Fortuna\fortuna.db',
      );
    });

    test('Given a FORTUNA_DB_PATH '
        'When the database path is resolved '
        'Then it is used as given', () {
      expect(
        resolveDatabasePath(
          configured: '/data/mine.db',
          executableDirectory: '/opt/fortuna',
          separator: '/',
        ),
        '/data/mine.db',
      );
    });

    test('Given Android '
        'When the database path is resolved '
        'Then it is in the documents directory', () {
      // The executable's directory on Android is the read-only installation;
      // the data must survive an update, so it goes where the app's
      // documents do.
      expect(
        resolveDatabasePath(
          configured: '',
          executableDirectory: '/data/app/~~fortuna/lib/arm64',
          documentsDirectory: '/data/user/0/app/files',
          separator: '/',
        ),
        '/data/user/0/app/files/fortuna.db',
      );
    });

    test('Given Android and a FORTUNA_DB_PATH '
        'When the database path is resolved '
        'Then it is used as given', () {
      expect(
        resolveDatabasePath(
          configured: '/sdcard/mine.db',
          executableDirectory: '/data/app/~~fortuna/lib/arm64',
          documentsDirectory: '/data/user/0/app/files',
          separator: '/',
        ),
        '/sdcard/mine.db',
      );
    });

    test('Given an executable directory ending in a separator '
        'When the database path is resolved '
        'Then the separator is not doubled', () {
      expect(
        resolveDatabasePath(
          configured: '',
          executableDirectory: '/opt/fortuna/',
          separator: '/',
        ),
        '/opt/fortuna/fortuna.db',
      );
    });
  });
}
