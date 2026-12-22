import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/bindings/worker_core_dispatcher.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/features/data_safety/ui/core_problem_notice.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/bindings/worker_core_dispatcher_test.dart'
    show FakePorts, failingWith;

/// A core that reports the problems a test tells it to, and records the calls
/// that reach it.
class FakeProblemDispatcher implements CoreDispatcher, CoreProblemSource {
  final _problems = StreamController<CoreUnavailableKind>.broadcast();
  final List<String> calls = [];

  void report(CoreUnavailableKind kind) => _problems.add(kind);

  @override
  Stream<CoreUnavailableKind> get problems => _problems.stream;

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    calls.add(symbol);
    return const CoreResponse(status: 200, body: '{"success":true}');
  }

  @override
  Future<void> dispose() => _problems.close();
}

/// The app's shape around the notice: a router with the overview and setup,
/// and the notice over whichever is shown.
Future<List<FakeProblemDispatcher>> pumpNotice(
  WidgetTester tester, {
  bool holdsCopy = false,
}) async {
  final dispatchers = <FakeProblemDispatcher>[];
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Text('The overview')),
      GoRoute(path: '/setup', builder: (_, _) => const Text('The setup')),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (holdsCopy) ...[
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: 'https://fortuna.example',
              googleClientId: '',
              transport: Transport.http,
              databasePath: '',
            ),
          ),
          instanceConfigProvider.overrideWith(_CopyInstance.new),
        ],
        coreDispatcherProvider.overrideWith((ref) {
          final dispatcher = FakeProblemDispatcher();
          dispatchers.add(dispatcher);
          ref.onDispose(dispatcher.dispose);
          return dispatcher;
        }),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => CoreProblemNotice(
          onUseServer: () => router.go('/setup'),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return dispatchers;
}

class _CopyInstance extends InstanceConfigController {
  @override
  InstanceConfig build() => const InstanceConfig(
    address: 'https://fortuna.example',
    mode: AppMode.connected,
    coreLibrary: CoreLibraryAvailability.available,
    localCopy: LocalCopyMarker(
      address: 'https://fortuna.example',
      subject: 's1',
    ),
  );
}

void main() {
  group('CoreProblemNotice', () {
    testWidgets('GivenCopyHeld_WhenOpenElsewhereReported_ThenNoNotice', (
      tester,
    ) async {
      final dispatchers = await pumpNotice(tester, holdsCopy: true);

      dispatchers.single.report(CoreUnavailableKind.openElsewhere);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('core.openElsewhere')), findsNothing);
      expect(find.text('The overview'), findsOneWidget);

      dispatchers.single.report(CoreUnavailableKind.storageUnavailable);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('core.storageUnavailable')), findsOneWidget);
    });

    testWidgets('Given no problem '
        'When the app is shown '
        'Then no notice', (tester) async {
      await pumpNotice(tester);

      expect(find.text('The overview'), findsOneWidget);
      expect(find.byKey(const Key('core.openElsewhere')), findsNothing);
      expect(find.byKey(const Key('core.storageUnavailable')), findsNothing);
    });

    testWidgets('Given open elsewhere '
        'When the notice shows '
        'Then "Try again" retries the core (FR-CF-12)', (tester) async {
      final dispatchers = await pumpNotice(tester);

      dispatchers.single.report(CoreUnavailableKind.openElsewhere);
      await tester.pumpAndSettle();

      final notice = find.byKey(const Key('core.openElsewhere'));
      expect(notice, findsOneWidget);
      expect(
        tester.widget<Text>(notice).data,
        'Fortuna is open in another tab or window. Close it there, then select Try '
        'again.',
      );
      expect(find.text('The overview'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      // A new dispatcher, whose first call starts a new worker.
      expect(dispatchers, hasLength(2));
      expect(dispatchers.last.calls, isNotEmpty);
      expect(find.byKey(const Key('core.openElsewhere')), findsNothing);

      // Still held by the other tab: the notice comes back.
      dispatchers.last.report(CoreUnavailableKind.openElsewhere);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('core.openElsewhere')), findsOneWidget);
    });

    testWidgets('Given storage unavailable '
        'When "Use a server instead" is selected '
        'Then setup is shown', (tester) async {
      final dispatchers = await pumpNotice(tester);

      dispatchers.single.report(CoreUnavailableKind.storageUnavailable);
      await tester.pumpAndSettle();

      final notice = find.byKey(const Key('core.storageUnavailable'));
      expect(notice, findsOneWidget);
      expect(
        tester.widget<Text>(notice).data,
        "This browser cannot keep Fortuna's data here, for example in a "
        'private window. Use a regular window, or connect to an instance.',
      );

      await tester.tap(find.text('Use a server instead'));
      await tester.pumpAndSettle();

      expect(find.text('The setup'), findsOneWidget);
      expect(find.byKey(const Key('core.storageUnavailable')), findsNothing);
    });

    testWidgets(
      'Given the web core met another tab at start, before the notice '
      'was built '
      'When the app is shown '
      'Then the notice shows it (FR-CF-12, UC-01 AF-11)',
      (tester) async {
        final ports = FakePorts([
          failingWith(CoreUnavailableKind.openElsewhere),
        ]);
        final dispatcher = WorkerCoreDispatcher(ports.open);
        addTearDown(dispatcher.dispose);
        await tester.runAsync(
          () => dispatcher
              .call('fortuna_api_local_accounts_status_get', '{}')
              .then((_) {}, onError: (Object _) {}),
        );

        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const Text('The sign-in')),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [coreDispatcherProvider.overrideWithValue(dispatcher)],
            child: MaterialApp.router(
              routerConfig: router,
              builder: (context, child) =>
                  CoreProblemNotice(onUseServer: () {}, child: child!),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('core.openElsewhere')), findsOneWidget);
        expect(find.text('The sign-in'), findsOneWidget);
      },
    );

    testWidgets('Given a notice is shown '
        'When the semantics tree is read '
        'Then the message and its action are in it, the message as a live '
        'region', (tester) async {
      final semantics = tester.ensureSemantics();
      final dispatchers = await pumpNotice(tester);

      dispatchers.single.report(CoreUnavailableKind.openElsewhere);
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(find.byKey(const Key('core.openElsewhere'))),
        matchesSemantics(
          label:
              'Fortuna is open in another tab or window. Close it there, then select Try '
              'again.',
          isLiveRegion: true,
        ),
      );
      expect(find.bySemanticsLabel('Try again'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('Given the core crashed '
        'When it is reported '
        'Then no notice: the failed request says so itself', (tester) async {
      final dispatchers = await pumpNotice(tester);

      dispatchers.single.report(CoreUnavailableKind.crashed);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('core.openElsewhere')), findsNothing);
      expect(find.byKey(const Key('core.storageUnavailable')), findsNothing);
    });
  });
}
