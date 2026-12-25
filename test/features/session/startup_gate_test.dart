import 'dart:async';

import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MethodCall, SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/theme.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/ffi_transport.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/session/data/session_repository.dart';
import 'package:fortuna_ui/features/session/ui/startup_gate.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session/token_claims_test.dart' show tokenWith;

class _Repository implements SessionRepository {
  _Repository(this.next);

  Result<VerifiedProfile> Function() next;
  int calls = 0;

  @override
  Future<Result<VerifiedProfile>> verifyCurrentToken() async {
    calls++;
    return next();
  }
}

Widget harness({
  required TokenStore tokenStore,
  required SessionRepository repository,
}) => ProviderScope(
  overrides: [
    appConfigProvider.overrideWithValue(
      const AppConfig(
        apiBaseUrl: 'https://fortuna.example',
        googleClientId: '',
        transport: Transport.http,
        databasePath: '',
      ),
    ),
    tokenStoreProvider.overrideWithValue(tokenStore),
    sessionRepositoryProvider.overrideWithValue(repository),
  ],
  child: const StartupGate(
    child: MaterialApp(home: Scaffold(body: Text('the application'))),
  ),
);

/// Opens the gate at [location], as an emailed link would open the
/// application, and records what the start-up screens print and what they tell
/// the platform's navigation channel.
final class _Opened {
  _Opened(WidgetTester tester, String location) {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = location;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );

    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
    // A tearDown of the test's own, so that it runs before the framework
    // checks that debugPrint was put back.
    addTearDown(() => debugPrint = previousDebugPrint);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.navigation, (call) async {
      navigation.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.navigation, null),
    );
  }

  final printed = <String>[];
  final navigation = <MethodCall>[];
}

/// A verification that has not answered yet: the gate stays on its restoring
/// screen.
class _Unanswered implements SessionRepository {
  @override
  Future<Result<VerifiedProfile>> verifyCurrentToken() =>
      Completer<Result<VerifiedProfile>>().future;
}

Future<InMemoryTokenStore> _storeWithToken() async {
  final store = InMemoryTokenStore();
  await store.write(tokenWith({'id': 's', 'role': 3}));
  return store;
}

