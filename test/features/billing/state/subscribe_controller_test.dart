import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/route_guard.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/navigation/external_page_opener.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/session/session_teardown.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/data/local_core_session.dart';
import 'package:fortuna_ui/features/billing/domain/billing_users.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';
import 'package:fortuna_ui/features/billing/state/subscribe_controller.dart';
import 'package:fortuna_ui/features/billing/state/subscription_watch.dart';

import '../../../support/fake_external_page_opener.dart';
import '../support/data_move_rig.dart' show FakeCore;

final _checkout = Uri.parse('https://moneta.example/checkout/abc');

const _admits = SubscriptionStatus(
  admitsServer: true,
  holdsData: false,
  cancelsAtPeriodEnd: false,
  connections: 0,
  attachmentBytes: 0,
);

const _notYet = SubscriptionStatus(
  admitsServer: false,
  holdsData: false,
  cancelsAtPeriodEnd: false,
  connections: 0,
  attachmentBytes: 0,
);

class _Repository implements BillingRepository {
  _Repository(this.events);

  final List<String> events;
  Result<Uri> checkout = Success(_checkout);
  Result<SubscriptionStatus> status = const Success(_notYet);
  int checkouts = 0;
  int reads = 0;

  @override
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period) async {
    events.add('startCheckout');
    checkouts++;
    return checkout;
  }

  @override
  Future<Result<SubscriptionStatus>> subscription() async {
    reads++;
    return status;
  }

  @override
  Future<Result<ServerOffer>> offer() => throw UnimplementedError();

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

class _Scheduler implements PollScheduler {
  _Scheduler(this.clock);

  final _Clock clock;
  void Function()? callback;
  int started = 0;
  int cancelled = 0;

  @override
  void Function() every(Duration interval, void Function() callback) {
    started++;
    this.callback = callback;
    return () {
      cancelled++;
      this.callback = null;
    };
  }

  /// Five seconds pass and the timer fires, if it is still running.
  Future<void> tick() async {
    clock.advance(const Duration(seconds: 5));
    callback?.call();
    await Future<void>.delayed(Duration.zero);
  }
}

class _Clock {
  DateTime now = DateTime.utc(2026, 12, 20, 10);

  void advance(Duration by) => now = now.add(by);
}

class _Session extends SessionController {
  _Session(this.initial);

  final SessionState initial;

  @override
  SessionState build() => initial;
}

class _RecordingCore implements CoreDispatcher {
  int calls = 0;

  @override
  Future<CoreResponse> initialize(String requestJson) async {
    calls++;
    return const CoreResponse(status: 200, body: '');
  }

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    calls++;
    return const CoreResponse(status: 200, body: '');
  }

  @override
  Future<void> dispose() async => calls++;
}

class _FailingTokenStore extends InMemoryTokenStore {
  @override
  Future<void> clear() async => throw StateError('locked');
}

class _Rig {
  _Rig(
    SessionState session, {
    bool defaultInstance = true,
    TokenStore? tokens,
  }) {
    this.tokens = tokens ?? InMemoryTokenStore();
    repository = _Repository(opener.events);
    scheduler = _Scheduler(clock);
    preferences = InMemoryPreferencesStore();
    container = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => _Session(session)),
        billingRepositoryProvider.overrideWithValue(repository),
        offerProvider.overrideWith(
          (ref) => const ServerOffer(paymentsEnabled: true, plans: []),
        ),
        externalPageOpenerProvider.overrideWithValue(opener),
        clockProvider.overrideWithValue(() => clock.now),
        pollSchedulerProvider.overrideWithValue(scheduler),
        preferencesStoreProvider.overrideWithValue(preferences),
        tokenStoreProvider.overrideWithValue(this.tokens),
        coreDispatcherProvider.overrideWithValue(core),
        localCoreSessionOpenerProvider.overrideWithValue(localCore.open),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
        ),
        appConfigProvider.overrideWithValue(
          AppConfig(
            apiBaseUrl: defaultInstance ? 'https://fortuna.example' : '',
            googleClientId: '',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
      ],
    );
  }

  final opener = FakeExternalPageOpener();
  final core = _RecordingCore();

  /// This device's own core, as a data move opens it (Task 7).
  final localCore = FakeCore([]);
  late final TokenStore tokens;
  final clock = _Clock();
  late final _Repository repository;
  late final _Scheduler scheduler;
  late final InMemoryPreferencesStore preferences;
  late final ProviderContainer container;

  SubscribeController get controller =>
      container.read(subscribeControllerProvider.notifier);

  SubscribeState get state => container.read(subscribeControllerProvider);

  /// Keeps the controller alive, as a screen watching it does.
  void listen() => container.listen(subscribeControllerProvider, (_, _) {});
}

