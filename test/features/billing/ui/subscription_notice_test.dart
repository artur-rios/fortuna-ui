import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/navigation/external_page_opener.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/billing_users.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/subscription_watch.dart';
import 'package:fortuna_ui/features/billing/ui/subscription_notice.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_sign_out.dart';
import 'package:fortuna_ui/features/local_copy/state/keep_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:fortuna_ui/shared/widgets/entry_page.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/copy_instance.dart';
import '../../../support/fake_external_page_opener.dart';
import '../../local_copy/support/fake_controllers.dart';
import '../../local_copy/support/replica_rig.dart';

const _offer = ServerOffer(paymentsEnabled: true, plans: []);

final _ended = DateTime.utc(2027, 2, 10, 12);
final _deletes = DateTime.utc(2027, 3, 12, 12);

SubscriptionStatus _status({
  SubscriptionStateKind state = SubscriptionStateKind.active,
  bool admitsServer = true,
  bool holdsData = true,
  bool endDateStated = true,
}) => SubscriptionStatus(
  admitsServer: admitsServer,
  holdsData: holdsData,
  cancelsAtPeriodEnd: false,
  connections: 0,
  attachmentBytes: 0,
  plan: PlanId.sync,
  source: SubscriptionSource.paid,
  state: state,
  currentPeriodEndsAt: endDateStated ? _ended : null,
  dataDeletesAt: admitsServer ? null : _deletes,
);

class _Repository implements BillingRepository {
  _Repository(this.status);

  Result<SubscriptionStatus> status;
  int reads = 0;
  Completer<void>? hold;

  @override
  Future<Result<SubscriptionStatus>> subscription() async {
    reads++;
    final answer = status;
    await hold?.future;
    return answer;
  }

  @override
  Future<Result<ServerOffer>> offer() async => const Success(_offer);

  Completer<void>? areaHold;

  @override
  Future<Result<Uri>> customerArea() async {
    await areaHold?.future;
    return Success(Uri.parse('https://moneta.example/portal'));
  }

  @override
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();

  @override
  Future<Result<PlanChange>> changePlan(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();

  @override
  Future<Result<DateTime>> cancel() => throw UnimplementedError();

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
  _Session(this.session);

  final SessionState session;

  @override
  SessionState build() => session;

  void become(SessionState next) => state = next;
}

const _owner = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'subject',
);

class _Rig {
  _Rig(this.repository, this.opener, this.container);

  final _Repository repository;
  final FakeExternalPageOpener opener;
  final ProviderContainer container;
  bool paymentsOn = true;
}

