/// What the Plans screen shows, and what Settings needs to know about the
/// caller's subscription (UC-49, FR-BL-01, FR-BL-02).
///
/// [offerProvider] folds "unreachable" into `null`, the same as "payments
/// off", which is right for every screen that only hides billing. Plans is the
/// one screen that must tell the two apart (AF-01 says there are no plans,
/// AF-03 gives the API's reason and *Try again*), so it reads the repository's
/// `offer()` Result itself here.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/copy_transport.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../data/billing_repository.dart';
import '../data/plans_source.dart';
import '../domain/plans.dart';
import '../domain/subscription.dart';

/// The repository of the plans' instance, or `null` when there is none
/// (local mode on a build without a default instance, AF-04).
final plansRepositoryProvider = Provider<BillingRepository?>((ref) {
  final dio = ref.watch(plansDioProvider);
  return dio == null ? null : HttpBillingRepository.fromDio(dio);
});

/// What the Plans screen is in.
sealed class PlansState {
  const PlansState();
}

/// Payments are off, or there is no instance to ask (AF-01, AF-04).
final class PlansNone extends PlansState {
  const PlansNone();
}

/// The instance could not be read; [message] is the API's reason (AF-03).
final class PlansUnreachable extends PlansState {
  const PlansUnreachable(this.message);

  final String message;
}

/// The plans, and the caller's subscription when they have one (AF-05).
final class PlansShown extends PlansState {
  const PlansShown(this.offer, this.subscription);

  final ServerOffer offer;
  final SubscriptionStatus? subscription;
}

/// The caller's subscription: only a signed-in user of an instance has one to
/// read. In local mode the core does not implement it, so nothing is asked.
final ownSubscriptionProvider = FutureProvider.autoDispose<SubscriptionStatus?>(
  (ref) async {
    final session = ref.watch(sessionProvider);
    if (!ref.watch(serverSessionVerifiedProvider) ||
        session is! SignedIn ||
        session.mode == AppMode.local) {
      return null;
    }
    final result = await ref.watch(billingRepositoryProvider).subscription();
    return result.valueOrNull;
  },
);

final plansProvider = FutureProvider.autoDispose<PlansState>((ref) async {
  final repository = ref.watch(plansRepositoryProvider);
  if (repository == null) return const PlansNone();

  final result = await repository.offer();
  switch (result) {
    case Failure(:final message):
      return PlansUnreachable(message);
    case Success(:final value):
      if (!value.paymentsEnabled) return const PlansNone();
      final subscription = await ref.watch(ownSubscriptionProvider.future);
      return PlansShown(
        value,
        subscription != null && subscription.admitsServer ? subscription : null,
      );
  }
});
