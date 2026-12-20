/// The pages Moneta sends the browser back to after checkout or its portal.
///
/// They read nothing and call nothing: a browser that never set Fortuna up may
/// be the one that lands here, and what happened is known to the server, not
/// to this page.
library;

import 'package:material_ui/material_ui.dart';

/// Which of the three return pages.
enum BillingReturnKind { subscribed, checkoutClosed, done }

class BillingReturnPage extends StatelessWidget {
  const BillingReturnPage(this.kind, {super.key});

  final BillingReturnKind kind;

  String get _text => switch (kind) {
    BillingReturnKind.subscribed =>
      'Payment received. Go back to Fortuna to continue.',
    BillingReturnKind.checkoutClosed =>
      'The checkout was closed. Nothing was charged.',
    BillingReturnKind.done => 'You can go back to Fortuna now.',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _text,
          key: const Key('billing.return.text'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
    ),
  );
}
