import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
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
        clock: () => DateTime.utc(2026, 12, 19, 9, 30),
      );

      await saver.save(_archive);

      expect(await preferences.read(PreferenceKey.lastArchiveSavedAt), isNull);
    });
  });
}
