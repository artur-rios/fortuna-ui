/// Application entry point.
///
/// Start-up order matters and is deliberate: the platform stores are opened
/// first, then the instance configuration is restored, and only then is the
/// application shown. Session restoration itself is `UC-11` and runs behind the
/// router's guard, which sends an unauthenticated user to sign-in before any
/// screen holding financial data is built.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/entry_location.dart';
import 'core/bindings/core_library.dart';
import 'core/config/instance_config.dart';
import 'core/network/offline_capabilities.dart';
import 'core/session/session_controller.dart';
import 'core/storage/device_key_store.dart';
import 'core/storage/preferences_store.dart';
import 'core/storage/secure_storage_health.dart';
import 'core/storage/token_store.dart';
import 'features/session/ui/startup_gate.dart';

Future<void> main() async {
  // Route on the path, not the fragment (#154). The links Heimdall e-mails
  // for this application — `/verify-email?token=…`, `/password-reset?token=…`,
  // `/sign-up?code=…` — carry no fragment, so under Flutter's default hash
  // strategy each resolved to `/` and lost its token or code; and
  // docker/nginx.conf, which falls back to the app on any path and withholds
  // the Referer by path, is written for these addresses. First, because the
  // engine refuses a strategy once it has initialised; a no-op off the web.
  usePathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();

  // Android's documents directory, where the core keeps its database there,
  // is an asynchronous platform answer; resolved once here so the core can be
  // configured without waiting. Nothing to do anywhere else.
  await preparePlatformDirectories();

  final preferences = await SharedPreferencesStore.open();
  // What the token store learns of the secure storage at the restore, for
  // the rest of the app to read (A74).
  final storageHealth = SecureStorageHealth();

  final container = ProviderContainer(
    overrides: startupOverrides(
      preferences: preferences,
      tokens: SecureTokenStore(null, storageHealth),
      deviceKeys: SecureDeviceKeyStore(),
      storageHealth: storageHealth,
    ),
  );

  // The instance has to be resolved before a client can be built against it,
  // which is why UC-01 precedes UC-11 in the start-up order.
  await container.read(instanceConfigProvider.notifier).restore();

  // Offline, ask the core once what it does not implement, so the screens
  // that depend on it can say so before the user reaches for them. Kept alive
  // for the process, and re-read only if the instance changes. Online this
  // resolves at once to "nothing unavailable" and asks nothing.
  container.listen(coreCapabilitiesProvider, (_, _) {});

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const StartupGate(child: FortunaApp()),
    ),
  );
}

/// What start-up hands the application: the platform stores, what the token
/// store learns of the secure storage ([storageHealth]), and the address the
/// application was opened at.
///
/// Called before [runApp], because it reads that address from the platform's
/// default route, and on the web the engine forgets it — reports `/` instead —
/// as soon as anything navigates, and the router is built only once the
/// session is restored. Without the address handed over here, anything that
/// navigated first — the start-up gate's screens did until #162 — would start
/// the router at home, and every emailed link on the web
/// (`/verify-email?token=…`, `/password-reset?token=…`, `/sign-up?code=…`)
/// would open without its token or code (#154).
List<Override> startupOverrides({
  required PreferencesStore preferences,
  required TokenStore tokens,
  required DeviceKeyStore deviceKeys,
  required SecureStorageHealth storageHealth,
}) => [
  preferencesStoreProvider.overrideWithValue(preferences),
  tokenStoreProvider.overrideWithValue(tokens),
  secureStorageHealthProvider.overrideWithValue(storageHealth),
  deviceKeyStoreProvider.overrideWithValue(deviceKeys),
  entryLocationProvider.overrideWithValue(
    EntryLocation.opened(
      WidgetsBinding.instance.platformDispatcher.defaultRouteName,
    ),
  ),
];
