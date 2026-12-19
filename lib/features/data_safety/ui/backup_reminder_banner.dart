/// The reminder to save an archive, over every screen (FR-CF-13).
///
/// In local mode on the web the data is only in this browser, and an
/// archive is the user's one copy elsewhere. When one is due (see
/// [BackupReminderController]) the app shell says so above whichever screen
/// is shown, under the core's problems, with a way to save one and a way to
/// put it off for a day.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../preferences/state/preferences_controller.dart';
import '../backup_reminder_controller.dart';
import '../state/backup_reminder_state.dart';

/// Shows [child], with the backup reminder above it while one is due.
class BackupReminderBanner extends ConsumerWidget {
  const BackupReminderBanner({
    required this.child,
    required this.onSaveArchive,
    super.key,
  });

  /// The application's screens.
  final Widget child;

  /// Opens Privacy, where an archive is saved.
  final VoidCallback onSaveArchive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reminder = ref.watch(backupReminderProvider).value;
    final shown = reminder != null && reminder.show;

    return Column(
      children: [
        if (shown)
          _Banner(
            lastSaved: reminder.lastSaved,
            onSaveArchive: onSaveArchive,
            onLater: () =>
                unawaited(ref.read(backupReminderProvider.notifier).later()),
          ),
        Expanded(
          // Keyed so the screens keep their state as the banner comes and
          // goes.
          key: const ValueKey('backup.reminder.child'),
          child: MediaQuery.removePadding(
            context: context,
            // The banner takes the top inset.
            removeTop: shown,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _Banner extends ConsumerWidget {
  const _Banner({
    required this.lastSaved,
    required this.onSaveArchive,
    required this.onLater,
  });

  final DateTime? lastSaved;
  final VoidCallback onSaveArchive;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final dates = DateFormat.yMMMd(
      SupportedLocales.tagOf(ref.watch(preferencesProvider).locale),
    );
    final saved = lastSaved;
    // An instant in UTC; the day is the reader's.
    final when = saved == null ? 'never' : dates.format(saved.toLocal());

    return Material(
      color: scheme.secondaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            children: [
              Icon(
                Icons.backup_outlined,
                size: 20,
                color: scheme.onSecondaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Your data is only in this browser. Last archive saved: '
                  '$when.',
                  key: const Key('backup.reminder'),
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const Key('backup.later'),
                onPressed: onLater,
                child: const Text('Later'),
              ),
              TextButton(
                key: const Key('backup.save'),
                onPressed: onSaveArchive,
                child: const Text('Save an archive'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
