/// Who may keep a copy of their data on this device (FR-SY-01).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../billing/data/billing_repository.dart';

/// Whether *Keep a copy on this device* is offered (FR-SY-01, UC-55 AF-03):
///
/// - signed in to a server as an account owner, the session verified by it;
/// - not in local mode, on a platform whose core can run;
/// - on an instance whose `GET /api/server` offers local copies;
/// - admitted by the server: it takes no payments, or the subscription
///   admits the server.
///
/// Anything that cannot be read is not eligible.
final localCopyEligibilityProvider = FutureProvider<bool>((ref) async {
  final session = ref.watch(sessionProvider);
  if (session is! SignedIn ||
      session.role != Role.accountOwner ||
      session.server != ServerSession.verified ||
      session.mode == AppMode.local) {
    return false;
  }
  final instance = ref.watch(instanceConfigProvider);
  if (instance.mode == AppMode.local || !instance.offlineAvailable) {
    return false;
  }

  final offer = await ref.watch(offerProvider.future);
  if (offer == null || !offer.localCopies) return false;
  if (!offer.paymentsEnabled) return true;

  final subscription = await ref.read(billingRepositoryProvider).subscription();
  return switch (subscription) {
    Success(:final value) => value.admitsServer,
    Failure() => false,
  };
}, retry: (_, _) => null);
