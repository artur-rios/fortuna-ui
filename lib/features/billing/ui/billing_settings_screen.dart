/// Settings → Billing (UC-51, FR-BL-08…10).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/navigation/external_page_opener.dart';
import '../../../core/result/result.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/billing_repository.dart';
import '../domain/plans.dart';
import '../domain/subscription.dart';
import '../state/billing_controller.dart';
import '../state/data_move_controller.dart';
import 'data_move_screens.dart';
import 'plans_screen.dart';

const _gib = 1024 * 1024 * 1024;

class BillingSettingsScreen extends ConsumerWidget {
  const BillingSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subscription = ref.watch(billingSubscriptionProvider);
    final locale = ref.watch(preferencesProvider).locale;

    return Scaffold(
      appBar: AppBar(title: const Text('Billing')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: subscription.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => _Unreadable(
              message: 'The subscription could not be read.',
              onRetry: () => ref.invalidate(billingSubscriptionProvider),
            ),
            data: (result) => switch (result) {
              Success(:final value) => _Subscription(
                status: value,
                locale: locale,
              ),
              // No subscription: the API answers "not found" (AF-04).
              Failure(kind: FailureKind.notFound) => _Subscription(
                status: null,
                locale: locale,
              ),
              Failure(:final message) => _Unreadable(
                message: message,
                onRetry: () => ref.invalidate(billingSubscriptionProvider),
              ),
            },
          ),
        ),
      ),
    );
  }
}

class _Unreadable extends StatelessWidget {
  const _Unreadable({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          key: const Key('billing.settings.error'),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('billing.settings.retry'),
          onPressed: onRetry,
          child: const Text('Try again'),
        ),
      ],
    ),
  );
}

class _Subscription extends ConsumerWidget {
  const _Subscription({required this.status, required this.locale});

  final SubscriptionStatus? status;
  final Locale locale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tag = SupportedLocales.tagOf(locale);
    final theme = Theme.of(context);
    final action = ref.watch(billingControllerProvider);
    final status = this.status;
    String date(DateTime at) => DateFormat.yMMMd(tag).format(at.toLocal());

