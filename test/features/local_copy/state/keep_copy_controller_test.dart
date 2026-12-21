import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/auth/data/local_account_repository.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_ending_resolver.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';
import 'package:fortuna_ui/features/local_copy/state/keep_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/start_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_cycle.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_host.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_sync_timers.dart';
import '../support/replica_rig.dart';

const _address = 'https://fortuna.example';
const _subject = 'copy-subject';
const _marker = LocalCopyMarker(address: _address, subject: _subject);

const _session = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: _subject,
  server: ServerSession.verified,
);

String _envelope(Object? data, {List<String> errors = const []}) => jsonEncode({
  'success': errors.isEmpty,
  'data': data,
  'messages': const <String>[],
  'errors': errors,
  'timestamp': '2026-12-21T10:00:00Z',
});

/// The app's core, as the main dispatcher reaches it: the copy's open, and
/// the local accounts' routes (contract section 4, UC-06).
class _Core implements CoreDispatcher {
  _Core(this.log);

  final List<String> log;

  /// Whether the core holds a copy: `end` takes it away.
  bool replica = true;

  /// Whether the core holds a local account.
  bool accountExists = false;

  /// What the next creations answer, in order; created otherwise.
  final createAnswers = <CoreResponse>[];

  /// Each local-account creation's request, as it reached the core.
  final creations = <Map<String, Object?>>[];

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '{}');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    switch (symbol) {
      case 'fortuna_replica_open':
        log.add('open');
        return replica
            ? CoreResponse(
                status: 200,
                body: _envelope({
                  'token': 'core-token',
                  'expiresAt': '2027-01-01T00:00:00Z',
                }),
              )
            : CoreResponse(
                status: 409,
                body: _envelope(
                  {'code': 'not-a-replica'},
                  errors: ['This core holds no local copy.'],
                ),
              );
      case 'fortuna_api_local_accounts_status_get':
        log.add('exists?');
        return CoreResponse(
          status: 200,
          body: _envelope({'exists': accountExists}),
        );
      case 'fortuna_api_local_accounts_post':
        log.add('create');
        creations.add(jsonDecode(requestJson) as Map<String, Object?>);
        if (createAnswers.isNotEmpty) return createAnswers.removeAt(0);
        accountExists = true;
        return CoreResponse(
          status: 201,
          body: _envelope({
            'displayName': 'Ana',
            'recoveryCodes': ['aaaa-1111', 'bbbb-2222'],
          }),
        );
    }
    return const CoreResponse(status: 404, body: '');
  }

  @override
  Future<void> dispose() async {}
}

/// The core local mode starts once the copy is handed over: only the local
/// sign-in reaches it, through [_LocalSignIn].
class _LocalCore implements CoreDispatcher {
  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '{}');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async =>
      const CoreResponse(status: 404, body: '');

  @override
  Future<void> dispose() async {}
}

/// The local sign-in's way to the core in local mode.
class _LocalSignIn implements LocalAccountRepository {
  _LocalSignIn(this.log);

  final List<String> log;
  final signIns = <String>[];

  @override
  Future<Result<String>> authenticate({
    required String name,
    required String secret,
  }) async {
    log.add('localSignIn');
    signIns.add('$name:$secret');
    return const Success('local-token');
  }

  @override
  Future<Result<bool>> exists() async => const Success(true);

  @override
  Future<Result<CreatedLocalAccount>> create({
    required String displayName,
    required String secret,
  }) => throw UnimplementedError('created through the plain core dio (F1)');

  @override
  Future<Result<RecoveredLocalAccount>> recover({
    required String name,
    required String recoveryCode,
    required String newSecret,
  }) => throw UnimplementedError();

  @override
  Future<Result<CreatedLocalAccount>> regenerateRecoveryCodes({
    required String secret,
  }) => throw UnimplementedError();
}

