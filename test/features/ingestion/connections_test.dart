import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/session/session_teardown.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/ingestion/data/connection_repository.dart';
import 'package:fortuna_ui/features/ingestion/data/import_job_repository.dart';
import 'package:fortuna_ui/features/ingestion/state/connection_providers.dart';
import 'package:fortuna_ui/features/ingestion/state/import_job_providers.dart';
import 'package:fortuna_ui/features/ingestion/ui/connections_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/look_expectations.dart';

class FakeConnections implements ConnectionRepository {
  FakeConnections(this.connections);

  Result<List<Connection>> connections;
  Result<String?> syncResult = const Success('job-1');
  Failure<void>? writeFailure;

  final List<String> calls = [];
  int lists = 0;

  @override
  Future<Result<List<Connection>>> list() async {
    lists++;
    return connections;
  }

  @override
  Future<Result<String?>> synchronize(String id) async {
    calls.add('sync:$id');
    return syncResult;
  }

  @override
  Future<Result<void>> reauthenticate(String id) async {
    calls.add('reauth:$id');
    return writeFailure ?? const Success(null);
  }

  @override
  Future<Result<void>> revoke(String id) async {
    calls.add('revoke:$id');
    return writeFailure ?? const Success(null);
  }

  // UC-30 added this to the interface. Defaulted here so the UC-31 tests stay
  // about UC-31; `ConnectableConnections` in data_sources_test.dart is where
  // it is actually exercised.
  @override
  Future<Result<Connection>> connect({
    required String dataSource,
    required String externalReference,
  }) async => Success(
    Connection(
      id: 'new',
      state: BankConnectionState.active,
      connectedAt: DateTime(2026, 9, 11),
      externalReference: externalReference,
    ),
  );
}

class FakeJobs implements ImportJobRepository {
  FakeJobs(this.jobs);

  List<ImportJob> jobs;

  @override
  Future<Result<PagedList<ImportJob>>> page(int pageNumber) async => Success(
    PagedList(
      items: jobs,
      pageNumber: pageNumber,
      totalItems: jobs.length,
      totalPages: jobs.isEmpty ? 0 : 1,
    ),
  );

  @override
  Future<Result<List<ImportJob>>> unfinished() async => Success([
    for (final job in jobs)
      if (!job.isFinished) job,
  ]);

  @override
  Future<Result<ImportJob>> read(String id) async =>
      const Failure(message: 'unused', kind: FailureKind.notFound);

  @override
  Future<Result<void>> retry(String id) async => const Success(null);
}

Connection connection({
  String id = 'conn-1',
  BankConnectionState state = BankConnectionState.active,
}) => Connection(
  id: id,
  state: state,
  connectedAt: DateTime(2026, 8, 1),
  externalReference: 'item-abc',
);

const _paymentsOn = ServerOffer(paymentsEnabled: true, plans: []);

ImportJob runningJobFor(String connectionId) => ImportJob(
  id: 'job-running',
  state: JobState.running,
  processed: 42,
  imported: 0,
  duplicates: 0,
  rejected: 0,
  startedAt: DateTime(2026, 9, 8),
  connectionId: connectionId,
);

/// Waits for the unfinished jobs stream to emit its first value.
///
/// `StreamProvider.future` waits for the stream to *complete*, and a polling
/// stream never does — so this listens and waits for the first value instead.
/// Completes on that value rather than polling for it on a real clock, which
/// gave a loaded machine a quarter of a second before the test failed.
Future<void> awaitJobs(ProviderContainer container) {
  final first = Completer<void>();
  container.listen(unfinishedJobsProvider, (_, next) {
    if (next.value != null && !first.isCompleted) first.complete();
  }, fireImmediately: true);

  return first.future.timeout(
    const Duration(seconds: 10),
    onTimeout: () => fail('The jobs stream emitted nothing.'),
  );
}

({ProviderContainer container, FakeConnections repo}) harness({
  List<Connection> connections = const [],
  List<ImportJob> jobs = const [],
}) {
  final repo = FakeConnections(Success(connections));
  final container = ProviderContainer(
    overrides: [
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      connectionRepositoryProvider.overrideWithValue(repo),
      importJobRepositoryProvider.overrideWithValue(FakeJobs(jobs)),
      offerProvider.overrideWith((ref) => _paymentsOn),
    ],
  );
  addTearDown(container.dispose);
  return (container: container, repo: repo);
}