void main() {
  group('StartupGate', () {
    testWidgets('Given restoration has not finished '
        'When the gate is built '
        'Then the application behind it is not shown', (tester) async {
      await tester.pumpWidget(
        harness(
          tokenStore: InMemoryTokenStore(),
          repository: _Repository(() => const Success(VerifiedProfile())),
        ),
      );

      // The first frame, before the post-frame restore has run.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('the application'), findsNothing);

      await tester.pumpAndSettle();
    });

    testWidgets('Given a platform in the dark '
        'When the session is being restored '
        "Then the screen is drawn in Fortuna's dark theme: its background "
        'and its gold accent', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(
        harness(tokenStore: await _storeWithToken(), repository: _Unanswered()),
      );
      await tester.pump();

      final dark = FortunaTheme.dark();
      final spinner = find.byType(CircularProgressIndicator);
      final scaffold = find.ancestor(
        of: spinner,
        matching: find.byType(Scaffold),
      );
      final ground = tester
          .widget<Material>(
            find
                .descendant(of: scaffold, matching: find.byType(Material))
                .first,
          )
          .color;
      expect(ground, dark.scaffoldBackgroundColor);
      final theme = Theme.of(tester.element(spinner));
      expect(theme.colorScheme.primary, dark.colorScheme.primary);
      expect(
        theme.progressIndicatorTheme.color ?? theme.colorScheme.primary,
        dark.colorScheme.primary,
      );
    });

    testWidgets('Given restoration fails '
        'When the gate says so '
        "Then its retry is the theme's filled button", (tester) async {
      await tester.pumpWidget(
        harness(
          tokenStore: await _storeWithToken(),
          repository: _Repository(
            () => const Failure(
              message: 'The instance could not be reached.',
              kind: FailureKind.unreachable,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final retry = find.widgetWithText(FilledButton, 'Retry');
      expect(
        FilledButtonTheme.of(tester.element(retry)).style,
        FortunaTheme.light().filledButtonTheme.style,
      );
    });

    testWidgets('Given restoration completes '
        'When the gate settles '
        'Then the application is shown', (tester) async {
      await tester.pumpWidget(
        harness(
          tokenStore: InMemoryTokenStore(),
          repository: _Repository(() => const Success(VerifiedProfile())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('the application'), findsOneWidget);
    });

    testWidgets('Given the instance cannot be reached '
        'When the gate settles '
        'Then it explains and offers a retry, and the application stays hidden '
        '(UC-11 AF-03)', (tester) async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith({'id': 's', 'role': 3}));

      await tester.pumpWidget(
        harness(
          tokenStore: store,
          repository: _Repository(
            () => const Failure(
              message: 'The instance could not be reached.',
              kind: FailureKind.unreachable,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Could not restore your session'), findsOneWidget);
      expect(find.text('The instance could not be reached.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
      expect(find.text('the application'), findsNothing);
    });

    testWidgets('Given the web core is open in another tab '
        'When the gate settles '
        'Then its message is offered with "Try again", the action it names '
        '(FR-CF-12)', (tester) async {
      final message = coreProblemMessage(CoreUnavailableKind.openElsewhere)!;
      final repository = _Repository(
        () => Failure(message: message, kind: FailureKind.unreachable),
      );

      await tester.pumpWidget(
        harness(tokenStore: await _storeWithToken(), repository: repository),
      );
      await tester.pumpAndSettle();

      expect(find.text(message), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
      await tester.pumpAndSettle();
      expect(repository.calls, 2);
    });

    testWidgets('Given a failed restoration '
        'When retry is tapped and the instance answers '
        'Then the application is shown', (tester) async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith({'id': 's', 'role': 3}));
      final repository = _Repository(
        () => const Failure(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );

      await tester.pumpWidget(
        harness(tokenStore: store, repository: repository),
      );
      await tester.pumpAndSettle();

      repository.next = () => const Success(VerifiedProfile());
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      await tester.pumpAndSettle();

      expect(find.text('the application'), findsOneWidget);
      expect(repository.calls, 2);
    });

    testWidgets('Given secure storage is unavailable '
        'When the gate settles '
        'Then the application is shown, never stuck at start-up '
        '(UC-11 AF-04)', (tester) async {
      await tester.pumpWidget(
        harness(
          tokenStore: _UnavailableStore(),
          repository: _Repository(() => const Success(VerifiedProfile())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('the application'), findsOneWidget);
      expect(find.text('Could not restore your session'), findsNothing);
    });

    for (final (name, key) in [
      ('Enter', LogicalKeyboardKey.enter),
      ('Space', LogicalKeyboardKey.space),
    ]) {
      testWidgets('Given a failed restoration '
          'When Tab is pressed and then $name '
          'Then Retry takes the focus and retries', (tester) async {
        final repository = _Repository(
          () => const Failure(
            message: 'The instance could not be reached.',
            kind: FailureKind.unreachable,
          ),
        );

        await tester.pumpWidget(
          harness(tokenStore: await _storeWithToken(), repository: repository),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();

        expect(Focus.of(tester.element(find.text('Retry'))).hasFocus, isTrue);

        repository.next = () => const Success(VerifiedProfile());
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();

        expect(repository.calls, 2);
        expect(find.text('the application'), findsOneWidget);
      });
    }

    group('opened at an emailed link (#162)', () {
      const link = '/verify-email?token=secret';

      testWidgets('Given the application opened at a link with a token '
          'When the gate shows its restoring screen '
          'Then nothing it reports or prints mentions the token', (
        tester,
      ) async {
        final opened = _Opened(tester, link);

        await tester.pumpWidget(
          harness(
            tokenStore: await _storeWithToken(),
            repository: _Unanswered(),
          ),
        );
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        // "Could not navigate to initial route" is reported as a FlutterError,
        // which the test framework holds for takeException, not printed.
        expect(tester.takeException(), isNull);
        expect(opened.printed.where((m) => m.contains('secret')), isEmpty);
      });

      testWidgets('Given the application opened at a link with a token '
          'When the gate shows that restoring failed '
          'Then nothing it reports or prints mentions the token', (
        tester,
      ) async {
        final opened = _Opened(tester, link);

        await tester.pumpWidget(
          harness(
            tokenStore: await _storeWithToken(),
            repository: _Repository(
              () => const Failure(
                message: 'The instance could not be reached.',
                kind: FailureKind.unreachable,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Could not restore your session'), findsOneWidget);
        // "Could not navigate to initial route" is reported as a FlutterError,
        // which the test framework holds for takeException, not printed.
        expect(tester.takeException(), isNull);
        expect(opened.printed.where((m) => m.contains('secret')), isEmpty);
      });

      testWidgets('Given the application opened at a link '
          'When the gate shows its restoring screen '
          'Then it tells the platform of no route and no history mode', (
        tester,
      ) async {
        final opened = _Opened(tester, link);

        await tester.pumpWidget(
          harness(
            tokenStore: await _storeWithToken(),
            repository: _Unanswered(),
          ),
        );
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(opened.navigation.map((call) => call.method), isEmpty);
      });

      testWidgets('Given the application opened at a link '
          'When the gate shows that restoring failed '
          'Then it tells the platform of no route and no history mode', (
        tester,
      ) async {
        final opened = _Opened(tester, link);

        await tester.pumpWidget(
          harness(
            tokenStore: await _storeWithToken(),
            repository: _Repository(
              () => const Failure(
                message: 'The instance could not be reached.',
                kind: FailureKind.unreachable,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
        expect(opened.navigation.map((call) => call.method), isEmpty);
      });
    });
  });
}

class _UnavailableStore implements TokenStore {
  @override
  Future<String?> read() async => throw StateError('unavailable');

  @override
  Future<void> write(String token) async {}

  @override
  Future<void> clear() async {}

  @override
  bool get usable => true;
}
