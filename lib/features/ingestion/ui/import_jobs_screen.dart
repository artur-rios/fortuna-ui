/// Import and synchronization jobs (UC-33).
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/network/offline_capabilities.dart';
import '../../../shared/widgets/offline_unavailable.dart';
import '../../../shared/widgets/page_bar.dart';
import '../../preferences/state/preferences_controller.dart';
import '../../session/ui/sign_out_action.dart';
import '../data/import_job_repository.dart';
import '../state/import_job_providers.dart';

class ImportJobsScreen extends ConsumerWidget {
  const ImportJobsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(importJobsProvider);

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(
          title: const Text('Imports'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh',
              onPressed: () => ref.invalidate(importJobsProvider),
            ),
            const SignOutAction(),
          ],
        ),
      ),
      // A bar under the list, as in the transaction grid, once there is a
      // page to step through.
      bottomNavigationBar: switch (jobs) {
        AsyncData(:final value) when !value.isEmpty => PageBar(
          page: value,
          keyPrefix: 'jobs',
          singular: 'job',
          plural: 'jobs',
          onGoTo: ref.read(importJobsPageProvider.notifier).goToPage,
        ),
        _ => null,
      },
      body: jobs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _Failed(
          message: error is JobsUnavailable
              ? error.message
              : 'The imports could not be loaded.',
          onRetry: () => ref.invalidate(importJobsProvider),
        ),
        data: (page) => page.isEmpty
            ? const _Empty()
            : ListView.separated(
                padding: EdgeInsets.symmetric(
                  horizontal: context.bifrostPageInset,
                  vertical: BifrostSpace.s16,
                ),
                itemCount: page.items.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: BifrostSpace.s12),
                itemBuilder: (context, index) =>
                    _JobCard(job: page.items[index]),
              ),
      ),
    );
  }
}

class _JobCard extends ConsumerWidget {
  const _JobCard({required this.job});

  final ImportJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final locale = SupportedLocales.tagOf(
      ref.watch(preferencesProvider).locale,
    );
    final retryUnavailable = ref.watch(
      offlineUnavailableProvider(OfflineFeature.importRetry),
    );
    // The API reports an instant in UTC; the reader's day and hour are local.
    final started = DateFormat.yMMMd(locale)
        .add_Hm()
        .format(job.startedAt.toLocal());

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The state at the start and the time at the end, or the time
            // on a line of its own under the state where the two do not fit.
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: BifrostSpace.s8,
                runSpacing: BifrostSpace.s8,
                children: [
                  _StateChip(state: job.state),
                  Text(started, style: theme.textTheme.bodySmall),
                ],
              ),
            ),

            // AF-05. The API supplies no progress figure and no row total, so
            // there is nothing to compute a percentage from — an indeterminate
            // bar and the count of rows read so far, never a fabricated one.
            if (!job.isFinished) ...[
              const SizedBox(height: BifrostSpace.s12),
              const LinearProgressIndicator(),
              const SizedBox(height: BifrostSpace.s8),
              Text(
                job.processed == 0
                    ? 'Starting…'
                    : '${job.processed} rows read so far',
                style: theme.textTheme.bodySmall,
              ),
            ],

            if (job.isFinished) ...[
              const SizedBox(height: BifrostSpace.s12),
              _Outcomes(job: job),
              const SizedBox(height: BifrostSpace.s8),
              // UC-34 step 1: the records behind those counts, reached from
              // the job that produced them. A link on the card's text edge.
              BifrostLinkButton(
                key: Key('jobs.records.${job.id}'),
                icon: const Icon(Icons.list_alt_outlined),
                label: const Text('Review the records'),
                onPressed: () => context.go(Routes.importRecordsOf(job.id)),
              ),
            ],

            // AF-01. The failure and its reason, then a retry — or, offline,
            // why there is none.
            if (job.state == JobState.failed) ...[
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
                    child: Text(job.failureReason ?? 'The import failed.'),
                  ),
                ],
              ),
              const SizedBox(height: BifrostSpace.s12),
              if (retryUnavailable != null)
                OfflineUnavailableLine(reason: retryUnavailable)
              else
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    onPressed: () => _retry(context, ref),
                    child: const Text('Retry this import'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _retry(BuildContext context, WidgetRef ref) async {
    final failure = await ref.read(importJobActionsProvider).retry(job.id);
    if (failure == null || !context.mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(failure.message)));
  }
}

/// `AF-02`. The three outcomes are shown separately and always — a partial
/// import is never collapsed into a plain success or a plain failure, because
/// one malformed line in a 400-row statement must not read as either.
class _Outcomes extends StatelessWidget {
  const _Outcomes({required this.job});

  final ImportJob job;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BifrostColors.of(context);
    // A count with nothing to flag reads in the secondary text colour.
    final muted = colors.muted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: BifrostSpace.s16,
          runSpacing: BifrostSpace.s8,
          children: [
            _Count(
              label: 'imported',
              value: job.imported,
              colour: job.imported > 0 ? colors.success : muted,
            ),
            _Count(
              label: 'skipped as duplicates',
              value: job.duplicates,
              colour: muted,
            ),
            _Count(
              label: 'rejected',
              value: job.rejected,
              colour: job.rejected > 0 ? colors.error : muted,
            ),
          ],
        ),
        if (job.isPartial) ...[
          const SizedBox(height: BifrostSpace.s8),
          Text(
            'Some rows landed and some did not. The rows that failed did not '
            'stop the others.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({
    required this.label,
    required this.value,
    required this.colour,
  });

  final String label;
  final int value;
  final Color colour;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        '$value',
        style: Theme.of(context).textTheme.titleMedium?.copyWith(color: colour),
      ),
      const SizedBox(width: BifrostSpace.s4),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

/// A state by shape and word, not colour alone (`NFR-17`).
class _StateChip extends StatelessWidget {
  const _StateChip({required this.state});

  final JobState state;

  @override
  Widget build(BuildContext context) {
    final (icon, label, tone) = switch (state) {
      JobState.pending => (Icons.schedule, 'Queued', BifrostTone.neutral),
      JobState.running => (Icons.sync, 'Running', BifrostTone.info),
      JobState.completed => (
        Icons.check_circle_outline,
        'Finished',
        BifrostTone.success,
      ),
      JobState.failed => (Icons.error_outline, 'Failed', BifrostTone.error),
      JobState.unknown => (Icons.help_outline, 'Unknown', BifrostTone.neutral),
    };

    return BifrostStatusPill(label: label, tone: tone, icon: icon);
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => const BifrostEmptyState(
    icon: Icons.inbox_outlined,
    title: 'No imports yet',
    message:
        'Imports and bank synchronizations appear here while they run, '
        'and stay afterwards so you can see what they did.',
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
