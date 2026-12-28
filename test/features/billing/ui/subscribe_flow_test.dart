import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/navigation/external_page_opener.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/billing_users.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';
import 'package:fortuna_ui/features/billing/state/plans_controller.dart';
import 'package:fortuna_ui/features/billing/state/subscribe_controller.dart';
import 'package:fortuna_ui/features/billing/ui/subscribe_flow.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/fake_external_page_opener.dart';
import '../../../support/look_expectations.dart';

final _checkout = Uri.parse('https://moneta.example/checkout/abc');

const _gib = 1024 * 1024 * 1024;

const _admits = SubscriptionStatus(
  admitsServer: true,
  holdsData: false,
  cancelsAtPeriodEnd: false,
  connections: 0,
  attachmentBytes: 0,
  plan: PlanId.sync,
  period: BillingPeriod.monthly,
);

class _Repository implements BillingRepository {
  Result<Uri> checkout = Success(_checkout);
  Result<SubscriptionStatus> status = const Failure(
    message: 'Could not read.',
    kind: FailureKind.unreachable,
  );
  int reads = 0;
  bool offerFails = false;

  @override
  Future<Result<ServerOffer>> offer() async => offerFails
      ? const Failure(message: 'Down.', kind: FailureKind.unreachable)
      : const Success(
          ServerOffer(
            paymentsEnabled: true,
            plans: [
              PlanOffer(
                plan: PlanId.sync,
                attachmentBytes: _gib,
                connections: 0,
                prices: {},
              ),
            ],
          ),
        );

  @override
  Future<Result<SubscriptionStatus>> subscription() async {
    reads++;
    return status;
  }

  @override
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period) async =>
      checkout;

  final List<(PlanId, BillingPeriod)> changes = [];

  @override
  Future<Result<PlanChange>> changePlan(
    PlanId plan,
    BillingPeriod period,
  ) async {
    changes.add((plan, period));
    return const Success(PlanChange(appliesNow: true));
  }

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

class _Session extends SessionController {
  _Session(this.initial);

  final SessionState initial;

  @override
  SessionState build() => initial;
}

class _Scheduler implements PollScheduler {
  void Function()? callback;

  @override
  void Function() every(Duration interval, void Function() callback) {
    this.callback = callback;
    return () => this.callback = null;
  }
}

/// A move of another account's, whose end is unknown: it is not this one's.
class _OtherAccountsMove extends DataMoveController {
  @override
  DataMoveState build() => const DataMoveFailed(
    DataMoveKind.replaceServer,
    'The server stopped answering.',
    outcomeUnknown: true,
  );

  @override
  String? get moveSubject => 'someone-else';
}

class _Rig {
  _Rig(Result<SubscriptionStatus>? status) {
    if (status != null) repository.status = status;
  }

  final repository = _Repository();
  final opener = FakeExternalPageOpener();
  final scheduler = _Scheduler();
  final clock = DateTime.utc(2026, 12, 20, 10);
  int signIns = 0;
  int signUps = 0;
}

