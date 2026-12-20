/// Subscribing on Moneta's checkout, and waiting for it to confirm (UC-50,
/// FR-BL-04 … FR-BL-06).
///
/// The checkout tab is begun in the click that chooses a plan, because a
/// browser only lets a click open one; the API answers with its address
/// afterwards. The payment is confirmed by Moneta to the server, never to this
/// device, so the app reads the subscription every five seconds, and again on
/// resume, until it admits the server, an hour passes, or the user stops.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/navigation/external_page_opener.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/clock.dart';
import '../data/billing_repository.dart';
import '../domain/plans.dart';
import '../domain/subscription.dart';
import 'data_move_controller.dart';
import 'plans_controller.dart';
import 'subscription_watch.dart';

/// How often the subscription is read while waiting.
const subscribePollInterval = Duration(seconds: 5);

/// How long the app waits for Moneta before it stops (AF-04).
const subscribeWaitLimit = Duration(hours: 1);

/// Runs [callback] every [interval] until the returned function is called.
/// Behind a provider so that a test drives time by hand.
abstract interface class PollScheduler {
  void Function() every(Duration interval, void Function() callback);
}

class _TimerScheduler implements PollScheduler {
  const _TimerScheduler();

  @override
  void Function() every(Duration interval, void Function() callback) {
    final timer = Timer.periodic(interval, (_) => callback());
    return timer.cancel;
  }
}

final pollSchedulerProvider = Provider<PollScheduler>(
  (ref) => const _TimerScheduler(),
);

@immutable
sealed class SubscribeState {
  const SubscribeState();
}

/// Nothing under way.
final class SubscribeIdle extends SubscribeState {
  const SubscribeIdle();
}

/// The user is in local mode or signed out: subscribing needs an account on
/// Fortuna's server (AF-01). Nothing was changed.
final class SubscribeNeedsAccount extends SubscribeState {
  const SubscribeNeedsAccount();
}

/// The checkout is being requested.
final class SubscribeOpening extends SubscribeState {
  const SubscribeOpening();
}

/// The checkout is open and Moneta has not confirmed yet.
final class SubscribeWaiting extends SubscribeState {
  const SubscribeWaiting(this.since);

  final DateTime since;
}

/// The subscription admits the server. Task 7's move-up offer follows.
final class SubscribeConfirmed extends SubscribeState {
  const SubscribeConfirmed(this.subscription);

  final SubscriptionStatus subscription;
}

/// Waiting ended without a confirmation: the hour passed or the user stopped.
/// Fortuna charged nothing, and the user may try again (AF-04).
final class SubscribeStopped extends SubscribeState {
  const SubscribeStopped();
}

/// The checkout was refused (AF-07) or could not be shown.
final class SubscribeFailed extends SubscribeState {
  const SubscribeFailed(this.failure);

  final Failure<Object?> failure;
}

final subscribeControllerProvider =
    NotifierProvider<SubscribeController, SubscribeState>(
      SubscribeController.new,
    );

class SubscribeController extends Notifier<SubscribeState> {
  void Function()? _cancelPolling;
  bool _reading = false;

  /// Bumped whenever a run ends, so that a late answer cannot revive it.
  int _run = 0;

  @override
  SubscribeState build() {
    ref.onDispose(_stopPolling);
    // Waiting belongs to the session and the instance it began under: when
    // either changes (a sign-out, another instance) nothing is read for it.
    ref.listen(sessionProvider, (previous, next) => _reset());
    ref.listen(instanceConfigProvider, (previous, next) {
      if (previous?.mode != next.mode || previous?.address != next.address) {
        _reset();
      }
    });
    return const SubscribeIdle();
  }

  /// Call synchronously from the click: the tab is begun before any await.
  void subscribe(PlanId plan, BillingPeriod period) {
    if (state is SubscribeOpening || state is SubscribeWaiting) return;

    final session = ref.read(sessionProvider);
    if (session is! SignedIn || session.mode == AppMode.local) {
      state = const SubscribeNeedsAccount();
      return;
    }

    final pending = ref.read(externalPageOpenerProvider).begin();
    state = const SubscribeOpening();
    unawaited(_checkout(pending, plan, period, ++_run));
  }

