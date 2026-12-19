/// The backup reminder as the app shell shows it (FR-CF-13).
///
/// Gathers what [BackupReminderController.shouldRemind] decides on: the
/// stored instants, the mode, the platform and whether the browser keeps the
/// site's storage. Only a signed-in user is reminded, since "Save an archive"
/// opens Privacy, which needs a session.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/time/clock.dart';
import '../../../core/web/storage_safety.dart';
import '../backup_reminder_controller.dart';

/// Whether to remind, and when an archive was last saved.
@immutable
class BackupReminder {
  const BackupReminder({required this.show, this.lastSaved});

  static const hidden = BackupReminder(show: false);

  final bool show;

  /// `null` when no archive was ever saved here.
  final DateTime? lastSaved;
}

final backupReminderProvider =
    AsyncNotifierProvider<BackupReminderNotifier, BackupReminder>(
      BackupReminderNotifier.new,
    );

class BackupReminderNotifier extends AsyncNotifier<BackupReminder> {
  @override
  Future<BackupReminder> build() async {
    final isWeb = ref.watch(isWebProvider);
    final isLocal = ref.watch(
      instanceConfigProvider.select((config) => config.mode == AppMode.local),
    );
    final signedIn = ref.watch(
      sessionProvider.select((session) => session.isAuthenticated),
    );
    if (!signedIn) return BackupReminder.hidden;

    // Only local mode on the web stores anything worth asking about; the
    // browser is not asked elsewhere.
    final onTheWeb = isWeb && isLocal;
    final lastSaved = onTheWeb
        ? await _instant(PreferenceKey.lastArchiveSavedAt)
        : null;
    final snoozedUntil = onTheWeb
        ? await _instant(PreferenceKey.backupReminderSnoozedUntil)
        : null;
    final persistent = onTheWeb && await _persistent();

    return BackupReminder(
      show: BackupReminderController.shouldRemind(
        now: ref.now(),
        lastSaved: lastSaved,
        snoozedUntil: snoozedUntil,
        persistent: persistent,
        isWeb: isWeb,
        isLocal: isLocal,
      ),
      lastSaved: lastSaved,
    );
  }

  /// "Later": hides the reminder now and puts it off for a day.
  Future<void> later() async {
    state = AsyncData(
      BackupReminder(show: false, lastSaved: state.value?.lastSaved),
    );
    final until = BackupReminderController.snoozedUntilFrom(ref.now());
    try {
      await ref
          .read(preferencesStoreProvider)
          .write(
            PreferenceKey.backupReminderSnoozedUntil,
            until.toUtc().toIso8601String(),
          );
    } on Object {
      // Hidden for this run either way; it comes back sooner next time.
    }
  }

  Future<DateTime?> _instant(PreferenceKey key) async {
    try {
      final stored = await ref.read(preferencesStoreProvider).read(key);
      return stored == null ? null : DateTime.tryParse(stored);
    } on Object {
      return null;
    }
  }

  Future<bool> _persistent() async {
    try {
      return await ref.read(storageSafetyProvider).isStoragePersistent();
    } on Object {
      return false;
    }
  }
}
