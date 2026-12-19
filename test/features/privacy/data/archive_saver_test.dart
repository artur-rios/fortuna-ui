import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';
import 'package:fortuna_ui/features/privacy/data/archive_saver.dart';
import 'package:fortuna_ui/features/privacy/data/personal_export_repository.dart';

/// A saver that answers what the test tells it to.
class AnsweringSaver implements ArchiveSaver {
  AnsweringSaver(this.answer);

  final Result<String> answer;
  int saves = 0;

  @override
  Future<Result<String>> save(PersonalArchive archive) async {
    saves++;
    return answer;
  }
}

final _archive = PersonalArchive(
  bytes: Uint8List.fromList([1, 2, 3]),
  fileName: 'archive.zip',
  contentType: 'application/zip',
);

void main() {
  group('RecordingArchiveSaver', () {
    test(
      'GivenASavedArchive_WhenSaveSucceeds_ThenLastArchiveSavedAtIsWritten',
      () async {
        final preferences = InMemoryPreferencesStore();
        final inner = AnsweringSaver(const Success('/tmp/archive.zip'));
        var recorded = 0;
        final saver = RecordingArchiveSaver(
          inner,
          preferences: preferences,
          browserHoldsData: true,
          // Local time, written back as the same instant in UTC.
          clock: () => DateTime.utc(2026, 12, 19, 9, 30).toLocal(),
          onSaved: () => recorded++,
        );

        final result = await saver.save(_archive);

        expect(result, isA<Success<String>>());
        expect(inner.saves, 1);
        expect(
          await preferences.read(PreferenceKey.lastArchiveSavedAt),
          '2026-12-19T09:30:00.000Z',
        );
        expect(recorded, 1);
      },
    );

    test(
      'GivenACancelledSave_WhenSaveReturns_ThenLastArchiveSavedAtIsUnchanged',
      () async {
        final preferences = InMemoryPreferencesStore();
        await preferences.write(
          PreferenceKey.lastArchiveSavedAt,
          '2026-12-01T08:00:00.000Z',
        );
        var recorded = 0;
        final saver = RecordingArchiveSaver(
          // How the platform saver reports a closed dialog.
          AnsweringSaver(
            const Failure(
              message: 'Nothing was saved.',
              kind: FailureKind.invalidInput,
            ),
          ),
          preferences: preferences,
          browserHoldsData: true,
          clock: () => DateTime.utc(2026, 12, 19, 9, 30),
          onSaved: () => recorded++,
        );

        final result = await saver.save(_archive);

        expect(result, isA<Failure<String>>());
        expect(
          await preferences.read(PreferenceKey.lastArchiveSavedAt),
          '2026-12-01T08:00:00.000Z',
        );
        expect(recorded, 0);
      },
    );

    test('GivenARefusedLocation_WhenSaveReturns_ThenLastArchiveSavedAtIsNotWritten', () async {
      final preferences = InMemoryPreferencesStore();
      final saver = RecordingArchiveSaver(
        AnsweringSaver(
          const Failure(
            message: 'That location could not be written to.',
            kind: FailureKind.forbidden,
          ),
        ),
        preferences: preferences,
        browserHoldsData: true,
        clock: () => DateTime.utc(2026, 12, 19, 9, 30),
      );

      await saver.save(_archive);

      expect(await preferences.read(PreferenceKey.lastArchiveSavedAt), isNull);
    });

    test(
      'GivenConnectedMode_WhenSaveSucceeds_ThenLastArchiveSavedAtIsUnchanged',
      () async {
        // An archive of a server's data says nothing about this browser's.
        final preferences = InMemoryPreferencesStore();
        var recorded = 0;
        final saver = RecordingArchiveSaver(
          AnsweringSaver(const Success('/tmp/archive.zip')),
          preferences: preferences,
          browserHoldsData: false,
          clock: () => DateTime.utc(2026, 12, 19, 9, 30),
          onSaved: () => recorded++,
        );

        final result = await saver.save(_archive);

        expect(result, isA<Success<String>>());
        expect(
          await preferences.read(PreferenceKey.lastArchiveSavedAt),
          isNull,
        );
        expect(recorded, 0);
      },
    );

    test('GivenTheAppsSaver_OnAConnectedInstanceOnTheWeb_WhenSaveSucceeds_ThenLastArchiveSavedAtIsUnchanged', () async {
      final preferences = InMemoryPreferencesStore();
      final container = _appContainer(
        preferences,
        isWeb: true,
        transport: Transport.http,
      );

      await container.read(archiveSaverProvider).save(_archive);

      expect(await preferences.read(PreferenceKey.lastArchiveSavedAt), isNull);
    });

    test('GivenTheAppsSaver_OnANativeLocalInstall_WhenSaveSucceeds_ThenLastArchiveSavedAtIsUnchanged', () async {
      final preferences = InMemoryPreferencesStore();
      final container = _appContainer(
        preferences,
        isWeb: false,
        transport: Transport.ffi,
      );

      await container.read(archiveSaverProvider).save(_archive);

      expect(await preferences.read(PreferenceKey.lastArchiveSavedAt), isNull);
    });

    test('GivenTheAppsSaver_InLocalModeOnTheWeb_WhenSaveSucceeds_ThenLastArchiveSavedAtIsWritten', () async {
      final preferences = InMemoryPreferencesStore();
      final container = _appContainer(
        preferences,
        isWeb: true,
        transport: Transport.ffi,
      );

      await container.read(archiveSaverProvider).save(_archive);

      expect(
        await preferences.read(PreferenceKey.lastArchiveSavedAt),
        '2026-12-19T09:30:00.000Z',
      );
    });
  });
}

/// The app's saver over a platform save that succeeds, in the mode and on
/// the platform given.
ProviderContainer _appContainer(
  PreferencesStore preferences, {
  required bool isWeb,
  required Transport transport,
}) {
  final local = transport == Transport.ffi;
  final container = ProviderContainer(
    overrides: [
      isWebProvider.overrideWithValue(isWeb),
      appConfigProvider.overrideWithValue(
        AppConfig(
          apiBaseUrl: local ? '' : 'https://fortuna.example',
          googleClientId: '',
          transport: transport,
          databasePath: '',
        ),
      ),
      coreLibraryProbeProvider.overrideWithValue(
        FixedCoreLibraryProbe(
          local
              ? CoreLibraryAvailability.available
              : CoreLibraryAvailability.absent,
        ),
      ),
      preferencesStoreProvider.overrideWithValue(preferences),
      clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 19, 9, 30)),
      platformArchiveSaverProvider.overrideWithValue(
        AnsweringSaver(const Success('/tmp/archive.zip')),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}
