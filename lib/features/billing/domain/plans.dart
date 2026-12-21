/// The plans an instance offers (FR-BL-01): what they hold and what they cost.
///
/// Amounts are integers in the currency's minor unit and are never turned
/// into a `double`; the existing money formatter shows them.
library;

import 'package:meta/meta.dart';

/// The paid plans, as the API names them (`Sync`, `SyncOpenFinance`).
enum PlanId {
  sync('Sync'),
  syncOpenFinance('Sync + Open Finance');

  const PlanId(this.label);

  /// The plan's name, as every screen shows it.
  final String label;
}

enum BillingPeriod { monthly, yearly }

/// One price of a plan for a period, in one currency.
@immutable
class PlanPrice {
  const PlanPrice({required this.minorUnits, required this.currencyCode});

  /// The amount in the currency's minor unit (cents, centavos).
  final int minorUnits;
  final String currencyCode;

  @override
  bool operator ==(Object other) =>
      other is PlanPrice &&
      other.minorUnits == minorUnits &&
      other.currencyCode == currencyCode;

  @override
  int get hashCode => Object.hash(minorUnits, currencyCode);
}

/// A plan with what it admits and its prices, by period.
@immutable
class PlanOffer {
  const PlanOffer({
    required this.plan,
    required this.attachmentBytes,
    required this.connections,
    required this.prices,
  });

  final PlanId plan;

  /// The attachment storage the plan allows, in bytes.
  final int attachmentBytes;

  /// The bank connections the plan allows.
  final int connections;

  /// Every currency the plan is listed in, by period.
  final Map<BillingPeriod, List<PlanPrice>> prices;
}

/// What `GET /api/server` says about payments.
@immutable
class ServerOffer {
  const ServerOffer({
    required this.paymentsEnabled,
    required this.plans,
    this.localCopies = false,
  });

  final bool paymentsEnabled;

  /// Whether the instance syncs local copies (`GET /api/server`).
  final bool localCopies;
  final List<PlanOffer> plans;
}

/// When Moneta applies a plan change (`POST /api/subscription/change`).
@immutable
class PlanChange {
  const PlanChange({required this.appliesNow, this.at});

  /// Whether the change applies now, rather than at the end of the period.
  final bool appliesNow;

  /// The end of the period already paid, when the change applies then.
  final DateTime? at;
}
