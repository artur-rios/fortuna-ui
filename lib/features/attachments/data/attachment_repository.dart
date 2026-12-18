/// A transaction's attachments (UC-35).
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fortuna_api_client/api.dart' as api;
import 'package:meta/meta.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/paging.dart';
import '../../../core/result/result.dart';

/// A document filed against a transaction.
@immutable
class Attachment {
  const Attachment({
    required this.id,
    required this.fileName,
    required this.contentType,
    required this.sizeBytes,
  });

  final String id;
  final String fileName;
  final String contentType;
  final int sizeBytes;
}

/// What an instance accepts as an attachment, checked before an upload
/// (`FR-AT-02`).
///
/// The API publishes no limits, so these are its defaults
/// (`FORTUNA_UPLOAD_ALLOWED_CONTENT_TYPES`, `FORTUNA_UPLOAD_MAX_BYTES`): a guard
/// that refuses a file at once rather than after a long upload. An instance
/// configured otherwise decides for certain, and its refusal is shown.
abstract final class AttachmentPolicy {
  /// The extensions permitted, with the content type each is sent as.
  static const contentTypes = {
    'pdf': 'application/pdf',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
  };

  static const maximumBytes = 10 * 1024 * 1024;

  /// `AF-01`.
  static const typeNotPermitted =
      'Only PDF, JPEG and PNG files can be attached.';

  /// `AF-02`.
  static const tooLarge = 'The file is larger than the 10 MB limit.';

  /// The content type [fileName] is sent as, or `null` when it is not one
  /// that is permitted.
  static String? contentTypeOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return null;
    return contentTypes[fileName.substring(dot + 1).toLowerCase()];
  }

  /// Why a file of [sizeBytes] named [fileName] cannot be attached, or `null`
  /// when it can.
  static String? check(String fileName, int sizeBytes) {
    if (contentTypeOf(fileName) == null) return typeNotPermitted;
    if (sizeBytes > maximumBytes) return tooLarge;
    return null;
  }
}

abstract interface class AttachmentRepository {
  Future<Result<List<Attachment>>> list(String transactionId);

  Future<Result<Attachment>> upload(
    String transactionId, {
    required String fileName,
    required Uint8List bytes,
  });

  Future<Result<Uint8List>> download(String id);

  Future<Result<void>> remove(String id);
}

class HttpAttachmentRepository implements AttachmentRepository {
  HttpAttachmentRepository(this._dio)
    : _transactions = api.TransactionsClient(_dio),
      _attachments = api.AttachmentsClient(_dio);

  factory HttpAttachmentRepository.fromDio(Dio dio) =>
      HttpAttachmentRepository(dio);

  final Dio _dio;
  final api.TransactionsClient _transactions;
  final api.AttachmentsClient _attachments;

  @override
  Future<Result<List<Attachment>>> list(String transactionId) =>
      _guard(() async {
        final attachments = await readEveryPage((pageNumber, pageSize) async {
          final page = await _transactions.getApiTransactionsByIdAttachments(
            id: transactionId,
            pageNumber: pageNumber,
            pageSize: pageSize,
          );
          return (
            items: page.data ?? const <api.AttachmentOutput>[],
            totalPages: page.totalPages,
          );
        });
        return [
          for (final attachment in attachments)
            Attachment(
              id: attachment.id ?? '',
              fileName: attachment.fileName ?? '',
              contentType: attachment.contentType ?? '',
              sizeBytes: attachment.sizeInBytes ?? 0,
            ),
        ];
      });

  @override
  Future<Result<Attachment>> upload(
    String transactionId, {
    required String fileName,
    required Uint8List bytes,
  }) => _guard(() async {
    // The API checks the part's type against what it permits, so the type
    // goes with the file rather than the multipart default.
    final contentType =
        AttachmentPolicy.contentTypeOf(fileName) ?? 'application/octet-stream';
    final output = (await _transactions.postApiTransactionsByIdAttachments(
      id: transactionId,
      file: MultipartFile.fromBytes(
        bytes,
        filename: fileName,
        contentType: DioMediaType.parse(contentType),
      ),
    )).data;
    return Attachment(
      id: output?.id ?? '',
      fileName: output?.fileName ?? fileName,
      contentType: output?.contentType ?? contentType,
      sizeBytes: output?.sizeInBytes ?? bytes.length,
    );
  });

  /// Read with `dio` directly: the generated call asks for a PDF alone, and an
  /// attachment is as often an image.
  @override
  Future<Result<Uint8List>> download(String id) => _guard(() async {
    final response = await _dio.get<List<int>>(
      '/api/attachments/${Uri.encodeComponent(id)}',
      options: Options(
        responseType: ResponseType.bytes,
        headers: {'Accept': '*/*'},
      ),
    );
    return Uint8List.fromList(response.data ?? const []);
  });

  @override
  Future<Result<void>> remove(String id) =>
      _guard(() => _attachments.deleteApiAttachmentsById(id: id));

  /// `AF-04` and `AF-07` among the rest: a file that is gone and one that is
  /// someone else's are the API's own answers, passed on as it worded them.
  static Future<Result<T>> _guard<T>(Future<T> Function() call) async {
    try {
      return Success(await call());
    } on DioException catch (exception) {
      return failureFromDioException<T>(exception);
    } on Object catch (error, stackTrace) {
      return failureFromUnreadableAnswer<T>(error, stackTrace);
    }
  }
}

final attachmentRepositoryProvider = Provider<AttachmentRepository>(
  (ref) => HttpAttachmentRepository.fromDio(ref.watch(dioProvider)),
);
