import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/ingestion/data/import_job_repository.dart';
import 'package:fortuna_ui/features/ingestion/ui/import_jobs_screen.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/look_expectations.dart';

class FakeJobRepository implements ImportJobRepository {
  FakeJobRepository(this.next, {this.totalPages = 1});

  Result<List<ImportJob>> Function() next;

  /// How many pages the jobs claim to fill; each request is answered as the
  /// page it asked for.
  final int totalPages;
  Failure<void>? retryFailure;
  final List<String> retried = [];
  final List<int> pagesRead = [];

  int get listCalls => pagesRead.length;

  @override
  Future<Result<PagedList<ImportJob>>> page(int pageNumber) async {
    pagesRead.add(pageNumber);
    return switch (next()) {
      Success(:final value) => Success(
        PagedList(
          items: value,
          pageNumber: pageNumber,
          totalItems: value.length * totalPages,
          totalPages: value.isEmpty ? 0 : totalPages,
        ),
      ),
      Failure(:final message, :final kind) => Failure(
        message: message,
        kind: kind,
      ),
    };
  }

  @override
  Future<Result<List<ImportJob>>> unfinished() async => switch (next()) {
    Success(:final value) => Success([
      for (final job in value)
        if (!job.isFinished) job,
    ]),
    final Failure<List<ImportJob>> failure => failure,
  };

  @override
  Future<Result<ImportJob>> read(String id) async =>
      const Failure(message: 'unused', kind: FailureKind.notFound);

  @override
  Future<Result<void>> retry(String id) async {
    retried.add(id);
    return retryFailure ?? const Success(null);
  }
}

ImportJob job({
  String id = 'job-1',
  JobState state = JobState.completed,
  int processed = 400,
  int imported = 397,
  int duplicates = 2,
  int rejected = 1,
  String? failureReason,
}) => ImportJob(
  id: id,
  state: state,
  processed: processed,
  imported: imported,
  duplicates: duplicates,
  rejected: rejected,
  startedAt: DateTime(2026, 9, 8, 14, 30),
  failureReason: failureReason,
);

Future<(FakeJobRepository, ProviderContainer)> pumpJobs(
  WidgetTester tester,
  Result<List<ImportJob>> Function() next, {
  int totalPages = 1,

  /// False while a job is running: an indeterminate progress bar animates for
  /// ever by design, so `pumpAndSettle` would never return.
  bool settle = true,
  List<Override> extra = const [],
}) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final repository = FakeJobRepository(next, totalPages: totalPages);
  final container = ProviderContainer(
    overrides: [
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      importJobRepositoryProvider.overrideWithValue(repository),
      ...extra,
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: ImportJobsScreen()),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  return (repository, container);
}

