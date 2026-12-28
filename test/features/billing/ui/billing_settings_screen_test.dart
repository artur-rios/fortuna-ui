import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/navigation/external_page_opener.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/billing_users.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/plans_controller.dart';
import 'package:fortuna_ui/features/billing/state/subscription_watch.dart';
import 'package:fortuna_ui/features/billing/ui/billing_settings_screen.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/fake_external_page_opener.dart';
import '../../../support/look_expectations.dart';

const _gib = 1024 * 1024 * 1024;

final _ends = DateTime.utc(2027, 2, 10, 12);
final _deletes = DateTime.utc(2027, 3, 12, 12);

SubscriptionStatus _status({
  PlanId plan = PlanId.sync,
  BillingPeriod period = BillingPeriod.monthly,
  SubscriptionSource source = SubscriptionSource.paid,
  SubscriptionStateKind state = SubscriptionStateKind.active,
  bool admitsServer = true,
  bool holdsData = true,
  bool cancels = false,
  int attachmentBytes = _gib ~/ 2,
  int connections = 0,
  int? connectionsAllowed = 0,
  DateTime? endsAt,
  DateTime? deletesAt,
}) => SubscriptionStatus(
  admitsServer: admitsServer,
  holdsData: holdsData,
  cancelsAtPeriodEnd: cancels,
  connections: connections,
  attachmentBytes: attachmentBytes,
  connectionsAllowed: connectionsAllowed,
  attachmentBytesAllowed: _gib,
  plan: plan,
  period: period,
  source: source,
  state: state,
  currentPeriodEndsAt: endsAt,
  dataDeletesAt: deletesAt,
);

const _neverSubscribed = SubscriptionStatus(
  admitsServer: false,
  holdsData: false,
  cancelsAtPeriodEnd: false,
  connections: 0,
  attachmentBytes: 0,
);

const _prices = {
  BillingPeriod.monthly: [PlanPrice(minorUnits: 399, currencyCode: 'USD')],
  BillingPeriod.yearly: [PlanPrice(minorUnits: 3990, currencyCode: 'USD')],
};

final _offer = ServerOffer(
  paymentsEnabled: true,
  plans: const [
    PlanOffer(
      plan: PlanId.sync,
      attachmentBytes: _gib,
      connections: 0,
      prices: _prices,
    ),
    PlanOffer(
      plan: PlanId.syncOpenFinance,
      attachmentBytes: _gib,
      connections: 5,
      prices: _prices,
    ),
  ],
);

class _Repository implements BillingRepository {
  _Repository(this.status);

  Result<SubscriptionStatus> status;
  int reads = 0;
  Result<PlanChange> change = const Success(PlanChange(appliesNow: true));
  Result<DateTime> cancelResult = Success(_ends);
  Result<Uri> area = Success(Uri.parse('https://moneta.example/portal'));
  bool throwOnArea = false;
  Completer<void>? areaGate;
  final List<(PlanId, BillingPeriod)> changes = [];
  int cancels = 0;

  @override
  Future<Result<SubscriptionStatus>> subscription() async {
    reads++;
    return status;
  }

  @override
  Future<Result<ServerOffer>> offer() async => Success(_offer);

  @override
  Future<Result<PlanChange>> changePlan(
    PlanId plan,
    BillingPeriod period,
  ) async {
    changes.add((plan, period));
    return change;
  }

  @override
  Future<Result<DateTime>> cancel() async {
    cancels++;
    return cancelResult;
  }

  @override
  Future<Result<Uri>> customerArea() async {
    await areaGate?.future;
    if (throwOnArea) throw StateError('boom');
    return area;
  }

  @override
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();

  @override
  Future<Result<PagedList<UserSummary>>> users({int page = 1}) =>
      throw UnimplementedError();

  @override
  Future<Result<void>> grant(String userId, PlanId plan, DateTime? until) =>
      throw UnimplementedError();

  @override
  Future<Result<DateTime?>> removeGrant(String userId) =>
      throw UnimplementedError();
}

