import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';
import 'package:fortuna_ui/features/billing/ui/data_move_screens.dart';
import 'package:material_ui/material_ui.dart';

import '../support/data_move_rig.dart';

Future<DataMoveRig> _pump(WidgetTester tester, Widget home) async {
  final rig = DataMoveRig();
  addTearDown(rig.container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: rig.container,
      child: MaterialApp(home: home),
    ),
  );
  await tester.pumpAndSettle();
  return rig;
}

Future<void> _credentials(
  WidgetTester tester, {
  required String name,
  required String password,
}) async {
  await tester.enterText(find.byKey(const Key('billing.move.name')), name);
  await tester.enterText(
    find.byKey(const Key('billing.move.password')),
    password,
  );
  await tester.tap(find.byKey(const Key('billing.move.submit')));
  await tester.pumpAndSettle();
}

void main() {
  group('Data move screens', () {
    testWidgets('GivenServerHoldsDataAndLocalAccount_WhenShellShown_Then'
        'QuestionInPlaceOfScreens (FR-BL-15)', (tester) async {
      final rig = await _pump(
        tester,
        const LocalDataGate(child: Text('screens', key: Key('screens'))),
      );

      expect(find.byKey(const Key('screens')), findsNothing);
      expect(find.byKey(const Key('billing.move.saveLocal')), findsOneWidget);
      expect(find.byKey(const Key('billing.move.backToLocal')), findsOneWidget);

      await tester.tap(find.byKey(const Key('billing.move.saveLocal')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'correct horse');

      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
      expect(rig.saver.saved.single.bytes, localBytes);

      await tester.tap(find.byKey(const Key('billing.move.continue')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('screens')), findsOneWidget);
    });

    testWidgets('GivenQuestion_WhenBackToLocalChosen_ThenLocalMode', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const LocalDataGate(child: Text('screens', key: Key('screens'))),
      );

      await tester.tap(find.byKey(const Key('billing.move.backToLocal')));
      await tester.pumpAndSettle();

      expect(rig.mode, AppMode.local);
      expect(rig.session, isA<SignedOut>());
    });

    testWidgets('GivenWrongPassword_WhenMovingUp_ThenCoreMessageAndPrompt'
        'Again (Review Focus 3)', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.moveUp),
      );

      await tester.tap(find.byKey(const Key('billing.move.moveUp')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'wrong');

      expect(find.byKey(const Key('billing.move.error')), findsOneWidget);
      expect(find.text(coreWrongSecret), findsOneWidget);
      expect(find.byKey(const Key('billing.move.password')), findsOneWidget);

      await _credentials(tester, name: 'Ana', password: 'correct horse');

      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
      expect(rig.serverImports.received, hasLength(1));
    });

    testWidgets('GivenImportRunning_WhenMovingUp_ThenProgressShown', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.moveUp),
      );
      final hold = Completer<void>();
      rig.serverImports.hold = hold.future;

      await tester.tap(find.byKey(const Key('billing.move.moveUp')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('billing.move.name')), 'Ana');
      await tester.enterText(
        find.byKey(const Key('billing.move.password')),
        'correct horse',
      );
      await tester.tap(find.byKey(const Key('billing.move.submit')));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('billing.move.progress')), findsOneWidget);

      hold.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
    });

    testWidgets('GivenServerRefusesQuota_WhenMovingUp_ThenReasonAndWayBack'
        'ToLocal (AF-06)', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.moveUp),
      );
      rig.serverImports.result = const Failure(
        message: 'Your plan stores 1 GB of attachments.',
        kind: FailureKind.tooLarge,
        code: 'attachment-quota',
      );

      await tester.tap(find.byKey(const Key('billing.move.moveUp')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'correct horse');

      expect(find.byKey(const Key('billing.move.failed')), findsOneWidget);
      expect(
        find.text('Your plan stores 1 GB of attachments.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('billing.move.retry')), findsOneWidget);
      expect(find.byKey(const Key('billing.move.backToLocal')), findsOneWidget);
      expect(find.byKey(const Key('billing.move.startEmpty')), findsOneWidget);
    });

    testWidgets('GivenNoLocalAccount_WhenTakingDown_ThenRecoveryCodesShown'
        'BeforeLocalMode (UC-53 step 3)', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.takeDown),
      );
      rig.core.accountExists = false;

      await tester.tap(find.byKey(const Key('billing.move.takeDown')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billing.move.createsAccount')), findsOne);
      await _credentials(tester, name: 'Bia', password: 'new secret');

      expect(find.byKey(const Key('localAccount.codes')), findsOneWidget);
      expect(find.textContaining('AAAA-BBBB'), findsOneWidget);
      expect(rig.mode, AppMode.connected);

      await tester.tap(find.byKey(const Key('localAccount.kept')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('localAccount.continue')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('billing.move.done')), findsOneWidget);
      expect(rig.mode, AppMode.local);
    });

    testWidgets('GivenSaveDialogClosed_WhenTakingDown_ThenNothingChangedAnd'
        'OfferStays (Review Focus 4)', (tester) async {
      final rig = await _pump(
        tester,
        const DataMoveScreen(kind: DataMoveKind.takeDown),
      );
      rig.saver.closes = true;

      await tester.tap(find.byKey(const Key('billing.move.takeDown')));
      await tester.pumpAndSettle();
      await _credentials(tester, name: 'Ana', password: 'correct horse');

      expect(find.byKey(const Key('billing.move.nothingChanged')), findsOne);
      expect(find.byKey(const Key('billing.move.takeDown')), findsOneWidget);
      expect(rig.mode, AppMode.connected);
      expect(rig.core.imports, isEmpty);
    });
  });
}
