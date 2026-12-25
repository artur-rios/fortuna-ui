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
import 'package:fortuna_ui/features/billing/domain/public_pages.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/plans_controller.dart';
import 'package:fortuna_ui/features/billing/ui/plans_screen.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/fake_external_page_opener.dart';
import '../../../support/look_expectations.dart';

const _gib = 1024 * 1024 * 1024;

PlanOffer _plan(
  PlanId id, {
  int connections = 0,
  Map<BillingPeriod, List<PlanPrice>>? prices,
}) => PlanOffer(
  plan: id,
  attachmentBytes: _gib,
  connections: connections,
  prices: prices ?? const {},
);

ServerOffer _offer({
  Map<BillingPeriod, List<PlanPrice>>? syncPrices,
  Map<BillingPeriod, List<PlanPrice>>? ofPrices,
  bool paymentsEnabled = true,
}) => ServerOffer(
  paymentsEnabled: paymentsEnabled,
  plans: [
    _plan(PlanId.sync, prices: syncPrices),
    _plan(PlanId.syncOpenFinance, connections: 5, prices: ofPrices),
  ],
);

const _brlUsd = {
  BillingPeriod.monthly: [
    PlanPrice(minorUnits: 1990, currencyCode: 'BRL'),
    PlanPrice(minorUnits: 399, currencyCode: 'USD'),
  ],
  BillingPeriod.yearly: [
    PlanPrice(minorUnits: 19900, currencyCode: 'BRL'),
    PlanPrice(minorUnits: 3990, currencyCode: 'USD'),
  ],
};

class _Repository implements BillingRepository {
  _Repository(this.offerResult, {this.status});

  Result<ServerOffer> offerResult;
  SubscriptionStatus? status;
  int offers = 0;

  @override
  Future<Result<ServerOffer>> offer() async {
    offers++;
    return offerResult;
  }

  @override
  Future<Result<SubscriptionStatus>> subscription() async => status == null
      ? const Failure(message: 'none', kind: FailureKind.notFound)
      : Success(status!);

  @override
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();

