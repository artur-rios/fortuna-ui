import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_sign_out.dart';
import 'package:fortuna_ui/features/session/ui/sign_out_action.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/copy_instance.dart';
import '../local_copy/support/fake_controllers.dart';

class _UnclearableStore implements TokenStore {
  String? _token = 'a-token';

  @override
  Future<String?> read() async => _token;

  @override
  Future<void> write(String token) async => _token = token;

  @override
  Future<void> clear() async => throw StateError('cannot clear');

  @override
  bool get usable => true;
}

const _session = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'subject-1',
);

Future<ProviderContainer> pumpWith(
  WidgetTester tester,
  TokenStore store, {
  List<Override> overrides = const [],
}) async {
  final container = ProviderContainer(
    overrides: [tokenStoreProvider.overrideWithValue(store), ...overrides],
  );
  addTearDown(container.dispose);

  await container
      .read(sessionProvider.notifier)
      .grant(token: 'a-token', session: _session);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(
          appBar: null,
          body: Scaffold(appBar: null, body: Center(child: SignOutAction())),
        ),
      ),
    ),
  );

  return container;
}

void main() {
  group('SignOutAction', () {
    testWidgets('Given a session '
        'When sign out is pressed '
        'Then the session ends (UC-12 main flow)', (tester) async {
      final store = InMemoryTokenStore();
      final container = await pumpWith(tester, store);

      await tester.tap(find.byIcon(Icons.logout));
      await tester.pumpAndSettle();

      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(await store.read(), isNull);
    });

    testWidgets('Given the token cannot be removed '
        'When sign out is pressed '
        'Then the failure is shown and the session is kept (UC-12 AF-04)', (
      tester,
    ) async {
      final container = await pumpWith(tester, _UnclearableStore());

      await tester.tap(find.byIcon(Icons.logout));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.textContaining('could not be ended on this device'),
        findsOneWidget,
      );
      expect(container.read(sessionProvider), isA<SignedIn>());
    });

    testWidgets('Given a successful sign out '
        'When it completes '
        'Then nothing is announced — the guard does the navigating', (
      tester,
    ) async {
      await pumpWith(tester, InMemoryTokenStore());

      await tester.tap(find.byIcon(Icons.logout));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('GivenNoCopy_WhenSignOutTapped_ThenSignedOutAsToday '
        '(UC-12 main flow, UC-60)', (tester) async {
      final store = InMemoryTokenStore();
      final copySignOut = FakeCopySignOut();
      final container = await pumpWith(
        tester,
        store,
        overrides: [
          copySignOutControllerProvider.overrideWith(() => copySignOut),
        ],
      );

      await tester.tap(find.byIcon(Icons.logout));
      await tester.pumpAndSettle();

      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(await store.read(), isNull);
      expect(copySignOut.calls, isEmpty, reason: 'no copy to ask about');
      expect(find.byKey(const Key('localCopy.signOut')), findsNothing);
    });

    testWidgets('GivenCopy_WhenSignOutTapped_ThenAskedBeforeAnythingEnds '
        '(UC-60 AF-01)', (tester) async {
      final store = InMemoryTokenStore();
      final copySignOut = FakeCopySignOut()
        ..onBegin = (c) => c.become(
          const CopySignOutAsk(
            unsent: 2,
            canSend: true,
            forAnotherSubject: false,
          ),
        );
      final container = await pumpWith(
        tester,
        store,
        overrides: [
          instanceConfigProvider.overrideWith(() => CopyInstance('subject-1')),
          copySignOutControllerProvider.overrideWith(() => copySignOut),
        ],
      );

      await tester.tap(find.byIcon(Icons.logout));
      await tester.pumpAndSettle();

      expect(copySignOut.calls, ['begin']);
      expect(find.byKey(const Key('localCopy.signOut')), findsOneWidget);
      expect(container.read(sessionProvider), isA<SignedIn>());
      expect(await store.read(), 'a-token');
    });
  });
}
