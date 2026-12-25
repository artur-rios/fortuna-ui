/// Fortuna's icon set, pinned by length and SHA-256, so a test that needs
/// nothing outside this repository can tell the logo from Flutter's
/// placeholder (or from any other file put in its place).
///
/// The files come from the design system: Bifrost renders them into
/// `logos/fortuna/dist/` and this repository keeps a byte-for-byte copy of
/// each ([iconSources] says which file goes where; the app does not fetch them
/// at build time). The table below was generated from that `dist/`, not from
/// the copies, at the Bifrost commit [iconSetCommit] names, so the tests show
/// each copy is still Bifrost's file.
///
/// When Bifrost renders the set again: copy the files of its
/// `logos/fortuna/dist/` here as [iconSources] maps them, then refresh the
/// table (between the markers below) with, from this repository's root and
/// with Bifrost's checkout beside it:
///
///     dart run test/support/icon_fingerprints.dart --write [<dist>]
///     dart format test/support/icon_fingerprints.dart
///
/// `<dist>` defaults to `../bifrost/logos/fortuna/dist`. Without `--write` it
/// prints the table instead of rewriting this file.
library;

import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;

void main(List<String> arguments) {
  final paths = arguments.where((a) => !a.startsWith('--')).toList();
  final dist = paths.isEmpty ? '../bifrost/logos/fortuna/dist' : paths.first;
  final commit = Process.runSync('git', [
    '-C',
    dist,
    'log',
    '-1',
    '--format=%H',
    '--',
    '.',
  ]).stdout.toString().trim();

  final table = StringBuffer()
    ..writeln(
      '/// The Bifrost commit whose `logos/fortuna/dist/` the table was',
    )
    ..writeln('/// generated from.')
    ..writeln("const iconSetCommit = '$commit';")
    ..writeln()
    ..writeln(
      "/// Each file's path here to the length and SHA-256 of Bifrost's.",
    )
    ..writeln(
      'const iconFingerprints = <String, ({int length, String sha256})>{',
    );
  for (final MapEntry(key: path, value: source) in iconSources.entries) {
    final bytes = File('$dist/$source').readAsBytesSync();
    table.writeln(
      "  '$path': (length: ${bytes.length}, sha256: '${fingerprint(bytes)}'),",
    );
  }
  table.writeln('};');

  if (!arguments.contains('--write')) {
    stdout.write(table);
    return;
  }
  final file = File('test/support/icon_fingerprints.dart');
  final source = file.readAsStringSync();
  const begin = '// BEGIN TABLE\n';
  const end = '// END TABLE';
  final start = source.lastIndexOf(begin);
  final stop = source.lastIndexOf(end);
  file.writeAsStringSync(
    '${source.substring(0, start + begin.length)}$table'
    '${source.substring(stop)}',
  );
}

/// The Android densities, from the smallest.
const androidDensities = ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'];

/// The Android layers of each density: the legacy icon, then the adaptive
/// icon's foreground and monochrome layers.
const androidLayers = [
  'ic_launcher',
  'ic_launcher_foreground',
  'ic_launcher_monochrome',
];

/// Where the Android resources live.
const androidRes = 'android/app/src/main/res';

/// Every file of the set: its path in this repository to its path in
/// Bifrost's `logos/fortuna/dist/`.
final iconSources = <String, String>{
  for (final name in [
    'favicon.svg',
    'favicon.png',
    'favicon-16.png',
    'favicon-48.png',
    'apple-touch-icon.png',
    'icons/Icon-192.png',
    'icons/Icon-512.png',
    'icons/Icon-maskable-192.png',
    'icons/Icon-maskable-512.png',
  ])
    'web/$name': 'web/$name',
  for (final density in androidDensities)
    for (final layer in androidLayers)
      '$androidRes/mipmap-$density/$layer.png':
          'android/res/mipmap-$density/$layer.png',
  '$androidRes/mipmap-anydpi-v26/ic_launcher.xml':
      'android/res/mipmap-anydpi-v26/ic_launcher.xml',
  '$androidRes/values/ic_launcher_background.xml':
      'android/res/values/ic_launcher_background.xml',
  'windows/runner/resources/app_icon.ico': 'windows/app_icon.ico',
  'linux/runner/resources/app_icon.png': 'linux/icon-256.png',
  'assets/brand/mark.png': 'flutter/mark.png',
  'assets/brand/2.0x/mark.png': 'flutter/2.0x/mark.png',
  'assets/brand/3.0x/mark.png': 'flutter/3.0x/mark.png',
};

/// The SHA-256 of [bytes], as 64 hex digits.
String fingerprint(List<int> bytes) => sha256.convert(bytes).toString();

