/// The records an import took in (UC-34).
///
/// Everything here is read-only, and that is a property of the code rather
/// than a discipline of the screen: the repository behind it offers no write
/// at all. `AF-01` is therefore not a rule this screen remembers to enforce —
/// it is a capability the client does not have, and the screen's job is to
/// say where a correction *does* belong.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/format/supported_locales.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/imported_record_repository.dart';
import '../state/imported_record_providers.dart';

class ImportedRecordsScreen extends ConsumerStatefulWidget {
  const ImportedRecordsScreen({required this.jobId, super.key});

  final String jobId;

  @override
  ConsumerState<ImportedRecordsScreen> createState() =>
      _ImportedRecordsScreenState();
}

class _ImportedRecordsScreenState extends ConsumerState<ImportedRecordsScreen> {
  late var _request = RecordPageRequest(jobId: widget.jobId);

  @override
  Widget build(BuildContext context) {
    final records = ref.watch(importedRecordsProvider(_request));

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(title: const Text('Imported records')),
      ),
      bottomNavigationBar: switch (records) {
        AsyncData(value: final page) when page.totalPages > 1 => _Pagination(
          page: page,
          onGoTo: (number) =>
              setState(() => _request = _request.atPage(number)),
        ),
        _ => null,
      },
      body: records.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        // AF-04.
        error: (error, _) => BifrostErrorState(
          key: const Key('records.error'),
          title: '$error',
          action: FilledButton(
            key: const Key('records.retry'),
            onPressed: () => ref.invalidate(importedRecordsProvider(_request)),
            child: const Text('Try again'),
          ),
        ),
        data: (page) {
          // AF-03.
          if (page.isEmpty) {
            return const BifrostEmptyState(
              key: Key('records.empty'),
              icon: Icons.inbox_outlined,
              title: 'This import took in no records.',
            );
          }

          // The keyline: the notice and the cards on the page's inset, a
          // token apart.
          return ListView.separated(
            padding: EdgeInsets.symmetric(
              horizontal: context.bifrostPageInset,
              vertical: BifrostSpace.s12,
            ),
            itemCount: page.items.length + 1,
            separatorBuilder: (context, index) =>
                const SizedBox(height: BifrostSpace.s12),
            itemBuilder: (context, index) {
              // Step 4, said once at the top rather than on every row.
              if (index == 0) return const _ReadOnlyNotice();

              return _RecordTile(record: page.items[index - 1], index: index);
            },
          );
        },
      ),
    );
  }
}

/// Step 4 and `AF-01`: read-only, and where to make a correction instead.
///
/// A notice in the neutral tone: its icon and its words in the text colour,
/// on the container.
class _ReadOnlyNotice extends StatelessWidget {
  const _ReadOnlyNotice();

