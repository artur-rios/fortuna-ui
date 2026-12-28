/// The small widgets the screens repeat — a notice, an empty and a failed
/// state, a status, the pager, a figure — drawn from Bifrost, each looked at
/// through a screen that holds it.
library;

import 'dart:math' show max, min;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/navigation_shell.dart';
import 'package:fortuna_ui/app/theme.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/auth/data/registration_repository.dart';
import 'package:fortuna_ui/features/auth/ui/sign_up_screen.dart';
import 'package:fortuna_ui/features/auth/ui/two_factor_challenge_screen.dart';
import 'package:fortuna_ui/features/categories/data/category_repository.dart';
import 'package:fortuna_ui/features/categories/ui/categories_screen.dart';
import 'package:fortuna_ui/features/holdings/data/account_repository.dart';
import 'package:fortuna_ui/features/holdings/data/credit_card_repository.dart';
import 'package:fortuna_ui/features/ingestion/data/import_job_repository.dart';
import 'package:fortuna_ui/features/ingestion/data/imported_record_repository.dart';
import 'package:fortuna_ui/features/ingestion/ui/import_jobs_screen.dart';
import 'package:fortuna_ui/features/ingestion/ui/imported_records_screen.dart';
import 'package:fortuna_ui/features/planning/data/budget_repository.dart';
import 'package:fortuna_ui/features/planning/ui/budgets_screen.dart';
import 'package:fortuna_ui/features/preferences/data/currency_repository.dart';
import 'package:fortuna_ui/features/transactions/data/transaction_repository.dart';
import 'package:fortuna_ui/features/transactions/ui/transactions_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../features/auth/sign_up_controller_test.dart' show FakeRegistration;
import '../features/auth/sign_up_screen_test.dart' show fillForm;
import '../features/auth/two_factor_challenge_controller_test.dart'
    show challenged, credentials;
import '../features/categories/categories_screen_test.dart'
    show FakeCategoryRepository;
import '../features/holdings/accounts_test.dart'
    show FakeAccounts, FakeCurrencies, account;
import '../features/ingestion/import_jobs_screen_test.dart'
    show FakeJobRepository, job;
import '../features/ingestion/imported_records_test.dart'
    as records
    show FakeImportedRecords, page;
import '../features/planning/budgets_test.dart' show FakeBudgets, budget;
import '../features/transactions/record_transaction_test.dart'
    show FakeCards, FakeCategories, treeWith;
import '../features/transactions/transactions_table_test.dart'
    show SearchableTransactions, page;

const _phone = Size(360, 760);
const _desktop = Size(1440, 900);

/// [screen] on its own, in Fortuna's theme of [brightness], in the window
/// class Fortuna gives a window of [size].
Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget screen, {
  Size size = const Size(1000, 1600),
  Brightness brightness = Brightness.light,
  bool settle = true,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: FortunaTheme.light(),
        darkTheme: FortunaTheme.dark(),
        themeMode: brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light,
        home: BifrostWindowClassScope(
          windowClass: windowClassOf(size.width),
          child: screen,
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }
}