/// The width and height a PNG's header (IHDR) declares.
(int, int) pngSize(List<int> bytes) {
  int word(int at) =>
      bytes[at] << 24 |
      bytes[at + 1] << 16 |
      bytes[at + 2] << 8 |
      bytes[at + 3];
  return (word(16), word(20));
}

/// The SHA-256 of the icons `flutter create` writes (Flutter 3.50.1's
/// templates): none may remain in the application.
const flutterPlaceholders = {
  // web/favicon.png
  '7ab2525f4b86b65d3e4c70358a17e5a1aaf6f437f99cbcc046dad73d59bb9015',
  // web/icons/Icon-192.png
  '3dce99077602f70421c1c6b2a240bc9b83d64d86681d45f2154143310c980be3',
  // web/icons/Icon-512.png
  'baccb205ae45f0b421be1657259b4943ac40c95094ab877f3bcbe12cd544dcbe',
  // web/icons/Icon-maskable-192.png
  'd2c842e22a9f4ec9d996b23373a905c88d9a203b220c5c151885ad621f974b5c',
  // web/icons/Icon-maskable-512.png
  '6aee06cdcab6b2aef74b1734c4778f4421d2da100b0ff9e52b21b55240202929',
  // android mipmap-mdpi/ic_launcher.png
  'c7c0c0189145e4e32a401c61c9bdc615754b0264e7afae24e834bb81049eaf81',
  // android mipmap-hdpi/ic_launcher.png
  '6a7c8f0d703e3682108f9662f813302236240d3f8f638bb391e32bfb96055fef',
  // android mipmap-xhdpi/ic_launcher.png
  'e14aa40904929bf313fded22cf7e7ffcbf1d1aac4263b5ef1be8bfce650397aa',
  // android mipmap-xxhdpi/ic_launcher.png
  '4d470bf22d5c17d84edc5f82516d1ba8a1c09559cd761cefb792f86d9f52b540',
  // android mipmap-xxxhdpi/ic_launcher.png
  '3c34e1f298d0c9ea3455d46db6b7759c8211a49e9ec6e44b635fc5c87dfb4180',
  // windows/runner/resources/app_icon.ico
  'c098d3fc85cacff98b8e69811b48e9f0d852fcee278132d794411d978869cbf8',
};

// BEGIN TABLE
/// The Bifrost commit whose `logos/fortuna/dist/` the table was
/// generated from.
const iconSetCommit = '8a53d8cdfebe9a90aca402e51bed6c83a4b3d5b1';

