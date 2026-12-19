/// When to remind a web user to save an archive (FR-CF-13).
///
/// In local mode on the web the data lives only in this browser, which can
/// clear it: the reminder asks for an archive often enough that little is lost
/// if it does. Storage the browser has promised to keep is reminded about
/// weekly; storage it may clear, every three days.
///
/// Pure: the time, the stored instants, the platform and the mode are all
/// inputs, so the rule is tested without a browser or a clock.
library;

abstract final class BackupReminderController {
  /// How long an archive is fresh enough when the browser keeps the storage.
  static const persistentInterval = Duration(days: 7);

  /// How long an archive is fresh enough when the browser may clear it.
  static const notPersistentInterval = Duration(days: 3);

  /// How long "Later" puts the reminder off.
  static const snooze = Duration(days: 1);

  /// Whether to remind the user now.
  ///
  /// Only local mode on the web ([isWeb] and [isLocal]) is reminded: anywhere
  /// else the data is not held by a browser. Then only once [now] is not
  /// before [snoozedUntil], and only when no archive was ever saved or the
  /// last one ([lastSaved]) is older than the interval [persistent] chooses.
  static bool shouldRemind({
    required DateTime now,
    required bool persistent,
    required bool isWeb,
    required bool isLocal,
    DateTime? lastSaved,
    DateTime? snoozedUntil,
  }) {
    if (!isWeb || !isLocal) return false;
    if (snoozedUntil != null && now.isBefore(snoozedUntil)) return false;
    if (lastSaved == null) return true;

    final interval = persistent ? persistentInterval : notPersistentInterval;
    return now.difference(lastSaved) > interval;
  }

  /// When the reminder comes back after "Later" is selected at [now].
  static DateTime snoozedUntilFrom(DateTime now) => now.add(snooze);
}
