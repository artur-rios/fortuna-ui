import 'dart:typed_data';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/navigation_shell.dart' show windowClassOf;
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/holdings/data/account_repository.dart';
import 'package:fortuna_ui/features/holdings/data/credit_card_repository.dart';
import 'package:fortuna_ui/features/ingestion/data/file_picker_service.dart';
import 'package:fortuna_ui/features/ingestion/data/import_upload_repository.dart';
import 'package:fortuna_ui/features/ingestion/ui/import_file_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/look_expectations.dart';
import '../holdings/accounts_test.dart' show FakeAccounts, account;
import '../holdings/credit_cards_test.dart' show card;
import '../transactions/record_transaction_test.dart' show FakeCards;

class _Picker implements FilePickerService {
  _Picker(this.next);

  PickedFile? Function() next;

  @override
  Future<PickedFile?> pickFile({required List<String> extensions}) async =>
      next();
}

class FakeUploads implements ImportUploadRepository {
  FakeUploads(this.next);

  Result<String> Function() next;
  final List<ImportRequest> requests = [];

  @override
  Future<Result<String>> upload(
    PendingUpload upload,
    ImportRequest request,
  ) async {
    requests.add(request);
    return next();
  }
}

Future<FakeUploads> pumpImport(
  WidgetTester tester, {
  PickedFile? Function()? picked,
  Result<String> Function()? uploadResult,
  List<FinancialAccount>? accounts,
  List<CreditCard>? cards,
  List<Override> extra = const [],

  /// Whether the window class is the app's own (compact below 840), as
  /// FortunaApp publishes it above the router, rather than Bifrost's
  /// fallback.
  bool appWindowClasses = false,
}) async {
  final uploads = FakeUploads(uploadResult ?? () => const Success('job-1'));
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      filePickerServiceProvider.overrideWithValue(
        _Picker(
          picked ??
              () => PickedFile(name: 'statement.xlsx', bytes: Uint8List(2048)),
        ),
      ),
      importUploadRepositoryProvider.overrideWithValue(uploads),
      accountRepositoryProvider.overrideWithValue(
        FakeAccounts(onList: () => Success(accounts ?? [account()])),
      ),
      creditCardRepositoryProvider.overrideWithValue(
        FakeCards(cards: cards ?? [card()]),
      ),
      ...extra,
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: const ImportFileScreen(),
        builder: appWindowClasses
            ? (context, child) => BifrostWindowClassScope(
                windowClass: windowClassOf(MediaQuery.sizeOf(context).width),
                child: child!,
              )
            : null,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return uploads;
}