void main() {
  group('ConnectionActions.synchronize', () {
    test('Given an active connection '
        'When it is synchronized '
        'Then a job is started (UC-31 main flow)', () async {
      final h = harness(connections: [connection()]);

      final outcome = await h.container
          .read(connectionActionsProvider)
          .synchronize(connection());

      expect(outcome, isA<SyncStarted>());
      expect(h.repo.calls, ['sync:conn-1']);
    });

    test('Given a connection needing reauthentication '
        'When synchronization is attempted '
        'Then no job is started and reauthentication is offered instead '
        '(UC-31 AF-01)', () async {
      final h = harness();

      final outcome = await h.container
          .read(connectionActionsProvider)
          .synchronize(
            connection(state: BankConnectionState.requiresReauthentication),
          );

      expect(outcome, isA<SyncNotAttempted>());
      expect((outcome as SyncNotAttempted).reason, contains('reauthenticated'));
      // A job that would only fail is not started.
      expect(h.repo.calls, isEmpty);
    });

    test('Given a revoked connection '
        'When synchronization is attempted '
        'Then nothing is sent (UC-31 AF-04)', () async {
      final h = harness();

      final outcome = await h.container
          .read(connectionActionsProvider)
          .synchronize(connection(state: BankConnectionState.revoked));

      expect(outcome, isA<SyncNotAttempted>());
      expect(h.repo.calls, isEmpty);
    });

    test('Given a synchronization already running for that connection '
        'When another is asked for '
        'Then the running one is returned and no second is started '
        '(UC-31 AF-06)', () async {
      final h = harness(
        connections: [connection()],
        jobs: [runningJobFor('conn-1')],
      );
      // The jobs list has to have loaded before the check can see it.
      await awaitJobs(h.container);

      final outcome = await h.container
          .read(connectionActionsProvider)
          .synchronize(connection());

      expect(outcome, isA<SyncStarted>());
      expect((outcome as SyncStarted).jobId, 'job-running');
      expect(h.repo.calls, isEmpty);
    });

    test('Given a job running for a DIFFERENT connection '
        'When this one is synchronized '
        'Then it still starts — the check is per connection', () async {
      final h = harness(
        connections: [connection()],
        jobs: [runningJobFor('conn-other')],
      );
      await awaitJobs(h.container);

      await h.container
          .read(connectionActionsProvider)
          .synchronize(connection());

      expect(h.repo.calls, ['sync:conn-1']);
    });

    test('Given the aggregator is unavailable '
        'When synchronization is attempted '
        "Then the API's reason is presented (UC-31 AF-03)", () async {
      final h = harness(connections: [connection()]);
      h.repo.syncResult = const Failure(
        message: 'The aggregator is not responding.',
        kind: FailureKind.unreachable,
      );

      final outcome = await h.container
          .read(connectionActionsProvider)
          .synchronize(connection());

      expect(outcome, isA<SyncFailed>());
      expect(
        (outcome as SyncFailed).reason,
        'The aggregator is not responding.',
      );
    });
  });

  group('connectionsProvider', () {
    test('Given connections made at different times '
        'When they are read '
        'Then the newest comes first', () async {
      final h = harness(
        connections: [
          Connection(
            id: 'old',
            state: BankConnectionState.active,
            connectedAt: DateTime(2026, 1, 1),
          ),
          Connection(
            id: 'new',
            state: BankConnectionState.active,
            connectedAt: DateTime(2026, 6, 1),
          ),
        ],
      );

      final connections = await h.container.read(connectionsProvider.future);

      expect(connections.map((c) => c.id), ['new', 'old']);
    });

    test('Given the connections cannot be read '
        'When they are asked for '
        "Then it fails with the repository's message", () async {
      final h = harness();
      h.repo.connections = const Failure(
        message: 'The instance could not be reached.',
        kind: FailureKind.unreachable,
      );
      final subscription = h.container.listen(connectionsProvider, (_, _) {});
      addTearDown(subscription.close);

      await expectLater(
        h.container.read(connectionsProvider.future),
        throwsA(
          isA<ConnectionsUnavailable>().having(
            (error) => error.toString(),
            'toString',
            'The instance could not be reached.',
          ),
        ),
      );
    });

    test('Given the connections have been read '
        'When the session ends '
        'Then they are forgotten and read afresh', () async {
      final h = harness(connections: [connection()]);
      final subscription = h.container.listen(connectionsProvider, (_, _) {});
      addTearDown(subscription.close);
      await h.container.read(connectionsProvider.future);

      await h.container.read(sessionTeardownProvider).runAll();
      await h.container.read(connectionsProvider.future);

      expect(h.repo.lists, 2);
    });
  });

  group('ConnectionActions.reauthenticate and revoke', () {
    test('Given the API accepts '
        'When a connection is reauthenticated '
        'Then nothing is returned and the connections are read again '
        '(UC-31 step 3)', () async {
      final h = harness(connections: [connection()]);
      final subscription = h.container.listen(connectionsProvider, (_, _) {});
      addTearDown(subscription.close);
      await h.container.read(connectionsProvider.future);

      final failure = await h.container
          .read(connectionActionsProvider)
          .reauthenticate('conn-1');
      await h.container.read(connectionsProvider.future);

      expect(failure, isNull);
      expect(h.repo.calls, ['reauth:conn-1']);
      expect(h.repo.lists, 2);
    });

    test('Given the API refuses '
        'When a connection is revoked '
        'Then the failure is returned and nothing is read again', () async {
      const refusal = Failure<void>(
        message: 'That connection is already revoked.',
        kind: FailureKind.conflict,
      );
      final h = harness(connections: [connection()]);
      h.repo.writeFailure = refusal;
      final subscription = h.container.listen(connectionsProvider, (_, _) {});
      addTearDown(subscription.close);
      await h.container.read(connectionsProvider.future);

      final failure = await h.container
          .read(connectionActionsProvider)
          .revoke('conn-1');

      expect(failure, refusal);
      expect(h.repo.lists, 1);
    });
  });

  group('ConnectionsScreen', () {
    Future<FakeConnections> pump(
      WidgetTester tester, {
      List<Connection> connections = const [],
      List<ImportJob> jobs = const [],
    }) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final h = harness(connections: connections, jobs: jobs);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: h.container,
          child: const MaterialApp(home: ConnectionsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      return h.repo;
    }

    testWidgets('Given a connection needing reauthentication '
        'When it is shown '
        'Then that is surfaced prominently and sync is not offered '
        '(UC-31 step 3, AF-01)', (tester) async {
      await pump(
        tester,
        connections: [
          connection(state: BankConnectionState.requiresReauthentication),
        ],
      );

      expect(find.text('Needs reauthentication'), findsOneWidget);
      expect(find.textContaining('stopped bringing data in'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Reauthenticate'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, 'Synchronize now'),
        findsNothing,
      );
    });

    testWidgets('Given a connection needing reauthentication '
        'When it is shown '
        'Then its notice is drawn in the error\'s tone: the icon in the '
        'error colour, the words in the text colour, on the error\'s tint', (
      tester,
    ) async {
      await pump(
        tester,
        connections: [
          connection(state: BankConnectionState.requiresReauthentication),
        ],
      );

      final words = find.textContaining('stopped bringing data in');
      final colors = BifrostColors.of(tester.element(words));
      final notice = tester.widget<DecoratedBox>(
        find.ancestor(of: words, matching: find.byType(DecoratedBox)).first,
      );
      final decoration = notice.decoration as BoxDecoration;
      expect(decoration.color, colors.tint(colors.error));
      expect(
        decoration.borderRadius,
        BorderRadius.circular(BifrostRadius.card),
      );
      final icon = tester.widget<Icon>(
        find.descendant(
          of: find.byWidget(notice),
          matching: find.byIcon(Icons.lock_reset),
        ),
      );
      expect(icon.color, colors.error);
      expectInTextColour(tester, words);
    });

    testWidgets('Given a phone\'s width '
        'When a connection needing reauthentication is shown '
        'Then its state and its date wrap onto two lines rather than '
        'overflowing, and the date is whole', (tester) async {
      await pump(
        tester,
        connections: [
          connection(state: BankConnectionState.requiresReauthentication),
        ],
      );
      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final pill = tester.getRect(find.byType(BifrostStatusPill));
      final date = tester.getRect(find.textContaining('Connected '));
      expect(date.top, greaterThanOrEqualTo(pill.bottom));
      expect(date.left, pill.left);
    });

    testWidgets(
      'Given a revoked connection '
      'When it is shown '
      'Then only its history appears and no action is offered (UC-31 AF-04)',
      (tester) async {
        await pump(
          tester,
          connections: [connection(state: BankConnectionState.revoked)],
        );

        expect(find.text('Revoked'), findsOneWidget);
        expect(
          find.textContaining('already imported is still here'),
          findsOneWidget,
        );
        expect(find.byType(FilledButton), findsNothing);
        expect(find.widgetWithText(TextButton, 'Revoke'), findsNothing);
      },
    );

    for (final width in [1440.0, 360.0]) {
      testWidgets('Given an active connection in a window ${width.round()} '
          'px wide '
          'When its card is shown '
          'Then its actions sit at the card\'s end, in their order', (
        tester,
      ) async {
        await pump(tester, connections: [connection()]);
        tester.view.physicalSize = Size(width, 1600);
        await tester.pumpAndSettle();

        // The card's drawn surface, inside its margin.
        final card = tester.getRect(
          find
              .descendant(
                of: find.byType(Card).first,
                matching: find.byType(Material),
              )
              .first,
        );
        final sync = tester.getRect(
          find.widgetWithText(FilledButton, 'Synchronize now'),
        );
        final revoke = tester.getRect(
          find.widgetWithText(TextButton, 'Revoke'),
        );
        expect(revoke.right, card.right - BifrostSpace.s16);
        // Before Revoke: beside it, or on the run above where the two do
        // not fit side by side, and then at the end too.
        if (sync.bottom <= revoke.top) {
          expect(sync.right, revoke.right);
        } else {
          expect(sync.right, lessThan(revoke.left));
        }
      });
    }

    testWidgets('Given revocation is confirmed '
        'When the dialog is read '
        'Then it says imported data is kept (UC-31 step 5, BR-29)', (
      tester,
    ) async {
      final repo = await pump(tester, connections: [connection()]);

      await tester.tap(find.widgetWithText(TextButton, 'Revoke'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Everything it has already imported stays'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Revoke'));
      await tester.pumpAndSettle();

      expect(repo.calls, ['revoke:conn-1']);
    });

    testWidgets('Given the revoke confirmation '
        'When it is cancelled '
        'Then nothing is revoked', (tester) async {
      final repo = await pump(tester, connections: [connection()]);

      await tester.tap(find.widgetWithText(TextButton, 'Revoke'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(repo.calls, isEmpty);
    });

    testWidgets('Given reauthentication is abandoned '
        'When the dialog is cancelled '
        'Then the connection stays as it was (UC-31 AF-02)', (tester) async {
      final repo = await pump(
        tester,
        connections: [
          connection(state: BankConnectionState.requiresReauthentication),
        ],
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Reauthenticate'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(repo.calls, isEmpty);
      expect(find.text('Needs reauthentication'), findsOneWidget);
    });

    testWidgets(
      'Given no connections '
      'When the screen settles '
      'Then it explains what a connection is and that credentials stay away',
      (tester) async {
        await pump(tester);

        expect(find.text('No connections'), findsOneWidget);
        expect(
          find.textContaining('never holds the credentials'),
          findsOneWidget,
        );
      },
    );

    testWidgets('Given the connections cannot be read '
        'When the screen settles '
        'Then the reason is shown with a retry that reads them again', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final h = harness(connections: [connection()]);
      h.repo.connections = const Failure(
        message: 'The instance could not be reached.',
        kind: FailureKind.unreachable,
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: h.container,
          child: const MaterialApp(home: ConnectionsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('The instance could not be reached.'), findsOneWidget);

      h.repo.connections = Success([connection()]);
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Active'), findsOneWidget);
    });

    testWidgets('Given the connections are showing '
        'When they are refreshed '
        'Then they are read again and every one is listed', (tester) async {
      final repo = await pump(tester, connections: [connection()]);

      repo.connections = Success([
        connection(),
        connection(id: 'conn-2', state: BankConnectionState.unknown),
      ]);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();

      expect(repo.lists, 2);
      expect(find.text('Active'), findsOneWidget);
      // A state this build does not know is shown as unknown, not as working.
      expect(find.text('Unknown'), findsOneWidget);
    });

    testWidgets('Given an active connection '
        'When it is synchronized '
        'Then a job is started and the user is told where to follow it '
        '(UC-31 main flow)', (tester) async {
      final repo = await pump(tester, connections: [connection()]);

      await tester.tap(find.widgetWithText(FilledButton, 'Synchronize now'));
      await tester.pumpAndSettle();

      expect(repo.calls, ['sync:conn-1']);
      expect(find.textContaining('follow it under Imports'), findsOneWidget);
    });

    testWidgets('Given the aggregator is unavailable '
        'When the connection is synchronized '
        "Then the API's reason is shown (UC-31 AF-03)", (tester) async {
      final repo = await pump(tester, connections: [connection()]);
      repo.syncResult = const Failure(
        message: 'The aggregator is not responding.',
        kind: FailureKind.unreachable,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Synchronize now'));
      await tester.pumpAndSettle();

      expect(find.text('The aggregator is not responding.'), findsOneWidget);
    });

    testWidgets('GivenPaymentOverdue_WhenSynchronizing_ThenFixedCopyAndPayNow '
        '(UC-52 AF-04)', (tester) async {
      final repo = await pump(tester, connections: [connection()]);
      repo.syncResult = const Failure(
        message: 'Some other words of the API.',
        kind: FailureKind.paymentRequired,
        code: 'payment-overdue',
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Synchronize now'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Your payment is overdue, so bank synchronizations are paused.',
        ),
        findsOneWidget,
      );
      expect(find.text('Pay now'), findsOneWidget);
    });

    testWidgets('GivenOpenFinanceRequired_WhenReauthenticating_ThenSeePlans '
        '(UC-52 AF-02)', (tester) async {
      final repo = await pump(
        tester,
        connections: [
          connection(state: BankConnectionState.requiresReauthentication),
        ],
      );
      repo.writeFailure = const Failure(
        message: 'Some other words of the API.',
        kind: FailureKind.paymentRequired,
        code: 'open-finance-required',
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Reauthenticate'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();

      expect(
        find.text('Bank connections come with Sync + Open Finance.'),
        findsOneWidget,
      );
      expect(find.text('See plans'), findsOneWidget);
    });

    testWidgets('Given a synchronization already running for a connection '
        'When it is shown '
        'Then its progress is shown and another cannot be started '
        '(UC-31 AF-06)', (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final jobs = FakeJobs([runningJobFor('conn-1')]);
      final container = ProviderContainer(
        overrides: [
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          connectionRepositoryProvider.overrideWithValue(
            FakeConnections(Success([connection()])),
          ),
          importJobRepositoryProvider.overrideWithValue(jobs),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ConnectionsScreen()),
        ),
      );
      // The progress bar never settles, so frames are pumped by hand.
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump();
      }

      expect(
        find.text('Synchronizing now — 42 rows read so far.'),
        findsOneWidget,
      );
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Synchronizing…'),
      );
      expect(button.onPressed, isNull);

      // The job finishes, so the jobs stop being polled.
      jobs.jobs = const [];
      await tester.pump(jobPollInterval);
      await tester.pump();

      expect(find.widgetWithText(FilledButton, 'Synchronize now'), findsOne);
    });

    testWidgets('Given a connection needing reauthentication '
        'When the user continues and the API accepts '
        'Then it is reauthenticated (UC-31 step 3)', (tester) async {
      final repo = await pump(
        tester,
        connections: [
          connection(state: BankConnectionState.requiresReauthentication),
        ],
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Reauthenticate'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();

      expect(repo.calls, ['reauth:conn-1']);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('Given a connection needing reauthentication '
        'When the API refuses it '
        'Then its reason is shown', (tester) async {
      final repo = await pump(
        tester,
        connections: [
          connection(state: BankConnectionState.requiresReauthentication),
        ],
      );
      repo.writeFailure = const Failure(
        message: 'The institution did not accept the request.',
        kind: FailureKind.conflict,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Reauthenticate'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();

      expect(
        find.text('The institution did not accept the request.'),
        findsOneWidget,
      );
    });

    testWidgets('Given revocation is confirmed '
        'When the API refuses it '
        'Then its reason is shown', (tester) async {
      final repo = await pump(tester, connections: [connection()]);
      repo.writeFailure = const Failure(
        message: 'That connection is already revoked.',
        kind: FailureKind.conflict,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Revoke'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Revoke'));
      await tester.pumpAndSettle();

      expect(find.text('That connection is already revoked.'), findsOneWidget);
    });
  });

  group('BankConnectionState', () {
    test('Given a status this build does not recognize '
        'When it is mapped '
        'Then it is unknown rather than assumed to be working', () {
      expect(BankConnectionState.from(null), BankConnectionState.unknown);
    });
  });
}
