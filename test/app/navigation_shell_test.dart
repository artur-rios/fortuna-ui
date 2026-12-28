/// The signed-in navigation on Bifrost's shell (#111): a bottom bar with
/// **More** below `wideLayoutWidth`, a sidebar on Bifrost's floating panel
/// from it, and the screen kept whole when the window crosses from one to the
/// other.
///
/// The application is `router_test.dart`'s, with its routing and its guard.
library;

import 'dart:convert';
import 'dart:io';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/navigation_shell.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/app/theme.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/categories/data/category_repository.dart';
import 'package:fortuna_ui/features/holdings/data/account_repository.dart';
import 'package:fortuna_ui/features/holdings/data/credit_card_repository.dart';
import 'package:fortuna_ui/features/planning/data/budget_repository.dart';
import 'package:fortuna_ui/features/planning/ui/budgets_screen.dart';
import 'package:fortuna_ui/features/session/ui/sign_out_action.dart';
import 'package:fortuna_ui/features/transactions/data/transaction_repository.dart';
import 'package:fortuna_ui/features/transactions/ui/record_transaction_screen.dart';
import 'package:fortuna_ui/shared/widgets/brand.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/holdings/accounts_test.dart' show FakeAccounts, account;
import '../features/planning/budgets_test.dart' show FakeBudgets, budget;
import '../features/transactions/record_transaction_test.dart'
    show FakeCards, FakeCategories, FakeTransactions, treeWith;
import 'router_test.dart' show locationOf, pumpApp;

const _owner = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'owner',
);

const _admin = SignedIn(
  role: Role.instanceAdministrator,
  mode: AppMode.connected,
  subjectReference: 'admin',
);

/// Opens the application at [at], signed in as [session], in a window of
/// [size].
Future<GoRouter> _open(
  WidgetTester tester,
  String at,
  Size size, {
  SessionState session = _owner,
  List<Override> extra = const [],
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final (_, router) = await pumpApp(
    tester,
    session: session,
    at: at,
    extra: extra,
  );
  return router;
}

void _resize(WidgetTester tester, Size size) => tester.view.physicalSize = size;

Finder get _rail => find.byType(NavigationRail);

/// The texts of the destinations [within] shows, top to bottom.
List<String> _labelsIn(WidgetTester tester, Finder within, List<String> all) {
  final shown = [
    for (final label in all)
      if (find
          .descendant(
            of: within,
            matching: find.text(label),
            skipOffstage: false,
          )
          .evaluate()
          .isNotEmpty)
        label,
  ];
  double top(String label) => tester
      .getTopLeft(
        find.descendant(
          of: within,
          matching: find.text(label),
          skipOffstage: false,
        ),
      )
      .dy;
  return shown..sort((a, b) => top(a).compareTo(top(b)));
}

/// A transparent pixel, standing in for the mark's image.
final _pixel = MemoryImage(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAAAABJRU5ErkJggg==',
  ),
);

Future<void> _pumpBrand(WidgetTester tester, FortunaBrand brand) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Center(child: brand)),
      ),
    );