  @override
  Future<Result<PlanChange>> changePlan(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();

  @override
  Future<Result<DateTime>> cancel() => throw UnimplementedError();

  @override
  Future<Result<Uri>> customerArea() => throw UnimplementedError();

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

class _Session extends SessionController {
  _Session(this.session);

  final SessionState session;

  @override
  SessionState build() => session;
}

Future<(_Repository, FakeExternalPageOpener)> _pump(
  WidgetTester tester, {
  Result<ServerOffer>? offer,
  SubscriptionStatus? status,
  Locale locale = const Locale('en', 'US'),
  bool hasInstance = true,
  void Function(PlanId, BillingPeriod)? onSubscribe,
  void Function(PlanId, BillingPeriod)? onChange,
  SessionState? session,
}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final repository = _Repository(offer ?? Success(_offer()), status: status);
  final opener = FakeExternalPageOpener();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        plansRepositoryProvider.overrideWithValue(
          hasInstance ? repository : null,
        ),
        billingRepositoryProvider.overrideWithValue(repository),
        platformLocalesProvider.overrideWithValue([locale]),
        externalPageOpenerProvider.overrideWithValue(opener),
        if (session != null)
          sessionProvider.overrideWith(() => _Session(session))
        else if (status != null)
          sessionProvider.overrideWith(_SignedIn.new),
      ],
      child: MaterialApp(
        home: PlansScreen(onSubscribe: onSubscribe, onChange: onChange),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (repository, opener);
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  group('PlansScreen (UC-49)', () {
    testWidgets(
      'GivenPortugueseLocale_WhenPlansShown_ThenBrlMonthlyAndYearly',
      (tester) async {
        await _pump(
          tester,
          locale: const Locale('pt', 'BR'),
          offer: Success(_offer(syncPrices: _brlUsd, ofPrices: _brlUsd)),
        );

        expect(
          _text(tester, 'billing.plans.price.sync.monthly'),
          contains('R\$ 19,90'),
        );
        expect(
          _text(tester, 'billing.plans.price.sync.yearly'),
          contains('R\$ 199,00'),
        );
        expect(find.textContaining(r'$3,99'), findsNothing);
      },
    );

    testWidgets('GivenEnglishLocale_WhenPlansShown_ThenUsd', (tester) async {
      await _pump(
        tester,
        offer: Success(_offer(syncPrices: _brlUsd, ofPrices: _brlUsd)),
      );

      expect(
        _text(tester, 'billing.plans.price.sync.monthly'),
        contains(r'$3.99'),
      );
      expect(
        _text(tester, 'billing.plans.price.sync.yearly'),
        contains(r'$39.90'),
      );
      expect(find.textContaining('R\$'), findsNothing);
    });

    testWidgets('GivenOnlyUsdListed_WhenPortuguese_ThenUsdShown (AF-02)', (
      tester,
    ) async {
      const usdOnly = {
        BillingPeriod.monthly: [
          PlanPrice(minorUnits: 399, currencyCode: 'USD'),
        ],
        BillingPeriod.yearly: [
          PlanPrice(minorUnits: 3990, currencyCode: 'USD'),
        ],
      };
      await _pump(
        tester,
        locale: const Locale('pt', 'BR'),
        offer: Success(_offer(syncPrices: usdOnly, ofPrices: usdOnly)),
      );

      expect(
        _text(tester, 'billing.plans.price.sync.monthly'),
        matches(RegExp(r'.*\$\s3,99')),
      );
    });

    testWidgets('GivenNoPrices_WhenShown_ThenPriceAtCheckout (AF-02)', (
      tester,
    ) async {
      await _pump(tester);

      expect(
        _text(tester, 'billing.plans.price.sync.monthly'),
        contains('Price at checkout'),
      );
      expect(
        _text(tester, 'billing.plans.price.syncOpenFinance.yearly'),
        contains('Price at checkout'),
      );
    });

    testWidgets('GivenPaymentsOff_WhenOpenedByAddress_ThenNoPlansMessage '
        '(AF-01)', (tester) async {
      await _pump(tester, offer: Success(_offer(paymentsEnabled: false)));

      expect(find.byKey(const Key('billing.plans.none')), findsOneWidget);
      expect(
        find.text('This instance has no plans. Every feature is free.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('billing.plans.retry')), findsNothing);
      expect(
        find.byKey(const Key('billing.plans.subscribe.sync.monthly')),
        findsNothing,
      );
    });

    testWidgets('GivenNoInstance_WhenOpened_ThenNoPlansMessage (AF-04)', (
      tester,
    ) async {
      await _pump(tester, hasInstance: false);

      expect(find.byKey(const Key('billing.plans.none')), findsOneWidget);
    });

    testWidgets('Given the plans cannot be read '
        'When the screen says so '
        "Then it is Bifrost's error state, holding the reason and the "
        'keyed retry', (tester) async {
      await _pump(
        tester,
        offer: const Failure(
          message: 'The instance did not answer.',
          kind: FailureKind.unreachable,
        ),
      );

      final state = find.byType(BifrostErrorState);
      expect(
        find.descendant(
          of: state,
          matching: find.text('The instance did not answer.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: state,
          matching: find.byKey(const Key('billing.plans.retry')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given a desktop window '
        'When the plans are shown '
        "Then their cards start on the page's keyline, at most a form's "
        'width', (tester) async {
      await _pump(tester);

      final card = find
          .ancestor(of: find.text('Sync').first, matching: find.byType(Card))
          .first;
      final inset = pageInsetAt(tester, card);
      expect(tester.getRect(card).left, inset);
      expect(tester.getRect(card).width, BifrostSizes.formMax);
    });

    testWidgets('Given a desktop window '
        'When the legal links are shown under the plans '
        "Then they are links whose first label starts on the page's keyline", (
      tester,
    ) async {
      await _pump(tester);

      final features = find.byKey(const Key('billing.plans.link.features'));
      expect(tester.widget(features), isA<BifrostLinkButton>());
      final label = find.descendant(
        of: features,
        matching: find.text('Features'),
      );
      expect(tester.getTopLeft(label).dx, pageInsetAt(tester, label));
    });

    testWidgets('GivenUnreachable_WhenShown_ThenReasonAndTryAgain (AF-03)', (
      tester,
    ) async {
      final (repository, _) = await _pump(
        tester,
        offer: const Failure(
          message: 'The instance did not answer.',
          kind: FailureKind.unreachable,
        ),
      );

      expect(find.text('The instance did not answer.'), findsOneWidget);
      expect(find.byKey(const Key('billing.plans.none')), findsNothing);

      repository.offerResult = Success(_offer());
      await tester.tap(find.byKey(const Key('billing.plans.retry')));
      await tester.pumpAndSettle();

      expect(repository.offers, 2);
      expect(
        find.byKey(const Key('billing.plans.subscribe.sync.monthly')),
        findsOneWidget,
      );
    });

    testWidgets(
      'GivenSubscriber_WhenShown_ThenCurrentPlanMarkedAndChangeOffered '
      '(AF-05)',
      (tester) async {
        final changed = <(PlanId, BillingPeriod)>[];
        await _pump(
          tester,
          status: const SubscriptionStatus(
            admitsServer: true,
            holdsData: true,
            cancelsAtPeriodEnd: false,
            connections: 0,
            attachmentBytes: 0,
            plan: PlanId.sync,
            period: BillingPeriod.monthly,
            source: SubscriptionSource.paid,
            state: SubscriptionStateKind.active,
          ),
          onChange: (plan, period) => changed.add((plan, period)),
        );

        expect(
          find.byKey(const Key('billing.plans.current.sync')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('billing.plans.current.syncOpenFinance')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('billing.plans.subscribe.sync.monthly')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const Key('billing.plans.change.syncOpenFinance.yearly')),
        );
        expect(changed, [(PlanId.syncOpenFinance, BillingPeriod.yearly)]);
      },
    );

    testWidgets('GivenNeverSubscribed_WhenShown_ThenSubscribeOffered (AF-04)', (
      tester,
    ) async {
      // The API's answer for an account that never subscribed: 200, with no
      // source, plan or state.
      await _pump(
        tester,
        status: const SubscriptionStatus(
          admitsServer: false,
          holdsData: true,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
        ),
      );

      expect(
        find.byKey(const Key('billing.plans.subscribe.sync.monthly')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('billing.plans.current.sync')), findsNothing);
      expect(
        find.byKey(const Key('billing.plans.change.sync.yearly')),
        findsNothing,
      );
    });

    testWidgets('GivenPlans_WhenShown_ThenWhatEachAddsIsSaid', (tester) async {
      await _pump(tester);

      expect(find.textContaining('1 GB of attachments'), findsNWidgets(2));
      expect(find.textContaining('up to 5 bank connections'), findsOneWidget);
    });

    testWidgets('GivenPlans_WhenShown_ThenTheFixedStatementsArePresent', (
      tester,
    ) async {
      await _pump(tester);

      expect(
        find.text('Everything else in Fortuna is free on this device.'),
        findsOneWidget,
      );
      expect(find.text('There is no free trial.'), findsOneWidget);
      expect(
        find.text("An account on Fortuna's server needs an invitation."),
        findsOneWidget,
      );
    });

    testWidgets('GivenPlans_WhenSubscribeTapped_ThenTheHookIsCalled', (
      tester,
    ) async {
      final chosen = <(PlanId, BillingPeriod)>[];
      await _pump(
        tester,
        onSubscribe: (plan, period) => chosen.add((plan, period)),
      );

      await tester.tap(
        find.byKey(const Key('billing.plans.subscribe.sync.yearly')),
      );
      expect(chosen, [(PlanId.sync, BillingPeriod.yearly)]);
    });

    testWidgets('GivenPlans_WhenTermsTapped_ThenTermsPageOpenedOutsideApp', (
      tester,
    ) async {
      final (_, opener) = await _pump(tester);

      await tester.tap(find.byKey(const Key('billing.plans.link.terms')));
      await tester.pumpAndSettle();

      expect(opener.opened, [Uri.parse(PublicPages.terms)]);
      expect(
        PublicPages.terms,
        'https://docs.artur-rios.tech/fortuna-docs/legal/terms/',
      );
    });

    testWidgets('GivenPlans_WhenALinkIsRefused_ThenPendingPageAbandoned', (
      tester,
    ) async {
      final (_, opener) = await _pump(tester);
      opener.accepts = false;

      await tester.tap(find.byKey(const Key('billing.plans.link.terms')));
      await tester.pumpAndSettle();

      expect(opener.events, ['begin', 'open refused', 'abandon']);
      expect(find.text('The page could not be opened.'), findsOneWidget);
    });

    testWidgets(
      'GivenAdministrator_WhenPlansShown_ThenNoSubscribe (FR-BL-04)',
      (tester) async {
        await _pump(
          tester,
          session: const SignedIn(
            role: Role.instanceAdministrator,
            mode: AppMode.connected,
            subjectReference: 'admin',
          ),
        );

        expect(
          find.byKey(const Key('billing.plans.price.sync.monthly')),
          findsOne,
        );
        expect(
          find.byKey(const Key('billing.plans.subscribe.sync.monthly')),
          findsNothing,
        );
      },
    );

    testWidgets('GivenPlans_WhenEachLinkTapped_ThenItsPageIsOpened', (
      tester,
    ) async {
      final (_, opener) = await _pump(tester);

      for (final name in ['features', 'plans', 'refund', 'privacy']) {
        await tester.tap(find.byKey(Key('billing.plans.link.$name')));
        await tester.pumpAndSettle();
      }

      expect(opener.opened, [
        Uri.parse(PublicPages.features),
        Uri.parse(PublicPages.plans),
        Uri.parse(PublicPages.refundPolicy),
        Uri.parse(PublicPages.privacy),
      ]);
    });
  });

  test('PublicPages are https pages on the docs site', () {
    for (final page in [
      PublicPages.features,
      PublicPages.plans,
      PublicPages.terms,
      PublicPages.refundPolicy,
      PublicPages.privacy,
    ]) {
      expect(isAllowedExternalAddress(Uri.parse(page)), isTrue);
    }
  });
}
