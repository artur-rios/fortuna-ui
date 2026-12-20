/// The API's billing refusals, told apart by the code they carry and never
/// by their message (FR-BL-12, UC-52).
library;

import 'package:meta/meta.dart';

import '../../../core/result/result.dart';

/// What a refusal offers to do about itself.
enum BillingRefusalAction {
  /// *See plans*: the plans, where a plan with what was refused is chosen.
  seePlans,

  /// *Pay now*: Moneta's customer area, where the overdue payment is made.
  payNow,
}

/// The text this app fixes for a billing refusal, and what it offers.
@immutable
class BillingRefusal {
  const BillingRefusal(this.text, {this.action});

  final String text;
  final BillingRefusalAction? action;
}

/// The fixed copy of the refusal [failure] carries, or `null` when its code
/// is not one this app words itself: the API's own message is shown then
/// (FR-DA-14).
///
/// [formatBytes] writes a size for the locale, for the `attachment-quota`
/// refusal's bytes.
BillingRefusal? billingRefusalOf(
  Failure<Object?> failure, {
  required String Function(int bytes) formatBytes,
}) => switch (failure.code) {
  'open-finance-required' => const BillingRefusal(
    'Bank connections come with Sync + Open Finance.',
    action: BillingRefusalAction.seePlans,
  ),
  'connection-limit' => const BillingRefusal(
    'You have 5 of 5 bank connections. Remove one to add another.',
  ),
  'payment-overdue' => const BillingRefusal(
    'Your payment is overdue, so bank synchronizations are paused.',
    action: BillingRefusalAction.payNow,
  ),
  'attachment-quota' => _quota(failure.details, formatBytes),
  _ => null,
};

BillingRefusal? _quota(
  Map<String, Object?> details,
  String Function(int bytes) formatBytes,
) {
  final stored = details['storedBytes'];
  final allowed = details['allowedBytes'];
  if (stored is! num || allowed is! num) return null;
  return BillingRefusal(
    attachmentQuotaText(
      stored: stored.toInt(),
      allowed: allowed.toInt(),
      formatBytes: formatBytes,
    ),
  );
}

/// The one wording of full attachment storage (UC-52 AF-05), wherever it is
/// refused: an attachment, an import, or this device's data moved up.
String attachmentQuotaText({
  required int stored,
  required int allowed,
  required String Function(int bytes) formatBytes,
}) =>
    'Your attachments use ${formatBytes(stored)} of the '
    '${formatBytes(allowed)} your plan stores. '
    'Deleting attachments frees space.';
