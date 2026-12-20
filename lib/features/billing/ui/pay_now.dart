/// *Pay now*: Moneta's customer area, where an overdue payment is made
/// (UC-51 AF-02).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/navigation/external_page_opener.dart';
import '../../../core/result/result.dart';
import '../data/billing_repository.dart';

/// Opens the customer area. Call it from the tap itself: the page is begun
/// before anything is awaited (a browser only lets a click open a tab), and
/// closed again when the API refuses; [onRefused] is told why.
void payNow(WidgetRef ref, {required void Function(String message) onRefused}) {
  final repository = ref.read(billingRepositoryProvider);
  final pending = ref.read(externalPageOpenerProvider).begin();
  unawaited(() async {
    var opened = false;
    try {
      switch (await repository.customerArea()) {
        case Success(:final value):
          opened = await pending.open(value);
          if (!opened) onRefused('The customer area could not be opened.');
        case Failure(:final message):
          onRefused(message);
      }
    } on Object {
      onRefused('The customer area could not be opened.');
    } finally {
      if (!opened) pending.abandon();
    }
  }());
}
