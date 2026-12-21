import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';

const _address = 'https://fortuna.example';
const _key = 'a2V5LWtleS1rZXk=';

String _envelope(Object? data, {List<String> errors = const []}) => jsonEncode({
  'success': errors.isEmpty,
  'data': data,
  'messages': const <String>[],
  'errors': errors,
});

class _Core implements CoreDispatcher {
  final calls = <(String, Map<String, Object?>)>[];
  final answers = <CoreResponse>[];
  Object? throwing;

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    calls.add((symbol, jsonDecode(requestJson) as Map<String, Object?>));
    final failure = throwing;
    if (failure != null) throw failure;
    return answers.removeAt(0);
  }

  @override
  Future<void> dispose() async {}
}

CoreResponse _opened(String token, DateTime expiresAt) => CoreResponse(
  status: 200,
  body: _envelope({'token': token, 'expiresAt': expiresAt.toIso8601String()}),
);

class _Rig {
  _Rig({String? key = _key}) {
    if (key != null) keys.write(key);
    container = ProviderContainer(
      overrides: [
        deviceKeyStoreProvider.overrideWithValue(keys),
        preferencesStoreProvider.overrideWithValue(preferences),
        clockProvider.overrideWithValue(() => now),
        coreDispatcherProvider.overrideWith((ref) {
          return ref.watch(copyHeldElsewhereProvider) ? null : core;
        }),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(
            CoreLibraryAvailability.available,
            libraryPath: 'core/',
          ),
        ),
        appConfigProvider.overrideWithValue(
          const AppConfig(
            apiBaseUrl: _address,
            googleClientId: '',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
      ],
    );
  }

  final keys = InMemoryDeviceKeyStore();
  final preferences = InMemoryPreferencesStore();
  final core = _Core();
  DateTime now = DateTime.utc(2026, 12, 20, 10);
  late final ProviderContainer container;

  LocalCopyAccess get access =>
      container.read(localCopyAccessProvider.notifier);

  CopyAccessState get state => container.read(localCopyAccessProvider);

  Future<void> holdCopy() => container
      .read(instanceConfigProvider.notifier)
      .useLocalCopy(const LocalCopyMarker(address: _address, subject: 's1'));
}

void main() {
  late _Rig rig;

  Future<_Rig> start({String? key = _key}) async {
    rig = _Rig(key: key);
    addTearDown(rig.container.dispose);
    await rig.holdCopy();
    return rig;
  }

  test('GivenCopyAndKey_WhenOpened_ThenOpenAndKeyNeverInPreferences', () async {
    await start();
    final expires = rig.now.add(const Duration(hours: 1));
    rig.core.answers.add(_opened('tok-1', expires));

    await rig.access.open();

    expect(rig.state, isA<CopyAccessOpen>());
    final open = rig.state as CopyAccessOpen;
    expect(open.token, 'tok-1');
    expect(open.expiresAt, expires);
    final (symbol, request) = rig.core.calls.single;
    expect(symbol, 'fortuna_replica_open');
    expect(request['token'], '');
    expect(request['body'], {'deviceKey': _key});
    for (final preference in PreferenceKey.values) {
      final stored = await rig.preferences.read(preference);
      expect(stored ?? '', isNot(contains(_key)));
      expect(stored ?? '', isNot(contains('tok-1')));
    }
    expect(await rig.access.token(), 'tok-1');
  });

  test('GivenWrongKey_WhenOpened_ThenFailedWithCouldNotBeOpened', () async {
    await start();
    rig.core.answers.add(
      CoreResponse(status: 401, body: _envelope(null, errors: ['Wrong key.'])),
    );

    await rig.access.open();

    expect(
      rig.state,
      isA<CopyAccessFailed>().having(
        (s) => s.message,
        'message',
        "This device's copy could not be opened.",
      ),
    );
    expect(await rig.access.token(), isNull);
  });

  test('GivenNoKeyStored_WhenOpened_ThenFailedAndCoreNotCalled', () async {
    await start(key: null);

    await rig.access.open();

    expect(rig.state, isA<CopyAccessFailed>());
    expect(rig.core.calls, isEmpty);
  });

  test('GivenAnotherTabHoldsCore_WhenOpened_ThenElsewhereAndDispatcherNull '
      '(FR-SY-15, UC-57 AF-04)', () async {
    await start();
    rig.core.throwing = const CoreUnavailable(
      'Open in another tab.',
      kind: CoreUnavailableKind.openElsewhere,
    );

    await rig.access.open();

    expect(rig.state, isA<CopyAccessElsewhere>());
    expect(rig.container.read(copyHeldElsewhereProvider), isTrue);
    expect(rig.container.read(coreDispatcherProvider), isNull);
  });

  test('GivenTokenNearExpiry_WhenTokenAsked_ThenReopenedWithKey', () async {
    await start();
    rig.core.answers
      ..add(_opened('tok-1', rig.now.add(const Duration(minutes: 10))))
      ..add(_opened('tok-2', rig.now.add(const Duration(hours: 1))));
    await rig.access.open();

    expect(await rig.access.token(), 'tok-1');
    rig.now = rig.now.add(const Duration(minutes: 9, seconds: 30));
    expect(await rig.access.token(), 'tok-2');

    expect(rig.core.calls, hasLength(2));
    expect(rig.core.calls.last.$2['body'], {'deviceKey': _key});
  });

  test('GivenCoreNotAReplica_WhenOpened_ThenNotAReplica', () async {
    await start();
    rig.core.answers.add(
      CoreResponse(
        status: 409,
        body: _envelope(
          {'code': 'not-a-replica'},
          errors: ['This core holds no local copy.'],
        ),
      ),
    );

    await rig.access.open();

    expect(rig.state, isA<CopyAccessNotAReplica>());
  });

  test('GivenOpenRefusedWithOtherConflict_WhenOpened_ThenFailed', () async {
    await start();
    rig.core.answers.add(
      CoreResponse(
        status: 409,
        body: _envelope({'code': 'other'}, errors: ['No.']),
      ),
    );

    await rig.access.open();

    expect(rig.state, isA<CopyAccessFailed>());
  });

  test(
    'GivenOpenCopy_WhenRefreshBeganAndEnded_ThenRefreshingThenReopened',
    () async {
      await start();
      rig.core.answers
        ..add(_opened('tok-1', rig.now.add(const Duration(hours: 1))))
        ..add(_opened('tok-2', rig.now.add(const Duration(hours: 1))));
      await rig.access.open();

      rig.access.beginRefresh();
      expect(rig.state, isA<CopyAccessRefreshing>());

      await rig.access.endRefresh();
      expect((rig.state as CopyAccessOpen).token, 'tok-2');
    },
  );

  test('GivenOpenCopy_WhenReset_ThenNoneAndElsewhereCleared', () async {
    await start();
    rig.core.answers.add(
      _opened('tok-1', rig.now.add(const Duration(hours: 1))),
    );
    await rig.access.open();

    rig.access.reset();

    expect(rig.state, isA<CopyAccessNone>());
    expect(rig.container.read(copyHeldElsewhereProvider), isFalse);
    expect(await rig.access.token(), isNull);
  });

  test('GivenCopyHeld_WhenDispatcherRead_ThenBuilt', () async {
    final container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(
          const AppConfig(
            apiBaseUrl: _address,
            googleClientId: '',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(
            CoreLibraryAvailability.available,
            libraryPath: 'core/',
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(instanceConfigProvider.notifier)
        .useLocalCopy(const LocalCopyMarker(address: _address, subject: 's1'));

    expect(container.read(coreDispatcherProvider), isNotNull);

    container.read(copyHeldElsewhereProvider.notifier).report(true);
    expect(container.read(coreDispatcherProvider), isNull);
  });

  test('GivenServerOnly_WhenDispatcherRead_ThenNull', () {
    final container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(
          const AppConfig(
            apiBaseUrl: _address,
            googleClientId: '',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(
            CoreLibraryAvailability.available,
            libraryPath: 'core/',
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(coreDispatcherProvider), isNull);
  });
}