class _SignedIn extends SessionController {
  @override
  SessionState build() => const SignedIn(
    role: Role.accountOwner,
    mode: AppMode.connected,
    subjectReference: 'subject',
  );
}

class _SignedInLocal extends SessionController {
  @override
  SessionState build() => const SignedIn(
    role: Role.accountOwner,
    mode: AppMode.local,
    subjectReference: 'subject',
  );
}

Future<(_Repository, FakeExternalPageOpener)> _pump(
  WidgetTester tester,
  Result<SubscriptionStatus> status, {
  Locale locale = const Locale('en', 'US'),
  bool paymentsOn = true,
  bool local = false,
  Future<void> Function()? offerWait,
}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final repository = _Repository(status);
  final opener = FakeExternalPageOpener();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        plansRepositoryProvider.overrideWithValue(repository),
        offerProvider.overrideWith((ref) async {
          await offerWait?.call();
          return paymentsOn ? _offer : null;
        }),
        billingRepositoryProvider.overrideWithValue(repository),
        platformLocalesProvider.overrideWithValue([locale]),
        externalPageOpenerProvider.overrideWithValue(opener),
        sessionProvider.overrideWith(
          local ? _SignedInLocal.new : _SignedIn.new,
        ),
      ],
      child: const MaterialApp(home: BillingSettingsScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return (repository, opener);
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initializeDateFormatting);

  group('BillingSettingsScreen (UC-51)', () {
    testWidgets('GivenActiveMonthlySync_WhenShown_ThenPlanRenewalAndUsage', (
      tester,
    ) async {
      await _pump(tester, Success(_status(endsAt: _ends)));

      expect(_text(tester, 'billing.settings.plan'), contains('Sync'));
      expect(_text(tester, 'billing.settings.period'), contains('Monthly'));
      expect(_text(tester, 'billing.settings.source'), contains('Paid'));
      expect(
        _text(tester, 'billing.settings.renewal'),
        contains('Feb 10, 2027'),
      );
      expect(_text(tester, 'billing.settings.attachments'), '0.5 GB of 1 GB');
      expect(
        find.byKey(const Key('billing.settings.connections')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('billing.settings.changePlan')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('billing.settings.cancel')), findsOneWidget);
    });

    testWidgets('GivenPortugueseLocale_WhenShown_ThenSizesFormattedPerLocale', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(_status(endsAt: _ends)),
        locale: const Locale('pt', 'BR'),
      );

      expect(_text(tester, 'billing.settings.attachments'), '0,5 GB of 1 GB');
    });

    testWidgets('GivenOpenFinance_WhenShown_ThenConnectionsUsed', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(
          _status(
            plan: PlanId.syncOpenFinance,
            connections: 2,
            connectionsAllowed: 5,
            endsAt: _ends,
          ),
        ),
      );

      expect(_text(tester, 'billing.settings.connections'), '2 of 5');
    });

    testWidgets(
      'GivenChangeToSync_WhenConfirmed_ThenSaysConnectionsRemovedAtPeriodEnd',
      (tester) async {
        final (repository, _) = await _pump(
          tester,
          Success(
            _status(
              plan: PlanId.syncOpenFinance,
              connections: 2,
              connectionsAllowed: 5,
              endsAt: _ends,
            ),
          ),
        );
        repository.change = Success(PlanChange(appliesNow: false, at: _ends));

        await _tap(tester, 'billing.settings.changePlan');
        await _tap(tester, 'billing.plans.change.sync.monthly');

        // FR-BL-09: before confirming, when it applies and what it does.
        expect(
          _text(tester, 'billing.change.when'),
          contains('end of the period you have paid'),
        );
        expect(_text(tester, 'billing.change.when'), contains('Feb 10, 2027'));
        expect(
          _text(tester, 'billing.change.connections'),
          contains('bank connections are removed'),
        );
        expect(repository.changes, isEmpty);

        await _tap(tester, 'billing.change.confirm');

        expect(repository.changes, [(PlanId.sync, BillingPeriod.monthly)]);
        final result = _text(tester, 'billing.settings.result');
        expect(result, contains('Feb 10, 2027'));
        expect(result, contains('bank connections are removed'));
        expect(result, contains('imported stays'));
      },
    );

    testWidgets(
      'GivenMonthlyToYearly_WhenConfirming_ThenSaysNowAndYearlyPrice',
      (tester) async {
        final (repository, _) = await _pump(
          tester,
          Success(_status(endsAt: _ends)),
        );

        await _tap(tester, 'billing.settings.changePlan');
        await _tap(tester, 'billing.plans.change.sync.yearly');

        expect(_text(tester, 'billing.change.when'), contains('now'));
        expect(_text(tester, 'billing.change.price'), contains(r'$39.90'));
        expect(_text(tester, 'billing.change.price'), contains('Yearly'));
        expect(
          find.byKey(const Key('billing.change.connections')),
          findsNothing,
        );

        await _tap(tester, 'billing.change.confirm');
        expect(repository.changes, [(PlanId.sync, BillingPeriod.yearly)]);
        expect(_text(tester, 'billing.settings.result'), contains('now'));
      },
    );

    testWidgets('GivenChangeDialog_WhenDeclined_ThenNothingIsSent', (
      tester,
    ) async {
      final (repository, _) = await _pump(
        tester,
        Success(_status(endsAt: _ends)),
      );

      await _tap(tester, 'billing.settings.changePlan');
      await _tap(tester, 'billing.plans.change.sync.yearly');
      await _tap(tester, 'billing.change.decline');

      expect(repository.changes, isEmpty);
    });

    testWidgets('GivenCancel_WhenConfirmed_ThenEndDateShown (AF-01)', (
      tester,
    ) async {
      final (repository, _) = await _pump(
        tester,
        Success(_status(endsAt: _ends)),
      );

      await _tap(tester, 'billing.settings.cancel');
      // FR-BL-10.
      final body = _text(tester, 'billing.cancel.text');
      expect(body, contains('Feb 10, 2027'));
      expect(body, contains('30 days later'));
      expect(body, contains('bank connections are removed'));
      expect(repository.cancels, 0);

      repository.status = Success(_status(endsAt: _ends, cancels: true));
      await _tap(tester, 'billing.cancel.confirm');

      expect(repository.cancels, 1);
      expect(
        _text(tester, 'billing.settings.result'),
        contains('Feb 10, 2027'),
      );
      expect(find.byKey(const Key('billing.settings.cancel')), findsNothing);
    });

    testWidgets(
      'GivenGrantWithoutEnd_WhenShown_ThenGrantedNoEndAndSubscribeOnly (AF-03)',
      (tester) async {
        await _pump(
          tester,
          Success(_status(source: SubscriptionSource.grant, endsAt: null)),
        );

        expect(_text(tester, 'billing.settings.source'), contains('Granted'));
        expect(_text(tester, 'billing.settings.renewal'), contains('no end'));
        expect(
          find.byKey(const Key('billing.settings.subscribe')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('billing.settings.changePlan')),
          findsNothing,
        );
        expect(find.byKey(const Key('billing.settings.cancel')), findsNothing);
      },
    );

    testWidgets('GivenEnded_WhenShown_ThenDeletionDateAndTakeMyData (AF-04)', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(
          _status(
            state: SubscriptionStateKind.ended,
            admitsServer: false,
            endsAt: _ends,
            deletesAt: _deletes,
          ),
        ),
      );

      expect(
        _text(tester, 'billing.settings.ended'),
        'Your subscription ended on Feb 10, 2027. The server deletes your '
        'data on Mar 12, 2027.',
      );
      expect(
        find.byKey(const Key('billing.settings.subscribe')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('billing.settings.takeData')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('billing.settings.changePlan')),
        findsNothing,
      );

      await _tap(tester, 'billing.settings.takeData');
      expect(find.byKey(const Key('billing.move.takeDown')), findsOneWidget);
    });

    testWidgets('GivenEndedKeptWithoutDeletionDate_WhenShown_ThenNotice'
        'sText (M2)', (tester) async {
      await _pump(
        tester,
        Success(
          _status(
            state: SubscriptionStateKind.ended,
            admitsServer: false,
            endsAt: _ends,
          ),
        ),
      );

      // The same words the notice across the app uses.
      expect(
        _text(tester, 'billing.settings.ended'),
        'Your subscription ended on Feb 10, 2027. The server still keeps '
        'your data.',
      );
    });

    testWidgets('GivenNeverSubscribed_WhenShown_ThenNoneAndSubscribeOnly '
        '(AF-04)', (tester) async {
      // The API's answer for a profile that never subscribed: 200, usage
      // filled in, source, plan and state absent.
      await _pump(tester, const Success(_neverSubscribed));

      expect(
        _text(tester, 'billing.settings.none'),
        'You have no subscription.',
      );
      expect(
        find.byKey(const Key('billing.settings.subscribe')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('billing.settings.source')), findsNothing);
      expect(find.byKey(const Key('billing.settings.state')), findsNothing);
      expect(find.byKey(const Key('billing.settings.takeData')), findsNothing);
      expect(find.byKey(const Key('billing.settings.receipts')), findsNothing);
      expect(find.byKey(const Key('billing.settings.cancel')), findsNothing);
    });

    testWidgets('Given the subscription cannot be read '
        'When the screen says so '
        "Then it is Bifrost's error state, holding the reason and the "
        'keyed retry', (tester) async {
      await _pump(
        tester,
        const Failure(message: 'Offline.', kind: FailureKind.unreachable),
      );

      final state = find.byType(BifrostErrorState);
      expect(state, findsOneWidget);
      expect(
        find.descendant(of: state, matching: find.text('Offline.')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: state,
          matching: find.byKey(const Key('billing.settings.retry')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given billing has nothing to show '
        'When the screen says so '
        "Then it is Bifrost's empty state, with the same words", (
      tester,
    ) async {
      await _pump(tester, Success(_status(endsAt: _ends)), local: true);

      expect(
        find.descendant(
          of: find.byType(BifrostEmptyState),
          matching: find.text('Nothing to show here.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given a desktop window '
        'When a subscription is shown '
        "Then its facts and actions start on the page's keyline, at most a "
        "form's width", (tester) async {
      await _pump(tester, Success(_status(endsAt: _ends)));

      final change = find.byKey(const Key('billing.settings.changePlan'));
      final inset = pageInsetAt(tester, change);
      expect(tester.getRect(change).left, inset);
      expect(tester.getRect(change).width, BifrostSizes.formMax);
    });

    testWidgets('GivenNotFound_WhenShown_ThenPaymentsOffAndNothingBilling', (
      tester,
    ) async {
      // A 404 from GET /api/subscription means payments are disabled.
      await _pump(
        tester,
        const Failure(message: 'Payments are off.', kind: FailureKind.notFound),
      );

      expect(find.text('Nothing to show here.'), findsOneWidget);
      expect(find.byKey(const Key('billing.settings.subscribe')), findsNothing);
      expect(find.byKey(const Key('billing.settings.none')), findsNothing);
      expect(find.byKey(const Key('billing.settings.error')), findsNothing);
    });

    testWidgets(
      'GivenCancelResult_WhenOfferRefreshed_ThenScreenAndResultStay',
      (tester) async {
        Completer<void>? hold;
        final (repository, _) = await _pump(
          tester,
          Success(_status(endsAt: _ends)),
          offerWait: () => hold?.future ?? Future<void>.value(),
        );
        await _tap(tester, 'billing.settings.cancel');
        repository.status = Success(_status(endsAt: _ends, cancels: true));
        await _tap(tester, 'billing.cancel.confirm');
        expect(
          find.byKey(const Key('billing.settings.result')),
          findsOneWidget,
        );

        // What the subscription watch does on every resume and every hour.
        hold = Completer<void>();
        ProviderScope.containerOf(
          tester.element(find.byType(BillingSettingsScreen)),
        ).invalidate(offerProvider);
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(
          find.byKey(const Key('billing.settings.result')),
          findsOneWidget,
        );

        hold.complete();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('billing.settings.result')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'GivenCancelConfirmed_WhenDone_ThenSubscriptionWatchReadAgain',
      (tester) async {
        await _pump(tester, Success(_status(endsAt: _ends)));
        final container = ProviderScope.containerOf(
          tester.element(find.byType(BillingSettingsScreen)),
        );
        var reads = 0;
        container.listen(subscriptionWatchProvider, (_, next) {
          if (next.hasValue && !next.isLoading) reads++;
        });
        await tester.pumpAndSettle();
        final before = reads;

        await _tap(tester, 'billing.settings.cancel');
        await _tap(tester, 'billing.cancel.confirm');

        expect(reads, greaterThan(before));
      },
    );

    testWidgets('GivenCustomerArea_WhenChosen_ThenOpenedOutsideApp (AF-02)', (
      tester,
    ) async {
      final (_, opener) = await _pump(tester, Success(_status(endsAt: _ends)));

      await tester.tap(find.byKey(const Key('billing.settings.receipts')));
      // The tab is begun in the tap, before anything is awaited.
      expect(opener.events.first, 'begin');
      await tester.pumpAndSettle();

      expect(opener.opened, [Uri.parse('https://moneta.example/portal')]);
    });

    testWidgets(
      'GivenCustomerAreaRefused_WhenChosen_ThenTabAbandonedAndMessage',
      (tester) async {
        final (repository, opener) = await _pump(
          tester,
          Success(_status(endsAt: _ends)),
        );
        repository.area = const Failure(
          message: 'Nothing has been paid yet.',
          kind: FailureKind.conflict,
          code: 'no-paid-subscription',
        );

        await _tap(tester, 'billing.settings.receipts');

        expect(opener.abandoned, 1);
        expect(opener.opened, isEmpty);
        expect(
          _text(tester, 'billing.settings.error'),
          'Nothing has been paid yet.',
        );
      },
    );

    testWidgets('GivenMonetaUnavailable_WhenCancel_ThenApiMessage (AF-05)', (
      tester,
    ) async {
      final (repository, _) = await _pump(
        tester,
        Success(_status(endsAt: _ends)),
      );
      repository.cancelResult = const Failure(
        message: 'Moneta is not answering. Try again later.',
        kind: FailureKind.serverError,
        code: 'billing-unavailable',
      );

      await _tap(tester, 'billing.settings.cancel');
      await _tap(tester, 'billing.cancel.confirm');

      expect(
        _text(tester, 'billing.settings.error'),
        'Moneta is not answering. Try again later.',
      );
      expect(find.byKey(const Key('billing.settings.cancel')), findsOneWidget);
    });

    testWidgets(
      'GivenSubscriptionUnreadable_WhenShown_ThenApiMessageAndRetry',
      (tester) async {
        await _pump(
          tester,
          const Failure(message: 'Offline.', kind: FailureKind.unreachable),
        );

        // Bifrost's error state, which draws the reason as its title.
        expect(
          find.descendant(
            of: find.byKey(const Key('billing.settings.error')),
            matching: find.text('Offline.'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('billing.settings.retry')), findsOneWidget);
      },
    );

    testWidgets('GivenBiggerPlanShorterPeriod_WhenConfirming_ThenPeriodEnd', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(_status(period: BillingPeriod.yearly, endsAt: _ends)),
      );

      await _tap(tester, 'billing.settings.changePlan');
      await _tap(tester, 'billing.plans.change.syncOpenFinance.monthly');

      final when = _text(tester, 'billing.change.when');
      expect(when, contains('Feb 10, 2027'));
      expect(when, isNot(contains('now')));
      expect(when, isNot(contains('Moneta decides')));
    });

    testWidgets('GivenSmallerPlanLongerPeriod_WhenConfirming_ThenNow', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(_status(plan: PlanId.syncOpenFinance, endsAt: _ends)),
      );

      await _tap(tester, 'billing.settings.changePlan');
      await _tap(tester, 'billing.plans.change.sync.yearly');

      expect(_text(tester, 'billing.change.when'), contains('now'));
    });

    testWidgets('GivenSuspended_WhenShown_ThenNoChangeButPaymentsAndReceipts', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(_status(state: SubscriptionStateKind.suspended, endsAt: _ends)),
      );

      expect(
        find.byKey(const Key('billing.settings.changePlan')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('billing.settings.receipts')),
        findsOneWidget,
      );
    });

    testWidgets('GivenOpenRefused_WhenCustomerArea_ThenAbandonedAndMessage', (
      tester,
    ) async {
      final (_, opener) = await _pump(tester, Success(_status(endsAt: _ends)));
      opener.accepts = false;

      await _tap(tester, 'billing.settings.receipts');

      expect(opener.abandoned, 1);
      expect(find.byKey(const Key('billing.settings.error')), findsOneWidget);
    });

    testWidgets('GivenCustomerAreaThrows_WhenChosen_ThenAbandoned', (
      tester,
    ) async {
      final (repository, opener) = await _pump(
        tester,
        Success(_status(endsAt: _ends)),
      );
      repository.throwOnArea = true;

      await tester.tap(find.byKey(const Key('billing.settings.receipts')));
      await tester.pumpAndSettle();

      expect(opener.abandoned, 1);
      expect(find.byKey(const Key('billing.settings.error')), findsOneWidget);
    });

    testWidgets('GivenDoubleTap_WhenCustomerArea_ThenOneTab', (tester) async {
      final (repository, opener) = await _pump(
        tester,
        Success(_status(endsAt: _ends)),
      );
      repository.areaGate = Completer<void>();

      await tester.tap(find.byKey(const Key('billing.settings.receipts')));
      await tester.pump();
      await tester.tap(
        find.byKey(const Key('billing.settings.receipts')),
        warnIfMissed: false,
      );
      repository.areaGate!.complete();
      await tester.pumpAndSettle();

      expect(opener.begun, 1);
    });

    testWidgets('GivenSmallUsage_WhenShown_ThenMegabytesNotZeroGb', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(_status(attachmentBytes: 40 * 1024 * 1024, endsAt: _ends)),
      );

      expect(_text(tester, 'billing.settings.attachments'), '40 MB of 1 GB');
    });

    testWidgets(
      'GivenSubscriptionChangedSinceOpening_WhenConfirming_ThenFreshOneUsed',
      (tester) async {
        final (repository, _) = await _pump(
          tester,
          Success(_status(endsAt: _ends)),
        );
        await _tap(tester, 'billing.settings.changePlan');
        // Now yearly Sync: Sync monthly is a shorter period, so at period end.
        repository.status = Success(
          _status(period: BillingPeriod.yearly, endsAt: _ends),
        );
        await _tap(tester, 'billing.plans.change.syncOpenFinance.monthly');

        expect(_text(tester, 'billing.change.when'), contains('Feb 10, 2027'));
      },
    );

    testWidgets('GivenLocalMode_WhenDeepLinked_ThenNothingBillingAndNoCall', (
      tester,
    ) async {
      final (repository, _) = await _pump(
        tester,
        Success(_status(endsAt: _ends)),
        local: true,
      );

      expect(repository.reads, 0);
      expect(find.text('Nothing to show here.'), findsOneWidget);
      expect(find.byKey(const Key('billing.settings.plan')), findsNothing);
      expect(find.byKey(const Key('billing.settings.error')), findsNothing);
    });

    testWidgets('GivenPaymentsOff_WhenDeepLinked_ThenNothingBillingAndNoCall', (
      tester,
    ) async {
      final (repository, _) = await _pump(
        tester,
        Success(_status(endsAt: _ends)),
        paymentsOn: false,
      );

      expect(repository.reads, 0);
      expect(find.text('Nothing to show here.'), findsOneWidget);
      expect(find.byKey(const Key('billing.settings.plan')), findsNothing);
    });

    testWidgets('GivenPastDue_WhenShown_ThenMonetaIsRetrying', (tester) async {
      await _pump(
        tester,
        Success(_status(state: SubscriptionStateKind.pastDue, endsAt: _ends)),
      );

      expect(
        _text(tester, 'billing.settings.state'),
        'Your payment is late. Moneta is retrying it.',
      );
    });
  });
}
