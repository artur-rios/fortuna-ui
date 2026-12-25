/// Settings → This device → Conflicts (UC-59, FR-SY-12, FR-SY-13): the
/// changes the server refused, oldest first, each with what it was, when it
/// was made and the server's reason, and its Redo and Discard.
///
/// Redo needs the server (AF-02): offline, or before the server has
/// confirmed the copy's account, it is not offered and the screen says why.
/// Discard asks first (AF-03).
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../preferences/state/preferences_controller.dart';
import '../domain/change_description.dart';
import '../domain/replica.dart';
import '../state/conflicts_controller.dart';
import 'local_copy_texts.dart';

class ConflictsScreen extends ConsumerStatefulWidget {
  const ConflictsScreen({super.key});

  @override
  ConsumerState<ConflictsScreen> createState() => _ConflictsScreenState();
}

class _ConflictsScreenState extends ConsumerState<ConflictsScreen> {
  /// A Redo or a Discard is running: the actions wait for it.
  bool _working = false;

  /// What the last action had to say.
  String? _message;

  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _working = true;
      _message = null;
    });
    final message = await action();
    if (!mounted) return;
    setState(() {
      _working = false;
      _message = message;
    });
  }

  void _redo(ReplicaConflict conflict) => unawaited(
    _run(() => ref.read(conflictsProvider.notifier).redo(conflict)),
  );

  Future<void> _discard(ReplicaConflict conflict) async {
    final confirmed = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (context) => BifrostDialogLayout(
        key: const Key('localCopy.discardDialog'),
        title: discardQuestionTitle,
        content: const Text(discardQuestionText),
        actions: [
          TextButton(
            key: const Key('localCopy.discardCancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text(cancelLabel),
          ),
          FilledButton(
            key: const Key('localCopy.discardConfirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(discardLabel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() => ref.read(conflictsProvider.notifier).discard(conflict.id));
  }

  @override
  Widget build(BuildContext context) {
    final conflicts = ref.watch(conflictsProvider);
    final online = redoAvailable(
      ref.watch(sessionProvider),
      ref.watch(instanceConfigProvider),
    );
    final message = _message;
    final dates = DateFormat.yMMMd(
      SupportedLocales.tagOf(ref.watch(preferencesProvider).locale),
    ).add_Hm();

    final Widget body;
    if (conflicts.hasValue) {
      final list = conflicts.requireValue;
      final listed = {for (final c in list) c.entry.sequence};
      body = ListView(
        padding: EdgeInsets.symmetric(
          horizontal: context.bifrostPageInset,
          vertical: BifrostSpace.s16,
        ),
        children: [
          if (message != null) ...[
            // The error's icon beside the words, in the text colour.
            Semantics(
              liveRegion: true,
              child: Row(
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
                      message,
                      key: const Key('localCopy.conflictsMessage'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: BifrostSpace.s16),
          ],
          if (list.isEmpty)
            const BifrostEmptyState(
              key: Key('localCopy.noConflicts'),
              icon: Icons.check_circle_outline,
              title: noConflictsText,
            )
          else ...[
            if (!online) ...[
              const Text(
                redoNeedsConnection,
                key: Key('localCopy.redoNeedsConnection'),
              ),
              const SizedBox(height: BifrostSpace.s16),
            ],
            for (final conflict in list)
              _ConflictCard(
                conflict: conflict,
                made: _made(conflict.entry.madeAt, dates),
                // A dependsOn no longer listed is satisfied: the core's
                // "depends on a refused change" would no longer be so.
                reason: switch (conflict.dependsOn) {
                  final int on when !listed.contains(on) =>
                    dependedOnChangeGoneText,
                  _ => conflict.message,
                },
                onRedo: online && !_working ? () => _redo(conflict) : null,
                onDiscard: _working
                    ? null
                    : () => unawaited(_discard(conflict)),
              ),
          ],
        ],
      );
    } else if (conflicts.hasError) {
      body = BifrostErrorState(
        key: const Key('localCopy.conflictsUnavailable'),
        title: '${conflicts.error}',
        action: FilledButton(
          key: const Key('localCopy.conflictsRetry'),
          onPressed: () => ref.invalidate(conflictsProvider),
          child: const Text(tryAgainLabel),
        ),
      );
    } else {
      body = const Center(child: CircularProgressIndicator());
    }

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(title: const Text(conflictsTitle)),
      ),
      body: body,
    );
  }

  /// When the change was made, in the reader's time; the core's text when
  /// it isn't a time.
  static String _made(String madeAt, DateFormat dates) {
    final at = DateTime.tryParse(madeAt);
    return conflictMadeText(at == null ? madeAt : dates.format(at.toLocal()));
  }
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({
    required this.conflict,
    required this.made,
    required this.reason,
    required this.onRedo,
    required this.onDiscard,
  });

  final ReplicaConflict conflict;
  final String made;

  /// The server's reason, or why nothing holds the change back any more.
  final String reason;
  final VoidCallback? onRedo;
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = conflict.entry;
    return Card(
      key: Key('localCopy.conflict.${conflict.id}'),
      margin: const EdgeInsets.only(bottom: BifrostSpace.s12),
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              describeChange(entry.method, entry.route),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: BifrostSpace.s4),
            Text(made, style: theme.textTheme.bodySmall),
            const SizedBox(height: BifrostSpace.s8),
            Text(reason, key: Key('localCopy.conflict.${conflict.id}.reason')),
            const SizedBox(height: BifrostSpace.s8),
            Wrap(
              spacing: BifrostSpace.s8,
              children: [
                FilledButton(
                  key: Key('localCopy.redo.${conflict.id}'),
                  onPressed: onRedo,
                  child: const Text(redoLabel),
                ),
                OutlinedButton(
                  key: Key('localCopy.discard.${conflict.id}'),
                  onPressed: onDiscard,
                  child: const Text(discardLabel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
