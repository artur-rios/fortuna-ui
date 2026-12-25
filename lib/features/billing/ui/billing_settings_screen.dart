/// Settings → Billing (UC-51, FR-BL-08…10).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/format/byte_size.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/billing_repository.dart';
import '../domain/plans.dart';
import '../domain/subscription.dart';
import '../state/billing_controller.dart';
import '../state/data_move_controller.dart';
import 'data_move_screens.dart';
import 'pay_now.dart';
import 'plan_change.dart';
import 'plans_screen.dart';
import 'subscription_texts.dart';

class BillingSettingsScreen extends ConsumerWidget {
  const BillingSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(preferencesProvider).locale;

    // A link here in local mode, or where payments are off, shows nothing of
    // billing and asks the API for nothing (FR-BL-02, BR-43).
    final offer = ref.watch(offerProvider);
    final session = ref.watch(sessionProvider);
    final allowed =
        (offer.value?.paymentsEnabled ?? false) &&
        session is SignedIn &&
        session.mode != AppMode.local;
    // Only the first read waits: the offer is read again on every resume and
    // every hour, and a screen already shown (with what an action did) is
    // kept while it is.
    if (offer.isLoading && !offer.hasValue) {
      return Scaffold(
        appBar: bifrostPageBar(context, AppBar(title: const Text('Billing'))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!allowed) return const _NothingHere();
    final subscription = ref.watch(billingSubscriptionProvider);

    return Scaffold(
      appBar: bifrostPageBar(context, AppBar(title: const Text('Billing'))),
      body: subscription.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _Unreadable(
          message: 'The subscription could not be read.',
          onRetry: () => ref.invalidate(billingSubscriptionProvider),
        ),
        data: (result) => switch (result) {
          // An account that never subscribed is answered with its usage
          // and no source, plan or state (AF-04).
          Success(:final value) => _Subscription(
            status: value.hasSubscription ? value : null,
            locale: locale,
          ),
          // A 404 means the instance takes no payments (FR-BL-02).
          Failure(kind: FailureKind.notFound) => const BifrostEmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'Nothing to show here.',
          ),
          Failure(:final message) => _Unreadable(
            message: message,
            onRetry: () => ref.invalidate(billingSubscriptionProvider),
          ),
        },
      ),
    );
  }
}

class _NothingHere extends StatelessWidget {
  const _NothingHere();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: bifrostPageBar(context, AppBar(title: const Text('Settings'))),
    body: const BifrostEmptyState(
      icon: Icons.receipt_long_outlined,
      title: 'Nothing to show here.',
    ),
  );
}

