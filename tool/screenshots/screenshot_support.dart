import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Which set of screenshots a run writes: `--dart-define=SHOTS=<set>`, and
/// `after` when the flag is absent.
const String screenshotSet = String.fromEnvironment(
  'SHOTS',
  defaultValue: 'after',
);

/// Loads the fonts a screenshot needs, so text is drawn with letters and
/// icons with glyphs instead of the test engine's boxes. Call it once, before
/// the first frame.
///
/// The application bundles no font of its own: every family of its
/// `FontManifest.json` is loaded (the Material and Cupertino icons), and
/// Roboto comes from the Flutter SDK's cache, which the Material text styles
/// name. The theme falls back to `monospace` for figures, which the test
/// engine has no face for: Roboto stands in.
///
/// The one place the fonts are chosen: once the application draws with the
/// design system's fonts, this is what loads them.
Future<void> loadScreenshotFonts() async {
  await _loadManifestFonts();
  await _loadRoboto();
}

Future<void> _loadManifestFonts() async {
  final manifest = await rootBundle.loadString('FontManifest.json');
  final families = jsonDecode(manifest) as List<dynamic>;

  for (final family in families) {
    final entry = family as Map<String, dynamic>;
    final loader = FontLoader(entry['family'] as String);

    for (final font in entry['fonts'] as List<dynamic>) {
      final asset = (font as Map<String, dynamic>)['asset'] as String;
      loader.addFont(rootBundle.load(asset));
    }

    await loader.load();
  }
}

Future<void> _loadRoboto() async {
  final root =
      Platform.environment['FLUTTER_ROOT'] ??
      '${Platform.environment['HOME']}/sdk/flutter';
  final directory = '$root/bin/cache/artifacts/material_fonts';
  final roboto = FontLoader('Roboto');
  final monospace = FontLoader('monospace');

  for (final weight in <String>['Regular', 'Medium', 'Bold']) {
    final file = File('$directory/Roboto-$weight.ttf');

    if (!file.existsSync()) {
      throw StateError('The font ${file.path} is missing.');
    }

    final data = ByteData.sublistView(file.readAsBytesSync());
    roboto.addFont(Future<ByteData>.value(data));
    monospace.addFont(Future<ByteData>.value(data));
  }

  await roboto.load();
  await monospace.load();
}

/// Gives the images on screen the real time they need to load and decode,
/// which `pumpAndSettle` does not wait for.
Future<void> _settleImages(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump();
}

/// The name a theme goes by in a capture's file and in a recorded fault.
String _themeName(Brightness brightness) =>
    brightness == Brightness.dark ? 'dark' : 'light';

/// The name a capture's file and its faults go by: `<name>_<theme>_<width>`.
String captureName(WidgetTester tester, String name) {
  final view = tester.view;
  final width = (view.physicalSize / view.devicePixelRatio).width.round();
  final theme = _themeName(tester.platformDispatcher.platformBrightness);
  return '${name}_${theme}_$width';
}

File _captureFile(String name, Brightness brightness, int width) => File(
  'build/screenshots/$screenshotSet/'
  '${name}_${_themeName(brightness)}_$width.png',
);

/// Deletes the file the capture [name] would be written to, so that a capture
/// that fails leaves no image of an earlier run behind it. Call it before the
/// screen is pumped.
void discardCapture(String name, Brightness brightness, int width) {
  final file = _captureFile(name, brightness, width);
  if (file.existsSync()) file.deleteSync();
}

/// Fails at once unless the run started at the repository's root: the
/// captures and the lists of faults are written to `build/screenshots/`,
/// relative to the directory the run started in.
void requireRepositoryRoot() {
  final pubspec = File('pubspec.yaml');
  if (!pubspec.existsSync() ||
      !pubspec.readAsStringSync().contains(
        RegExp(r'^name: fortuna_ui$', multiLine: true),
      ) ||
      !File('tool/screenshots/capture_test.dart').existsSync()) {
    throw StateError(
      'Run the screenshot harness from the root of fortuna-ui (where '
      'pubspec.yaml is), not from ${Directory.current.path}: '
      'flutter test tool/screenshots/capture_test.dart --dart-define=SHOTS=<set>',
    );
  }
}