void main() {
  group('ImportJobsScreen', () {
    testWidgets('Given a finished import with mixed outcomes '
        'When it is shown '
        'Then imported, duplicate and rejected counts appear separately '
        '(UC-33 main flow, AF-02)', (tester) async {
      final (_, _) = await pumpJobs(tester, () => Success([job()]));

      expect(find.text('Finished'), findsOneWidget);
      expect(find.text('397'), findsOneWidget);
      expect(find.text('imported'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('skipped as duplicates'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('rejected'), findsOneWidget);

      // Never collapsed into one verdict.
      expect(
        find.textContaining('Some rows landed and some did not'),
        findsOneWidget,
      );
    });

    testWidgets('Given a finished import with rows imported and rejected '
        'When its outcomes are shown '
        'Then the imported count is in the success tone and the rejected '
        'count in the error tone', (tester) async {
      final (_, _) = await pumpJobs(tester, () => Success([job()]));

      Color? colourOf(String figure) =>
          tester.widget<Text>(find.text(figure)).style?.color;
      final colors = BifrostColors.of(tester.element(find.text('397')));
      expect(colourOf('397'), colors.success);
      expect(colourOf('1'), colors.error);
    });

    testWidgets('Given a failed import that imported nothing '
        'When its outcomes are shown '
        'Then the zero imported reads muted, as a zero rejected does', (
      tester,
    ) async {
      final (_, _) = await pumpJobs(
        tester,
        () => Success([
          job(
            state: JobState.failed,
            processed: 0,
            imported: 0,
            duplicates: 3,
            rejected: 0,
            failureReason: 'No amount column.',
          ),
        ]),
      );

      final zeros = find.text('0');
      expect(zeros, findsNWidgets(2));
      final colors = BifrostColors.of(tester.element(zeros.first));
      for (final zero in zeros.evaluate()) {
        expect((zero.widget as Text).style?.color, colors.muted);
      }
    });

    testWidgets('Given a running import '
        'When it is shown '
        'Then progress is indeterminate and no percentage is invented '
        '(UC-33 AF-05)', (tester) async {
      final (_, container) = await pumpJobs(
        tester,
        () => Success([job(state: JobState.running, processed: 120)]),
        settle: false,
      );

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      // Indeterminate: the API supplies no total, so there is nothing to
      // compute a fraction from.
      expect(bar.value, isNull);

      expect(find.text('120 rows read so far'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);

      // Disposed here rather than in a tear-down, so the poll timer is gone
      // before the framework checks for pending timers.
      container.dispose();
      await tester.pump();
    });

    testWidgets('Given a failed import '
        'When it is shown '
        'Then the reason and a retry are offered (UC-33 AF-01)', (
      tester,
    ) async {
      final (_, _) = await pumpJobs(
        tester,
        () => Success([
          job(
            state: JobState.failed,
            imported: 0,
            duplicates: 0,
            rejected: 0,
            failureReason: 'The workbook could not be read.',
          ),
        ]),
      );

      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('The workbook could not be read.'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Retry this import'),
        findsOneWidget,
      );
    });

    testWidgets('Given a failed import '
        'When its reason is shown '
        'Then the error\'s icon is beside the words, and the words are in '
        'the text colour rather than resting on the colour alone', (
      tester,
    ) async {
      await pumpJobs(
        tester,
        () => Success([
          job(
            state: JobState.failed,
            failureReason: 'The workbook could not be read.',
          ),
        ]),
      );

      expectErrorLine(tester, find.text('The workbook could not be read.'));
    });

    testWidgets('Given a finished import '
        'When it is shown '
        'Then its records are a link that starts on the card\'s text edge', (
      tester,
    ) async {
      await pumpJobs(tester, () => Success([job()]));

      final link = find.byKey(const Key('jobs.records.job-1'));
      expect(tester.widget(link), isA<BifrostLinkButton>());
      // The state pill opens the card's content, on its text edge.
      expect(
        tester.getTopLeft(link).dx,
        tester.getTopLeft(find.byType(BifrostStatusPill)).dx,
      );
    });

    testWidgets('Given a failed import '
        'When retry is pressed '
        'Then a new job is requested and the previous one stays visible '
        '(UC-33 AF-03)', (tester) async {
      final (repository, _) = await pumpJobs(
        tester,
        () =>
            Success([job(state: JobState.failed, failureReason: 'It failed.')]),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Retry this import'));
      await tester.pumpAndSettle();

      expect(repository.retried, ['job-1']);
      // The previous outcome is still on screen: a retry that erased what
      // went wrong would take away the only evidence of why.
      expect(find.text('It failed.'), findsOneWidget);
    });

    testWidgets('Given a retry the API refuses '
        'When it is pressed '
        "Then the API's reason is shown", (tester) async {
      final (repository, _) = await pumpJobs(
        tester,
        () => Success([job(state: JobState.failed)]),
      );
      repository.retryFailure = const Failure(
        message: 'That job can no longer be retried.',
        kind: FailureKind.conflict,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Retry this import'));
      await tester.pumpAndSettle();

      expect(find.text('That job can no longer be retried.'), findsOneWidget);
    });

    testWidgets('Given no imports '
        'When the screen settles '
        'Then an empty state explains what will appear here', (tester) async {
      final (_, _) = await pumpJobs(tester, () => const Success([]));

      expect(find.text('No imports yet'), findsOneWidget);
    });

    testWidgets('Given the jobs cannot be read '
        'When the screen settles '
        'Then the reason is shown with a retry', (tester) async {
      final (_, _) = await pumpJobs(
        tester,
        () => const Failure(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );

      expect(find.text('The instance could not be reached.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
    });

    testWidgets('Given only finished jobs '
        'When the screen settles '
        'Then the instance is not polled again', (tester) async {
      // Polling a static list would be noise against the instance for
      // nothing — the loop stops when nothing is running.
      final (repository, _) = await pumpJobs(
        tester,
        () => Success([job(state: JobState.completed)]),
      );

      expect(repository.listCalls, 1);

      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      expect(repository.listCalls, 1);
    });

    testWidgets('Given the jobs are showing '
        'When they are refreshed '
        'Then they are read again and every job is listed', (tester) async {
      var jobs = [job()];
      final (repository, _) = await pumpJobs(tester, () => Success(jobs));

      jobs = [job(), job(id: 'job-2', state: JobState.failed)];
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();

      expect(repository.listCalls, 2);
      expect(find.text('Finished'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
    });

    testWidgets('Given the jobs could not be read '
        'When the user retries and they can be '
        'Then the jobs are shown', (tester) async {
      var reachable = false;
      final (repository, _) = await pumpJobs(
        tester,
        () => reachable
            ? Success([job()])
            : const Failure(
                message: 'The instance could not be reached.',
                kind: FailureKind.unreachable,
              ),
      );

      reachable = true;
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      await tester.pumpAndSettle();

      expect(repository.listCalls, 2);
      expect(find.text('Finished'), findsOneWidget);
    });

    testWidgets('Given jobs that fill three pages '
        'When the screen settles '
        'Then only the newest page is asked for, and the pager says where '
        'the reader is (UC-25)', (tester) async {
      final (repository, _) = await pumpJobs(
        tester,
        () => Success([job()]),
        totalPages: 3,
      );

      expect(repository.pagesRead, [1]);
      expect(find.text('Page 1 of 3'), findsOneWidget);
      expect(find.text('3 jobs'), findsOneWidget);
    });

    testWidgets('Given the first of three pages of jobs '
        'When the next page is chosen '
        'Then page 2 is asked for and shown', (tester) async {
      final (repository, _) = await pumpJobs(
        tester,
        () => Success([job()]),
        totalPages: 3,
      );

      await tester.tap(find.byKey(const Key('jobs.next')));
      await tester.pumpAndSettle();

      expect(repository.pagesRead.last, 2);
      expect(find.text('Page 2 of 3'), findsOneWidget);
    });

    testWidgets('Given no imports '
        'When the screen settles '
        'Then no pager is shown', (tester) async {
      await pumpJobs(tester, () => const Success([]));

      expect(find.byKey(const Key('jobs.pageNumber')), findsNothing);
    });

    testWidgets('Given a job in a state this build does not know '
        'When it is shown '
        'Then it is labelled unknown and treated as still going', (
      tester,
    ) async {
      final (_, container) = await pumpJobs(
        tester,
        () => Success([job(state: JobState.unknown, processed: 0)]),
        settle: false,
      );

      expect(find.text('Unknown'), findsOneWidget);
      expect(find.text('Starting…'), findsOneWidget);

      // Disposed here, so the poll timer is gone before the framework checks
      // for pending timers.
      container.dispose();
      await tester.pump();
    });

    testWidgets('Given a finished job '
        'When its records are reviewed '
        'Then the application goes to that job\'s records (UC-34 step 1)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        initialLocation: Routes.imports,
        routes: [
          GoRoute(
            path: Routes.imports,
            builder: (_, _) => const ImportJobsScreen(),
          ),
          GoRoute(
            path: '${Routes.imports}/:id/records',
            builder: (_, state) =>
                Text('Records of ${state.pathParameters['id']}'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
            preferencesStoreProvider.overrideWithValue(
              InMemoryPreferencesStore(),
            ),
            importJobRepositoryProvider.overrideWithValue(
              FakeJobRepository(() => Success([job()])),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('jobs.records.job-1')));
      await tester.pumpAndSettle();

      expect(find.text('Records of job-1'), findsOneWidget);
    });
  });

  group('JobState', () {
    test('Given a status this build does not recognize '
        'When it is mapped '
        'Then it is unknown rather than guessed at', () {
      expect(JobState.from(null), JobState.unknown);
    });

    test('Given each finished state '
        'When it is asked '
        'Then completed and failed are finished and the others are not', () {
      expect(JobState.completed.isFinished, isTrue);
      expect(JobState.failed.isFinished, isTrue);
      expect(JobState.running.isFinished, isFalse);
      expect(JobState.pending.isFinished, isFalse);
    });
  });
}
