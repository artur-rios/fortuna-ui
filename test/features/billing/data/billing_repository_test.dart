import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';

import '../../../support/api_stub.dart';

HttpBillingRepository _repository(ApiStub stub) =>
    HttpBillingRepository.fromDio(stub.dio);

void main() {
  group('HttpBillingRepository', () {
    test('GivenPlansListed_WhenOfferRead_ThenPricesStayInMinorUnits', () async {
      final stub = ApiStub.data({
        'paymentsEnabled': true,
        'plans': [
          {
            'plan': 'SyncOpenFinance',
            'attachmentBytes': 1073741824,
            'connections': 5,
            'prices': [
              {
                'period': 'Monthly',
                'amounts': [
                  {'amount': 1990, 'currencyCode': 'BRL'},
                  {'amount': 399, 'currencyCode': 'USD'},
                ],
              },
              {
                'period': 'Yearly',
                'amounts': [
                  {'amount': 19900, 'currencyCode': 'BRL'},
                ],
              },
            ],
          },
        ],
      });

      final offer = (await _repository(stub).offer()).valueOrNull!;

      expect(stub.request.method, 'GET');
      expect(stub.request.path, '/api/server');
      expect(offer.paymentsEnabled, isTrue);
      final plan = offer.plans.single;
      expect(plan.plan, PlanId.syncOpenFinance);
      expect(plan.connections, 5);
      expect(plan.attachmentBytes, 1073741824);
      expect(plan.prices[BillingPeriod.monthly], const [
        PlanPrice(minorUnits: 1990, currencyCode: 'BRL'),
        PlanPrice(minorUnits: 399, currencyCode: 'USD'),
      ]);
      expect(plan.prices[BillingPeriod.yearly]!.single.minorUnits, 19900);
    });

    test(
      'GivenServerOffersLocalCopies_WhenOfferRead_ThenLocalCopiesTrue',
      () async {
        final stub = ApiStub.data({
          'paymentsEnabled': false,
          'localCopies': true,
          'plans': <Object>[],
        });

        final offer = (await _repository(stub).offer()).valueOrNull!;

        expect(offer.localCopies, isTrue);
      },
    );

    test(
      'GivenServerWithoutField_WhenOfferRead_ThenLocalCopiesFalse',
      () async {
        final stub = ApiStub.data({
          'paymentsEnabled': false,
          'plans': <Object>[],
        });

        final offer = (await _repository(stub).offer()).valueOrNull!;

        expect(offer.localCopies, isFalse);
      },
    );

    test('GivenPaymentsOff_WhenOfferRead_ThenNoPlans', () async {
      final stub = ApiStub.data({
        'paymentsEnabled': false,
        'plans': <Object>[],
      });

      final offer = (await _repository(stub).offer()).valueOrNull!;

      expect(offer.paymentsEnabled, isFalse);
      expect(offer.plans, isEmpty);
    });

    test('GivenAPaidSubscription_WhenRead_ThenEveryFieldIsMapped', () async {
      final stub = ApiStub.data({
        'admitsServer': true,
        'holdsData': true,
        'cancelsAtPeriodEnd': false,
        'plan': 'Sync',
        'period': 'Yearly',
        'source': 'Paid',
        'state': 'PastDue',
        'connections': 2,
        'connectionsAllowed': 5,
        'attachmentBytes': 10,
        'attachmentBytesAllowed': null,
        'currentPeriodEndsAt': '2027-01-10T00:00:00Z',
        'dataDeletesAt': null,
        'scheduledChange': {
          'plan': 'SyncOpenFinance',
          'period': 'Monthly',
          'at': '2027-01-10T00:00:00Z',
        },
      });

      final status = (await _repository(stub).subscription()).valueOrNull!;

      expect(stub.request.path, '/api/subscription');
      expect(status.admitsServer, isTrue);
      expect(status.holdsData, isTrue);
      expect(status.plan, PlanId.sync);
      expect(status.period, BillingPeriod.yearly);
      expect(status.source, SubscriptionSource.paid);
      expect(status.state, SubscriptionStateKind.pastDue);
      expect(status.connectionsAllowed, 5);
      expect(status.attachmentBytesAllowed, isNull);
      expect(status.currentPeriodEndsAt, DateTime.utc(2027, 1, 10));
      expect(status.scheduledChange!.plan, PlanId.syncOpenFinance);
      expect(status.scheduledChange!.period, BillingPeriod.monthly);
      expect(status.hasSubscription, isTrue);
    });

    test(
      'GivenNeverSubscribed_WhenRead_ThenNoSubscriptionWithUsage (AF-04)',
      () async {
        // What fortuna-api's GetSubscriptionQueryHandler answers for a profile
        // that never subscribed: 200, usage filled in, the rest absent.
        final stub = ApiStub.data({
          'admitsServer': false,
          'holdsData': true,
          'cancelsAtPeriodEnd': false,
          'connections': 0,
          'attachmentBytes': 2048,
          'source': null,
          'plan': null,
          'state': null,
        });

        final status = (await _repository(stub).subscription()).valueOrNull!;

        expect(status.hasSubscription, isFalse);
        expect(status.admitsServer, isFalse);
        expect(status.holdsData, isTrue);
        expect(status.attachmentBytes, 2048);
      },
    );

    test(
      'GivenAPlanAndPeriod_WhenCheckoutStarted_ThenTheUrlIsReturned',
      () async {
        final stub = ApiStub.data({'checkoutUrl': 'https://pay.example/c/1'});

        final uri = (await _repository(
          stub,
        ).startCheckout(PlanId.sync, BillingPeriod.monthly)).valueOrNull!;

        expect(stub.request.method, 'POST');
        expect(stub.request.path, '/api/subscription/checkout');
        expect(stub.body, {'plan': 'Sync', 'period': 'Monthly'});
        expect(uri, Uri.parse('https://pay.example/c/1'));
      },
    );

    test('GivenAChangeAppliedNow_WhenChanged_ThenAppliesNow', () async {
      final stub = ApiStub.data({'applies': 'now'});

      final change = (await _repository(
        stub,
      ).changePlan(PlanId.syncOpenFinance, BillingPeriod.yearly)).valueOrNull!;

      expect(stub.request.path, '/api/subscription/change');
      expect(stub.body, {'plan': 'SyncOpenFinance', 'period': 'Yearly'});
      expect(change.appliesNow, isTrue);
    });

    test('GivenAChangeAtPeriodEnd_WhenChanged_ThenTheDateIsKept', () async {
      final stub = ApiStub.data({
        'applies': 'periodEnd',
        'at': '2027-02-01T00:00:00Z',
      });

      final change = (await _repository(
        stub,
      ).changePlan(PlanId.sync, BillingPeriod.monthly)).valueOrNull!;

      expect(change.appliesNow, isFalse);
      expect(change.at, DateTime.utc(2027, 2));
    });

    test('GivenACancellation_WhenCancelled_ThenTheEndDateIsReturned', () async {
      final stub = ApiStub.data({'endsAt': '2027-02-01T00:00:00Z'});

      final endsAt = (await _repository(stub).cancel()).valueOrNull;

      expect(stub.request.method, 'POST');
      expect(stub.request.path, '/api/subscription/cancellation');
      expect(endsAt, DateTime.utc(2027, 2));
    });

    test('GivenThePortal_WhenOpened_ThenItsAddressIsReturned', () async {
      final stub = ApiStub.data({'url': 'https://portal.example/p'});

      final uri = (await _repository(stub).customerArea()).valueOrNull;

      expect(stub.request.method, 'POST');
      expect(stub.request.path, '/api/subscription/portal');
      expect(uri, Uri.parse('https://portal.example/p'));
    });

    test('GivenAPagedList_WhenUsersRead_ThenThePageIsMapped', () async {
      final stub = ApiStub(
        (_) => json(200, {
          ...envelope([
            {
              'id': 'u1',
              'email': 'a@example.com',
              'displayName': 'Ana',
              'createdAt': '2026-12-01T00:00:00Z',
              'subscription': {
                'plan': 'Sync',
                'source': 'Grant',
                'state': 'Active',
                'endsAt': null,
                'dataDeletesAt': null,
              },
            },
            {'id': 'u2', 'email': 'b@example.com', 'displayName': 'Bia'},
          ]),
          'pageNumber': 2,
          'pageSize': 2,
          'totalItems': 7,
          'totalPages': 4,
        }),
      );

      final page = (await _repository(stub).users(page: 2)).valueOrNull!;

      expect(stub.request.path, '/api/users');
      expect(stub.request.queryParameters['PageNumber'], 2);
      expect(stub.request.queryParameters['PageSize'], browsePageSize);
      expect(page.items.map((u) => u.id), ['u1', 'u2']);
      expect(page.items.first.subscription!.source, SubscriptionSource.grant);
      expect(page.items.last.subscription, isNull);
      expect(page.pageNumber, 2);
      expect(page.totalItems, 7);
      expect(page.totalPages, 4);
      expect(page.hasNext, isTrue);
    });

    test('GivenAGrantWithoutEnd_WhenGranted_ThenUntilIsSentAsNull', () async {
      final stub = ApiStub.data({'plan': 'Sync', 'until': null});

      final result = await _repository(stub).grant('u1', PlanId.sync, null);

      expect(result.isSuccess, isTrue);
      expect(stub.request.method, 'PUT');
      expect(stub.request.path, '/api/users/u1/grant');
      expect(stub.body, {'plan': 'Sync', 'until': null});
    });

    test('GivenAGrantUntilADate_WhenGranted_ThenItIsSentInUtc', () async {
      final stub = ApiStub.data({'plan': 'SyncOpenFinance'});

      await _repository(stub)
          .grant('u1', PlanId.syncOpenFinance, DateTime.utc(2027, 6, 1));

      expect(stub.body, {
        'plan': 'SyncOpenFinance',
        'until': '2027-06-01T00:00:00.000Z',
      });
    });

    test('GivenAGrant_WhenRemoved_ThenItIsDeleted', () async {
      final stub = ApiStub.data({'dataDeletesAt': '2027-03-01T00:00:00Z'});

      final result = await _repository(stub).removeGrant('u1');

      expect(result.valueOrNull, DateTime.utc(2027, 3));
      expect(stub.request.method, 'DELETE');
      expect(stub.request.path, '/api/users/u1/grant');
    });

    test(
      'GivenARefusalWithACode_WhenCheckoutStarted_ThenTheCodeIsKept',
      () async {
        final stub = ApiStub(
          (_) => json(402, {
            'success': false,
            'data': {
              'code': 'attachment-quota',
              'storedBytes': 10,
              'allowedBytes': 5,
            },
            'messages': <String>[],
            'errors': ['Attachment storage is full.'],
          }),
        );

        final result = await _repository(stub)
            .startCheckout(PlanId.sync, BillingPeriod.monthly);

        final failure = result as Failure<Uri>;
        expect(failure.kind, FailureKind.paymentRequired);
        expect(failure.code, 'attachment-quota');
        expect(failure.details['storedBytes'], 10);
        expect(failure.message, 'Attachment storage is full.');
      },
    );

    test(
      'GivenAnUnreachableInstance_WhenOfferRead_ThenItIsUnreachable',
      () async {
        final result = await _repository(ApiStub.unreachable()).offer();

        expect((result as Failure<ServerOffer>).kind, FailureKind.unreachable);
      },
    );

    test('GivenNoDeletionDate_WhenGrantRemoved_ThenSuccessWithNull', () async {
      final stub = ApiStub.data(<String, Object?>{});

      final result = await _repository(stub).removeGrant('u1');

      expect(result.isSuccess, isTrue);
      expect(result.valueOrNull, isNull);
    });

    const badAddresses = {
      'Http': 'http://pay.example/c',
      'Relative': '/relative/path',
      'HostlessHttps': 'https:///x',
      'Javascript': 'javascript:alert(1)',
    };
    for (final MapEntry(key: name, value: address) in badAddresses.entries) {
      test('Given${name}Address_WhenCheckoutStarted_ThenUnreadable', () async {
        final result = await _repository(ApiStub.data({'checkoutUrl': address}))
            .startCheckout(PlanId.sync, BillingPeriod.monthly);

        expect((result as Failure<Uri>).kind, FailureKind.serverError);
      });

      test(
        'Given${name}Address_WhenCustomerAreaOpened_ThenUnreadable',
        () async {
          final result = await _repository(ApiStub.data({'url': address}))
              .customerArea();

          expect((result as Failure<Uri>).kind, FailureKind.serverError);
        },
      );
    }
  });
}
