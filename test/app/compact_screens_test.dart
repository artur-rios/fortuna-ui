/// Every screen of the app at a phone's width, at a desktop's, and at the two
/// edges of the band between (840 px, where the sidebar first opens and
/// leaves the title the least room, and 1024 px), in both themes: the real
/// `FortunaApp`, routed to the screen's address and drawn with the screenshot
/// harness's fixtures (`test/support/app_fixtures.dart`).
///
/// In each window the screen must
///
/// - draw without an exception, a layout overflow included, and without a
///   call the fixtures do not answer;
/// - cut no text short of its line limit;
/// - put its content on the page's keyline: the left edge of each widget
///   named in the route's `keyline` is the left edge of the page's title (16
///   at 360 px, 40 from the content panel's edge from 840 px);
/// - draw every button, checkbox and dropdown it shows at least 48 px high
///   (the test runs on a touch platform, where Bifrost's controls are
///   `BifrostSizes.controlTouch` high), and let each be scrolled to and
///   reached by a tap (in a tab, scrolled up or down only: sideways would
///   turn the tab).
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
/// A screen is added by adding its route to [_routes]: one line. Rows with no
/// key of their own are named by a text in them (`rows:`), and a screen that
/// never comes to rest (an import still running) is drawn for a fixed second
/// (`settles: false`).
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:bifrost_ui/testing.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_fixtures.dart';

/// A screen at its address, with the keys of the widgets that start on the
/// page's keyline: its first row or card, its filters, its form.
class _Route {
  const _Route(
    this.at, {
    this.keyline = const <String>[],
    this.rows = const <String>[],
    this.settles = true,
    this.session = owner,
  });

  final String at;
  final List<String> keyline;

  /// Texts whose row starts on the keyline, for rows with no key of their
  /// own: the nearest list tile, card or button around the text (a tile
  /// drawn in a card is the card's row). A list tile's row starts where its
  /// leading widget does, or its title without one.
  final List<String> rows;

  /// Whether the screen comes to rest. One showing work in progress (an
  /// import still running) animates for as long as it is shown, and is drawn
  /// for a fixed second instead, as the harness does.
  final bool settles;

  /// Who is signed in: the account owner, or the administrator for the
  /// administration's screens.
  final SessionState session;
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
  // Records and connections (categories, labels, ingestion, lifecycle,
  // audit).
  _Route('/categories', rows: ['Housing']),
  _Route('/labels', rows: ['reimbursable']),
  _Route('/imports', rows: ['112 rows read so far'], settles: false),
  _Route('/imports/new', rows: ['Spreadsheet']),
  _Route(
    '/imports/job-6c21/records',
    keyline: ['records.readOnlyNotice', 'records.item.1'],
  ),
  _Route('/connections', rows: [connectionName], settles: false),
  _Route('/sources', keyline: ['sources.item.pluggy']),
  _Route('/deleted', keyline: ['deleted.item.d1']),
  _Route('/audit', rows: ['Any period', 'RecordTransaction · Transaction']),
  // Settings, billing, the device, privacy and administration.
  _Route('/settings', rows: ['Match the system', 'English (United States)']),
  _Route(
    '/settings/security',
    keyline: ['twoFactor.status', 'twoFactor.enable'],
  ),
  _Route('/settings/billing', keyline: ['billing.settings.changePlan']),
  _Route('/plans', rows: ['Sync']),
  _Route('/settings/device', keyline: ['localCopy.notOffered']),
  _Route('/settings/device/conflicts'),
  _Route('/privacy', keyline: ['privacy.controller']),
  _Route('/admin', rows: ['Instance', 'import-queue'], session: administrator),
  _Route('/admin/users', keyline: ['billing.users.u1'], session: administrator),
];

/// A dialog a screen opens: where, what opens it (a widget's key after `#`,
/// else a tooltip), and what holds it on a phone.
class _DialogAct {
  const _DialogAct(
    this.at,
    this.opener,
    this.container, {
    this.session = owner,
  });

