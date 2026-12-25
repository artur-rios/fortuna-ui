/// The app's dialogs follow its one window class: below the wide layout
/// (840 px, where the bottom bar shows) a confirmation is a bottom sheet and
/// a form is full screen; from it both are a centred dialog. Drawn in the
/// real app, at a phone's size and a desktop's, through the categories'
/// delete confirmation and their editor.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/lifecycle/data/deleted_record_repository.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_fixtures.dart';

const _phone = Size(360, 760);
const _desktop = Size(1280, 800);

Future<void> _open(
  WidgetTester tester,
  Size size, {
  Brightness brightness = Brightness.light,
  String at = '/categories',
  List<Override>? repositories,
}) async {
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  unansweredCalls.clear();
  final container = fixtureContainer(
    repositories: repositories ?? fixtureRepositories(),
  );
  addTearDown(container.dispose);
  await pumpFixtureApp(tester, container, at: at, session: owner, size: size);
}

Future<void> _tapTooltip(WidgetTester tester, String tooltip) async {
  final target = find.byTooltip(tooltip);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// The delete confirmation's text, for a category with others beneath it.
const _deleteText =
    'It has 3 categories beneath it. It can be restored afterwards.';

void main() {
  group('A confirmation', () {
    for (final brightness in Brightness.values) {
      testWidgets('Given a phone in the ${brightness.name} theme '
          'When a delete is asked about '
          'Then it is a bottom sheet over the bottom bar, with the same '
          'title, text and buttons stacked full width, the confirm lowest', (
        tester,
      ) async {
        await _open(tester, _phone, brightness: brightness);

        await _tapTooltip(tester, 'Delete Housing');

        final sheet = find.byType(BottomSheet);
        expect(sheet, findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.descendant(of: sheet, matching: find.text('Delete Housing?')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.text(_deleteText)),
          findsOneWidget,
        );
        final cancel = find.descendant(
          of: sheet,
          matching: find.widgetWithText(TextButton, 'Cancel'),
        );
        final delete = find.descendant(
          of: sheet,
          matching: find.widgetWithText(FilledButton, 'Delete'),
        );
        expect(cancel, findsOneWidget);
        expect(delete, findsOneWidget);
        expect(
          tester.getTopLeft(delete).dy,
          greaterThan(tester.getTopLeft(cancel).dy),
        );
        expect(tester.getSize(delete).width, tester.getSize(cancel).width);
        expect(
          tester.getSize(delete).width,
          greaterThan(_phone.width / 2),
          reason: 'stacked full width',
        );
        // Its surface is the theme's sheet's.
        final material = tester.widget<Material>(
          find.descendant(of: sheet, matching: find.byType(Material)).first,
        );
        expect(
          material.color,
          Theme.of(tester.element(sheet)).bottomSheetTheme.modalBackgroundColor,
        );
        // Opened on the root navigator, as the dialog was: its barrier
        // covers the shell's bottom bar too.
        expect(find.byType(NavigationBar).hitTestable(), findsNothing);
        expect(tester.takeException(), isNull);
        expect(unansweredCalls, isEmpty);
      });
    }

    testWidgets('Given a phone '
        'When the delete sheet is dragged down '
        'Then it closes, and nothing is deleted', (tester) async {
      await _open(tester, _phone);
      await _tapTooltip(tester, 'Delete Housing');

      await tester.fling(
        find.text('Delete Housing?'),
        const Offset(0, 600),
        2000,
      );
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Delete Housing?'), findsNothing);
      expect(find.text('Housing'), findsWidgets);
      expect(unansweredCalls, isEmpty, reason: 'nothing was sent');
    });

    testWidgets('Given a desktop '
        'When a delete is asked about '
        'Then it is a centred dialog', (tester) async {
      await _open(tester, _desktop);

      await _tapTooltip(tester, 'Delete Housing');

      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        find.descendant(of: dialog, matching: find.text('Delete Housing?')),
        findsOneWidget,
      );
      expect(tester.getCenter(dialog).dx, moreOrLessEquals(_desktop.width / 2));
    });
  });

  group('A keyed confirmation', () {
    for (final (choice, purged) in <(String, List<String>)>[
      ('deleted.purge.cancel', <String>[]),
      ('deleted.purge.proceed', <String>['d3']),
    ]) {
      testWidgets('Given a phone '
          "When a permanent removal is asked about and '$choice' is chosen "
          'Then its sheet holds the keyed buttons, and the purge follows the '
          'choice', (tester) async {
        final deleted = _RecordingDeleted();
        await _open(
          tester,
          _phone,
          at: '/deleted',
          repositories: fixtureRepositories(deleted: deleted),
        );

        final opener = find.byKey(const Key('deleted.purge.d3'));
        await tester.ensureVisible(opener);
        await tester.pumpAndSettle();
        await tester.tap(opener);
        await tester.pumpAndSettle();

        final sheet = find.byType(BottomSheet);
        expect(sheet, findsOneWidget);
        expect(
          find.descendant(
            of: sheet,
            matching: find.byKey(const Key('deleted.purge.confirm')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sheet,
            matching: find.byKey(const Key('deleted.purge.cannotBeUndone')),
          ),
          findsOneWidget,
        );
        final cancel = find.descendant(
          of: sheet,
          matching: find.byKey(const Key('deleted.purge.cancel')),
        );
        final proceed = find.descendant(
          of: sheet,
          matching: find.byKey(const Key('deleted.purge.proceed')),
        );
        expect(tester.widget(cancel), isA<TextButton>());
        expect(tester.widget(proceed), isA<FilledButton>());
        expect(
          tester.getTopLeft(proceed).dy,
          greaterThan(tester.getTopLeft(cancel).dy),
        );

        await tester.tap(find.byKey(Key(choice)));
        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsNothing);
        expect(deleted.purged, purged);
        expect(tester.takeException(), isNull);
        expect(unansweredCalls, isEmpty);
      });
    }
  });

  group('A form', () {
    testWidgets('Given a phone '
        'When the category editor opens '
        'Then it fills the window, with a close button, its title, its '
        'fields and Save lowest, and nothing overflows', (tester) async {
      await _open(tester, _phone);

      await _tapTooltip(tester, 'Edit Groceries');

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      final dialog = find.byType(Dialog);
      expect(dialog, findsOneWidget);
      expect(tester.getSize(dialog), _phone);
      final close = find.descendant(
        of: dialog,
        matching: find.widgetWithIcon(IconButton, Icons.close),
      );
      expect(close, findsOneWidget);
      expect(tester.widget<IconButton>(close).tooltip, 'Close');
      expect(
        find.descendant(
          of: find.descendant(of: dialog, matching: find.byType(AppBar)),
          matching: find.text('Edit Groceries'),
        ),
        findsOneWidget,
      );
      final name = find.descendant(
        of: dialog,
        matching: find.widgetWithText(TextFormField, 'Name'),
      );
      expect(name, findsOneWidget);
      final save = find.widgetWithText(FilledButton, 'Save');
      final cancel = find.widgetWithText(TextButton, 'Cancel');
      expect(
        tester.getTopLeft(save).dy,
        greaterThan(tester.getTopLeft(cancel).dy),
      );
      expect(
        tester.getBottomLeft(save).dy,
        greaterThan(_phone.height - 100),
        reason: 'the primary action is at the bottom of the window',
      );
      expect(tester.getBottomLeft(save).dy, lessThanOrEqualTo(_phone.height));

      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(unansweredCalls, isEmpty, reason: 'nothing was sent');
    });

    testWidgets('Given a desktop '
        'When the category editor opens '
        'Then it is a centred dialog', (tester) async {
      await _open(tester, _desktop);

      await _tapTooltip(tester, 'Edit Groceries');

      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('Edit Groceries')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      final surface = find
          .descendant(of: dialog, matching: find.byType(Material))
          .first;
      expect(
        tester.getSize(surface).width,
        lessThanOrEqualTo(BifrostSizes.dialogMax),
      );
    });

    testWidgets('Given a phone '
        'When a new recurring commitment is opened '
        'Then it fills the window with a close button, its whole title on '
        'up to two lines, and Create lowest', (tester) async {
      await _open(tester, _phone, at: '/recurring');

      final opener = find.byKey(const Key('recurring.add'));
      await tester.tap(opener);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(BottomSheet), findsNothing);
      final dialog = find.byType(Dialog);
      expect(dialog, findsOneWidget);
      expect(tester.getSize(dialog), _phone);
      expect(
        find.descendant(
          of: dialog,
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
        findsOneWidget,
      );
      final title = find.descendant(
        of: find.descendant(of: dialog, matching: find.byType(AppBar)),
        matching: find.text('New recurring commitment'),
      );
      expect(title, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: title, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      final create = find.widgetWithText(FilledButton, 'Create');
      final cancel = find.widgetWithText(TextButton, 'Cancel');
      expect(
        tester.getTopLeft(create).dy,
        greaterThan(tester.getTopLeft(cancel).dy),
      );
      expect(tester.getBottomLeft(create).dy, lessThanOrEqualTo(_phone.height));
      expect(unansweredCalls, isEmpty);
    });

    testWidgets('Given a half-filled editor on a phone '
        'When the window grows past the wide layout '
        'Then it stays full screen, and what was typed is kept', (
      tester,
    ) async {
      await _open(tester, _phone);
      await _tapTooltip(tester, 'Edit Groceries');
      final name = find.widgetWithText(TextFormField, 'Name');
      await tester.enterText(name, 'Groceries and market');
      await tester.pump();

      tester.view.physicalSize = _desktop;
      await tester.pumpAndSettle();

      expect(tester.getSize(find.byType(Dialog)), _desktop);
      expect(find.text('Groceries and market'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

/// The deleted records the fixtures hold, purges recorded and answered.
class _RecordingDeleted implements DeletedRecordRepository {
  final purged = <String>[];

  @override
  Future<Result<List<DeletedRecord>>> list() async => const Success([
    DeletedRecord(
      id: 'd3',
      kind: RecordKind.account,
      label: 'Old savings',
      detail: 'Savings · BRL',
    ),
  ]);

  @override
  Future<Result<void>> restore(DeletedRecord record) async =>
      const Success(null);

  @override
  Future<Result<void>> purge(DeletedRecord record) async {
    purged.add(record.id);
    return const Success(null);
  }
}
