/// Moneta's customer area (UC-51 AF-02): *Pay now* for an overdue payment,
/// and Settings → Billing's *Payments and receipts*.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/navigation/external_page_opener.dart';
import '../../../core/result/result.dart';
import '../data/billing_repository.dart';

const _notOpened = 'The customer area could not be opened.';

/// Whether the customer area is being opened: one tab at a time.
final customerAreaOpeningProvider = NotifierProvider<CustomerAreaOpening, bool>(
  CustomerAreaOpening.new,
);

class CustomerAreaOpening extends Notifier<bool> {
  @override
  bool build() => false;

  /// Answers whether this caller may open it: false while another does.
  bool start() {
    if (state) return false;
    state = true;
    return true;
  }

  void finish() => state = false;
}

/// Opens the customer area. Call it from the tap itself: the page is begun
/// before anything is awaited (a browser only lets a click open a tab), and
/// abandoned again when the API refuses or the page cannot be opened;
/// [onRefused] is told why. A tap while one is under way does nothing.
void openCustomerArea(
  WidgetRef ref, {
  required void Function(String message) onRefused,
}) {
  final opening = ref.read(customerAreaOpeningProvider.notifier);
  if (!opening.start()) return;
  final repository = ref.read(billingRepositoryProvider);
  final pending = ref.read(externalPageOpenerProvider).begin();
  unawaited(() async {
    var opened = false;
    try {
      switch (await repository.customerArea()) {
        case Success(:final value):
          opened = await pending.open(value);
          if (!opened) onRefused(_notOpened);
        case Failure(:final message):
          onRefused(message);
      }
    } on Object {
      onRefused(_notOpened);
    } finally {
      if (!opened) pending.abandon();
      opening.finish();
    }
  }());
}
