/// The plans and their prices (UC-49, FR-BL-03).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/byte_size.dart';
import '../../../core/format/money.dart';
import '../../../core/format/money_formatter.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/navigation/external_page_opener.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../preferences/state/preferences_controller.dart';
import '../../session/ui/sign_out_action.dart';
import '../domain/plans.dart';
import '../domain/public_pages.dart';
import '../domain/subscription.dart';
import '../state/plans_controller.dart';

/// What a plan's button does for a plan and a period.
typedef PlanChoice = void Function(PlanId plan, BillingPeriod period);

const _priceAtCheckout = 'Price at checkout';

class PlansScreen extends ConsumerWidget {
  /// [onSubscribe] subscribes (UC-50) and [onChange] changes the plan
  /// (UC-51): a subscriber is offered *Change*, anyone else *Subscribe* but
  /// an administrator, who holds no subscription.
  const PlansScreen({this.onSubscribe, this.onChange, this.notice, super.key});

  /// What the flow around the screen has to say, shown above the plans.
  final Widget? notice;

  final PlanChoice? onSubscribe;
  final PlanChoice? onChange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(plansProvider);
    // Plans is read signed in or not (FR-BL-03), so the session's actions
    // are offered only where there is a session.
    final signedIn = ref.watch(sessionProvider) is SignedIn;

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(
          title: const Text('Plans'),
          actions: signedIn ? const [SignOutAction()] : null,
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          // The page's keyline, and at most a form's width: the notice and
          // the plans start under the title.
          final end = math.max(
            context.bifrostPageInset,
            constraints.maxWidth -
                context.bifrostPageInset -
                BifrostSizes.formMax,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Kept while the plans reload or cannot be read.
              if (notice != null)
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    context.bifrostPageInset,
                    BifrostSpace.s16,
                    end,
                    BifrostSpace.s16,
                  ),
                  child: notice,
                ),
              Expanded(child: _body(state, ref, end)),
            ],
          );
        },
      ),
    );
  }

  Widget _body(AsyncValue<PlansState> state, WidgetRef ref, double end) {
    return state.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      // The provider folds every failure into a state; this is a bug
      // guard, not a path.
      error: (error, _) => _Unreachable(
        message: 'The plans could not be loaded.',
        onRetry: () => ref.invalidate(plansProvider),
      ),
      data: (state) => switch (state) {
        PlansNone() => const _NoPlans(),
        PlansUnreachable(:final message) => _Unreachable(
          message: message,
          onRetry: () => ref.invalidate(plansProvider),
        ),
        PlansShown(:final offer, :final subscription) => _Plans(
          offer: offer,
          subscription: subscription,
          // Subscribing is an account owner's, or leads a signed-out user
          // to become one: an administrator holds no subscription.
          canSubscribe: switch (ref.watch(sessionProvider)) {
            SignedIn(:final role) => role == Role.accountOwner,
            _ => true,
          },
          onSubscribe: onSubscribe,
          onChange: onChange,
          end: end,
        ),
      },
    );
  }
}

class _NoPlans extends StatelessWidget {
  const _NoPlans();

  @override
  Widget build(BuildContext context) => const BifrostEmptyState(
    key: Key('billing.plans.none'),
    icon: Icons.workspace_premium_outlined,
    title: 'This instance has no plans. Every feature is free.',
  );
}

