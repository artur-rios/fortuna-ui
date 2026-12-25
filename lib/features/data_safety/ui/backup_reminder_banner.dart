/// The reminder to save an archive, over every screen (FR-CF-13).
///
/// In local mode on the web the data is only in this browser, and an
/// archive is the user's one copy elsewhere. When one is due (see
/// [BackupReminderController]) the app shell says so above whichever screen
/// is shown, under the core's problems, with a way to save one and a way to
/// put it off for a day.
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../../shared/widgets/band_inset.dart';
import '../../preferences/state/preferences_controller.dart';
import '../backup_reminder_controller.dart';
import '../state/backup_reminder_state.dart';

/// Shows [child], with the backup reminder above it while one is due.
///
/// The reminder is decided again when the app comes back to the front and
/// every hour, so a tab or an installed app left open for days still shows
/// it once it is due, and once "Later" has run out.
class BackupReminderBanner extends ConsumerStatefulWidget {
  const BackupReminderBanner({
    required this.child,
    required this.onSaveArchive,
    super.key,
  });

  /// How often the reminder is decided again while the app stays open.
  static const recheckEvery = Duration(hours: 1);

  /// The application's screens.
  final Widget child;

  /// Opens Privacy, where an archive is saved.
  final VoidCallback onSaveArchive;

  @override
  ConsumerState<BackupReminderBanner> createState() =>
      _BackupReminderBannerState();
}

class _BackupReminderBannerState extends ConsumerState<BackupReminderBanner> {
  late final AppLifecycleListener _lifecycle;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    // On the web, Flutter reports a tab coming back into view as a resume.
    _lifecycle = AppLifecycleListener(onResume: _recheck);
    _timer = Timer.periodic(
      BackupReminderBanner.recheckEvery,
      (_) => _recheck(),
    );
  }

  /// Decides again, by the application's clock, from what is stored now.
  void _recheck() {
    if (mounted) ref.invalidate(backupReminderProvider);
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reminder = ref.watch(backupReminderProvider).value;
    final shown = reminder != null && reminder.show;

    return Column(
      children: [
        if (shown)
          _Banner(
            lastSaved: reminder.lastSaved,
            onSaveArchive: widget.onSaveArchive,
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
            // A semantics container of its own: a route blocks the semantics
            // of what was painted before it in its container, which would
            // otherwise take the banner above out of the semantics tree.
            child: Semantics(container: true, child: widget.child),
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
    final colors = BifrostColors.of(context);
    final dates = DateFormat.yMMMd(
      SupportedLocales.tagOf(ref.watch(preferencesProvider).locale),
    );
    final saved = lastSaved;
    // An instant in UTC; the day is the reader's.
    final when = saved == null ? 'never' : dates.format(saved.toLocal());

    return Material(
      // A reminder, not a fault: the text colour on the container tone, with
      // the backup icon beside the words.
      color: colors.container,
      child: SafeArea(
        bottom: false,
        child: Padding(
          // From the shell's edge: the page's inset on a phone, where the
          // panels start from the wide layout up.
          padding: EdgeInsets.fromLTRB(
            bandInset(context),
            BifrostSpace.s12,
            BifrostSpace.s8,
            BifrostSpace.s4,
          ),
          // The buttons go under the text, so a narrow phone does not
          // squeeze it.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: BifrostSpace.s8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.backup_outlined,
                      size: BifrostSpace.s20,
                      color: colors.text,
                    ),
                    const SizedBox(width: BifrostSpace.s12),
                    Expanded(
                      child: Text(
                        'Your data is only in this browser. Last archive '
                        'saved: $when.',
                        key: const Key('backup.reminder'),
                        style: TextStyle(color: colors.text),
                      ),
                    ),
                  ],
                ),
              ),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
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
            ],
          ),
        ),
      ),
    );
  }
}
