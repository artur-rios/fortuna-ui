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
import 'package:fortuna_ui/features/billing/data/local_core_session.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_ending_resolver.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';
import 'package:fortuna_ui/features/local_copy/state/eligibility.dart';
import 'package:fortuna_ui/features/local_copy/state/keep_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/lost_copy.dart';
import 'package:fortuna_ui/features/local_copy/state/start_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_cycle.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_host.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:fortuna_ui/features/privacy/data/erasure_repository.dart';
import 'package:fortuna_ui/features/privacy/state/erasure_controller.dart';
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

  /// The device key the copy was started with: another is refused (401).
  String startedWith = 'k1';

  /// Whether new recovery codes fail to be made.
  bool regenerateFails = false;

  /// Whether the copy's open fails for a reason of the core's own (500).
  bool openFails = false;

  /// Whether another tab of this browser holds the core (A61).
  bool elsewhere = false;

  /// Whether the core holds a local account, and its secret.
  bool accountExists = false;
  String? name;
  String? secret;

  /// The recovery codes the account holds unspent.
  List<String> codes = [];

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
        if (elsewhere) {
          throw const CoreUnavailable(
            'Another tab holds the core.',
            kind: CoreUnavailableKind.openElsewhere,
          );
        }
        if (openFails) {
          return CoreResponse(
            status: 500,
            body: _envelope(null, errors: ['The core failed.']),
          );
        }
        final sent =
            ((jsonDecode(requestJson) as Map<String, Object?>)['body']
                as Map<String, Object?>?)?['deviceKey'];
        if (replica && sent != startedWith) {
          return CoreResponse(
            status: 401,
            body: _envelope(null, errors: ['The device key is not valid.']),
          );
        }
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
      case 'fortuna_api_local_accounts_authenticate_post':
        log.add('authenticate');
        final body =
            (jsonDecode(requestJson) as Map<String, Object?>)['body']
                as Map<String, Object?>?;
        if (!accountExists ||
            body?['name'] != name ||
            body?['secret'] != secret) {
          return CoreResponse(
            status: 401,
            body: _envelope(
              null,
              errors: ['The local account name or secret is invalid.'],
            ),
          );
        }
        return CoreResponse(
          status: 200,
          body: _envelope({'token': 'core-session'}),
        );
      case 'fortuna_api_local_accounts_recovery_codes_regenerate_post':
        log.add('regenerate');
        if (regenerateFails) {
          return CoreResponse(
            status: 500,
            body: _envelope(null, errors: ['The codes could not be made.']),
          );
        }
        final request = jsonDecode(requestJson) as Map<String, Object?>;
        final body = request['body'] as Map<String, Object?>?;
        // The core asks for a session of the account, then its secret.
        if (request['token'] != 'core-session') {
          return CoreResponse(
            status: 401,
            body: _envelope(null, errors: ['The session is not valid.']),
          );
        }
        if (body?['secret'] != secret) {
          return CoreResponse(
            status: 401,
            body: _envelope(null, errors: ['The secret is not right.']),
          );
        }
        return CoreResponse(
          status: 200,
          body: _envelope({
            'recoveryCodes': ['cccc-3333', 'dddd-4444'],
          }),
        );
      case 'fortuna_api_local_accounts_recover_post':
        log.add('recover');
        final body =
            (jsonDecode(requestJson) as Map<String, Object?>)['body']
                as Map<String, Object?>;
        if (!accountExists ||
            body['name'] != name ||
            !codes.remove(body['recoveryCode'])) {
          return CoreResponse(
            status: 401,
            body: _envelope(
              null,
              errors: ['The recovery code or account name is invalid.'],
            ),
          );
        }
        secret = body['newSecret'] as String?;
        return CoreResponse(
          status: 200,
          body: _envelope({
            'token': 'core-session',
            'remainingRecoveryCodes': codes.length,
          }),
        );
      case 'fortuna_api_local_accounts_post':
        log.add('create');
        creations.add(jsonDecode(requestJson) as Map<String, Object?>);
        if (createAnswers.isNotEmpty) return createAnswers.removeAt(0);
        accountExists = true;
        final made =
            (jsonDecode(requestJson) as Map<String, Object?>)['body']
                as Map<String, Object?>;
        name = made['displayName'] as String?;
        secret = made['secret'] as String?;
        codes = ['aaaa-1111', 'bbbb-2222'];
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
    if (!stateReadable) {
      onState?.call(stateCalls);
      return failure<ReplicaState>(FailureKind.unreachable);
    }
    // The core holds no copy once it ended (contract section 4).
    final answer = core.replica
        ? await super.state()
        : failure<ReplicaState>(FailureKind.conflict, code: 'not-a-replica');
    onState?.call(stateCalls);
    return answer;
  }

  /// The next `end` throws: after ending the copy, or before.
  bool throwAfterEnding = false;
  bool throwBeforeEnding = false;

  /// Whether `state` can be read: a core that stopped can't say.
  bool stateReadable = true;

  /// The next `end` that throws leaves `state` unreadable as well.
  bool unreadableAfterThrow = false;

  @override
  Future<Result<void>> end({
    required bool keep,
    bool discardPending = false,
  }) async {
    if (throwBeforeEnding) {
      throwBeforeEnding = false;
      if (unreadableAfterThrow) stateReadable = false;
      throw StateError('the core stopped');
    }
    final answer = await super.end(keep: keep, discardPending: discardPending);
    if (answer is Success) core.replica = false;
    if (throwAfterEnding) {
      throwAfterEnding = false;
      throw StateError('the answer was lost');
    }
    return answer;
  }
}

