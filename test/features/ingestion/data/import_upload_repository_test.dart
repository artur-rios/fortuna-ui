import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/ingestion/data/import_upload_repository.dart';

import '../../../support/api_stub.dart';

PendingUpload pending(ImportSource source, {String? fileName}) => PendingUpload(
  fileName:
      fileName ??
      (source == ImportSource.pdf ? 'invoice.pdf' : 'statement.xlsx'),
  bytes: Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 0x00, 0xff]),
  source: source,
);

const _account = ImportTarget(id: 'a1', kind: ImportTargetKind.account);
const _card = ImportTarget(id: 'card-1', kind: ImportTargetKind.creditCard);
const _mapping = ColumnMapping(
  date: 'Date',
  amount: 'Amount',
  direction: 'Type',
);

/// What each source needs to be accepted: a holding, and for a workbook the
/// three columns the API cannot import without.
ImportRequest request(ImportSource source) => source == ImportSource.pdf
    ? const ImportRequest(target: _card)
    : const ImportRequest(target: _account, mapping: _mapping);

/// The multipart body the one request carried.
FormData formOf(ApiStub stub) => stub.body! as FormData;

/// The bytes of [file], read from a copy so the original stays as sent.
Future<List<int>> bytesOf(MultipartFile file) async =>
    (await file.clone().finalize().toList()).expand((chunk) => chunk).toList();

