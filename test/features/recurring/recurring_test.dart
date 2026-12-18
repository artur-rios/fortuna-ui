import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/format/money.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/categories/data/category_repository.dart';
import 'package:fortuna_ui/features/holdings/data/account_repository.dart';
import 'package:fortuna_ui/features/holdings/data/credit_card_repository.dart';
import 'package:fortuna_ui/features/recurring/data/recurring_repository.dart';
import 'package:fortuna_ui/features/recurring/ui/recurring_editor.dart';
import 'package:fortuna_ui/features/recurring/ui/recurring_screen.dart';
import 'package:fortuna_ui/features/transactions/data/transaction_repository.dart'
    show Direction;
import 'package:material_ui/material_ui.dart';

import '../holdings/accounts_test.dart' show FakeAccounts, account;
import '../holdings/credit_cards_test.dart' show card;
import '../transactions/record_transaction_test.dart'
    show FakeCards, FakeCategories, treeWith;

class FakeRecurring implements RecurringRepository {
  FakeRecurring({this.onList, this.onCreate, this.onUpdate, this.onDelete});

  Future<Result<List<RecurringRule>>> Function()? onList;
  Result<void> Function()? onCreate;
  Result<void> Function()? onUpdate;
  Result<void> Function()? onDelete;

  final List<RecurringRuleDraft> created = [];
  final List<(String, RecurringRuleDraft)> updated = [];
  final List<String> deleted = [];
  var listed = 0;

  @override
  Future<Result<List<RecurringRule>>> list() {
    listed++;
    return onList?.call() ?? Future.value(const Success([]));
  }

  @override
  Future<Result<void>> create(RecurringRuleDraft draft) async {
    created.add(draft);
    return onCreate?.call() ?? const Success(null);
  }

  @override
  Future<Result<void>> update(String id, RecurringRuleDraft draft) async {
    updated.add((id, draft));
    return onUpdate?.call() ?? const Success(null);
  }

  @override
  Future<Result<void>> delete(String id) async {
    deleted.add(id);
    return onDelete?.call() ?? const Success(null);
  }
}

RecurringRule rule({
  String id = 'r1',
  String? description = 'Rent',
  Frequency? frequency = Frequency.monthly,
  DateTime? endsOn,
  List<DateTime>? next,
}) => RecurringRule(
  id: id,
  amount: Money.parse('1200.00', 'BRL'),
  direction: Direction.expense,
  categoryId: 'cat1',
  financialAccountId: 'a1',
  frequency: frequency,
  startsOn: DateTime(2026, 1, 5),
  endsOn: endsOn,
  description: description,
  counterpartyName: 'Landlord',
  lastMaterializedOn: DateTime(2026, 12, 5),
  nextOccurrences: next ?? [DateTime(2027, 1, 5), DateTime(2027, 2, 5)],
);

Future<Result<List<RecurringRule>>> listing(List<RecurringRule> rules) =>
    Future.value(Success(rules));

Future<void> pumpRecurring(
  WidgetTester tester,
  FakeRecurring fake, {
  List<FinancialAccount>? accounts,
  List<CreditCard> cards = const [],
  CategoryTree? categories,
}) async {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        recurringRepositoryProvider.overrideWithValue(fake),
        accountRepositoryProvider.overrideWithValue(
          FakeAccounts(onList: () => Success(accounts ?? [account()])),
        ),
        creditCardRepositoryProvider.overrideWithValue(FakeCards(cards: cards)),
        categoryRepositoryProvider.overrideWithValue(
          FakeCategories(tree: categories ?? treeWith(['Housing', 'Salary'])),
        ),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        clockProvider.overrideWithValue(() => DateTime(2026, 12, 18)),
      ],
      child: const MaterialApp(home: RecurringScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

Finder byKey(String key) => find.byKey(Key(key));

Future<void> choose(WidgetTester tester, String field, String option) async {
  await tester.tap(byKey(field));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

/// Types [date] into the open date picker's input mode and accepts it.
Future<void> typeDate(WidgetTester tester, String button, String date) async {
  await tester.tap(byKey(button));
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.edit_outlined));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).last, date);
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

