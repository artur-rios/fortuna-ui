import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/copy_transport.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/data/sync_server_repository.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_cycle.dart';
import 'package:fortuna_ui/features/local_copy/state/turn_off_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';

import '../support/fake_controllers.dart';
import '../support/fake_sync_timers.dart';
import '../support/replica_rig.dart';

const _address = 'https://fortuna.example';
const _subject = 'copy-subject';
const _marker = LocalCopyMarker(address: _address, subject: _subject);

SignedIn _session({ServerSession server = ServerSession.verified}) => SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: _subject,
  server: server,
);

/// A send that answers what the test queued, [CycleDone] otherwise.
class _Cycle implements SyncCycle {
  final runs = <bool>[];
  final outcomes = <CycleOutcome>[];

  @override
  Future<CycleOutcome> run({bool sendOnly = false}) async {
    runs.add(sendOnly);
    return outcomes.isEmpty ? const CycleDone() : outcomes.removeAt(0);
  }
}

/// The copy's access: opens at once.
class _Access extends LocalCopyAccess {
  int opens = 0;
  int resets = 0;

  @override
  Future<void> open() async {
    opens++;
    state = CopyAccessOpen(token: 'core-token', expiresAt: DateTime.utc(2027));
  }

  @override
  void reset() {
    resets++;
    super.reset();
  }
}

/// The core's replica routes, whose `end` the test can hold.
class _Replica extends FakeReplica {
  _Replica(super.log);

  Completer<void>? holdEnd;

  @override
  Future<Result<void>> end({required bool keep}) async {
    final held = holdEnd;
    if (held != null) await held.future;
    return super.end(keep: keep);
  }
}

/// A core that is there while the device holds a copy.
class _Dispatcher implements CoreDispatcher {
  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '{}');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async =>
      const CoreResponse(status: 200, body: '{}');

  @override
  Future<void> dispose() async {}
}

class _Rig {
  _Rig({SessionState? session}) {
    replica = _Replica(log);
    keys.value = 'k1';
    final dispatcher = _Dispatcher();
    container = ProviderContainer(
      overrides: [
        preferencesStoreProvider.overrideWithValue(preferences),
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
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
        sessionProvider.overrideWith(() => FixedSession(session ?? _session())),
        syncTimersProvider.overrideWithValue(timers),
        syncCycleProvider.overrideWithValue(cycle),
        localCopyAccessProvider.overrideWith(() => access),
        replicaRepositoryProvider.overrideWith((ref) => replica),
        deviceKeyStoreProvider.overrideWithValue(keys),
        coreDispatcherProvider.overrideWith(
          (ref) =>
              ref.watch(instanceConfigProvider.select((i) => i.holdsLocalCopy))
              ? dispatcher
              : null,
        ),
      ],
    );
    addTearDown(container.dispose);
    container
      ..read(localCopyAccessProvider)
      ..read(syncControllerProvider)
      ..listen(instanceConfigProvider.select((i) => i.localCopy), (_, next) {
        log.add(
          next == null ? 'marker:none' : 'marker:${next.ending?.name ?? 'set'}',
        );
      })
      ..listen(turnOffControllerProvider, (_, next) => states.add(next));
  }

  final log = <String>[];
  final preferences = InMemoryPreferencesStore();
  final timers = FakeSyncTimers();
  final cycle = _Cycle();
  final access = _Access();
  final keys = _Keys();
  late final _Replica replica;
  late final ProviderContainer container;
  final states = <TurnOffState>[];

  /// The device as a complete copy leaves it, having chosen to keep one.
  Future<void> holdCopy() async {
    await container.read(instanceConfigProvider.notifier).useLocalCopy(_marker);
    await container
        .read(deviceModeProvider.notifier)
        .choose(DeviceMode.keepCopy);
    log.clear();
  }

  TurnOffController get controller =>
      container.read(turnOffControllerProvider.notifier);

  TurnOffState get state => container.read(turnOffControllerProvider);

  SyncController get sync => container.read(syncControllerProvider.notifier);

  InstanceConfig get instance => container.read(instanceConfigProvider);

  Future<DeviceMode> get deviceMode =>
      container.read(deviceModeProvider.future);

