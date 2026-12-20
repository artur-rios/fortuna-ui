/// Putting a billing refusal into words where it happens (UC-52).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/byte_size.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/result/result.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/billing_repository.dart';
import '../domain/billing_refusal.dart';

/// Words the billing refusal [failure] carries, or answers `null` for any
/// other: the caller shows the API's message then.
///
/// A refusal is worded only while the instance takes payments, read now
/// (FR-BL-02, BR-43): where it is off or unknown there is no billing text
/// anywhere, and a `402` from before it was switched off is not shown.
typedef BillingRefusalReader = Future<BillingRefusal?> Function(
  Failure<Object?> failure,
);

final billingRefusalProvider = Provider<BillingRefusalReader>((ref) {
  return (failure) async {
    if (failure.code == null) return null;
    // Read again, not taken from the cache: the instance may have switched
    // payments off since, and a stale 402 must not be worded (BR-43).
    ref.invalidate(offerProvider);
    final offer = await ref.read(offerProvider.future);
    if (offer == null || !offer.paymentsEnabled) return null;
    final tag = SupportedLocales.tagOf(ref.read(preferencesProvider).locale);
    return billingRefusalOf(
      failure,
      formatBytes: (bytes) => formatStorageSize(bytes, tag),
    );
  };
});