Future<_Rig> _pump(
  WidgetTester tester, {
  SessionState session = const SignedIn(
    role: Role.accountOwner,
    mode: AppMode.connected,
    subjectReference: 's',
  ),
  Result<SubscriptionStatus>? status,
  bool otherAccountsMove = false,
}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final rig = _Rig(status);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(() => _Session(session)),
        plansRepositoryProvider.overrideWithValue(rig.repository),
        billingRepositoryProvider.overrideWithValue(rig.repository),
        offerProvider.overrideWith(
          (ref) async => (await rig.repository.offer()).valueOrNull,
        ),
        externalPageOpenerProvider.overrideWithValue(rig.opener),
        clockProvider.overrideWithValue(() => rig.clock),
        pollSchedulerProvider.overrideWithValue(rig.scheduler),
        platformLocalesProvider.overrideWithValue([const Locale('en', 'US')]),
        if (otherAccountsMove)
          dataMoveControllerProvider.overrideWith(_OtherAccountsMove.new),
      ],
      child: MaterialApp(
        home: SubscribeFlow(
          onSignIn: () => rig.signIns++,
          onSignUp: () => rig.signUps++,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return rig;
}

const _subscribe = Key('billing.plans.subscribe.sync.monthly');

void main() {
  group('SubscribeFlow (UC-50)', () {
    testWidgets('GivenLocalMode_WhenSubscribeTapped_ThenExplanationWithSignIn'
        'AndSignUp (AF-01)', (tester) async {
      final rig = await _pump(
        tester,
        session: const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.local,
          subjectReference: localSubjectReference,
        ),
      );

      await tester.tap(find.byKey(_subscribe));
      await tester.pumpAndSettle();

      expect(
        find.text("An account on Fortuna's server needs an invitation."),
        findsOneWidget,
      );
      expect(rig.opener.begun, 0);

      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Sign up with an invitation'), findsOneWidget);

      await tester.tap(find.byKey(const Key('billing.subscribe.signIn')));
      await tester.pumpAndSettle();
      expect((rig.signIns, rig.signUps), (1, 0));
    });

    testWidgets('GivenSubscriber_WhenChangeTappedOnPlans_ThenConfirmedAnd'
        'Sent (UC-49 AF-05, FR-BL-09)', (tester) async {
      final rig = await _pump(
        tester,
        status: const Success(
          SubscriptionStatus(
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
        ),
      );

      await tester.tap(
        find.byKey(const Key('billing.plans.change.sync.yearly')),
      );
      await tester.pumpAndSettle();

      // FR-BL-09's confirmation, as Settings → Billing shows it.
      expect(
        tester.widget<Text>(find.byKey(const Key('billing.change.when'))).data,
        'The change applies now.',
      );
      expect(rig.repository.changes, isEmpty);

      await tester.tap(find.byKey(const Key('billing.change.confirm')));
      await tester.pumpAndSettle();

      expect(rig.repository.changes, [(PlanId.sync, BillingPeriod.yearly)]);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('billing.plans.changed')))
            .data,
        startsWith('Your plan is now Sync, yearly.'),
      );
    });

    testWidgets('GivenAnotherAccountsMoveOutcome_WhenPlansShown_ThenPlans', (
      tester,
    ) async {
      await _pump(tester, otherAccountsMove: true);

      expect(find.byKey(_subscribe), findsOneWidget);
      expect(find.byKey(const Key('billing.move.failed')), findsNothing);
    });

    testWidgets('GivenChangeDialogOnPlans_WhenDeclined_ThenNothingSent', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        status: const Success(
          SubscriptionStatus(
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
        ),
      );

      await tester.tap(
        find.byKey(const Key('billing.plans.change.sync.yearly')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('billing.change.decline')));
      await tester.pumpAndSettle();

      expect(rig.repository.changes, isEmpty);
    });

    testWidgets('GivenExplanation_WhenSignUpChosen_ThenSignUpOpened (AF-01)', (
      tester,
    ) async {
      final rig = await _pump(tester, session: const SignedOut());
      await tester.tap(find.byKey(_subscribe));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('billing.subscribe.signUp')));
      await tester.pumpAndSettle();

      expect((rig.signIns, rig.signUps), (0, 1));
    });

    testWidgets('GivenExplanation_WhenBack_ThenPlansAgain', (tester) async {
      await _pump(tester, session: const SignedOut());

      await tester.tap(find.byKey(_subscribe));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('billing.subscribe.back')));
      await tester.pumpAndSettle();

      expect(find.byKey(_subscribe), findsOneWidget);
    });

    testWidgets('GivenSignedIn_WhenSubscribeTapped_ThenWaitingViewWithStop', (
      tester,
    ) async {
      final rig = await _pump(tester);

      await tester.tap(find.byKey(_subscribe));
      await tester.pump();

      expect(rig.opener.opened, [_checkout]);
      expect(
        find.text('Waiting for Moneta to confirm your payment…'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('billing.subscribe.stop')), findsOneWidget);
    });

    testWidgets('GivenWaiting_WhenStopWaitingTapped_ThenNothingChargedAnd'
        'SubscribeWorksAgain (Review Focus 2)', (tester) async {
      final rig = await _pump(tester);
      await tester.tap(find.byKey(_subscribe));
      await tester.pump();

      await tester.tap(find.byKey(const Key('billing.subscribe.stop')));
      await tester.pumpAndSettle();

      expect(find.textContaining('charged nothing'), findsOneWidget);
      expect(rig.scheduler.callback, isNull);

      await tester.tap(find.byKey(_subscribe));
      await tester.pump();
      expect(rig.opener.begun, 2);
      expect(find.byKey(const Key('billing.subscribe.stop')), findsOneWidget);
    });

    testWidgets('GivenWaiting_WhenAppResumed_ThenSubscriptionReadAtOnce', (
      tester,
    ) async {
      final rig = await _pump(tester);
      await tester.tap(find.byKey(_subscribe));
      await tester.pump();
      final before = rig.repository.reads;

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();

      expect(rig.repository.reads, before + 1);
    });

    testWidgets('GivenSubscriptionExists_WhenReReadFails_ThenNoticeStays', (
      tester,
    ) async {
      final rig = await _pump(tester);
      rig.repository.checkout = const Failure(
        message: 'You already have a subscription.',
        kind: FailureKind.conflict,
        code: 'subscription-exists',
      );
      rig.repository.offerFails = true;

      await tester.tap(find.byKey(_subscribe));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('billing.plans.unreachable')),
        findsOneWidget,
      );
      expect(find.text('You already have a subscription.'), findsOneWidget);
    });

    testWidgets('GivenPopupBlocked_WhenSubscribeTapped_ThenMessageShownAnd'
        'NotWaiting', (tester) async {
      final rig = await _pump(tester);
      rig.opener.accepts = false;

      await tester.tap(find.byKey(_subscribe));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('billing.subscribe.error')), findsOneWidget);
      expect(find.byKey(const Key('billing.subscribe.stop')), findsNothing);
      expect(find.byKey(_subscribe), findsOneWidget);
    });

    testWidgets('Given the checkout tab is blocked '
        'When the plans say why '
        "Then it is an error line: the error's icon beside words in another "
        'colour', (tester) async {
      final rig = await _pump(tester);
      rig.opener.accepts = false;

      await tester.tap(find.byKey(_subscribe));
      await tester.pumpAndSettle();

      expectErrorLine(tester, find.byKey(const Key('billing.subscribe.error')));
    });

    testWidgets('Given a desktop window and local mode '
        'When subscribing needs an account '
        "Then the explanation starts on the page's keyline, at most a form's "
        'width', (tester) async {
      await _pump(
        tester,
        session: const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.local,
          subjectReference: localSubjectReference,
        ),
      );
      await tester.tap(find.byKey(_subscribe));
      await tester.pumpAndSettle();

      final signIn = find.byKey(const Key('billing.subscribe.signIn'));
      final inset = pageInsetAt(tester, signIn);
      expect(tester.getRect(signIn).left, inset);
      expect(tester.getRect(signIn).width, BifrostSizes.formMax);
    });

    testWidgets('GivenFailedSubscriptionRead_WhenCheckoutSaysSubscription'
        'Exists_ThenApiMessageAndChangeOffered', (tester) async {
      final rig = await _pump(tester);
      expect(find.byKey(_subscribe), findsOneWidget, reason: 'read failed');
      rig.repository.checkout = const Failure(
        message: 'You already have a subscription.',
        kind: FailureKind.conflict,
        code: 'subscription-exists',
      );
      rig.repository.status = const Success(_admits);

      await tester.tap(find.byKey(_subscribe));
      await tester.pumpAndSettle();

      expect(find.text('You already have a subscription.'), findsOneWidget);
      expect(find.byKey(_subscribe), findsNothing);
      expect(
        find.byKey(const Key('billing.plans.change.sync.yearly')),
        findsOneWidget,
      );
    });
  });
}