    final ended = status?.state == SubscriptionStateKind.ended;
    final granted = status?.source == SubscriptionSource.grant;
    final canManage =
        status != null && !ended && !granted && status.admitsServer;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ..._banner(action, theme, date),
        if (status == null)
          const Text(
            'You have no subscription.',
            key: Key('billing.settings.none'),
          )
        else ...[
          _fact(
            'billing.settings.source',
            'Source',
            granted ? 'Granted' : 'Paid',
          ),
          if (status.plan != null)
            _fact('billing.settings.plan', 'Plan', _planName(status.plan!)),
          if (status.period != null)
            _fact(
              'billing.settings.period',
              'Period',
              status.period == BillingPeriod.yearly ? 'Yearly' : 'Monthly',
            ),
          _fact('billing.settings.state', 'State', _stateText(status)),
          if (ended)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _endedText(status, date),
                key: const Key('billing.settings.ended'),
              ),
            )
          else
            _fact(
              'billing.settings.renewal',
              _renewalLabel(status),
              _renewal(status, date),
            ),
          if (status.scheduledChange case final change?)
            _fact(
              'billing.settings.scheduled',
              'Scheduled change',
              _scheduledText(change, date),
            ),
          if (!ended) ..._usage(status, tag),
        ],
        const SizedBox(height: 16),
        if (action is BillingWorking) const LinearProgressIndicator(),
        ..._actions(
          context,
          ref,
          status: status,
          ended: ended,
          granted: granted,
          canManage: canManage,
        ),
      ],
    );
  }

  List<Widget> _banner(
    BillingActionState action,
    ThemeData theme,
    String Function(DateTime) date,
  ) => switch (action) {
    BillingChanged(:final plan, :final period, :final change) => [
      _Banner(
        keyName: 'billing.settings.result',
        text: _changedText(plan, period, change, date),
      ),
    ],
    BillingCancelled(:final endsAt) => [
      _Banner(
        keyName: 'billing.settings.result',
        text:
            'Your cancellation is with Moneta. Your plan ends on '
            '${date(endsAt)}.',
      ),
    ],
    BillingRefused(:final message) => [
      _Banner(
        keyName: 'billing.settings.error',
        text: message,
        color: theme.colorScheme.error,
      ),
    ],
    _ => const [],
  };

  List<Widget> _usage(SubscriptionStatus status, String tag) {
    final allowed = status.attachmentBytesAllowed;
    final unitGb = (allowed ?? status.attachmentBytes) >= _gib;
    String size(int bytes) {
      final number = NumberFormat('#,##0.#', tag);
      return unitGb
          ? '${number.format(bytes / _gib)} GB'
          : '${number.format(bytes / (1024 * 1024))} MB';
    }

    final connectionsAllowed = status.connectionsAllowed ?? 0;
    return [
      _fact(
        'billing.settings.attachments',
        'Attachments',
        allowed == null
            ? size(status.attachmentBytes)
            : '${size(status.attachmentBytes)} of ${size(allowed)}',
      ),
      // The Sync plan has no bank connections: "0 of 0" is not shown.
      if (status.plan != PlanId.sync && connectionsAllowed > 0)
        _fact(
          'billing.settings.connections',
          'Bank connections',
          '${status.connections} of $connectionsAllowed',
        ),
    ];
  }

  List<Widget> _actions(
    BuildContext context,
    WidgetRef ref, {
    required SubscriptionStatus? status,
    required bool ended,
    required bool granted,
    required bool canManage,
  }) {
    final controller = ref.read(billingControllerProvider.notifier);
    final working = ref.watch(billingControllerProvider) is BillingWorking;
    final cancelling = status?.cancelsAtPeriodEnd ?? false;

    return [
      if (status == null || ended || granted)
        FilledButton(
          key: const Key('billing.settings.subscribe'),
          onPressed: () => context.push<void>(Routes.plans),
          child: const Text('Subscribe'),
        ),
      if (ended && status != null && status.holdsData) ...[
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('billing.settings.takeData'),
          onPressed: () => _takeData(context, ref),
          child: const Text('Take my data'),
        ),
      ],
      if (canManage) ...[
        FilledButton(
          key: const Key('billing.settings.changePlan'),
          onPressed: working ? null : () => _changePlan(context, ref, status!),
          child: const Text('Change plan'),
        ),
        if (!cancelling) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('billing.settings.cancel'),
            onPressed: working ? null : () => _cancel(context, ref, status!),
            child: const Text('Cancel subscription'),
          ),
        ],
        const SizedBox(height: 8),
        TextButton(
          key: const Key('billing.settings.receipts'),
          onPressed: working ? null : () => _customerArea(ref, controller),
          child: const Text('Payments and receipts'),
        ),
      ],
    ];
  }

  void _customerArea(WidgetRef ref, BillingController controller) {
    // Begun in the tap, before anything is awaited (a browser only lets a
    // click open a tab).
    final pending = ref.read(externalPageOpenerProvider).begin();
    unawaited(() async {
      final address = await controller.customerArea();
      if (address == null) {
        pending.abandon();
        return;
      }
      if (!await pending.open(address)) {
        pending.abandon();
        controller.refuse('The customer area could not be opened.');
      }
    }());
  }

  Future<void> _takeData(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => DataMoveScreen(
          kind: DataMoveKind.takeDown,
          onFinished: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  /// Plans in change mode: [PlansScreen.onChange] opens FR-BL-09's
  /// confirmation. It is pushed from here rather than through `/plans`
  /// (whose `SubscribeFlow` only subscribes), so the flow keeps what it
  /// needs without a second route or a route parameter.
  Future<void> _changePlan(
    BuildContext context,
    WidgetRef ref,
    SubscriptionStatus current,
  ) async {
    final controller = ref.read(billingControllerProvider.notifier)..dismiss();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (plansContext) => PlansScreen(
          onChange: (plan, period) async {
            final confirmed = await _confirmChange(
              plansContext,
              ref,
              current,
              plan,
              period,
            );
            if (confirmed != true) return;
            if (plansContext.mounted) Navigator.of(plansContext).pop();
            await controller.changePlan(plan, period);
          },
        ),
      ),
    );
  }

  Future<bool?> _confirmChange(
    BuildContext context,
    WidgetRef ref,
    SubscriptionStatus current,
    PlanId plan,
    BillingPeriod period,
  ) async {
    final offer = await ref.read(billingRepositoryProvider).offer();
    if (!context.mounted) return null;
    final tag = SupportedLocales.tagOf(locale);
    String date(DateTime at) => DateFormat.yMMMd(tag).format(at.toLocal());
    final prices = offer.valueOrNull?.plans
        .where((offer) => offer.plan == plan)
        .firstOrNull
        ?.prices[period];
    final price = formatPlanPrice(prices, locale);
    final timing = _predictedTiming(current, plan, period);
    final end = current.currentPeriodEndsAt;

    final when = switch (timing) {
      true => 'The change applies now.',
      false =>
        end == null
            ? 'The change applies at the end of the period you have paid.'
            : 'The change applies at the end of the period you have paid, '
                  'on ${date(end)}.',
      null =>
        'Moneta decides whether the change applies now or at the end of the '
            'period you have paid. We tell you which as soon as it answers.',
    };

    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Change to ${_planName(plan)}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(when, key: const Key('billing.change.when')),
            const SizedBox(height: 8),
            Text(
              'New price: ${period == BillingPeriod.yearly ? 'Yearly' : 'Monthly'}, $price.',
              key: const Key('billing.change.price'),
            ),
            if (plan == PlanId.sync && current.plan != PlanId.sync) ...[
              const SizedBox(height: 8),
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

  Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    SubscriptionStatus current,
  ) async {
    final tag = SupportedLocales.tagOf(locale);
    final end = current.currentPeriodEndsAt;
    final endText = end == null
        ? 'the end of the period you have paid'
        : DateFormat.yMMMd(tag).format(end.toLocal());
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel your subscription?'),
        content: Text(
          'Your plan holds until $endText, the end of the period you have '
          'paid. The server then stops serving your data and deletes it 30 '
          'days later unless you subscribe again. Your bank connections are '
          'removed.',
          key: const Key('billing.cancel.text'),
        ),
        actions: [
          TextButton(
            key: const Key('billing.cancel.decline'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep my plan'),
          ),
          FilledButton(
            key: const Key('billing.cancel.confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Cancel subscription'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(billingControllerProvider.notifier).cancel();
    }
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.keyName, required this.text, this.color});

  final String keyName;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Text(
      text,
      key: Key(keyName),
      style: TextStyle(color: color),
    ),
  );
}

Widget _fact(String keyName, String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 160, child: Text(label)),
      Expanded(child: Text(value, key: Key(keyName))),
    ],
  ),
);