/// Chooses [option] in the dropdown under [key].
Future<void> choose(WidgetTester tester, String key, String option) async {
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

/// Names the account and the three columns a workbook cannot do without.
Future<void> describeWorkbook(WidgetTester tester) async {
  await choose(tester, 'import.target', 'Everyday · BRL');
  await tester.enterText(find.byKey(const Key('import.dateColumn')), 'Date');
  await tester.enterText(
    find.byKey(const Key('import.amountColumn')),
    'Amount',
  );
  await tester.enterText(
    find.byKey(const Key('import.directionColumn')),
    'Type',
  );
}

void main() {
  group('ImportFileScreen', () {
    testWidgets('Given the screen '
        'When it settles '
        'Then both sources are offered with what each accepts', (tester) async {
      await pumpImport(tester);

      expect(find.text('Spreadsheet'), findsOneWidget);
      expect(find.text('Statement PDF'), findsOneWidget);
      expect(find.textContaining('Accepts .xlsx or .xls'), findsOneWidget);
      expect(find.textContaining('Accepts .pdf'), findsOneWidget);
      // The promise the whole use case rests on.
      expect(find.textContaining('uploaded exactly as it is'), findsOneWidget);
    });

    testWidgets('Given a chosen spreadsheet '
        'When it is picked '
        'Then it is offered for import', (tester) async {
      await pumpImport(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();

      expect(find.text('statement.xlsx'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Import this file'),
        findsOneWidget,
      );
    });

    testWidgets('Given the picker is cancelled '
        'When nothing is chosen '
        'Then no error appears (UC-32 AF-03)', (tester) async {
      await pumpImport(tester, picked: () => null);

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();

      expect(find.text('That file was not sent'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('Given a file of the wrong type '
        'When it is chosen '
        'Then the refusal names what is accepted (UC-32 AF-01)', (
      tester,
    ) async {
      await pumpImport(
        tester,
        picked: () => PickedFile(name: 'notes.pdf', bytes: Uint8List(10)),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();

      expect(find.text('That file was not sent'), findsOneWidget);
      expect(find.textContaining('.xlsx'), findsWidgets);
    });

    testWidgets('Given a chosen file and a refused one '
        'When their notices are shown '
        'Then each icon takes its tone: information for a file ready to '
        'send, error for one refused', (tester) async {
      var name = 'statement.xlsx';
      await pumpImport(
        tester,
        picked: () => PickedFile(name: name, bytes: Uint8List(10)),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();
      final ready = tester.widget<Icon>(
        find.byIcon(Icons.description_outlined),
      );
      final colors = BifrostColors.of(tester.element(find.byWidget(ready)));
      expect(ready.color, colors.info);

      name = 'notes.pdf';
      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Icon>(find.byIcon(Icons.block_outlined)).color,
        colors.error,
      );
    });

    testWidgets('Given the upload fails '
        'When it is reported '
        'Then the same file is offered again by name (UC-32 AF-04)', (
      tester,
    ) async {
      await pumpImport(
        tester,
        uploadResult: () => const Failure(
          message: 'The upload did not complete.',
          kind: FailureKind.unreachable,
        ),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();
      await describeWorkbook(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Import this file'));
      await tester.pumpAndSettle();

      expect(find.text('The import did not start'), findsOneWidget);
      expect(find.text('The upload did not complete.'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Try statement.xlsx again'),
        findsOneWidget,
      );
    });

    testWidgets('Given the core refuses the upload as not available offline '
        'When it is reported '
        "Then the core's reason is shown and the file is not offered again", (
      tester,
    ) async {
      await pumpImport(
        tester,
        uploadResult: () => const Failure(
          message:
              'File uploads are not available offline: POST '
              '/api/imports/excel.',
          kind: FailureKind.unavailableOffline,
        ),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();
      await describeWorkbook(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Import this file'));
      await tester.pumpAndSettle();

      expect(find.text('The import did not start'), findsOneWidget);
      expect(
        find.text(
          'File uploads are not available offline: POST /api/imports/excel.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('again'), findsNothing);
    });

    testWidgets('Given a successful upload '
        'When the API answers '
        'Then it says the job runs on the instance and survives leaving', (
      tester,
    ) async {
      await pumpImport(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();
      await describeWorkbook(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Import this file'));
      await tester.pumpAndSettle();

      expect(find.text('The import has started'), findsOneWidget);
      expect(find.textContaining('keeps going if you leave'), findsOneWidget);
    });

    testWidgets('Given a chosen workbook '
        'When its account and columns are given and it is imported '
        'Then they are sent with it, as the API requires (#112)', (
      tester,
    ) async {
      final uploads = await pumpImport(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();
      await describeWorkbook(tester);
      await tester.enterText(
        find.byKey(const Key('import.descriptionColumn')),
        'Memo',
      );
      await tester.tap(find.byKey(const Key('import.createCategories')));
      await tester.tap(find.byKey(const Key('import.submit')));
      await tester.pumpAndSettle();

      final request = uploads.requests.single;
      expect(request.target.id, 'a1');
      expect(request.target.kind, ImportTargetKind.account);
      expect(request.mapping!.fields, {
        'DateColumn': 'Date',
        'AmountColumn': 'Amount',
        'DirectionColumn': 'Type',
        'DescriptionColumn': 'Memo',
        'CreateMissingCategories': 'true',
      });
    });

    testWidgets('Given a chosen workbook '
        'When it is imported without its holding or a required column '
        'Then the form says what is missing and nothing is sent (#112)', (
      tester,
    ) async {
      final uploads = await pumpImport(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('import.submit')));
      await tester.pumpAndSettle();
      expect(
        find.text('Choose the account or card the transactions belong to.'),
        findsOneWidget,
      );

      await choose(tester, 'import.target', 'Everyday · BRL');
      await tester.enterText(
        find.byKey(const Key('import.dateColumn')),
        'Date',
      );
      await tester.tap(find.byKey(const Key('import.submit')));
      await tester.pumpAndSettle();
      expect(
        find.text('Name the column that holds the amount.'),
        findsOneWidget,
      );
      expect(uploads.requests, isEmpty);
    });

    testWidgets('Given a desktop window '
        'When the screen settles '
        'Then its column is at most a form\'s width, on the page\'s keyline', (
      tester,
    ) async {
      await pumpImport(tester);
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();

      final intro = tester.getTopLeft(
        find.textContaining('uploaded exactly as it is'),
      );
      final card = tester.getRect(
        find.ancestor(
          of: find.text('Spreadsheet'),
          matching: find.byType(Card),
        ),
      );
      final inset = pageInsetAt(tester, find.byType(ListView));
      expect(intro.dx, inset);
      expect(card.left, inset);
      expect(card.width, BifrostSizes.formMax);
    });

    testWidgets('Given a phone\'s width '
        'When the sources are offered '
        'Then each one\'s button is under its description, which keeps the '
        'card\'s width', (tester) async {
      await pumpImport(tester);
      tester.view.physicalSize = const Size(360, 1600);
      await tester.pumpAndSettle();

      final description = tester.getRect(
        find.textContaining('Accepts .xlsx or .xls'),
      );
      final button = tester.getRect(
        find.widgetWithText(FilledButton, 'Choose file').first,
      );
      expect(button.top, greaterThanOrEqualTo(description.bottom));
    });

    testWidgets('Given the Choose file button has focus in a wide window '
        'When the window narrows past the layout threshold '
        'Then the same button keeps its state and its focus', (tester) async {
      await pumpImport(tester, appWindowClasses: true);

      final button = find.widgetWithText(FilledButton, 'Choose file').first;
      final before = tester.state(button);
      Focus.of(tester.element(find.text('Choose file').first)).requestFocus();
      await tester.pump();
      expect(
        Focus.of(tester.element(find.text('Choose file').first)).hasFocus,
        isTrue,
      );

      tester.view.physicalSize = const Size(700, 1600);
      await tester.pumpAndSettle();

      // The narrow layout is the stacked one: the button under the words.
      final description = tester.getRect(
        find.textContaining('Accepts .xlsx or .xls'),
      );
      expect(
        tester.getRect(button).top,
        greaterThanOrEqualTo(description.bottom),
      );
      expect(tester.state(button), same(before));
      expect(
        Focus.of(tester.element(find.text('Choose file').first)).hasFocus,
        isTrue,
      );
    });

    testWidgets('Given a chosen workbook '
        'When it is ready '
        'Then its file\'s name is shown as data, in the mono style, and the '
        'import is the form\'s full width', (tester) async {
      await pumpImport(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.text('statement.xlsx')).style?.fontFamily,
        BifrostTextStyles.mono.fontFamily,
      );
      final target = tester.getRect(find.byKey(const Key('import.target')));
      final submit = tester.getRect(find.byKey(const Key('import.submit')));
      expect(submit.left, target.left);
      expect(submit.width, target.width);
    });

    testWidgets('Given a chosen workbook '
        'When it is imported without its holding '
        'Then the error\'s icon is beside the words, in the text colour', (
      tester,
    ) async {
      await pumpImport(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('import.submit')));
      await tester.pumpAndSettle();

      expectErrorLine(tester, find.byKey(const Key('import.requestError')));
    });

    testWidgets('Given a chosen invoice '
        'When its card is chosen and it is imported '
        'Then only cards were offered, and the card is sent (#112)', (
      tester,
    ) async {
      final uploads = await pumpImport(
        tester,
        picked: () => PickedFile(name: 'invoice.pdf', bytes: Uint8List(10)),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import.dateColumn')), findsNothing);
      await tester.tap(find.byKey(const Key('import.target')));
      await tester.pumpAndSettle();
      expect(find.text('Everyday · BRL'), findsNothing);
      await tester.tap(find.text('Everyday card · BRL (card)').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('import.submit')));
      await tester.pumpAndSettle();

      expect(uploads.requests.single.target.id, 'c1');
      expect(uploads.requests.single.mapping, isNull);
    });

    testWidgets('Given no credit card '
        'When an invoice is chosen '
        'Then the screen says to add one first rather than offering none', (
      tester,
    ) async {
      await pumpImport(
        tester,
        cards: const [],
        picked: () => PickedFile(name: 'invoice.pdf', bytes: Uint8List(10)),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Choose file').last);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import.noTarget')), findsOneWidget);
      expect(find.byKey(const Key('import.submit')), findsNothing);
    });
  });
}