const _signedIn = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'subject',
);

const _local = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.local,
  subjectReference: localSubjectReference,
);

Future<_Rig> _waiting() async {
  final rig = _Rig(_signedIn)..listen();
  addTearDown(rig.container.dispose);
  rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);
  await Future<void>.delayed(Duration.zero);
  expect(rig.state, isA<SubscribeWaiting>());
  return rig;
}

void main() {
  group('SubscribeController (UC-50)', () {
    test('GivenLocalMode_WhenSubscribe_ThenNeedsAccountAndLocalSessionKept '
        '(AF-01)', () async {
      final rig = _Rig(_local)..listen();
      addTearDown(rig.container.dispose);

      rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);

      expect(rig.state, isA<SubscribeNeedsAccount>());
      expect(rig.container.read(sessionProvider), _local);
      expect(rig.opener.begun, 0, reason: 'no tab for an explanation');
      expect(rig.repository.checkouts, 0);
    });

    test('GivenSignedOut_WhenSubscribe_ThenNeedsAccount (AF-01)', () {
      final rig = _Rig(const SignedOut())..listen();
      addTearDown(rig.container.dispose);

      rig.controller.subscribe(PlanId.sync, BillingPeriod.yearly);

      expect(rig.state, isA<SubscribeNeedsAccount>());
      expect(rig.repository.checkouts, 0);
    });

    test('GivenNeedsAccount_WhenSignInChosen_ThenSignedOutDefaultInstanceUsed'
        'AndCoreUntouched (AF-01)', () async {
      final rig = _Rig(_local)..listen();
      addTearDown(rig.container.dispose);
      await rig.tokens.write('local-jwt');
      var teardowns = 0;
      rig.container
          .read(sessionTeardownProvider)
          .register('probe', () async => teardowns++);
      await rig.container.read(instanceConfigProvider.notifier).useLocalMode();
      rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);

      expect(await rig.controller.chooseSignIn(), isTrue);

      final instance = rig.container.read(instanceConfigProvider);
      expect(instance.mode, AppMode.connected);
      expect(instance.address, 'https://fortuna.example');
      expect(await rig.preferences.read(PreferenceKey.instanceMode), isNull);
      expect(rig.container.read(sessionProvider), isA<SignedOut>());
      expect(
        await rig.tokens.read(),
        isNull,
        reason: 'no Bearer to the server',
      );
      expect(teardowns, 1, reason: 'cached local data is forgotten');
      expect(rig.core.calls, 0, reason: 'the core is never called');
    });

    test(
      'GivenTokenCannotBeCleared_WhenSignInChosen_ThenFailedAndNotSwitched',
      () async {
        final rig = _Rig(_local, tokens: _FailingTokenStore())..listen();
        addTearDown(rig.container.dispose);
        await rig.container
            .read(instanceConfigProvider.notifier)
            .useLocalMode();

        expect(await rig.controller.chooseSignIn(), isFalse);

        expect(rig.state, isA<SubscribeFailed>());
        expect(rig.container.read(instanceConfigProvider).mode, AppMode.local);
        expect(rig.container.read(sessionProvider), _local);
        expect(await rig.preferences.read(PreferenceKey.instanceMode), 'local');
      },
    );

    test(
      'GivenNoDefaultInstance_WhenSignInChosen_ThenFailedAndStillSignedIn',
      () async {
        final rig = _Rig(_local, defaultInstance: false)..listen();
        addTearDown(rig.container.dispose);
        await rig.container
            .read(instanceConfigProvider.notifier)
            .useLocalMode();

        expect(await rig.controller.chooseSignIn(), isFalse);

        expect(rig.state, isA<SubscribeFailed>());
        expect(rig.container.read(sessionProvider), _local);
      },
    );

    test('GivenUserReturnsWithoutAccount_WhenBackToLocal_ThenLocalModeWith'
        'Data (Review Focus 1)', () async {
      final rig = _Rig(_local)..listen();
      addTearDown(rig.container.dispose);
      final instances = rig.container.read(instanceConfigProvider.notifier);
      await instances.useLocalMode();
      rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);
      await rig.controller.chooseSignIn();
      expect(rig.core.calls, 0);

      // Not invited: the user comes back.
      expect(await instances.useLocalMode(), isTrue);

      final instance = rig.container.read(instanceConfigProvider);
      expect(instance.mode, AppMode.local);
      expect(await rig.preferences.read(PreferenceKey.instanceMode), 'local');
      expect(
        resolveRedirect(
          instance: instance,
          session: rig.container.read(sessionProvider),
          location: Routes.accounts,
        ),
        startsWith(Routes.localSignIn),
      );
    });

    test('GivenSignedIn_WhenSubscribe_ThenTabBegunBeforeCheckoutRequest '
        '(FR-BL-05)', () async {
      final rig = _Rig(_signedIn)..listen();
      addTearDown(rig.container.dispose);

      rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);
      // Synchronously, before any await: the click's own turn. The request
      // goes out only after the tab is begun.
      expect(rig.opener.events, ['begin', 'startCheckout']);
      expect(rig.state, isA<SubscribeOpening>());
      await Future<void>.delayed(Duration.zero);

      expect(rig.opener.events, ['begin', 'startCheckout', 'open $_checkout']);
      expect(rig.state, isA<SubscribeWaiting>());
      expect(rig.scheduler.started, 1);
    });

    test('GivenCheckoutRefused_WhenSubscribe_ThenTabAbandonedAndApiMessage '
        '(AF-07)', () async {
      final rig = _Rig(_signedIn)..listen();
      addTearDown(rig.container.dispose);
      rig.repository.checkout = const Failure(
        message: 'Moneta is unavailable.',
        kind: FailureKind.serverError,
        code: 'billing-unavailable',
      );

      rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);
      await Future<void>.delayed(Duration.zero);

      expect(rig.opener.events, ['begin', 'startCheckout', 'abandon']);
      final state = rig.state as SubscribeFailed;
      expect(state.failure.message, 'Moneta is unavailable.');
      expect(rig.scheduler.started, 0);
    });

    test('GivenPopupBlocked_WhenSubscribe_ThenFailedAndNotWaiting', () async {
      final rig = _Rig(_signedIn)..listen();
      addTearDown(rig.container.dispose);
      rig.opener.accepts = false;

      rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);
      await Future<void>.delayed(Duration.zero);

      expect(rig.state, isA<SubscribeFailed>());
      expect(rig.opener.abandoned, 1);
      expect(rig.scheduler.started, 0);
    });

    test('GivenSubscriptionExists_WhenSubscribe_ThenApiMessageAndSubscription'
        'Reread', () async {
      final rig = _Rig(_signedIn)..listen();
      addTearDown(rig.container.dispose);
      rig.repository.checkout = const Failure(
        message: 'You already have a subscription.',
        kind: FailureKind.conflict,
        code: 'subscription-exists',
      );

      rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);
      await Future<void>.delayed(Duration.zero);

      final state = rig.state as SubscribeFailed;
      expect(state.failure.message, 'You already have a subscription.');
      expect(state.failure.code, 'subscription-exists');
      expect(rig.opener.abandoned, 1);
    });

    test('GivenWaiting_WhenSubscriptionAdmits_ThenConfirmed', () async {
      final rig = await _waiting();

      await rig.scheduler.tick();
      expect(rig.repository.reads, 1);
      expect(rig.state, isA<SubscribeWaiting>());

      rig.repository.status = const Success(_admits);
      await rig.scheduler.tick();

      expect(rig.repository.reads, 2);
      expect(rig.state, isA<SubscribeConfirmed>());
      expect(rig.scheduler.cancelled, 1);
    });

    test(
      'GivenGateShown_WhenConfirmed_ThenWatchReadAgainAndGateGone',
      () async {
        final rig = await _waiting();
        rig.container.listen(subscriptionWatchProvider, (_, _) {});
        expect(
          (await rig.container.read(subscriptionWatchProvider.future)).kind,
          SubscriptionNoticeKind.gate,
        );

        rig.repository.status = const Success(_admits);
        await rig.scheduler.tick();
        await Future<void>.delayed(Duration.zero);

        expect(rig.state, isA<SubscribeConfirmed>());
        expect(
          (await rig.container.read(subscriptionWatchProvider.future)).kind,
          SubscriptionNoticeKind.none,
          reason: 'the gate lifts at once, not at the next resume or hour',
        );
      },
    );

    test('GivenConfirmed_WhenSubscribeStateResets_ThenMoveUpOfferStays '
        '(UC-50 step 5)', () async {
      final rig = await _waiting();
      rig.repository.status = const Success(_admits);

      await rig.scheduler.tick();
      await Future<void>.delayed(Duration.zero);

      // The offer is derived from what is stored, so it outlives the
      // subscribe flow's state (and a restart).
      final offer = await rig.container.read(localDataDecisionProvider.future);
      expect(offer.kind, LocalDataDecisionKind.moveUp);
      expect(rig.localCore.openSessions, 0);

      rig.controller.dismiss();

      expect(rig.state, isA<SubscribeIdle>());
      expect(
        (await rig.container.read(localDataDecisionProvider.future)).kind,
        LocalDataDecisionKind.moveUp,
      );
    });

    test('GivenWaiting_WhenAReadFails_ThenWaitingGoesOn', () async {
      final rig = await _waiting();
      rig.repository.status = const Failure(
        message: 'offline',
        kind: FailureKind.unreachable,
      );

      await rig.scheduler.tick();

      expect(rig.state, isA<SubscribeWaiting>());
    });

    test(
      'GivenWaiting_WhenAnHourPasses_ThenStopped (AF-04, Review Focus 2)',
      () async {
        final rig = await _waiting();

        rig.clock.advance(const Duration(minutes: 59));
        await rig.scheduler.tick();
        expect(rig.state, isA<SubscribeWaiting>());

        rig.clock.advance(const Duration(minutes: 1));
        await rig.scheduler.tick();

        expect(rig.state, isA<SubscribeStopped>());
        expect(rig.scheduler.callback, isNull, reason: 'polling is cancelled');
      },
    );

    test(
      'GivenPaidWhileAppSlept_WhenHourHasPassed_ThenConfirmedNotStopped',
      () async {
        final rig = await _waiting();
        rig.repository.status = const Success(_admits);

        rig.clock.advance(const Duration(hours: 3));
        await rig.controller.resumed();

        expect(rig.state, isA<SubscribeConfirmed>());
      },
    );

    test('GivenWaiting_WhenSignedOut_ThenIdleAndNoFurtherReads', () async {
      final rig = await _waiting();

      await rig.container.read(sessionProvider.notifier).signOut();
      await rig.scheduler.tick();

      expect(rig.state, isA<SubscribeIdle>());
      expect(rig.repository.reads, 0);
      expect(rig.scheduler.callback, isNull);
    });

    test(
      'GivenWaiting_WhenInstanceChanges_ThenIdleAndPollingCancelled',
      () async {
        final rig = await _waiting();

        await rig.container
            .read(instanceConfigProvider.notifier)
            .useInstance('https://other.example');

        expect(rig.state, isA<SubscribeIdle>());
        expect(rig.scheduler.cancelled, 1);
      },
    );

    test('GivenWaiting_WhenResumed_ThenReadAtOnce', () async {
      final rig = await _waiting();
      rig.repository.status = const Success(_admits);

      await rig.controller.resumed();

      expect(rig.repository.reads, 1);
      expect(rig.state, isA<SubscribeConfirmed>());
    });

    test('GivenWaitingAnHour_WhenResumed_ThenStoppedWithoutPaying', () async {
      final rig = await _waiting();

      rig.clock.advance(const Duration(hours: 2));
      await rig.controller.resumed();

      expect(rig.state, isA<SubscribeStopped>());
      expect(rig.repository.reads, 1, reason: 'one last read first');
    });

    test('GivenWaiting_WhenUserStops_ThenStoppedAndPollingCancelled', () async {
      final rig = await _waiting();

      rig.controller.stopWaiting();
      await rig.scheduler.tick();

      expect(rig.state, isA<SubscribeStopped>());
      expect(rig.repository.reads, 0);
      expect(rig.scheduler.cancelled, 1);
    });

    test('GivenStopped_WhenSubscribeAgain_ThenNewCheckout', () async {
      final rig = await _waiting();
      rig.controller.stopWaiting();

      rig.controller.subscribe(PlanId.syncOpenFinance, BillingPeriod.yearly);
      await Future<void>.delayed(Duration.zero);

      expect(rig.repository.checkouts, 2);
      expect(rig.opener.begun, 2);
      expect(rig.state, isA<SubscribeWaiting>());
      expect(rig.scheduler.started, 2);
    });

    test('GivenWaiting_WhenDisposed_ThenPollingCancelled', () async {
      final rig = await _waiting();

      rig.container.dispose();

      expect(rig.scheduler.cancelled, 1);
    });

    test('GivenWaiting_WhenSubscribeAgain_ThenIgnored', () async {
      final rig = await _waiting();

      rig.controller.subscribe(PlanId.sync, BillingPeriod.monthly);

      expect(rig.opener.begun, 1);
      expect(rig.repository.checkouts, 1);
    });
  });
}
