import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/format/supported_locales.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/data/sync_server_repository.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/conflicts_screen.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/copy_instance.dart';
import '../support/fake_controllers.dart';
import '../support/replica_rig.dart';

const _subject = 'subject-1';
const _account = '9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d';
const _transaction = '1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed';

SignedIn _session(ServerSession server) => SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: _subject,
  server: server,
);

OutboxEntry _entry(
  int sequence, {
  required String method,
  required String route,
  String madeAt = '2026-12-21T10:00:00Z',
  Map<String, String> assignedIds = const {},
  Map<String, int> baseVersions = const {},
}) => OutboxEntry(
  sequence: sequence,
  replayId: 'r$sequence',
  method: method,
  route: route,
  query: null,
  body: const {'name': 'Savings'},
  upload: null,
  assignedIds: assignedIds,
  baseVersions: baseVersions,
  ifMatch: baseVersions.values.firstOrNull,
  madeAt: madeAt,
);

FakeConflict _conflict(
  OutboxEntry entry, {
  String message = 'This record changed since.',
  int? dependsOn,
}) => FakeConflict(
  entry: entry,
  status: 412,
  code: dependsOn == null ? 'changed-since' : 'depends-on-refused-change',
  message: message,
  dependsOn: dependsOn,
);

class _Screen {
  _Screen(this.container, this.rig, this.sync);

  final ProviderContainer container;
  final ReplicaRig rig;
  final FakeSync sync;

  /// The date and time the screen shows for [madeAt].
  String made(String madeAt) {
    final tag = SupportedLocales.tagOf(
      container.read(preferencesProvider).locale,
    );
    return 'Made ${DateFormat.yMMMd(tag).add_Hm().format(DateTime.parse(madeAt).toLocal())}';
  }
}