  final String at;
  final String opener;
  final Type container;
  final SessionState session;
}

const List<_DialogAct> _dialogActs = <_DialogAct>[
  _DialogAct('/categories', 'Edit Groceries', Dialog),
  _DialogAct('/categories', 'Delete Housing', BottomSheet),
  _DialogAct('/accounts', '#accounts.add', Dialog),
  _DialogAct('/credit-cards', '#cards.add', Dialog),
  _DialogAct('/investments', '#investments.add', Dialog),
  _DialogAct('/goals', '#goals.add', Dialog),
  _DialogAct('/budgets', '#budgets.add', Dialog),
  _DialogAct('/recurring', '#recurring.add', Dialog),
  _DialogAct('/transactions/t1', '#transaction.edit', Dialog),
  _DialogAct(
    '/credit-cards/c1/statements/s1',
    '#statement.settle',
    BottomSheet,
  ),
  _DialogAct('/investments/i1', '#investment.recordMovement', BottomSheet),
  _DialogAct(
    '/admin/users',
    '#billing.users.u1.grant',
    BottomSheet,
    session: administrator,
  ),
];

const Key _chartBars = Key('chart.bars');

/// The phone first: the tests that need one window take it.
const List<Size> _windows = <Size>[
  Size(360, 760),
  Size(840, 900),
  Size(1024, 768),
  Size(1440, 900),
];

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
/// dropdown, bare or in a form field (whose `DropdownButton` it builds), and
/// the dropdown menu.
///
/// A dropdown menu's own arrow (an icon button) is left out: Material pads it
/// 4 px inside the field's 48 px suffix box, so it is 40 high, and the whole
/// field around it opens the menu. The field is measured instead (a finding,
/// reported). So is a checkbox list tile's box: Material shrinks the box to
/// its 40 px glyph there, because the whole row, the tile, is its target; the
/// tile is measured.
final Finder _buttons = find.byElementPredicate((element) {
  final widget = element.widget;
  final isControl =
      widget is ButtonStyleButton ||
      widget is IconButton ||
      widget is FloatingActionButton ||
      widget is Checkbox ||
      widget is CheckboxListTile ||
      widget is DropdownButton ||
      widget is DropdownMenu;
  if (!isControl || widget is DropdownMenu || widget is CheckboxListTile) {
    return isControl;
  }
  var inMenu = false;
  element.visitAncestorElements((ancestor) {
    inMenu =
        ancestor.widget is DropdownMenu || ancestor.widget is CheckboxListTile;
    return !inMenu;
  });
  return !inMenu;
});

/// Where the row around [text] starts: the leading widget of its list tile
/// (or the tile's title, without one), else the left edge of the nearest card
/// or button around it.
double _rowStart(WidgetTester tester, String text) {
  final found = find.text(text, findRichText: true);
  expect(found, findsWidgets, reason: text);
  Element? row;
  found.evaluate().first.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is ListTile || widget is Card || widget is ButtonStyleButton) {
      row = ancestor;
      return false;
    }
    return true;
  });
  expect(row, isNotNull, reason: '$text is in no tile, card or button');
  // A list tile drawn in a card: the card is the row.
  if (row!.widget is ListTile) {
    row!.visitAncestorElements((ancestor) {
      if (ancestor.widget is Card) {
        row = ancestor;
        return false;
      }
      return true;
    });
  }
  final widget = row!.widget;
  if (widget is ListTile) {
    final start = widget.leading ?? widget.title!;
    return tester.getTopLeft(find.byWidget(start)).dx;
  }
  return tester.getTopLeft(find.byElementPredicate((e) => e == row)).dx;
}

