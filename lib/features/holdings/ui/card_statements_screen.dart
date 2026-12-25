/// A card's billing cycles (UC-16, steps 1 and 6).
///
/// Each cycle is one row: its period, its total and its state. The state is
/// the API's, and it is what decides which actions the statement screen will
/// offer — so it is shown here rather than left for the reader to infer from
/// dates.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/network/offline_capabilities.dart';
import '../../../shared/widgets/money_text.dart';
import '../../../shared/widgets/offline_unavailable.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/statement_repository.dart';
import '../state/statement_providers.dart';

class CardStatementsScreen extends ConsumerWidget {
  const CardStatementsScreen({required this.creditCardId, super.key});

  final String creditCardId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Offline, the core keeps no billing cycles.
    final unavailable = ref.watch(
      offlineUnavailableProvider(OfflineFeature.cardStatements),
    );
    if (unavailable != null) {
      return Scaffold(
        appBar: bifrostPageBar(
          context,
          AppBar(title: const Text('Statements')),
        ),
        body: OfflineUnavailableNotice(reason: unavailable),
      );
    }

    final statements = ref.watch(cardStatementsProvider(creditCardId));

    return Scaffold(
      appBar: bifrostPageBar(context, AppBar(title: const Text('Statements'))),
      body: statements.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        // AF-05 lands here too: a card that is not yours reads as not found.
        error: (error, _) => BifrostErrorState(
          title: '$error',
          action: FilledButton(
            key: const Key('statements.retry'),
            onPressed: () =>
                ref.invalidate(cardStatementsProvider(creditCardId)),
            child: const Text('Try again'),
          ),
        ),
        data: (list) {
          // AF-06: no cycles yet is not a failure, and saying why is the
          // difference between an empty screen and an explained one.
          if (list.isEmpty) {
            return const BifrostEmptyState(
              key: Key('statements.empty'),
              icon: Icons.receipt_long_outlined,
              title: 'No statements yet',
              message: 'Billing cycles appear here once the card has charges.',
            );
          }

          // The keyline, as the cards': the list on the page's inset and the
          // cycles a token apart.
          return ListView.separated(
            padding: EdgeInsets.symmetric(
              horizontal: context.bifrostPageInset,
              vertical: BifrostSpace.s12,
            ),
            itemCount: list.length,
            separatorBuilder: (context, index) =>
                const SizedBox(height: BifrostSpace.s12),
            itemBuilder: (context, index) => _StatementTile(
              statement: list[index],
              creditCardId: creditCardId,
            ),
          );
        },
      ),
    );
  }
}

class _StatementTile extends ConsumerWidget {
  const _StatementTile({required this.statement, required this.creditCardId});

  final CardStatement statement;
  final String creditCardId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final locale = SupportedLocales.tagOf(
      ref.watch(preferencesProvider).locale,
    );
    final dates = DateFormat.yMMMd(locale);

    return Card(
      key: Key('statements.item.${statement.id}'),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: BifrostSpace.s16,
          vertical: BifrostSpace.s8,
        ),
        title: Text(
          '${dates.format(statement.periodStart)} – '
          '${dates.format(statement.periodEnd)}',
          style: theme.textTheme.titleSmall,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: BifrostSpace.s4),
            Text('Due ${dates.format(statement.dueDate)}'),
            const SizedBox(height: BifrostSpace.s8),
            Row(
              children: [
                _StatusChip(
                  status: statement.status,
                  statementId: statement.id,
                ),
                if (statement.hasLateArrivals) ...[
                  const SizedBox(width: BifrostSpace.s8),
                  Tooltip(
                    message: 'Contains a late-arriving charge',
                    child: Icon(
                      Icons.schedule_outlined,
                      key: Key('statements.late.${statement.id}'),
                      size: BifrostSpace.s16,
                      color: theme.colorScheme.tertiary,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
        trailing: MoneyText(
          statement.amountDue,
          key: Key('statements.due.${statement.id}'),
          style: theme.textTheme.titleMedium,
        ),
        onTap: () => context.go(
          Routes.statementOf(
            creditCardId: creditCardId,
            statementId: statement.id,
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status, required this.statementId});

  final StatementStatus status;
  final String statementId;

  @override
  Widget build(BuildContext context) => BifrostStatusPill(
    key: Key('statements.status.$statementId'),
    label: status.label,
    // Not colour alone (NFR-17): the pill names the state and carries an
    // icon that means it. Only a settled cycle has a tone of its own; open
    // and closed are neutral, an open lock and a closed one, rather than the
    // neutral tone's empty circle, which reads as an unchosen option.
    tone: switch (status) {
      StatementStatus.open || StatementStatus.closed => BifrostTone.neutral,
      StatementStatus.settled => BifrostTone.success,
    },
    icon: switch (status) {
      StatementStatus.open => Icons.lock_open_outlined,
      StatementStatus.closed => Icons.lock_outlined,
      StatementStatus.settled => null,
    },
  );
}
