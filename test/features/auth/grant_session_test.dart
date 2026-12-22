import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/auth/state/grant_session.dart';

const _address = 'https://fortuna.example';

/// A token the client can read, for [subject].
String _tokenFor(String subject) {
  String segment(Map<String, Object?> claims) =>
      base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');
  return '${segment({'alg': 'none'})}.'
      '${segment({'id': subject, 'role': 1, 'exp': 4102444800})}.signature';
}

final _grant = FutureProvider.family<GrantResult, String>(
  (ref, token) => grantSession(ref, token),
);

void main() {
  late ProviderContainer container;
  late InMemoryPreferencesStore preferences;

  setUp(() async {
    preferences = InMemoryPreferencesStore();
    container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(
          const AppConfig(
            apiBaseUrl: _address,
            googleClientId: '',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
        preferencesStoreProvider.overrideWithValue(preferences),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
        ),
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(instanceConfigProvider.notifier).restore();
  });

  test('GivenAnotherTabTookACopy_WhenAnotherSubjectGranted_ThenHeld '
      '(I3, A72, UC-60 AF-04)', () async {
    // Another tab of this browser took a copy after this one started.
    await preferences.write(
      PreferenceKey.localCopy,
      jsonEncode(
        const LocalCopyMarker(address: _address, subject: 'owner').toJson(),
      ),
    );

    final result = await container.read(_grant(_tokenFor('other')).future);

    expect(result, isA<GrantHeld>());
    expect(container.read(sessionProvider), isNot(isA<SignedIn>()));
  });

  test('GivenAnotherTabErasedTheCopy_WhenAnotherSubjectGranted_ThenGranted '
      '(I3, A72)', () async {
    await container
        .read(instanceConfigProvider.notifier)
        .useLocalCopy(
          const LocalCopyMarker(address: _address, subject: 'owner'),
        );
    // Another tab erased it since.
    await preferences.remove(PreferenceKey.localCopy);

    final result = await container.read(_grant(_tokenFor('other')).future);

    expect(result, isA<GrantGranted>());
    expect(container.read(instanceConfigProvider).localCopy, isNull);
  });
}