void main() {
  final ownerLabels = [for (final d in ownerDestinations) d.label];

  group('A compact window', () {
    testWidgets('Given an owner in a window narrower than the wide layout '
        'When the navigation is shown '
        'Then a bottom bar holds the first four destinations and More, and '
        'More lists the rest', (tester) async {
      await _open(tester, Routes.home, const Size(400, 900));

      final bar = find.byType(NavigationBar);
      expect(bar, findsOneWidget);
      expect(_rail, findsNothing);
      final inBar = tester
          .widgetList<NavigationDestination>(
            find.descendant(
              of: bar,
              matching: find.byType(NavigationDestination),
            ),
          )
          .map((d) => d.label)
          .toList();
      expect(inBar, [...ownerLabels.take(compactBarDestinations), 'More']);

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();

      for (final label in ownerLabels.skip(compactBarDestinations)) {
        expect(find.widgetWithText(ListTile, label), findsOneWidget);
      }
    });
  });

  group('A wide window', () {
    testWidgets('Given an owner in a window as wide as the wide layout '
        'When the navigation is shown '
        "Then a sidebar on Bifrost's floating panel names all eighteen "
        'destinations under the brand and marks the selected one', (
      tester,
    ) async {
      await _open(tester, Routes.budgets, const Size(1280, 900));

      expect(_rail, findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(
        find.ancestor(of: _rail, matching: find.byType(BifrostPanel)),
        findsOneWidget,
      );
      expect(tester.widget<NavigationRail>(_rail).extended, isTrue);
      expect(_labelsIn(tester, _rail, ownerLabels), ownerLabels);
      expect(
        find.descendant(of: _rail, matching: find.text('Fortuna')),
        findsOneWidget,
      );
      expect(
        tester.widget<NavigationRail>(_rail).selectedIndex,
        ownerLabels.indexOf('Budgets'),
      );
    });

    testWidgets('Given an owner in a short wide window (1280 by 600) '
        'When they scroll the sidebar to its last destination and open it '
        'Then it is reached, and stays in view and selected once its screen '
        'opens', (tester) async {
      final router = await _open(tester, Routes.home, const Size(1280, 600));
      final last = find.descendant(
        of: _rail,
        matching: find.text(ownerLabels.last),
      );
      final list = find.descendant(
        of: _rail,
        matching: find.byType(Scrollable),
      );

      expect(last.hitTestable(), findsNothing);
      await tester.scrollUntilVisible(last, 100, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(last);
      await tester.pumpAndSettle();

      expect(locationOf(router), Routes.privacy);
      final viewport = tester.getRect(list);
      final shown = tester.getRect(last);
      expect(shown.top, greaterThanOrEqualTo(viewport.top));
      expect(shown.bottom, lessThanOrEqualTo(viewport.bottom));
      expect(
        tester.widget<NavigationRail>(_rail).selectedIndex,
        ownerLabels.length - 1,
      );
    });
  });

  group("The administrator's navigation", () {
    const health = 'Instance health';
    const users = 'Users';
    final all = {health, users, ...ownerLabels}.toList();

    for (final payments in [false, true]) {
      final expected = [health, if (payments) users, 'Settings', 'Privacy'];

      testWidgets('Given an instance administrator on an instance '
          '${payments ? 'that takes' : 'without'} payments '
          'When the navigation is shown in a wide and a compact window '
          'Then it lists ${expected.join(', ')} and no More', (tester) async {
        await _open(
          tester,
          Routes.admin,
          const Size(1280, 900),
          session: _admin,
          extra: [
            offerProvider.overrideWith(
              (ref) async => payments
                  ? const ServerOffer(paymentsEnabled: true, plans: [])
                  : null,
            ),
          ],
        );

        expect(_labelsIn(tester, _rail, all), expected);

        _resize(tester, const Size(400, 900));
        await tester.pumpAndSettle();

        final bar = find.byType(NavigationBar);
        expect(
          tester
              .widgetList<NavigationDestination>(
                find.descendant(
                  of: bar,
                  matching: find.byType(NavigationDestination),
                ),
              )
              .map((d) => d.label),
          expected,
        );
      });
    }
  });

  group('Crossing the wide layout', () {
    testWidgets('Given an owner typing into a transaction, scrolled down a '
        'little '
        'When the window crosses the wide layout and back '
        'Then the form keeps its state, the text typed, the focus and the '
        'scroll position', (tester) async {
      const compact = Size(800, 600);
      const wide = Size(1000, 600);
      await _open(
        tester,
        Routes.recordTransaction,
        compact,
        extra: [
          transactionRepositoryProvider.overrideWithValue(FakeTransactions()),
          accountRepositoryProvider.overrideWithValue(
            FakeAccounts(onList: () => Success([account()])),
          ),
          creditCardRepositoryProvider.overrideWithValue(FakeCards()),
          categoryRepositoryProvider.overrideWithValue(
            FakeCategories(tree: treeWith(['Groceries'])),
          ),
        ],
      );

      final amount = find.byKey(const Key('recordTransaction.amount'));
      await tester.enterText(amount, '12.34');
      await tester.pump();
      final state = tester.state(find.byType(RecordTransactionScreen));
      final list = find
          .descendant(
            of: find.byType(RecordTransactionScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      tester.state<ScrollableState>(list).position.jumpTo(40);
      await tester.pump();

      void expectKept(String when) {
        expect(
          tester.state(find.byType(RecordTransactionScreen)),
          same(state),
          reason: when,
        );
        final field = tester.widget<EditableText>(
          find.descendant(of: amount, matching: find.byType(EditableText)),
        );
        expect(field.controller.text, '12.34', reason: when);
        expect(field.focusNode.hasFocus, isTrue, reason: when);
        expect(
          tester.state<ScrollableState>(list).position.pixels,
          40,
          reason: when,
        );
      }

      expectKept('before');
      for (final (size, layout) in [
        (wide, NavigationRail),
        (compact, NavigationBar),
        (wide, NavigationRail),
      ]) {
        _resize(tester, size);
        await tester.pumpAndSettle();
        expect(find.byType(layout), findsOneWidget);
        expectKept('at ${size.width.round()}');
      }
    });
  });

  group('The brand', () {
    testWidgets('Given no mark '
        'When the brand is drawn '
        'Then it is the name alone, with no empty image in its place', (
      tester,
    ) async {
      await _pumpBrand(tester, const FortunaBrand(mark: null));

      expect(find.text('Fortuna'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(
        tester.getCenter(find.text('Fortuna')).dx,
        tester.getCenter(find.byType(FortunaBrand)).dx,
      );
    });

    testWidgets('Given a mark '
        'When the brand is drawn '
        'Then the mark comes first, a 32 px square centred on the name, and '
        'the name 12 px after it', (tester) async {
      await _pumpBrand(tester, FortunaBrand(mark: _pixel));

      final mark = tester.getRect(find.byKey(const Key('brand.mark')));
      final name = tester.getRect(find.text('Fortuna'));
      final brand = tester.getRect(find.byType(FortunaBrand));
      expect(mark.size, const Size.square(BifrostSpace.s32));
      expect(mark.left, brand.left);
      expect(name.left - mark.right, BifrostSpace.s12);
      expect(mark.center.dy, closeTo(name.center.dy, 0.5));
      expect(
        tester.widget<Image>(find.byKey(const Key('brand.mark'))).image,
        _pixel,
      );
    });

    test('Given the mark the application ships '
        'When it is looked up '
        "Then it is Bifrost's mark, an image the application has on disk", () {
      final mark = fortunaMark;

      expect(mark, const AssetImage('assets/brand/mark.png'));
      expect(File((mark as AssetImage).assetName).existsSync(), isTrue);
    });

    testWidgets('Given an owner in a desktop window '
        'When the sidebar is shown '
        "Then its brand draws Fortuna's mark at 32 px before the name", (
      tester,
    ) async {
      await _open(tester, Routes.budgets, const Size(1440, 900));

      final brand = find.byType(FortunaBrand);
      final mark = find.descendant(
        of: brand,
        matching: find.byKey(const Key('brand.mark')),
      );
      expect(mark, findsOneWidget);
      expect(tester.widget<Image>(mark).image, fortunaMark);
      expect(tester.getSize(mark), const Size.square(BifrostSpace.s32));
      expect(
        tester.getRect(mark).right,
        lessThan(tester.getRect(find.byKey(const Key('brand.name'))).left),
      );
    });
  });

  group('The page bar', () {
    /// The content panel [screen] is drawn on.
    Rect panelOf(WidgetTester tester, Finder screen) => tester.getRect(
      find.ancestor(of: screen, matching: find.byType(BifrostPanel)),
    );

    Rect titleOf(WidgetTester tester, String title) => tester.getRect(
      find.descendant(of: find.byType(AppBar), matching: find.text(title)),
    );

    testWidgets('Given an owner on Budgets in a desktop window '
        'When the screen is shown '
        "Then the bar's title and the list start at the same x, the page "
        'inset into the panel', (tester) async {
      await _open(
        tester,
        Routes.budgets,
        const Size(1440, 900),
        extra: [
          budgetRepositoryProvider.overrideWithValue(
            FakeBudgets(onList: () => Success([budget()])),
          ),
          categoryRepositoryProvider.overrideWithValue(
            FakeCategories(tree: treeWith(['Groceries'])),
          ),
        ],
      );

      final panel = panelOf(tester, find.byType(BudgetsScreen));
      final title = titleOf(tester, 'Budgets');
      final card = tester.getRect(find.byKey(const Key('budgets.item.b1')));

      expect(title.left - panel.left, BifrostSizes.pageInsetExpanded);
      expect(card.left, title.left);
      expect(panel.right - card.right, BifrostSizes.pageInsetExpanded);
    });

    testWidgets('Given an owner on a screen whose bar has actions in a '
        'desktop window '
        'When the screen is shown '
        "Then the last action's glyph ends as far from the panel's right edge "
        'as the title starts from its left', (tester) async {
      await _open(
        tester,
        Routes.categories,
        const Size(1440, 900),
        extra: [
          categoryRepositoryProvider.overrideWithValue(
            FakeCategories(tree: treeWith(['Groceries'])),
          ),
        ],
      );

      final panel = panelOf(tester, find.byType(AppBar));
      final title = titleOf(tester, 'Categories');
      final glyph = tester.getRect(
        find.descendant(
          of: find.byType(SignOutAction),
          matching: find.byType(Icon),
        ),
      );

      expect(panel.right - glyph.right, title.left - panel.left);
    });
  });

  group('The window class above the router', () {
    /// A window [width] wide and tall enough that only its width matters.
    Future<GoRouter> openApp(
      WidgetTester tester,
      String at,
      double width, {
      SessionState session = const SignedOut(),
      List<Override> extra = const [],
    }) async {
      tester.view
        ..physicalSize = Size(width, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (_, router) = await pumpApp(
        tester,
        session: session,
        at: at,
        extra: extra,
        wholeApp: true,
      );
      return router;
    }

    BifrostPanel frameOf(WidgetTester tester) =>
        tester.widget<BifrostPanel>(find.byType(BifrostPanel));

    final email = find.byKey(const Key('signIn.email'));

    testWidgets('Given the application signed out in a window 800 wide '
        'When the sign-in is shown '
        'Then its frame is the compact one, as everywhere below the wide '
        'layout: the card on the page rather than floating, its fields on '
        "the compact page inset, the card no wider than a form's fields", (
      tester,
    ) async {
      await openApp(tester, Routes.signIn, 800);

      final field = tester.getRect(email);
      final card = tester.getRect(
        find.ancestor(of: email, matching: find.byType(BifrostPanel)),
      );

      expect(frameOf(tester).floating, isFalse);
      expect(field.left - card.left, BifrostSizes.pageInsetCompact);
      expect(card.right - field.right, BifrostSizes.pageInsetCompact);
      expect(card.width, BifrostSizes.formMax);
      expect(card.left, 800 - card.right);
    });

    testWidgets('Given the application signed out in a window as wide as '
        'the wide layout '
        'When the sign-in is shown '
        'Then its card floats on the ground', (tester) async {
      await openApp(tester, Routes.signIn, wideLayoutWidth);

      expect(frameOf(tester).floating, isTrue);
    });

    testWidgets('Given the application signed out in a window 800 wide '
        'When Plans is shown '
        "Then its bar is the compact one, a phone's height", (tester) async {
      await openApp(
        tester,
        Routes.plans,
        800,
        extra: [
          offerProvider.overrideWith(
            (ref) async => const ServerOffer(paymentsEnabled: true, plans: []),
          ),
        ],
      );
      // The theme's own bar, as a phone draws it.
      final compactHeight =
          FortunaTheme.light().appBarTheme.toolbarHeight ?? kToolbarHeight;

      expect(tester.getSize(find.byType(AppBar)).height, compactHeight);
    });

    testWidgets('Given an owner in a window 800 wide '
        'When an address that does not exist is opened '
        'Then the not-found frame is the compact one', (tester) async {
      await openApp(tester, '/no/such/screen', 800, session: _owner);

      expect(find.textContaining('No screen at'), findsOneWidget);
      expect(frameOf(tester).floating, isFalse);
    });
  });
}
