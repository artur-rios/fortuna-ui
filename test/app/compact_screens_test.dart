/// Every screen of the app at a phone's width and at a desktop's, in both
/// themes: the real `FortunaApp`, routed to the screen's address and drawn
/// with the screenshot harness's fixtures (`test/support/app_fixtures.dart`).
///
/// In each window the screen must
///
/// - draw without an exception, a layout overflow included, and without a
///   call the fixtures do not answer;
/// - cut no text short of its line limit;
/// - put its content on the page's keyline: the left edge of each widget
///   named in the route's `keyline` is the left edge of the page's title (16
///   at 360 px, 40 from the content panel's edge at 1440 px);
/// - draw every button, checkbox and dropdown it shows at least 48 px high
///   (the test runs on a touch platform, where Bifrost's controls are
///   `BifrostSizes.controlTouch` high), and let each be scrolled to and
///   reached by a tap.
///
/// What it does not see, by design:
///
/// - items a lazy list has not built: only what the first screenful builds
///   (and what `ensureVisible` brings in) is measured;
/// - text clipped sideways inside a scroll view, such as the grid's columns
///   past the window's edge: clipping is not a cut line;
/// - the drill-down under the insight chart, which needs a tap on a bar to
///   appear;
/// - the width of a `DataTable`'s checkboxes: the table sizes its checkbox
///   column to the box (18) and its margins, whatever the tap target, so no
///   look of the screen's can make it 48 wide. The row around it is 60 high
///   and runs the table's width; the heading's select-all is the one that
///   stays narrow (a finding, reported).
///
/// A screen is added by adding its route to [_routes]: one line.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:bifrost_ui/testing.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_fixtures.dart';

/// A screen at its address, with the keys of the widgets that start on the
/// page's keyline: its first row or card, its filters, its form.
class _Route {
  const _Route(this.at, {this.keyline = const <String>[]});

  final String at;
  final List<String> keyline;
}

const List<_Route> _routes = <_Route>[
  // The money screens (insight, transactions, planning, recurring, holdings).
  _Route('/', keyline: ['position.card']),
  _Route('/insight', keyline: ['insight.grouping']),
  _Route('/transactions', keyline: ['transactions.filter.dates']),
  _Route('/transactions/new', keyline: ['recordTransaction.direction']),
  _Route('/transactions/t1', keyline: ['transaction.amount']),
  _Route('/transfers/new', keyline: ['recordTransfer.origin']),
  _Route('/installments/new', keyline: ['recordInstallment.total']),
  _Route('/budgets', keyline: ['budgets.item.b1']),
  _Route('/goals', keyline: ['goals.item.g1']),
  _Route('/recurring', keyline: ['recurring.item.r1']),
  _Route('/accounts', keyline: ['accounts.item.a1']),
  _Route('/credit-cards', keyline: ['cards.item.c1']),
  _Route('/credit-cards/c1/statements', keyline: ['statements.item.s1']),
  _Route('/credit-cards/c1/statements/s1', keyline: ['statement.charge.ch1']),
  _Route('/investments', keyline: ['investments.item.i1']),
  _Route('/investments/i1', keyline: ['investment.valuation']),
];

const Key _chartBars = Key('chart.bars');

const List<Size> _windows = <Size>[Size(360, 760), Size(1440, 900)];

/// Texts that are cut short by design, matched against the whole text, each
/// with why. None is today.
final List<(RegExp, String)> _cutByDesign = <(RegExp, String)>[];

/// Every text on screen that ran past its line limit, and is not cut by
/// design.
///
/// Two kinds of label are left out, both cut on purpose:
/// - the compact bar's: Bifrost keeps a destination's label on one line and
///   ends it in an ellipsis (its `docs/layout.md`), which cuts "Transactions"
///   at 360 px;
/// - a bar chart's, under `chart.bars`: each keeps to the room between its
///   bar and the next, and the legend below the chart carries it whole.
List<String> _cut(WidgetTester tester) {
  final inBar = <Finder>[find.byType(NavigationBar), find.byKey(_chartBars)]
      .expand(
        (cutting) => find
            .descendant(of: cutting, matching: find.byType(RichText))
            .evaluate(),
      )
      .map((element) => element.renderObject)
      .toSet();

  return <String>[
    for (final paragraph
        in tester.allRenderObjects.whereType<RenderParagraph>())
      if (paragraph.didExceedMaxLines && !inBar.contains(paragraph))
        if (paragraph.text.toPlainText() case final text
            when !_cutByDesign.any((entry) => entry.$1.hasMatch(text)))
          text,
  ];
}

/// The controls of every kind the screen shows: Material's buttons (filled,
/// outlined, text, segmented and icon buttons are all `ButtonStyleButton`s),
/// the icon button itself, the floating action button, the checkbox and the
/// dropdown, bare or in a form field (whose `DropdownButton` it builds).
final Finder _buttons = find.byWidgetPredicate(
  (widget) =>
      widget is ButtonStyleButton ||
      widget is IconButton ||
      widget is FloatingActionButton ||
      widget is Checkbox ||
      widget is DropdownButton,
);

String _describe(Element element) {
  final key = element.widget.key;
  final texts = find
      .descendant(
        of: find.byElementPredicate((e) => e == element),
        matching: find.byType(Text),
      )
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .nonNulls;
  return '${element.widget.runtimeType}'
      '${key == null ? '' : ' $key'}'
      '${texts.isEmpty ? '' : ' "${texts.join(' ')}"'}';
}

