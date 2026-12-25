/// Signing in to the desktop local account (UC-07).
///
/// Offers exactly one path, because offline there is exactly one: no Heimdall,
/// no Google, and no password reset. What it does offer in place of a reset is
/// the truth about why there isn't one.
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/web/storage_safety.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../../shared/widgets/entry_page.dart';
import '../../data_safety/ui/web_risk_statement.dart';
import '../state/local_sign_in_controller.dart';

class LocalSignInScreen extends ConsumerStatefulWidget {
  const LocalSignInScreen({
    this.onRecover,
    this.onUseServer,
    this.onCreateAccount,
    this.accountExists = true,
    super.key,
  });

  /// Recovery by code (`UC-08`), offered in place of a password reset.
  final VoidCallback? onRecover;

  /// Opens setup, to use a server instead of this device.
  final VoidCallback? onUseServer;

  /// `AF-04`: creation (`UC-06`), offered where no local account exists.
  final VoidCallback? onCreateAccount;

  /// Whether this installation has a local account to sign in to.
  final bool accountExists;

  @override
  ConsumerState<LocalSignInScreen> createState() => _LocalSignInScreenState();
}

class _LocalSignInScreenState extends ConsumerState<LocalSignInScreen> {
  final _name = TextEditingController();
  final _secret = TextEditingController();

  @override
  void dispose() {
    _secret.clear();
    _name.dispose();
    _secret.dispose();
    super.dispose();
  }

  void _submit() {
    // FR-CF-13, within the gesture and not waited for: a web build without an
    // address enters local mode without "Use this device only", so this is
    // its first chance. Asked once per run; a refusal changes nothing here.
    if (ref.read(isWebProvider)) {
      unawaited(ref.read(persistentStorageRequestProvider).request());
    }
    unawaited(
      ref
          .read(localSignInControllerProvider.notifier)
          .submit(name: _name.text, secret: _secret.text),
    );
  }

  /// `AF-03`, `FR-SE-09`. Explains rather than fails.
  Future<void> _explainNoReset() async {
    final where = ref.read(isWebProvider)
        ? 'in this browser'
        : 'on this device';
    final recover = await showAppDialog<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      title: 'There is no password reset here',
      content: (context) => Text(
        'Resetting a password means proving who you are through some other '
        'channel — an email, usually. This account exists only $where '
        'and there is no such channel, so there is nothing to reset '
        'through.\n\n'
        'Your recovery codes are that proof instead.',
      ),
      actions: (context) => [
        TextButton(
          key: const Key('localSignIn.resetClose'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Close'),
        ),
        FilledButton(
          key: const Key('localSignIn.resetRecover'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Use a recovery code'),
        ),
      ],
    );

    if (recover ?? false) widget.onRecover?.call();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(localSignInControllerProvider);
    final isWeb = ref.watch(isWebProvider);
    final theme = Theme.of(context);

    return Scaffold(
      body: EntryPage(
        title: const Text('Sign in'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // FR-CF-16: a web build without an address lands here in
            // local mode without having passed setup's statement. The web
            // app is loaded from its server, so it never says it works
            // offline.
            if (isWeb)
              const WebRiskStatement(key: Key('auth.webRisk'))
            else
              Text(
                'This installation works offline. Your data never leaves '
                'this device.',
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            const SizedBox(height: 24),

            // AF-04: nothing to sign in to, so creation is what is offered.
            if (!widget.accountExists) ...[
              const _Notice(
                message:
                    'This installation has no local account yet. Create '
                    'one to begin.',
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('localSignIn.create'),
                onPressed: widget.onCreateAccount,
                child: const Text('Create a local account'),
              ),
            ] else ...[
              TextField(
                key: const Key('localSignIn.name'),
                controller: _name,
                autofocus: true,
                enabled: !state.isBusy,
                decoration: const InputDecoration(
                  labelText: 'Account name',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) =>
                    ref.read(localSignInControllerProvider.notifier).reset(),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('localSignIn.secret'),
                controller: _secret,
                enabled: !state.isBusy,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Secret',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) =>
                    ref.read(localSignInControllerProvider.notifier).reset(),
                onSubmitted: (_) => state.isBusy ? null : _submit(),
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('localSignIn.submit'),
                onPressed: state.isBusy ? null : _submit,
                child: state.isBusy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Sign in'),
              ),

              if (state.message case final message?) ...[
                const SizedBox(height: 16),
                _Notice(message: message),
              ],

              const SizedBox(height: 8),
              TextButton(
                key: const Key('localSignIn.forgot'),
                onPressed: () => unawaited(_explainNoReset()),
                child: const Text('Forgotten your secret?'),
              ),

              // Offered beside the form only when the core could not say
              // whether this installation has an account (#110, #308);
              // it refuses a second one with its own message.
              if (widget.onCreateAccount case final create?)
                TextButton(
                  key: const Key('localSignIn.createAccount'),
                  onPressed: create,
                  child: const Text('No local account yet? Create one'),
                ),
            ],

            if (widget.onUseServer case final useServer?) ...[
              const SizedBox(height: 8),
              TextButton(
                key: const Key('localSignIn.useServer'),
                onPressed: useServer,
                child: const Text('Use a server instead'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);

    // One look for a fact and for failures: its icon is information, not an
    // error glyph, so the icon and the words stay in the text colour.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.tint(colors.error),
        borderRadius: BorderRadius.circular(BifrostRadius.card),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BifrostSpace.s16,
          vertical: BifrostSpace.s12,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline,
              size: BifrostSpace.s20,
              color: colors.text,
            ),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(
              child: Text(message, style: TextStyle(color: colors.text)),
            ),
          ],
        ),
      ),
    );
  }
}