String _planName(PlanId plan) => switch (plan) {
  PlanId.sync => 'Sync',
  PlanId.syncOpenFinance => 'Sync + Open Finance',
};

String _stateText(SubscriptionStatus status) => switch (status.state) {
  SubscriptionStateKind.pastDue =>
    'Payment late. Your payment is late. Moneta is retrying it.',
  SubscriptionStateKind.suspended =>
    'Suspended. Your payment is overdue, so bank synchronizations are paused.',
  SubscriptionStateKind.ended => 'Ended',
  _ => status.cancelsAtPeriodEnd ? 'Active, cancelled' : 'Active',
};

String _renewalLabel(SubscriptionStatus status) =>
    status.cancelsAtPeriodEnd ? 'Ends on' : 'Renews on';

String _renewal(SubscriptionStatus status, String Function(DateTime) date) {
  final end = status.currentPeriodEndsAt;
  if (status.source == SubscriptionSource.grant) {
    return end == null ? 'Granted, with no end' : 'Granted until ${date(end)}';
  }
  return end == null ? 'Not stated' : date(end);
}

String _endedText(SubscriptionStatus status, String Function(DateTime) date) {
  final end = status.currentPeriodEndsAt;
  final deletes = status.dataDeletesAt;
  if (end != null && deletes != null) {
    return 'Your subscription ended on ${date(end)}. The server deletes your '
        'data on ${date(deletes)}.';
  }
  if (deletes != null) {
    return 'Your subscription ended. The server deletes your data on '
        '${date(deletes)}.';
  }
  return end == null
      ? 'Your subscription ended.'
      : 'Your subscription ended on ${date(end)}.';
}

String _scheduledText(ScheduledChange change, String Function(DateTime) date) {
  final what = [
    if (change.plan != null) _planName(change.plan!),
    if (change.period != null)
      change.period == BillingPeriod.yearly ? 'yearly' : 'monthly',
  ].join(', ');
  final at = change.at;
  return at == null ? what : '$what, on ${date(at)}';
}

/// FR-BL-09: a bigger plan or a longer period applies now, a smaller plan or
/// a shorter one at the end of the period paid. `null` when the two pull
/// apart (a bigger plan for a shorter period): only Moneta knows.
bool? _predictedTiming(
  SubscriptionStatus current,
  PlanId plan,
  BillingPeriod period,
) {
  final currentPlan = current.plan;
  final currentPeriod = current.period;
  if (currentPlan == null || currentPeriod == null) return null;
  final planUp = plan.index > currentPlan.index;
  final planDown = plan.index < currentPlan.index;
  final periodUp = period.index > currentPeriod.index;
  final periodDown = period.index < currentPeriod.index;
  final up = planUp || periodUp;
  final down = planDown || periodDown;
  if (up && !down) return true;
  if (down && !up) return false;
  return null;
}

String _changedText(
  PlanId plan,
  BillingPeriod period,
  PlanChange change,
  String Function(DateTime) date,
) {
  final target =
      '${_planName(plan)}, ${period == BillingPeriod.yearly ? 'yearly' : 'monthly'}';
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
