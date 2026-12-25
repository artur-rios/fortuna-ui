import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/theme.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/features/insight/data/aggregation_repository.dart';
import 'package:fortuna_ui/features/insight/ui/aggregation_chart.dart';
import 'package:fortuna_ui/features/preferences/data/currency_repository.dart';
import 'package:material_ui/material_ui.dart';

import '../holdings/accounts_test.dart' show FakeCurrencies;
import 'aggregation_test.dart' show aggregation, bucket;

/// The WCAG contrast ratio of two opaque colours.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final (light, dark) = la > lb ? (la, lb) : (lb, la);
  return (light + 0.05) / (dark + 0.05);
}

/// Pumps [value] as the insight screen draws it, on a scaffold, in [theme],
/// in a window [width] wide.
Future<void> _pumpChart(
  WidgetTester tester,
  Aggregation value,
  ThemeData theme, {
  double width = 1200,
}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currencyRepositoryProvider.overrideWithValue(FakeCurrencies()),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      ],
      child: MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: AggregationChart(aggregation: value),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The colour of the axis label [label] drawn inside the chart [chart] (the
/// line chart may draw a label at more than one tick: the first will do).
Color? _labelColour(WidgetTester tester, Key chart, String label) => tester
    .widget<Text>(
      find.descendant(of: find.byKey(chart), matching: find.text(label)).first,
    )
    .style
    ?.color;

void main() {
  // FR-CH-09: legible in both themes. The series is a graphical object the
  // reader needs, so it meets 3:1 against the surface it is drawn on; the
  // axis labels are text, so they meet 4.5:1. The grid carries no figure
  // (FR-CH-08: there is no value axis to read it against), so it is the
  // theme's hairline, which no theme draws at 3:1.
  final themes = {
    Brightness.light: FortunaTheme.light(),
    Brightness.dark: FortunaTheme.dark(),
  };

  for (final MapEntry(key: brightness, value: theme) in themes.entries) {
    final scheme = theme.colorScheme;
    final surface = theme.scaffoldBackgroundColor;

    group('AggregationChart in the ${brightness.name} theme', () {
      testWidgets('Given a categorical aggregation '
          'When it is drawn '
          "Then the bars, the grid and the labels take the theme's primary, "
          'outline variant and muted text, and the bars and labels are '
          'legible on the surface (FR-CH-09)', (tester) async {
        await _pumpChart(tester, aggregation(), theme);

        final data = tester
            .widget<BarChart>(find.byKey(const Key('chart.bars')))
            .data;
        final bar = data.barGroups.first.barRods.first.color!;
        final grid = data.gridData.getDrawingHorizontalLine(0.25).color;
        final label = _labelColour(
          tester,
          const Key('chart.bars'),
          'Groceries',
        );

        expect(bar, scheme.primary);
        expect(grid, scheme.outlineVariant);
        expect(label, scheme.onSurfaceVariant);
        expect(_contrast(bar, surface), greaterThanOrEqualTo(3));
        expect(_contrast(label!, surface), greaterThanOrEqualTo(4.5));
      });

      testWidgets('Given a temporal aggregation '
          'When it is drawn '
          "Then the line, the grid and the labels take the theme's primary, "
          'outline variant and muted text, and the line and labels are '
          'legible on the surface (FR-CH-09)', (tester) async {
        await _pumpChart(
          tester,
          aggregation(
            grouping: Grouping.period,
            buckets: [
              bucket(label: 'Jan', share: '0.2'),
              bucket(label: 'Feb', share: '0.5'),
            ],
          ),
          theme,
        );

        final data = tester
            .widget<LineChart>(find.byKey(const Key('chart.line')))
            .data;
        final line = data.lineBarsData.first.color!;
        final grid = data.gridData.getDrawingHorizontalLine(0.25).color;
        final label = _labelColour(tester, const Key('chart.line'), 'Jan');

        expect(line, scheme.primary);
        expect(grid, scheme.outlineVariant);
        expect(label, scheme.onSurfaceVariant);
        expect(_contrast(line, surface), greaterThanOrEqualTo(3));
        expect(_contrast(label!, surface), greaterThanOrEqualTo(4.5));
      });

      for (final width in [360.0, 1440.0]) {
        testWidgets('Given two long category names side by side in a window '
            '${width.round()} wide '
            'When they are drawn '
            'Then each label ends before the next one starts rather than '
            "being drawn over its neighbour's (FR-CH-09)", (tester) async {
          const labels = [
            'Housing',
            'Condominium fees and building maintenance and repairs',
            'Health insurance, pharmacy and dental appointments',
            'Leisure',
          ];
          await _pumpChart(
            tester,
            aggregation(buckets: [for (final l in labels) bucket(label: l)]),
            theme,
            width: width,
          );

          final drawn = [
            for (final label in labels)
              tester.getRect(
                find.descendant(
                  of: find.byKey(const Key('chart.bars')),
                  matching: find.text(label),
                ),
              ),
          ];

          for (var i = 0; i + 1 < drawn.length; i++) {
            expect(
              drawn[i].right,
              lessThanOrEqualTo(drawn[i + 1].left),
              reason:
                  '"${labels[i]}" ends at ${drawn[i].right}, past the '
                  'start of "${labels[i + 1]}" at ${drawn[i + 1].left}',
            );
          }
        });
      }
    });
  }
}