  /// The copy kept as it was: marker, key and choice.
  Future<void> expectCopyKept() async {
    expect(instance.localCopy, _marker, reason: 'the marker is as it was');
    expect(keys.value, 'k1', reason: 'the device key is kept');
    expect(replica.ends, isEmpty, reason: 'nothing ended');
    expect(await deviceMode, DeviceMode.keepCopy);
  }
}

class _Keys implements DeviceKeyStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String key) async => value = key;

  @override
  Future<void> clear() async => value = null;
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('Returning this device to server only (UC-56, FR-SY-03)', () {
    test('GivenAllSent_WhenServerOnlyChosen_ThenEndedKeyClearedMarkerRemoved'
        'AndDioPlainHttp (UC-56 main flow)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      expect(
        rig.container.read(dioProvider).httpClientAdapter,
        isA<RoutingHttpClientAdapter>(),
        reason: 'a copy routes through the core first',
      );

      await rig.controller.turnOff();

      expect(rig.cycle.runs, [true], reason: 'the outbox was sent first');
      expect(rig.states.first, isA<TurnOffSending>());
      expect(rig.state, isA<TurnOffDone>());
      expect(rig.log, [
        'state',
        'marker:erase',
        'end keep:false',
        'marker:none',
      ], reason: 'the ending is marked before the copy is ended (A8a)');
      expect(rig.replica.ends, [false]);
      expect(rig.keys.value, isNull, reason: 'the device key is cleared');
      expect(rig.instance.localCopy, isNull);
      expect(rig.instance.holdsLocalCopy, isFalse);
      expect(rig.access.resets, 1, reason: 'the access ends the hold (A15)');
      expect(await rig.preferences.read(PreferenceKey.localCopy), isNull);
      expect(await rig.deviceMode, DeviceMode.serverOnly);
      final dio = rig.container.read(dioProvider);
      expect(dio.httpClientAdapter, isNot(isA<RoutingHttpClientAdapter>()));
      expect(dio.options.baseUrl, _address, reason: 'plain HTTP, the server');
    });

    test('GivenOffline_WhenServerOnlyChosen_ThenNeedsConnectionAndCopyKept '
        '(UC-56 AF-01)', () async {
      final rig = _Rig(session: _session(server: ServerSession.unverified));
      await rig.holdCopy();

      await rig.controller.turnOff();

      expect(rig.state, isA<TurnOffNeedsConnection>());
      expect(rig.cycle.runs, isEmpty, reason: 'nothing sent without a server');
      await rig.expectCopyKept();
    });

    test('GivenServerUnreachableWhileSending_WhenServerOnlyChosen_ThenSending'
        'NeedsAConnectionAndCopyKept (UC-56 AF-01, AF-03)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.cycle.outcomes.add(
        const CycleStopped(SyncStop.unreachable, 'x', pending: 2),
      );

      await rig.controller.turnOff();

      expect(
        (rig.state as TurnOffStopped).reason,
        'Sending your changes needs a connection.',
      );
      await rig.expectCopyKept();
    });

    test('GivenConflictsRemain_WhenServerOnlyChosen_ThenConflictsOfferedAnd'
        'CopyKept (UC-56 AF-02)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.cycle.outcomes.add(const CycleDone(conflicts: 2));

      await rig.controller.turnOff();

      expect((rig.state as TurnOffConflicts).count, 2);
      await rig.expectCopyKept();

      // Keep the copy: back to where it was.
      rig.controller.dismiss();
      expect(rig.state, isA<TurnOffIdle>());
      await rig.expectCopyKept();
    });

    test('Given402WhileSending_WhenServerOnlyChosen_ThenReasonAndCopyKept '
        '(UC-56 AF-03)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.cycle.outcomes.add(
        const CycleStopped(SyncStop.payment, 'x', pending: 1),
      );

      await rig.controller.turnOff();

      expect((rig.state as TurnOffStopped).reason, 'Paused — payment');
      await rig.expectCopyKept();
    });

    test('Given401WhileSending_WhenServerOnlyChosen_ThenPausedSignInAndCopy'
        'Kept (UC-56 AF-03)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.cycle.outcomes.add(
        const CycleStopped(SyncStop.signIn, 'x', pending: 1),
      );

      await rig.controller.turnOff();

      expect((rig.state as TurnOffStopped).reason, 'Paused — sign in');
      await rig.expectCopyKept();
    });

    test('GivenCoreFailedWhileSending_WhenServerOnlyChosen_ThenCopyCouldNot'
        'BeOpenedAndCopyKept (UC-56 AF-03)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.cycle.outcomes.add(const CycleFailed('x'));

      await rig.controller.turnOff();

      expect(
        (rig.state as TurnOffStopped).reason,
        "This device's copy could not be opened.",
      );
      await rig.expectCopyKept();
    });

    test('GivenChangesLeftAfterSending_WhenServerOnlyChosen_ThenCountAndCopy'
        'Kept (UC-56 AF-03)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.cycle.outcomes.add(const CycleDone(pending: 3));

      await rig.controller.turnOff();

      expect((rig.state as TurnOffStopped).reason, '3 changes waiting');
      await rig.expectCopyKept();
    });

    test('GivenSyncHeld_WhenServerOnlyChosen_ThenNotSentAndCopyKept '
        '(UC-56 AF-03, A15)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      // Exclusive work that did not end its hold: nothing is sent.
      await rig.sync.exclusive(() async {});

      await rig.controller.turnOff();

      expect((rig.state as TurnOffStopped).reason, turnOffNotSent);
      expect(rig.cycle.runs, isEmpty);
      await rig.expectCopyKept();
    });

    test('GivenWriteAfterSending_WhenServerOnlyChosen_ThenNothingEndedAndSync'
        'GoesOn (UC-56 AF-03)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      // Sent, then a write the core took before the copy was ended.
      rig.cycle.outcomes.add(const CycleDone());
      rig.replica.write();

      await rig.controller.turnOff();

      expect((rig.state as TurnOffStopped).reason, '1 change waiting');
      await rig.expectCopyKept();
      // The hold is ended: the next trigger runs a cycle.
      await rig.sync.requestCycle();
      expect(rig.cycle.runs, [true, false]);
    });

    test(
      'GivenEndFails_WhenErased_ThenNothingChangedAndReason (UC-56)',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        rig.replica.endFailure = const Failure(
          message: 'The core could not end the copy.',
          kind: FailureKind.serverError,
        );

        await rig.controller.turnOff();

        expect(
          (rig.state as TurnOffFailed).reason,
          'The core could not end the copy.',
        );
        await rig.expectCopyKept();
        expect(rig.log, [
          'state',
          'marker:erase',
          'end refused',
          'marker:set',
        ], reason: 'the ending is cleared again (A8a)');
        expect(
          await rig.preferences.read(PreferenceKey.localCopy),
          isNot(contains('ending')),
        );
        // The hold is ended: sync goes on with the copy.
        await rig.sync.requestCycle();
        expect(rig.cycle.runs, [true, false]);
      },
    );

    test('GivenCoreHoldsNoCopy_WhenErased_ThenDoneAsErased (UC-56)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica.endFailure = const Failure(
        message: 'Not a copy.',
        kind: FailureKind.conflict,
        code: 'not-a-replica',
      );

      await rig.controller.turnOff();

      expect(rig.state, isA<TurnOffDone>());
      expect(rig.keys.value, isNull);
      expect(rig.instance.localCopy, isNull);
      expect(await rig.deviceMode, DeviceMode.serverOnly);
    });

    test(
      'GivenCopyBeingErased_WhenCycleTriggered_ThenNoCycleRuns (UC-56, A15)',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        final hold = rig.replica.holdEnd = Completer<void>();

        final turningOff = rig.controller.turnOff();
        await _settle();
        expect(rig.cycle.runs, [true], reason: 'sent, and now ending');

        // Every trigger, while the copy is being ended.
        unawaited(rig.sync.requestCycle());
        rig.sync
          ..resumed()
          ..localWrite();
        rig.timers.elapse(syncInterval);
        await _settle();
        expect(rig.cycle.runs, [true], reason: 'no cycle while it is erased');

        hold.complete();
        await turningOff;
        await _settle();

        expect(rig.state, isA<TurnOffDone>());
        expect(rig.cycle.runs, [true], reason: 'nor after: no copy is left');
      },
    );
  });
}