/// Each file's path here to the length and SHA-256 of Bifrost's.
const iconFingerprints = <String, ({int length, String sha256})>{
  'web/favicon.svg': (
    length: 451,
    sha256: '4bb0afb352d461de23632c8f6d804aba9944e4021d647e32c4a16ffa42cdc74e',
  ),
  'web/favicon.png': (
    length: 1050,
    sha256: '7c86d7f27741b6f9d5ce26db89ece3a7c59ef4275ad9741d5f15fec743c1909a',
  ),
  'web/favicon-16.png': (
    length: 479,
    sha256: '0aafb94d83e764401c0e57fac8dfcde4c19c6d02ea294972fee3585dbeb4355a',
  ),
  'web/favicon-48.png': (
    length: 1504,
    sha256: '1cabcdef94b917c56c7addee3a9917703458c16554596570a4ef92f0b8d09ef7',
  ),
  'web/apple-touch-icon.png': (
    length: 4191,
    sha256: 'ef74aa31f901803f31efbf70bb8c04d05a30d75fcde43c76ee23bef7e6ba23e8',
  ),
  'web/icons/Icon-192.png': (
    length: 5836,
    sha256: 'a8c721765a98d9216529c374e07634442e93d7f4df55fe926719da245987632a',
  ),
  'web/icons/Icon-512.png': (
    length: 15801,
    sha256: '344f5bf95e38132dd9f66679ae21a32d85903523b5bc8adce6791b8eba3488a9',
  ),
  'web/icons/Icon-maskable-192.png': (
    length: 3892,
    sha256: '6dbea05e0a7e0156dddaef6b67c72a2cde4d05b5a61537f2886585c865a1f63c',
  ),
  'web/icons/Icon-maskable-512.png': (
    length: 10784,
    sha256: '7a03809f04ec712c5886b88b6b19c16cfb33230e85bbb39e23c6b79db218deac',
  ),
  'android/app/src/main/res/mipmap-mdpi/ic_launcher.png': (
    length: 1504,
    sha256: '1cabcdef94b917c56c7addee3a9917703458c16554596570a4ef92f0b8d09ef7',
  ),
  'android/app/src/main/res/mipmap-mdpi/ic_launcher_foreground.png': (
    length: 2141,
    sha256: '705ca2edacfe86d61a9ea4a25a4d09c4b3069c663df4ef672a2bde3580bb40e3',
  ),
  'android/app/src/main/res/mipmap-mdpi/ic_launcher_monochrome.png': (
    length: 1785,
    sha256: 'a0daa27b85696bc68bd208aff57782ecd04059a335afae5dc307a60da0be0758',
  ),
  'android/app/src/main/res/mipmap-hdpi/ic_launcher.png': (
    length: 2226,
    sha256: '265cf264f52d70cf6ddbecaf018c4cef857fcfa4b368a1525c8b3c489d022226',
  ),
  'android/app/src/main/res/mipmap-hdpi/ic_launcher_foreground.png': (
    length: 3257,
    sha256: 'ec4456dd22fab80f099d073f9e794d1b7fdbc4a2d0ca64e68f6f5724e73f8890',
  ),
  'android/app/src/main/res/mipmap-hdpi/ic_launcher_monochrome.png': (
    length: 2900,
    sha256: 'abdd28974634bde396e99ea1d9a0b96523083bbb377b1de7247c3660c8aa12b5',
  ),
  'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png': (
    length: 2940,
    sha256: '321fcba63cad4c5a25d580a39d1a09a17ac31c706f19df80f986bd79a566d4a3',
  ),
  'android/app/src/main/res/mipmap-xhdpi/ic_launcher_foreground.png': (
    length: 4208,
    sha256: 'dbf7f5e7cdc293bb03536c37fbf06ba7a56f192bd54433b01a8fb10cf6c5bb07',
  ),
  'android/app/src/main/res/mipmap-xhdpi/ic_launcher_monochrome.png': (
    length: 3825,
    sha256: '0fa58331d0d30e91b52295f4b322872e0710e6f316ef61ef66594cff9af60d4d',
  ),
  'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png': (
    length: 4350,
    sha256: '88d8ce438b9ec63de9d3beae6b9395245e9051add523bc33e4c8a73197d794be',
  ),
  'android/app/src/main/res/mipmap-xxhdpi/ic_launcher_foreground.png': (
    length: 6483,
    sha256: '12d9382fbe78fae1d519a70e2d4328c101243575c77661f83d023294bf7e42b4',
  ),
  'android/app/src/main/res/mipmap-xxhdpi/ic_launcher_monochrome.png': (
    length: 5829,
    sha256: 'c7644deb60fa603391dd23fb2cbf5253dba70d24ab1c373b172a461732183e37',
  ),
  'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png': (
    length: 5836,
    sha256: 'a8c721765a98d9216529c374e07634442e93d7f4df55fe926719da245987632a',
  ),
  'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_foreground.png': (
    length: 8865,
    sha256: '7efef408df3116b73a8dfc8871490671a2e3a2332bce327875f172efadeb26fa',
  ),
  'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_monochrome.png': (
    length: 8229,
    sha256: 'f85ad398bca4d57ecdfd1347be39b325f9f0401628a242f8e0c54c2b239a1491',
  ),
  'android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml': (
    length: 334,
    sha256: 'cee3ff6c73e61072d4f99f71d5311df6de2540630951b0f9fbd4fc4bb010f62f',
  ),
  'android/app/src/main/res/values/ic_launcher_background.xml': (
    length: 121,
    sha256: 'bdc156c64b290182553e5a506bacce00962633865d6902fde9ddd4491e22bc43',
  ),
  'windows/runner/resources/app_icon.ico': (
    length: 50867,
    sha256: '4583c131fe35588a7b6ee06200467ad42f5b1c00b3d96d396b852f265dbca766',
  ),
  'linux/runner/resources/app_icon.png': (
    length: 7845,
    sha256: '08e0390c0ea01a88ec66a70d67b7b4ac5fd9c2ebe0b9c220bb46fea8e61e8085',
  ),
  'assets/brand/mark.png': (
    length: 1050,
    sha256: '7c86d7f27741b6f9d5ce26db89ece3a7c59ef4275ad9741d5f15fec743c1909a',
  ),
  'assets/brand/2.0x/mark.png': (
    length: 2029,
    sha256: '431c9f5ddb1a7c92328c5acd8e58e2a77fa7862ac2db4f0c151b3d0fb011ceaa',
  ),
  'assets/brand/3.0x/mark.png': (
    length: 2940,
    sha256: '321fcba63cad4c5a25d580a39d1a09a17ac31c706f19df80f986bd79a566d4a3',
  ),
};
// END TABLE
