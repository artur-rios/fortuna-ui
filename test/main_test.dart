/// What `main` hands the application at start-up.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/entry_location.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/secure_storage_health.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/main.dart';

ProviderContainer startedWith(
  WidgetTester tester,
  String defaultRouteName, {
  SecureStorageHealth? storageHealth,
}) {
  tester.binding.platformDispatcher.defaultRouteNameTestValue =
      defaultRouteName;
  addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);

  final container = ProviderContainer(
    overrides: startupOverrides(
      preferences: InMemoryPreferencesStore(),
      tokens: InMemoryTokenStore(),
      deviceKeys: InMemoryDeviceKeyStore(),
      storageHealth: storageHealth ?? SecureStorageHealth(),
    ),
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('Start-up (#154)', () {
    testWidgets('Given the application opened at an emailed link '
        'When start-up builds its providers '
        'Then the router is handed that address, token and all', (
      tester,
    ) async {
      final container = startedWith(tester, '/verify-email?token=abc');

      expect(
        container.read(entryLocationProvider).take(),
        '/verify-email?token=abc',
      );
    });

    testWidgets('Given the application opened at no particular address '
        'When start-up builds its providers '
        'Then the router is handed home', (tester) async {
      final container = startedWith(tester, '/');

      expect(container.read(entryLocationProvider).take(), Routes.home);
    });

    testWidgets('Given start-up has built its providers '
        'When the platform\'s default route changes afterwards, as on the web '
        'once anything navigates '
        'Then the router is still handed the address read at start-up', (
      tester,
    ) async {
      final container = startedWith(tester, '/sign-up?code=ABCD-1234');

      tester.binding.platformDispatcher.defaultRouteNameTestValue = '/';

      expect(
        container.read(entryLocationProvider).take(),
        '/sign-up?code=ABCD-1234',
      );
    });

    testWidgets('GivenTheSecureStorageHealthTheTokenStoreKeeps_WhenStartUp'
        'BuildsItsProviders_ThenTheAppReadsThatOne (A74)', (tester) async {
      final health = SecureStorageHealth();
      final container = startedWith(tester, '/', storageHealth: health);

      health.markReset();

      expect(container.read(secureStorageHealthProvider).resetThisRun, isTrue);
    });
  });
}
