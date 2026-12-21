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
import '../../../core/network/copy_transport.dart';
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

  /// The subscription as read; `null` when nothing was read. An account that
  /// never subscribed has one without a subscription
  /// ([SubscriptionStatus.hasSubscription]).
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
  // The server is asked only of a session it has verified: in a copy an ended
  // one would be refused again, and the refusal would wake this read again.
  if (!ref.watch(serverSessionVerifiedProvider) ||
      session is! SignedIn ||
      session.mode == AppMode.local) {
    return SubscriptionWatch.none;
  }
  final subject = session.subjectReference;

  // The instance may have switched payments off since the last read, and
  // the offer is not read again by anything else: read it now, for any role
  // (an administrator's Users goes with it), and say nothing unless it takes
  // payments (FR-BL-02, BR-43).
  ref.invalidate(offerProvider);
  final offer = await ref.read(offerProvider.future);
  if (offer == null || !offer.paymentsEnabled) return SubscriptionWatch.none;
  if (session.role != Role.accountOwner) return SubscriptionWatch.none;

  final result = await ref.read(billingRepositoryProvider).subscription();
  return switch (result) {
    // An account that never subscribed is answered too, without a
    // subscription, and is not admitted (AF-04).
    Success(:final value) => _watchOf(value, subject),
    // A 404 means the instance takes no payments (switched off since the
    // offer was read); anything else unknown. Neither says anything.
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
