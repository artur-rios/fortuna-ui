import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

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
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';
import 'package:fortuna_ui/features/local_copy/state/start_copy_controller.dart'
    show refreshDrainBound;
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
const _erasedMarker = LocalCopyMarker(
  address: _address,
  subject: _subject,
  accountErased: true,
);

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
  Future<CycleOutcome> run({
    bool sendOnly = false,
    bool Function()? yieldTo,
  }) async {
    runs.add(sendOnly);
    return outcomes.isEmpty ? const CycleDone() : outcomes.removeAt(0);
  }
}

/// The copy's access: opens at once, unless its key is lost.
class _Access extends LocalCopyAccess {
  int opens = 0;
  int resets = 0;

  /// The lost key is back: the next open opens the copy (A74).
  bool keyBack = false;

  @override
  Future<void> open() async {
    opens++;
    // A lost key stays lost: it isn't back when asked again (A74), unless
    // the test puts it back.
    if (state is CopyAccessKeyLost && !keyBack) return;
    state = CopyAccessOpen(token: 'core-token', expiresAt: DateTime.utc(2027));
  }

  @override
  void reset() {
    resets++;
    super.reset();
  }

  void set(CopyAccessState next) => state = next;
}

/// The core's replica routes, whose `end` the test can hold.
class _Replica extends FakeReplica {
  _Replica(super.log);

  Completer<void>? holdEnd;

  /// Thrown by the next `end`, instead of an answer.
  Object? endThrows;

  /// Runs as `end` is asked, before it answers.
  void Function()? onEnd;

  /// The next `end` ends the copy, then throws: its answer is lost.
  bool throwAfterEnding = false;

  /// Whether the copy was ended: the core then answers `not-a-replica`.
  bool endedCopy = false;

  /// Whether `state` can be read: a core that stopped can't say.
  bool stateReadable = true;

  @override
  Future<Result<void>> end({
    required bool keep,
    bool discardPending = false,
  }) async {
    onEnd?.call();
    final held = holdEnd;
    if (held != null) await held.future;
    final thrown = endThrows;
    if (thrown != null) throw thrown;
    final answer = await super.end(keep: keep, discardPending: discardPending);
    if (answer is Success) endedCopy = true;
    if (throwAfterEnding) {
      throwAfterEnding = false;
      throw StateError('the answer was lost');
    }
    return answer;
  }

  @override
  Future<Result<ReplicaState>> state() async {
    if (!stateReadable) {
      log.add('state unreadable');
      return failure<ReplicaState>(FailureKind.unreachable);
    }
    if (endedCopy) {
      log.add('state not-a-replica');
      return failure<ReplicaState>(FailureKind.conflict, code: 'not-a-replica');
    }
    return super.state();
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
  Future<void> expectCopyKept({LocalCopyMarker marker = _marker}) async {
    expect(instance.localCopy, marker, reason: 'the marker is as it was');
    expect(keys.value, 'k1', reason: 'the device key is kept');
    expect(replica.ends, isEmpty, reason: 'nothing ended');
    expect(await deviceMode, DeviceMode.keepCopy);
  }
}

class _Keys implements DeviceKeyStore {
  String? value;

  /// Clearing fails, as secure storage can.
  bool clearThrows = false;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String key) async => value = key;

  @override
  Future<void> clear() async {
    if (clearThrows) throw StateError('secure storage failed');
    value = null;
  }
}

/// The core beneath a gated adapter: answers 200, and counts.
class _CoreRoutes implements HttpClientAdapter {
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return ResponseBody.fromString(
      '{"success":true,"data":[],"messages":[],"errors":[]}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('A copy whose key is lost (C2, A69)', () {
    test(
      'GivenKeyLost_WhenServerOnlyChosen_ThenDiscardOfferedNothingSent',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        rig.access.set(const CopyAccessKeyLost());

        await rig.controller.turnOff();

        expect(rig.state, isA<TurnOffKeyLost>());
        expect(rig.cycle.runs, isEmpty);
        await rig.expectCopyKept();
      },
    );

