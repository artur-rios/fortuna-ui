import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/recurring/data/recurring_repository.dart';
import 'package:fortuna_ui/features/transactions/data/transaction_repository.dart'
    show Direction;

import '../../../support/api_stub.dart';

Map<String, Object?> ruleJson({
  String id = 'r1',
  int frequency = 2,
  String? endsOn,
  String? financialAccountId = 'acc1',
  String? creditCardId,
}) => {
  'id': id,
  'amount': '1200.50',
  'currencyCode': 'BRL',
  'direction': 1,
  'categoryId': 'cat1',
  'financialAccountId': financialAccountId,
  'creditCardId': creditCardId,
  'frequency': frequency,
  'startsOn': '2026-01-05',
  'endsOn': endsOn,
  'description': 'Rent',
  'counterpartyName': 'Landlord',
  'lastMaterializedOn': '2026-12-05',
  'nextOccurrences': ['2027-01-05', '2027-02-05'],
  'isDeleted': false,
  'createdAt': '2026-01-01T00:00:00Z',
  'updatedAt': '2026-01-01T00:00:00Z',
};

/// A rule as a define or an update answers it: without the list's fields.
Map<String, Object?> writtenJson() => {
  for (final MapEntry(:key, :value) in ruleJson().entries)
    if (!{'isDeleted', 'lastMaterializedOn', 'updatedAt'}.contains(key))
      key: value,
};

void main() {
  group('Frequency', () {
    test('Given the numbers the contract specifies '
        'When they are mapped '
        'Then each frequency keeps its own number', () {
      expect([for (final f in Frequency.values) f.wire], [1, 2, 3, 4]);
    });
  });

  group('HttpRecurringRepository', () {
    test('Given rules over two pages '
        'When the list is read '
        'Then every rule is read with its schedule (UC-23 step 1)', () async {
      final stub = ApiStub(
        (request) => switch (requestedPage(request)) {
          1 => paginated([ruleJson()], pageNumber: 1, totalPages: 2),
          _ => paginated(
            [ruleJson(id: 'r2', frequency: 1, endsOn: '2027-06-30')],
            pageNumber: 2,
            totalPages: 2,
          ),
        },
      );

      final rules = (await HttpRecurringRepository.fromDio(
        stub.dio,
      ).list()).valueOrNull!;

      expect(stub.requests.first.path, '/api/recurring-transactions');
      expect([for (final rule in rules) rule.id], ['r1', 'r2']);
      final rent = rules.first;
      expect(rent.amount.asApiString, '1200.5');
      expect(rent.amount.currencyCode, 'BRL');
      expect(rent.direction, Direction.expense);
      expect(rent.frequency, Frequency.monthly);
      expect(rent.startsOn, DateTime(2026, 1, 5));
      expect(rent.endsOn, isNull);
      expect(rent.financialAccountId, 'acc1');
      expect(rent.counterpartyName, 'Landlord');
      expect(rent.lastMaterializedOn, DateTime(2026, 12, 5));
      expect(rent.nextOccurrences, [
        DateTime(2027, 1, 5),
        DateTime(2027, 2, 5),
      ]);
      expect(rules.last.frequency, Frequency.weekly);
      expect(rules.last.endsOn, DateTime(2027, 6, 30));
    });

    test('Given a frequency this client does not know '
        'When the list is read '
        'Then the rule reads with no frequency rather than a wrong one '
        '(AF-02)', () async {
      final stub = ApiStub(
        (_) =>
            paginated([ruleJson(frequency: 9)], pageNumber: 1, totalPages: 1),
      );

      final rules = (await HttpRecurringRepository.fromDio(
        stub.dio,
      ).list()).valueOrNull!;

      expect(rules.single.frequency, isNull);
    });

    test('Given a new rule on a card with an end date '
        'When it is defined '
        'Then it is posted with the card, the dates and the amount as typed '
        '(steps 2 and 4)', () async {
      final stub = ApiStub.data(writtenJson());

      final result = await HttpRecurringRepository.fromDio(stub.dio).create(
        RecurringRuleDraft(
          amount: '99.9',
          direction: Direction.expense,
          categoryId: 'cat1',
          creditCardId: 'card1',
          frequency: Frequency.yearly,
          startsOn: DateTime(2027, 3),
          endsOn: DateTime(2030, 3),
          description: 'Insurance',
          counterparty: 'Insurer',
        ),
      );

      expect(result.isSuccess, isTrue);
      expect(stub.request.method, 'POST');
      expect(stub.request.path, '/api/recurring-transactions');
      expect(stub.body, {
        'amount': '99.9',
        'direction': 1,
        'categoryId': 'cat1',
        'creditCardId': 'card1',
        'frequency': 4,
        'startsOn': '2027-03-01',
        'endsOn': '2030-03-01',
        'description': 'Insurance',
        'counterparty': 'Insurer',
      });
    });

    test('Given an existing rule moved to an account with no end date '
        'When it is updated '
        'Then the card and the end date are sent as nulls, as the API '
        'replaces the rule whole (AF-03)', () async {
      final stub = ApiStub.data({
        ...writtenJson(),
        'updatedAt': '2026-01-01T00:00:00Z',
        'lastMaterializedOn': null,
        'appliesFrom': '2027-01-05',
        'materializedOccurrencesChanged': false,
      });

      final result = await HttpRecurringRepository.fromDio(stub.dio).update(
        'r1',
        RecurringRuleDraft(
          amount: '10',
          direction: Direction.earning,
          categoryId: 'cat2',
          financialAccountId: 'acc1',
          frequency: Frequency.weekly,
          startsOn: DateTime(2027),
        ),
      );

      expect(result.isSuccess, isTrue);
      expect(stub.request.method, 'PUT');
      expect(stub.request.path, '/api/recurring-transactions/r1');
      expect(stub.body, {
        'amount': '10',
        'direction': 2,
        'categoryId': 'cat2',
        'financialAccountId': 'acc1',
        'creditCardId': null,
        'frequency': 1,
        'startsOn': '2027-01-01',
        'endsOn': null,
        'description': null,
        'counterparty': null,
        'ownerId': null,
      });
    });

    test('Given a rule '
        'When it is deleted '
        'Then the delete is sent for it (AF-04)', () async {
      final stub = ApiStub.data({
        'id': 'r1',
        'materializedOccurrencesChanged': false,
      });

      final result = await HttpRecurringRepository.fromDio(stub.dio)
          .delete('r1');

      expect(result.isSuccess, isTrue);
      expect(stub.request.method, 'DELETE');
      expect(stub.request.path, '/api/recurring-transactions/r1');
    });

    test('Given a rule that is gone or belongs to someone else '
        'When it is updated '
        'Then it is a not-found failure in the API\'s words (AF-05)', () async {
      final stub = ApiStub(
        (_) => refusal(404, ['Recurring transaction not found.']),
      );

      final result = await HttpRecurringRepository.fromDio(stub.dio).update(
        'r9',
        RecurringRuleDraft(
          amount: '10',
          direction: Direction.expense,
          categoryId: 'cat1',
          financialAccountId: 'acc1',
          frequency: Frequency.monthly,
          startsOn: DateTime(2027),
        ),
      );

      expect(
        result,
        isA<Failure<void>>()
            .having((f) => f.kind, 'kind', FailureKind.notFound)
            .having(
              (f) => f.message,
              'message',
              'Recurring transaction not found.',
            ),
      );
    });
  });
}
