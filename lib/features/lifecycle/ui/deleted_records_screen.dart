/// Deleted records (UC-40).
///
/// The two actions are kept visibly apart (`FR-LC-01`). Restoring is ordinary
/// and needs no ceremony. Permanent removal is not: it is confirmed on its
/// own, in a dialog that says in as many words that it cannot be undone
/// (`FR-LC-03`), and it appears **only** here — a record must be deleted
/// before it can be removed for good (`FR-LC-02`, `AF-05`), and this is the
/// only screen deleted records appear in at all.
///
/// Where the instance says something still points at a record, that is shown
/// *before* the confirmation rather than discovered in a refusal after it
/// (`AF-06`). The control is still offered: whether the removal is allowed is
/// the API's to decide, and hiding it on a guess would leave the user unable
/// to find out why (`AF-01`, `FR-LC-05`).
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../../core/result/result.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../../shared/widgets/money_text.dart';
import '../../preferences/state/preferences_controller.dart';
import '../data/deleted_record_repository.dart';
import '../state/deleted_record_providers.dart';

class DeletedRecordsScreen extends ConsumerWidget {
  const DeletedRecordsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(deletedRecordsProvider);

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(title: const Text('Deleted records')),
      ),
      body: records.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        // AF-03 arrives here too.
        error: (error, _) => BifrostErrorState(
          key: const Key('deleted.error'),
          title: '$error',
          action: FilledButton(
            key: const Key('deleted.retry'),
            onPressed: () => ref.invalidate(deletedRecordsProvider),
            child: const Text('Try again'),
          ),
        ),
        data: (list) {
          // AF-04.
          if (list.isEmpty) {
            return const BifrostEmptyState(
              key: Key('deleted.empty'),
              icon: Icons.delete_outline,
              title: 'Nothing is deleted',
              message:
                  'Records you delete appear here, where they can be '
                  'brought back or removed for good.',
            );
          }

          // The keyline: the cards on the page's inset, a token apart.
          return ListView.separated(
            padding: EdgeInsets.symmetric(
              horizontal: context.bifrostPageInset,
              vertical: BifrostSpace.s12,
            ),
            itemCount: list.length,
            separatorBuilder: (context, index) =>
                const SizedBox(height: BifrostSpace.s12),
            itemBuilder: (context, index) => _RecordTile(record: list[index]),
          );
        },
      ),
    );
  }
}

class _RecordTile extends ConsumerStatefulWidget {
  const _RecordTile({required this.record});

  final DeletedRecord record;

  @override
  ConsumerState<_RecordTile> createState() => _RecordTileState();
}

class _RecordTileState extends ConsumerState<_RecordTile> {
  String? _reason;
  var _busy = false;

  Future<void> _restore() async {
    setState(() {
      _reason = null;
      _busy = true;
    });

    final result = await ref
        .read(deletedRecordActionsProvider)
        .restore(widget.record);

    if (!mounted) return;

    // AF-02: the API's reason, shown on the record it concerns.
    setState(() {
      _busy = false;
      _reason = switch (result) {
        Success<void>() => null,
        Failure<void>(:final message) => message,
      };
    });
  }

  /// Step 4: its own confirmation, stating plainly that it cannot be undone.
  Future<void> _purge() async {
    final record = widget.record;

    final confirmed = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => BifrostDialogLayout(
        key: const Key('deleted.purge.confirm'),
        title: 'Remove permanently?',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${record.kind.label} "${record.label}" will be removed for '
              'good.',
            ),
            const SizedBox(height: BifrostSpace.s12),
            // FR-LC-03, in as many words.
            const Text(
              'This cannot be undone. Unlike deleting, there is no way to '
              'bring it back afterwards.',
              key: Key('deleted.purge.cannotBeUndone'),
            ),

            // AF-06: what else this would reach, before the decision.
            if (record.isStillReferenced) ...[
              const SizedBox(height: BifrostSpace.s12),
              // The error's icon in its colour, the words in the text colour.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: BifrostSpace.s20,
                    color: BifrostColors.of(context).error,
                  ),
                  const SizedBox(width: BifrostSpace.s8),
                  Expanded(
                    child: Text(
                      '${record.stillUsedBy} other '
                      '${record.stillUsedBy == 1 ? 'record' : 'records'} still '
                      'refer to this one. The instance may refuse to remove '
                      'it, or may take them with it.',
                      key: const Key('deleted.purge.stillReferenced'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const Key('deleted.purge.cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            key: const Key('deleted.purge.proceed'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove permanently'),
          ),
        ],
      ),
    );

