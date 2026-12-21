import 'dart:async';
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

class _ThrowingKeys implements DeviceKeyStore {
  @override
  Future<String?> read() async => throw StateError('storage locked');

  @override
  Future<void> write(String key) async {}

  @override
  Future<void> clear() async {}
}

class _Core implements CoreDispatcher {
  final calls = <(String, Map<String, Object?>)>[];
  final answers = <CoreResponse>[];
  Object? throwing;

  /// While set, a call waits for it before it answers.
  Completer<void>? gate;

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    calls.add((symbol, jsonDecode(requestJson) as Map<String, Object?>));
    final failure = throwing;
    if (failure != null) throw failure;
    final waiting = gate;
    if (waiting != null) await waiting.future;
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
  _Rig({String? key = _key, DeviceKeyStore? store}) {
    if (store == null && key != null) keys.write(key);
    if (store != null) customKeys = store;
    container = ProviderContainer(
      overrides: [
        deviceKeyStoreProvider.overrideWithValue(customKeys ?? keys),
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
  DeviceKeyStore? customKeys;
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

  Future<_Rig> start({String? key = _key, DeviceKeyStore? store}) async {
    rig = _Rig(key: key, store: store);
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

  test('GivenStoredKeyRefused_WhenOpened_ThenKeyLost (A74)', () async {
    // A partial desktop restore: the core is back, its key isn't, and the
    // key stored now is another one.
    await start(key: 'c29tZS1vdGhlci1rZXk=');
    rig.core.answers.add(
      CoreResponse(status: 401, body: _envelope(null, errors: ['Wrong key.'])),
    );

    await rig.access.open();

    expect(rig.state, isA<CopyAccessKeyLost>());
    expect(await rig.access.token(), isNull);
    expect(
      await rig.keys.read(),
      'c29tZS1vdGhlci1rZXk=',
      reason: 'only a discard clears it',
    );
  });

  test('GivenOpenCopy_WhenRenewalRefusesTheKey_ThenKeyLost (A74)', () async {
    await start();
    rig.core.answers
      ..add(_opened('tok-1', rig.now.add(const Duration(hours: 1))))
      ..add(CoreResponse(status: 401, body: _envelope(null, errors: ['x'])));
    await rig.access.open();

    expect(await rig.access.renew(failed: 'tok-1'), isNull);
    expect(rig.state, isA<CopyAccessKeyLost>());
  });

  test('GivenNoKeyStored_WhenCoreHoldsNoCopy_ThenAskedWithThrowawayKeyAnd'
      'NotAReplica (C2, A69)', () async {
    await start(key: null);
    rig.core.answers.add(
      CoreResponse(
        status: 409,
        body: _envelope({'code': 'not-a-replica'}, errors: ['No copy.']),
      ),
    );

    await rig.access.open();

    expect(rig.state, isA<CopyAccessNotAReplica>());
    final (symbol, request) = rig.core.calls.single;
    expect(symbol, 'fortuna_replica_open');
    final sent = (request['body']! as Map)['deviceKey']! as String;
    expect(base64Decode(sent), hasLength(32), reason: '32 random bytes');
    expect(await rig.keys.read(), isNull, reason: 'the throwaway is not kept');
  });

  test('GivenNoKeyStored_WhenCoreHoldsACopy_ThenKeyLost (C2, A69)', () async {
    await start(key: null);
    rig.core.answers.add(
      CoreResponse(status: 401, body: _envelope(null, errors: ['Wrong key.'])),
    );

    await rig.access.open();

    expect(rig.state, isA<CopyAccessKeyLost>());
    expect(await rig.access.token(), isNull);
    expect(await rig.keys.read(), isNull);
  });

  test(
    'GivenNoKeyStored_WhenTwoThrowawayOpens_ThenDifferentKeys (C2)',
    () async {
      await start(key: null);
      for (var i = 0; i < 2; i++) {
        rig.core.answers.add(
          CoreResponse(status: 401, body: _envelope(null, errors: ['x'])),
        );
      }

      await rig.access.open();
      rig.access.reset();
      await rig.access.open();

      final keys = [
        for (final (_, request) in rig.core.calls)
          (request['body']! as Map)['deviceKey'],
      ];
      expect(keys.toSet(), hasLength(2));
    },
  );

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

  test('GivenHeldElsewhere_WhenRetriedOnceTheOtherTabIsGone_ThenOpenAnd'
      'FlagCleared (I3, A72)', () async {
    await start();
    rig.core.throwing = const CoreUnavailable(
      'Open in another tab.',
      kind: CoreUnavailableKind.openElsewhere,
    );
    await rig.access.open();
    expect(rig.container.read(copyHeldElsewhereProvider), isTrue);

    rig.core.throwing = null;
    rig.core.answers.add(
      _opened('tok-1', rig.now.add(const Duration(hours: 1))),
    );
    await rig.access.retryElsewhere();

    expect(rig.state, isA<CopyAccessOpen>());
    expect(rig.container.read(copyHeldElsewhereProvider), isFalse);
  });

  test('GivenHeldElsewhere_WhenRetriedAndStillHeld_ThenElsewhere '
      '(I3, A72)', () async {
    await start();
    rig.core.throwing = const CoreUnavailable(
      'Open in another tab.',
      kind: CoreUnavailableKind.openElsewhere,
    );
    await rig.access.open();

    await rig.access.retryElsewhere();

    expect(rig.state, isA<CopyAccessElsewhere>());
    expect(rig.container.read(copyHeldElsewhereProvider), isTrue);
  });

  test('GivenHeldElsewhere_WhenRetriedAndTheOpenFails_ThenFlagStaysUp '
      '(A74)', () async {
    await start();
    rig.core.throwing = const CoreUnavailable(
      'Open in another tab.',
      kind: CoreUnavailableKind.openElsewhere,
    );
    await rig.access.open();
    final flags = <bool>[];
    rig.container.listen(
      copyHeldElsewhereProvider,
      (_, next) => flags.add(next),
    );

    rig.core.throwing = StateError('the core went away');
    await rig.access.retryElsewhere();

    expect(rig.container.read(copyHeldElsewhereProvider), isTrue);
    expect(rig.state, isA<CopyAccessElsewhere>(), reason: 'as before');
    expect(rig.container.read(coreDispatcherProvider), isNull);
    expect(
      flags.lastOrNull ?? true,
      isTrue,
      reason: 'never left down after a failed open',
    );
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

  test('GivenTokenNearExpiry_WhenTwoCallersAskAtOnce_ThenOneReopenAndBoth'
      'GetTheNewToken', () async {
    await start();
    rig.core.answers
      ..add(_opened('tok-1', rig.now.add(const Duration(seconds: 30))))
      ..add(_opened('tok-2', rig.now.add(const Duration(hours: 1))));
    await rig.access.open();
    rig.core.gate = Completer<void>();

    final first = rig.access.token();
    final second = rig.access.token();
    await Future<void>.delayed(Duration.zero);
    rig.core.gate!.complete();

    expect(await first, 'tok-2');
    expect(await second, 'tok-2');
    expect(rig.core.calls, hasLength(2));
  });

  test('GivenTwoRenewsAtOnce_WhenBothCalled_ThenOneOpen', () async {
    await start();
    rig.core.answers
      ..add(_opened('tok-1', rig.now.add(const Duration(hours: 1))))
      ..add(_opened('tok-2', rig.now.add(const Duration(hours: 1))));
    await rig.access.open();
    rig.core.gate = Completer<void>();

    final first = rig.access.renew(failed: 'tok-1');
    final second = rig.access.renew(failed: 'tok-1');
    await Future<void>.delayed(Duration.zero);
    expect(rig.state, isA<CopyAccessOpen>(), reason: 'no Opening in between');
    rig.core.gate!.complete();

    expect(await first, 'tok-2');
    expect(await second, 'tok-2');
    expect(rig.core.calls, hasLength(2));
  });

  test('GivenNewerToken_WhenRenewedWithTheFailedOne_ThenNotReopened', () async {
    await start();
    rig.core.answers.add(
      _opened('tok-2', rig.now.add(const Duration(hours: 1))),
    );
    await rig.access.open();

    expect(await rig.access.renew(failed: 'tok-1'), 'tok-2');
    expect(rig.core.calls, hasLength(1));
  });

  test('GivenRenewalFails_WhenTokenStillValid_ThenOldTokenKept', () async {
    await start();
    rig.core.answers
      ..add(_opened('tok-1', rig.now.add(const Duration(seconds: 30))))
      ..add(CoreResponse(status: 500, body: _envelope(null, errors: ['x'])));
    await rig.access.open();

    expect(await rig.access.token(), 'tok-1');
    expect((rig.state as CopyAccessOpen).token, 'tok-1');

    // Once it has ended, nothing valid is kept.
    rig.core.answers.add(
      CoreResponse(status: 500, body: _envelope(null, errors: ['x'])),
    );
    rig.now = rig.now.add(const Duration(minutes: 5));
    expect(await rig.access.token(), isNull);
    expect(rig.state, isA<CopyAccessFailed>());
  });

  test('GivenTokenRefused_WhenRenewalFails_ThenFailed', () async {
    await start();
    rig.core.answers
      ..add(_opened('tok-1', rig.now.add(const Duration(hours: 1))))
      ..add(CoreResponse(status: 500, body: _envelope(null, errors: ['x'])));
    await rig.access.open();

    expect(await rig.access.renew(failed: 'tok-1'), isNull);
    expect(rig.state, isA<CopyAccessFailed>());
  });

  test('GivenNoCoreLibrary_WhenOpened_ThenFailedNotElsewhere', () async {
    await start();
    rig.container.read(copyHeldElsewhereProvider.notifier).report(false);
    final container = ProviderContainer(
      overrides: [
        deviceKeyStoreProvider.overrideWithValue(rig.keys),
        preferencesStoreProvider.overrideWithValue(rig.preferences),
        appConfigProvider.overrideWithValue(
          const AppConfig(
            apiBaseUrl: _address,
            googleClientId: '',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(instanceConfigProvider.notifier)
        .useLocalCopy(const LocalCopyMarker(address: _address, subject: 's1'));

    await container.read(localCopyAccessProvider.notifier).open();

    expect(container.read(localCopyAccessProvider), isA<CopyAccessFailed>());
  });

  test(
    'GivenKeyStoreThrows_WhenCoreHoldsACopy_ThenKeyLost (C2, A69)',
    () async {
      await start(store: _ThrowingKeys());
      rig.core.answers.add(
        CoreResponse(
          status: 401,
          body: _envelope(null, errors: ['Wrong key.']),
        ),
      );

      await rig.access.open();

      expect(rig.state, isA<CopyAccessKeyLost>());
    },
  );

  test(
    'GivenOpenInFlight_WhenRefreshBegins_ThenStaleOpenDoesNotOverwrite',
    () async {
      await start();
      rig.core.answers
        ..add(_opened('tok-old', rig.now.add(const Duration(hours: 1))))
        ..add(_opened('tok-new', rig.now.add(const Duration(hours: 1))));
      rig.core.gate = Completer<void>();
      final stale = rig.access.open();
      await Future<void>.delayed(Duration.zero);

      rig.access.beginRefresh();
      final held = rig.core.gate!;
      rig.core.gate = null;
      held.complete();
      await stale;
      expect(rig.state, isA<CopyAccessRefreshing>());

      await rig.access.endRefresh();
      expect((rig.state as CopyAccessOpen).token, 'tok-new');
    },
  );

  test('GivenOpenInFlight_WhenReset_ThenStaleOpenDoesNotOverwrite', () async {
    await start();
    rig.core.answers.add(
      _opened('tok-1', rig.now.add(const Duration(hours: 1))),
    );
    rig.core.gate = Completer<void>();
    final stale = rig.access.open();
    await Future<void>.delayed(Duration.zero);

    rig.access.reset();
    rig.core.gate!.complete();
    await stale;

    expect(rig.state, isA<CopyAccessNone>());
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

  test('GivenDispatcherThrows_WhenOpened_ThenFailed', () async {
    await start();
    rig.core.throwing = StateError('the core fell over');

    await rig.access.open();

    expect(rig.state, isA<CopyAccessFailed>());
    expect(await rig.access.token(), isNull);
  });
}
