import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/subscription_watch.dart';

import '../../../support/copy_instance.dart';

/// A server that answers the subscription with a 401, as the bearer
/// interceptor then reports it to the session.
class _Unauthorized implements BillingRepository {
  _Unauthorized(this.rejected);

  final Future<void> Function() rejected;
  int requests = 0;

  @override
  Future<Result<SubscriptionStatus>> subscription() async {
    requests++;
    if (requests < 6) await rejected();
    return const Failure(message: 'No.', kind: FailureKind.unauthenticated);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('GivenCopy_WhenSubscriptionAnswers401_ThenReadOnceNoLoop '
      '(FR-SY-07, UC-57 AF-03)', () async {
    late final ProviderContainer container;
    final server = _Unauthorized(
      () => container.read(sessionProvider.notifier).rejectedByApi(),
    );
    container = ProviderContainer(
      overrides: [
        instanceConfigProvider.overrideWith(CopyInstance.new),
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        billingRepositoryProvider.overrideWithValue(server),
        offerProvider.overrideWith(
          (ref) => const ServerOffer(paymentsEnabled: true, plans: []),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(subscriptionWatchProvider, (_, _) {});
    await container
        .read(sessionProvider.notifier)
        .grant(
          token: 't',
          session: const SignedIn(
            role: Role.accountOwner,
            mode: AppMode.connected,
            subjectReference: 'subject-1',
          ),
        );

    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(
      (container.read(sessionProvider) as SignedIn).server,
      ServerSession.ended,
    );
    expect(server.requests, lessThanOrEqualTo(1));
  });
}