ProviderContainer _container(List<Override> overrides) {
  final container = ProviderContainer(
    overrides: [
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

ProviderContainer _transactions(SearchableTransactions fake) => _container([
  transactionRepositoryProvider.overrideWithValue(fake),
  accountRepositoryProvider.overrideWithValue(
    FakeAccounts(onList: () => Success([account()])),
  ),
  creditCardRepositoryProvider.overrideWithValue(FakeCards()),
  categoryRepositoryProvider.overrideWithValue(
    FakeCategories(tree: treeWith(['Groceries'])),
  ),
  currencyRepositoryProvider.overrideWithValue(FakeCurrencies()),
]);

ProviderContainer _jobs(FakeJobRepository fake) =>
    _container([importJobRepositoryProvider.overrideWithValue(fake)]);

/// The test font draws every glyph as a square, so a phone-wide row that
/// fits in Geist overflows in it. Half-size text keeps the rows whole; where
/// a row starts does not depend on its text.
void _fitTestFontToPhone(WidgetTester tester, Size size) {
  if (size != _phone) return;
  tester.platformDispatcher.textScaleFactorTestValue = 0.5;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

BifrostColors _colorsAt(WidgetTester tester, Finder finder) =>
    BifrostColors.of(tester.element(finder));

double _contrast(Color a, Color b) {
  final (l1, l2) = (a.computeLuminance(), b.computeLuminance());
  return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05);
}

/// Checks the error notice around [message] and returns it: on the error's
/// tint, led by the error icon in the error's colour (3:1 at least), the
/// words in the text colour (4.5:1 at least).
Finder _expectErrorNotice(WidgetTester tester, Finder message) {
  final colors = _colorsAt(tester, message);
  final notice = find
      .ancestor(of: message, matching: find.byType(DecoratedBox))
      .first;
  final icon = find.descendant(
    of: notice,
    matching: find.byIcon(Icons.error_outline),
  );
  final fill =
      (tester.widget<DecoratedBox>(notice).decoration as BoxDecoration).color!;
  final words = tester.widget<Text>(message).style!.color!;

  expect(fill, colors.tint(colors.error));
  expect(icon, findsOneWidget);
  final glyph = tester.widget<Icon>(icon).color!;
  expect(glyph, colors.error);
  expect(_contrast(glyph, fill), greaterThanOrEqualTo(3));
  expect(tester.getTopRight(icon).dx, lessThan(tester.getTopLeft(message).dx));
  expect(words, colors.text);
  expect(_contrast(words, fill), greaterThanOrEqualTo(4.5));
  return notice;
}

void main() {
  group('A notice', () {
    for (final brightness in Brightness.values) {
      testWidgets('Given a code the API refuses '
          'When the challenge says so in ${brightness.name} '
          "Then its notice leads with the error's icon in the error's colour "
          "and says it in the text colour, on the error's tint", (
        tester,
      ) async {
        final fake = credentials()
          ..verifyAnswer = () => const Failure(
            message: 'The code is invalid or has expired.',
            kind: FailureKind.unauthenticated,
          );
        await _pump(
          tester,
          challenged(fake),
          const TwoFactorChallengeScreen(),
          brightness: brightness,
          settle: false,
        );

        await tester.enterText(
          find.byKey(const Key('twoFactorChallenge.code')),
          '123456',
        );
        await tester.tap(find.byKey(const Key('twoFactorChallenge.submit')));
        await tester.pump();

        _expectErrorNotice(
          tester,
          find.text('The code is invalid or has expired.'),
        );
      });
    }
  });

  group('A notice with a retry', () {
    for (final brightness in Brightness.values) {
      testWidgets('Given the identity service is down '
          'When the sign-up says so in ${brightness.name} '
          "Then its panel is drawn as the challenge's notice and keeps its "
          'keyed retry, which resubmits', (tester) async {
        final registration = FakeRegistration(
          () => const Failure(
            message: 'The identity service is temporarily unavailable.',
            kind: FailureKind.serverError,
          ),
        );
        await _pump(
          tester,
          _container([
            appConfigProvider.overrideWithValue(
              const AppConfig(
                apiBaseUrl: 'https://fortuna.example',
                googleClientId: '',
                transport: Transport.http,
                databasePath: '',
              ),
            ),
            coreLibraryProbeProvider.overrideWithValue(
              const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
            ),
            registrationRepositoryProvider.overrideWithValue(registration),
          ]),
          const SignUpScreen(),
          brightness: brightness,
        );

        await fillForm(tester);
        await tester.tap(find.byKey(const Key('signUp.submit')));
        await tester.pumpAndSettle();

        final message = find.text(
          'The identity service is temporarily unavailable.',
        );
        final notice = _expectErrorNotice(tester, message);
        final retry = find.descendant(
          of: notice,
          matching: find.byKey(const Key('signUp.retry')),
        );
        expect(tester.widget(retry), isA<TextButton>());

        await tester.tap(retry);
        await tester.pumpAndSettle();

        expect(registration.submitted, hasLength(2));
      });
    }
  });

  group('An empty state', () {
    testWidgets('Given no categories '
        'When the screen settles '
        "Then Bifrost's empty state says so in the same words, with the same "
        'first step', (tester) async {
      await _pump(
        tester,
        _container([
          categoryRepositoryProvider.overrideWithValue(
            FakeCategoryRepository(),
          ),
        ]),
        const CategoriesScreen(),
      );

      final empty = find.byType(BifrostEmptyState);
      expect(empty, findsOneWidget);
      expect(
        find.descendant(of: empty, matching: find.text('No categories yet')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: empty,
          matching: find.text(
            'Categories are how spending is grouped and budgeted.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: empty,
          matching: find.widgetWithText(FilledButton, 'Create the first one'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given no records '
        'When the transactions settle '
        'Then their keyed empty state is Bifrost\'s', (tester) async {
      await _pump(
        tester,
        _transactions(
          SearchableTransactions(
            onSearch: () => Success(page(items: 0, totalItems: 0)),
          ),
        ),
        const TransactionsScreen(),
      );

      expect(
        tester.widget(find.byKey(const Key('transactions.empty'))),
        isA<BifrostEmptyState>(),
      );
      expect(find.text('No records yet'), findsOneWidget);
    });
  });

  group('A failed state', () {
    testWidgets('Given the categories cannot be read '
        'When the screen settles '
        "Then Bifrost's error state gives the reason and the same retry, "
        'which reads them again', (tester) async {
      final repository = FakeCategoryRepository(
        tree: const Failure(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );
      await _pump(
        tester,
        _container([categoryRepositoryProvider.overrideWithValue(repository)]),
        const CategoriesScreen(),
      );

      final failed = find.byType(BifrostErrorState);
      expect(failed, findsOneWidget);
      expect(
        find.descendant(
          of: failed,
          matching: find.text('The instance could not be reached.'),
        ),
        findsOneWidget,
      );
      final reads = repository.reads;

      await tester.tap(
        find.descendant(
          of: failed,
          matching: find.widgetWithText(FilledButton, 'Retry'),
        ),
      );
      await tester.pumpAndSettle();

      expect(repository.reads, reads + 1);
    });

    testWidgets('Given the records cannot be read '
        'When the transactions settle '
        'Then their keyed failure is Bifrost\'s error state, holding the same '
        'keyed retry', (tester) async {
      var attempts = 0;
      await _pump(
        tester,
        _transactions(
          SearchableTransactions(
            onSearch: () {
              attempts++;
              return const Failure(
                message: 'The instance could not be reached.',
                kind: FailureKind.unreachable,
              );
            },
          ),
        ),
        const TransactionsScreen(),
      );

      final failed = find.byKey(const Key('transactions.failed'));
      expect(tester.widget(failed), isA<BifrostErrorState>());
      expect(
        find.descendant(
          of: failed,
          matching: find.text('The instance could not be reached.'),
        ),
        findsOneWidget,
      );
      final retry = find.descendant(
        of: failed,
        matching: find.byKey(const Key('transactions.retry')),
      );
      expect(tester.widget(retry), isA<FilledButton>());

      await tester.tap(retry);
      await tester.pumpAndSettle();

      expect(attempts, 2);
    });
  });

  group('A status', () {
    testWidgets('Given a failed and a finished import '
        'When the imports settle '
        'Then each state is a pill in the tone of what it means, under its '
        'own name', (tester) async {
      await _pump(
        tester,
        _jobs(
          FakeJobRepository(
            () => Success([
              job(id: 'a', state: JobState.failed, failureReason: 'Bad file'),
              job(id: 'b'),
            ]),
          ),
        ),
        const ImportJobsScreen(),
      );

      BifrostStatusPill pill(String label) => tester.widget(
        find.byWidgetPredicate(
          (widget) => widget is BifrostStatusPill && widget.label == label,
        ),
      );

      expect(pill('Failed').tone, BifrostTone.error);
      expect(pill('Finished').tone, BifrostTone.success);
    });
  });

  group('The pager', () {
    for (final (size, inset) in [
      (_phone, BifrostSizes.pageInsetCompact),
      (_desktop, BifrostSizes.pageInsetExpanded),
    ]) {
      testWidgets('Given more imports than one page holds '
          'When they are shown ${size.width.toInt()} wide '
          'Then the pager keeps its keys, lies flat and starts at the page '
          'inset', (tester) async {
        _fitTestFontToPhone(tester, size);
        await _pump(
          tester,
          _jobs(FakeJobRepository(() => Success([job()]), totalPages: 2)),
          const ImportJobsScreen(),
          size: size,
        );

        for (final key in ['total', 'previous', 'pageNumber', 'next']) {
          expect(find.byKey(Key('jobs.$key')), findsOneWidget);
        }
        final total = find.byKey(const Key('jobs.total'));
        expect(
          tester
              .widget<Material>(
                find.ancestor(of: total, matching: find.byType(Material)).first,
              )
              .elevation,
          0,
        );
        expect(tester.getTopLeft(total).dx, inset);
      });

      testWidgets('Given more records than one page holds '
          'When they are shown ${size.width.toInt()} wide '
          'Then their pager lies flat and starts at the page inset', (
        tester,
      ) async {
        _fitTestFontToPhone(tester, size);
        await _pump(
          tester,
          _transactions(
            SearchableTransactions(
              onSearch: () => Success(page(totalItems: 60, totalPages: 3)),
            ),
          ),
          const TransactionsScreen(),
          size: size,
        );

        final total = find.byKey(const Key('transactions.total'));
        expect(
          tester
              .widget<Material>(
                find.ancestor(of: total, matching: find.byType(Material)).first,
              )
              .elevation,
          0,
        );
        expect(tester.getTopLeft(total).dx, inset);
      });

      testWidgets('Given more imported records than one page holds '
          'When they are shown ${size.width.toInt()} wide '
          'Then their pager lies flat and ends at the page inset', (
        tester,
      ) async {
        _fitTestFontToPhone(tester, size);
        await _pump(
          tester,
          _container([
            importedRecordRepositoryProvider.overrideWithValue(
              records.FakeImportedRecords(
                onForJob: (number) =>
                    Success(records.page(pageNumber: number, totalPages: 3)),
              ),
            ),
          ]),
          const ImportedRecordsScreen(jobId: 'job1'),
          size: size,
        );

        for (final key in ['previous', 'pageNumber', 'next']) {
          expect(find.byKey(Key('records.$key')), findsOneWidget);
        }
        final next = find.byKey(const Key('records.next'));
        expect(
          tester
              .widget<Material>(
                find
                    .ancestor(
                      of: find.byKey(const Key('records.pageNumber')),
                      matching: find.byType(Material),
                    )
                    .first,
              )
              .elevation,
          0,
        );
        expect(tester.getTopRight(next).dx, size.width - inset);
      });
    }
  });

  group('A figure', () {
    testWidgets('Given a budget spent past its ceiling '
        'When it is listed '
        'Then the overage is named and flagged with an icon, not only '
        'coloured, and its caption is muted', (tester) async {
      await _pump(
        tester,
        _container([
          budgetRepositoryProvider.overrideWithValue(
            FakeBudgets(
              onList: () => Success([
                budget(
                  spent: '850.00',
                  remaining: '0.00',
                  overage: '50.00',
                  isExceeded: true,
                ),
              ]),
            ),
          ),
          categoryRepositoryProvider.overrideWithValue(
            FakeCategories(tree: treeWith(['Groceries'])),
          ),
          currencyRepositoryProvider.overrideWithValue(FakeCurrencies()),
        ]),
        const BudgetsScreen(),
      );

      final overage = find.byKey(const Key('budgets.remaining.b1'));
      final figure = find
          .ancestor(of: overage, matching: find.byType(Column))
          .first;
      final caption = find.descendant(
        of: figure,
        matching: find.text('Over by'),
      );
      final flag = find.byKey(const Key('budgets.exceeded.b1'));
      final colors = _colorsAt(tester, overage);

      expect(caption, findsOneWidget);
      expect(tester.widget<Text>(caption).style?.color, colors.muted);
      expect(
        find.descendant(
          of: flag,
          matching: find.byIcon(Icons.warning_amber_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: flag, matching: find.text('Over the budget')),
        findsOneWidget,
      );
    });
  });
}
