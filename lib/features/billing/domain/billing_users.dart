/// The users an administrator sees on the billing screens.
library;

import 'package:meta/meta.dart';

import 'plans.dart';
import 'subscription.dart';

/// A user's subscription as the user list shows it.
@immutable
class UserSubscription {
  const UserSubscription({
    this.plan,
    this.source,
    this.state,
    this.endsAt,
    this.dataDeletesAt,
  });

  final PlanId? plan;
  final SubscriptionSource? source;
  final SubscriptionStateKind? state;
  final DateTime? endsAt;
  final DateTime? dataDeletesAt;
}

@immutable
class UserSummary {
  const UserSummary({
    required this.id,
    required this.email,
    required this.displayName,
    this.createdAt,
    this.subscription,
  });

  final String id;
  final String email;
  final String displayName;
  final DateTime? createdAt;
  final UserSubscription? subscription;
}