Future<_Screen> _pump(
  WidgetTester tester, {
  List<FakeConflict> conflicts = const [],
  ServerSession server = ServerSession.verified,
  void Function(ReplicaRig rig)? arrange,
}) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final rig = ReplicaRig();
  rig.replica.conflictList.addAll(conflicts);
  arrange?.call(rig);
  final sync = FakeSync(
    SyncStatus(SyncPhase.synced, conflicts: conflicts.length),
  );
  final container = ProviderContainer(
    overrides: [
      sessionProvider.overrideWith(() => FixedSession(_session(server))),
      instanceConfigProvider.overrideWith(() => CopyInstance(_subject)),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      replicaRepositoryProvider.overrideWithValue(rig.replica),
      syncServerRepositoryProvider.overrideWithValue(rig.server),
      syncControllerProvider.overrideWith(() => sync),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: ConflictsScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return _Screen(container, rig, sync);
}

Finder _key(String name) => find.byKey(Key('localCopy.$name'));

ButtonStyleButton _button(WidgetTester tester, String name) =>
    tester.widget<ButtonStyleButton>(_key(name));

void main() {
  group('The conflict list (UC-59, FR-SY-12)', () {
    testWidgets('GivenConflicts_WhenListed_ThenOldestFirstWithWordsDateAnd'
        'Reason (FR-SY-12)', (tester) async {
      final older = _conflict(
        _entry(
          1,
          method: 'POST',
          route: '/api/accounts',
          madeAt: '2026-12-20T09:30:00Z',
          assignedIds: const {'id': _account},
        ),
        message: 'An account with this name already exists.',
      );
      final newer = _conflict(
        _entry(
          2,
          method: 'PUT',
          route: '/api/transactions/$_transaction',
          madeAt: '2026-12-21T16:45:00Z',
          baseVersions: const {_transaction: 4},
        ),
      );
      final screen = await _pump(tester, conflicts: [older, newer]);

      expect(find.text('Conflicts'), findsOneWidget);
      expect(find.text('Added an account'), findsOneWidget);
      expect(find.text('Changed a transaction'), findsOneWidget);
      expect(find.text(screen.made('2026-12-20T09:30:00Z')), findsOneWidget);
      expect(find.text(screen.made('2026-12-21T16:45:00Z')), findsOneWidget);
      expect(
        find.text('An account with this name already exists.'),
        findsOneWidget,
      );
      expect(find.text('This record changed since.'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Added an account')).dy,
        lessThan(tester.getTopLeft(find.text('Changed a transaction')).dy),
      );
      expect(find.text('Redo'), findsNWidgets(2));
      expect(find.text('Discard'), findsNWidgets(2));
    });

    testWidgets('GivenDependantConflict_WhenListed_ThenAfterTheOneItDepends'
        'On (AF-04)', (tester) async {
      final account = _conflict(
        _entry(
          1,
          method: 'POST',
          route: '/api/accounts',
          assignedIds: const {'id': _account},
        ),
      );
      final transaction = _conflict(
        _entry(2, method: 'POST', route: '/api/transactions'),
        message: 'depends on a refused change',
        dependsOn: 1,
      );
      // Listed in any order, shown by sequence.
      await _pump(tester, conflicts: [transaction, account]);

      expect(
        tester.getTopLeft(find.text('Added an account')).dy,
        lessThan(tester.getTopLeft(find.text('Added a transaction')).dy),
      );
      // The core's text, shown as given.
      expect(find.text('depends on a refused change'), findsOneWidget);
    });

    testWidgets('GivenDependantWhoseChangeLeftTheList_WhenListed_ThenSaid'
        'AndRedoOffered (M7)', (tester) async {
      // The change it depended on (sequence 1) was redone or discarded.
      final transaction = _conflict(
        _entry(2, method: 'POST', route: '/api/transactions'),
        message: 'depends on a refused change',
        dependsOn: 1,
      );
      await _pump(tester, conflicts: [transaction]);

      expect(find.text('depends on a refused change'), findsNothing);
      expect(
        find.text(
          'The change this one depended on has left this list: Redo sends '
          'this one again.',
        ),
        findsOneWidget,
      );
      expect(_button(tester, 'redo.${transaction.id}').onPressed, isNotNull);
    });

    testWidgets('GivenNoConflicts_WhenShown_ThenSaysSo', (tester) async {
      await _pump(tester);

      expect(_key('noConflicts'), findsOneWidget);
    });

    testWidgets('Given no conflicts '
        'When the screen says so '
        "Then it is Bifrost's empty state, keyed as before", (tester) async {
      await _pump(tester);

      expect(
        find.ancestor(
          of: find.text(noConflictsText),
          matching: find.byType(BifrostEmptyState),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given the core cannot be reached '
        'When the screen says so '
        "Then it is Bifrost's error state, holding the reason and the keyed "
        'retry', (tester) async {
      await _pump(tester, arrange: (rig) => rig.replica.reachable = false);

      final state = find.byType(BifrostErrorState);
      expect(
        find.descendant(of: state, matching: find.text(coreUnreachableMessage)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: state, matching: _key('conflictsRetry')),
        findsOneWidget,
      );
    });

    testWidgets('GivenCoreUnreachable_WhenShown_ThenItsMessageAndTryAgain', (
      tester,
    ) async {
      final screen = await _pump(
        tester,
        arrange: (rig) => rig.replica.reachable = false,
      );

      expect(find.text(coreUnreachableMessage), findsOneWidget);
      screen.rig.replica
        ..reachable = true
        ..conflictList.add(
          _conflict(_entry(1, method: 'POST', route: '/api/goals')),
        );
      await tester.tap(_key('conflictsRetry'));
      await tester.pumpAndSettle();

      expect(find.text('Added a goal'), findsOneWidget);
    });
  });

  group('Redo (UC-59, FR-SY-13)', () {
    testWidgets('GivenOffline_WhenShown_ThenRedoDisabledNeedsConnection '
        '(AF-02)', (tester) async {
      final held = _conflict(_entry(1, method: 'POST', route: '/api/goals'));
      await _pump(tester, conflicts: [held], server: ServerSession.unverified);

      expect(find.text('Redo needs a connection.'), findsOneWidget);
      expect(_button(tester, 'redo.${held.id}').onPressed, isNull);
      expect(_button(tester, 'discard.${held.id}').onPressed, isNotNull);
    });

    testWidgets('GivenOnline_WhenRedoAccepted_ThenLeavesTheList (UC-59 main '
        'flow)', (tester) async {
      final held = _conflict(_entry(1, method: 'POST', route: '/api/goals'));
      final screen = await _pump(tester, conflicts: [held]);
      expect(find.text('Redo needs a connection.'), findsNothing);

      await tester.tap(_key('redo.${held.id}'));
      await tester.pumpAndSettle();

      expect(screen.rig.server.sent, hasLength(1));
      expect(find.text('Added a goal'), findsNothing);
      expect(_key('noConflicts'), findsOneWidget);
      expect(screen.sync.cycles, 1);
    });

    testWidgets('GivenRedoRefused_WhenRedone_ThenNewReasonShown (AF-01)', (
      tester,
    ) async {
      final held = _conflict(_entry(1, method: 'POST', route: '/api/goals'));
      await _pump(
        tester,
        conflicts: [held],
        arrange: (rig) => rig.server.answers[1] = [
          const SendRefused(status: 422, message: 'A goal needs a name.'),
        ],
      );

      await tester.tap(_key('redo.${held.id}'));
      await tester.pumpAndSettle();

      expect(find.text('Added a goal'), findsOneWidget);
      expect(find.text('A goal needs a name.'), findsOneWidget);
      expect(find.text('This record changed since.'), findsNothing);
    });

    testWidgets('GivenRedoUnreachable_WhenRedone_ThenMessageAndKept', (
      tester,
    ) async {
      final held = _conflict(_entry(1, method: 'POST', route: '/api/goals'));
      await _pump(
        tester,
        conflicts: [held],
        arrange: (rig) => rig.server.answers[1] = [
          const SendStopped(SyncStop.unreachable, 'The server is unreachable.'),
        ],
      );

      await tester.tap(_key('redo.${held.id}'));
      await tester.pumpAndSettle();

      expect(find.text('The server is unreachable.'), findsOneWidget);
      expect(find.text('Added a goal'), findsOneWidget);
      expect(find.text('This record changed since.'), findsOneWidget);
    });
  });

  group('Discard (UC-59 AF-03)', () {
    testWidgets('GivenDiscardConfirmed_WhenDiscarded_ThenRemoved (AF-03)', (
      tester,
    ) async {
      final kept = _conflict(_entry(1, method: 'POST', route: '/api/goals'));
      final dropped = _conflict(
        _entry(2, method: 'POST', route: '/api/budgets'),
      );
      final screen = await _pump(tester, conflicts: [kept, dropped]);

      await tester.tap(_key('discard.${dropped.id}'));
      await tester.pumpAndSettle();
      expect(_key('discardDialog'), findsOneWidget);
      await tester.tap(_key('discardConfirm'));
      await tester.pumpAndSettle();

      expect(find.text('Added a budget'), findsNothing);
      expect(find.text('Added a goal'), findsOneWidget);
      expect(screen.rig.replica.conflictList, [kept]);
      expect(screen.rig.server.sent, isEmpty);
      expect(screen.sync.cycles, 1);
    });

    testWidgets('GivenDiscardCancelled_WhenAsked_ThenKept (AF-03)', (
      tester,
    ) async {
      final held = _conflict(_entry(1, method: 'POST', route: '/api/goals'));
      final screen = await _pump(tester, conflicts: [held]);

      await tester.tap(_key('discard.${held.id}'));
      await tester.pumpAndSettle();
      await tester.tap(_key('discardCancel'));
      await tester.pumpAndSettle();

      expect(_key('discardDialog'), findsNothing);
      expect(find.text('Added a goal'), findsOneWidget);
      expect(screen.rig.replica.conflictList, [held]);
      expect(screen.sync.cycles, 0);
    });
  });
}
