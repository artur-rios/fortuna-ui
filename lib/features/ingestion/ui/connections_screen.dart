/// Bank connections (UC-31).
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../billing/state/billing_refusals.dart';
import '../../billing/ui/refusal_action.dart';
import '../../preferences/state/preferences_controller.dart';
import '../../session/ui/sign_out_action.dart';
import '../data/connection_repository.dart';
import '../state/connection_providers.dart';

class ConnectionsScreen extends ConsumerWidget {
  const ConnectionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connections = ref.watch(connectionsProvider);

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(
          title: const Text('Connections'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh',
              onPressed: () => ref.invalidate(connectionsProvider),
            ),
            const SignOutAction(),
          ],
        ),
      ),
      body: connections.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _Failed(
          message: error is ConnectionsUnavailable
              ? error.message
              : 'The connections could not be loaded.',
          onRetry: () => ref.invalidate(connectionsProvider),
        ),
        data: (data) => data.isEmpty
            ? const _Empty()
            : ListView.separated(
                padding: EdgeInsets.symmetric(
                  horizontal: context.bifrostPageInset,
                  vertical: BifrostSpace.s16,
                ),
                itemCount: data.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: BifrostSpace.s12),
                itemBuilder: (context, index) =>
                    _ConnectionCard(connection: data[index]),
              ),
      ),
    );
  }
}

class _ConnectionCard extends ConsumerWidget {
  const _ConnectionCard({required this.connection});

  final Connection connection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = BifrostColors.of(context);
    final locale = SupportedLocales.tagOf(
      ref.watch(preferencesProvider).locale,
    );
    final running = ref.watch(runningSyncProvider(connection.id));
    final needsReauth =
        connection.state == BankConnectionState.requiresReauthentication;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The state at the start and the date at the end, or the date
            // on a line of its own under the state where the two do not fit.
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: BifrostSpace.s8,
                runSpacing: BifrostSpace.s8,
                children: [
                  _StateChip(state: connection.state),
                  Text(
                    'Connected '
                    '${DateFormat.yMMMd(locale).format(connection.connectedAt.toLocal())}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (connection.externalReference case final String reference) ...[
              const SizedBox(height: BifrostSpace.s8),
              Text(reference, style: theme.textTheme.bodySmall),
            ],

            // Step 3: reauthentication is surfaced prominently, because a
            // connection stuck here silently stops bringing data in.
            // A notice in the error's tone: its icon in its colour, the words
            // in the text colour, on its tint.
            if (needsReauth) ...[
              const SizedBox(height: BifrostSpace.s12),
              DecoratedBox(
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
                        Icons.lock_reset,
                        size: BifrostSpace.s20,
                        color: colors.error,
                      ),
                      const SizedBox(width: BifrostSpace.s12),
                      Expanded(
                        child: Text(
                          'This connection has stopped bringing data in until '
                          'you authenticate with the institution again.',
                          style: TextStyle(color: colors.text),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],

            if (running != null) ...[
              const SizedBox(height: BifrostSpace.s12),
              const LinearProgressIndicator(),
              const SizedBox(height: BifrostSpace.s8),
              Text(
                'Synchronizing now — ${running.processed} rows read so far.',
                style: theme.textTheme.bodySmall,
              ),
            ],

            const SizedBox(height: BifrostSpace.s12),
            // AF-04: a revoked connection offers nothing, only its history.
            if (connection.isRevoked)
              Text(
                'Revoked. Everything it already imported is still here.',
                style: theme.textTheme.bodySmall,
              )
            else
              // Full width, so that `end` puts the actions at the card's
              // end rather than at the start of a shrunken wrap.
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: BifrostSpace.s8,
                  children: [
                    if (needsReauth)
                      FilledButton.tonal(
                        onPressed: () => _reauthenticate(context, ref),
                        child: const Text('Reauthenticate'),
                      )
                    else
                      FilledButton.tonal(
                        onPressed: running != null
                            ? null
                            : () => _synchronize(context, ref),
                        child: Text(
                          running != null
                              ? 'Synchronizing…'
                              : 'Synchronize now',
                        ),
                      ),
                    TextButton(
                      onPressed: () => _revoke(context, ref),
                      child: const Text('Revoke'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _synchronize(BuildContext context, WidgetRef ref) async {
    final outcome = await ref
        .read(connectionActionsProvider)
        .synchronize(connection);
    if (!context.mounted) return;

    final message = switch (outcome) {
      SyncStarted() =>
        'Synchronization started. It runs on the instance — you can follow it '
            'under Imports.',
      SyncNotAttempted(:final reason) => reason,
      SyncFailed(:final reason) => reason,
    };
    final action = switch (outcome) {
      SyncFailed(:final action) => action,
      _ => null,
    };

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: refusalSnackBarAction(context, ref, action),
      ),
    );
  }

  Future<void> _reauthenticate(BuildContext context, WidgetRef ref) async {
    final confirmed = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => BifrostDialogLayout(
        title: 'Reauthenticate this connection?',
        content: const Text(
          'You will be asked to sign in with the institution again. Fortuna '
          'never sees those credentials — they stay with the provider.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );

    // AF-02: abandoned, so nothing changes.
    if (confirmed != true || !context.mounted) return;

    final failure = await ref
        .read(connectionActionsProvider)
        .reauthenticate(connection.id);
    if (failure == null) return;
    // UC-52 AF-02: a billing refusal is told by its code, in fixed words.
    final refusal = await ref.read(billingRefusalProvider)(failure);
    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(refusal?.text ?? failure.message),
        action: refusalSnackBarAction(context, ref, refusal?.action),
      ),
    );
  }

  Future<void> _revoke(BuildContext context, WidgetRef ref) async {
    final confirmed = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => BifrostDialogLayout(
        title: 'Revoke this connection?',
        content: const Text(
          'It will stop synchronizing, and Fortuna will no longer reach the '
          'institution.\n\n'
          'Everything it has already imported stays exactly as it is. Cutting '
          'off a bank link is not a decision to erase your history.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    final failure = await ref
        .read(connectionActionsProvider)
        .revoke(connection.id);
    if (failure == null || !context.mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(failure.message)));
  }
}

class _StateChip extends StatelessWidget {
  const _StateChip({required this.state});

  final BankConnectionState state;

  @override
  Widget build(BuildContext context) {
    final (icon, label, tone) = switch (state) {
      BankConnectionState.active => (Icons.link, 'Active', BifrostTone.success),
      BankConnectionState.requiresReauthentication => (
        Icons.lock_reset,
        'Needs reauthentication',
        BifrostTone.error,
      ),
      BankConnectionState.revoked => (
        Icons.link_off,
        'Revoked',
        BifrostTone.neutral,
      ),
      BankConnectionState.unknown => (
        Icons.help_outline,
        'Unknown',
        BifrostTone.neutral,
      ),
    };

    return BifrostStatusPill(label: label, tone: tone, icon: icon);
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => const BifrostEmptyState(
    icon: Icons.account_balance_outlined,
    title: 'No connections',
    message:
        'A connection lets an institution send its transactions to your '
        'instance. Fortuna never holds the credentials.',
  );
}

class _Failed extends StatelessWidget {
  const _Failed({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) =>
      BifrostErrorState(title: message, onRetry: onRetry, retryLabel: 'Retry');
}