class _Unreachable extends StatelessWidget {
  const _Unreachable({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => BifrostErrorState(
    key: const Key('billing.plans.unreachable'),
    title: message,
    action: FilledButton(
      key: const Key('billing.plans.retry'),
      onPressed: onRetry,
      child: const Text('Try again'),
    ),
  );
}

class _Plans extends ConsumerWidget {
  const _Plans({
    required this.offer,
    required this.subscription,
    required this.canSubscribe,
    required this.onSubscribe,
    required this.onChange,
    required this.end,
  });

  final ServerOffer offer;
  final SubscriptionStatus? subscription;
  final bool canSubscribe;
  final PlanChoice? onSubscribe;
  final PlanChoice? onChange;

  /// The list's end padding: what keeps it at most a form's width.
  final double end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(preferencesProvider).locale;
    final theme = Theme.of(context);

    return ListView(
      padding: EdgeInsetsDirectional.fromSTEB(
        context.bifrostPageInset,
        BifrostSpace.s16,
        end,
        BifrostSpace.s16,
      ),
      children: [
        Text(
          'Everything else in Fortuna is free on this device.',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: BifrostSpace.s4),
        const Text('There is no free trial.'),
        const Text("An account on Fortuna's server needs an invitation."),
        const SizedBox(height: BifrostSpace.s16),
        for (final plan in offer.plans)
          _PlanCard(
            plan: plan,
            locale: locale,
            current: subscription?.plan == plan.plan,
            currentPeriod: subscription?.period,
            subscribed: subscription != null,
            canSubscribe: canSubscribe,
            onSubscribe: onSubscribe,
            onChange: onChange,
          ),
        const SizedBox(height: BifrostSpace.s8),
        const _Links(),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.locale,
    required this.current,
    required this.currentPeriod,
    required this.subscribed,
    required this.canSubscribe,
    required this.onSubscribe,
    required this.onChange,
  });

  final PlanOffer plan;
  final Locale locale;
  final bool current;
  final BillingPeriod? currentPeriod;
  final bool subscribed;
  final bool canSubscribe;
  final PlanChoice? onSubscribe;
  final PlanChoice? onChange;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final id = plan.plan.name;

    return Card(
      margin: const EdgeInsets.only(bottom: BifrostSpace.s12),
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    plan.plan.label,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (current)
                  BifrostStatusPill(
                    key: Key('billing.plans.current.$id'),
                    label: 'Your plan',
                    // The neutral circle would read as "not chosen" on the
                    // plan that is.
                    icon: Icons.check_circle_outline,
                  ),
              ],
            ),
            const SizedBox(height: BifrostSpace.s8),
            Text(_allowance(plan, locale)),
            const SizedBox(height: BifrostSpace.s12),
            for (final period in BillingPeriod.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: BifrostSpace.s4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_periodName(period)}: '
                        '${_price(plan.prices[period], locale)}',
                        key: Key('billing.plans.price.$id.${period.name}'),
                      ),
                    ),
                    if (subscribed)
                      OutlinedButton(
                        key: Key('billing.plans.change.$id.${period.name}'),
                        // The plan and period already held change nothing.
                        onPressed: current && currentPeriod == period
                            ? null
                            : () => onChange?.call(plan.plan, period),
                        child: const Text('Change'),
                      )
                    else if (canSubscribe)
                      FilledButton(
                        key: Key('billing.plans.subscribe.$id.${period.name}'),
                        onPressed: () => onSubscribe?.call(plan.plan, period),
                        child: const Text('Subscribe'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Links extends ConsumerWidget {
  const _Links();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open(String page) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      // Begun in the click handler, as a browser requires.
      final pending = ref.read(externalPageOpenerProvider).begin();
      unawaited(
        pending.open(Uri.parse(page)).then((opened) {
          if (opened) return;
          pending.abandon();
          // A popup blocker, most often: said, as Pay now says it.
          messenger?.showSnackBar(
            const SnackBar(content: Text('The page could not be opened.')),
          );
        }),
      );
    }

    Widget link(String name, String label, String page) => BifrostLinkButton(
      key: Key('billing.plans.link.$name'),
      onPressed: () => open(page),
      label: Text(label),
    );

    // On the keyline, under the plans: links whose text starts on it.
    return Wrap(
      spacing: BifrostSpace.s16,
      runSpacing: BifrostSpace.s8,
      children: [
        link('features', 'Features', PublicPages.features),
        link('plans', 'Prices', PublicPages.plans),
        link('terms', 'Terms', PublicPages.terms),
        link('refund', 'Refund policy', PublicPages.refundPolicy),
        link('privacy', 'Privacy', PublicPages.privacy),
      ],
    );
  }
}

String _periodName(BillingPeriod period) => switch (period) {
  BillingPeriod.monthly => 'Monthly',
  BillingPeriod.yearly => 'Yearly',
};

String _allowance(PlanOffer plan, Locale locale) {
  final base =
      'Your data on the server, synced between your devices, with '
      '${formatStorageSize(plan.attachmentBytes, SupportedLocales.tagOf(locale))} of attachments.';
  return plan.plan == PlanId.syncOpenFinance
      ? '$base Open Finance, with up to ${plan.connections} bank '
            'connections.'
      : base;
}

/// The price in the locale's currency (BRL for Portuguese, otherwise USD),
/// the other currency when it is the only one listed, or "Price at
/// checkout". Amounts are minor units, shown through the money formatter.
String formatPlanPrice(List<PlanPrice>? prices, Locale locale) =>
    _price(prices, locale);

String _price(List<PlanPrice>? prices, Locale locale) {
  if (prices == null || prices.isEmpty) return _priceAtCheckout;
  final wanted = locale.languageCode == 'pt' ? 'BRL' : 'USD';
  final price = prices.firstWhere(
    (price) => price.currencyCode == wanted,
    orElse: () => prices.first,
  );
  final digits =
      NumberFormat.simpleCurrency(
        locale: SupportedLocales.tagOf(locale),
        name: price.currencyCode,
      ).decimalDigits ??
      2;
  final money = Money(
    amount: Decimal.fromBigInt(BigInt.from(price.minorUnits)).shift(-digits),
    currencyCode: price.currencyCode,
  );
  return MoneyFormatter(SupportedLocales.tagOf(locale)).format(money);
}
