/// What keeping the data in a browser risks (FR-CF-16, UC-01 AF-10).
///
/// Said wherever local mode is picked or entered on the web: setup's "Use
/// this device only", and the local sign-in and account creation, which is
/// where a web build without an address lands in local mode by default.
library;

import 'package:material_ui/material_ui.dart';

/// The statement, word for word.
const webRiskStatement =
    'On the web, your data stays in this browser only. Clearing this '
    "site's data, or in Safari not opening Fortuna for 7 days, can delete it. "
    'Install Fortuna and save an archive regularly to keep it safe.';

/// [webRiskStatement], small and centered under the choice it qualifies.
class WebRiskStatement extends StatelessWidget {
  const WebRiskStatement({super.key});

  @override
  Widget build(BuildContext context) => Text(
    webRiskStatement,
    style: Theme.of(context).textTheme.bodySmall,
    textAlign: TextAlign.center,
  );
}