class _Unreadable extends StatelessWidget {
  const _Unreadable({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => BifrostErrorState(
    key: const Key('billing.settings.error'),
    title: message,
    action: FilledButton(
      key: const Key('billing.settings.retry'),
      onPressed: onRetry,
      child: const Text('Try again'),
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

    // On the page's keyline, at most a form's width, as the forms are.
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        padding: EdgeInsetsDirectional.fromSTEB(
          context.bifrostPageInset,
          BifrostSpace.s16,
          math.max(
            context.bifrostPageInset,
            constraints.maxWidth -
                context.bifrostPageInset -
                BifrostSizes.formMax,
          ),
          BifrostSpace.s16,
        ),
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
              _fact('billing.settings.plan', 'Plan', status.plan!.label),
            if (status.period != null)
              _fact(
                'billing.settings.period',
                'Period',
                status.period == BillingPeriod.yearly ? 'Yearly' : 'Monthly',
              ),
            _fact('billing.settings.state', 'State', _stateText(status)),
            if (ended)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: BifrostSpace.s8),
                child: Text(
                  subscriptionEndedText(status, date),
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
          const SizedBox(height: BifrostSpace.s16),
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
      ),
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
        text: planChangedText(plan, period, change, date),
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
    String size(int bytes) => formatStorageSize(bytes, tag);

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
    final working =
        ref.watch(billingControllerProvider) is BillingWorking ||
        ref.watch(customerAreaOpeningProvider);
    final cancelling = status?.cancelsAtPeriodEnd ?? false;

    return [
      if (status == null || ended || granted)
        FilledButton(
          key: const Key('billing.settings.subscribe'),
          onPressed: () => context.push<void>(Routes.plans),
          child: const Text('Subscribe'),
        ),
      if (ended && status != null && status.holdsData) ...[
        const SizedBox(height: BifrostSpace.s8),
        OutlinedButton(
          key: const Key('billing.settings.takeData'),
          onPressed: () => _takeData(context, ref),
          child: const Text('Take my data'),
        ),
      ],
      if (canManage) ...[
        // The API refuses a change while the payment is overdue
        // (`payment-overdue`): paying is the way out.
        if (status!.state != SubscriptionStateKind.suspended)
          FilledButton(
            key: const Key('billing.settings.changePlan'),
            onPressed: working ? null : () => _changePlan(context, ref, status),
            child: const Text('Change plan'),
          ),
        // Cancelling is refused for an overdue payment too (UC-87).
        if (!cancelling && status.state != SubscriptionStateKind.suspended) ...[
          const SizedBox(height: BifrostSpace.s8),
          OutlinedButton(
            key: const Key('billing.settings.cancel'),
            onPressed: working ? null : () => _cancel(context, ref, status),
            child: const Text('Cancel subscription'),
          ),
        ],
        const SizedBox(height: BifrostSpace.s8),
        TextButton(
          key: const Key('billing.settings.receipts'),
          onPressed: working
              ? null
              : () => openCustomerArea(ref, onRefused: controller.refuse),
          child: const Text('Payments and receipts'),
        ),
      ],
    ];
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
  /// confirmation ([changePlanConfirmed], as `/plans` does), and the plans
  /// close once it is confirmed, back to this screen and its result.
  Future<void> _changePlan(
    BuildContext context,
    WidgetRef ref,
    SubscriptionStatus current,
  ) async {
    ref.read(billingControllerProvider.notifier).dismiss();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (plansContext) => PlansScreen(
          onChange: (plan, period) => unawaited(
            changePlanConfirmed(
              plansContext,
              ref,
              opened: current,
              plan: plan,
              period: period,
              onConfirmed: () {
                if (plansContext.mounted) Navigator.of(plansContext).pop();
              },
            ),
          ),
        ),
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
    final confirmed = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => BifrostDialogLayout(
        title: 'Cancel your subscription?',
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
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);
    // Given a colour, it is the refusal: the error's icon in its colour on
    // its tint; without one, a result on the container tone. The words are
    // in the text colour, and the icon says which as well.
    final error = color != null;
    final colour = color ?? colors.text;

    return Padding(
      padding: const EdgeInsets.only(bottom: BifrostSpace.s16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: error ? colors.tint(colour) : colors.container,
          borderRadius: BorderRadius.circular(BifrostRadius.card),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: BifrostSpace.s16,
            vertical: BifrostSpace.s12,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                error ? Icons.error_outline : Icons.info_outline,
                size: BifrostSpace.s20,
                color: colour,
              ),
              const SizedBox(width: BifrostSpace.s12),
              Expanded(
                child: Text(
                  text,
                  key: Key(keyName),
                  style: TextStyle(color: colors.text),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _fact(String keyName, String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: BifrostSpace.s4),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 160, child: Text(label)),
      Expanded(child: Text(value, key: Key(keyName))),
    ],
  ),
);

String _stateText(SubscriptionStatus status) => switch (status.state) {
  SubscriptionStateKind.pastDue =>
    'Your payment is late. Moneta is retrying it.',
  SubscriptionStateKind.suspended =>
    'Your payment is overdue, so bank synchronizations are paused.',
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

String _scheduledText(ScheduledChange change, String Function(DateTime) date) {
  final what = [
    if (change.plan != null) change.plan!.label,
    if (change.period != null)
      change.period == BillingPeriod.yearly ? 'yearly' : 'monthly',
  ].join(', ');
  final at = change.at;
  return at == null ? what : '$what, on ${date(at)}';
}
