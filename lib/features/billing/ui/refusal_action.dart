/// What a billing refusal offers to do about itself (UC-52): *See plans* or
/// *Pay now*.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../domain/billing_refusal.dart';
import 'pay_now.dart';

String _label(BillingRefusalAction action) => switch (action) {
  BillingRefusalAction.seePlans => 'See plans',
  BillingRefusalAction.payNow => 'Pay now',
};

void _perform(
  BuildContext context,
  WidgetRef ref,
  BillingRefusalAction action,
) {
  switch (action) {
    case BillingRefusalAction.seePlans:
      context.go(Routes.plans);
    case BillingRefusalAction.payNow:
      final messenger = ScaffoldMessenger.maybeOf(context);
      openCustomerArea(
        ref,
        onRefused: (message) =>
            messenger?.showSnackBar(SnackBar(content: Text(message))),
      );
  }
}

/// A button for [action] under a refusal's text. [beforeSeePlans] runs first
/// when plans open, to close what the refusal is shown in.
class RefusalActionButton extends ConsumerWidget {
  const RefusalActionButton({
    required this.action,
    this.beforeSeePlans,
    super.key,
  });

  final BillingRefusalAction action;
  final VoidCallback? beforeSeePlans;

  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton(
    key: Key('billing.refusal.${action.name}'),
    onPressed: () {
      if (action == BillingRefusalAction.seePlans) beforeSeePlans?.call();
      _perform(context, ref, action);
    },
    child: Text(_label(action)),
  );
}

/// The snack bar's action for [action], or `null` for none.
SnackBarAction? refusalSnackBarAction(
  BuildContext context,
  WidgetRef ref,
  BillingRefusalAction? action,
) => action == null
    ? null
    : SnackBarAction(
        label: _label(action),
        onPressed: () => _perform(context, ref, action),
      );
