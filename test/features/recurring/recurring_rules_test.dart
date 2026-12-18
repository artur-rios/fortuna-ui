import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/format/money_parser.dart';
import 'package:fortuna_ui/features/recurring/data/recurring_repository.dart';
import 'package:fortuna_ui/features/recurring/state/recurring_providers.dart';

void main() {
  final parser = MoneyParser('en_US');

  RecurringProblem? validate({
    String amount = '120.00',
    String? holdingId = 'acc1',
    String? categoryId = 'cat1',
    Frequency? frequency = Frequency.monthly,
    DateTime? startsOn,
    DateTime? endsOn,
    bool noStart = false,
  }) => RecurringRules.validate(
    amountText: amount,
    holdingId: holdingId,
    categoryId: categoryId,
    frequency: frequency,
    startsOn: noStart ? null : (startsOn ?? DateTime(2027)),
    endsOn: endsOn,
    isReadableAmount: (text) => parser.parse(text) != null,
    isPositiveAmount: parser.isPositive,
  );

  group('RecurringRules.validate (UC-23 step 3)', () {
    test('Given a complete rule '
        'When it is checked '
        'Then nothing is refused', () {
      expect(validate(), isNull);
      expect(validate(endsOn: DateTime(2027)), isNull, reason: 'same day');
    });

    test('Given an end date before the start date '
        'When the rule is checked '
        'Then it is refused in the form (AF-01)', () {
      expect(
        validate(startsOn: DateTime(2027, 3), endsOn: DateTime(2027, 2, 28)),
        RecurringProblem.endBeforeStart,
      );
      expect(
        RecurringProblem.endBeforeStart.message,
        'The end date cannot be before the start date.',
      );
    });

    test('Given a field left out or an unreadable amount '
        'When the rule is checked '
        'Then the first problem is named', () {
      expect(validate(amount: 'abc'), RecurringProblem.amountUnreadable);
      expect(validate(amount: '0'), RecurringProblem.amountNotPositive);
      expect(validate(holdingId: null), RecurringProblem.missingHolding);
      expect(validate(categoryId: null), RecurringProblem.missingCategory);
      expect(validate(frequency: null), RecurringProblem.missingFrequency);
      expect(validate(noStart: true), RecurringProblem.missingStart);
    });
  });
}
