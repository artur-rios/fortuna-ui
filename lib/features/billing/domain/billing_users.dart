/// The users an administrator sees on the billing screens.
library;

import 'package:meta/meta.dart';

import 'plans.dart';
import 'subscription.dart';

/// One page of a list read page by page.
@immutable
class Page<T> {
  const Page({
    required this.items,
    required this.pageNumber,
    required this.hasNext,
    this.nextPageToken,
  });

  final List<T> items;
  final int pageNumber;
  final bool hasNext;

  /// The API's token for the next page, where it sent one.
  final String? nextPageToken;
}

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
