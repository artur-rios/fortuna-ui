import 'dart:convert';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/theme.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_sign_out.dart';
import 'package:fortuna_ui/features/local_copy/state/held_sign_in.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/copy_sign_out_dialog.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/copy_instance.dart';
import '../support/fake_controllers.dart';
import '../support/replica_rig.dart';

const _copySubject = 'subject-1';

SignedIn _session({ServerSession server = ServerSession.verified}) => SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: _copySubject,
  server: server,
);

String _tokenFor(String subject) {
  String segment(Map<String, Object?> claims) =>
      base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');
  return '${segment({'alg': 'none'})}.'
      '${segment({'id': subject, 'role': 1, 'exp': 4102444800})}.signature';
}

/// The instance once the copy is gone.
class _NoCopy extends InstanceConfigController {
  @override
  InstanceConfig build() => const InstanceConfig(
    address: copyAddress,
    mode: AppMode.connected,
    coreLibrary: CoreLibraryAvailability.available,
  );
}

Finder _key(String key) => find.byKey(Key(key));

/// The sign-out control's host: a button that signs out of the device, and
/// the held sign-in's notice over every screen, as the app has it.
Future<ProviderContainer> _pump(
  WidgetTester tester, {
  CopySignOutController? signOut,
  FakeReplica? replica,
  bool holdsCopy = true,
  SessionState? session,
  PreferencesStore? preferences,
  ThemeData? theme,
}) async {
  final container = ProviderContainer(
    overrides: [
      if (preferences != null)
        preferencesStoreProvider.overrideWithValue(preferences),
      instanceConfigProvider.overrideWith(
        () => holdsCopy ? CopyInstance(_copySubject) : _NoCopy(),
      ),
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      sessionProvider.overrideWith(() => FixedSession(session ?? _session())),
      syncControllerProvider.overrideWith(
        () => FakeSync(const SyncStatus(SyncPhase.waiting, pending: 1)),
      ),
      if (signOut != null)
        copySignOutControllerProvider.overrideWith(() => signOut),
      if (replica != null)
        replicaRepositoryProvider.overrideWith((ref) => replica),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme,
        builder: (context, child) => HeldSignInNotice(child: child!),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Center(
              child: TextButton(
                key: const Key('test.signOut'),
                onPressed: () => signOutOfDevice(context, ref),
                child: const Text('Sign out of the device'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return container;
}

void main() {
  group('Signing out of a device holding a copy (UC-60)', () {
    testWidgets('GivenOnline_WhenAsked_ThenSendThemSaveAndCancelOffered '
        '(UC-60 AF-01)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 3,
            canSend: true,
            forAnotherSubject: false,
          ),
        );
      await _pump(tester, signOut: signOut);

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      expect(signOut.calls, ['begin']);
      expect(
        find.text("3 changes haven't reached the server."),
        findsOneWidget,
      );
      expect(find.text(sendThemLabel), findsOneWidget);
      expect(find.text(saveCopyAndSignOutLabel), findsOneWidget);
      expect(find.text(cancelLabel), findsOneWidget);
      expect(find.text(signInHeldByCopy), findsNothing);

      await tester.tap(_key('localCopy.signOut.send'));
      await tester.tap(_key('localCopy.signOut.save'));
      await tester.pump();
      expect(signOut.calls, ['begin', 'sendThem', 'saveAndSignOut']);

      await tester.tap(_key('localCopy.signOut.cancel'));
      await tester.pumpAndSettle();
      expect(signOut.calls.last, 'cancel');
      expect(_key('localCopy.signOut'), findsNothing, reason: 'closed');
    });

    testWidgets('GivenAnotherTabTookACopy_WhenSignedOut_ThenTheCopy'
        'SignOutAsks (I3, A72)', (tester) async {
      final preferences = InMemoryPreferencesStore();
      final signOut = FakeCopySignOut();
      await _pump(
        tester,
        signOut: signOut,
        holdsCopy: false,
        preferences: preferences,
      );
      await tester.runAsync(
        () => preferences.write(
          PreferenceKey.localCopy,
          jsonEncode(
            const LocalCopyMarker(
              address: copyAddress,
              subject: _copySubject,
            ).toJson(),
          ),
        ),
      );

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      expect(signOut.calls, ['begin'], reason: 'not a plain sign-out');
    });

    testWidgets('GivenKeyLost_WhenAsked_ThenWarnedAndDiscardOffered '
        '(C2, A69)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(const CopySignOutKeyLost());
      await _pump(tester, signOut: signOut);

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      expect(find.text(copyKeyLostText), findsOneWidget);
      expect(find.text(discardLostCopyWarning), findsOneWidget);
      expect(find.text(sendThemLabel), findsNothing);
      await tester.tap(_key('localCopy.signOut.discardLost'));
      await tester.pump();
      expect(signOut.calls, ['begin', 'discardLostAndSignOut']);
    });

    testWidgets('GivenOneUnsent_WhenAsked_ThenTheCountIsSingular '
        '(UC-60 AF-01)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 1,
            canSend: true,
            forAnotherSubject: false,
          ),
        );
      await _pump(tester, signOut: signOut);

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      expect(find.text("1 change hasn't reached the server."), findsOneWidget);
    });

    testWidgets('GivenOffline_WhenAsked_ThenSendThemDisabled (UC-60 AF-01)', (
      tester,
    ) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: false,
            forAnotherSubject: false,
          ),
        );
      await _pump(tester, signOut: signOut);

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      final send = tester.widget<ButtonStyleButton>(
        _key('localCopy.signOut.send'),
      );
      expect(send.onPressed, isNull, reason: 'shown, not offered');
      expect(find.text(sendingNeedsConnection), findsOneWidget);
      expect(_key('localCopy.signOut.save'), findsOneWidget);
    });

    testWidgets('GivenAskedAgain_WhenShown_ThenTheReasonIsSaid '
        '(UC-60 AF-02, A56)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: true,
            forAnotherSubject: false,
            reason: changedSinceAsked,
          ),
        );
      await _pump(tester, signOut: signOut);

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      expect(find.text(changedSinceAsked), findsOneWidget);
      expect(
        find.text("2 changes haven't reached the server."),
        findsOneWidget,
      );
    });

    testWidgets('GivenSignOutDone_WhenIdleAgain_ThenTheDialogCloses '
        '(UC-60 main flow)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(const CopySignOutWorking());
      await _pump(tester, signOut: signOut);

      await tester.tap(_key('test.signOut'));
      await tester.pump();
      await tester.pump();
      expect(find.text(signingOutText), findsOneWidget);

      signOut.become(const CopySignOutIdle());
      await tester.pumpAndSettle();

      expect(_key('localCopy.signOut'), findsNothing);
      expect(_key('test.signOut'), findsOneWidget, reason: 'nothing else');
    });

    testWidgets('GivenEraseFails_WhenShown_ThenStillSignedInWithReason '
        '(UC-60, BR-50)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutFailed('The core could not end the copy.'),
        );
      await _pump(tester, signOut: signOut);

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      expect(find.text(notSignedOutText), findsOneWidget);
      expect(find.text('The core could not end the copy.'), findsOneWidget);

      await tester.tap(_key('localCopy.signOut.close'));
      await tester.pumpAndSettle();
      expect(signOut.calls.last, 'cancel');
      expect(_key('localCopy.signOut'), findsNothing);
    });

    testWidgets('GivenWebSave_WhenAskedToConfirm_ThenSavedOrNotSaved '
        '(UC-60 AF-03)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) =>
            c.become(const CopySignOutConfirmSave('copy-2026-12-21.zip'));
      await _pump(tester, signOut: signOut);

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      expect(find.text(confirmSaveText('copy-2026-12-21.zip')), findsOneWidget);
      await tester.tap(_key('localCopy.signOut.saved'));
      await tester.tap(_key('localCopy.signOut.notSaved'));
      await tester.pump();
      expect(signOut.calls, ['begin', 'confirmSaved', 'declineSaved']);
    });
  });

  group('Another account signing in over the copy (UC-60 AF-04)', () {
    testWidgets('GivenNoHeldSignIn_WhenShown_ThenNoNotice (UC-60 AF-04)', (
      tester,
    ) async {
      final signOut = FakeCopySignOut();
      await _pump(tester, signOut: signOut);

      expect(_key('localCopy.heldSignIn'), findsNothing);
      expect(signOut.calls, isEmpty);
    });

    testWidgets('GivenAnotherSubjectHeld_WhenAsked_ThenNoSendThem '
        '(UC-60 AF-04)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: false,
            forAnotherSubject: true,
          ),
        );
      final container = await _pump(tester, signOut: signOut);

      container
          .read(heldSignInProvider.notifier)
          .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
      await tester.pumpAndSettle();

      expect(signOut.calls, ['begin'], reason: 'asked as the hold came');
      expect(_key('localCopy.heldSignIn'), findsOneWidget);
      expect(find.text(signInHeldByCopy), findsOneWidget);
      expect(
        find.text("2 changes haven't reached the server."),
        findsOneWidget,
      );
      expect(find.text(sendThemLabel), findsNothing, reason: 'FR-SE-36');
      expect(_key('localCopy.signOut.send'), findsNothing);

      await tester.tap(_key('localCopy.signOut.save'));
      await tester.pump();
      expect(signOut.calls.last, 'saveAndSignOut');
    });

    testWidgets('Given another account\'s sign-in held over the copy '
        'When its notice is drawn '
        "Then it is drawn as the theme's dialogs are, at most a dialog's "
        'width', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: false,
            forAnotherSubject: true,
          ),
        );
      final container = await _pump(tester, signOut: signOut);
      container
          .read(heldSignInProvider.notifier)
          .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
      await tester.pumpAndSettle();

      final notice = _key('localCopy.heldSignIn');
      final dialogs = DialogTheme.of(tester.element(notice));
      final material = tester.widget<Material>(notice);
      expect(material.color, dialogs.backgroundColor);
      expect(material.shape, dialogs.shape);
      expect(material.borderRadius, isNull);
      expect(
        tester.getSize(notice).width,
        lessThanOrEqualTo(BifrostSizes.dialogMax),
      );
    });

    for (final theme in [FortunaTheme.light(), FortunaTheme.dark()]) {
      testWidgets('Given another account\'s sign-in held over the copy '
          'When its notice is drawn in the ${theme.brightness.name} theme '
          "Then it takes the dialog theme's surface, shape and lift", (
        tester,
      ) async {
        final signOut = FakeCopySignOut()
          ..onBegin = (c) => c.become(
            const CopySignOutAsk(
              unsent: 2,
              canSend: false,
              forAnotherSubject: true,
            ),
          );
        final container = await _pump(tester, signOut: signOut, theme: theme);
        container
            .read(heldSignInProvider.notifier)
            .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
        await tester.pumpAndSettle();

        final notice = _key('localCopy.heldSignIn');
        final material = tester.widget<Material>(notice);
        expect(material.color, theme.dialogTheme.backgroundColor);
        expect(material.shape, theme.dialogTheme.shape);
        expect(material.elevation, theme.dialogTheme.elevation);
        expect(material.elevation, greaterThan(0));
      });
    }

    // Not a bottom sheet on a phone: the sign-out closes it itself once
    // done, and nothing but its own buttons and Back (its Cancel) may.
    testWidgets('Given a phone-sized window '
        'When signing out asks about the copy '
        'Then the question is a centred dialog that a tap outside does not '
        'close', (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 3,
            canSend: true,
            forAnotherSubject: false,
          ),
        );
      await _pump(tester, signOut: signOut, theme: FortunaTheme.light());

      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      final surface = find
          .descendant(of: dialog, matching: find.byType(Material))
          .first;
      expect(tester.getCenter(surface), const Offset(180, 380));
      expect(tester.getSize(surface).width, lessThan(360));

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(180, 200), const Offset(0, 500));
      await tester.pumpAndSettle();

      expect(_key('localCopy.signOut'), findsOneWidget);
      expect(signOut.calls, ['begin']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('GivenAnotherSubjectHeldNothingUnsent_WhenAsked_ThenSignOut'
        'Offered (UC-60 AF-04)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 0,
            canSend: false,
            forAnotherSubject: true,
          ),
        );
      final container = await _pump(tester, signOut: signOut);

      container
          .read(heldSignInProvider.notifier)
          .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
      await tester.pumpAndSettle();

      expect(find.textContaining("haven't reached"), findsNothing);
      await tester.tap(_key('localCopy.signOut.signOut'));
      await tester.pump();
      expect(signOut.calls.last, 'signOut');
    });

    testWidgets('GivenAnotherSubjectHeld_WhenEraseFails_ThenReasonAndCancel '
        '(UC-60 AF-04, BR-50)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutFailed('The core could not end the copy.'),
        );
      final container = await _pump(tester, signOut: signOut);

      container
          .read(heldSignInProvider.notifier)
          .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
      await tester.pumpAndSettle();

      expect(find.text('The core could not end the copy.'), findsOneWidget);
      await tester.tap(_key('localCopy.signOut.cancel'));
      await tester.pump();
      expect(signOut.calls.last, 'cancel');
    });

    testWidgets('GivenCopyErasedButSessionNotEnded_WhenHeld_ThenTheFailure'
        'StaysShown (UC-60 AF-04, UC-12 AF-04)', (tester) async {
      final signOut = FakeCopySignOut(
        const CopySignOutFailed('Your session could not be ended.'),
      );
      final container = await _pump(tester, signOut: signOut, holdsCopy: false);

      container
          .read(heldSignInProvider.notifier)
          .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
      await tester.pumpAndSettle();

      expect(find.text('Your session could not be ended.'), findsOneWidget);
      expect(signOut.calls, isEmpty, reason: 'no copy to ask about');
      await tester.tap(_key('localCopy.signOut.cancel'));
      await tester.pump();
      expect(signOut.calls, ['cancel']);
    });

    testWidgets('GivenAnotherSubjectHeld_WhenCancelled_ThenTokenDroppedCopy'
        'Kept (UC-60 AF-04)', (tester) async {
      final replica = FakeReplica([])..write();
      final container = await _pump(
        tester,
        replica: replica,
        session: _session(server: ServerSession.ended),
      );

      container
          .read(heldSignInProvider.notifier)
          .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
      await tester.pumpAndSettle();
      expect(find.text("1 change hasn't reached the server."), findsOneWidget);

      await tester.tap(_key('localCopy.signOut.cancel'));
      await tester.pumpAndSettle();

      expect(container.read(heldSignInProvider), isNull);
      expect(_key('localCopy.heldSignIn'), findsNothing);
      expect(container.read(instanceConfigProvider).holdsLocalCopy, isTrue);
      expect(replica.ends, isEmpty);
      expect(
        (container.read(sessionProvider) as SignedIn).subjectReference,
        _copySubject,
      );
    });
  });

  group('Fix round 1', () {
    testWidgets('GivenSignInHeld_WhenOwnDialogAsks_ThenNoSendThem '
        '(UC-60 AF-04, FR-SE-36)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: true,
            forAnotherSubject: false,
          ),
        );
      final container = await _pump(tester, signOut: signOut);
      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();
      expect(_key('localCopy.signOut.send'), findsOneWidget);

      container
          .read(heldSignInProvider.notifier)
          .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
      await tester.pumpAndSettle();

      expect(_key('localCopy.signOut.send'), findsNothing);
    });

    testWidgets('GivenAsked_WhenBackPressed_ThenCancelled (UC-60 AF-01)', (
      tester,
    ) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: true,
            forAnotherSubject: false,
          ),
        );
      await _pump(tester, signOut: signOut);
      await tester.tap(_key('test.signOut'));
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(signOut.calls, ['begin', 'cancel']);
      expect(_key('localCopy.signOut'), findsNothing);
    });

    testWidgets('GivenWorking_WhenBackPressed_ThenTheDialogStays (UC-60)', (
      tester,
    ) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(const CopySignOutWorking());
      await _pump(tester, signOut: signOut);
      await tester.tap(_key('test.signOut'));
      await tester.pump();
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump();

      expect(_key('localCopy.signOut'), findsOneWidget);
      expect(signOut.calls, ['begin'], reason: 'nothing to cancel yet');
    });

    testWidgets('GivenHeldSignIn_WhenNoticeShown_ThenScreensBehindHidden'
        'AndFocusScoped (UC-60 AF-04)', (tester) async {
      final semantics = tester.ensureSemantics();
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: false,
            forAnotherSubject: true,
          ),
        );
      final container = await _pump(tester, signOut: signOut);
      expect(find.semantics.byLabel('Sign out of the device'), findsOneWidget);
      final behind = Focus.of(
        tester.element(find.text('Sign out of the device')),
      )..requestFocus();
      await tester.pump();
      expect(behind.hasFocus, isTrue);

      container
          .read(heldSignInProvider.notifier)
          .hold(HeldSignIn(token: _tokenFor('other'), subject: 'other'));
      await tester.pumpAndSettle();

      expect(
        find.semantics.byLabel('Sign out of the device'),
        findsNothing,
        reason: 'the screens behind are blocked',
      );
      // Focus moves into the notice, as into a dialog route.
      expect(behind.hasFocus, isFalse, reason: 'focus left the screens');
      final focused = FocusManager.instance.primaryFocus!.context! as Element;
      var within =
          focused.widget.key == const Key('localCopy.heldSignIn.focus');
      focused.visitAncestorElements((e) {
        within |= e.widget.key == const Key('localCopy.heldSignIn.focus');
        return !within;
      });
      expect(within, isTrue, reason: 'focus is within the notice');
      semantics.dispose();
    });
  });
}