/// The copy's replica routes, linked to [_Core]: `end` ends the copy there.
class _Replica extends FakeReplica {
  _Replica(super.log, this.core);

  final _Core core;

  /// Runs once `state` has answered, with the number of the call (from 1):
  /// what it does lands after that answer.
  void Function(int call)? onState;
  int stateCalls = 0;

  /// Holds the next `state` until completed.
  Completer<void>? holdState;

  @override
  Future<Result<ReplicaState>> state() async {
    stateCalls++;
    final held = holdState;
    if (held != null) {
      holdState = null;
      await held.future;
    }
    final answer = await super.state();
    onState?.call(stateCalls);
    return answer;
  }

  @override
  Future<Result<void>> end({required bool keep}) async {
    final answer = await super.end(keep: keep);
    if (answer is Success) core.replica = false;
    return answer;
  }
}

class _Keys implements DeviceKeyStore {
  String? value = 'k1';

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String key) async => value = key;

  @override
  Future<void> clear() async => value = null;
}

class _Session extends SessionController {
  _Session(this.initial, this.log);

  final SessionState initial;
  final List<String> log;

  @override
  SessionState build() => initial;

  @override
  Future<SignOutOutcome> signOut() {
    log.add('signOut');
    return super.signOut();
  }

  void become(SessionState next) => state = next;
}

/// The start controller, for its start on a chosen device only.
class _Start extends StartCopyController {
  _Start(this.instance);

  final InstanceConfig Function() instance;

  /// The marker each start on a chosen device found.
  final found = <LocalCopyMarker?>[];

  @override
  Future<void> startIfChosen() async => found.add(instance().localCopy);
}

class _Cycle implements SyncCycle {
  final runs = <bool>[];

  @override
  Future<CycleOutcome> run({bool sendOnly = false}) async {
    runs.add(sendOnly);
    return const CycleDone();
  }
}

/// One start of the app: the same storage and core across restarts.
class _Device {
  final log = <String>[];
  final preferences = InMemoryPreferencesStore();
  final keys = _Keys();
  late final core = _Core(log);
  final localCore = _LocalCore();
}

class _Rig {
  _Rig([
    _Device? device,
    SessionState session = _session,
    List<Override> extra = const [],
  ]) : device = device ?? _Device() {
    replica = _Replica(log, this.device.core);
    localSignIn = _LocalSignIn(log);
    container = ProviderContainer(
      overrides: [
        preferencesStoreProvider.overrideWithValue(this.device.preferences),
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
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 21, 10)),
        sessionProvider.overrideWith(() => _Session(session, log)),
        syncTimersProvider.overrideWithValue(timers),
        syncCycleProvider.overrideWithValue(cycle),
        replicaRepositoryProvider.overrideWith((ref) => replica),
        deviceKeyStoreProvider.overrideWithValue(this.device.keys),
        localAccountRepositoryProvider.overrideWithValue(localSignIn),
        dataMoveWaitProvider.overrideWithValue((_) async {}),
        coreDispatcherProvider.overrideWith((ref) {
          final instance = ref.watch(instanceConfigProvider);
          if (instance.mode == AppMode.local) return this.device.localCore;
          return instance.holdsLocalCopy ? this.device.core : null;
        }),
        ...extra,
      ],
    );
    addTearDown(container.dispose);
    container
      ..read(syncControllerProvider)
      ..listen(instanceConfigProvider.select((i) => i.localCopy), (_, next) {
        log.add(
          next == null ? 'marker:none' : 'marker:${next.ending?.name ?? 'set'}',
        );
      })
      ..listen(instanceConfigProvider.select((i) => i.mode), (_, next) {
        log.add('mode:${next.name}');
      })
      ..listen(sessionProvider, (_, next) {
        log.add(switch (next) {
          SignedOut() => 'signedOut',
          SignedIn(:final mode) => 'signedIn:${mode.name}',
          _ => 'session:${next.runtimeType}',
        });
      })
      ..listen(keepCopyControllerProvider, (_, next) => states.add(next));
  }

  final _Device device;
  List<String> get log => device.log;
  final timers = FakeSyncTimers();
  final cycle = _Cycle();
  late final _Replica replica;
  late final _LocalSignIn localSignIn;
  late final ProviderContainer container;
  final states = <KeepCopyState>[];

  /// The device as a complete copy leaves it, having chosen to keep one.
  Future<void> holdCopy([LocalCopyMarker marker = _marker]) async {
    await container.read(instanceConfigProvider.notifier).useLocalCopy(marker);
    await container
        .read(deviceModeProvider.notifier)
        .choose(DeviceMode.keepCopy);
    await access.open();
    log.clear();
  }

  /// A new start of the app on the same device: the marker read back.
  Future<void> restore() =>
      container.read(instanceConfigProvider.notifier).restore();

  KeepCopyController get controller =>
      container.read(keepCopyControllerProvider.notifier);

  KeepCopyState get state => container.read(keepCopyControllerProvider);

  LocalCopyAccess get access =>
      container.read(localCopyAccessProvider.notifier);

  CopyAccessState get accessState => container.read(localCopyAccessProvider);

  CopyEndingResolver get resolver => container.read(copyEndingResolverProvider);

  InstanceConfig get instance => container.read(instanceConfigProvider);

  Future<DeviceMode> get deviceMode =>
      container.read(deviceModeProvider.future);

  /// Told, then kept with a name and secret, up to the codes.
  Future<void> keepUpToCodes() async {
    await controller.begin();
    await controller.keep(name: 'Ana', secret: 's3cret');
  }

  /// The calls whose log line is one of [lines], in order.
  List<String> only(Set<String> lines) => [
    for (final line in log)
      if (lines.contains(line)) line,
  ];
}

