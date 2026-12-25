import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Every style of [theme]'s text theme, by its slot's name.
Map<String, TextStyle?> _styles(TextTheme theme) => {
  'displayLarge': theme.displayLarge,
  'displayMedium': theme.displayMedium,
  'displaySmall': theme.displaySmall,
  'headlineLarge': theme.headlineLarge,
  'headlineMedium': theme.headlineMedium,
  'headlineSmall': theme.headlineSmall,
  'titleLarge': theme.titleLarge,
  'titleMedium': theme.titleMedium,
  'titleSmall': theme.titleSmall,
  'bodyLarge': theme.bodyLarge,
  'bodyMedium': theme.bodyMedium,
  'bodySmall': theme.bodySmall,
  'labelLarge': theme.labelLarge,
  'labelMedium': theme.labelMedium,
  'labelSmall': theme.labelSmall,
};

void main() {
  group('FortunaTheme', () {
    final themes = {
      Brightness.light: FortunaTheme.light(),
      Brightness.dark: FortunaTheme.dark(),
    };

    for (final MapEntry(key: brightness, value: theme) in themes.entries) {
      test('Given the ${brightness.name} theme '
          'When its colours are read '
          "Then its primary is Bifrost's Fortuna accent", () {
        expect(theme.brightness, brightness);
        expect(
          theme.colorScheme.primary,
          BifrostAccents.fortuna.of(brightness),
        );
      });

      test('Given the ${brightness.name} theme '
          'When it is built '
          "Then it is Bifrost's own, in the Fortuna accent", () {
        final bifrost = brightness == Brightness.dark
            ? BifrostTheme.dark(accent: BifrostAccents.fortuna)
            : BifrostTheme.light(accent: BifrostAccents.fortuna);

        expect(theme, same(bifrost));
      });

      test('Given the ${brightness.name} theme '
          'When its text styles are read '
          'Then none falls back to a monospace family: figures are set in '
          "the design system's font", () {
        for (final MapEntry(key: slot, value: style) in _styles(
          theme.textTheme,
        ).entries) {
          expect(
            style?.fontFamilyFallback ?? const <String>[],
            isNot(contains('monospace')),
            reason: slot,
          );
        }
      });
    }
  });
}
