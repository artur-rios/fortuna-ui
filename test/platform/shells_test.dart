/// The platform shells: the web page and its manifest, and the Android, Linux
/// and Windows runners, with the icon set Bifrost renders for Fortuna. Only the
/// web build runs on every pull request, so these tests read the files and keep
/// what the other builds would show true.
library;

import 'dart:convert';
import 'dart:io';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Color;

import '../support/icon_fingerprints.dart';

/// [color] as CSS writes it, `#rrggbb` in lower case.
String _hex(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

/// Every file under [directory], as a path from the repository's root.
Iterable<File> _filesUnder(String directory) =>
    Directory(directory)
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => File(file.path));

void main() {
  group('The icon set', () {
    test('Given the icon set copied from Bifrost '
        'When each file is read '
        "Then its length and SHA-256 are Bifrost's", () {
      expect(iconFingerprints.keys.toSet(), iconSources.keys.toSet());
      for (final MapEntry(key: path, value: pinned)
          in iconFingerprints.entries) {
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: path);
        final bytes = file.readAsBytesSync();
        expect(bytes.length, pinned.length, reason: path);
        expect(fingerprint(bytes), pinned.sha256, reason: path);
      }
    });

    test('Given the design system checked out beside this repository '
        'When each icon file is compared with its source '
        'Then the bytes are equal', () {
      final dist = Directory('../bifrost/logos/fortuna/dist');
      if (!dist.existsSync()) return;

      for (final MapEntry(key: path, value: source) in iconSources.entries) {
        final original = File('${dist.path}/$source');
        if (!original.existsSync()) continue;
        expect(
          File(path).readAsBytesSync(),
          original.readAsBytesSync(),
          reason: path,
        );
      }
    });

    test("Given every file of the platform shells' icons "
        'When each is read '
        "Then none is Flutter's placeholder", () {
      final files = [
        ..._filesUnder('web'),
        ..._filesUnder(androidRes),
        ..._filesUnder('windows/runner/resources'),
        ..._filesUnder('linux/runner/resources'),
        ..._filesUnder('assets/brand'),
      ];
      expect(files, isNotEmpty);
      for (final file in files) {
        expect(
          flutterPlaceholders,
          isNot(contains(fingerprint(file.readAsBytesSync()))),
          reason: file.path,
        );
      }
    });
  });

  group('The web shell', () {
    final shell = File('web/index.html').readAsStringSync();
    final manifest = jsonDecode(
      File('web/manifest.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    test('Given the shell '
        'When it is read '
        'Then it links the SVG favicon, the 16, 32 and 48 px PNGs and the '
        'Apple touch icon', () {
      for (final link in [
        '<link rel="icon" type="image/svg+xml" href="favicon.svg"/>',
        '<link rel="icon" type="image/png" sizes="16x16" '
            'href="favicon-16.png"/>',
        '<link rel="icon" type="image/png" sizes="32x32" href="favicon.png"/>',
        '<link rel="icon" type="image/png" sizes="48x48" '
            'href="favicon-48.png"/>',
        '<link rel="apple-touch-icon" href="apple-touch-icon.png">',
      ]) {
        expect(shell, contains(link));
      }
      for (final name in [
        'favicon.svg',
        'favicon-16.png',
        'favicon.png',
        'favicon-48.png',
        'apple-touch-icon.png',
      ]) {
        final file = File('web/$name');
        expect(file.existsSync(), isTrue, reason: name);
        if (name.endsWith('.png')) {
          final (width, _) = pngSize(file.readAsBytesSync());
          final size = switch (name) {
            'favicon-16.png' => 16,
            'favicon.png' => 32,
            'favicon-48.png' => 48,
            _ => 180,
          };
          expect(width, size, reason: name);
        }
      }
    });

    test(
      'Given the shell '
      'When it is read '
      "Then it names a theme colour for each scheme, Bifrost's background",
      () {
        expect(
          shell,
          contains(
            '<meta name="theme-color" '
            'content="${_hex(BifrostNeutrals.light.background)}" '
            'media="(prefers-color-scheme: light)">',
          ),
        );
        expect(
          shell,
          contains(
            '<meta name="theme-color" '
            'content="${_hex(BifrostNeutrals.dark.background)}" '
            'media="(prefers-color-scheme: dark)">',
          ),
        );
        expect(RegExp('name="theme-color"').allMatches(shell), hasLength(2));
      },
    );

    test('Given the manifest '
        'When it is read '
        "Then it names the four icons and its colours are Bifrost's logo "
        'tile', () {
      final icons = (manifest['icons'] as List).cast<Map<String, dynamic>>();
      expect(
        [for (final icon in icons) icon['src']],
        [
          'icons/Icon-192.png',
          'icons/Icon-512.png',
          'icons/Icon-maskable-192.png',
          'icons/Icon-maskable-512.png',
        ],
      );
      expect(
        [for (final icon in icons) icon['purpose']],
        [null, null, 'maskable', 'maskable'],
      );
      for (final icon in icons) {
        final file = File('web/${icon['src']}');
        expect(file.existsSync(), isTrue, reason: '${icon['src']}');
        final (width, height) = pngSize(file.readAsBytesSync());
        expect(icon['sizes'], '${width}x$height', reason: '${icon['src']}');
      }
      expect(manifest['background_color'], _hex(bifrostLogoTile));
      expect(manifest['theme_color'], _hex(bifrostLogoTile));
      expect(manifest['name'], 'Fortuna');
      expect(manifest['short_name'], 'Fortuna');
    });

    test('Given the icon files under web '
        'When the shell and the manifest are read '
        'Then each is linked from one of them', () {
      final linked = {
        for (final match in RegExp(r'href="([^"]+)"').allMatches(shell))
          match.group(1)!,
        for (final icon in (manifest['icons'] as List))
          (icon as Map<String, dynamic>)['src'] as String,
      };
      final images = _filesUnder('web')
          .map((file) => file.path.substring('web/'.length))
          .where((path) => !path.startsWith('core/'))
          .where((path) => RegExp(r'\.(png|svg|ico)$').hasMatch(path));
      expect(images, isNotEmpty);
      for (final image in images) {
        expect(linked, contains(image), reason: image);
      }
    });

    test('Given the shell '
        'When it is read '
        'Then its title is Fortuna', () {
      expect(shell, contains('<title>Fortuna</title>'));
      expect(
        shell,
        contains('<meta name="apple-mobile-web-app-title" content="Fortuna">'),
      );
    });
  });

  group('The Android shell', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();

    test('Given the adaptive icon '
        'When it is read '
        'Then its background, foreground and monochrome layers name '
        'resources that exist', () {
      final xml = File('$androidRes/mipmap-anydpi-v26/ic_launcher.xml')
          .readAsStringSync();
      final background = File('$androidRes/values/ic_launcher_background.xml')
          .readAsStringSync();

      expect(xml, contains('<adaptive-icon'));
      expect(
        xml,
        contains(
          '<background android:drawable="@color/ic_launcher_background"',
        ),
      );
      expect(
        xml,
        contains(
          '<foreground android:drawable="@mipmap/ic_launcher_foreground"',
        ),
      );
      expect(
        xml,
        contains(
          '<monochrome android:drawable="@mipmap/ic_launcher_monochrome"',
        ),
      );
      expect(background, contains('name="ic_launcher_background"'));
      // Android writes the colour in upper case: Bifrost's logo tile.
      expect(background, contains('>${_hex(bifrostLogoTile).toUpperCase()}<'));
      expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));
    });

    test('Given each density '
        'When its icons are read '
        'Then the legacy icon is 48 dp and the two layers 108 dp', () {
      const scale = {
        'mdpi': 1.0,
        'hdpi': 1.5,
        'xhdpi': 2.0,
        'xxhdpi': 3.0,
        'xxxhdpi': 4.0,
      };
      expect(scale.keys, androidDensities);
      for (final MapEntry(key: density, value: factor) in scale.entries) {
        for (final layer in androidLayers) {
          final side = ((layer == 'ic_launcher' ? 48 : 108) * factor).round();
          final file = File('$androidRes/mipmap-$density/$layer.png');
          expect(file.existsSync(), isTrue, reason: '$density $layer');
          expect(pngSize(file.readAsBytesSync()), (
            side,
            side,
          ), reason: '$density $layer');
        }
      }
    });

    test('Given the Android manifest and build '
        'When they are read '
        'Then the label is Fortuna and the identity stays', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();

      expect(manifest, contains('android:label="Fortuna"'));
      expect(gradle, contains('namespace = "com.arturrios.fortuna_ui"'));
      expect(gradle, contains('applicationId = "com.arturrios.fortuna_ui"'));
    });
  });

  group('The desktop shells', () {
    test('Given the Linux runner '
        'When it is read '
        'Then the window wears the icon CMake installs beside the data', () {
      final cmake = File('linux/CMakeLists.txt').readAsStringSync();
      final runner = File('linux/runner/my_application.cc').readAsStringSync();

      expect(runner, contains('gtk_window_set_icon_from_file'));
      expect(runner, contains('"data", "app_icon.png"'));
      expect(
        cmake,
        contains(
          'install(FILES "\${CMAKE_CURRENT_SOURCE_DIR}/runner/resources/'
          'app_icon.png"\n'
          '  DESTINATION "\${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)',
        ),
      );
    });

    test('Given the Linux runner '
        'When it is read '
        'Then the window is named Fortuna and the identity stays', () {
      final cmake = File('linux/CMakeLists.txt').readAsStringSync();
      final runner = File('linux/runner/my_application.cc').readAsStringSync();

      expect(
        runner,
        contains('gtk_header_bar_set_title(header_bar, "Fortuna")'),
      );
      expect(runner, contains('gtk_window_set_title(window, "Fortuna")'));
      expect(cmake, contains('set(BINARY_NAME "fortuna_ui")'));
      expect(cmake, contains('set(APPLICATION_ID "com.arturrios.fortuna_ui")'));
    });

    test('Given the Windows runner '
        'When its resources are read '
        'Then the application icon is the file Bifrost rendered', () {
      final resources = File('windows/runner/Runner.rc').readAsStringSync();

      expect(
        resources,
        contains(
          r'IDI_APP_ICON            ICON                    '
          r'"resources\\app_icon.ico"',
        ),
      );
      expect(
        fingerprint(
          File('windows/runner/resources/app_icon.ico').readAsBytesSync(),
        ),
        iconFingerprints['windows/runner/resources/app_icon.ico']!.sha256,
      );
    });

    test('Given the Windows runner '
        'When it is read '
        'Then the window and its visible strings say Fortuna, and the '
        "executable's names stay", () {
      final main = File('windows/runner/main.cpp').readAsStringSync();
      final resources = File('windows/runner/Runner.rc').readAsStringSync();
      final cmake = File('windows/CMakeLists.txt').readAsStringSync();

      expect(main, contains('window.Create(L"Fortuna", origin, size)'));
      expect(resources, contains('VALUE "FileDescription", "Fortuna" "\\0"'));
      expect(resources, contains('VALUE "ProductName", "Fortuna" "\\0"'));
      expect(resources, contains('VALUE "InternalName", "fortuna_ui" "\\0"'));
      expect(
        resources,
        contains('VALUE "OriginalFilename", "fortuna_ui.exe" "\\0"'),
      );
      expect(cmake, contains('set(BINARY_NAME "fortuna_ui")'));
    });
  });

  group('The in-app mark', () {
    test('Given the pubspec '
        'When it is read '
        'Then it declares the mark, whose 2.0x and 3.0x variants sit beside '
        'it', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();

      expect(pubspec, contains('    - assets/brand/mark.png'));
      for (final (path, side) in [
        ('assets/brand/mark.png', 32),
        ('assets/brand/2.0x/mark.png', 64),
        ('assets/brand/3.0x/mark.png', 96),
      ]) {
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: path);
        expect(pngSize(file.readAsBytesSync()), (side, side), reason: path);
      }
    });
  });
}