  Future<void> _checkout(
    PendingExternalPage pending,
    PlanId plan,
    BillingPeriod period,
    int run,
  ) async {
    final result = await ref
        .read(billingRepositoryProvider)
        .startCheckout(plan, period);
    if (!ref.mounted || run != _run) {
      pending.abandon();
      return;
    }

    switch (result) {
      case Failure<Uri>():
        pending.abandon();
        state = SubscribeFailed(result);
        if (result.code == 'subscription-exists') _refreshSubscription();
      case Success<Uri>(:final value):
        final opened = await pending.open(value);
        if (!ref.mounted || run != _run) return;
        if (!opened) {
          pending.abandon();
          state = const SubscribeFailed(
            Failure<Object?>(
              message:
                  'The checkout could not be opened. If your browser '
                  'blocked the window, allow it and try again.',
              kind: FailureKind.forbidden,
            ),
          );
          return;
        }
        state = SubscribeWaiting(ref.now());
        _cancelPolling = ref
            .read(pollSchedulerProvider)
            .every(subscribePollInterval, () => unawaited(_poll()));
    }
  }

  /// The app was resumed: Moneta may have confirmed while it was away.
  Future<void> resumed() => _poll();

  /// The user stops waiting (AF-04).
  void stopWaiting() {
    if (state is! SubscribeWaiting) return;
    _end(const SubscribeStopped());
  }

  /// Back to the plans, from the explanation or a message.
  void dismiss() {
    if (state is SubscribeOpening || state is SubscribeWaiting) return;
    state = const SubscribeIdle();
  }

  /// The user leaves local mode to sign in on the default instance (AF-01).
  ///
  /// The local session ends first, as a sign-out does: its token must not
  /// reach the server, and what was cached from the local data must go. That
  /// only clears the token store and invalidates providers; the core and the
  /// local account are not touched, so [InstanceConfigController.useLocalMode]
  /// brings the user back to them. Answers whether the device may go on to
  /// sign in or up.
  Future<bool> chooseSignIn() async {
    final instances = ref.read(instanceConfigProvider.notifier);
    if (ref.read(instanceConfigProvider).mode == AppMode.local) {
      if (!ref.read(appConfigProvider).hasDefaultInstance) {
        state = const SubscribeFailed(
          Failure<Object?>(
            message: 'This app names no Fortuna server to sign in to.',
            kind: FailureKind.unavailableOffline,
          ),
        );
        return false;
      }
      final outcome = await ref.read(sessionProvider.notifier).signOut();
      if (!ref.mounted) return false;
      if (outcome is SignOutFailed) {
        state = SubscribeFailed(
          Failure<Object?>(
            message: outcome.message,
            kind: FailureKind.serverError,
          ),
        );
        return false;
      }
      await instances.useDefaultInstance();
    }
    if (!ref.mounted) return false;
    state = const SubscribeIdle();
    return true;
  }

  Future<void> _poll() async {
    final current = state;
    if (current is! SubscribeWaiting || _reading) return;

    // At the hour the app reads once more before giving up: a payment
    // confirmed while it slept is not "nothing charged".
    final expired = ref.now().difference(current.since) >= subscribeWaitLimit;

    final run = _run;
    _reading = true;
    final Result<SubscriptionStatus> result;
    try {
      result = await ref.read(billingRepositoryProvider).subscription();
    } finally {
      _reading = false;
    }
    if (!ref.mounted || run != _run || state is! SubscribeWaiting) return;

    if (result case Success<SubscriptionStatus>(:final value)
        when value.admitsServer) {
      _end(SubscribeConfirmed(value));
      _refreshSubscription();
      // The move-up offer (FR-BL-14) or this device's copy (FR-BL-17),
      // captured now: SubscribeConfirmed does not outlive a session change.
      unawaited(
        ref
            .read(dataMoveControllerProvider.notifier)
            .offerAfterSubscribing(value),
      );
    } else if (expired) {
      _end(const SubscribeStopped());
    }
  }

  void _reset() {
    if (state is SubscribeIdle) return;
    _end(const SubscribeIdle());
  }

  void _end(SubscribeState next) {
    _run++;
    _stopPolling();
    state = next;
  }

  void _stopPolling() {
    _cancelPolling?.call();
    _cancelPolling = null;
  }

  /// The subscription is read again everywhere, the gate included: a payment
  /// Moneta confirmed lifts it at once (UC-52).
  void _refreshSubscription() {
    ref.invalidate(ownSubscriptionProvider);
    ref.invalidate(plansProvider);
    ref.invalidate(subscriptionWatchProvider);
  }
}
