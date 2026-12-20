/// What the subscription allows, read for the whole application (UC-52).
///
/// Read when the session starts, when the application comes back to the
/// front and every hour (the notice widget invalidates it then, as the backup
/// reminder is), and whenever the API answers `402` to anything
/// ([paymentRequiredSignalProvider]).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../data/billing_repository.dart';
import '../domain/subscription.dart';

/// What the application says about the subscription.
enum SubscriptionNoticeKind {
  /// Nothing: payments are off or unknown, the user is not an account owner
  /// on a server, the subscription is in good standing, or it could not be
  /// read.
  none,

  /// The subscription does not admit the server: FR-BL-11's notice stands in
  /// place of the owner's screens.
  gate,

  /// A payment is late; Moneta is retrying it.
  pastDue,

  /// A payment is overdue; synchronizations are paused.
  suspended,
}

@immutable
class SubscriptionWatch {
  const SubscriptionWatch(this.kind, [this.status, this.subject]);

  static const none = SubscriptionWatch(SubscriptionNoticeKind.none);

  final SubscriptionNoticeKind kind;

  /// The subscription as read; `null` for an account that has none.
  final SubscriptionStatus? status;

  /// The session subject this was read for: it is shown to no other.
  final String? subject;

  /// An ended subscription whose data the server still keeps.
  bool get endedAndKept =>
      kind == SubscriptionNoticeKind.gate &&
      (status?.holdsData ?? false) &&
      status?.state == SubscriptionStateKind.ended;
}

final subscriptionWatchProvider = FutureProvider.autoDispose<SubscriptionWatch>(
  (ref) async {
    // One `402` anywhere reads it again, unless a read is already under way:
    // a burst of them is one read.
    // One that comes mid-read may be after what that read was answered
    // from, so it asks for one more read when this one is done.
    var reading = true;
    var dirty = false;
    ref.listen(paymentRequiredSignalProvider, (_, _) {
      if (reading) {
        dirty = true;
      } else {
        ref.invalidateSelf();
      }
    });
    try {
      return await _read(ref);
    } finally {
      reading = false;
      if (dirty && ref.mounted) ref.invalidateSelf();
    }
  },
);

Future<SubscriptionWatch> _read(Ref ref) async {
  final session = ref.watch(sessionProvider);
  if (session is! SignedIn ||
      session.mode == AppMode.local ||
      session.role != Role.accountOwner) {
    return SubscriptionWatch.none;
  }
  final subject = session.subjectReference;

  // The instance may have switched payments off since the last read, and
  // the offer is not read again by anything else: read it now, and say
  // nothing unless it takes payments (FR-BL-02, BR-43).
  ref.invalidate(offerProvider);
  final offer = await ref.read(offerProvider.future);
  if (offer == null || !offer.paymentsEnabled) return SubscriptionWatch.none;

  final result = await ref.read(billingRepositoryProvider).subscription();
  return switch (result) {
    Success(:final value) => _watchOf(value, subject),
    // An account with no subscription is not admitted (AF-04).
    Failure(kind: FailureKind.notFound) => SubscriptionWatch(
      SubscriptionNoticeKind.gate,
      null,
      subject,
    ),
    // Unknown says nothing.
    Failure() => SubscriptionWatch.none,
  };
}

SubscriptionWatch _watchOf(SubscriptionStatus status, String subject) {
  if (!status.admitsServer) {
    return SubscriptionWatch(SubscriptionNoticeKind.gate, status, subject);
  }
  return switch (status.state) {
    SubscriptionStateKind.pastDue => SubscriptionWatch(
      SubscriptionNoticeKind.pastDue,
      status,
      subject,
    ),
    SubscriptionStateKind.suspended => SubscriptionWatch(
      SubscriptionNoticeKind.suspended,
      status,
      subject,
    ),
    _ => SubscriptionWatch.none,
  };
}
