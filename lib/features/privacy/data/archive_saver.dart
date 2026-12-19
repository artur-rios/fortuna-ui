/// Saving an archive through the platform (UC-43 step 4).
///
/// Behind an interface for the usual reason — a test should not open a real
/// save dialog — but also because `AF-03` needs the refusal to be a value.
/// A save the platform declined is not a failure of the export: the archive is
/// still there, still retrievable, and the only thing that went wrong is where
/// the user pointed it.
library;

import 'package:file_saver/file_saver.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/time/clock.dart';
import '../../../core/web/storage_safety.dart';
import '../../data_safety/state/backup_reminder_state.dart';
import 'personal_export_repository.dart';

abstract interface class ArchiveSaver {
  /// Saves [archive], returning where it went.
  Future<Result<String>> save(PersonalArchive archive);
}

class PlatformArchiveSaver implements ArchiveSaver {
  const PlatformArchiveSaver();

  @override
  Future<Result<String>> save(PersonalArchive archive) async {
    try {
      final path = await FileSaver.instance.saveAs(
        name: _stem(archive.fileName),
        bytes: archive.bytes,
        fileExtension: _extension(archive.fileName),
        mimeType: MimeType.zip,
      );

      // A null path is the user closing the dialog. Not an error, and not a
      // save either — the caller offers the save again rather than claiming
      // one happened.
      if (path == null || path.isEmpty) {
        return const Failure(
          message: 'Nothing was saved.',
          kind: FailureKind.invalidInput,
        );
      }

      return Success(path);
    } on Object catch (error) {
      // AF-03: the platform refused the location. The archive is untouched.
      return Failure(
        message: 'That location could not be written to ($error).',
        kind: FailureKind.forbidden,
      );
    }
  }

  static String _stem(String fileName) {
    final dot = fileName.lastIndexOf('.');
    return dot <= 0 ? fileName : fileName.substring(0, dot);
  }

  static String _extension(String fileName) {
    final dot = fileName.lastIndexOf('.');
    return dot <= 0 || dot == fileName.length - 1
        ? 'zip'
        : fileName.substring(dot + 1);
  }
}

/// Remembers when an archive was saved, for the backup reminder
/// (`FR-CF-13`).
///
/// Only a save counts: a closed dialog or a refused location is a [Failure]
/// from the saver it wraps, and leaves the last save's instant as it was.
/// And only in local mode on the web: an archive of a server's data, or of a
/// native installation's, must not quiet the browser's reminder.
class RecordingArchiveSaver implements ArchiveSaver {
  RecordingArchiveSaver(
    this._inner, {
    required this._preferences,
    required this._browserHoldsData,
    required this._clock,
    this._onSaved,
  });

  final ArchiveSaver _inner;
  final PreferencesStore _preferences;

  /// Whether the data is this browser's (local mode on the web). Anywhere
  /// else an archive says nothing about what the reminder guards.
  final bool _browserHoldsData;
  final Clock _clock;
  final void Function()? _onSaved;

  @override
  Future<Result<String>> save(PersonalArchive archive) async {
    final saved = await _inner.save(archive);

    if (_browserHoldsData && saved is Success<String>) {
      try {
        await _preferences.write(
          PreferenceKey.lastArchiveSavedAt,
          _clock().toUtc().toIso8601String(),
        );
        _onSaved?.call();
      } on Object {
        // The archive is saved; a reminder that comes too soon is the only
        // cost of not remembering it.
      }
    }

    return saved;
  }
}

/// The platform's save dialog. Overridden in tests.
final platformArchiveSaverProvider = Provider<ArchiveSaver>(
  (ref) => const PlatformArchiveSaver(),
);

final archiveSaverProvider = Provider<ArchiveSaver>(
  (ref) => RecordingArchiveSaver(
    ref.watch(platformArchiveSaverProvider),
    preferences: ref.watch(preferencesStoreProvider),
    browserHoldsData:
        ref.watch(isWebProvider) &&
        ref.watch(
          instanceConfigProvider.select(
            (config) => config.mode == AppMode.local,
          ),
        ),
    clock: ref.watch(clockProvider),
    onSaved: () => ref.invalidate(backupReminderProvider),
  ),
);