void main() {
  group('HttpImportUploadRepository.upload', () {
    test('Given a workbook for an account with its three required columns '
        'When it is uploaded '
        'Then the file is posted byte for byte with the target, its type and '
        "the columns, every field the API's validator requires "
        '(UC-32, BR-28, #112)', () async {
      final stub = ApiStub.data({'importJobId': 'j1'}, status: 202);
      final upload = pending(ImportSource.excel);

      final result = await HttpImportUploadRepository(stub.dio)
          .upload(upload, request(ImportSource.excel));

      expect(result, const Success('j1'));
      expect(stub.request.method, 'POST');
      expect(stub.request.path, '/api/imports/excel');
      final form = formOf(stub);
      expect(Map.fromEntries(form.fields), {
        'TargetId': 'a1',
        'TargetType': '1',
        'DateColumn': 'Date',
        'AmountColumn': 'Amount',
        'DirectionColumn': 'Type',
        'CreateMissingCategories': 'false',
      });
      final MapEntry(key: name, value: file) = form.files.single;
      expect(name, 'File');
      expect(file.filename, 'statement.xlsx');
      expect(file.length, 6);
      expect(await bytesOf(file), upload.bytes);
    });

    test(
      'Given a workbook for a card with every optional column '
      'When it is uploaded '
      'Then the card is the target and every column is sent, trimmed',
      () async {
        final stub = ApiStub.data({'importJobId': 'j1'});

        await HttpImportUploadRepository(stub.dio).upload(
          pending(ImportSource.excel),
          const ImportRequest(
            target: ImportTarget(id: 'c1', kind: ImportTargetKind.creditCard),
            mapping: ColumnMapping(
              date: ' Date ',
              amount: 'Amount',
              direction: 'Type',
              description: 'Memo',
              category: 'Category',
              externalId: 'Id',
              createMissingCategories: true,
            ),
          ),
        );

        expect(Map.fromEntries(formOf(stub).fields), {
          'TargetId': 'c1',
          'TargetType': '2',
          'DateColumn': 'Date',
          'AmountColumn': 'Amount',
          'DirectionColumn': 'Type',
          'DescriptionColumn': 'Memo',
          'CategoryColumn': 'Category',
          'ExternalIdColumn': 'Id',
          'CreateMissingCategories': 'true',
        });
      },
    );

    test('Given an invoice for a card '
        'When it is uploaded '
        'Then it goes to the PDF import with the card named, as its '
        'validator requires (#112)', () async {
      final stub = ApiStub.data({'importJobId': 'j1'});

      await HttpImportUploadRepository(stub.dio)
          .upload(pending(ImportSource.pdf), request(ImportSource.pdf));

      expect(stub.request.path, '/api/imports/pdf');
      final form = formOf(stub);
      expect(form.fields.map((f) => (f.key, f.value)), [
        ('CreditCardId', 'card-1'),
      ]);
      expect(form.files.single.value.filename, 'invoice.pdf');
    });

    test(
      'Given an answer naming the job under another key '
      'When a file is uploaded '
      'Then the first non-empty of importJobId, jobId and id is the job',
      () async {
        Future<Result<String>> uploadAnswering(Map<String, Object?> data) =>
            HttpImportUploadRepository(
              ApiStub.data(data).dio,
            ).upload(pending(ImportSource.excel), request(ImportSource.excel));

        expect(
          await uploadAnswering({
            'importJobId': 'j1',
            'jobId': 'j2',
            'id': 'j3',
          }),
          const Success('j1'),
        );
        expect(
          await uploadAnswering({'importJobId': '', 'jobId': 'j2', 'id': 'j3'}),
          const Success('j2'),
        );
        expect(
          await uploadAnswering({'jobId': 7, 'id': 'j3'}),
          const Success('j3'),
        );
      },
    );

    test(
      'Given an answer that names no job '
      'When a file is uploaded '
      'Then it is a server failure rather than a success with nowhere to go',
      () async {
        const noJob = Failure<String>(
          message: 'The instance accepted the file but started no import.',
          kind: FailureKind.serverError,
        );

        for (final stub in [
          ApiStub.data({'importJobId': '', 'id': ''}),
          ApiStub.data(null),
          ApiStub.data('j1'),
          ApiStub(),
        ]) {
          final result = await HttpImportUploadRepository(stub.dio)
              .upload(pending(ImportSource.excel), request(ImportSource.excel));

          expect(result, noJob);
        }
      },
    );

    test('Given a file the API cannot read '
        'When it is uploaded '
        "Then the API's reason is the failure (UC-32 AF-05)", () async {
      final stub = ApiStub(
        (_) => refusal(422, ['The workbook has no recognizable sheet.']),
      );

      final result = await HttpImportUploadRepository(stub.dio)
          .upload(pending(ImportSource.excel), request(ImportSource.excel));

      expect(
        result,
        const Failure<String>(
          message: 'The workbook has no recognizable sheet.',
          kind: FailureKind.invalidInput,
        ),
      );
    });

    test('Given a file larger than the instance takes '
        'When it is uploaded '
        "Then the API's reason is the failure (UC-32 AF-02)", () async {
      final stub = ApiStub((_) => refusal(413, ['The file is too large.']));

      final result = await HttpImportUploadRepository(stub.dio)
          .upload(pending(ImportSource.excel), request(ImportSource.excel));

      expect(
        result,
        const Failure<String>(
          message: 'The file is too large.',
          kind: FailureKind.serverError,
        ),
      );
    });

    test('Given an instance that cannot be reached '
        'When a file is uploaded '
        'Then it is a failure saying so (UC-32 AF-04)', () async {
      final stub = ApiStub.unreachable();

      final result = await HttpImportUploadRepository(stub.dio)
          .upload(pending(ImportSource.excel), request(ImportSource.excel));

      expect(
        result,
        const Failure<String>(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );
    });
  });

  group('ImportSource.acceptedTypesLabel', () {
    test('Given each source '
        'When the accepted types are named '
        'Then every extension is listed with its dot (UC-32 AF-01)', () {
      expect(ImportSource.excel.acceptedTypesLabel, '.xlsx or .xls');
      expect(ImportSource.pdf.acceptedTypesLabel, '.pdf');
    });
  });

  group('ColumnMapping.problem (#112)', () {
    test('Given the three required columns, distinct '
        'When the mapping is checked '
        'Then nothing is refused', () {
      expect(_mapping.problem, isNull);
    });

    test('Given a required column left blank '
        'When the mapping is checked '
        'Then the first one missing is named, as the API names it', () {
      expect(
        const ColumnMapping(date: ' ', amount: 'A', direction: 'D').problem,
        'Name the column that holds the date.',
      );
      expect(
        const ColumnMapping(date: 'Date', amount: '', direction: 'D').problem,
        'Name the column that holds the amount.',
      );
      expect(
        const ColumnMapping(date: 'Date', amount: 'A', direction: '').problem,
        'Name the column that holds the direction.',
      );
    });

    test('Given one column named twice, whatever its case or spacing '
        'When the mapping is checked '
        'Then it is refused, as the API refuses it', () {
      expect(
        const ColumnMapping(
          date: 'Date',
          amount: 'Amount',
          direction: 'Type',
          description: ' amount ',
        ).problem,
        'Each column can be used for one field only.',
      );
    });
  });
}
