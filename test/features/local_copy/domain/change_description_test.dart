import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/features/local_copy/domain/change_description.dart';

const _id = '9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d';
const _other = '1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed';

void main() {
  group('describeChange (UC-59, FR-SY-12: the design section 7 words)', () {
    group('nouns, through Added', () {
      const nouns = {
        'accounts': 'an account',
        'credit-cards': 'a credit card',
        'transactions': 'a transaction',
        'transfers': 'a transfer',
        'installment-plans': 'an installment purchase',
        'recurring-transactions': 'a recurring transaction',
        'investments': 'an investment',
        'budgets': 'a budget',
        'goals': 'a goal',
        'categories': 'a category',
        'tags': 'a tag',
        'counterparties': 'a counterparty',
        'attachments': 'an attachment',
      };
      for (final MapEntry(key: segment, value: noun) in nouns.entries) {
        test('GivenPostWithNoId_WhenDescribed_ThenAdded $noun', () {
          expect(describeChange('POST', '/api/$segment'), 'Added $noun');
        });
      }
    });

    test('GivenPut_WhenDescribed_ThenChanged', () {
      expect(describeChange('PUT', '/api/accounts/$_id'), 'Changed an account');
    });

    test('GivenDeleteOfAnId_WhenDescribed_ThenDeleted', () {
      expect(
        describeChange('DELETE', '/api/credit-cards/$_id'),
        'Deleted a credit card',
      );
    });

    test('GivenDeleteHard_WhenDescribed_ThenRemovedPermanently', () {
      expect(
        describeChange('DELETE', '/api/transactions/$_id/hard'),
        'Removed a transaction permanently',
      );
    });

    test('GivenPostRestore_WhenDescribed_ThenRestored', () {
      expect(
        describeChange('POST', '/api/installment-plans/$_id/restore'),
        'Restored an installment purchase',
      );
    });

    test('GivenPostTag_WhenDescribed_ThenTaggedATransaction', () {
      expect(
        describeChange('POST', '/api/transactions/$_id/tags/$_other'),
        'Tagged a transaction',
      );
    });

    test('GivenDeleteTag_WhenDescribed_ThenRemovedATagFromATransaction', () {
      expect(
        describeChange('DELETE', '/api/transactions/$_id/tags/$_other'),
        'Removed a tag from a transaction',
      );
    });

    test('GivenDeleteOfATag_WhenDescribed_ThenDeletedATag', () {
      expect(describeChange('DELETE', '/api/tags/$_id'), 'Deleted a tag');
    });

    test('GivenPostAttachments_WhenDescribed_ThenAttachedAFile', () {
      expect(
        describeChange('POST', '/api/transactions/$_id/attachments'),
        'Attached a file to a transaction',
      );
    });

    test('GivenMovements_WhenDescribed_ThenRecordedAMovement', () {
      expect(
        describeChange('POST', '/api/investments/$_id/movements'),
        'Recorded an investment movement',
      );
    });

    test('GivenValuations_WhenDescribed_ThenRecordedAValuation', () {
      expect(
        describeChange('POST', '/api/investments/$_id/valuations'),
        'Recorded an investment valuation',
      );
    });

    test('GivenReassign_WhenDescribed_ThenMovedACategorysRecords', () {
      expect(
        describeChange('POST', '/api/categories/$_id/reassign'),
        "Moved a category's records",
      );
    });

    test('GivenMerge_WhenDescribed_ThenMergedCounterparties', () {
      expect(
        describeChange('POST', '/api/counterparties/$_id/merge'),
        'Merged counterparties',
      );
    });

    test('GivenClose_WhenDescribed_ThenClosedACardStatement', () {
      expect(
        describeChange('POST', '/api/statements/$_id/close'),
        'Closed a card statement',
      );
    });

    test('GivenSettle_WhenDescribed_ThenPaidACardStatement', () {
      expect(
        describeChange('POST', '/api/statements/$_id/settle'),
        'Paid a card statement',
      );
    });

    test('GivenMaterialize_WhenDescribed_ThenRecordedTheRecurringDue', () {
      expect(
        describeChange('POST', '/api/recurring-transactions/materialize'),
        'Recorded the recurring transactions due',
      );
    });

    group('the fallback: the method and the route', () {
      for (final (method, route) in [
        ('POST', '/api/transactions/$_id/reconcile'),
        ('POST', '/api/widgets'),
        ('PUT', '/api/widgets/$_id'),
        ('PATCH', '/api/accounts/$_id'),
        ('POST', '/api/accounts/$_id'),
        ('DELETE', '/api/accounts'),
      ]) {
        test(
          'GivenNoWords_WhenDescribed_ThenMethodAndRoute: $method $route',
          () {
            expect(describeChange(method, route), '$method $route');
          },
        );
      }
    });
  });
}
