import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/state/billing_refusals.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:material_ui/material_ui.dart';

const _refusal = Failure<Object?>(
  message: 'The API said no.',
  kind: FailureKind.paymentRequired,
  code: 'open-finance-required',
);

void main() {
  test('GivenOfferCachedAsEnabled_WhenPaymentsSwitchedOffThenRefused_'
      'ThenNoBillingText (BR-43)', () async {
    var paymentsOn = true;
    final container = ProviderContainer(
      overrides: [
        offerProvider.overrideWith(
          (ref) => ServerOffer(paymentsEnabled: paymentsOn, plans: const []),
        ),
        platformLocalesProvider.overrideWithValue([const Locale('en', 'US')]),
      ],
    );
    addTearDown(container.dispose);
    final reader = container.read(billingRefusalProvider);

    // Cached as enabled.
    expect((await container.read(offerProvider.future))?.paymentsEnabled, true);
    expect(await reader(_refusal), isNotNull);

    // The instance switches payments off; a stale 402 then arrives.
    paymentsOn = false;
    expect(await reader(_refusal), isNull);
  });
}
