import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/features/data_safety/backup_reminder_controller.dart';

void main() {
  final now = DateTime.utc(2026, 12, 19, 12);

  bool check({
    DateTime? lastSaved,
    DateTime? snoozedUntil,
    bool persistent = true,
    bool isWeb = true,
    bool isLocal = true,
  }) => BackupReminderController.shouldRemind(
    now: now,
    lastSaved: lastSaved,
    snoozedUntil: snoozedUntil,
    persistent: persistent,
    isWeb: isWeb,
    isLocal: isLocal,
  );

  group('BackupReminderController.shouldRemind', () {
    test('GivenNoArchiveEver_WhenChecked_ThenItReminds', () {
      expect(check(), isTrue);
      expect(check(persistent: false), isTrue);
    });

    test(
      'GivenAnArchive6DaysAgo_AndPersistentStorage_WhenChecked_ThenNoReminder',
      () {
        expect(
          check(lastSaved: now.subtract(const Duration(days: 6))),
          isFalse,
        );
      },
    );

    test(
      'GivenAnArchive8DaysAgo_AndPersistentStorage_WhenChecked_ThenItReminds',
      () {
        expect(check(lastSaved: now.subtract(const Duration(days: 8))), isTrue);
      },
    );

    test('GivenAnArchive4DaysAgo_AndStorageNotPersistent_WhenChecked_ThenItReminds', () {
      expect(
        check(
          lastSaved: now.subtract(const Duration(days: 4)),
          persistent: false,
        ),
        isTrue,
      );
    });

    test('GivenAnArchive2DaysAgo_AndStorageNotPersistent_WhenChecked_ThenNoReminder', () {
      expect(
        check(
          lastSaved: now.subtract(const Duration(days: 2)),
          persistent: false,
        ),
        isFalse,
      );
    });

    test('GivenLaterSelected_WhenCheckedWithinADay_ThenNoReminder', () {
      final selectedAt = now.subtract(const Duration(hours: 23));
      final snoozedUntil = BackupReminderController.snoozedUntilFrom(
        selectedAt,
      );

      expect(snoozedUntil, selectedAt.add(const Duration(days: 1)));
      expect(check(snoozedUntil: snoozedUntil), isFalse);
    });

    test('GivenLaterSelected_WhenCheckedADayLater_ThenItReminds', () {
      final selectedAt = now.subtract(const Duration(days: 1));

      expect(
        check(
          snoozedUntil: BackupReminderController.snoozedUntilFrom(selectedAt),
        ),
        isTrue,
      );
    });

    test('GivenConnectedMode_WhenChecked_ThenNoReminder', () {
      expect(check(isLocal: false), isFalse);
      expect(check(isLocal: false, persistent: false), isFalse);
    });

    test('GivenANativeLocalInstall_WhenChecked_ThenNoReminder', () {
      expect(check(isWeb: false), isFalse);
      expect(check(isWeb: false, persistent: false), isFalse);
    });
  });
}