/// Writes what the pumped window shows to
/// `build/screenshots/<set>/<name>_<theme>_<width>.png`, at one pixel per
/// logical pixel. The theme is the one the app resolved for itself, and the
/// width is the window's.
Future<void> capture(WidgetTester tester, String name) async {
  await _settleImages(tester);
  final view = tester.view;
  final size = view.physicalSize / view.devicePixelRatio;
  // The brightness the app resolved for itself, read where the screen is
  // drawn: the context at the end of the tree's first-child chain, which is
  // under the app's Theme whatever the widgets in between are.
  Element leaf = tester.binding.rootElement!;
  var more = true;
  while (more) {
    more = false;
    leaf.visitChildren((child) {
      if (!more) {
        leaf = child;
        more = true;
      }
    });
  }
  final resolved = Theme.of(leaf).brightness;
  final asked = tester.platformDispatcher.platformBrightness;
  if (resolved != asked) {
    throw StateError(
      'The capture "$name" asked for the ${_themeName(asked)} theme (the '
      "platform brightness the test set), but the app's tree resolved the "
      '${_themeName(resolved)} one, so it would be written under the wrong '
      'name.',
    );
  }
  final file = _captureFile(name, resolved, size.width.round());

  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;

  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & size, pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();

    file.parent.createSync(recursive: true);
    if (bytes == null) {
      throw StateError('Encoding ${file.path} as a PNG gave no bytes.');
    }

    file.writeAsBytesSync(bytes.buffer.asUint8List());
  });
}

// --- Faults -----------------------------------------------------------------
//
// Two lists, kept apart on purpose. A layout overflow is how the app looks
// today (its screens are not yet laid out for a phone): the capture is written
// with the overflow's stripes in it, the screen is listed in `overflows.txt`,
// and the run goes on. Anything else a screen throws, and anything a capture
// itself throws, is a capture that cannot be trusted: it is listed in
// `exceptions.txt` and fails its test.

File _faultFile(String name) => File('build/screenshots/$screenshotSet/$name');

final File _exceptionsFile = _faultFile('exceptions.txt');
final File _overflowsFile = _faultFile('overflows.txt');

int _exceptions = 0;
int _overflows = 0;

/// Deletes the set's `exceptions.txt` and `overflows.txt`, so an old run's
/// are never mistaken for this one's. Call it at the start of a run.
void clearRecordedFaults() {
  _exceptions = 0;
  _overflows = 0;
  for (final file in <File>[_exceptionsFile, _overflowsFile]) {
    if (file.existsSync()) file.deleteSync();
  }
}

void _append(File file, String line) {
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('$line\n', mode: FileMode.append);
}

/// Whether [details] is a layout overflow: the report a render object makes
/// when it is laid out larger than the room it was given ("A RenderFlex
/// overflowed by 98 pixels on the right."), and nothing else that happens to
/// use the word.
bool isOverflow(FlutterErrorDetails details) {
  final exception = details.exception;
  return exception is FlutterError &&
      RegExp(r'^A Render\w+ overflowed by ').hasMatch(exception.message);
}

/// The first line of [error] and, for an error the framework reports, the
/// widget that caused it, with the package and file it was created in when
/// the report says (`fortuna-ui/lib/…`, or a package's own for a widget the
/// framework builds, as a dropdown's row).
String describeFault(Object error, {FlutterErrorDetails? details}) {
  final lines = (details?.toString() ?? error.toString()).split('\n');
  final first = (details?.exceptionAsString() ?? error.toString())
      .split('\n')
      .first;
  final buffer = StringBuffer(first);
  final marker = lines.indexWhere(
    (line) => line.contains('error-causing widget was'),
  );

  if (marker >= 0 && marker + 1 < lines.length) {
    buffer.write(' | ${lines[marker + 1].trim()}');
    final created = lines
        .skip(marker + 1)
        .take(3)
        .map(
          (line) =>
              RegExp(r'[\w.-]+/lib/\S+:\d+:\d+').firstMatch(line)?.group(0),
        )
        .nonNulls;
    if (created.isNotEmpty) buffer.write(' at ${created.first}');
  }
  return buffer.toString();
}

/// Lists a layout overflow of the capture [capture] in `overflows.txt`.
void recordOverflow(String capture, FlutterErrorDetails details) {
  _append(
    _overflowsFile,
    '$capture: ${describeFault(details.exception, details: details)}',
  );
  _overflows++;
}

/// Lists a fault of the capture [capture] in `exceptions.txt`.
void recordException(String capture, String description) {
  _append(_exceptionsFile, '$capture: $description');
  _exceptions++;
}

/// Says loudly, at the end of a run, how many captures overflowed and how
/// many faults were recorded, and where each list is.
void reportRecordedFaults() {
  if (_overflows > 0) {
    // ignore: avoid_print
    print(
      '--- $_overflows layout overflow(s), drawn in their captures: '
      '${_overflowsFile.absolute.path}',
    );
  }
  if (_exceptions > 0) {
    // ignore: avoid_print
    print(
      '!!! $_exceptions exception(s) while capturing: '
      '${_exceptionsFile.absolute.path}',
    );
  }
}
