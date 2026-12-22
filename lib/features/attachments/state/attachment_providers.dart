/// Attachment state (UC-35).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/result/result.dart';
import '../../billing/state/billing_refusals.dart';
import '../../ingestion/data/file_picker_service.dart';
import '../../insight/data/export_repository.dart' show ExportedFile;
import '../../insight/data/export_saver.dart';
import '../data/attachment_repository.dart';

/// A transaction's attachments (step 1).
final attachmentsProvider = FutureProvider.autoDispose
    .family<List<Attachment>, String>(retry: (retryCount, error) => null, (
      ref,
      transactionId,
    ) async {
      final result = await ref
          .read(attachmentRepositoryProvider)
          .list(transactionId);
      return switch (result) {
        Success<List<Attachment>>(:final value) => value,
        Failure<List<Attachment>>(:final message) =>
          throw AttachmentsUnavailable(message),
      };
    });

class AttachmentsUnavailable implements Exception {
  const AttachmentsUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What the attachments section is doing, beyond the list itself.
@immutable
sealed class AttachmentActivity {
  const AttachmentActivity();

  bool get isBusy => this is AttachmentBusy;
}

/// Nothing under way; [notice] says how the last action ended, if it is worth
/// saying.
final class AttachmentIdle extends AttachmentActivity {
  const AttachmentIdle({this.notice});

  final String? notice;
}

final class AttachmentBusy extends AttachmentActivity {
  const AttachmentBusy(this.label);

  final String label;
}

/// `AF-01`, `AF-02`: refused before anything was sent. Nothing to retry.
final class AttachmentRejected extends AttachmentActivity {
  const AttachmentRejected(this.reason);

  final String reason;
}

/// `AF-03`: the upload failed. The file is held, so it can be sent again
/// without being chosen again; the transaction is unchanged.
final class AttachmentUploadFailed extends AttachmentActivity {
  const AttachmentUploadFailed(this.reason, this.file);

  final String reason;
  final PickedFile file;
}

/// `AF-04`, `AF-07` and other refusals, in the API's words.
final class AttachmentProblem extends AttachmentActivity {
  const AttachmentProblem(this.reason);

  final String reason;
}

/// `AF-05`: the platform refused where the file was to be saved. The bytes are
/// held, so another location can be chosen without downloading again.
final class AttachmentSaveRefused extends AttachmentActivity {
  const AttachmentSaveRefused(this.reason, this.file);

  final String reason;
  final ExportedFile file;
}

/// The extensions the picker offers (step 2).
final pickableExtensions = AttachmentPolicy.contentTypes.keys.toList();

final attachmentActivityProvider = NotifierProvider.autoDispose
    .family<AttachmentController, AttachmentActivity, String>(
      AttachmentController.new,
    );

class AttachmentController extends Notifier<AttachmentActivity> {
  AttachmentController(this.transactionId);

  final String transactionId;

  @override
  AttachmentActivity build() => const AttachmentIdle();

  /// Steps 2 to 4: choose, check, upload.
  Future<void> add() async {
    if (state.isBusy) return;
    final file = await ref
        .read(filePickerServiceProvider)
        .pickFile(extensions: pickableExtensions);
    if (!ref.mounted) return;
    // Closing the picker is a decision, not a failure.
    if (file == null) return;

    // Step 3: checked here, before anything is sent.
    final problem = AttachmentPolicy.check(file.name, file.bytes.length);
    if (problem != null) {
      state = AttachmentRejected(problem);
      return;
    }
    await _upload(file);
  }

  /// `AF-03`: sends the held file again.
  Future<void> retryUpload() async {
    if (state case AttachmentUploadFailed(:final file)) await _upload(file);
  }

  Future<void> _upload(PickedFile file) async {
    state = AttachmentBusy('Attaching ${file.name}…');
    final result = await ref
        .read(attachmentRepositoryProvider)
        .upload(transactionId, fileName: file.name, bytes: file.bytes);
    if (!ref.mounted) return;

    switch (result) {
      case Success<Attachment>():
        ref.invalidate(attachmentsProvider(transactionId));
        state = AttachmentIdle(notice: '${file.name} attached.');
      // Offline, an upload cannot be made at all: retrying would not help.
      case Failure<Attachment>(
        :final message,
        kind: FailureKind.unavailableOffline,
      ):
        state = AttachmentProblem(message);
      case final Failure<Attachment> failure:
        // UC-52 AF-05: the storage being full is told by its code, with the
        // bytes; sending the same file again would be refused the same way.
        final refusal = await ref.read(billingRefusalProvider)(failure);
        if (!ref.mounted) return;
        state = refusal == null
            ? AttachmentUploadFailed(failure.message, file)
            : AttachmentProblem(refusal.text);
    }
  }

  /// Step 5: downloads [attachment] and saves it through the platform.
  Future<void> download(Attachment attachment) async {
    if (state.isBusy) return;
    state = AttachmentBusy('Downloading ${attachment.fileName}…');
    final result = await ref
        .read(attachmentRepositoryProvider)
        .download(attachment.id);
    if (!ref.mounted) return;

    switch (result) {
      case Failure<Uint8List>(:final message, :final kind):
        _refusedBecauseGone(kind);
        state = AttachmentProblem(message);
      case Success<Uint8List>(:final value):
        await _save(
          ExportedFile(
            bytes: value,
            fileName: attachment.fileName,
            contentType: attachment.contentType,
          ),
        );
    }
  }

  /// `AF-05`: offers the held file to another location.
  Future<void> saveAgain() async {
    if (state case AttachmentSaveRefused(:final file)) await _save(file);
  }

  Future<void> _save(ExportedFile file) async {
    final saved = await ref.read(exportSaverProvider).save(file);
    if (!ref.mounted) return;

    state = switch (saved) {
      Success<String>(:final value) => AttachmentIdle(
        notice: '${file.fileName} saved to $value.',
      ),
      // The save dialog closed without a choice: nothing to report.
      Failure<String>(kind: FailureKind.invalidInput) => const AttachmentIdle(),
      Failure<String>(:final message) => AttachmentSaveRefused(message, file),
    };
  }

  /// Step 5: removes [attachment], once the user has confirmed it.
  Future<void> remove(Attachment attachment) async {
    if (state.isBusy) return;
    state = AttachmentBusy('Removing ${attachment.fileName}…');
    final result = await ref
        .read(attachmentRepositoryProvider)
        .remove(attachment.id);
    if (!ref.mounted) return;

    switch (result) {
      case Success<void>():
        ref.invalidate(attachmentsProvider(transactionId));
        state = AttachmentIdle(notice: '${attachment.fileName} removed.');
      case Failure<void>(:final message, :final kind):
        _refusedBecauseGone(kind);
        state = AttachmentProblem(message);
    }
  }

  /// `AF-07`: an attachment the API does not find is no longer one to list.
  void _refusedBecauseGone(FailureKind kind) {
    if (kind == FailureKind.notFound) {
      ref.invalidate(attachmentsProvider(transactionId));
    }
  }

  void dismiss() => state = const AttachmentIdle();
}
