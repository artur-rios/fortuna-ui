import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/auth/data/local_account_repository.dart';
import 'package:fortuna_ui/features/local_copy/state/keep_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/keep_copy_screen.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:fortuna_ui/shared/widgets/entry_page.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/look_expectations.dart';
import '../support/fake_controllers.dart';

Finder _key(String key) => find.byKey(Key(key));

/// The overlay where the app puts it: above the router, over every screen.
Future<FakeKeepCopy> _pump(
  WidgetTester tester,
  KeepCopyState state, {
  int unsent = 0,
  int conflicts = 0,
}) async {
  final keep = FakeKeepCopy(state)
    ..unsent = unsent
    ..conflicts = conflicts;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [keepCopyControllerProvider.overrideWith(() => keep)],
      child: MaterialApp(
        builder: (context, child) => KeepCopyOverlay(child: child!),
        home: const Scaffold(body: Text('screens')),
      ),
    ),
  );
  // Not settled: the progress indicator never settles.
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return keep;
}

void main() {
  group("Keep this device's copy (UC-61)", () {
    testWidgets('Given the copy is being kept '
        'When its screen stands in for the screens '
        'Then it is framed as the entry screens are, with no way back in '
        'its bar', (tester) async {
      await _pump(tester, const KeepCopyTold(0));

      expect(
        find.ancestor(
          of: _key('localCopy.keep.name'),
          matching: find.byType(EntryPage),
        ),
        findsOneWidget,
      );
      final bar = tester.widget<AppBar>(
        find.descendant(
          of: _key('localCopy.keepCopy'),
          matching: find.byType(AppBar),
        ),
      );
      expect(bar.automaticallyImplyLeading, isFalse);
    });

    testWidgets('Given a refused secret '
        'When the form says why '
        "Then it is an error line: the error's icon beside words in another "
        'colour', (tester) async {
      await _pump(tester, const KeepCopyTold(0, reason: 'Too short.'));

      expectErrorLine(tester, _key('localCopy.keep.reason'));
    });

    testWidgets('GivenIdle_WhenShown_ThenScreensOnly (UC-61)', (tester) async {
      await _pump(tester, const KeepCopyIdle());

      expect(find.text('screens'), findsOneWidget);
      expect(_key('localCopy.keepCopy'), findsNothing);
    });

    testWidgets('GivenTold_WhenShown_ThenUnsentFixedTextAndForm (UC-61 '
        'step 1)', (tester) async {
      await _pump(tester, const KeepCopyTold(3));

      expect(_key('localCopy.keepCopy'), findsOneWidget);
      expect(
        find.text(
          "3 changes made on this device won't reach the server. They stay "
          'on this device.',
        ),
        findsOneWidget,
      );
      expect(_key('localCopy.keep.name'), findsOneWidget);
      expect(_key('localCopy.keep.secret'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('localCopy.keep.confirm'),
          matching: find.text("Keep this device's copy"),
        ),
        findsOneWidget,
      );
      expect(_key('localCopy.keep.cancel'), findsOneWidget);
    });

    testWidgets('GivenConflicts_WhenTold_ThenSaidApartAsNotKept (fortuna-docs '
        '#24 Q7)', (tester) async {
      await _pump(tester, const KeepCopyTold(2, conflicts: 1));

      expect(
        find.text(
          "2 changes made on this device won't reach the server. They stay "
          'on this device.',
        ),
        findsOneWidget,
      );
      expect(
        find.text("1 change the server refused won't be kept."),
        findsOneWidget,
      );
    });

    testWidgets('GivenOnlyConflicts_WhenTold_ThenNothingSaidToStay '
        '(fortuna-docs #24 Q7)', (tester) async {
      await _pump(tester, const KeepCopyTold(0, conflicts: 3));

      expect(find.textContaining('stay'), findsNothing);
      expect(
        find.text("3 changes the server refused won't be kept."),
        findsOneWidget,
      );
      expect(find.text(keepCopyExplained), findsOneWidget);
    });

    testWidgets('GivenCopyEndedWithConflicts_WhenTheAccountIsAsked_ThenThey'
        'AreSaidNotKept (fortuna-docs #24 Q7)', (tester) async {
      await _pump(tester, const KeepCopyNeedsAccount(), conflicts: 1);

      expect(
        find.text("1 change the server refused wasn't kept."),
        findsOneWidget,
      );
      expect(find.textContaining("won't be kept"), findsNothing);
    });

    testWidgets('GivenCopyEndedWithConflicts_WhenTheAccountIsAsked_ThenThe'
        'PluralIsSaid (fortuna-docs #24 Q7)', (tester) async {
      await _pump(tester, const KeepCopyNeedsAccount(), conflicts: 2);

      expect(
        find.text("2 changes the server refused weren't kept."),
        findsOneWidget,
      );
    });

    testWidgets('GivenNothingUnsent_WhenTold_ThenNoUnsentText (UC-61 step 1)', (
      tester,
    ) async {
      await _pump(tester, const KeepCopyTold(0));

      expect(find.textContaining("won't reach the server"), findsNothing);
      expect(find.text(keepCopyExplained), findsOneWidget);
    });

    testWidgets('GivenTold_WhenFormSubmitted_ThenKeptWithNameAndSecret '
        '(UC-61 step 2)', (tester) async {
      final keep = await _pump(tester, const KeepCopyTold(1));

      await tester.enterText(_key('localCopy.keep.name'), 'Ana');
      await tester.enterText(_key('localCopy.keep.secret'), 's3cret');
      await tester.tap(_key('localCopy.keep.confirm'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['keep:Ana:s3cret']);
    });

    testWidgets('GivenToldWithReason_WhenShown_ThenReason (UC-06 AF-01)', (
      tester,
    ) async {
      await _pump(tester, const KeepCopyTold(1, reason: enterAccountName));

      expect(find.text(enterAccountName), findsOneWidget);
    });

    testWidgets('GivenTold_WhenCancelled_ThenScreensBack (AF-01)', (
      tester,
    ) async {
      final keep = await _pump(tester, const KeepCopyTold(1));

      await tester.tap(_key('localCopy.keep.cancel'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['cancel']);
      expect(_key('localCopy.keepCopy'), findsNothing);
      expect(find.text('screens'), findsOneWidget);
    });

    testWidgets('GivenNeedsAccount_WhenShown_ThenFormWithReasonAndNoCancel '
        '(UC-61 AF, FR-SY-17)', (tester) async {
      final keep = await _pump(
        tester,
        const KeepCopyNeedsAccount(reason: 'Local accounts are turned off.'),
      );

      expect(find.text(keepCopyNeedsAccountText), findsOneWidget);
      expect(find.text('Local accounts are turned off.'), findsOneWidget);
      expect(_key('localCopy.keep.cancel'), findsNothing);

      await tester.enterText(_key('localCopy.keep.name'), 'Ana');
      await tester.enterText(_key('localCopy.keep.secret'), 's3cret');
      await tester.tap(_key('localCopy.keep.confirm'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['keep:Ana:s3cret']);
    });

    testWidgets('GivenNeedsSecret_WhenSubmitted_ThenCodesRenewedWithName'
        'AndSecret '
        '(UC-61, A63)', (tester) async {
      final keep = await _pump(
        tester,
        const KeepCopyNeedsSecret(reason: 'The secret is not right.'),
      );

      expect(find.text(keepCopyCodesNotConfirmed), findsOneWidget);
      expect(find.text('The secret is not right.'), findsOneWidget);
      expect(_key('localCopy.keep.cancel'), findsNothing);

      await tester.enterText(_key('localCopy.keep.name'), 'Ana');
      await tester.enterText(_key('localCopy.keep.secret'), 's3cret');
      await tester.tap(_key('localCopy.keep.confirm'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['renewCodes:Ana:s3cret']);
    });

    testWidgets('GivenNeedsSecret_WhenShown_ThenThreeWaysOut (UC-61, A66)', (
      tester,
    ) async {
      final keep = await _pump(tester, const KeepCopyNeedsSecret());

      expect(_key('localCopy.keep.confirm'), findsOneWidget);
      expect(_key('localCopy.keep.useCode'), findsOneWidget);
      expect(_key('localCopy.keep.withoutCodes'), findsOneWidget);

      await tester.tap(_key('localCopy.keep.useCode'));
      await tester.tap(_key('localCopy.keep.withoutCodes'));
      await tester.pump();

      expect(keep.calls, ['useRecoveryCode', 'askContinueWithoutCodes']);
    });

    testWidgets('GivenNeedsRecovery_WhenSubmitted_ThenRecoveredWithNameCode'
        'AndNewSecret (UC-61, A66)', (tester) async {
      final keep = await _pump(
        tester,
        const KeepCopyNeedsRecovery(reason: 'The code is spent.'),
      );

      expect(find.text(keepCopyRecoverExplained), findsOneWidget);
      expect(find.text('The code is spent.'), findsOneWidget);
      await tester.enterText(_key('localCopy.keep.name'), 'Ana');
      await tester.enterText(_key('localCopy.keep.code'), 'bbbb-2222');
      await tester.enterText(_key('localCopy.keep.secret'), 'n3w');
      await tester.tap(_key('localCopy.keep.confirm'));
      await tester.pump();
      // The entry screens' frame draws the brand above the form: on the
      // test's 600 px high window its last button is below the fold.
      await tester.ensureVisible(_key('localCopy.keep.withoutCodes'));
      await tester.pump();
      await tester.tap(_key('localCopy.keep.useSecret'));
      await tester.tap(_key('localCopy.keep.withoutCodes'));
      await tester.pump();

      expect(keep.calls, [
        'recover:Ana:bbbb-2222:n3w',
        'useSecret',
        'askContinueWithoutCodes',
      ]);
    });

    testWidgets('GivenSecretEntered_WhenSwitchedToTheCodeForm_ThenItsFields'
        'AreEmpty (T15)', (tester) async {
      final keep = await _pump(tester, const KeepCopyNeedsSecret());
      await tester.enterText(_key('localCopy.keep.secret'), 'old-secret');

      keep.become(const KeepCopyNeedsRecovery());
      await tester.pumpAndSettle();

      expect(find.text('old-secret'), findsNothing);
      await tester.enterText(_key('localCopy.keep.code'), 'bbbb-2222');
      await tester.enterText(_key('localCopy.keep.secret'), 'n3w');

      keep.become(const KeepCopyNeedsSecret());
      await tester.pumpAndSettle();

      expect(find.text('n3w'), findsNothing);
      expect(find.text('bbbb-2222'), findsNothing);
    });

    testWidgets('GivenConfirmWithoutCodes_WhenShown_ThenWarnedPlainlyAnd'
        'Continue (UC-61, A66)', (tester) async {
      final keep = await _pump(tester, const KeepCopyConfirmWithoutCodes());

      expect(find.text(keepCopyWithoutCodesWarning), findsOneWidget);
      await tester.tap(_key('localCopy.keep.back'));
      await tester.tap(_key('localCopy.keep.continueWithout'));
      await tester.pump();

      expect(keep.calls, ['useSecret', 'continueWithoutCodes']);
    });

    testWidgets('GivenCodesShown_WhenKeptAndContinued_ThenCodesConfirmed '
        '(UC-61 steps 4-5)', (tester) async {
      final keep = await _pump(
        tester,
        const KeepCopyCodesShown(
          CreatedLocalAccount(
            displayName: 'Ana',
            recoveryCodes: ['aaaa-1111', 'bbbb-2222'],
          ),
        ),
      );

      expect(find.textContaining('aaaa-1111'), findsOneWidget);
      await tester.tap(_key('localAccount.kept'));
      await tester.pump();
      await tester.tap(_key('localAccount.continue'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['confirmCodes']);
    });

    testWidgets('GivenWorking_WhenShown_ThenProgressOnly (UC-61)', (
      tester,
    ) async {
      await _pump(tester, const KeepCopyWorking());

      expect(find.text(keepCopyWorkingText), findsOneWidget);
      expect(_key('localCopy.keep.confirm'), findsNothing);
    });

    testWidgets('GivenFailedAfterAccount_WhenTryAgain_ThenRetried (UC-61)', (
      tester,
    ) async {
      final keep = await _pump(
        tester,
        const KeepCopyFailed(
          Failure(message: 'Not signed out.', kind: FailureKind.serverError),
          retry: true,
        ),
      );

      expect(find.text('Not signed out.'), findsOneWidget);
      expect(_key('localCopy.keep.close'), findsNothing);
      await tester.tap(_key('localCopy.keep.retry'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['retry']);
    });

    testWidgets('GivenFailedBeforeEnd_WhenClosed_ThenScreensBack (UC-61)', (
      tester,
    ) async {
      final keep = await _pump(
        tester,
        const KeepCopyFailed(
          Failure(message: keepCopyBusy, kind: FailureKind.unreachable),
        ),
      );

      await tester.tap(_key('localCopy.keep.close'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['cancel']);
      expect(find.text('screens'), findsOneWidget);
    });

    testWidgets('GivenDoneWithMessage_WhenShown_ThenMessageAndClose (UC-61)', (
      tester,
    ) async {
      final keep = await _pump(
        tester,
        const KeepCopyDone(message: keepCopySignInText),
      );

      expect(find.text(keepCopySignInText), findsOneWidget);
      await tester.tap(_key('localCopy.keep.close'));
      await tester.pumpAndSettle();

      expect(keep.calls, ['cancel']);
    });

    testWidgets('GivenDone_WhenShown_ThenScreensOnly (UC-61 step 6)', (
      tester,
    ) async {
      await _pump(tester, const KeepCopyDone());

      expect(_key('localCopy.keepCopy'), findsNothing);
    });
  });
}