void main() {
  // The app's own typefaces, so that text is as wide as the app draws it: the
  // test font's square glyphs would overflow where Geist does not, and fit
  // where it would not.
  setUpAll(loadBifrostFonts);

  // FR-TB-08 at a phone's width: the grid keeps its table, wider than the
  // window, and only the grid's own box scrolls sideways.
  testWidgets('Given the transactions in a 360 by 760 window '
      'When the grid is wider than the window '
      'Then only the grid scrolls sideways, and the page keeps the '
      "window's width (FR-TB-08)", (tester) async {
    final container = fixtureContainer(repositories: fixtureRepositories());
    await pumpFixtureApp(
      tester,
      container,
      at: '/transactions',
      session: owner,
      size: _windows.first,
    );

    final sideways = find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable &&
          axisDirectionToAxis(widget.axisDirection) == Axis.horizontal,
    );
    final grid = find.byKey(const Key('transactions.grid'));
    expect(sideways, findsOneWidget);
    expect(find.ancestor(of: grid, matching: sideways), findsOneWidget);
    expect(tester.getSize(sideways).width, _windows.first.width);
    expect(
      tester.state<ScrollableState>(sideways).position.maxScrollExtent,
      greaterThan(0),
      reason: 'the grid is wider than the window, and scrolls in its box',
    );
    expect(
      tester.getSize(find.byType(Scaffold).last).width,
      _windows.first.width,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  // The record button floats over the grid: scrolled to its end, the last
  // row comes clear of it, as a list's last card does.
  for (final window in _windows) {
    testWidgets('Given the transactions in a ${window.width.toInt()} by '
        '${window.height.toInt()} window '
        'When the grid is scrolled to its end '
        'Then its last row is clear of the record button', (tester) async {
      final container = fixtureContainer(repositories: fixtureRepositories());
      await pumpFixtureApp(
        tester,
        container,
        at: '/transactions',
        session: owner,
        size: window,
      );

      final grid = find.byKey(const Key('transactions.grid'));
      final downward = find.ancestor(
        of: grid,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
        ),
      );
      final scroll = tester.state<ScrollableState>(downward.first);
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();

      // A row runs the grid's width; its height is the step between two
      // rows' checkboxes.
      final boxes = find.descendant(of: grid, matching: find.byType(Checkbox));
      final last = tester.getCenter(boxes.last);
      final step =
          last.dy - tester.getCenter(boxes.at(boxes.evaluate().length - 2)).dy;
      final viewport = tester.getRect(downward.first);
      final row = Rect.fromLTRB(
        viewport.left,
        last.dy - step / 2,
        viewport.right,
        last.dy + step / 2,
      );
      final button = tester.getRect(
        find.byKey(const Key('transactions.record')),
      );

      expect(
        row.overlaps(button),
        isFalse,
        reason: 'the last row $row is under the record button $button',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    });
  }

  for (final route in _routes) {
    for (final brightness in Brightness.values) {
      for (final window in _windows) {
        final size = '${window.width.round()} by ${window.height.round()}';
        testWidgets(
          'Given the screen at ${route.at} in the ${brightness.name} theme '
          'When it is drawn in a $size window '
          'Then nothing overflows, throws or is cut short, its content sits '
          'on the keyline, and every button is 48 high and reachable',
          (tester) async {
            tester.platformDispatcher.platformBrightnessTestValue = brightness;
            addTearDown(
              tester.platformDispatcher.clearPlatformBrightnessTestValue,
            );
            unansweredCalls.clear();
            final container = fixtureContainer(
              repositories: fixtureRepositories(),
            );

            await pumpFixtureApp(
              tester,
              container,
              at: route.at,
              session: owner,
              size: window,
            );

            final thrown = tester.takeException();
            expect(thrown, isNull, reason: '$thrown');
            expect(unansweredCalls, isEmpty);
            expect(
              _cut(tester),
              isEmpty,
              reason: 'texts cut short by their line limit',
            );

            // The keyline: the title's left edge, and each named widget's.
            final bar = tester.widget<AppBar>(find.byType(AppBar).first);
            final title = tester.getTopLeft(find.byWidget(bar.title!)).dx;
            final page = find
                .ancestor(
                  of: find.byType(AppBar).first,
                  matching: find.byType(Scaffold),
                )
                .first;
            expect(
              title - tester.getTopLeft(page).dx,
              tester.element(page).bifrostPageInset,
              reason: "the title starts at the page's inset",
            );
            if (window.width < 840) {
              expect(title, BifrostSizes.pageInsetCompact);
            } else {
              expect(
                title - tester.getTopLeft(page).dx,
                BifrostSizes.pageInsetExpanded,
              );
            }
            for (final key in route.keyline) {
              final target = find.byKey(Key(key));
              expect(target, findsOneWidget, reason: key);
              expect(
                tester.getTopLeft(target).dx,
                moreOrLessEquals(title),
                reason: '$key starts where the title does',
              );
            }

            // Every control: 48 high (a checkbox 48 wide as well), and
            // reachable.
            final buttons = _buttons.evaluate().toList();
            for (final element in buttons) {
              if (!element.mounted) continue;
              final button = find.byElementPredicate((e) => e == element);
              final what = _describe(element);
              expect(
                tester.getSize(button).height,
                greaterThanOrEqualTo(BifrostSizes.controlTouch),
                reason: '$what is too short',
              );
              if (element.widget is Checkbox &&
                  find
                      .ancestor(of: button, matching: find.byType(DataTable))
                      .evaluate()
                      .isEmpty) {
                expect(
                  tester.getSize(button).width,
                  greaterThanOrEqualTo(BifrostSizes.controlTouch),
                  reason: '$what is too narrow',
                );
              }
              await tester.ensureVisible(button);
              await tester.pumpAndSettle();
              expect(
                button.hitTestable(),
                findsOneWidget,
                reason: '$what cannot be reached',
              );
            }

            await tester.pumpWidget(const SizedBox.shrink());
            container.dispose();
          },
        );
      }
    }
  }
}
