/// Preference storage (IR-07, FR-PS-09).
///
/// Presentation choices only — theme, locale, display currency, and the
/// self-hosted instance address. **Never a token and never a credential**;
/// those belong in secure storage, and the separation is the point of having
/// two stores rather than one.
library;

import 'package:shared_preferences/shared_preferences.dart';

/// Reads and writes the user's non-sensitive preferences.
abstract interface class PreferencesStore {
  Future<String?> read(PreferenceKey key);
  Future<void> write(PreferenceKey key, String value);
  Future<void> remove(PreferenceKey key);
}

/// The preferences this application stores. An enum rather than free strings so
/// that a token cannot be smuggled in under an ad-hoc key.
enum PreferenceKey {
  themeMode('fortuna.preference.themeMode'),
  locale('fortuna.preference.locale'),
  displayCurrency('fortuna.preference.displayCurrency'),
  instanceAddress('fortuna.preference.instanceAddress'),

  /// The mode the user chose on this installation: `local` when they chose to
  /// keep their data on the device (`FR-CF-11`). Absent otherwise.
  instanceMode('fortuna.preference.instanceMode'),

  /// The spreadsheet view's filters, sort and page (`UC-25`, `FR-TB-05`).
  ///
  /// A presentation choice — which slice of their own records the user is
  /// looking at — and so at home here. It carries ids and dates, never an
  /// amount the API holds and never a credential.
  transactionsView('fortuna.preference.transactionsView'),

  /// When an archive was last saved on this installation, as an ISO-8601 UTC
  /// instant (`FR-CF-13`). What the backup reminder counts from.
  lastArchiveSavedAt('fortuna.preference.lastArchiveSavedAt'),

  /// Until when the user put the backup reminder off ("Later"), as an
  /// ISO-8601 UTC instant.
  backupReminderSnoozedUntil('fortuna.preference.backupReminderSnoozedUntil'),

  /// The server subject whose question about this device's own data has been
  /// answered here (`FR-BL-15`): its local data was moved up to that account,
  /// saved as an archive before joining it, or left for an empty server. The
  /// question is asked once per subject. An opaque reference, never a
  /// credential.
  localDataSettledFor('fortuna.preference.localDataSettledFor');

  const PreferenceKey(this.storageKey);

  final String storageKey;
}

/// The platform-backed implementation.
class SharedPreferencesStore implements PreferencesStore {
  SharedPreferencesStore(this._preferences);

  /// Opens the platform store. Called once, during start-up.
  static Future<SharedPreferencesStore> open() async =>
      SharedPreferencesStore(await SharedPreferences.getInstance());

  final SharedPreferences _preferences;

  @override
  Future<String?> read(PreferenceKey key) async =>
      _preferences.getString(key.storageKey);

  @override
  Future<void> write(PreferenceKey key, String value) async {
    await _preferences.setString(key.storageKey, value);
  }

  @override
  Future<void> remove(PreferenceKey key) async {
    await _preferences.remove(key.storageKey);
  }
}

/// An in-memory [PreferencesStore] for tests.
class InMemoryPreferencesStore implements PreferencesStore {
  final Map<PreferenceKey, String> _values = {};

  @override
  Future<String?> read(PreferenceKey key) async => _values[key];

  @override
  Future<void> write(PreferenceKey key, String value) async =>
      _values[key] = value;

  @override
  Future<void> remove(PreferenceKey key) async => _values.remove(key);
}