void main() {
  group('Keeping the copy when the subscription ends (UC-61, FR-SY-17)', () {
    test('GivenUnsent_WhenKeeping_ThenCountToldBeforeAnythingDropped '
        '(UC-61 step 1)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica
        ..write()
        ..write();
      rig.replica.conflictList.add(
        FakeConflict(
          entry: rig.replica.write(),
          status: 409,
          code: 'x',
          message: 'refused',
          dependsOn: null,
        ),
      );
      rig.replica.pending.removeLast();

      await rig.controller.begin();

      expect(rig.state, isA<KeepCopyTold>());
      expect(
        (rig.state as KeepCopyTold).unsent,
        3,
        reason: 'pending and conflicts alike never reach the server',
      );
      expect(rig.log, ['state'], reason: 'only counted: nothing dropped');
      expect(rig.replica.ends, isEmpty);
      expect(rig.instance.localCopy, _marker, reason: 'no ending marked yet');
      expect(rig.device.keys.value, 'k1');
      expect(rig.accessState, isA<CopyAccessOpen>());
    });

    test('GivenPassword_WhenKept_ThenEndKeepTrueBeforeAccountCreatedAndCodes'
        'ShownOnce (UC-61 steps 2-4, F1, A15)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.controller.begin();
      rig.log.clear();

      await rig.controller.keep(name: ' Ana ', secret: 's3cret');

      expect(rig.state, isA<KeepCopyCodesShown>());
      expect((rig.state as KeepCopyCodesShown).account.recoveryCodes, [
        'aaaa-1111',
        'bbbb-2222',
      ]);
      expect(
        rig.states.whereType<KeepCopyCodesShown>(),
        hasLength(1),
        reason: 'the codes are shown once',
      );
      expect(
        rig.only({'marker:keep', 'state', 'end keep:true', 'open', 'create'}),
        ['marker:keep', 'state', 'end keep:true', 'open', 'create'],
        reason:
            'marked (A8a), recounted after the drain, ended keeping the '
            'records, and only then the account',
      );
      expect(rig.replica.ends, [true]);
      final creation = rig.device.core.creations.single;
      expect(creation['body'], {'displayName': 'Ana', 'secret': 's3cret'});
      expect(
        creation['token'] ?? '',
        isEmpty,
        reason:
            "F1: a plain core dio, not the copy's session, which the end "
            'ended',
      );
      expect(
        rig.accessState,
        isA<CopyAccessNotAReplica>(),
        reason: 'the core holds no copy any more',
      );
      expect(rig.access.closing, isFalse, reason: 'the gate opened again');
      expect(
        rig.instance.localCopy?.ending,
        LocalCopyEnding.keep,
        reason: 'the marker says the end ran, until the account is in use',
      );
      expect(rig.device.keys.value, 'k1');
    });

    test('GivenEmptyForm_WhenKept_ThenToldAgainWithReasonAndNothingEnded '
        '(UC-61 step 2, UC-06 AF-01)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.controller.begin();

      await rig.controller.keep(name: '  ', secret: 's3cret');
      expect(rig.state, isA<KeepCopyTold>());
      expect((rig.state as KeepCopyTold).reason, enterAccountName);

      await rig.controller.keep(name: 'Ana', secret: '');
      expect((rig.state as KeepCopyTold).reason, enterAccountSecret);
      expect(rig.replica.ends, isEmpty);
      expect(rig.instance.localCopy, _marker);
    });

    test('GivenWriteAfterTold_WhenKept_ThenToldFigureUpdated (A15)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica.write();
      await rig.controller.begin();
      expect((rig.state as KeepCopyTold).unsent, 1);

      rig.replica.write();
      await rig.controller.keep(name: 'Ana', secret: 's3cret');

      expect(rig.controller.unsent, 2, reason: 'recounted right before end');
      expect(rig.replica.ends, [true]);
    });

    test('GivenEndRefused_WhenKept_ThenFailedAndCopyAsItWas (UC-61)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.controller.begin();
      rig.replica.endFailure = failure(
        FailureKind.conflict,
        code: 'core-not-empty',
        message: 'The copy is still being made.',
      );

      await rig.controller.keep(name: 'Ana', secret: 's3cret');

      expect(rig.state, isA<KeepCopyFailed>());
      expect(
        (rig.state as KeepCopyFailed).failure.message,
        contains(keepCopyNotKept),
      );
      expect(rig.instance.localCopy, _marker, reason: 'the ending unmarked');
      expect(rig.device.keys.value, 'k1');
      expect(rig.device.core.creations, isEmpty);
      expect(rig.access.closing, isFalse);
    });

    test('GivenCodesConfirmed_WhenFinished_ThenLocalModeSignedInLocallyKey'
        'ClearedMarkerRemovedNothingErased (UC-61 steps 5-6)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.keepUpToCodes();
      rig.log.clear();

      await rig.controller.confirmCodes();

      expect(rig.state, const KeepCopyDone());
      expect(rig.device.keys.value, isNull, reason: 'the key is cleared');
      expect(rig.instance.localCopy, isNull, reason: 'the marker is gone');
      expect(
        await rig.device.preferences.read(PreferenceKey.localCopy),
        isNull,
      );
      expect(rig.replica.ends, [
        true,
      ], reason: 'nothing erased: no end with keep false');
      expect(
        rig.only({
          'marker:none',
          'signOut',
          'signedOut',
          'mode:local',
          'localSignIn',
          'signedIn:local',
        }),
        [
          'marker:none',
          'signOut',
          'signedOut',
          'mode:local',
          'localSignIn',
          'signedIn:local',
        ],
        reason:
            'the marker goes before the server sign-out, so nothing is '
            'erased; then local mode and the local sign-in',
      );
      expect(rig.localSignIn.signIns, ['Ana:s3cret']);
      expect(rig.instance.mode, AppMode.local);
      expect(
        await rig.deviceMode,
        DeviceMode.serverOnly,
        reason: 'a stored keepCopy would take a copy back on the server',
      );
    });

    test('GivenAccountRefused_WhenRetried_ThenOnlyCreateCalledAgain '
        '(UC-61 AF)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.device.core.createAnswers.add(
        CoreResponse(
          status: 403,
          body: _envelope(null, errors: ['Local accounts are turned off.']),
        ),
      );

      await rig.keepUpToCodes();

      expect(
        rig.state,
        const KeepCopyNeedsAccount(reason: 'Local accounts are turned off.'),
      );
      rig.log.clear();

      await rig.controller.keep(name: 'Ana', secret: 's3cret');

      expect(rig.state, isA<KeepCopyCodesShown>());
      expect(rig.log.where((l) => l == 'create'), hasLength(1));
      expect(rig.log, isNot(contains('end keep:true')));
      expect(rig.log, isNot(contains('marker:keep')));
      expect(rig.log, isNot(contains('state')));
      expect(rig.replica.ends, [true], reason: 'one end, ever');
    });

    test('GivenEndedWithoutAccount_WhenAppRestarts_ThenAccountFormAgain '
        '(FR-SY-17)', () async {
      final device = _Device();
      final first = _Rig(device);
      await first.holdCopy();
      device.core.createAnswers.add(
        CoreResponse(
          status: 500,
          body: _envelope(null, errors: ['The core stopped.']),
        ),
      );
      await first.keepUpToCodes();
      expect(first.replica.ends, [true]);
      first.container.dispose();

      final rig = _Rig(device);
      await rig.restore();
      expect(rig.instance.holdsLocalCopy, isTrue);
      await rig.access.open();

      expect(
        rig.accessState,
        isA<CopyAccessNotAReplica>(),
        reason: "replica/open answers 409 with data.code 'not-a-replica'",
      );
      expect(rig.instance.localCopy?.ending, LocalCopyEnding.keep);

      await rig.resolver.resolve();

      expect(rig.state, const KeepCopyNeedsAccount());
      expect(rig.instance.localCopy?.ending, LocalCopyEnding.keep);
      expect(device.keys.value, 'k1');

      await rig.controller.keep(name: 'Ana', secret: 's3cret');
      expect(rig.state, isA<KeepCopyCodesShown>());
      expect(rig.replica.ends, isEmpty, reason: 'no second end');
    });

    test('GivenAccountMadeBeforeCrash_WhenAppRestarts_ThenHandedToLocal'
        'SignIn (FR-SY-17)', () async {
      final device = _Device();
      final first = _Rig(device);
      await first.holdCopy();
      await first.keepUpToCodes();
      expect(first.state, isA<KeepCopyCodesShown>());
      first.container.dispose();

      final rig = _Rig(device);
      await rig.restore();
      await rig.access.open();
      await rig.resolver.resolve();

      expect(rig.state, const KeepCopyDone(message: keepCopySignInText));
      expect(rig.instance.localCopy, isNull);
      expect(device.keys.value, isNull);
      expect(rig.instance.mode, AppMode.local);
      expect(device.core.creations, hasLength(1), reason: 'not made twice');
    });

    test('GivenSubscribedAgain_WhenAdmitted_ThenSyncResumesAndCopyKept '
        '(AF-01)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.controller.begin();
      expect(rig.state, isA<KeepCopyTold>());

      rig.controller.subscribedAgain();
      await pumpEventQueue();

      expect(rig.state, const KeepCopyIdle());
      expect(rig.cycle.runs, isNotEmpty, reason: 'sync resumes');
      expect(rig.instance.localCopy, _marker);
      expect(rig.replica.ends, isEmpty);
      expect(rig.device.keys.value, 'k1');

      await rig.controller.keep(name: 'Ana', secret: 's3cret');
      expect(rig.replica.ends, isEmpty, reason: 'nothing left to keep');
    });

    test('GivenSubscribedAgainBeforeEnd_WhenKeeping_ThenCancelledCleanly '
        '(AF-01)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.controller.begin();
      final hold = Completer<void>();
      rig.replica.holdState = hold;

      final keeping = rig.controller.keep(name: 'Ana', secret: 's3cret');
      await pumpEventQueue();
      expect(rig.instance.localCopy?.ending, LocalCopyEnding.keep);
      rig.controller.subscribedAgain();
      hold.complete();
      await keeping;
      await pumpEventQueue();

      expect(rig.state, const KeepCopyIdle());
      expect(rig.replica.ends, isEmpty);
      expect(rig.instance.localCopy, _marker, reason: 'the ending unmarked');
      expect(rig.access.closing, isFalse);
      expect(rig.device.keys.value, 'k1');
      expect(rig.device.core.creations, isEmpty);
    });

    test('GivenTold_WhenAnotherAccountSignsIn_ThenKeepAbandoned', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.controller.begin();

      (rig.container.read(sessionProvider.notifier) as _Session).become(
        const SignedOut(),
      );

      expect(rig.state, const KeepCopyIdle());
    });
  });

  group('An ending interrupted, at start-up (A8a, A55)', () {
    Future<_Rig> started(
      LocalCopyEnding? ending, {
      bool replica = true,
      int pending = 0,
    }) async {
      final rig = _Rig();
      rig.device.core.replica = replica;
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useLocalCopy(
            LocalCopyMarker(
              address: _address,
              subject: _subject,
              ending: ending,
            ),
          );
      await rig.container
          .read(deviceModeProvider.notifier)
          .choose(DeviceMode.keepCopy);
      for (var i = 0; i < pending; i++) {
        rig.replica.write();
      }
      await rig.access.open();
      rig.log.clear();
      return rig;
    }

    testWidgets('GivenEndedWithoutAccount_WhenHostStarts_ThenAccountForm'
        'OverEveryScreen (UC-61, FR-SY-17)', (tester) async {
      final rig = _Rig();
      rig.device.core.replica = false;
      await tester.runAsync(
        () => rig.container
            .read(instanceConfigProvider.notifier)
            .useLocalCopy(_marker.withEnding(LocalCopyEnding.keep)),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: MaterialApp(
            builder: (context, child) => LocalCopyHost(child: child!),
            home: const Text('screens'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(rig.accessState, isA<CopyAccessNotAReplica>());
      expect(rig.state, const KeepCopyNeedsAccount());
      expect(find.byKey(const Key('localCopy.keepCopy')), findsOneWidget);
      expect(find.byKey(const Key('localCopy.keep.name')), findsOneWidget);
    });

    testWidgets('GivenEndedEndingRefresh_WhenHostStarts_ThenLeftThenFresh'
        'CopyStarted (A8a)', (tester) async {
      late final _Rig rig;
      final start = _Start(() => rig.instance);
      rig = _Rig(null, _session, [
        startCopyControllerProvider.overrideWith(() => start),
      ]);
      rig.device.core.replica = false;
      await tester.runAsync(
        () => rig.container
            .read(instanceConfigProvider.notifier)
            .useLocalCopy(_marker.withEnding(LocalCopyEnding.refresh)),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: MaterialApp(
            builder: (context, child) => LocalCopyHost(child: child!),
            home: const Text('screens'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(rig.instance.localCopy, isNull);
      expect(rig.device.keys.value, isNull);
      expect(start.found, [
        null,
      ], reason: 'the fresh copy is asked for once the old one is left');
    });

    test('GivenNotAReplicaEndingKeep_WhenStarted_ThenAccountForm '
        '(UC-61, FR-SY-17)', () async {
      final rig = await started(LocalCopyEnding.keep, replica: false);

      await rig.resolver.resolve();

      expect(rig.state, const KeepCopyNeedsAccount());
      expect(rig.instance.localCopy?.ending, LocalCopyEnding.keep);
    });

    test('GivenNotAReplicaEndingErase_WhenStarted_ThenEraseFinished '
        '(A8a)', () async {
      final rig = await started(LocalCopyEnding.erase, replica: false);

      await rig.resolver.resolve();

      expect(rig.device.keys.value, isNull);
      expect(rig.instance.localCopy, isNull);
      expect(rig.accessState, isA<CopyAccessNone>());
      expect(rig.replica.ends, isEmpty);
    });

    test('GivenNotAReplicaEndingRefreshOrNone_WhenStarted_ThenLeftForA'
        'FreshCopy (A8a)', () async {
      for (final ending in [LocalCopyEnding.refresh, null]) {
        final rig = await started(ending, replica: false);

        await rig.resolver.resolve();

        expect(rig.instance.localCopy, isNull, reason: '$ending');
        expect(rig.device.keys.value, isNull, reason: '$ending');
        expect(rig.accessState, isA<CopyAccessNone>());
        expect(
          await rig.deviceMode,
          DeviceMode.keepCopy,
          reason: 'startIfChosen takes a fresh copy',
        );
      }
    });

    test('GivenKeyGoneEndingKeep_WhenStarted_ThenAccountForm (A8a)', () async {
      final rig = await started(LocalCopyEnding.keep);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      expect(rig.accessState, isA<CopyAccessFailed>());

      await rig.resolver.resolve();

      expect(rig.state, const KeepCopyNeedsAccount());
    });

    test('GivenOpensEndingEraseNothingUnsent_WhenStarted_ThenErased '
        '(A55)', () async {
      final rig = await started(LocalCopyEnding.erase);

      await rig.resolver.resolve();

      expect(rig.replica.ends, [false]);
      expect(rig.instance.localCopy, isNull);
      expect(rig.device.keys.value, isNull);
    });

    test('GivenOpensEndingEraseUnsent_WhenStarted_ThenEndingClearedAndCopy'
        'Kept (A55)', () async {
      final rig = await started(LocalCopyEnding.erase, pending: 1);

      await rig.resolver.resolve();

      expect(rig.replica.ends, isEmpty);
      expect(rig.instance.localCopy, _marker);
      expect(rig.device.keys.value, 'k1');
    });

    test('GivenOpensEndingEraseConflicts_WhenStarted_ThenEndingClearedAnd'
        'CopyKept (A55)', () async {
      final rig = await started(LocalCopyEnding.erase);
      rig.replica.conflictList.add(
        FakeConflict(
          entry: rig.replica.write(),
          status: 409,
          code: 'x',
          message: 'refused',
          dependsOn: null,
        ),
      );
      rig.replica.pending.clear();

      await rig.resolver.resolve();

      expect(rig.replica.ends, isEmpty);
      expect(rig.instance.localCopy, _marker);
    });

    test('GivenOpensEndingErase_WhenWriteLandsDuringDrain_ThenEnding'
        'ClearedAndCopyKept (A55)', () async {
      final rig = await started(LocalCopyEnding.erase);
      rig.replica.onState = (call) {
        if (call == 1) rig.replica.write();
      };

      await rig.resolver.resolve();

      expect(rig.replica.ends, isEmpty);
      expect(rig.instance.localCopy, _marker);
      expect(rig.device.keys.value, 'k1');
    });

    test('GivenOpensEndingKeepOrRefresh_WhenStarted_ThenEndingClearedAnd'
        'CopyKept (A55)', () async {
      for (final ending in [LocalCopyEnding.keep, LocalCopyEnding.refresh]) {
        final rig = await started(ending);

        await rig.resolver.resolve();

        expect(rig.instance.localCopy, _marker, reason: '$ending');
        expect(rig.replica.ends, isEmpty);
        expect(rig.device.keys.value, 'k1');
        expect(rig.state, const KeepCopyIdle());
      }
    });
  });
}