  @override
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);

    return DecoratedBox(
      key: const Key('records.readOnlyNotice'),
      decoration: BoxDecoration(
        color: colors.container,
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
              Icons.lock_outline,
              size: BifrostSpace.s20,
              color: colors.text,
            ),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(
              child: Text(
                'These are the records exactly as they arrived, and they '
                'cannot be changed. They are what the import is reconciled '
                'against. To correct something, open the transaction a '
                'record produced and edit that instead.',
                style: TextStyle(color: colors.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecordTile extends ConsumerWidget {
  const _RecordTile({required this.record, required this.index});

  final ImportedRecord record;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final locale = SupportedLocales.tagOf(
      ref.watch(preferencesProvider).locale,
    );

    return Card(
      key: Key('records.item.$index'),
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The outcome at the start and the date at the end, or the date
            // on a line of its own under it where the two do not fit.
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: BifrostSpace.s8,
                runSpacing: BifrostSpace.s8,
                children: [
                  _OutcomeChip(outcome: record.outcome, index: index),
                  if (record.occurredOn case final date?)
                    Text(
                      DateFormat.yMMMd(locale).format(date),
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            const SizedBox(height: BifrostSpace.s8),

            // The row's own figures, shown as the text they arrived as. Not
            // formatted as money: a raw record carries no currency, and
            // presenting one would be inventing a denomination.
            if (record.amount case final amount?)
              Text(
                amount,
                key: Key('records.amount.$index'),
                style: theme.textTheme.titleMedium,
              ),
            // The reference is the institution's or the file's identifier:
            // data, in the mono style.
            if (record.externalId case final id? when id.isNotEmpty)
              Text.rich(
                TextSpan(
                  text: 'Reference ',
                  children: [TextSpan(text: id, style: BifrostTextStyles.mono)],
                ),
                style: theme.textTheme.bodySmall,
              ),

            // AF-02: why nothing was derived, in the API's own words.
            if (record.producedNothing) ...[
              const SizedBox(height: BifrostSpace.s8),
              Row(
                key: Key('records.noTransaction.$index'),
                children: [
                  Icon(
                    Icons.info_outline,
                    size: BifrostSpace.s16,
                    color: BifrostColors.of(context).muted,
                  ),
                  const SizedBox(width: BifrostSpace.s8),
                  Expanded(
                    child: Text(
                      record.rejectionReason ??
                          (record.outcome == RecordOutcome.duplicate
                              ? 'This row was already present, so no '
                                    'transaction was created from it.'
                              : 'No transaction was created from this row.'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],

            // Step 3: the transaction derived from it, where one still is.
            // A link on the card's text edge.
            if (record.canOpenTransaction) ...[
              const SizedBox(height: BifrostSpace.s8),
              BifrostLinkButton(
                key: Key('records.openTransaction.$index'),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Open the transaction'),
                onPressed: () =>
                    context.go(Routes.transactionOf(record.transactionId!)),
              ),
            ] else if (record.outcome.producedTransaction) ...[
              const SizedBox(height: BifrostSpace.s8),
              Text(
                // Imported, but the transaction is gone. Saying so beats
                // offering a link to something that is no longer there.
                'The transaction this produced has since been deleted.',
                key: Key('records.transactionGone.$index'),
                style: theme.textTheme.bodySmall,
              ),
            ],

            if (record.rawPayload case final payload? when payload.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: BifrostSpace.s12),
                child: ExpansionTile(
                  key: Key('records.payload.$index'),
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'The row as it arrived',
                    style: theme.textTheme.labelLarge,
                  ),
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(BifrostSpace.s12),
                      decoration: BoxDecoration(
                        color: BifrostColors.of(context).container,
                        borderRadius: BorderRadius.circular(
                          BifrostRadius.field,
                        ),
                      ),
                      // Selectable so it can be copied into a support message,
                      // and never editable.
                      child: SelectableText(
                        payload,
                        style: BifrostTextStyles.mono,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _OutcomeChip extends StatelessWidget {
  const _OutcomeChip({required this.outcome, required this.index});

  final RecordOutcome outcome;
  final int index;

  @override
  Widget build(BuildContext context) => BifrostStatusPill(
    key: Key('records.outcome.$index'),
    label: outcome.label,
    // Not colour alone (NFR-17): each outcome is named, with its tone's icon,
    // or, in the neutral tone, an icon of its own (the tone's own reads as
    // an unselected choice).
    tone: switch (outcome) {
      RecordOutcome.imported => BifrostTone.success,
      RecordOutcome.duplicate || RecordOutcome.unknown => BifrostTone.neutral,
      RecordOutcome.rejected => BifrostTone.error,
    },
    icon: switch (outcome) {
      RecordOutcome.duplicate => Icons.content_copy_outlined,
      RecordOutcome.unknown => Icons.help_outline,
      RecordOutcome.imported || RecordOutcome.rejected => null,
    },
  );
}

class _Pagination extends StatelessWidget {
  const _Pagination({required this.page, required this.onGoTo});

  final ImportedRecordPage page;
  final void Function(int) onGoTo;

  @override
  Widget build(BuildContext context) => Material(
    // Flat on the page and on its inset, as `PageBar` is.
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(height: 1),
        SafeArea(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.bifrostPageInset,
              vertical: BifrostSpace.s8,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  key: const Key('records.previous'),
                  icon: const Icon(Icons.chevron_left),
                  onPressed: page.hasPrevious
                      ? () => onGoTo(page.pageNumber - 1)
                      : null,
                ),
                Text(
                  'Page ${page.pageNumber} of ${page.totalPages}',
                  key: const Key('records.pageNumber'),
                ),
                IconButton(
                  key: const Key('records.next'),
                  icon: const Icon(Icons.chevron_right),
                  onPressed: page.hasNext
                      ? () => onGoTo(page.pageNumber + 1)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
