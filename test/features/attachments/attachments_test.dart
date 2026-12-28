import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/ffi_transport.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/features/attachments/data/attachment_repository.dart';
import 'package:fortuna_ui/features/attachments/ui/attachments_section.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/ingestion/data/file_picker_service.dart';
import 'package:fortuna_ui/features/insight/data/export_repository.dart'
    show ExportedFile;
import 'package:fortuna_ui/features/insight/data/export_saver.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/look_expectations.dart';

class FakeAttachments implements AttachmentRepository {
  FakeAttachments({
    this.attachments = const [],
    this.onList,
    this.onUpload,
    this.onDownload,
    this.onRemove,
  });

  List<Attachment> attachments;
  Future<Result<List<Attachment>>> Function()? onList;
  Result<Attachment> Function()? onUpload;
  Result<Uint8List> Function()? onDownload;
  Result<void> Function()? onRemove;

  final List<String> uploaded = [];
  final List<String> downloaded = [];
  final List<String> removed = [];
  var listed = 0;

  @override
  Future<Result<List<Attachment>>> list(String transactionId) {
    listed++;
    return onList?.call() ?? Future.value(Success(attachments));
  }

  @override
  Future<Result<Attachment>> upload(
    String transactionId, {
    required String fileName,
    required Uint8List bytes,
  }) async {
    uploaded.add(fileName);
    final result =
        onUpload?.call() ??
        Success(
          Attachment(
            id: 'new',
            fileName: fileName,
            contentType: 'application/pdf',
            sizeBytes: bytes.length,
          ),
        );
    if (result case Success(:final value)) {
      attachments = [...attachments, value];
    }
    return result;
  }

  @override
  Future<Result<Uint8List>> download(String id) async {
    downloaded.add(id);
    return onDownload?.call() ?? Success(Uint8List.fromList([1, 2, 3]));
  }

  @override
  Future<Result<void>> remove(String id) async {
    removed.add(id);
    final result = onRemove?.call() ?? const Success(null);
    if (result.isSuccess) {
      attachments = [
        for (final a in attachments)
          if (a.id != id) a,
      ];
    }
    return result;
  }
}

/// The core, as far as one attachment goes: keeps the record it is given and
/// gives it back, as the core's attachment routes do.
class _StoringDispatcher implements CoreDispatcher {
  Map<String, Object?>? _stored;

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    final request = jsonDecode(requestJson) as Map<String, Object?>;
    if (symbol == 'fortuna_api_transactions_by_id_attachments_post') {
      final body = request['body']! as Map<String, Object?>;
      _stored = {
        'id': 'at1',
        ...body,
        'sizeInBytes': base64Decode(body['content']! as String).length,
      };
      return CoreResponse(
        status: 201,
        body: jsonEncode({
          'data': {..._stored!}..remove('content'),
          'success': true,
        }),
      );
    }
    return CoreResponse(
      status: 200,
      body: jsonEncode({'data': _stored, 'success': true}),
    );
  }

  @override
  Future<void> dispose() async {}
}

/// A core that refuses every attachment with [errors], as a 400.
class _RefusingDispatcher implements CoreDispatcher {
  _RefusingDispatcher(this.errors);

  final List<String> errors;

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async =>
      CoreResponse(
        status: 400,
        body: jsonEncode({'data': null, 'errors': errors, 'success': false}),
      );

  @override
  Future<void> dispose() async {}
}

class FakePicker implements FilePickerService {
  FakePicker(this.next);

  PickedFile? Function() next;
  final List<List<String>> asked = [];

  @override
  Future<PickedFile?> pickFile({required List<String> extensions}) async {
    asked.add(extensions);
    return next();
  }
}

class FakeSaver implements ExportSaver {
  FakeSaver({this.onSave});

  Result<String> Function()? onSave;
  final List<ExportedFile> saved = [];

  @override
  Future<Result<String>> save(ExportedFile file) async {
    saved.add(file);
    return onSave?.call() ?? const Success('/home/someone/receipt.pdf');
  }
}

const receipt = Attachment(
  id: 'at1',
  fileName: 'receipt.pdf',
  contentType: 'application/pdf',
  sizeBytes: 2048,
);

