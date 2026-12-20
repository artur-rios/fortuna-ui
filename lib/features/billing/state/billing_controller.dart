/// Settings → Billing: reading the subscription and acting on it (UC-51).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/result/result.dart';
import '../data/billing_repository.dart';
import '../domain/plans.dart';
import '../domain/subscription.dart';
import 'plans_controller.dart';
import 'subscription_watch.dart';

/// The caller's subscription with the API's reason when it cannot be read.
/// An account that never subscribed is a [Success] without a subscription
/// ([SubscriptionStatus.hasSubscription], AF-04); a `notFound` failure means
/// the instance takes no payments.
final billingSubscriptionProvider =
    FutureProvider.autoDispose<Result<SubscriptionStatus>>(
      (ref) => ref.watch(billingRepositoryProvider).subscription(),
    );

/// What the last action did, shown on the Billing screen.
@immutable
sealed class BillingActionState {
  const BillingActionState();
}

final class BillingIdle extends BillingActionState {
  const BillingIdle();
}

final class BillingWorking extends BillingActionState {
  const BillingWorking();
}

/// The API took a plan change; [change] says when it applies.
final class BillingChanged extends BillingActionState {
  const BillingChanged(this.plan, this.period, this.change);

  final PlanId plan;
  final BillingPeriod period;
  final PlanChange change;
}

/// The API took the cancellation; the plan ends on [endsAt].
final class BillingCancelled extends BillingActionState {
  const BillingCancelled(this.endsAt);

  final DateTime endsAt;
}

/// The API refused; [message] is its own.
final class BillingRefused extends BillingActionState {
  const BillingRefused(this.message);

  final String message;
}

final billingControllerProvider =
    NotifierProvider.autoDispose<BillingController, BillingActionState>(
      BillingController.new,
    );

class BillingController extends Notifier<BillingActionState> {
  @override
  BillingActionState build() => const BillingIdle();

  BillingRepository get _repository => ref.read(billingRepositoryProvider);

  void dismiss() => state = const BillingIdle();

  /// Shows [message] as a refusal the app itself found.
  void refuse(String message) => state = BillingRefused(message);

  Future<void> changePlan(PlanId plan, BillingPeriod period) async {
    if (state is BillingWorking) return;
    state = const BillingWorking();
    switch (await _repository.changePlan(plan, period)) {
      case Success(:final value):
        _refresh();
        state = BillingChanged(plan, period, value);
      case Failure(:final message):
        state = BillingRefused(message);
    }
  }

  Future<void> cancel() async {
    if (state is BillingWorking) return;
    state = const BillingWorking();
    switch (await _repository.cancel()) {
      case Success(:final value):
        _refresh();
        state = BillingCancelled(value);
      case Failure(:final message):
        state = BillingRefused(message);
    }
  }

  /// Moneta's customer area; a refusal is shown, and the caller closes the
  /// tab it began.
  Future<Uri?> customerArea() async {
    state = const BillingWorking();
    switch (await _repository.customerArea()) {
      case Success(:final value):
        state = const BillingIdle();
        return value;
      case Failure(:final message):
        state = BillingRefused(message);
        return null;
    }
  }

  /// What the change or the cancellation changed is read again everywhere,
  /// the notices across the app included (UC-52).
  void _refresh() {
    ref.invalidate(billingSubscriptionProvider);
    ref.invalidate(ownSubscriptionProvider);
    ref.invalidate(plansProvider);
    ref.invalidate(subscriptionWatchProvider);
  }
}
