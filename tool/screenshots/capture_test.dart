// Captures the application's main screens, in both themes and three window
// sizes, and the other screens, dialogs and overlays at the narrowest and the
// widest (under `extra/`), as PNG files:
//
//   flutter test tool/screenshots/capture_test.dart --dart-define=SHOTS=before
//
// The files are written to `build/screenshots/<SHOTS>/` (see `capture`). A
// screen laid out wider than its window is drawn as it overflows and listed in
// `overflows.txt`; anything else a capture throws is listed in
// `exceptions.txt` and fails its test (see `screenshot_support.dart`). It
// lives outside `test/` on purpose: neither `tool/test_bundles.dart` nor the
// normal run picks it up, and it asserts nothing about the look.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'screens.dart';
import 'screenshot_support.dart';

const List<Size> _sizes = <Size>[
  Size(360, 760),
  Size(768, 1024),
  Size(1440, 900),
];

const List<(String, Brightness)> _themes = <(String, Brightness)>[
  ('light', Brightness.light),
  ('dark', Brightness.dark),
];

void main() {
  final bannerAllowed = WidgetsApp.debugAllowBannerOverride;
  setUpAll(() async {
    requireRepositoryRoot();
    // The debug banner is not part of what the app looks like.
    WidgetsApp.debugAllowBannerOverride = false;
    await loadScreenshotFonts();
    clearRecordedFaults();
  });
  tearDownAll(() {
    WidgetsApp.debugAllowBannerOverride = bannerAllowed;
    reportRecordedFaults();
  });

  for (final screen in mainScreens) {
    for (final (themeName, brightness) in _themes) {
      for (final size in _sizes) {
        _shoot(screen, screen.name, themeName, brightness, size);
      }
    }
  }
  // The other screens, at a phone's and a desktop's width.
  for (final screen in extraScreens) {
    for (final (themeName, brightness) in _themes) {
      for (final size in [_sizes.first, _sizes.last]) {
        _shoot(screen, 'extra/${screen.name}', themeName, brightness, size);
      }
    }
  }
}

/// Draws [screen] in the theme and window size and writes it under [name].
void _shoot(
  Screen screen,
  String name,
  String themeName,
  Brightness brightness,
  Size size,
) {
  testWidgets('$name $themeName ${size.width.round()}', (tester) async {
    // flutter_test paints every elevation shadow as a solid black outline;
    // the application draws a soft one. Put back before the framework checks
    // its debug variables.
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    discardCapture(name, brightness, size.width.round());

    // What the framework reports while the screen is drawn is kept here and
    // sorted below, rather than failing the test at the first overflow.
    final reported = <FlutterErrorDetails>[];
    final faults = <String>[];
    final handler = FlutterError.onError;
    FlutterError.onError = reported.add;
    unansweredCalls.clear();
    final container = screenContainer(screen);

    try {
      await pumpScreen(tester, screen, container, size);
      await screen.act?.call(tester);
      // Looked for before the shot; what is not there yet is looked for
      // further down the screen once the shot is taken.
      final missing = missingExpectations(screen);
      await capture(tester, name);
      for (final text in await stillMissing(tester, missing)) {
        faults.add('Expected the screen to show "$text", and it does not.');
      }
    } on Object catch (error) {
      faults.add(describeFault(error));
    } finally {
      FlutterError.onError = handler;
    }

    // Sorted and described while the tree they name is still there.
    final shot = captureName(tester, name);
    for (final details in reported) {
      if (isOverflow(details)) {
        recordOverflow(shot, details);
      } else {
        faults.add(describeFault(details.exception, details: details));
      }
    }
    for (final call in unansweredCalls.toSet()) {
      faults.add('Not answered by the fixtures: $call');
    }
    for (final fault in faults) {
      recordException(shot, fault);
    }

    // The tree and its providers go before the test ends, and with them the
    // timers the screens keep (polls, reminders).
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();

    if (faults.isNotEmpty) {
      fail('$shot: ${faults.join('\n')}');
    }
  });
}
