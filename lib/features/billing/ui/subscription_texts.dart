/// What the app says about a subscription in more than one place.
library;

import '../domain/subscription.dart';

/// "Your subscription ended on {date}. The server deletes your data on
/// {date}." (FR-BL-13), the same in the notice across the app and in
/// Settings → Billing. A date the API does not state is left out; without a
/// deletion date, it says whether the server still keeps the data.
String subscriptionEndedText(
  SubscriptionStatus status,
  String Function(DateTime at) date,
) {
  final end = status.currentPeriodEndsAt;
  final deletes = status.dataDeletesAt;
  return [
    if (end == null)
      'Your subscription ended.'
    else
      'Your subscription ended on ${date(end)}.',
    if (deletes != null)
      'The server deletes your data on ${date(deletes)}.'
    else if (status.holdsData)
      'The server still keeps your data.',
  ].join(' ');
}
