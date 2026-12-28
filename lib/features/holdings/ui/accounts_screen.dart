/// Financial accounts (UC-14).
///
/// Every figure on this screen came from the API. `FR-HO-02` forbids computing
/// a balance here, and `AF-07` is what that looks like when it fails: the
/// account is still listed, with the reason where the number would be. A zero
/// in that spot would be a claim nobody made.
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/money_text.dart';
import '../data/account_repository.dart';
import '../state/account_providers.dart';
import 'account_editor.dart';

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsProvider);

    return Scaffold(
      appBar: bifrostPageBar(context, AppBar(title: const Text('Accounts'))),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('accounts.add'),
        onPressed: () => unawaited(showAccountEditor(context, ref)),
        icon: const Icon(Icons.add),
        label: const Text('New account'),
      ),
      body: accounts.when(
        loading: () => const Center(child: CircularProgressIndicator()),

        error: (error, _) => _Failure(
          message: '$error',
          onRetry: () => ref.invalidate(accountsProvider),
        ),

        data: (list) {
          // AF-06: an empty state that offers creation. Distinct from a
          // failure, and deliberately not a spinner that never resolves.
          if (list.isEmpty) {
            return const _Empty(key: Key('accounts.empty'));
          }

          // The keyline: the list takes the page's inset and its rows none
          // of their own, so each row starts under the title. The end leaves
          // the floating button room to clear the last row.
          return ListView.builder(
            padding: EdgeInsets.fromLTRB(
              context.bifrostPageInset,
              BifrostSpace.s12,
              context.bifrostPageInset,
              BifrostSpace.s56 + BifrostSpace.s32,
            ),
            itemCount: list.length,
            itemBuilder: (context, index) => _AccountTile(account: list[index]),
          );
        },
      ),
    );
  }
}

class _AccountTile extends ConsumerWidget {
  const _AccountTile({required this.account});

  final FinancialAccount account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balance = ref.watch(accountBalanceProvider(account.id));

    return ListTile(
      key: Key('accounts.item.${account.id}'),
      contentPadding: EdgeInsets.zero,
      title: Text(account.name),
      subtitle: Text(
        [
          account.type.label,
          if (account.institution case final institution?
              when institution.isNotEmpty)
            institution,
          account.currencyCode,
        ].join(' · '),
      ),
      trailing: balance.when(
        loading: () => const SizedBox(
          width: BifrostSpace.s16,
          height: BifrostSpace.s16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        // AF-07: the reason, where the number would be. Nothing is computed to
        // fill the gap.
        error: (error, _) => Tooltip(
          message: '$error',
          child: Text(
            'No balance',
            key: Key('accounts.noBalance.${account.id}'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
        data: (value) => MoneyText(
          value.balance,
          key: Key('accounts.balance.${account.id}'),
        ),
      ),
      onTap: () => unawaited(showAccountEditor(context, ref, account: account)),
    );
  }
}

class _Empty extends ConsumerWidget {
  const _Empty({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => BifrostEmptyState(
    icon: Icons.account_balance_outlined,
    title: 'No accounts yet',
    message:
        'Add the accounts and cash you want to track. Everything else in '
        'Fortuna hangs off them.',
    action: FilledButton(
      key: const Key('accounts.emptyAdd'),
      onPressed: () => unawaited(showAccountEditor(context, ref)),
      child: const Text('Add an account'),
    ),
  );
}

class _Failure extends StatelessWidget {
  const _Failure({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => BifrostErrorState(
    title: message,
    action: FilledButton(
      key: const Key('accounts.retry'),
      onPressed: onRetry,
      child: const Text('Try again'),
    ),
  );
}
