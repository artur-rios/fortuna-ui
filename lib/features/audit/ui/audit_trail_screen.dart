/// The audit trail (UC-41).
library;

import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../../core/time/clock.dart';
import '../../../shared/widgets/page_bar.dart';
import '../../preferences/state/preferences_controller.dart';
import '../../session/ui/sign_out_action.dart';
import '../data/audit_repository.dart';
import '../state/audit_providers.dart';

class AuditTrailScreen extends ConsumerWidget {
  const AuditTrailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(auditEntriesProvider);

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(
          title: const Text('Audit trail'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh',
              onPressed: () => ref.invalidate(auditEntriesProvider),
            ),
            const SignOutAction(),
          ],
        ),
      ),
      // A bar rather than the last row of the list, as in the transaction
      // grid, and only once there is a page to step through.
      bottomNavigationBar: switch (entries) {
        AsyncData(:final value) when !value.isEmpty => PageBar(
          page: value,
          keyPrefix: 'audit',
          singular: 'entry',
          plural: 'entries',
          onGoTo: ref.read(auditFilterProvider.notifier).goToPage,
        ),
        _ => null,
      },
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Filters(),
          const Divider(height: 1),
          Expanded(
            child: entries.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => _Failed(
                message: error is AuditUnavailable
                    ? error.message
                    : 'The audit trail could not be read.',
                onRetry: () => ref.invalidate(auditEntriesProvider),
              ),
              data: (page) => page.isEmpty
                  ? const _Empty()
                  // The keyline: the list on the page's inset and its rows
                  // none of their own, so each starts under the title.
                  : ListView.separated(
                      padding: EdgeInsets.symmetric(
                        horizontal: context.bifrostPageInset,
                        vertical: BifrostSpace.s8,
                      ),
                      itemCount: page.items.length,
                      separatorBuilder: (context, index) =>
                          const Divider(height: 1),
                      itemBuilder: (context, index) =>
                          _EntryTile(entry: page.items[index]),
                    ),
            ),
          ),
          const _AppendOnlyNotice(),
        ],
      ),
    );
  }
}

/// A filter's widest: half a form's.
const double _filterMax = BifrostSizes.formMax / 2;

class _Filters extends ConsumerWidget {
  const _Filters();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(auditFilterProvider);
    final controller = ref.read(auditFilterProvider.notifier);
    final locale = SupportedLocales.tagOf(
      ref.watch(preferencesProvider).locale,
    );
    final dates = DateFormat.yMMMd(locale);

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: context.bifrostPageInset,
        vertical: BifrostSpace.s16,
      ),
      // They wrap rather than overflow, and at a phone's width the period and
      // the action share a row.
      child: LayoutBuilder(
        builder: (context, constraints) => Wrap(
          spacing: BifrostSpace.s8,
          runSpacing: BifrostSpace.s8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.date_range, size: 18),
              label: Text(
                filter.from == null && filter.to == null
                    ? 'Any period'
                    : '${filter.from == null ? '…' : dates.format(filter.from!)}'
                          ' – '
                          '${filter.to == null ? '…' : dates.format(filter.to!)}',
              ),
              onPressed: () async {
                final range = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2000),
                  lastDate: ref.now(),
                );
                if (range == null) return;
                controller.setPeriod(from: range.start, to: range.end);
              },
            ),
            DropdownMenu<String?>(
              width: math.min(
                _filterMax,
                (constraints.maxWidth - BifrostSpace.s8) / 2,
              ),
              initialSelection: filter.operation,
              label: const Text('Action'),
              dropdownMenuEntries: const [
                DropdownMenuEntry<String?>(value: null, label: 'Any action'),
                DropdownMenuEntry<String?>(value: 'Create', label: 'Created'),
                DropdownMenuEntry<String?>(value: 'Update', label: 'Updated'),
                DropdownMenuEntry<String?>(value: 'Delete', label: 'Deleted'),
                DropdownMenuEntry<String?>(value: 'Import', label: 'Imported'),
                DropdownMenuEntry<String?>(value: 'Export', label: 'Exported'),
              ],
              onSelected: controller.setOperation,
            ),
            if (!filter.isEmpty)
              TextButton(
                onPressed: controller.clear,
                child: const Text('Clear filters'),
              ),
          ],
        ),
      ),
    );
  }
}

class _EntryTile extends ConsumerWidget {
  const _EntryTile({required this.entry});

  final AuditEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final locale = SupportedLocales.tagOf(
      ref.watch(preferencesProvider).locale,
    );
    // The API reports an instant in UTC; the reader's day and hour are local.
    final when = DateFormat.yMMMd(locale)
        .add_Hm()
        .format(entry.occurredAt.toLocal());

    final colors = BifrostColors.of(context);
    // The result by the shape of its icon, in its tone's colour.
    final (icon, colour) = switch (entry.result) {
      AuditResult.succeeded => (Icons.check_circle_outline, colors.success),
      AuditResult.refused => (Icons.block_outlined, colors.error),
      AuditResult.unknown => (Icons.help_outline, colors.muted),
    };

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: colour, size: BifrostSpace.s20),
      title: Text('${entry.operation} · ${entry.entityType}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(when),
          // The refusal's reason: the error's icon in its colour, the words
          // in the text colour.
          if (entry.reason case final String reason)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: BifrostSpace.s16,
                  color: colors.error,
                ),
                const SizedBox(width: BifrostSpace.s8),
                Expanded(
                  child: Text(reason, style: TextStyle(color: colors.text)),
                ),
              ],
            ),
          // AF-04. The record may be long gone, so the identifier is shown as
          // a reference rather than as a link that would imply it can be
          // opened. The entry still says exactly what it recorded. The
          // identifier is data, in the mono style.
          if (entry.entityId case final String id)
            Text.rich(
              TextSpan(
                text: 'Record ',
                children: [TextSpan(text: id, style: BifrostTextStyles.mono)],
              ),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
        ],
      ),
      isThreeLine: entry.reason != null || entry.entityId != null,
    );
  }
}

/// `AF-03`. Nothing here can be edited or deleted, and rather than leaving the
/// absence of those controls to be inferred, the reason is stated.
class _AppendOnlyNotice extends StatelessWidget {
  const _AppendOnlyNotice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BifrostColors.of(context);

    // A band in the neutral tone across the page, its words on the page's
    // inset: the icon and the words in the text colour, on the container.
    return ColoredBox(
      color: colors.container,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.bifrostPageInset,
          vertical: BifrostSpace.s12,
        ),
        child: Row(
          children: [
            Icon(
              Icons.lock_outline,
              size: BifrostSpace.s20,
              color: colors.text,
            ),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(
              child: Text(
                'The audit trail is append-only. Entries cannot be changed or '
                'removed, including by you — a trail that can be pruned is '
                'not one.',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends ConsumerWidget {
  const _Empty();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filtered = !ref.watch(auditFilterProvider).isEmpty;

    return BifrostEmptyState(
      icon: Icons.history,
      title: filtered ? 'Nothing in that period' : 'Nothing recorded yet',
      message: filtered
          ? 'No entries match the filters you have set.'
          : 'Significant actions on your records appear here as they '
                'happen.',
      action: filtered
          ? FilledButton(
              onPressed: ref.read(auditFilterProvider.notifier).clear,
              child: const Text('Clear filters'),
            )
          : null,
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) =>
      BifrostErrorState(title: message, onRetry: onRetry, retryLabel: 'Retry');
}
