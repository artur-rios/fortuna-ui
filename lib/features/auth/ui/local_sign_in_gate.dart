/// The local sign-in, shaped by whether this installation has its account
/// (`UC-07 AF-04`).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/local_account_status.dart';
import 'local_sign_in_screen.dart';

/// Creation alone when the installation has no account, the form alone when it
/// has one, and both when the core cannot say (#110).
class LocalSignInGate extends ConsumerWidget {
  const LocalSignInGate({
    required this.onCreateAccount,
    required this.onRecover,
    this.onUseServer,
    super.key,
  });

  final VoidCallback onCreateAccount;
  final VoidCallback onRecover;
  final VoidCallback? onUseServer;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      switch (ref.watch(localAccountExistsProvider)) {
        AsyncData(:final value) => LocalSignInScreen(
          accountExists: value ?? true,
          // Offered beside the form only when nobody knows; with no account
          // it is the screen's own offer (AF-04), and with one there is
          // nothing to create.
          onCreateAccount: value == true ? null : onCreateAccount,
          onRecover: onRecover,
          onUseServer: onUseServer,
        ),
        AsyncError() => LocalSignInScreen(
          onCreateAccount: onCreateAccount,
          onRecover: onRecover,
          onUseServer: onUseServer,
        ),
        _ => const Scaffold(body: Center(child: CircularProgressIndicator())),
      };
}