class _Keys implements DeviceKeyStore {
  String? value = 'k1';

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String key) async => value = key;

  /// The next clears that fail, as secure storage can.
  int clearFailures = 0;

  @override
  Future<void> clear() async {
    if (clearFailures > 0) {
      clearFailures--;
      throw StateError('secure storage failed');
    }
    value = null;
  }
}

/// Preferences whose write of the instance mode can fail, as storage can.
class _Preferences extends InMemoryPreferencesStore {
  int modeWriteFailures = 0;

  @override
  Future<void> write(PreferenceKey key, String value) {
    if (key == PreferenceKey.instanceMode && modeWriteFailures > 0) {
      modeWriteFailures--;
      throw StateError('storage failed');
    }
    return super.write(key, value);
  }
}

class _Session extends SessionController {
  _Session(this.initial, this.log);

  final SessionState initial;
  final List<String> log;

  @override
  SessionState build() => initial;

  /// The next sign-outs that fail.
  int refusals = 0;

  @override
  Future<SignOutOutcome> signOut() async {
    log.add('signOut');
    if (refusals > 0) {
      refusals--;
      return const SignOutFailed('Your session could not be ended.');
    }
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
  Future<CycleOutcome> run({
    bool sendOnly = false,
    bool Function()? yieldTo,
  }) async {
    runs.add(sendOnly);
    return const CycleDone();
  }
}

/// The server's erasure of the account: always erased.
class _Erasure implements ErasureRepository {
  @override
  Future<Result<ErasureReport>> erase(String confirmation) async =>
      const Success(ErasureReport(erased: {}, revokedConnections: 0));
}

/// One start of the app: the same storage and core across restarts.
class _Device {
  final log = <String>[];
  final preferences = _Preferences();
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
        erasureRepositoryProvider.overrideWithValue(_Erasure()),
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

/// A device whose app stopped while the new local account's codes were
/// shown, started again: the account is made, its codes never confirmed.
Future<_Rig> _restartedWhileCodesShown() async {
  final device = _Device();
  final first = _Rig(device);
  await first.holdCopy();
  await first.keepUpToCodes();
  first.container.dispose();
  final rig = _Rig(device);
  await rig.restore();
  await rig.access.open();
  await rig.resolver.resolve();
  expect(rig.state, const KeepCopyNeedsSecret());
  rig.log.clear();
  return rig;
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
      final told = rig.state as KeepCopyTold;
      // fortuna-docs #24 Q7: the pending changes stay in this device's
      // data; end(keep: true) drops the conflicts, so they are told apart.
      expect(told.unsent, 2, reason: 'the pending changes only');
      expect(told.conflicts, 1, reason: 'the conflicts, told on their own');
      expect(rig.log, ['state'], reason: 'only counted: nothing dropped');
      expect(rig.replica.ends, isEmpty);
      expect(rig.instance.localCopy, _marker, reason: 'no ending marked yet');
      expect(rig.device.keys.value, 'k1');
      expect(rig.accessState, isA<CopyAccessOpen>());
    });

    for (final ending in [
      LocalCopyEnding.erase,
      LocalCopyEnding.refresh,
      LocalCopyEnding.eraseAccount,
    ]) {
      test('GivenCopyBeingEnded_WhenKeepChosen_ThenToldWhyAndNothingTouched '
          '(M6, ${ending.name})', () async {
        final rig = _Rig();
        await rig.holdCopy();
        await rig.container
            .read(instanceConfigProvider.notifier)
            .markLocalCopyEnding(ending);
        rig.log.clear();

        await rig.controller.begin();

        expect(rig.state, isA<KeepCopyFailed>());
        expect(
          (rig.state as KeepCopyFailed).failure.message,
          keepBlockedByEnding,
        );
        expect((rig.state as KeepCopyFailed).retry, isFalse);
        expect(rig.log, isEmpty);
        expect(rig.instance.localCopy?.ending, ending);
      });
    }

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