void main() {
  group('RecurringScreen', () {
    testWidgets('Given rules '
        'When the screen is shown '
        'Then each is a rule with its schedule and next date, not a movement '
        '(steps 1 and 5)', (tester) async {
      await pumpRecurring(
        tester,
        FakeRecurring(
          onList: () => listing([
            rule(),
            rule(
              id: 'r2',
              description: null,
              frequency: Frequency.weekly,
              endsOn: DateTime(2027, 6, 30),
              next: const [],
            ),
          ]),
        ),
      );

      expect(byKey('recurring.item.r1'), findsOneWidget);
      expect(find.text('Rent'), findsOneWidget);
      expect(
        tester.widget<Text>(byKey('recurring.schedule.r1')).data,
        'Every month from Jan 5, 2026',
      );
      expect(
        tester.widget<Text>(byKey('recurring.next.r1')).data,
        'Next on Jan 5, 2027',
      );
      expect(find.text('Recorded through Dec 5, 2026'), findsNWidgets(2));
      // Without a description the category names it.
      expect(find.text('Housing'), findsOneWidget);
      expect(
        tester.widget<Text>(byKey('recurring.schedule.r2')).data,
        'Every week from Jan 5, 2026 until Jun 30, 2027',
      );
      expect(
        tester.widget<Text>(byKey('recurring.next.r2')).data,
        'No further occurrences',
      );
      expect(find.byTooltip('A rule, not a transaction'), findsNWidgets(2));
    });

    testWidgets('Given the list has not arrived '
        'When the screen is shown '
        'Then it shows it is loading (loading)', (tester) async {
      final pending = Completer<Result<List<RecurringRule>>>();
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recurringRepositoryProvider.overrideWithValue(
              FakeRecurring(onList: () => pending.future),
            ),
            accountRepositoryProvider.overrideWithValue(
              FakeAccounts(onList: () => Success([account()])),
            ),
            creditCardRepositoryProvider.overrideWithValue(FakeCards()),
            categoryRepositoryProvider.overrideWithValue(
              FakeCategories(tree: treeWith(['Housing'])),
            ),
            preferencesStoreProvider.overrideWithValue(
              InMemoryPreferencesStore(),
            ),
          ],
          child: const MaterialApp(home: RecurringScreen()),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      pending.complete(const Success([]));
      await tester.pumpAndSettle();
    });

    testWidgets('Given the list cannot be read '
        'When the screen is shown '
        "Then the API's reason is shown with a retry (failed)", (tester) async {
      final fake = FakeRecurring(
        onList: () => Future.value(
          const Failure(
            message: 'The instance could not be reached.',
            kind: FailureKind.unreachable,
          ),
        ),
      );
      await pumpRecurring(tester, fake);

      expect(find.text('The instance could not be reached.'), findsOneWidget);
      await tester.tap(byKey('recurring.retry'));
      await tester.pumpAndSettle();
      expect(fake.listed, 2);
    });

    testWidgets('Given no rules '
        'When the screen is shown '
        'Then an empty state offers creation (AF-06, empty)', (tester) async {
      await pumpRecurring(tester, FakeRecurring());

      expect(byKey('recurring.empty'), findsOneWidget);
      await tester.tap(byKey('recurring.emptyAdd'));
      await tester.pumpAndSettle();
      expect(find.text('New recurring commitment'), findsOneWidget);
    });

    testWidgets('Given no account, card or category '
        'When the screen is shown '
        'Then it says what to set up first instead of an empty form', (
      tester,
    ) async {
      await pumpRecurring(
        tester,
        FakeRecurring(),
        accounts: const [],
        categories: const CategoryTree(roots: []),
      );

      expect(byKey('recurring.prerequisites'), findsOneWidget);
      expect(
        find.text('Set up an account or a credit card and a category first'),
        findsOneWidget,
      );
      expect(byKey('recurring.add'), findsNothing);
    });
  });

  group('RecurringEditor', () {
    testWidgets('Given a complete new rule on a card '
        'When it is created '
        'Then it is submitted with the card, the schedule and the amount '
        '(steps 2 and 4)', (tester) async {
      final fake = FakeRecurring();
      await pumpRecurring(tester, fake, cards: [card()]);

      await tester.tap(byKey('recurring.add'));
      await tester.pumpAndSettle();
      await tester.enterText(byKey('recurringEditor.amount'), '59.90');
      await choose(
        tester,
        'recurringEditor.holding',
        'Everyday card · BRL (card)',
      );
      await choose(tester, 'recurringEditor.category', 'Housing');
      await choose(tester, 'recurringEditor.frequency', 'Yearly');
      await typeDate(tester, 'recurringEditor.endsOn', '12/18/2030');
      await tester.enterText(
        byKey('recurringEditor.description'),
        ' Insurance ',
      );
      await tester.tap(byKey('recurringEditor.save'));
      await tester.pumpAndSettle();

      final draft = fake.created.single;
      expect(draft.amount, '59.9');
      expect(draft.direction, Direction.expense);
      expect(draft.creditCardId, 'c1');
      expect(draft.financialAccountId, isNull);
      expect(draft.categoryId, 'cat1');
      expect(draft.frequency, Frequency.yearly);
      expect(draft.startsOn, DateTime(2026, 12, 18));
      expect(draft.endsOn, DateTime(2030, 12, 18));
      expect(draft.description, 'Insurance');
      expect(draft.counterparty, isNull);
      expect(find.text('Recurring commitment defined.'), findsOneWidget);
      expect(fake.listed, 2, reason: 'the list is read again');
    });

    testWidgets('Given an end date before the start date '
        'When the rule is saved '
        'Then the form refuses it and nothing is sent (AF-01)', (tester) async {
      final fake = FakeRecurring();
      await pumpRecurring(tester, fake);

      await tester.tap(byKey('recurring.add'));
      await tester.pumpAndSettle();
      await tester.enterText(byKey('recurringEditor.amount'), '10');
      await choose(tester, 'recurringEditor.holding', 'Everyday · BRL');
      await choose(tester, 'recurringEditor.category', 'Housing');
      await typeDate(tester, 'recurringEditor.endsOn', '12/17/2026');
      await tester.tap(byKey('recurringEditor.save'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(byKey('recurringEditor.error')).data,
        'The end date cannot be before the start date.',
      );
      expect(fake.created, isEmpty);
    });

    testWidgets('Given the frequency picker '
        'When it is opened '
        'Then only the frequencies the API recognizes are offered (AF-02)', (
      tester,
    ) async {
      await pumpRecurring(tester, FakeRecurring());

      await tester.tap(byKey('recurring.add'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('recurringEditor.frequency'));
      await tester.pumpAndSettle();

      final offered = tester
          .widgetList<DropdownMenuItem<Frequency>>(
            find.byType(DropdownMenuItem<Frequency>),
          )
          .map((item) => item.value)
          .toSet();
      expect(offered, Frequency.values.toSet());
    });

    testWidgets('Given a rule '
        'When it is edited '
        'Then the form says the change affects future occurrences only, and '
        'says so again once saved (AF-03)', (tester) async {
      final fake = FakeRecurring(onList: () => listing([rule()]));
      await pumpRecurring(tester, fake);

      await tester.tap(byKey('recurring.item.r1'));
      await tester.pumpAndSettle();
      expect(byKey('recurringEditor.futureOnly'), findsOneWidget);
      expect(find.text(futureOccurrencesOnly), findsOneWidget);

      await tester.enterText(byKey('recurringEditor.amount'), '1300');
      await tester.tap(byKey('recurringEditor.save'));
      await tester.pumpAndSettle();

      final (id, draft) = fake.updated.single;
      expect(id, 'r1');
      expect(draft.amount, '1300');
      expect(draft.financialAccountId, 'a1');
      expect(draft.counterparty, 'Landlord');
      expect(find.text('Saved. $futureOccurrencesOnly'), findsOneWidget);
    });

    testWidgets('Given a rule '
        'When its deletion is asked for '
        'Then what happens to recorded transactions is said before it is '
        'sent (AF-04)', (tester) async {
      final fake = FakeRecurring(onList: () => listing([rule()]));
      await pumpRecurring(tester, fake);

      await tester.tap(byKey('recurring.item.r1'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('recurringEditor.delete'));
      await tester.pumpAndSettle();

      expect(find.text(deletionKeepsRecorded), findsOneWidget);
      expect(fake.deleted, isEmpty);

      await tester.tap(byKey('recurringDelete.confirm'));
      await tester.pumpAndSettle();

      expect(fake.deleted, ['r1']);
      expect(
        find.text('Deleted. Transactions it recorded were not changed.'),
        findsOneWidget,
      );
    });

    testWidgets('Given a rule that is gone or another user\'s '
        'When it is saved '
        'Then it is presented as not found and the list is read again '
        '(AF-05)', (tester) async {
      final fake = FakeRecurring(
        onList: () => listing([rule()]),
        onUpdate: () => const Failure(
          message: 'Recurring transaction not found.',
          kind: FailureKind.notFound,
        ),
      );
      await pumpRecurring(tester, fake);

      await tester.tap(byKey('recurring.item.r1'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('recurringEditor.save'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(byKey('recurringEditor.error')).data,
        'Recurring transaction not found.',
      );
      expect(fake.listed, 2);
    });
  });
}