/// Scrolls [control] into view. In a tab, only up and down: a tab view
/// scrolled sideways turns to the next tab, taking the control with it, which
/// is not how anyone reaches a control on the tab they are on.
Future<void> _scrollTo(WidgetTester tester, Finder control) async {
  if (find
      .ancestor(of: control, matching: find.byType(TabBarView))
      .evaluate()
      .isEmpty) {
    await tester.ensureVisible(control);
    return;
  }
  final element = control.evaluate().single;
  final scrollable = Scrollable.maybeOf(element, axis: Axis.vertical);
  if (scrollable == null) return;
  await scrollable.position.ensureVisible(element.renderObject!);
}

/// Lets the screen come to rest, or, for one that never does, draws it for
/// a fixed second.
Future<void> _settle(WidgetTester tester, _Route route) async {
  if (route.settles) {
    await tester.pumpAndSettle();
  } else {
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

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

  // Two-factor authentication as Settings opens it: pushed, with a back
  // button beside its title, which leaves the title less room than the same
  // screen opened by its address.
  for (final window in _windows) {
    testWidgets('Given Settings in a ${window.width.toInt()} by '
        '${window.height.toInt()} window '
        'When two-factor authentication is opened from it '
        'Then its title, beside the back button, is not cut short', (
      tester,
    ) async {
      final container = fixtureContainer(repositories: fixtureRepositories());
      await pumpFixtureApp(
        tester,
        container,
        at: '/settings',
        session: owner,
        size: window,
      );

      // Below the lazy list's first screenful: scrolled to.
      final tile = find.byKey(const Key('settings.twoFactor'));
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find
            .ancestor(
              of: find.text('Match the system'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('twoFactor.status')), findsOneWidget);
      expect(find.byType(BackButton), findsOneWidget);
      expect(_cut(tester), isEmpty, reason: 'texts cut short');

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    });
  }

  // The dialogs on a phone: a form full screen, a confirmation (and a short
  // pick with no keyboard) a bottom sheet, and the sheets the screens open
  // themselves. None overflows or cuts its text, its full-screen title
  // included, and each of its buttons is 48 high.
  for (final act in _dialogActs) {
    for (final brightness in Brightness.values) {
      testWidgets('Given ${act.at} in the ${brightness.name} theme in a 360 '
          'by 760 window '
          'When ${act.opener} is opened '
          'Then its ${act.container} draws without an exception or a cut '
          'text, and its buttons are 48 high', (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        unansweredCalls.clear();
        final fixtures = fixtureContainer(repositories: fixtureRepositories());
        await pumpFixtureApp(
          tester,
          fixtures,
          at: act.at,
          session: act.session,
          size: _windows.first,
        );

        final opener = act.opener.startsWith('#')
            ? find.byKey(Key(act.opener.substring(1)))
            : find.byTooltip(act.opener);
        await tester.ensureVisible(opener.first);
        await tester.pumpAndSettle();
        await tester.tap(opener.first);
        await tester.pumpAndSettle();

        final thrown = tester.takeException();
        expect(thrown, isNull, reason: '$thrown');
        expect(unansweredCalls, isEmpty);
        final dialog = find.byType(act.container);
        expect(dialog, findsOneWidget);
        expect(_cut(tester), isEmpty, reason: 'texts cut short');
        final buttons = find.descendant(of: dialog, matching: _buttons);
        expect(buttons, findsWidgets);
        for (final element in buttons.evaluate()) {
          expect(
            tester.getSize(find.byElementPredicate((e) => e == element)).height,
            greaterThanOrEqualTo(BifrostSizes.controlTouch),
            reason: '${_describe(element)} is too short',
          );
        }

        await tester.pumpWidget(const SizedBox.shrink());
        fixtures.dispose();
      });
    }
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
              session: route.session,
              size: window,
              settles: route.settles,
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
            for (final text in route.rows) {
              expect(
                _rowStart(tester, text),
                moreOrLessEquals(title),
                reason: 'the row of "$text" starts where the title does',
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
              await _scrollTo(tester, button);
              await _settle(tester, route);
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
