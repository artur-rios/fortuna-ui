import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_sign_out.dart';
import 'package:fortuna_ui/features/local_copy/state/keep_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:fortuna_ui/features/local_copy/ui/sync_status_line.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/copy_instance.dart';
import '../../../support/look_expectations.dart';
import '../support/fake_controllers.dart';

const _owner = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'subject-1',
);

const _administrator = SignedIn(
  role: Role.instanceAdministrator,
  mode: AppMode.connected,
  subjectReference: 'admin',
);

/// An instance in use that holds no copy.
class _NoCopy extends InstanceConfigController {
  @override
  InstanceConfig build() => const InstanceConfig(
    address: copyAddress,
    mode: AppMode.connected,
    coreLibrary: CoreLibraryAvailability.available,
  );
}

class _Fixed extends InstanceConfigController {
  _Fixed(this.config);

  final InstanceConfig config;

  @override
  InstanceConfig build() => config;
}

class _Line {
  _Line(this.container, this.router, this.sync);

  final ProviderContainer container;
  final GoRouter router;
  final FakeSync sync;

  String get location => router.routerDelegate.currentConfiguration.uri.path;
}

Future<_Line> _pump(
  WidgetTester tester, {
  SessionState session = _owner,
  bool holdsCopy = true,
  InstanceConfig? instance,
  bool elsewhere = false,
  SyncStatus status = const SyncStatus(SyncPhase.synced),
  List<Override> extra = const [],
}) async {
  final sync = FakeSync(status);
  final container = ProviderContainer(
    overrides: [
      ...extra,
      sessionProvider.overrideWith(() => FixedSession(session)),
      instanceConfigProvider.overrideWith(
        instance != null
            ? () => _Fixed(instance)
            : holdsCopy
            ? CopyInstance.new
            : _NoCopy.new,
      ),
      syncControllerProvider.overrideWith(() => sync),
    ],
  );
  addTearDown(container.dispose);
  if (elsewhere) {
    container.read(copyHeldElsewhereProvider.notifier).report(true);
  }

  final router = GoRouter(
    routes: [
      GoRoute(
        path: Routes.home,
        builder: (context, state) =>
            const SyncStatusLine(child: Scaffold(body: Text('the screen'))),
      ),
      GoRoute(
        path: Routes.signIn,
        builder: (context, state) => const Text('the sign-in'),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return _Line(container, router, sync);
}

Finder get _line => find.byKey(const Key('localCopy.statusLine'));

String _text(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('localCopy.statusText'))).data!;

void main() {
  group('The status line (FR-SY-11)', () {
    test('GivenServerProblem_WhenSaid_ThenItsMessageNotOffline (M2)', () {
      expect(
        syncStatusText(
          const SyncStatus(
            SyncPhase.serverProblem,
            pending: 1,
            message: 'The server does not keep local copies.',
          ),
        ),
        syncStoppedText('The server does not keep local copies.'),
      );
      expect(
        syncStoppedText('The server does not keep local copies.'),
        isNot(offlineText),
      );
    });

    testWidgets('Given a copy that is synced '
        'When the line says so '
        'Then it is a band of the neutral tone: the words in the text '
        'colour, beside a synced copy\'s icon, on the container', (
      tester,
    ) async {
      await _pump(tester);

      final colors = BifrostColors.of(tester.element(_line));
      expect(tester.widget<Material>(_line).color, colors.container);
      expectInTextColour(tester, find.byKey(const Key('localCopy.statusText')));
      expect(
        tester
            .widget<Icon>(
              find.descendant(
                of: _line,
                matching: find.byIcon(Icons.cloud_done_outlined),
              ),
            )
            .color,
        colors.text,
      );
    });

    for (final (what, status, glyph) in [
      ('syncing', const SyncStatus(SyncPhase.waiting, pending: 2), Icons.sync),
      (
        'paused for a sign-in',
        const SyncStatus(SyncPhase.pausedSignIn),
        Icons.login,
      ),
      (
        'of an erased account',
        const SyncStatus(SyncPhase.accountErased, pending: 1),
        Icons.error_outline,
      ),
    ]) {
      testWidgets('Given a copy $what '
          'When the line says so '
          'Then its glyph says which, in the text colour', (tester) async {
        await _pump(tester, status: status);

        final icon = find.descendant(of: _line, matching: find.byIcon(glyph));
        expect(icon, findsOneWidget);
        expect(
          tester.widget<Icon>(icon).color,
          BifrostColors.of(tester.element(_line)).text,
        );
      });
    }

    testWidgets('Given a fresh copy that failed '
        'When the line says so '
        "Then its glyph is the error's, in the text colour", (tester) async {
      final line = await _pump(
        tester,
        holdsCopy: false,
        status: const SyncStatus(SyncPhase.idle),
      );
      line.container
          .read(freshCopyFailureProvider.notifier)
          .show(freshCopyFailed, subject: 'subject-1');
      await tester.pump();

      expect(
        find.descendant(of: _line, matching: find.byIcon(Icons.error_outline)),
        findsOneWidget,
      );
    });

    testWidgets('GivenFreshCopyFailedAndCopyLeft_WhenShown_ThenTextUntil'
        'Dismissed (I2, A71)', (tester) async {
      final line = await _pump(
        tester,
        holdsCopy: false,
        status: const SyncStatus(SyncPhase.idle),
      );
      line.container
          .read(freshCopyFailureProvider.notifier)
          .show(freshCopyFailed, subject: 'subject-1');
      await tester.pump();

      expect(_text(tester), freshCopyFailed);
      await tester.tap(
        find.byKey(const Key('localCopy.freshCopyFailure.dismiss')),
      );
      await tester.pump();

      expect(_line, findsNothing);
      expect(line.container.read(freshCopyFailureProvider), isNull);
    });

    testWidgets('GivenKeyLost_WhenShown_ThenItSaysSoNotBlank (C2, A69)', (
      tester,
    ) async {
      await _pump(tester, status: const SyncStatus(SyncPhase.keyLost));

      expect(_line, findsOneWidget);
      expect(_text(tester), copyKeyLostText);
    });

    testWidgets('GivenAccountErased_WhenShown_ThenItsTextKeepAndSignOut '
        '(FR-SY-18)', (tester) async {
      await _pump(
        tester,
        status: const SyncStatus(
          SyncPhase.accountErased,
          pending: 2,
          conflicts: 1,
        ),
      );

      expect(_text(tester), copyAccountErasedText);
      expect(
        _text(tester),
        "This device's copy belongs to an account that was erased.",
      );
      expect(find.text('1 conflict'), findsOneWidget);
      final keep = find.byKey(const Key('localCopy.accountErased.keep'));
      final signOut = find.byKey(const Key('localCopy.accountErased.signOut'));
      expect(
        find.descendant(
          of: keep,
          matching: find.text(keepThisDevicesCopyLabel),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: signOut, matching: find.text('Sign out')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('localCopy.signIn')), findsNothing);
    });

    testWidgets('GivenAccountErased_WhenKeepTapped_ThenKeepingTheCopyBegins '
        '(FR-SY-18, UC-61)', (tester) async {
      final keep = FakeKeepCopy();
      await _pump(
        tester,
        status: const SyncStatus(SyncPhase.accountErased, pending: 1),
        extra: [keepCopyControllerProvider.overrideWith(() => keep)],
      );

      await tester.tap(find.byKey(const Key('localCopy.accountErased.keep')));
      await tester.pump();

      expect(keep.calls, ['begin']);
    });

    testWidgets('GivenAccountErased_WhenSignOutTapped_ThenTheCopysSignOut'
        'Asks (FR-SY-18, UC-60)', (tester) async {
      final signOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: false,
            forAnotherSubject: false,
          ),
        );
      await _pump(
        tester,
        status: const SyncStatus(SyncPhase.accountErased, pending: 2),
        extra: [copySignOutControllerProvider.overrideWith(() => signOut)],
      );

      await tester.tap(
        find.byKey(const Key('localCopy.accountErased.signOut')),
      );
      await tester.pumpAndSettle();

      expect(signOut.calls, ['begin']);
      expect(
        find.text("2 changes haven't reached the server."),
        findsOneWidget,
      );
    });

    testWidgets('GivenAnotherPhase_WhenShown_ThenNoKeepOrSignOut (FR-SY-18)', (
      tester,
    ) async {
      await _pump(tester, status: const SyncStatus(SyncPhase.pausedSignIn));

      expect(
        find.byKey(const Key('localCopy.accountErased.keep')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('localCopy.accountErased.signOut')),
        findsNothing,
      );
    });

    testWidgets('GivenEachPhase_WhenShown_ThenItsFixedText (FR-SY-11)', (
      tester,
    ) async {
      final line = await _pump(tester);

      const expected = [
        (SyncStatus(SyncPhase.synced), 'Synced'),
        (SyncStatus(SyncPhase.waiting, pending: 1), '1 change waiting'),
        (SyncStatus(SyncPhase.waiting, pending: 3), '3 changes waiting'),
        (SyncStatus(SyncPhase.offline, pending: 2), 'Offline'),
        (SyncStatus(SyncPhase.pausedSignIn), 'Paused — sign in'),
        (SyncStatus(SyncPhase.pausedPayment), 'Paused — payment'),
        (
          SyncStatus(SyncPhase.freshCopyNeeded, conflicts: 1),
          'Resolve the conflicts to catch up with the server.',
        ),
        (SyncStatus(SyncPhase.refreshing), 'Taking a fresh copy of your data…'),
        (
          SyncStatus(SyncPhase.elsewhere),
          "Another tab keeps this device's copy. This tab works on the "
              'server.',
        ),
        (
          SyncStatus(SyncPhase.failed),
          "This device's copy could not be opened.",
        ),
      ];
      for (final (status, text) in expected) {
        line.sync.become(status);
        await tester.pump();

        expect(_text(tester), text, reason: '$status');
      }
    });

    testWidgets('GivenConflicts_WhenShown_ThenTheirCountBesideThePhase '
        '(FR-SY-11, UC-59)', (tester) async {
      final line = await _pump(
        tester,
        status: const SyncStatus(SyncPhase.synced, conflicts: 1),
      );

      expect(_text(tester), 'Synced');
      expect(find.text('1 conflict'), findsOneWidget);

      line.sync.become(
        const SyncStatus(SyncPhase.waiting, pending: 1, conflicts: 3),
      );
      await tester.pump();

      expect(find.text('3 conflicts'), findsOneWidget);
      expect(find.byKey(const Key('localCopy.conflicts')), findsOneWidget);

      line.sync.become(const SyncStatus(SyncPhase.synced));
      await tester.pump();

      expect(find.byKey(const Key('localCopy.conflicts')), findsNothing);
    });

    testWidgets('GivenTextShown_WhenCycleRuns_ThenTheLastTextStays (A26: '
        'syncing has no fixed copy)', (tester) async {
      final line = await _pump(
        tester,
        status: const SyncStatus(SyncPhase.waiting, pending: 2),
      );
      expect(_text(tester), '2 changes waiting');

      line.sync.become(const SyncStatus(SyncPhase.syncing, pending: 2));
      await tester.pump();

      expect(_text(tester), '2 changes waiting');

      line.sync.become(const SyncStatus(SyncPhase.synced));
      await tester.pump();
      line.sync.become(const SyncStatus(SyncPhase.syncing));
      await tester.pump();

      expect(_text(tester), 'Synced');
    });

    testWidgets('GivenPausedSignIn_WhenSignInTapped_ThenSignInOpened '
        '(FR-SY-07, UC-58 AF-02)', (tester) async {
      final line = await _pump(
        tester,
        status: const SyncStatus(SyncPhase.pausedSignIn, pending: 1),
      );

      await tester.tap(find.byKey(const Key('localCopy.signIn')));
      await tester.pumpAndSettle();

      expect(line.location, Routes.signIn);
      expect(find.text('the sign-in'), findsOneWidget);
    });

    testWidgets('GivenNotPausedForSignIn_WhenShown_ThenNoSignIn (FR-SY-07)', (
      tester,
    ) async {
      await _pump(tester, status: const SyncStatus(SyncPhase.offline));

      expect(find.byKey(const Key('localCopy.signIn')), findsNothing);
    });

    testWidgets('GivenNoCopy_WhenShellShown_ThenNoStatusLine (FR-SY-11)', (
      tester,
    ) async {
      await _pump(tester, holdsCopy: false);

      expect(_line, findsNothing);
      expect(find.text('the screen'), findsOneWidget);
    });

    testWidgets('GivenCopyHeldInAnotherTab_WhenShown_ThenElsewhereText '
        '(FR-SY-15, UC-55 AF-04)', (tester) async {
      await _pump(
        tester,
        holdsCopy: false,
        elsewhere: true,
        status: const SyncStatus(SyncPhase.idle),
      );

      expect(_line, findsOneWidget);
      expect(
        _text(tester),
        "Another tab keeps this device's copy. This tab works on the server.",
      );
    });

    testWidgets('GivenSignedOut_WhenShown_ThenNoStatusLine (FR-SY-11)', (
      tester,
    ) async {
      await _pump(tester, session: const SignedOut());

      expect(_line, findsNothing);
      expect(find.text('the screen'), findsOneWidget);
    });

    testWidgets('GivenLocalMode_WhenShown_ThenNoStatusLine (FR-SY-11)', (
      tester,
    ) async {
      await _pump(
        tester,
        session: const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.local,
          subjectReference: 'local',
        ),
        instance: const InstanceConfig(
          address: '',
          mode: AppMode.local,
          coreLibrary: CoreLibraryAvailability.available,
          localCopy: LocalCopyMarker(address: '', subject: 'local'),
        ),
      );

      expect(_line, findsNothing);
      expect(find.text('the screen'), findsOneWidget);
    });

    testWidgets('GivenAdministratorOnCopyDevice_WhenShown_ThenNoStatusLine', (
      tester,
    ) async {
      await _pump(tester, session: _administrator);

      expect(_line, findsNothing);
      expect(find.text('the screen'), findsOneWidget);
    });

    testWidgets('GivenCopyNotYetOpened_WhenShown_ThenNoTextYet (FR-SY-11)', (
      tester,
    ) async {
      final line = await _pump(
        tester,
        status: const SyncStatus(SyncPhase.idle),
      );

      expect(find.byKey(const Key('localCopy.statusText')), findsNothing);

      line.sync.become(const SyncStatus(SyncPhase.syncing));
      await tester.pump();

      expect(find.byKey(const Key('localCopy.statusText')), findsNothing);
      expect(find.text('the screen'), findsOneWidget);
    });
  });
}
