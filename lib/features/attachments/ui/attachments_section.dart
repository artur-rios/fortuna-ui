/// A transaction's attachments, alongside it (UC-35).
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/dialogs.dart';
import '../data/attachment_repository.dart';
import '../state/attachment_providers.dart';

class AttachmentsSection extends ConsumerWidget {
  const AttachmentsSection({
    required this.transactionId,
    this.canAttach = true,
    super.key,
  });

  final String transactionId;

  /// False for a deleted transaction, which is read, not added to.
  final bool canAttach;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final attachments = ref.watch(attachmentsProvider(transactionId));
    final activity = ref.watch(attachmentActivityProvider(transactionId));
    final controller = ref.read(
      attachmentActivityProvider(transactionId).notifier,
    );
    final canAdd = canAttach && !activity.isBusy;

    void add() => unawaited(controller.add());

    return Card(
      key: const Key('attachments'),
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Attachments',
                    style: theme.textTheme.labelMedium,
                  ),
                ),
                if (canAttach)
                  TextButton.icon(
                    key: const Key('attachments.add'),
                    onPressed: canAdd ? add : null,
                    icon: const Icon(Icons.attach_file),
                    label: const Text('Attach a file'),
                  ),
              ],
            ),
            const SizedBox(height: BifrostSpace.s8),
            switch (attachments) {
              AsyncData(:final value) when value.isEmpty => Column(
                key: const Key('attachments.empty'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('No receipts or documents are attached.'),
                  if (canAdd) ...[
                    const SizedBox(height: BifrostSpace.s8),
                    OutlinedButton(
                      key: const Key('attachments.emptyAdd'),
                      onPressed: add,
                      child: const Text('Attach a receipt'),
                    ),
                  ],
                ],
              ),
              AsyncData(:final value) => Column(
                children: [
                  for (final attachment in value)
                    _AttachmentTile(
                      attachment: attachment,
                      busy: activity.isBusy,
                      onDownload: () =>
                          unawaited(controller.download(attachment)),
                      onRemove: () =>
                          unawaited(_confirmRemoval(context, ref, attachment)),
                    ),
                ],
              ),
              AsyncError(:final error) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The error's icon in its colour, the words in the text
                  // colour.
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
                          '$error',
                          key: const Key('attachments.error'),
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    key: const Key('attachments.retry'),
                    onPressed: () =>
                        ref.invalidate(attachmentsProvider(transactionId)),
                    child: const Text('Try again'),
                  ),
                ],
              ),
              _ => const LinearProgressIndicator(
                key: Key('attachments.loading'),
              ),
            },
            ..._activity(context, activity, controller),
          ],
        ),
      ),
    );
  }

  List<Widget> _activity(
    BuildContext context,
    AttachmentActivity activity,
    AttachmentController controller,
  ) {
    // A problem: the error's icon in its colour, the words in the text
    // colour.
    Widget problem(String reason) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.error_outline,
          size: BifrostSpace.s20,
          color: BifrostColors.of(context).error,
        ),
        const SizedBox(width: BifrostSpace.s8),
        Expanded(child: Text(reason, key: const Key('attachments.problem'))),
      ],
    );

    return switch (activity) {
      AttachmentIdle(notice: null) => const [],
      AttachmentIdle(:final notice?) => [
        const SizedBox(height: BifrostSpace.s8),
        Text(notice, key: const Key('attachments.notice')),
      ],
      AttachmentBusy(:final label) => [
        const SizedBox(height: BifrostSpace.s8),
        Row(
          key: const Key('attachments.busy'),
          children: [
            const SizedBox(
              width: BifrostSpace.s16,
              height: BifrostSpace.s16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(child: Text(label)),
          ],
        ),
      ],
      AttachmentRejected(:final reason) || AttachmentProblem(:final reason) => [
        const SizedBox(height: BifrostSpace.s8),
        problem(reason),
      ],
      AttachmentUploadFailed(:final reason) => [
        const SizedBox(height: BifrostSpace.s8),
        problem(reason),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('attachments.uploadRetry'),
            onPressed: () => unawaited(controller.retryUpload()),
            child: const Text('Try again'),
          ),
        ),
      ],
      AttachmentSaveRefused(:final reason) => [
        const SizedBox(height: BifrostSpace.s8),
        problem(reason),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('attachments.saveAgain'),
            onPressed: () => unawaited(controller.saveAgain()),
            child: const Text('Choose another location'),
          ),
        ),
      ],
    };
  }

  Future<void> _confirmRemoval(
    BuildContext context,
    WidgetRef ref,
    Attachment attachment,
  ) async {
    final confirmed = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => BifrostDialogLayout(
        key: const Key('attachments.removeDialog'),
        title: 'Remove ${attachment.fileName}?',
        content: const Text(
          'The file is taken off this transaction. The transaction itself is '
          'not changed.',
        ),
        actions: [
          TextButton(
            key: const Key('attachments.removeCancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            key: const Key('attachments.removeConfirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref
        .read(attachmentActivityProvider(transactionId).notifier)
        .remove(attachment);
  }
}

class _AttachmentTile extends StatelessWidget {
  const _AttachmentTile({
    required this.attachment,
    required this.busy,
    required this.onDownload,
    required this.onRemove,
  });

  final Attachment attachment;
  final bool busy;
  final VoidCallback onDownload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => ListTile(
    key: Key('attachments.item.${attachment.id}'),
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      attachment.contentType.startsWith('image/')
          ? Icons.image_outlined
          : Icons.picture_as_pdf_outlined,
    ),
    // The file's name is data, in the mono style.
    title: Text(attachment.fileName, style: BifrostTextStyles.mono),
    subtitle: Text(sizeLabel(attachment.sizeBytes)),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: Key('attachments.download.${attachment.id}'),
          tooltip: 'Download',
          onPressed: busy ? null : onDownload,
          icon: const Icon(Icons.download_outlined),
        ),
        IconButton(
          key: Key('attachments.remove.${attachment.id}'),
          tooltip: 'Remove',
          onPressed: busy ? null : onRemove,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    ),
  );
}

/// A file size as a reader would say it.
String sizeLabel(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