    test('GivenPendingChangeRefusedAfterTold_WhenKept_ThenItMovesToThe'
        'Conflicts (fortuna-docs #24 Q7)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica
        ..write()
        ..write();
      await rig.controller.begin();
      expect((rig.state as KeepCopyTold).unsent, 2);

      // A cycle before the keep: the server refused one of the two.
      final refused = rig.replica.pending.removeLast();
      rig.replica.conflictList.add(
        FakeConflict(
          entry: refused,
          status: 409,
          code: 'x',
          message: 'refused',
          dependsOn: null,
        ),
      );
      await rig.controller.keep(name: 'Ana', secret: 's3cret');

      expect(rig.controller.unsent, 1, reason: 'the one still pending');
      expect(rig.controller.conflicts, 1, reason: 'the one refused');
    });

    test('GivenConflictAfterTold_WhenKept_ThenConflictsToldUpdated '
        '(A15, fortuna-docs #24 Q7)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica.write();
      await rig.controller.begin();
      expect((rig.state as KeepCopyTold).conflicts, 0);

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
      await rig.controller.keep(name: 'Ana', secret: 's3cret');

      expect(rig.controller.unsent, 1, reason: 'the pending change only');
      expect(rig.controller.conflicts, 1, reason: 'recounted right before end');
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

    test('GivenTheStopKeptWithTheCopy_WhenKeptAndFinished_ThenTheMarker'
        'GoesWithTheCopy (FR-SY-18)', () async {
      final rig = _Rig();
      await rig.holdCopy(
        const LocalCopyMarker(
          address: _address,
          subject: _subject,
          accountErased: true,
        ),
      );
      await rig.keepUpToCodes();
      expect(rig.instance.localCopy?.ending, LocalCopyEnding.keep);
      expect(rig.instance.localCopy?.accountErased, isTrue);

      await rig.controller.confirmCodes();

      expect(rig.state, const KeepCopyDone());
      expect(rig.instance.localCopy, isNull);
      expect(
        await rig.device.preferences.read(PreferenceKey.localCopy),
        isNull,
      );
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
          'marker:kept',
          'marker:none',
          'signOut',
          'signedOut',
          'mode:local',
          'localSignIn',
          'signedIn:local',
        }),
        [
          'marker:kept',
          'marker:none',
          'mode:local',
          'signOut',
          'signedOut',
          'localSignIn',
          'signedIn:local',
        ],
        reason:
            'the codes confirmed are kept first (A63); the marker goes with '
            'local mode in one write (A62), before the server sign-out, so '
            'nothing is erased; then the local sign-in',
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

    test('GivenRestartWhileCodesShown_WhenStarted_ThenSecretAskedNewCodes'
        'ThenFinished (UC-61, A63)', () async {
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

      expect(rig.states, [
        const KeepCopyWorking(),
        const KeepCopyNeedsSecret(),
      ], reason: 'no form flashes while the account is looked for');
      expect(rig.instance.localCopy?.ending, LocalCopyEnding.keep);

      await rig.controller.renewCodes(name: 'Ana', secret: 's3cret');

      expect(rig.state, isA<KeepCopyCodesShown>());
      expect((rig.state as KeepCopyCodesShown).account.recoveryCodes, [
        'cccc-3333',
        'dddd-4444',
      ], reason: 'the codes never confirmed are replaced and shown once');
      expect(device.log.where((l) => l == 'regenerate'), hasLength(1));

      await rig.controller.confirmCodes();

      expect(
        rig.state,
        const KeepCopyDone(),
        reason: 'signed in locally with the name and secret given',
      );
      expect(rig.localSignIn.signIns, ['Ana:s3cret']);
      expect(rig.instance.localCopy, isNull);
      expect(device.keys.value, isNull);
      expect(rig.instance.mode, AppMode.local);
      expect(device.core.creations, hasLength(1), reason: 'not made twice');
    });

    test('GivenWrongSecret_WhenRenewingCodes_ThenCoreWordsAndRetry '
        '(UC-61, A63)', () async {
      final device = _Device();
      final first = _Rig(device);
      await first.holdCopy();
      await first.keepUpToCodes();
      first.container.dispose();
      final rig = _Rig(device);
      await rig.restore();
      await rig.access.open();
      await rig.resolver.resolve();

      await rig.controller.renewCodes(name: 'Ana', secret: 'wrong');

      expect(
        rig.state,
        const KeepCopyNeedsSecret(
          reason: 'The local account name or secret is invalid.',
        ),
        reason: "the core's words",
      );
      expect(device.log, isNot(contains('regenerate')));

      await rig.controller.renewCodes(name: 'Ana', secret: '');
      expect(rig.state, const KeepCopyNeedsSecret(reason: enterAccountSecret));

      await rig.controller.renewCodes(name: 'Ana', secret: 's3cret');
      expect(rig.state, isA<KeepCopyCodesShown>());
    });

    test('GivenNeedsSecret_WhenRecoveredWithCode_ThenNewCodesShownOnceThen'
        'Finished (UC-61, A66)', () async {
      final rig = await _restartedWhileCodesShown();

      rig.controller.useRecoveryCode();
      expect(rig.state, const KeepCopyNeedsRecovery());

      await rig.controller.recoverWithCode(
        name: 'Ana',
        recoveryCode: 'nope',
        newSecret: 'n3w',
      );
      expect(
        rig.state,
        const KeepCopyNeedsRecovery(
          reason: 'The recovery code or account name is invalid.',
        ),
        reason: "the core's words, and the form again",
      );

      await rig.controller.recoverWithCode(
        name: 'Ana',
        recoveryCode: 'bbbb-2222',
        newSecret: 'n3w',
      );

      expect(rig.state, isA<KeepCopyCodesShown>());
      expect((rig.state as KeepCopyCodesShown).account.recoveryCodes, [
        'cccc-3333',
        'dddd-4444',
      ]);
      expect(rig.only({'recover', 'regenerate'}), [
        'recover',
        'recover',
        'regenerate',
      ], reason: 'regenerated with the new secret, in the recovered session');

      await rig.controller.confirmCodes();

      expect(rig.state, const KeepCopyDone());
      expect(rig.localSignIn.signIns, ['Ana:n3w']);
      expect(rig.instance.mode, AppMode.local);
      expect(rig.instance.localCopy, isNull);
    });

    test('GivenRecoveredButCodesNotMade_WhenRecoveredWithCode_ThenTheSecret'
        'FormSaysWhatChanged (T15, A66)', () async {
      final rig = await _restartedWhileCodesShown();
      rig.device.core.regenerateFails = true;
      rig.controller.useRecoveryCode();

      await rig.controller.recoverWithCode(
        name: 'Ana',
        recoveryCode: 'bbbb-2222',
        newSecret: 'n3w',
      );

      expect(rig.state, const KeepCopyNeedsSecret(reason: recoveredNoNewCodes));
    });

    test('GivenNeedsSecret_WhenContinuedWithoutNewCodes_ThenWarnedThenLocal'
        'SignIn (UC-61, A66)', () async {
      final rig = await _restartedWhileCodesShown();

      rig.controller.askContinueWithoutCodes();
      expect(rig.state, const KeepCopyConfirmWithoutCodes());
      expect(rig.instance.localCopy?.ending, LocalCopyEnding.keep);

      rig.controller.useSecret();
      expect(rig.state, const KeepCopyNeedsSecret(), reason: 'Back');

      rig.controller.askContinueWithoutCodes();
      await rig.controller.continueWithoutCodes();

      expect(rig.state, const KeepCopyDone(message: keepCopySignInText));
      expect(rig.instance.mode, AppMode.local);
      expect(rig.instance.localCopy, isNull);
      expect(rig.container.read(sessionProvider), isA<SignedOut>());
      expect(rig.log, isNot(contains('regenerate')));
      expect(rig.log, isNot(contains('recover')));
    });

    test('GivenSecretForgotten_WhenAnyChoiceShown_ThenLocalModeAlways'
        'Reachable (UC-61, A66)', () async {
      // From the secret's form, after a wrong secret, and from the code's
      // form after a wrong code: the way out is always there.
      for (final from in ['secret', 'wrongSecret', 'wrongCode']) {
        final rig = await _restartedWhileCodesShown();
        switch (from) {
          case 'wrongSecret':
            await rig.controller.renewCodes(name: 'Ana', secret: 'forgot');
            expect(rig.state, isA<KeepCopyNeedsSecret>());
          case 'wrongCode':
            rig.controller.useRecoveryCode();
            await rig.controller.recoverWithCode(
              name: 'Ana',
              recoveryCode: 'lost',
              newSecret: 'n3w',
            );
            expect(rig.state, isA<KeepCopyNeedsRecovery>());
        }

        rig.controller.askContinueWithoutCodes();
        await rig.controller.continueWithoutCodes();

        expect(rig.instance.mode, AppMode.local, reason: from);
        expect(rig.instance.localCopy, isNull, reason: from);
        expect(rig.state, const KeepCopyDone(message: keepCopySignInText));
      }
    });

    test('GivenRestartAfterCodesConfirmed_WhenStarted_ThenFinishedWithout'
        'NewCodes (UC-61, A63)', () async {
      final device = _Device();
      final first = _Rig(device);
      await first.holdCopy();
      await first.keepUpToCodes();
      // The app stops after the codes are confirmed, before the hand-over's
      // one write lands (A62).
      device.preferences.modeWriteFailures = 1;
      await first.controller.confirmCodes();
      expect(first.instance.localCopy?.ending, LocalCopyEnding.kept);
      first.container.dispose();

      final rig = _Rig(device);
      await rig.restore();
      await rig.access.open();
      await rig.resolver.resolve();

      expect(rig.state, const KeepCopyDone(message: keepCopySignInText));
      expect(device.log, isNot(contains('regenerate')));
      expect(rig.states.whereType<KeepCopyCodesShown>(), isEmpty);
      expect(rig.instance.localCopy, isNull);
      expect(rig.instance.mode, AppMode.local);
    });

    test('GivenCombinedWriteFails_WhenFinishing_ThenMarkerKeptAndRetry'
        'Finishes (UC-61, A62)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.keepUpToCodes();
      rig.device.preferences.modeWriteFailures = 1;

      await rig.controller.confirmCodes();

      expect(rig.state, isA<KeepCopyFailed>());
      expect((rig.state as KeepCopyFailed).retry, isTrue);
      expect(rig.instance.localCopy?.ending, LocalCopyEnding.kept);
      expect(
        await rig.device.preferences.read(PreferenceKey.localCopy),
        isNotNull,
        reason: 'neither part of the write happened',
      );
      expect(rig.instance.mode, isNot(AppMode.local));
      expect(rig.log, isNot(contains('signOut')));

      await rig.controller.retry();

      expect(rig.state, const KeepCopyDone());
      expect(rig.instance.localCopy, isNull);
      expect(rig.instance.mode, AppMode.local);
    });

    test('GivenSignOutFails_WhenFinishing_ThenRetrySignsOutAndFinishes '
        '(UC-61)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.keepUpToCodes();
      (rig.container.read(sessionProvider.notifier) as _Session).refusals = 1;

      await rig.controller.confirmCodes();

      expect(rig.state, isA<KeepCopyFailed>());
      expect((rig.state as KeepCopyFailed).retry, isTrue);
      expect(rig.instance.mode, AppMode.local);
      expect(rig.container.read(sessionProvider), isA<SignedIn>());
      rig.log.clear();

      await rig.controller.retry();

      expect(rig.state, const KeepCopyDone());
      expect(rig.log, isNot(contains('mode:local')), reason: 'done once');
      expect(rig.only({'signOut', 'localSignIn'}), ['signOut', 'localSignIn']);
    });

    test('GivenStorageFailsAfterEnd_WhenFinishing_ThenTrueTextAndRetry '
        '(UC-61)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      await rig.keepUpToCodes();
      rig.device.keys.clearFailures = 1;

      await rig.controller.confirmCodes();

      expect(rig.state, isA<KeepCopyFailed>());
      expect(
        (rig.state as KeepCopyFailed).failure.message,
        keepCopyNotFinished,
      );
      expect((rig.state as KeepCopyFailed).retry, isTrue);

      await rig.controller.retry();
      expect(rig.state, const KeepCopyDone());
    });

    test('GivenAccountRefusedButMade_WhenCreated_ThenSecretAsked '
        '(UC-61, A63)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.device.core
        ..accountExists = true
        ..secret = 'older'
        ..createAnswers.add(
          CoreResponse(
            status: 409,
            body: _envelope(null, errors: ['A local account already exists.']),
          ),
        );

      await rig.keepUpToCodes();

      expect(rig.state, const KeepCopyNeedsSecret());
    });

    test(
      'GivenEndThrowsAfterEnding_WhenKept_ThenTreatedAsEnded (UC-61)',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        await rig.controller.begin();
        rig.replica.throwAfterEnding = true;

        await rig.controller.keep(name: 'Ana', secret: 's3cret');

        expect(rig.state, isA<KeepCopyCodesShown>());
        expect(rig.instance.localCopy?.ending, LocalCopyEnding.keep);
      },
    );

    test(
      'GivenEndThrowsBeforeEnding_WhenKept_ThenCopyAsItWas (UC-61)',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        await rig.controller.begin();
        rig.replica.throwBeforeEnding = true;

        await rig.controller.keep(name: 'Ana', secret: 's3cret');

        expect(rig.state, isA<KeepCopyFailed>());
        expect(rig.instance.localCopy, _marker);
        expect(rig.device.core.creations, isEmpty);
      },
    );

    test('GivenEndUnclearAndStateUnreadable_WhenKept_ThenEndingKeepKept'
        'ForTheNextStart (UC-61)', () async {
      final device = _Device();
      final rig = _Rig(device);
      await rig.holdCopy();
      await rig.controller.begin();
      rig.replica
        ..throwBeforeEnding = true
        ..unreadableAfterThrow = true;

      await rig.controller.keep(name: 'Ana', secret: 's3cret');

      expect(rig.state, isA<KeepCopyFailed>());
      expect((rig.state as KeepCopyFailed).failure.message, keepCopyEndUnknown);
      expect(
        rig.instance.localCopy?.ending,
        LocalCopyEnding.keep,
        reason: 'not known whether the end ran: the next start tells',
      );
      expect(device.core.creations, isEmpty);
      rig.container.dispose();

      // The end never ran: the next start finds the copy open and clears
      // the ending (A55).
      final next = _Rig(device);
      await next.restore();
      await next.access.open();
      await next.resolver.resolve();
      expect(next.instance.localCopy, _marker);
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

    test(
      'GivenTold_WhenAnotherAccountSignsIn_ThenKeepAbandoned (UC-61)',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        await rig.controller.begin();

        (rig.container.read(sessionProvider.notifier) as _Session).become(
          const SignedOut(),
        );

        expect(rig.state, const KeepCopyIdle());
      },
    );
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

    test('GivenTurnOffInterrupted_WhenStarted_ThenEraseFinishedAndNoFresh'
        'Copy (UC-56, A64)', () async {
      var opened = 0;
      final rig = _Rig(null, _session, [
        localCopyEligibilityProvider.overrideWith((ref) async => true),
        localCoreSessionOpenerProvider.overrideWithValue(() async {
          opened++;
          return const Failure(
            message: 'not here',
            kind: FailureKind.unreachable,
          );
        }),
      ]);
      // As an interrupted turn-off leaves it: server only chosen (A64), the
      // ending marked, the copy not yet ended.
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useLocalCopy(_marker.withEnding(LocalCopyEnding.erase));
      await rig.container
          .read(deviceModeProvider.notifier)
          .choose(DeviceMode.serverOnly);
      await rig.access.open();

      // What the host does at start-up: resolve, then start if chosen.
      await rig.resolver.resolve();
      await rig.container
          .read(startCopyControllerProvider.notifier)
          .startIfChosen();

      expect(rig.replica.ends, [false], reason: 'the erase is finished');
      expect(rig.instance.localCopy, isNull);
      expect(opened, 0, reason: 'no fresh copy against the choice');
      expect(
        rig.container.read(startCopyControllerProvider),
        const StartIdle(),
      );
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
      // The key goes only after the end: the core holds no copy.
      rig.device.core.replica = false;
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      expect(rig.accessState, isA<CopyAccessNotAReplica>());

      await rig.resolver.resolve();

      expect(rig.state, const KeepCopyNeedsAccount());
    });

    test(
      'GivenKeyGoneEndingErase_WhenStarted_ThenEraseFinished (A8a)',
      () async {
        final rig = await started(LocalCopyEnding.erase);
        rig.device.core.replica = false;
        rig.device.keys.value = null;
        rig.access.reset();
        await rig.access.open();
        expect(rig.accessState, isA<CopyAccessNotAReplica>());

        await rig.resolver.resolve();

        expect(rig.instance.localCopy, isNull);
        expect(rig.accessState, isA<CopyAccessNone>());
      },
    );

    test('GivenOpensEndingEraseStateUnreadable_WhenStarted_ThenEndingLeft'
        'ForNextStart (A55)', () async {
      final rig = await started(LocalCopyEnding.erase);
      rig.replica.reachable = false;

      await rig.resolver.resolve();

      expect(rig.instance.localCopy?.ending, LocalCopyEnding.erase);
      expect(rig.replica.ends, isEmpty);
      expect(rig.device.keys.value, 'k1');
    });

    test('GivenNotAReplicaEndingKept_WhenStarted_ThenFinishedWithoutNew'
        'Codes (UC-61, A63)', () async {
      final rig = await started(LocalCopyEnding.kept, replica: false);
      rig.device.core.accountExists = true;

      await rig.resolver.resolve();

      expect(rig.state, const KeepCopyDone(message: keepCopySignInText));
      expect(rig.log, isNot(contains('regenerate')));
      expect(rig.log, isNot(contains('exists?')));
      expect(rig.instance.mode, AppMode.local);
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

    test('GivenAccountErasedOnServer_WhenReportShown_ThenEndingEraseAccount'
        'BeforeTheReport (UC-44, C1, A68)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      final erasure = rig.container.read(erasureControllerProvider.notifier);
      final seen = <LocalCopyEnding?>[];
      rig.container.listen(erasureControllerProvider, (_, next) {
        if (next is ErasureDone) seen.add(rig.instance.localCopy?.ending);
      });

      await erasure.erase('ERASE');

      expect(seen, [LocalCopyEnding.eraseAccount]);
      expect(rig.replica.ends, isEmpty, reason: 'erased once the report goes');
    });

    for (final replica in [true, false]) {
      test('GivenAppKilledOnErasureReport_WhenStarted_ThenCopyErasedAndSigned'
          'Out (replica: $replica, UC-44, C1, A68)', () async {
        final device = _Device();
        final first = _Rig(device);
        await first.holdCopy();
        first.replica.write();
        await first.container
            .read(erasureControllerProvider.notifier)
            .erase('ERASE');
        first.container.dispose();
        device.core.replica = replica;

        final rig = _Rig(device);
        rig.replica.write();
        await rig.restore();
        await rig.access.open();
        await rig.resolver.resolve();

        expect(rig.replica.ends, replica ? [false] : isEmpty);
        expect(rig.instance.localCopy, isNull);
        expect(rig.device.keys.value, isNull);
        expect(rig.container.read(sessionProvider), isA<SignedOut>());
      });
    }

    test('GivenEraseFailsWithChangesPending_WhenNextStart_ThenErasedAnyway '
        '(UC-44, C1, A68)', () async {
      final device = _Device();
      final first = _Rig(device);
      await first.holdCopy();
      first.replica
        ..write()
        ..endFailure = const Failure(
          message: 'The core could not end the copy.',
          kind: FailureKind.serverError,
        );
      final erasure = first.container.read(erasureControllerProvider.notifier);
      await erasure.erase('ERASE');
      await erasure.finish();
      expect(
        (first.container.read(sessionProvider) as SignedOut).reason,
        accountErasedCopyNotYet,
      );
      expect(first.instance.localCopy?.ending, LocalCopyEnding.eraseAccount);
      first.container.dispose();

      final rig = _Rig(device);
      rig.replica.write();
      await rig.restore();
      await rig.access.open();
      await rig.resolver.resolve();

      expect(rig.replica.ends, [false], reason: 'pending changes or not');
      expect(rig.instance.localCopy, isNull);
      expect(rig.container.read(sessionProvider), isA<SignedOut>());
    });

    test('GivenEraseOutcomeUnknown_WhenAccountErased_ThenTrueTextAndNext'
        'StartErases (UC-44, C1, A68)', () async {
      final device = _Device();
      final first = _Rig(device);
      await first.holdCopy();
      first.replica
        ..throwBeforeEnding = true
        ..unreadableAfterThrow = true;
      final erasure = first.container.read(erasureControllerProvider.notifier);
      await erasure.erase('ERASE');
      await erasure.finish();
      expect(
        (first.container.read(sessionProvider) as SignedOut).reason,
        accountErasedCopyNotYet,
      );
      expect(first.instance.localCopy?.ending, LocalCopyEnding.eraseAccount);
      first.container.dispose();

      final rig = _Rig(device);
      rig.replica.write();
      await rig.restore();
      await rig.access.open();
      await rig.resolver.resolve();

      expect(rig.replica.ends, [false]);
      expect(rig.instance.localCopy, isNull);
    });

    testWidgets('GivenKeyMissingNoEndingNoCopyInCore_WhenHostStarts_ThenMarker'
        'DroppedAndFreshCopyAsked (C2, A69)', (tester) async {
      late final _Rig rig;
      final start = _Start(() => rig.instance);
      rig = _Rig(null, _session, [
        startCopyControllerProvider.overrideWith(() => start),
      ]);
      // As a backup restores it: the preferences, not the key or the core.
      rig.device.core.replica = false;
      rig.device.keys.value = null;
      await tester.runAsync(
        () => rig.container
            .read(instanceConfigProvider.notifier)
            .useLocalCopy(_marker),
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
      expect(start.found, [null], reason: 'AF-05 may take a fresh copy');
    });

    test('GivenKeyMissingCoreHoldsCopy_WhenStarted_ThenKeyLostAndNothing'
        'Dropped (C2, A69)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();

      await rig.resolver.resolve();

      expect(rig.accessState, isA<CopyAccessKeyLost>());
      expect(rig.instance.localCopy, _marker, reason: 'the user decides');
      expect(
        rig.container.read(syncControllerProvider).phase,
        SyncPhase.keyLost,
      );
    });

    test('GivenKeyLost_WhenDiscarded_ThenMarkerAndKeyDroppedChoiceKept '
        '(C2, A69)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.discarded);
      expect(rig.instance.localCopy, isNull);
      expect(rig.device.keys.value, isNull);
      expect(rig.accessState, isA<CopyAccessNone>());
      expect(rig.replica.ends, isEmpty, reason: "the copy can't be opened");
      expect(await rig.deviceMode, DeviceMode.keepCopy);
    });

    test('GivenKeyLostAndTheStopKeptWithTheCopy_WhenDiscarded_ThenThe'
        'MarkerGoes (FR-SY-18, A69)', () async {
      final rig = await started(null, pending: 1);
      await rig.container
          .read(instanceConfigProvider.notifier)
          .markLocalCopyAccountErased(_subject);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.discarded);
      expect(rig.instance.localCopy, isNull);
      expect(
        await rig.device.preferences.read(PreferenceKey.localCopy),
        isNull,
      );
    });

    test('GivenKeyLost_WhenAnotherTabHoldsTheCopy_ThenElsewhereAndNothing'
        'Touched (A61, A69)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      rig.device.core.elsewhere = true;
      await rig.access.open();
      expect(rig.accessState, isA<CopyAccessElsewhere>());

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.elsewhere);
      expect(rig.replica.forgets, 0);
      expect(rig.instance.localCopy, _marker);
      expect(rig.accessState, isA<CopyAccessElsewhere>());
    });

    test('GivenKeyLost_WhenAnotherTabTakesTheCopyAsTheDiscardReopensIt_Then'
        'ElsewhereAndNothingTouched (A61, A69)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      expect(rig.accessState, isA<CopyAccessKeyLost>());
      rig.device.core.elsewhere = true;

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.elsewhere);
      expect(rig.replica.forgets, 0);
      expect(rig.instance.localCopy, _marker);
      expect(rig.accessState, isA<CopyAccessElsewhere>());
    });

    test('GivenKeyLost_WhenDiscarded_ThenCoreForgetsBeforeMarkerAndKeyGo '
        '(A69)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();

      await rig.container.read(lostCopyProvider).discard();

      expect(rig.replica.forgets, 1);
      final log = rig.replica.log;
      expect(log, contains('forget'));
      expect(log.indexOf('forget'), lessThan(log.indexOf('marker:none')));
    });

    test('GivenCoreHoldsNoCopy_WhenDiscarded_ThenNotAReplicaCountsAsDone '
        '(A69)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      rig.replica.forgetFailure = const Failure(
        message: 'Not a replica.',
        kind: FailureKind.conflict,
        code: 'not-a-replica',
      );

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.discarded);
      expect(rig.instance.localCopy, isNull);
      expect(rig.device.keys.value, isNull);
    });

    test('GivenTheReopenFindsNoCopy_WhenDiscarded_ThenDoneWithoutAsking'
        'TheCoreToForget', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      expect(rig.accessState, isA<CopyAccessKeyLost>());
      // Gone from the core since it was found lost: `forget` would now
      // clear whatever else the core holds, which isn't this copy.
      rig.device.core.replica = false;

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.discarded);
      expect(rig.replica.forgets, 0);
      expect(rig.replica.log, isNot(contains('forget')));
      expect(rig.replica.log, isNot(contains('forget refused')));
      expect(rig.instance.localCopy, isNull);
      expect(rig.device.keys.value, isNull);
      expect(rig.accessState, isA<CopyAccessNone>());
    });

    test(
      'GivenForgetRefused_WhenDiscarded_ThenMarkerAndKeyKept (A69)',
      () async {
        final rig = await started(null, pending: 1);
        rig.device.keys.value = null;
        rig.access.reset();
        await rig.access.open();
        rig.replica.forgetFailure = const Failure(
          message: 'This core is busy.',
          kind: FailureKind.conflict,
          code: 'core-not-empty',
        );

        final discarded = await rig.container.read(lostCopyProvider).discard();

        expect(discarded, LostCopyDiscard.failed);
        expect(rig.instance.localCopy, _marker, reason: 'still offered again');
      },
    );

    test(
      'GivenCopyOpens_WhenDiscardAsked_ThenNothingDropped (C2, A69)',
      () async {
        final rig = await started(null);

        final discarded = await rig.container.read(lostCopyProvider).discard();

        expect(discarded, LostCopyDiscard.opened);
        expect(rig.instance.localCopy, _marker);
        expect(rig.device.keys.value, 'k1');
      },
    );

    test('GivenStoredKeyTheCoreRefuses_WhenStarted_ThenKeyLostAndDiscard'
        'DropsIt (A74)', () async {
      // A partial desktop restore: the core came back without its key.
      final rig = await started(null, pending: 1);
      rig.device.keys.value = 'another-key';
      rig.access.reset();
      await rig.access.open();

      expect(rig.accessState, isA<CopyAccessKeyLost>());
      expect(rig.container.read(lostCopyProvider).keyLost, isTrue);

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.discarded);
      expect(rig.instance.localCopy, isNull);
      expect(rig.device.keys.value, isNull);
    });

    test('GivenKeyLost_WhenTheKeyIsBackBeforeTheDiscard_ThenNothingDropped'
        'AndTheCopyOpens (A74)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      expect(rig.accessState, isA<CopyAccessKeyLost>());
      // Restored, or written back, while the discard was being asked.
      rig.device.keys.value = 'k1';

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.opened);
      expect(rig.replica.forgets, 0);
      expect(rig.container.read(syncControllerProvider.notifier).held, isFalse);
      expect(rig.instance.localCopy, _marker);
      expect(rig.device.keys.value, 'k1');
      expect(rig.accessState, isA<CopyAccessOpen>());
    });

    test('GivenKeyLostEndingEraseAccount_WhenTheKeyIsBackBeforeTheDiscard_'
        'ThenTheCopyIsErasedAndSignedOut (A68, A74)', () async {
      final rig = await started(LocalCopyEnding.eraseAccount);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      rig.device.keys.value = 'k1';

      await rig.resolver.resolve();

      expect(rig.replica.forgets, 0, reason: 'the copy opens: it is erased');
      expect(rig.instance.localCopy, isNull);
      final session = rig.container.read(sessionProvider);
      expect(session, isA<SignedOut>());
      expect((session as SignedOut).reason, accountErasedText);
    });

    test('GivenKeyLostEndingEraseAccount_WhenStarted_ThenDroppedAndSigned'
        'Out (C1, C2, A68, A69)', () async {
      final rig = await started(LocalCopyEnding.eraseAccount);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();

      await rig.resolver.resolve();

      expect(rig.instance.localCopy, isNull);
      expect(rig.accessState, isA<CopyAccessNone>());
      final session = rig.container.read(sessionProvider);
      expect(session, isA<SignedOut>());
      expect((session as SignedOut).reason, accountErasedText);
    });

    test('GivenKeyLostEndingEraseAccount_WhenForgetRefused_ThenSignedOut'
        'CopyNotYetAndEndingKept (A68, A69)', () async {
      final rig = await started(LocalCopyEnding.eraseAccount);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      rig.replica.forgetFailure = const Failure(
        message: 'This core is busy.',
        kind: FailureKind.conflict,
        code: 'core-not-empty',
      );

      await rig.resolver.resolve();

      expect(rig.instance.localCopy?.ending, LocalCopyEnding.eraseAccount);
      final session = rig.container.read(sessionProvider);
      expect(session, isA<SignedOut>());
      expect((session as SignedOut).reason, accountErasedCopyNotYet);
    });

    test('GivenKeyLost_WhenForgetRefused_ThenStillKeyLostAndOfferedAgain '
        '(A69)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      rig.replica.forgetFailure = const Failure(
        message: 'This core is busy.',
        kind: FailureKind.conflict,
        code: 'core-not-empty',
      );

      await rig.container.read(lostCopyProvider).discard();

      expect(rig.accessState, isA<CopyAccessKeyLost>());
      expect(rig.container.read(lostCopyProvider).keyLost, isTrue);
    });

    test('GivenKeyLost_WhenTheReopenUnderTheLockFails_ThenFailedAndStill'
        'KeyLost (A69, A74)', () async {
      final rig = await started(null, pending: 1);
      rig.device.keys.value = null;
      rig.access.reset();
      await rig.access.open();
      rig.device.core.openFails = true;

      final discarded = await rig.container.read(lostCopyProvider).discard();

      expect(discarded, LostCopyDiscard.failed);
      expect(rig.replica.forgets, 0);
      expect(rig.instance.localCopy, _marker);
      expect(rig.accessState, isA<CopyAccessKeyLost>());
      expect(rig.container.read(lostCopyProvider).keyLost, isTrue);
      expect(
        rig.container.read(syncControllerProvider.notifier).held,
        isFalse,
        reason: 'a cycle tries the open again',
      );
    });
  });
}
