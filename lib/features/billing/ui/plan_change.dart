/// Changing plan or period (UC-51, FR-BL-09), from Settings → Billing and from
/// Plans alike: one confirmation, one call, one way of saying what it did.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/billing_repository.dart';
import '../domain/plans.dart';
import '../domain/subscription.dart';
import '../state/billing_controller.dart';
import 'plans_screen.dart' show formatPlanPrice;

/// Asks FR-BL-09's confirmation of a change to [plan] and [period] and, once
/// confirmed, sends it through [BillingController], whose state says what it
/// did. [opened] is the subscription as the screen had it; the confirmation
/// reads it again. [onConfirmed] runs between the two (Settings → Billing
/// closes the plans it pushed). Answers whether the change was sent.
Future<bool> changePlanConfirmed(
  BuildContext context,
  WidgetRef ref, {
  required SubscriptionStatus? opened,
  required PlanId plan,
  required BillingPeriod period,
  VoidCallback? onConfirmed,
}) async {
  // Read now: the screen may be gone by the time the dialog answers.
  final controller = ref.read(billingControllerProvider.notifier);
  final confirmed = await _confirm(context, ref, opened, plan, period);
  if (confirmed != true) return false;
  onConfirmed?.call();
  await controller.changePlan(plan, period);
  return true;
}

Future<bool?> _confirm(
  BuildContext context,
  WidgetRef ref,
  SubscriptionStatus? opened,
  PlanId plan,
  BillingPeriod period,
) async {
  final locale = ref.read(preferencesProvider).locale;
  // The subscription as it is now, not as it was when Plans opened.
  final fresh = await ref.read(billingRepositoryProvider).subscription();
  final current = fresh.valueOrNull ?? opened;
  final offer = await ref.read(offerProvider.future);
  if (current == null || !context.mounted) return null;
  final tag = SupportedLocales.tagOf(locale);
  String date(DateTime at) => DateFormat.yMMMd(tag).format(at.toLocal());
  final prices = offer?.plans
      .where((offer) => offer.plan == plan)
      .firstOrNull
      ?.prices[period];
  final price = formatPlanPrice(prices, locale);
  final timing = _appliesNow(current, plan, period);
  final end = current.currentPeriodEndsAt;

  final when = timing
      ? 'The change applies now.'
      : end == null
      ? 'The change applies at the end of the period you have paid.'
      : 'The change applies at the end of the period you have paid, on '
            '${date(end)}.';

  return showAppDialogRoute<bool>(
    context: context,
    size: BifrostDialogSize.confirmation,
    builder: (context) => BifrostDialogLayout(
      title: 'Change to ${plan.label}?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(when, key: const Key('billing.change.when')),
          const SizedBox(height: BifrostSpace.s8),
          Text(
            'New price: ${period == BillingPeriod.yearly ? 'Yearly' : 'Monthly'}, $price.',
            key: const Key('billing.change.price'),
          ),
          if (plan == PlanId.sync && current.plan != PlanId.sync) ...[
            const SizedBox(height: BifrostSpace.s8),
            const Text(
              'Your bank connections are removed when the change applies. '
              'What they imported stays.',
              key: Key('billing.change.connections'),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const Key('billing.change.decline'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep my plan'),
        ),
        FilledButton(
          key: const Key('billing.change.confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Change plan'),
        ),
      ],
    ),
  );
}

/// FR-BL-09, as the API decides it (period first): now when the period is
/// longer, or the same and the plan bigger; otherwise at the end of the
/// period paid. No period counts as monthly.
bool _appliesNow(
  SubscriptionStatus current,
  PlanId plan,
  BillingPeriod period,
) {
  final currentPeriod = current.period ?? BillingPeriod.monthly;
  if (period.index != currentPeriod.index) {
    return period.index > currentPeriod.index;
  }
  return plan.index > (current.plan ?? PlanId.sync).index;
}

/// What a change the API took did: now, or on a date.
String planChangedText(
  PlanId plan,
  BillingPeriod period,
  PlanChange change,
  String Function(DateTime) date,
) {
  final target =
      '${plan.label}, ${period == BillingPeriod.yearly ? 'yearly' : 'monthly'}';
  final at = change.at;
  final removes = plan == PlanId.sync
      ? ' Any bank connections are removed when it applies; what they '
            'imported stays.'
      : '';
  if (change.appliesNow) {
    return 'Your plan is now $target.$removes';
  }
  return at == null
      ? 'Your plan changes to $target at the end of the period you have '
            'paid.$removes'
      : 'Your plan changes to $target on ${date(at)}.$removes';
}