    if (!(confirmed ?? false) || !mounted) return;

    setState(() {
      _reason = null;
      _busy = true;
    });

    final result = await ref
        .read(deletedRecordActionsProvider)
        .purge(widget.record);

    if (!mounted) return;

    // AF-01 and FR-LC-05: the API names what still refers to it, and that is
    // what the user reads.
    setState(() {
      _busy = false;
      _reason = switch (result) {
        Success<void>() => null,
        Failure<void>(:final message) => message,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final record = widget.record;

    return Card(
      key: Key('deleted.item.${record.id}'),
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Step 1: marked as deleted, in words as well as by being here
            // at all: a state, so a pill, neutral, with the bin for its
            // icon.
            BifrostStatusPill(
              key: Key('deleted.badge.${record.id}'),
              label: 'Deleted ${record.kind.label.toLowerCase()}',
              icon: Icons.delete_outline,
            ),
            const SizedBox(height: BifrostSpace.s8),
            Text(record.label, style: theme.textTheme.titleMedium),
            if (record.amount != null || record.occurredOn != null)
              Wrap(
                spacing: BifrostSpace.s8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (record.amount case final amount?)
                    MoneyText(amount, style: theme.textTheme.bodySmall),
                  if (record.occurredOn case final date?)
                    Text(
                      DateFormat.yMMMd(
                        SupportedLocales.tagOf(
                          ref.watch(preferencesProvider).locale,
                        ),
                      ).format(date),
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            if (record.detail case final detail? when detail.isNotEmpty)
              Text(detail, style: theme.textTheme.bodySmall),

            if (record.isStillReferenced) ...[
              const SizedBox(height: BifrostSpace.s8),
              Text(
                '${record.stillUsedBy} other '
                '${record.stillUsedBy == 1 ? 'record' : 'records'} still '
                'refer to this one.',
                key: Key('deleted.referenced.${record.id}'),
                style: theme.textTheme.bodySmall,
              ),
            ],

            if (_reason case final reason?) ...[
              const SizedBox(height: BifrostSpace.s12),
              // The error's icon in its colour, the words in the text colour.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: BifrostSpace.s20,
                    color: BifrostColors.of(context).error,
                  ),
                  const SizedBox(width: BifrostSpace.s8),
                  Expanded(
                    child: Text(
                      reason,
                      key: Key('deleted.reason.${record.id}'),
                    ),
                  ),
                ],
              ),
            ],

            const SizedBox(height: BifrostSpace.s12),
            // Wraps rather than overflows where both do not fit on a line.
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: BifrostSpace.s8,
                runSpacing: BifrostSpace.s8,
                children: [
                  // Step 2. Ordinary, and needing no ceremony: a restore can
                  // be undone by deleting again.
                  FilledButton.tonal(
                    key: Key('deleted.restore.${record.id}'),
                    onPressed: _busy ? null : () => unawaited(_restore()),
                    child: const Text('Restore'),
                  ),
                  // Step 3. Separate, and destructive.
                  TextButton(
                    key: Key('deleted.purge.${record.id}'),
                    onPressed: _busy ? null : () => unawaited(_purge()),
                    child: Text(
                      'Remove permanently',
                      style: TextStyle(color: theme.colorScheme.error),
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
