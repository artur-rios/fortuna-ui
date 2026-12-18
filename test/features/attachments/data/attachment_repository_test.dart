import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/attachments/data/attachment_repository.dart';

import '../../../support/api_stub.dart';

Map<String, Object?> attachmentJson({
  String id = 'at1',
  String fileName = 'receipt.pdf',
  String contentType = 'application/pdf',
  int size = 2048,
}) => {
  'id': id,
  'transactionId': 't1',
  'fileName': fileName,
  'contentType': contentType,
  'sizeInBytes': size,
  'isDeleted': false,
  'createdAt': '2026-12-18T10:00:00Z',
  'updatedAt': '2026-12-18T10:00:00Z',
};

Future<List<int>> bytesOf(MultipartFile file) async =>
    (await file.clone().finalize().toList()).expand((chunk) => chunk).toList();

void main() {
  group('AttachmentPolicy (UC-35 step 3)', () {
    test('Given a PDF, a JPEG or a PNG within the limit '
        'When it is checked '
        'Then it may be uploaded, with its content type', () {
      expect(AttachmentPolicy.check('Receipt.PDF', 1024), isNull);
      expect(AttachmentPolicy.contentTypeOf('Receipt.PDF'), 'application/pdf');
      expect(AttachmentPolicy.contentTypeOf('photo.jpg'), 'image/jpeg');
      expect(AttachmentPolicy.contentTypeOf('photo.jpeg'), 'image/jpeg');
      expect(AttachmentPolicy.contentTypeOf('scan.png'), 'image/png');
      expect(
        AttachmentPolicy.check('max.pdf', AttachmentPolicy.maximumBytes),
        isNull,
      );
    });

    test('Given a type that is not permitted '
        'When it is checked '
        'Then it is refused naming what is permitted (AF-01)', () {
      for (final name in ['notes.txt', 'archive', 'invoice.pdf.exe']) {
        expect(
          AttachmentPolicy.check(name, 10),
          'Only PDF, JPEG and PNG files can be attached.',
          reason: name,
        );
      }
    });

    test('Given a file over the size limit '
        'When it is checked '
        'Then it is refused naming the limit (AF-02)', () {
      expect(
        AttachmentPolicy.check('big.pdf', AttachmentPolicy.maximumBytes + 1),
        'The file is larger than the 10 MB limit.',
      );
    });
  });

  group('HttpAttachmentRepository', () {
    test("Given a transaction's attachments "
        'When they are listed '
        'Then each is read with its name, type and size (step 1)', () async {
      final stub = ApiStub(
        (request) => paginated(
          [attachmentJson(), attachmentJson(id: 'at2', fileName: 'a.png')],
          pageNumber: 1,
          totalPages: 1,
        ),
      );

      final list = (await HttpAttachmentRepository.fromDio(stub.dio).list('t1'))
          .valueOrNull!;

      expect(stub.request.path, '/api/transactions/t1/attachments');
      expect([for (final a in list) a.id], ['at1', 'at2']);
      expect(list.first.fileName, 'receipt.pdf');
      expect(list.first.contentType, 'application/pdf');
      expect(list.first.sizeBytes, 2048);
    });

    test('Given a permitted file '
        'When it is uploaded '
        'Then it is posted byte for byte with its type, and read back as '
        'attached (step 4)', () async {
      final stub = ApiStub.data({
        for (final MapEntry(:key, :value) in attachmentJson().entries)
          if (key != 'isDeleted' && key != 'updatedAt') key: value,
      }, status: 201);
      final bytes = Uint8List.fromList([37, 80, 68, 70]);

      final result = await HttpAttachmentRepository.fromDio(stub.dio)
          .upload('t1', fileName: 'receipt.pdf', bytes: bytes);

      expect(result.valueOrNull?.id, 'at1');
      expect(stub.request.method, 'POST');
      expect(stub.request.path, '/api/transactions/t1/attachments');
      final form = stub.body! as FormData;
      final MapEntry(key: name, value: file) = form.files.single;
      expect(name, 'File');
      expect(file.filename, 'receipt.pdf');
      expect(file.contentType.toString(), 'application/pdf');
      expect(await bytesOf(file), bytes);
    });

    test('Given an attachment '
        'When it is downloaded '
        'Then its bytes are returned as served (step 5)', () async {
      final stub = ApiStub(
        (_) => download([1, 2, 3], contentType: 'image/png'),
      );

      final result = await HttpAttachmentRepository.fromDio(stub.dio)
          .download('at1');

      expect(stub.request.path, '/api/attachments/at1');
      expect(result.valueOrNull, [1, 2, 3]);
    });

    test('Given a file that no longer exists '
        'When it is downloaded '
        "Then the API's reason is the failure (AF-04)", () async {
      final stub = ApiStub(
        (_) => refusal(404, ['The stored document was not found.']),
      );

      final result = await HttpAttachmentRepository.fromDio(stub.dio)
          .download('at1');

      expect(
        result,
        isA<Failure<Uint8List>>()
            .having((f) => f.kind, 'kind', FailureKind.notFound)
            .having(
              (f) => f.message,
              'message',
              'The stored document was not found.',
            ),
      );
    });

    test('Given an attachment '
        'When it is removed '
        'Then the delete is sent for it', () async {
      final stub = ApiStub.data({'id': 'at1', 'isDeleted': true});

      final result = await HttpAttachmentRepository.fromDio(stub.dio)
          .remove('at1');

      expect(result.isSuccess, isTrue);
      expect(stub.request.method, 'DELETE');
      expect(stub.request.path, '/api/attachments/at1');
    });
  });
}