    test('GivenKeyLost_WhenDiscarded_ThenMarkerKeyGoneAndServerOnly', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.set(const CopyAccessKeyLost());
      await rig.controller.turnOff();

      await rig.controller.discardLostCopy();

      expect(rig.state, isA<TurnOffDone>());
      expect(rig.instance.localCopy, isNull);
      expect(rig.keys.value, isNull);
      expect(rig.replica.ends, isEmpty);
      expect(await rig.deviceMode, DeviceMode.serverOnly);
    });

    test('GivenKeyLost_WhenTheKeyIsBackBeforeTheDiscard_ThenIdleAndCopy'
        'Kept (A74)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.set(const CopyAccessKeyLost());
      await rig.controller.turnOff();
      rig.access.keyBack = true;

      await rig.controller.discardLostCopy();

      expect(rig.state, isA<TurnOffIdle>(), reason: 'nothing to say');
      expect(rig.replica.forgets, 0);
      await rig.expectCopyKept();
    });

    test('GivenAnotherTabTookTheCopyMeanwhile_WhenDiscarded_ThenNothing'
        'TouchedAndHeldElsewhereSaid (A61, A69)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.set(const CopyAccessKeyLost());
      await rig.controller.turnOff();
      rig.access.set(const CopyAccessElsewhere());
      rig.access.opens = 0;

      await rig.controller.discardLostCopy();

      expect(
        rig.state,
        isA<TurnOffFailed>().having(
          (s) => s.reason,
          'reason',
          copyHeldElsewhere,
        ),
      );
      expect(rig.access.opens, 0, reason: "this tab can't open it");
      expect(
        rig.container.read(localCopyAccessProvider),
        isA<CopyAccessElsewhere>(),
      );
      expect(rig.replica.forgets, 0);
      await rig.expectCopyKept();
    });

    test('GivenKeyLost_WhenTheDiscardFails_ThenNotDiscardedAndStillKeyLost '
        '(A69)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.set(const CopyAccessKeyLost());
      await rig.controller.turnOff();
      rig.replica.forgetFailure = const Failure(
        message: 'This core is busy.',
        kind: FailureKind.conflict,
        code: 'core-not-empty',
      );

      await rig.controller.discardLostCopy();

      expect(
        rig.state,
        isA<TurnOffFailed>().having(
          (s) => s.reason,
          'reason',
          copyNotDiscarded,
        ),
      );
      expect(
        rig.container.read(localCopyAccessProvider),
        isA<CopyAccessKeyLost>(),
      );
      await rig.expectCopyKept();
    });
  });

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
      expect(
        rig.log,
        ['marker:erase', 'state', 'end keep:false', 'marker:none'],
        reason:
            'the ending is marked first (A8a), the core asked after the '
            'drain (A54)',
      );
      expect(rig.replica.ends, [false]);
      expect(rig.replica.discards, [true], reason: 'the user confirmed (A57)');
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

    test('GivenServerProblemWhileSending_WhenServerOnlyChosen_ThenItsMessage'
        'SaidAndCopyKept (M2)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.cycle.outcomes.add(
        const CycleStopped(
          SyncStop.serverProblem,
          'The server does not keep local copies.',
          pending: 2,
        ),
      );

      await rig.controller.turnOff();

      expect(
        (rig.state as TurnOffStopped).reason,
        syncStoppedText('The server does not keep local copies.'),
      );
      await rig.expectCopyKept();
    });

    test('GivenCopyAccountErasedWhileSending_WhenServerOnlyChosen_ThenSaid'
        'AndCopyKept (FR-SY-18)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.cycle.outcomes.add(
        const CycleStopped(
          SyncStop.accountErased,
          'This copy belongs to an account that was erased.',
          pending: 2,
        ),
      );

      await rig.controller.turnOff();

      expect((rig.state as TurnOffStopped).reason, copyAccountErasedText);
      await rig.expectCopyKept(marker: _erasedMarker);
    });

    test('GivenAccountErasedNothingPendingNoConflicts_WhenServerOnlyChosen_'
        'ThenTheCopyIsErasedAsWithNothingToLose (FR-SY-18)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.sync.stopForErasedAccount();

      await rig.controller.turnOff();

      expect(rig.state, isA<TurnOffDone>());
      expect(rig.cycle.runs, isEmpty, reason: 'nothing sent');
      expect(rig.replica.ends, [false]);
      expect(rig.instance.localCopy, isNull);
      expect(await rig.preferences.read(PreferenceKey.localCopy), isNull);
      expect(rig.keys.value, isNull);
      expect(await rig.deviceMode, DeviceMode.serverOnly);
    });

    test('GivenAccountErasedAndTheSessionEnded_WhenServerOnlyChosenWith'
        'NothingPending_ThenErasedWithoutTheServer (FR-SY-18)', () async {
      final rig = _Rig(session: _session(server: ServerSession.ended));
      await rig.holdCopy();
      await rig.sync.stopForErasedAccount();

      await rig.controller.turnOff();

      expect(rig.state, isA<TurnOffDone>());
      expect(rig.instance.localCopy, isNull);
    });

    test(
      'GivenTheStopKeptWithTheCopyAndAnotherTabHoldingIt_WhenServerOnly'
      'Chosen_ThenHeldElsewhereSaidAndNothingWritten (FR-SY-15, FR-SY-18)',
      () async {
        final rig = _Rig();
        await rig.container
            .read(instanceConfigProvider.notifier)
            .useLocalCopy(_erasedMarker);
        await rig.container
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.keepCopy);
        rig.container.read(copyHeldElsewhereProvider.notifier).report(true);
        rig.access.set(const CopyAccessElsewhere());
        final stored = await rig.preferences.read(PreferenceKey.localCopy);
        rig.log.clear();

        await rig.controller.turnOff();

        expect((rig.state as TurnOffStopped).reason, copyHeldElsewhere);
        expect(rig.cycle.runs, isEmpty);
        expect(rig.log, isNot(contains(startsWith('marker:'))));
        expect(await rig.preferences.read(PreferenceKey.localCopy), stored);
        await rig.expectCopyKept(marker: _erasedMarker);
      },
    );

    test('GivenAccountErasedKeptAcrossARestartWithAChangePending_When'
        'ServerOnlyChosen_ThenRefusedAndCopyKept (FR-SY-18)', () async {
      final rig = _Rig();
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useLocalCopy(_erasedMarker);
      await rig.container
          .read(deviceModeProvider.notifier)
          .choose(DeviceMode.keepCopy);
      rig.replica.write();

      await rig.controller.turnOff();

      expect((rig.state as TurnOffStopped).reason, copyAccountErasedText);
      expect(rig.cycle.runs, isEmpty, reason: 'nothing sent');
      await rig.expectCopyKept(marker: _erasedMarker);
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
        expect(
          rig.log,
          ['marker:erase', 'state', 'end refused', 'state', 'marker:set'],
          reason: 'a failure without a code asks the core, then clears the ending (A8a)',
        );
        expect(
          await rig.preferences.read(PreferenceKey.localCopy),
          isNot(contains('ending')),
        );
        // The hold is ended: sync goes on with the copy.
        await rig.sync.requestCycle();
        expect(rig.cycle.runs, [true, false]);
      },
    );

    test('GivenAllSent_WhenErased_ThenServerOnlyWrittenBeforeTheEnd '
        '(UC-56, A64)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      String? storedAtEnd = 'unread';
      rig.replica.onEnd = () => unawaited(
        rig.preferences
            .read(PreferenceKey.deviceMode)
            .then((stored) => storedAtEnd = stored),
      );

      await rig.controller.turnOff();
      await pumpEventQueue();

      expect(
        storedAtEnd,
        isNull,
        reason:
            'server only (no stored keepCopy) is written before the end, so '
            'an interrupted turn-off takes no fresh copy at the next start',
      );
      expect(rig.state, isA<TurnOffDone>());
    });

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

    test('GivenWriteInFlight_WhenServerOnlyChosen_ThenItLandsAndTheCopyIs'
        'KeptWithNothingEnded (UC-56 AF-03, A54)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      // A write already past the gate, still on its way to the core.
      rig.access.gatedRequestStarted();

      final turningOff = rig.controller.turnOff();
      await _settle();
      expect(rig.state, isA<TurnOffSending>(), reason: 'waiting for it');
      expect(rig.log, ['marker:erase']);

      rig.replica.write();
      rig.access.gatedRequestEnded();
      await turningOff;

      expect((rig.state as TurnOffStopped).reason, '1 change waiting');
      expect(rig.log, ['marker:erase', 'state', 'marker:set']);
      await rig.expectCopyKept();
      expect(rig.access.closing, isFalse, reason: 'the gate is open again');
    });

    test('GivenWriteThatNeverEnds_WhenServerOnlyChosen_ThenBusyAndCopyKept '
        '(UC-56, A54, A45)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.gatedRequestStarted();

      final turningOff = rig.controller.turnOff();
      await _settle();
      rig.timers.elapse(refreshDrainBound);
      await turningOff;

      expect((rig.state as TurnOffFailed).reason, copyBusyNotErased);
      await rig.expectCopyKept();
      expect(rig.log, ['marker:erase', 'marker:set']);
      expect(rig.access.closing, isFalse);
    });

    test('GivenCopyBeingErased_WhenCoreRouteRequested_ThenRefusedWithThe'
        'ClosingText (UC-56, A54)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      final hold = rig.replica.holdEnd = Completer<void>();
      final core = _CoreRoutes();
      final dio = Dio(BaseOptions(baseUrl: 'core://fortuna/'))
        ..httpClientAdapter = CopyCoreAdapter(core, rig.access);

      final turningOff = rig.controller.turnOff();
      await _settle();
      final error = await dio
          .get<Object?>('/api/accounts')
          .then<DioException?>((_) => null)
          .catchError((Object e) => e as DioException);
      hold.complete();
      await turningOff;

      expect(error?.response?.statusCode, 503);
      expect(
        failureFromDioException<Object?>(error!).message,
        'This device is returning to the server only. Try again in a moment.',
      );
      expect(core.calls, 0, reason: 'nothing reached the core');
      expect(rig.state, isA<TurnOffDone>());
    });

    test('GivenConflictAfterSending_WhenServerOnlyChosen_ThenConflicts'
        'OfferedAndNothingEnded (UC-56 AF-02)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      // Sent, then refused by a cycle's Redo before the copy was ended.
      final entry = rig.replica.write();
      rig.replica.pending.remove(entry);
      rig.replica.conflictList.add(
        FakeConflict(
          entry: entry,
          status: 409,
          code: null,
          message: 'Refused.',
          dependsOn: null,
        ),
      );

      await rig.controller.turnOff();

      expect((rig.state as TurnOffConflicts).count, 1);
      await rig.expectCopyKept();
    });

    test('GivenCoreUnreadableAfterSending_WhenServerOnlyChosen_ThenFailed'
        'AndNothingEnded (UC-56)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica.onEnd = () => fail('the copy must not be ended');
      rig.replica.reachable = false;

      await rig.controller.turnOff();

      expect(
        (rig.state as TurnOffFailed).reason,
        "This device's copy could not be opened.",
      );
      rig.replica.reachable = true;
      await rig.expectCopyKept();
    });

    test(
      'GivenEndThrows_WhenErased_ThenNothingChangedAndReason (UC-56)',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        rig.replica.endThrows = StateError('the core went away');

        await rig.controller.turnOff();

        expect((rig.state as TurnOffFailed).reason, copyNotErased);
        await rig.expectCopyKept();
        expect(rig.log.last, 'marker:set', reason: 'the ending is cleared');
      },
    );

    test('GivenEndThrowsAfterEnding_WhenErased_ThenTreatedAsEndedServer'
        'OnlyKeyAndMarkerCleared (UC-56)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica.throwAfterEnding = true;

      await rig.controller.turnOff();

      expect(rig.state, isA<TurnOffDone>());
      expect(rig.log, contains('state not-a-replica'));
      expect(rig.keys.value, isNull);
      expect(rig.instance.localCopy, isNull);
      expect(await rig.deviceMode, DeviceMode.serverOnly);
    });

    test('GivenEndUnclearAndStateUnreadable_WhenErased_ThenEndingEraseKept '
        '(UC-56, A64)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica.endThrows = StateError('the core went away');
      rig.replica.onEnd = () => rig.replica.stateReadable = false;

      await rig.controller.turnOff();

      expect((rig.state as TurnOffFailed).reason, eraseOutcomeUnknown);
      expect(
        rig.instance.localCopy?.ending,
        LocalCopyEnding.erase,
        reason: 'the next start finds out and finishes it',
      );
      expect(rig.keys.value, 'k1');
      expect(
        await rig.deviceMode,
        DeviceMode.serverOnly,
        reason: 'the erase may have run: no fresh copy at the next start',
      );
    });

    test('GivenStorageFailsAfterEnd_WhenErased_ThenServerOnlyChosenAnd'
        'EndingKept (UC-56, A8a)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.keys.clearThrows = true;

      await rig.controller.turnOff();

      expect((rig.state as TurnOffFailed).reason, copyNotErased);
      expect(rig.replica.ends, [false], reason: 'the copy was ended');
      expect(
        await rig.deviceMode,
        DeviceMode.serverOnly,
        reason: 'no copy is taken at the next sign-in',
      );
      expect(
        rig.instance.localCopy?.ending,
        LocalCopyEnding.erase,
        reason: 'the next start finishes the erase',
      );
    });
  });
}