PickedFile picked(String name, [int size = 4]) =>
    PickedFile(name: name, bytes: Uint8List(size));

Future<void> pumpSection(
  WidgetTester tester,
  FakeAttachments fake, {
  FakePicker? picker,
  FakeSaver? saver,
  AttachmentRepository? repository,
  bool offline = false,
  bool canAttach = true,
  bool settle = true,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        attachmentRepositoryProvider.overrideWithValue(repository ?? fake),
        filePickerServiceProvider.overrideWithValue(
          picker ?? FakePicker(() => null),
        ),
        exportSaverProvider.overrideWithValue(saver ?? FakeSaver()),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        ...overrides,
        if (offline) ...[
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: '',
              googleClientId: '',
              transport: Transport.ffi,
              databasePath: '',
            ),
          ),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
        ],
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AttachmentsSection(
              transactionId: 't1',
              canAttach: canAttach,
            ),
          ),
        ),
      ),
    ),
  );
  settle ? await tester.pumpAndSettle() : await tester.pump();
}

Finder byKey(String key) => find.byKey(Key(key));

String textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(byKey(key)).data!;

void main() {
  group('AttachmentsSection (UC-35)', () {
    testWidgets("Given a transaction's attachments "
        'When it is shown '
        'Then each is listed with its size, to download or remove (step 1)', (
      tester,
    ) async {
      await pumpSection(tester, FakeAttachments(attachments: [receipt]));

      expect(byKey('attachments.item.at1'), findsOneWidget);
      expect(find.text('receipt.pdf'), findsOneWidget);
      expect(find.text('2 KB'), findsOneWidget);
      expect(byKey('attachments.download.at1'), findsOneWidget);
      expect(byKey('attachments.remove.at1'), findsOneWidget);
    });

    testWidgets('Given the list has not arrived '
        'When the section is shown '
        'Then it shows it is loading (loading)', (tester) async {
      final pending = Completer<Result<List<Attachment>>>();
      await pumpSection(
        tester,
        FakeAttachments(onList: () => pending.future),
        settle: false,
      );

      expect(byKey('attachments.loading'), findsOneWidget);

      pending.complete(const Success([]));
      await tester.pumpAndSettle();
    });

    testWidgets('Given the list cannot be read '
        'When the section is shown '
        "Then the API's reason is shown with a retry (failed)", (tester) async {
      final fake = FakeAttachments(
        onList: () => Future.value(
          const Failure(
            message: 'The transaction was not found.',
            kind: FailureKind.notFound,
          ),
        ),
      );
      await pumpSection(tester, fake);

      expect(
        textOf(tester, 'attachments.error'),
        'The transaction was not found.',
      );
      await tester.tap(byKey('attachments.retry'));
      await tester.pumpAndSettle();
      expect(fake.listed, 2);
    });

    testWidgets('Given no attachments '
        'When the section is shown '
        'Then an empty state offers to add one (AF-06, empty)', (tester) async {
      final picker = FakePicker(() => null);
      await pumpSection(tester, FakeAttachments(), picker: picker);

      expect(byKey('attachments.empty'), findsOneWidget);
      await tester.tap(byKey('attachments.emptyAdd'));
      await tester.pumpAndSettle();
      expect(picker.asked.single, ['pdf', 'jpg', 'jpeg', 'png']);
    });

    testWidgets('Given a permitted file is chosen '
        'When it is attached '
        'Then it is uploaded and shown attached (steps 2 to 4)', (
      tester,
    ) async {
      final fake = FakeAttachments();
      await pumpSection(
        tester,
        fake,
        picker: FakePicker(() => picked('scan.png')),
      );

      await tester.tap(byKey('attachments.add'));
      await tester.pumpAndSettle();

      expect(fake.uploaded, ['scan.png']);
      expect(byKey('attachments.item.new'), findsOneWidget);
      expect(textOf(tester, 'attachments.notice'), 'scan.png attached.');
    });

    testWidgets('Given a file of a type that is not permitted '
        'When it is chosen '
        'Then it is refused before upload, naming what is (AF-01)', (
      tester,
    ) async {
      final fake = FakeAttachments();
      await pumpSection(
        tester,
        fake,
        picker: FakePicker(() => picked('notes.txt')),
      );

      await tester.tap(byKey('attachments.add'));
      await tester.pumpAndSettle();

      expect(
        textOf(tester, 'attachments.problem'),
        'Only PDF, JPEG and PNG files can be attached.',
      );
      expect(fake.uploaded, isEmpty);
    });

    testWidgets('Given a file of a type that is not permitted '
        'When it is refused '
        'Then the error\'s icon is beside the words, in the text colour', (
      tester,
    ) async {
      await pumpSection(
        tester,
        FakeAttachments(),
        picker: FakePicker(() => picked('notes.txt')),
      );

      await tester.tap(byKey('attachments.add'));
      await tester.pumpAndSettle();

      expectErrorLine(tester, byKey('attachments.problem'));
    });

    testWidgets('Given the list cannot be read '
        'When the reason is shown '
        'Then the error\'s icon is beside the words, in the text colour', (
      tester,
    ) async {
      await pumpSection(
        tester,
        FakeAttachments(
          onList: () => Future.value(
            const Failure(
              message: 'The transaction was not found.',
              kind: FailureKind.notFound,
            ),
          ),
        ),
      );

      expectErrorLine(tester, byKey('attachments.error'));
    });

    testWidgets("Given a transaction's attachments "
        'When they are listed '
        'Then each file\'s name is data, in the mono style', (tester) async {
      await pumpSection(tester, FakeAttachments(attachments: [receipt]));

      expect(
        tester.widget<Text>(find.text('receipt.pdf')).style?.fontFamily,
        BifrostTextStyles.mono.fontFamily,
      );
    });

    testWidgets('Given a file over the size limit '
        'When it is chosen '
        'Then it is refused before upload, naming the limit (AF-02)', (
      tester,
    ) async {
      final fake = FakeAttachments();
      await pumpSection(
        tester,
        fake,
        picker: FakePicker(
          () => picked('big.pdf', AttachmentPolicy.maximumBytes + 1),
        ),
      );

      await tester.tap(byKey('attachments.add'));
      await tester.pumpAndSettle();

      expect(
        textOf(tester, 'attachments.problem'),
        'The file is larger than the 10 MB limit.',
      );
      expect(fake.uploaded, isEmpty);
    });

    testWidgets('GivenAttachmentQuota_WhenUploading_ThenBytesUsedAndAllowed '
        '(UC-52 AF-05)', (tester) async {
      final fake = FakeAttachments(
        onUpload: () => const Failure(
          message: 'Some other words of the API.',
          kind: FailureKind.tooLarge,
          code: 'attachment-quota',
          details: {'storedBytes': 1610612736, 'allowedBytes': 1073741824},
        ),
      );
      await pumpSection(
        tester,
        fake,
        picker: FakePicker(() => picked('receipt.pdf')),
        overrides: [
          offerProvider.overrideWith(
            (ref) => const ServerOffer(paymentsEnabled: true, plans: []),
          ),
        ],
      );

      await tester.tap(byKey('attachments.add'));
      await tester.pumpAndSettle();

      expect(
        textOf(tester, 'attachments.problem'),
        'Your attachments use 1.5 GB of the 1 GB your plan stores. '
        'Deleting attachments frees space.',
      );
      // Sending the same file again would be refused the same way.
      expect(byKey('attachments.uploadRetry'), findsNothing);
    });

    testWidgets('GivenPaymentsOff_WhenQuotaRefusedByCode_ThenTheAPIsWords', (
      tester,
    ) async {
      final fake = FakeAttachments(
        onUpload: () => const Failure(
          message: 'The API said no.',
          kind: FailureKind.tooLarge,
          code: 'attachment-quota',
          details: {'storedBytes': 2, 'allowedBytes': 1},
        ),
      );
      await pumpSection(
        tester,
        fake,
        picker: FakePicker(() => picked('receipt.pdf')),
        overrides: [offerProvider.overrideWith((ref) => null)],
      );

      await tester.tap(byKey('attachments.add'));
      await tester.pumpAndSettle();

      expect(textOf(tester, 'attachments.problem'), 'The API said no.');
    });

    testWidgets('Given an upload that fails '
        'When it is retried '
        'Then the same file is sent again without choosing it again (AF-03)', (
      tester,
    ) async {
      final picker = FakePicker(() => picked('receipt.pdf'));
      final fake = FakeAttachments(
        onUpload: () => const Failure(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );
      await pumpSection(tester, fake, picker: picker);

      await tester.tap(byKey('attachments.add'));
      await tester.pumpAndSettle();
      expect(
        textOf(tester, 'attachments.problem'),
        'The instance could not be reached.',
      );
      expect(byKey('attachments.empty'), findsOneWidget);

      fake.onUpload = null;
      await tester.tap(byKey('attachments.uploadRetry'));
      await tester.pumpAndSettle();

      expect(fake.uploaded, ['receipt.pdf', 'receipt.pdf']);
      expect(picker.asked, hasLength(1));
      expect(byKey('attachments.item.new'), findsOneWidget);
    });

    testWidgets('Given an attachment '
        'When it is downloaded '
        'Then its bytes are saved through the platform under its name '
        '(step 5)', (tester) async {
      final saver = FakeSaver();
      final fake = FakeAttachments(attachments: [receipt]);
      await pumpSection(tester, fake, saver: saver);

      await tester.tap(byKey('attachments.download.at1'));
      await tester.pumpAndSettle();

      expect(fake.downloaded, ['at1']);
      expect(saver.saved.single.fileName, 'receipt.pdf');
      expect(saver.saved.single.contentType, 'application/pdf');
      expect(saver.saved.single.bytes, [1, 2, 3]);
      expect(
        textOf(tester, 'attachments.notice'),
        'receipt.pdf saved to /home/someone/receipt.pdf.',
      );
    });

    testWidgets('Given a file that no longer exists '
        'When it is downloaded '
        "Then the API's reason is shown and nothing is saved (AF-04)", (
      tester,
    ) async {
      final saver = FakeSaver();
      await pumpSection(
        tester,
        FakeAttachments(
          attachments: [receipt],
          onDownload: () => const Failure(
            message: 'The stored document was not found.',
            kind: FailureKind.notFound,
          ),
        ),
        saver: saver,
      );

      await tester.tap(byKey('attachments.download.at1'));
      await tester.pumpAndSettle();

      expect(
        textOf(tester, 'attachments.problem'),
        'The stored document was not found.',
      );
      expect(saver.saved, isEmpty);
    });

    testWidgets('Given the platform refuses the save location '
        'When another is chosen '
        'Then the same file is offered again without downloading again '
        '(AF-05)', (tester) async {
      final saver = FakeSaver(
        onSave: () => const Failure(
          message: 'That location could not be written to.',
          kind: FailureKind.forbidden,
        ),
      );
      final fake = FakeAttachments(attachments: [receipt]);
      await pumpSection(tester, fake, saver: saver);

      await tester.tap(byKey('attachments.download.at1'));
      await tester.pumpAndSettle();
      expect(
        textOf(tester, 'attachments.problem'),
        'That location could not be written to.',
      );

      saver.onSave = null;
      await tester.tap(byKey('attachments.saveAgain'));
      await tester.pumpAndSettle();

      expect(saver.saved, hasLength(2));
      expect(fake.downloaded, ['at1']);
      expect(byKey('attachments.notice'), findsOneWidget);
    });

    testWidgets('Given the save dialog is closed '
        'When an attachment is downloaded '
        'Then nothing is reported as failed', (tester) async {
      await pumpSection(
        tester,
        FakeAttachments(attachments: [receipt]),
        saver: FakeSaver(
          onSave: () => const Failure(
            message: 'Nothing was saved.',
            kind: FailureKind.invalidInput,
          ),
        ),
      );

      await tester.tap(byKey('attachments.download.at1'));
      await tester.pumpAndSettle();

      expect(byKey('attachments.problem'), findsNothing);
      expect(byKey('attachments.notice'), findsNothing);
    });

    testWidgets('Given an attachment '
        'When its removal is confirmed '
        'Then it is removed and leaves the list (step 5)', (tester) async {
      final fake = FakeAttachments(attachments: [receipt]);
      await pumpSection(tester, fake);

      await tester.tap(byKey('attachments.remove.at1'));
      await tester.pumpAndSettle();
      expect(byKey('attachments.removeDialog'), findsOneWidget);
      expect(fake.removed, isEmpty);

      await tester.tap(byKey('attachments.removeConfirm'));
      await tester.pumpAndSettle();

      expect(fake.removed, ['at1']);
      expect(byKey('attachments.item.at1'), findsNothing);
      expect(byKey('attachments.empty'), findsOneWidget);
    });

    testWidgets('Given an attachment that is gone or another user\'s '
        'When it is removed '
        'Then it is presented as not found and the list is read again '
        '(AF-07)', (tester) async {
      final fake = FakeAttachments(
        attachments: [receipt],
        onRemove: () => const Failure(
          message: 'The attachment was not found.',
          kind: FailureKind.notFound,
        ),
      );
      await pumpSection(tester, fake);

      await tester.tap(byKey('attachments.remove.at1'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('attachments.removeConfirm'));
      await tester.pumpAndSettle();

      expect(
        textOf(tester, 'attachments.problem'),
        'The attachment was not found.',
      );
      expect(fake.listed, 2);
    });

    testWidgets('Given local mode '
        'When the attachments section is shown '
        'Then the add button is offered', (tester) async {
      await pumpSection(tester, FakeAttachments(), offline: true);

      expect(byKey('attachments.add'), findsOneWidget);
      expect(byKey('attachments.offline'), findsNothing);
    });

    testWidgets('Given local mode and a renamed file the core refuses '
        'When it is attached '
        'Then the core\'s reasons are shown as they were written', (
      tester,
    ) async {
      final dio = Dio(BaseOptions(baseUrl: 'core://fortuna/'))
        ..httpClientAdapter = FfiHttpClientAdapter(
          _RefusingDispatcher(const [
            'The document content does not match its declared content type.',
          ]),
        );
      await pumpSection(
        tester,
        FakeAttachments(),
        repository: HttpAttachmentRepository(dio),
        picker: FakePicker(() => picked('photo.pdf')),
        offline: true,
      );

      await tester.tap(byKey('attachments.add'));
      await tester.pumpAndSettle();

      expect(
        textOf(tester, 'attachments.problem'),
        'The document content does not match its declared content type.',
      );
    });

    test('Given local mode and the largest PDF an instance accepts '
        'When it is attached and downloaded '
        'Then the same bytes come back', () async {
      // The server's own limit (FORTUNA_UPLOAD_MAX_BYTES, 10 MB) is the
      // largest file that can be attached, so it is the one to round-trip.
      final bytes = Uint8List(AttachmentPolicy.maximumBytes);
      for (var i = 0; i < bytes.length; i += 4099) {
        bytes[i] = i % 251;
      }
      final dispatcher = _StoringDispatcher();
      final dio = Dio(BaseOptions(baseUrl: 'core://fortuna/'))
        ..httpClientAdapter = FfiHttpClientAdapter(dispatcher);
      final repository = HttpAttachmentRepository(dio);

      final uploaded = await repository.upload(
        't1',
        fileName: 'statement.pdf',
        bytes: bytes,
      );
      final downloaded = await repository.download('at1');

      expect(uploaded.isSuccess, isTrue);
      expect(downloaded, isA<Success<Uint8List>>());
      expect((downloaded as Success<Uint8List>).value, orderedEquals(bytes));
    });

    testWidgets('Given a deleted transaction '
        'When the section is shown '
        'Then its attachments are listed but none can be added', (
      tester,
    ) async {
      await pumpSection(
        tester,
        FakeAttachments(attachments: [receipt]),
        canAttach: false,
      );

      expect(byKey('attachments.item.at1'), findsOneWidget);
      expect(byKey('attachments.add'), findsNothing);
    });
  });
}
