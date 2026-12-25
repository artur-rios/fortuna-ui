/// Recurring commitments (UC-23, steps 1 and 5).
///
/// Each entry is a rule, shown with its schedule and marked as one. The
/// transactions a rule has already recorded are not listed here: they are
/// ordinary transactions, on the transactions screen with every other.
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/format/supported_locales.dart';
import '../../../shared/widgets/money_text.dart';
import '../../categories/state/category_providers.dart';
import '../../holdings/state/account_providers.dart';
import '../../holdings/state/credit_card_providers.dart';
import '../../preferences/state/preferences_controller.dart';
import '../../transactions/data/transaction_repository.dart' show Direction;
import '../data/recurring_repository.dart';
import '../state/recurring_providers.dart';
import 'recurring_editor.dart';

class RecurringScreen extends ConsumerWidget {
  const RecurringScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rules = ref.watch(recurringRulesProvider);
    final accounts = ref.watch(accountsProvider);
    final cards = ref.watch(creditCardsProvider);
    final categories = ref.watch(categoryTreeProvider);

    // A rule is recorded on an account or a card under a category: without
    // both, the form cannot be completed, and saying so beats empty pickers.
    final missing = switch ((accounts, cards, categories)) {
      (
        AsyncData(value: final accountList),
        AsyncData(value: final cardList),
        AsyncData(value: final tree),
      ) =>
        [
          if (!accountList.any((a) => !a.isDeleted) && cardList.isEmpty)
            'an account or a credit card',
          if (tree.all.every((c) => c.isDeleted)) 'a category',
        ],
      _ => const <String>[],
    };

    void add() => unawaited(showRecurringEditor(context));

    return Scaffold(
      appBar: bifrostPageBar(context, AppBar(title: const Text('Recurring'))),
      floatingActionButton: missing.isNotEmpty
          ? null
          : FloatingActionButton.extended(
              key: const Key('recurring.add'),
              onPressed: add,
              icon: const Icon(Icons.add),
              label: const Text('New rule'),
            ),
      body: missing.isNotEmpty
          ? _NothingToScheduleAgainst(missing: missing.join(' and '))
          : rules.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('$error', textAlign: TextAlign.center),
                      const SizedBox(height: 24),
                      FilledButton(
                        key: const Key('recurring.retry'),
                        onPressed: () => ref.invalidate(recurringRulesProvider),
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (list) {
                // AF-06.
                if (list.isEmpty) {
                  return Center(
                    key: const Key('recurring.empty'),
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.event_repeat_outlined, size: 40),
                          const SizedBox(height: 16),
                          Text(
                            'No recurring commitments yet',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Define the rent, a salary or a subscription once, '
                            'and it is recorded on its schedule.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 24),
                          FilledButton(
                            key: const Key('recurring.emptyAdd'),
                            onPressed: add,
                            child: const Text('Define a recurring commitment'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView(
                  padding: EdgeInsets.symmetric(
                    horizontal: context.bifrostPageInset,
                    vertical: BifrostSpace.s12,
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                      child: Text(
                        'Rules that record transactions on a schedule. What '
                        'they have recorded is with your other transactions.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    for (final rule in list) _RuleTile(rule: rule),
                  ],
                );
              },
            ),
    );
  }
}

class _NothingToScheduleAgainst extends StatelessWidget {
  const _NothingToScheduleAgainst({required this.missing});

  final String missing;

  @override
  Widget build(BuildContext context) => Center(
    key: const Key('recurring.prerequisites'),
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.playlist_add_outlined, size: 40),
          const SizedBox(height: 16),
          Text(
            'Set up $missing first',
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const Text(
            'A recurring commitment is recorded on an account or a card, '
            'under a category.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('recurring.setUp'),
            onPressed: () => context.go(
              missing.startsWith('a category')
                  ? Routes.categories
                  : Routes.accounts,
            ),
            child: Text(
              missing.startsWith('a category')
                  ? 'Go to categories'
                  : 'Go to accounts',
            ),
          ),
        ],
      ),
    ),
  );
}

class _RuleTile extends ConsumerWidget {
  const _RuleTile({required this.rule});

  final RecurringRule rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final date = DateFormat.yMMMd(
      SupportedLocales.tagOf(ref.watch(preferencesProvider).locale),
    );

    final category = switch (ref.watch(categoryTreeProvider)) {
      AsyncData(:final value) =>
        value.all.where((c) => c.id == rule.categoryId).firstOrNull?.name,
      _ => null,
    };
    final holding = switch ((
      ref.watch(accountsProvider),
      ref.watch(creditCardsProvider),
    )) {
      (AsyncData(value: final accounts), AsyncData(value: final cards)) =>
        rule.financialAccountId != null
            ? accounts
                  .where((a) => a.id == rule.financialAccountId)
                  .firstOrNull
                  ?.name
            : cards.where((c) => c.id == rule.creditCardId).firstOrNull?.name,
      _ => null,
    };

    final title = switch (rule.description?.trim()) {
      final description? when description.isNotEmpty => description,
      _ => category ?? 'Recurring commitment',
    };
    final schedule = [
      rule.frequency?.schedule ?? 'On a schedule this version does not know',
      'from ${date.format(rule.startsOn)}',
      if (rule.endsOn case final endsOn?) 'until ${date.format(endsOn)}',
    ].join(' ');
    final next = rule.nextOccurrences.firstOrNull;

    return Card(
      key: Key('recurring.item.${rule.id}'),
      child: InkWell(
        onTap: () => unawaited(showRecurringEditor(context, rule: rule)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Step 5: marked as a rule, not a movement.
              Tooltip(
                message: 'A rule, not a transaction',
                child: Icon(
                  Icons.event_repeat_outlined,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    Text(
                      schedule,
                      key: Key('recurring.schedule.${rule.id}'),
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      [
                        ?holding,
                        if (category != null && category != title) category,
                        ?rule.counterpartyName,
                      ].join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      next == null
                          ? 'No further occurrences'
                          : 'Next on ${date.format(next)}',
                      key: Key('recurring.next.${rule.id}'),
                      style: theme.textTheme.labelSmall,
                    ),
                    if (rule.lastMaterializedOn case final last?)
                      Text(
                        'Recorded through ${date.format(last)}',
                        style: theme.textTheme.labelSmall,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              MoneyText(
                rule.amount,
                key: Key('recurring.amount.${rule.id}'),
                style: rule.direction == Direction.earning
                    ? TextStyle(color: theme.colorScheme.primary)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