Future<_Rig> _pump(
  WidgetTester tester,
  Result<SubscriptionStatus> status, {
  SessionState session = _owner,
  String location = Routes.home,
  bool paymentsOn = true,
  List<Override> extra = const [],
}) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final repository = _Repository(status);
  final opener = FakeExternalPageOpener();
  late final _Rig rig;
  final container = ProviderContainer(
    overrides: [
      offerProvider.overrideWith((ref) => rig.paymentsOn ? _offer : null),
      billingRepositoryProvider.overrideWithValue(repository),
      externalPageOpenerProvider.overrideWithValue(opener),
      platformLocalesProvider.overrideWithValue([const Locale('en', 'US')]),
      sessionProvider.overrideWith(() => _Session(session)),
      ...extra,
    ],
  );
  addTearDown(container.dispose);
  rig = _Rig(repository, opener, container)..paymentsOn = paymentsOn;

  final router = GoRouter(
    initialLocation: location,
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            SubscriptionNotice(location: state.uri.path, child: child),
        routes: [
          for (final path in [
            Routes.home,
            Routes.plans,
            Routes.settingsBilling,
          ])
            GoRoute(
              path: path,
              builder: (context, state) =>
                  Scaffold(body: Text('screen ${state.uri.path}')),
            ),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return rig;
}

Finder _key(String key) => find.byKey(Key(key));

void main() {
  setUpAll(initializeDateFormatting);

  group('SubscriptionNotice (UC-52)', () {
    testWidgets('GivenCopyHeld_WhenSignOutOnTheGate_ThenAskedBeforeAnything'
        'Ends (UC-60 AF-01)', (tester) async {
      final copySignOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: true,
            forAnotherSubject: false,
          ),
        );
      final rig = await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        extra: [
          instanceConfigProvider.overrideWith(
            () => CopyInstance(_owner.subjectReference),
          ),
          copySignOutControllerProvider.overrideWith(() => copySignOut),
        ],
      );

      await tester.tap(_key('billing.notice.signOut'));
      await tester.pumpAndSettle();

      expect(copySignOut.calls, ['begin']);
      expect(_key('localCopy.signOut'), findsOneWidget);
      expect(
        find.text("2 changes haven't reached the server."),
        findsOneWidget,
      );
      expect(rig.container.read(sessionProvider), isA<SignedIn>());
    });

    testWidgets('Given a subscription that has ended '
        'When the gate stands in for the screens '
        'Then it is framed as the entry screens are, with no way back in '
        'its bar', (tester) async {
      await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
      );

      final gate = _key('billing.notice.gate');
      expect(gate, findsOneWidget);
      expect(
        find.ancestor(of: gate, matching: find.byType(EntryPage)),
        findsOneWidget,
      );
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(bar.automaticallyImplyLeading, isFalse);
    });

    testWidgets('GivenNotAdmittedInCopy_WhenGateShown_ThenKeepThisDevices'
        'CopyNotTakeMyData (UC-61)', (tester) async {
      final keep = FakeKeepCopy();
      await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        extra: [
          instanceConfigProvider.overrideWith(
            () => CopyInstance(_owner.subjectReference),
          ),
          keepCopyControllerProvider.overrideWith(() => keep),
        ],
      );

      expect(_key('billing.notice.gate'), findsOneWidget);
      expect(_key('billing.notice.takeData'), findsNothing);
      expect(
        find.descendant(
          of: _key('localCopy.keep'),
          matching: find.text("Keep this device's copy"),
        ),
        findsOneWidget,
      );

      await tester.tap(_key('localCopy.keep'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['begin']);
    });

    testWidgets('GivenNeverSubscribedInCopy_WhenGateShown_ThenKeepOffered '
        '(UC-61)', (tester) async {
      await _pump(
        tester,
        Success(_status(admitsServer: false, holdsData: false)),
        extra: [
          instanceConfigProvider.overrideWith(
            () => CopyInstance(_owner.subjectReference),
          ),
          keepCopyControllerProvider.overrideWith(FakeKeepCopy.new),
        ],
      );

      expect(_key('localCopy.keep'), findsOneWidget);
    });

    testWidgets('GivenAnotherAccountsCopy_WhenGateShown_ThenNoKeep (UC-61)', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        extra: [
          instanceConfigProvider.overrideWith(
            () => CopyInstance('another-subject'),
          ),
          keepCopyControllerProvider.overrideWith(FakeKeepCopy.new),
        ],
      );

      expect(_key('localCopy.keep'), findsNothing);
    });

    testWidgets('GivenCopyHeldElsewhere_WhenGateShown_ThenNeitherTakeNor'
        'KeepButTheElsewhereText (UC-61, A65)', (tester) async {
      final rig = await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        extra: [
          instanceConfigProvider.overrideWith(
            () => CopyInstance(_owner.subjectReference),
          ),
          keepCopyControllerProvider.overrideWith(FakeKeepCopy.new),
        ],
      );
      rig.container.read(copyHeldElsewhereProvider.notifier).report(true);
      await tester.pumpAndSettle();

      expect(_key('billing.notice.gate'), findsOneWidget);
      expect(_key('billing.notice.takeData'), findsNothing);
      expect(_key('localCopy.keep'), findsNothing);
      expect(find.text(copyHeldElsewhere), findsOneWidget);
    });

    testWidgets('GivenEndedKeptInCopy_WhenOnPlans_ThenBannerOffersKeepNot'
        'TakeMyData (UC-61)', (tester) async {
      await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        location: Routes.plans,
        extra: [
          instanceConfigProvider.overrideWith(
            () => CopyInstance(_owner.subjectReference),
          ),
          keepCopyControllerProvider.overrideWith(FakeKeepCopy.new),
        ],
      );

      expect(_key('billing.notice.ended'), findsOneWidget);
      expect(_key('billing.notice.takeData'), findsNothing);
      expect(_key('localCopy.keep'), findsOneWidget);
    });

    testWidgets('GivenSubscribedAgain_WhenAdmitted_ThenSyncResumesAndCopy'
        'Kept (UC-61 AF-01)', (tester) async {
      final replica = FakeReplica([])..write();
      final sync = FakeSync();
      final rig = await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        extra: [
          instanceConfigProvider.overrideWith(
            () => CopyInstance(_owner.subjectReference),
          ),
          replicaRepositoryProvider.overrideWithValue(replica),
          syncControllerProvider.overrideWith(() => sync),
        ],
      );
      await tester.tap(_key('localCopy.keep'));
      await tester.pumpAndSettle();
      expect(
        rig.container.read(keepCopyControllerProvider),
        isA<KeepCopyTold>(),
      );

      rig.repository.status = Success(_status());
      rig.container.invalidate(subscriptionWatchProvider);
      await tester.pumpAndSettle();

      expect(_key('billing.notice.gate'), findsNothing);
      expect(find.text('screen /'), findsOneWidget);
      expect(
        rig.container.read(keepCopyControllerProvider),
        const KeepCopyIdle(),
        reason: 'the keep not begun in the core is left',
      );
      expect(sync.cycles, 1, reason: 'sync resumes');
      expect(replica.ends, isEmpty, reason: 'the copy is kept');
      expect(
        rig.container.read(instanceConfigProvider).localCopy?.ending,
        isNull,
      );
    });

    testWidgets(
      'GivenNotAdmitting_WhenAppShown_ThenGateWithPlansTakeDataAndSignOut',
      (tester) async {
        await _pump(
          tester,
          Success(
            _status(admitsServer: false, state: SubscriptionStateKind.ended),
          ),
        );

        expect(find.text('screen /'), findsNothing);
        expect(_key('billing.notice.gate'), findsOneWidget);
        expect(
          find.textContaining(
            'Your subscription ended on Feb 10, 2027. '
            'The server deletes your data on Mar 12, 2027.',
          ),
          findsOneWidget,
        );
        expect(_key('billing.notice.plans'), findsOneWidget);
        expect(_key('billing.notice.takeData'), findsOneWidget);
        expect(_key('billing.notice.billing'), findsOneWidget);
        expect(_key('billing.notice.signOut'), findsOneWidget);
      },
    );

    testWidgets('GivenNeverSubscribed_WhenAppShown_ThenGateWithoutTakeData'
        'OrBilling (AF-04)', (tester) async {
      // The API's answer for a profile that never subscribed: 200, usage
      // filled in, source, plan and state absent.
      await _pump(
        tester,
        const Success(
          SubscriptionStatus(
            admitsServer: false,
            holdsData: true,
            cancelsAtPeriodEnd: false,
            connections: 0,
            attachmentBytes: 0,
          ),
        ),
      );

      expect(_key('billing.notice.gate'), findsOneWidget);
      expect(
        tester.widget<Text>(_key('billing.notice.gateText')).data,
        "Using your account on Fortuna's server needs a subscription.",
      );
      expect(_key('billing.notice.plans'), findsOneWidget);
      expect(_key('billing.notice.takeData'), findsNothing);
      expect(_key('billing.notice.billing'), findsNothing);
      expect(find.textContaining('There is no free trial'), findsNothing);
    });

    testWidgets('GivenNotFound_WhenRead_ThenPaymentsOffAndNoNotice', (
      tester,
    ) async {
      // 404 from GET /api/subscription: payments were switched off between
      // the offer's read and this one.
      await _pump(
        tester,
        const Failure(message: 'Payments are off.', kind: FailureKind.notFound),
      );

      expect(_key('billing.notice.gate'), findsNothing);
      expect(_key('billing.notice.banner'), findsNothing);
      expect(find.text('screen /'), findsOneWidget);
    });

    testWidgets('GivenNotAdmitting_WhenOnPlans_ThenPlansStayReachable', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        location: Routes.plans,
      );

      expect(find.text('screen /plans'), findsOneWidget);
      expect(_key('billing.notice.gate'), findsNothing);
      // The ended notice says what it keeps, and how to get it, over Plans.
      expect(_key('billing.notice.ended'), findsOneWidget);
      expect(_key('billing.notice.takeData'), findsOneWidget);
    });

    testWidgets('GivenNotAdmitting_WhenSeePlans_ThenPlansOpen', (tester) async {
      await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
      );

      await tester.tap(_key('billing.notice.plans'));
      await tester.pumpAndSettle();

      expect(find.text('screen /plans'), findsOneWidget);
    });

    testWidgets('GivenPastDue_WhenShown_ThenLateBanner', (tester) async {
      await _pump(
        tester,
        Success(_status(state: SubscriptionStateKind.pastDue)),
      );

      expect(find.text('screen /'), findsOneWidget);
      expect(
        find.text('Your payment is late. Moneta is retrying it.'),
        findsOneWidget,
      );
      expect(_key('billing.notice.payNow'), findsNothing);
    });

    testWidgets('GivenSuspended_WhenShown_ThenOverdueBannerWithPayNow', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        Success(_status(state: SubscriptionStateKind.suspended)),
      );

      expect(find.text('screen /'), findsOneWidget);
      expect(
        find.text(
          'Your payment is overdue, so bank synchronizations are paused.',
        ),
        findsOneWidget,
      );

      await tester.tap(_key('billing.notice.payNow'));
      await tester.pumpAndSettle();

      expect(rig.opener.opened, [Uri.parse('https://moneta.example/portal')]);
    });

    testWidgets('GivenEndedKept_WhenShownOnSettings_ThenDeletionBanner', (
      tester,
    ) async {
      await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        location: Routes.settingsBilling,
      );

      expect(find.text('screen /settings/billing'), findsOneWidget);
      expect(
        find.textContaining('The server deletes your data on Mar 12, 2027.'),
        findsOneWidget,
      );
      expect(_key('billing.notice.takeData'), findsOneWidget);
      expect(_key('billing.notice.plans'), findsOneWidget);
    });

    testWidgets('GivenEndedWithoutEndDate_WhenGateShown_ThenBillingsEnded'
        'Text (M2)', (tester) async {
      await _pump(
        tester,
        Success(
          _status(
            admitsServer: false,
            state: SubscriptionStateKind.ended,
            endDateStated: false,
          ),
        ),
      );

      // The same words Settings → Billing uses for the same subscription.
      expect(
        tester.widget<Text>(_key('billing.notice.gateText')).data,
        'Your subscription ended. The server deletes your data on '
        'Mar 12, 2027.',
      );
    });

    testWidgets('GivenSuspended_WhenPayNowDoubleTapped_ThenOneTab (M2)', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        Success(_status(state: SubscriptionStateKind.suspended)),
      );
      final hold = Completer<void>();
      rig.repository.areaHold = hold;

      await tester.tap(_key('billing.notice.payNow'));
      await tester.pump();
      await tester.tap(_key('billing.notice.payNow'));
      await tester.pump();
      hold.complete();
      await tester.pumpAndSettle();

      expect(rig.opener.begun, 1);
      expect(rig.opener.opened, hasLength(1));
    });

    testWidgets('GivenActive_WhenShown_ThenNoNotice', (tester) async {
      await _pump(tester, Success(_status()));

      expect(find.text('screen /'), findsOneWidget);
      expect(_key('billing.notice.gate'), findsNothing);
      expect(_key('billing.notice.banner'), findsNothing);
    });

    testWidgets('GivenPaymentsTurnedOff_WhenNextRead_ThenEveryNoticeGone', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        Success(_status(state: SubscriptionStateKind.suspended)),
      );
      expect(_key('billing.notice.banner'), findsOneWidget);

      // The instance switches payments off while the app is open; the next
      // read (here, the hourly one) removes the notice, and the offer every
      // other screen reads is read again too.
      rig
        ..paymentsOn = false
        ..repository.status = const Failure(
          message: 'Payments are off.',
          kind: FailureKind.paymentRequired,
          code: 'subscription-required',
        );
      rig.container.invalidate(subscriptionWatchProvider);
      await tester.pumpAndSettle();

      expect(_key('billing.notice.banner'), findsNothing);
      expect(_key('billing.notice.gate'), findsNothing);
      expect(find.text('screen /'), findsOneWidget);
      expect(rig.container.read(offerProvider).value, isNull);
    });

    testWidgets('GivenPaymentsTurnedOff_WhenGateShown_ThenScreensReturn', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
      );
      expect(_key('billing.notice.gate'), findsOneWidget);

      rig.paymentsOn = false;
      rig.container.invalidate(subscriptionWatchProvider);
      await tester.pumpAndSettle();

      expect(_key('billing.notice.gate'), findsNothing);
      expect(find.text('screen /'), findsOneWidget);
    });

    testWidgets('GivenPaymentRequired_WhenSeenAnywhere_ThenSubscriptionRead', (
      tester,
    ) async {
      final rig = await _pump(tester, Success(_status()));
      final before = rig.repository.reads;

      rig.repository.status = Success(
        _status(admitsServer: false, state: SubscriptionStateKind.ended),
      );
      rig.container.read(paymentRequiredSignalProvider.notifier).signal();
      await tester.pumpAndSettle();

      expect(rig.repository.reads, before + 1);
      expect(_key('billing.notice.gate'), findsOneWidget);
    });

    testWidgets(
      'GivenSeveral402sWhileReading_WhenSignalled_ThenOneFurtherReadAtMost',
      (tester) async {
        final rig = await _pump(tester, Success(_status()));
        final before = rig.repository.reads;
        final hold = Completer<void>();
        rig.repository.hold = hold;

        final signal = rig.container.read(
          paymentRequiredSignalProvider.notifier,
        );
        signal.signal();
        await tester.pump();
        signal
          ..signal()
          ..signal();
        await tester.pump();
        hold.complete();
        await tester.pumpAndSettle();

        // The one that started, and one more for the rest of the burst.
        expect(rig.repository.reads, before + 2);
      },
    );

    testWidgets(
      'Given402MidRead_WhenItsAnswerPredatesIt_ThenOneMoreReadShowsGate',
      (tester) async {
        final rig = await _pump(tester, Success(_status()));
        final before = rig.repository.reads;
        final hold = Completer<void>();
        rig.repository.hold = hold;
        final signal = rig.container.read(
          paymentRequiredSignalProvider.notifier,
        );

        signal.signal();
        await tester.pump();
        // The subscription ended; this read was answered from before that.
        rig.repository.status = Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        );
        signal.signal();
        await tester.pump();
        rig.repository.hold = null;
        hold.complete();
        await tester.pumpAndSettle();

        expect(rig.repository.reads, before + 2);
        expect(_key('billing.notice.gate'), findsOneWidget);
      },
    );

    testWidgets('GivenGateForOneAccount_WhenAnotherSignsIn_ThenNoGateWhile'
        'ItsSubscriptionIsRead', (tester) async {
      final rig = await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
      );
      expect(_key('billing.notice.gate'), findsOneWidget);

      final hold = Completer<void>();
      rig.repository
        ..hold = hold
        ..status = Success(_status());
      (rig.container.read(sessionProvider.notifier) as _Session).become(
        const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.connected,
          subjectReference: 'another',
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(_key('billing.notice.gate'), findsNothing);
      expect(find.text('screen /'), findsOneWidget);

      hold.complete();
      await tester.pumpAndSettle();
      expect(_key('billing.notice.gate'), findsNothing);
    });

    testWidgets('GivenLocalMode_WhenShown_ThenNoNotice', (tester) async {
      final rig = await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        session: const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.local,
          subjectReference: 'local',
        ),
      );

      expect(find.text('screen /'), findsOneWidget);
      expect(_key('billing.notice.gate'), findsNothing);
      expect(rig.repository.reads, 0);
    });

    testWidgets('GivenAdministrator_WhenShown_ThenNoNotice', (tester) async {
      final rig = await _pump(
        tester,
        Success(
          _status(admitsServer: false, state: SubscriptionStateKind.ended),
        ),
        session: const SignedIn(
          role: Role.instanceAdministrator,
          mode: AppMode.connected,
          subjectReference: 'admin',
        ),
      );

      expect(find.text('screen /'), findsOneWidget);
      expect(rig.repository.reads, 0);
    });

    testWidgets('GivenAdministrator_WhenPaymentsTurnedOff_ThenOfferReadAgain '
        '(Review Focus 5)', (tester) async {
      final rig = await _pump(
        tester,
        Success(_status()),
        session: const SignedIn(
          role: Role.instanceAdministrator,
          mode: AppMode.connected,
          subjectReference: 'admin',
        ),
      );
      expect(rig.container.read(offerProvider).value, isNotNull);

      // The hourly read (or a resume): the administrator's Users goes with
      // the offer.
      rig.paymentsOn = false;
      rig.container.invalidate(subscriptionWatchProvider);
      await tester.pumpAndSettle();

      expect(rig.container.read(offerProvider).value, isNull);
      expect(rig.repository.reads, 0);
    });

    testWidgets('GivenSubscriptionUnreadable_WhenShown_ThenNoNotice', (
      tester,
    ) async {
      await _pump(
        tester,
        const Failure(message: 'down', kind: FailureKind.unreachable),
      );

      expect(find.text('screen /'), findsOneWidget);
      expect(_key('billing.notice.gate'), findsNothing);
    });
  });
}
