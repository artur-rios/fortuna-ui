/// The caller's subscription (`GET /api/subscription`).
library;

import 'package:meta/meta.dart';

import 'plans.dart';

enum SubscriptionSource { paid, grant }

enum SubscriptionStateKind { active, pastDue, suspended, ended }

/// A plan change that waits for the end of the period.
@immutable
class ScheduledChange {
  const ScheduledChange({this.plan, this.period, this.at});

  final PlanId? plan;
  final BillingPeriod? period;
  final DateTime? at;
}

@immutable
class SubscriptionStatus {
  const SubscriptionStatus({
    required this.admitsServer,
    required this.holdsData,
    required this.cancelsAtPeriodEnd,
    required this.connections,
    required this.attachmentBytes,
    this.plan,
    this.period,
    this.source,
    this.state,
    this.connectionsAllowed,
    this.attachmentBytesAllowed,
    this.currentPeriodEndsAt,
    this.dataDeletesAt,
    this.scheduledChange,
  });

  /// Whether the server admits this account (an account on a paying or
  /// granted plan that is not ended).
  final bool admitsServer;

  /// Whether the server still holds the account's data.
  final bool holdsData;

  final bool cancelsAtPeriodEnd;

  /// Bank connections in use, and bytes of attachments stored.
  final int connections;
  final int attachmentBytes;

  /// What the plan allows; null when it states no limit.
  final int? connectionsAllowed;
  final int? attachmentBytesAllowed;

  final PlanId? plan;
  final BillingPeriod? period;
  final SubscriptionSource? source;
  final SubscriptionStateKind? state;
  final DateTime? currentPeriodEndsAt;
  final DateTime? dataDeletesAt;
  final ScheduledChange? scheduledChange;

  /// Whether the account holds a subscription at all, paid or granted, in
  /// any state. The API answers `200` for an account that never subscribed,
  /// with its usage and nothing else: no source, plan or state (UC-51
  /// AF-04). A `404` means the instance takes no payments, never "none".
  bool get hasSubscription => source != null || state != null;
}
