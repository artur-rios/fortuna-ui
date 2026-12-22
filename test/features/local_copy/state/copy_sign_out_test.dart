import 'dart:async';
import 'dart:convert';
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
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/state/data_move_controller.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/data/sync_server_repository.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_sign_out.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';
import 'package:fortuna_ui/features/local_copy/state/held_sign_in.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_cycle.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:fortuna_ui/features/privacy/data/archive_saver.dart';
import 'package:fortuna_ui/features/privacy/data/personal_export_repository.dart';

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

/// A token the client can read, for [subject].
String _tokenFor(String subject) {
  String segment(Map<String, Object?> claims) =>
      base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');
  return '${segment({'alg': 'none'})}.'
      '${segment({'id': subject, 'role': 1, 'exp': 4102444800})}.signature';
}

/// A send that answers what the test queued, [CycleDone] otherwise; [onRun]
/// is what sending does to the core.
class _Cycle implements SyncCycle {
  final runs = <bool>[];
  final outcomes = <CycleOutcome>[];
  void Function()? onRun;

  @override
  Future<CycleOutcome> run({
    bool sendOnly = false,
    bool Function()? yieldTo,
  }) async {
    runs.add(sendOnly);
    onRun?.call();
    return outcomes.isEmpty ? const CycleDone() : outcomes.removeAt(0);
  }
}

/// The copy's access: opens at once, unless its key is lost.
class _Access extends LocalCopyAccess {
  int resets = 0;

  /// The lost key is back: the next open opens the copy (A74).
  bool keyBack = false;

  @override
  Future<void> open() async {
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

/// The core's replica routes; [onState] runs as each state is read.
class _Replica extends FakeReplica {
  _Replica(super.log);

  void Function(int reads)? onState;
  int _reads = 0;

  @override
  Future<Result<ReplicaState>> state() async {
    _reads++;
    onState?.call(_reads);
    return super.state();
  }
}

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

class _Keys implements DeviceKeyStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String key) async => value = key;

  @override
  Future<void> clear() async => value = null;
}

/// A token store whose clear fails, as UC-12 AF-04's does.
class _UnclearableTokens extends InMemoryTokenStore {
  @override
  Future<void> clear() async => throw StateError('cannot clear');
}

/// The core's personal-data export, behind the replica's `dio`.
class _ExportCore implements HttpClientAdapter {
  _ExportCore(this.log);

  final List<String> log;

  /// Runs as the archive is handed over.
  void Function()? onExport;

  /// The job fails instead.
  bool fails = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path.split('?').first;
    if (options.method == 'POST' && path.endsWith('/api/me/data-export')) {
      return _json({'jobId': 'job-1'});
    }
    if (options.method == 'GET' && path.endsWith('/api/me/data-export/job-1')) {
      log.add('export');
      onExport?.call();
      if (fails) {
        return _json({'status': 4, 'failureReason': 'The core failed.'});
      }
      return _json({
        'status': 3,
        'contentBase64': base64Encode([1, 2, 3]),
        'fileName': 'fortuna-personal-data.zip',
        'contentType': 'application/zip',
      });
    }
    return ResponseBody.fromString('{}', 404);
  }

  ResponseBody _json(Map<String, Object?> data) => ResponseBody.fromString(
    jsonEncode({'success': true, 'data': data, 'messages': [], 'errors': []}),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

class _Saver implements ArchiveSaver {
  _Saver(this.log);

  final List<String> log;

  /// The user closes the save dialog.
  bool closes = false;
  final saved = <PersonalArchive>[];

  @override
  Future<Result<String>> save(PersonalArchive archive) async {
    if (closes) {
      log.add('save closed');
      return const Failure(
        message: 'Nothing was saved.',
        kind: FailureKind.invalidInput,
      );
    }
    log.add('saved:${archive.fileName}');
    saved.add(archive);
    return Success('/downloads/${archive.fileName}');
  }
}

class _Rig {
  _Rig({
    SessionState? session,
    TokenStore? tokens,
    bool web = false,
    SyncStatus? syncStatus,
  }) : tokens = tokens ?? InMemoryTokenStore() {
    replica = _Replica(log);
    exportCore = _ExportCore(log);
    saver = _Saver(log);
    keys.value = 'k1';
    final dispatcher = _Dispatcher();
    final exportDio = Dio(BaseOptions(baseUrl: 'core://fortuna/'))
      ..httpClientAdapter = exportCore;
    container = ProviderContainer(
      overrides: [
        preferencesStoreProvider.overrideWithValue(preferences),
        tokenStoreProvider.overrideWithValue(this.tokens),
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
        sessionProvider.overrideWith(() => _Session(session ?? _session())),
        syncTimersProvider.overrideWithValue(timers),
        syncCycleProvider.overrideWithValue(cycle),
        localCopyAccessProvider.overrideWith(() => access),
        replicaRepositoryProvider.overrideWith((ref) => replica),
        replicaDioProvider.overrideWithValue(exportDio),
        deviceKeyStoreProvider.overrideWithValue(keys),
        archiveSaverProvider.overrideWithValue(saver),
        archiveSaveUnconfirmedProvider.overrideWithValue(web),
        dataMoveWaitProvider.overrideWithValue((_) async {}),
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 21, 9)),
        coreDispatcherProvider.overrideWith(
          (ref) =>
              ref.watch(instanceConfigProvider.select((i) => i.holdsLocalCopy))
              ? dispatcher
              : null,
        ),
        if (syncStatus != null)
          syncControllerProvider.overrideWith(() => FakeSync(syncStatus)),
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
      ..listen(sessionProvider, (_, next) {
        log.add(switch (next) {
          SignedOut() => 'signed out',
          SignedIn(:final subjectReference) => 'signed in:$subjectReference',
          _ => 'session:${next.runtimeType}',
        });
      })
      ..listen(copySignOutControllerProvider, (_, next) => states.add(next));
  }

  final log = <String>[];
  final preferences = InMemoryPreferencesStore();
  final TokenStore tokens;
  final timers = FakeSyncTimers();
  final cycle = _Cycle();
  final access = _Access();
  final keys = _Keys();
  late final _Replica replica;
  late final _ExportCore exportCore;
  late final _Saver saver;
  late final ProviderContainer container;
  final states = <CopySignOutState>[];

  /// The device as a complete copy leaves it, having chosen to keep one,
  /// with the copy's session open.
  Future<void> holdCopy({LocalCopyMarker marker = _marker}) async {
    await container.read(instanceConfigProvider.notifier).useLocalCopy(marker);
    await container
        .read(deviceModeProvider.notifier)
        .choose(DeviceMode.keepCopy);
    await tokens.write(_tokenFor(_subject));
    await container.read(localCopyAccessProvider.notifier).open();
    log.clear();
  }

  /// A write the core accepted from the screens: in the outbox, and
  /// signalled as the routing adapter signals it.
  void deviceWrite() {
    replica.write();
    container.read(localWriteSignalProvider.notifier).signal();
  }

  void conflict() {
    final entry = replica.write();
    replica.pending.remove(entry);
    replica.conflictList.add(
      FakeConflict(
        entry: entry,
        status: 409,
        code: null,
        message: 'refused',
        dependsOn: null,
      ),
    );
  }

  /// Another account's sign-in, held over the copy (UC-60 AF-04).
  void holdSignIn(String subject) => container
      .read(heldSignInProvider.notifier)
      .hold(HeldSignIn(token: _tokenFor(subject), subject: subject));

  CopySignOutController get controller =>
      container.read(copySignOutControllerProvider.notifier);

  CopySignOutState get state => container.read(copySignOutControllerProvider);

  SessionState get session => container.read(sessionProvider);

  InstanceConfig get instance => container.read(instanceConfigProvider);

  Future<DeviceMode> get deviceMode =>
      container.read(deviceModeProvider.future);

  /// The copy as it was: marker, key, nothing ended, the device's choice.
  Future<void> expectCopyKept() async {
    expect(instance.localCopy, _marker, reason: 'the marker is as it was');
    expect(keys.value, 'k1', reason: 'the device key is kept');
    expect(replica.ends, isEmpty, reason: 'nothing ended');
    expect(await deviceMode, DeviceMode.keepCopy);
  }

  /// The copy and its key gone, the device's choice kept (UC-60 step 2).
  Future<void> expectCopyErased() async {
    expect(replica.ends, [false]);
    expect(keys.value, isNull, reason: 'the device key is cleared');
    expect(instance.localCopy, isNull);
    expect(await deviceMode, DeviceMode.keepCopy, reason: 'deviceMode kept');
  }
}

/// The session the test sets; signing out works as the app's does.
class _Session extends SessionController {
  _Session(this.initial);

  final SessionState initial;

  @override
  SessionState build() => initial;
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('A copy whose key is lost (C2, A69)', () {
    test(
      'GivenKeyLost_WhenSignedOut_ThenDiscardOfferedAndStillSignedIn',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        rig.access.set(const CopyAccessKeyLost());

        await rig.controller.begin();

        expect(rig.state, isA<CopySignOutKeyLost>());
        expect(rig.session, isA<SignedIn>());
        expect(rig.container.read(instanceConfigProvider).localCopy, _marker);
      },
    );

    test('GivenKeyLost_WhenDiscarded_ThenMarkerKeyGoneAndSignedOut', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.set(const CopyAccessKeyLost());
      await rig.controller.begin();

      await rig.controller.discardLostAndSignOut();

      expect(rig.state, isA<CopySignOutIdle>());
      expect(rig.container.read(instanceConfigProvider).localCopy, isNull);
      expect(rig.keys.value, isNull);
      expect(rig.replica.ends, isEmpty);
      expect(rig.replica.forgets, 1);
      expect(rig.session, isA<SignedOut>());
    });

    test('GivenKeyLost_WhenTheKeyIsBackBeforeTheDiscard_ThenTheSignOut'
        'StartsOver (A74)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.set(const CopyAccessKeyLost());
      await rig.controller.begin();
      rig.access.keyBack = true;
      rig.deviceWrite();

      await rig.controller.discardLostAndSignOut();

      expect(rig.state, isA<CopySignOutAsk>(), reason: 'asked, as it opens');
      expect((rig.state as CopySignOutAsk).unsent, 1);
      expect(rig.replica.forgets, 0);
      expect(rig.container.read(instanceConfigProvider).localCopy, _marker);
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenKeyLost_WhenTheDiscardFails_ThenNotDiscardedAndStillKeyLost '
        '(A69)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.set(const CopyAccessKeyLost());
      await rig.controller.begin();
      rig.replica.forgetFailure = const Failure(
        message: 'This core is busy.',
        kind: FailureKind.conflict,
        code: 'core-not-empty',
      );

      await rig.controller.discardLostAndSignOut();

      expect(
        rig.state,
        isA<CopySignOutFailed>().having(
          (s) => s.reason,
          'reason',
          copyNotDiscarded,
        ),
      );
      expect(
        rig.container.read(localCopyAccessProvider),
        isA<CopyAccessKeyLost>(),
      );
      expect(rig.container.read(instanceConfigProvider).localCopy, _marker);
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenKeyLost_WhenAnotherTabTookTheCopyBeforeTheDiscard_ThenHeld'
        'ElsewhereSaidAndNothingTouched (A61, A69)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.set(const CopyAccessKeyLost());
      await rig.controller.begin();
      rig.access.set(const CopyAccessElsewhere());

      await rig.controller.discardLostAndSignOut();

      expect(
        rig.state,
        isA<CopySignOutFailed>().having(
          (s) => s.reason,
          'reason',
          copyHeldElsewhere,
        ),
      );
      expect(rig.replica.forgets, 0);
      expect(rig.container.read(instanceConfigProvider).localCopy, _marker);
      expect(rig.session, isA<SignedIn>());
    });
  });

  group('Signing out of a device holding a copy (UC-60)', () {
    test('GivenTheStopKeptWithTheCopy_WhenSignedOutWithNothingUnsent_Then'
        'TheMarkerGoesWithTheCopy (FR-SY-18)', () async {
      final rig = _Rig();
      await rig.holdCopy(
        marker: const LocalCopyMarker(
          address: _address,
          subject: _subject,
          accountErased: true,
        ),
      );

      await rig.controller.begin();

      await rig.expectCopyErased();
      expect(await rig.preferences.read(PreferenceKey.localCopy), isNull);
      expect(rig.session, isA<SignedOut>());
    });

    test('GivenNothingUnsent_WhenSignedOut_ThenCopyErasedSessionEnded'
        'DeviceModeKept (UC-60 main flow)', () async {
      final rig = _Rig();
      await rig.holdCopy();

      await rig.controller.begin();

      expect(rig.states.first, isA<CopySignOutWorking>());
      expect(rig.state, isA<CopySignOutIdle>());
      expect(rig.log, [
        'state',
        'marker:erase',
        'state',
        'end keep:false',
        'marker:none',
        'signed out',
      ], reason: 'erased first, then the session ended');
      await rig.expectCopyErased();
      expect(rig.session, isA<SignedOut>());
      expect(await rig.tokens.read(), isNull);
      expect(rig.access.resets, 1, reason: 'the hold is ended (A15)');
      expect(rig.cycle.runs, isEmpty, reason: 'nothing to send');
    });

    test('GivenUnsent_WhenSignedOut_ThenAskedWithCountConflictsIncluded '
        '(UC-60 AF-01)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig
        ..deviceWrite()
        ..deviceWrite()
        ..conflict();

      await rig.controller.begin();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.unsent, 3, reason: '2 pending and 1 conflict');
      expect(asked.canSend, isTrue);
      expect(asked.forAnotherSubject, isFalse);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test(
      'GivenOnline_WhenSendThem_ThenSentThenSignedOut (UC-60 AF-02)',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        rig.deviceWrite();
        await rig.controller.begin();
        rig.cycle.onRun = () {
          rig.log.add('sent');
          rig.replica.pending.clear();
        };

        await rig.controller.sendThem();

        expect(rig.cycle.runs, [true], reason: 'the outbox only (UC-58)');
        expect(rig.state, isA<CopySignOutIdle>());
        expect(rig.log, [
          'state',
          'sent',
          'marker:erase',
          'state',
          'end keep:false',
          'marker:none',
          'signed out',
        ]);
        await rig.expectCopyErased();
        expect(rig.session, isA<SignedOut>());
      },
    );

    test('GivenConflictsLeftAfterSending_WhenSendThem_ThenAskedAgain '
        '(UC-60 AF-02)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig
        ..deviceWrite()
        ..deviceWrite();
      await rig.controller.begin();
      rig.cycle.outcomes.add(const CycleDone(conflicts: 2));

      await rig.controller.sendThem();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.unsent, 2, reason: 'the conflicts left, offered again');
      expect(asked.canSend, isTrue);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenServerUnreachableWhileSending_WhenSendThem_ThenAskedAgain'
        'WithReason (UC-60 AF-02)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();
      rig.cycle.outcomes.add(
        const CycleStopped(SyncStop.unreachable, 'x', pending: 1),
      );

      await rig.controller.sendThem();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.unsent, 1);
      expect(asked.canSend, isFalse, reason: 'offline now');
      expect(asked.reason, sendingNeedsConnection);
      await rig.expectCopyKept();
    });

    test('GivenSyncHeld_WhenSendThem_ThenNotSentAskedAgain (UC-60 AF-02, '
        'A15)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();
      // Exclusive work that did not end its hold: nothing is sent.
      await rig.container
          .read(syncControllerProvider.notifier)
          .exclusive(() async {});

      await rig.controller.sendThem();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.unsent, 1);
      expect(asked.reason, turnOffNotSent);
      expect(rig.cycle.runs, isEmpty);
      await rig.expectCopyKept();
    });

    for (final (name, session, status) in [
      ('Offline', _session(), const SyncStatus(SyncPhase.offline, pending: 1)),
      (
        'PausedForPayment',
        _session(),
        const SyncStatus(SyncPhase.pausedPayment, pending: 1),
      ),
      (
        'PausedForSignIn',
        _session(),
        const SyncStatus(SyncPhase.pausedSignIn, pending: 1),
      ),
      (
        'AccountErased',
        _session(),
        const SyncStatus(SyncPhase.accountErased, pending: 1),
      ),
      (
        'SessionNotVerified',
        _session(server: ServerSession.unverified),
        const SyncStatus(SyncPhase.waiting, pending: 1),
      ),
      (
        'SessionEnded',
        _session(server: ServerSession.ended),
        const SyncStatus(SyncPhase.waiting, pending: 1),
      ),
    ]) {
      test('GivenOffline_WhenAsked_ThenSendThemDisabled ($name, '
          'UC-60 AF-01)', () async {
        final rig = _Rig(session: session, syncStatus: status);
        await rig.holdCopy();
        rig.deviceWrite();

        await rig.controller.begin();

        final asked = rig.state as CopySignOutAsk;
        expect(asked.canSend, isFalse);
        expect(asked.unsent, 1);

        await rig.controller.sendThem();
        expect(rig.cycle.runs, isEmpty, reason: 'nothing sent');
        expect(rig.state, asked);
      });
    }

    test('GivenOfflineNothingUnsent_WhenSignedOut_ThenErasedWithoutTheServer '
        '(UC-60 main flow)', () async {
      final rig = _Rig(session: _session(server: ServerSession.unverified));
      await rig.holdCopy();

      await rig.controller.begin();

      await rig.expectCopyErased();
      expect(rig.session, isA<SignedOut>());
    });

    test('GivenSave_WhenChosen_ThenCopyArchiveSavedThenErasedThenSignedOut '
        '(UC-60 AF-03)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig
        ..deviceWrite()
        ..conflict();
      await rig.controller.begin();

      await rig.controller.saveAndSignOut();

      expect(rig.state, isA<CopySignOutIdle>());
      expect(rig.log, [
        'state',
        'export',
        'saved:fortuna-this-device-copy-2026-12-21.zip',
        'marker:erase',
        'state',
        'end keep:false',
        'marker:none',
        'signed out',
      ]);
      expect(rig.saver.saved.single.bytes, [1, 2, 3], reason: 'the archive');
      await rig.expectCopyErased();
      expect(rig.session, isA<SignedOut>());
    });

    test(
      'GivenSaveDialogClosed_WhenSaving_ThenNothingChanged (UC-60 AF-03)',
      () async {
        final rig = _Rig();
        await rig.holdCopy();
        rig.deviceWrite();
        await rig.controller.begin();
        rig.saver.closes = true;

        await rig.controller.saveAndSignOut();

        final asked = rig.state as CopySignOutAsk;
        expect(asked.unsent, 1);
        expect(asked.reason, 'Nothing was saved.');
        await rig.expectCopyKept();
        expect(rig.session, isA<SignedIn>());
        expect(rig.log, isNot(contains('marker:erase')));
      },
    );

    test('GivenExportFails_WhenSaving_ThenNothingChangedWithReason '
        '(UC-60 AF-03)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();
      rig.exportCore.fails = true;

      await rig.controller.saveAndSignOut();

      expect((rig.state as CopySignOutAsk).reason, 'The core failed.');
      expect(rig.saver.saved, isEmpty);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenWebSaveConfirmed_WhenSaving_ThenErasedThenSignedOut '
        '(UC-60 AF-03)', () async {
      final rig = _Rig(web: true);
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();

      final saving = rig.controller.saveAndSignOut();
      await _settle();
      expect(
        (rig.state as CopySignOutConfirmSave).fileName,
        'fortuna-this-device-copy-2026-12-21.zip',
      );
      await rig.expectCopyKept();

      rig.controller.confirmSaved();
      await saving;

      await rig.expectCopyErased();
      expect(rig.session, isA<SignedOut>());
    });

    test('GivenWebSaveNotConfirmed_WhenSaving_ThenNothingChanged '
        '(UC-60 AF-03)', () async {
      final rig = _Rig(web: true);
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();

      final saving = rig.controller.saveAndSignOut();
      await _settle();
      rig.controller.declineSaved();
      await saving;

      expect(
        (rig.state as CopySignOutAsk).reason,
        'fortuna-this-device-copy-2026-12-21.zip was not saved.',
      );
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenEraseFails_WhenSigningOut_ThenStillSignedInWithReason '
        '(UC-60, BR-50)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.replica.endFailure = const Failure(
        message: 'The core could not end the copy.',
        kind: FailureKind.serverError,
      );

      await rig.controller.begin();

      expect(
        (rig.state as CopySignOutFailed).reason,
        'The core could not end the copy.',
      );
      expect(rig.session, isA<SignedIn>(), reason: 'a shared device (BR-50)');
      expect(await rig.tokens.read(), isNotNull);
      expect(rig.instance.localCopy, _marker);
      expect(rig.keys.value, 'k1');
      expect(await rig.deviceMode, DeviceMode.keepCopy);
      expect(rig.access.closing, isFalse, reason: 'the gate is open again');
    });

    test('GivenEraseOutcomeUnknown_WhenSigningOut_ThenStillSignedInWith'
        'TrueTextAndEndingErase (UC-60, BR-50, C1)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      // The core's answer to the end says nothing, and then it can't be
      // asked whether the copy is still there.
      rig.replica
        ..endFailure = const Failure(
          message: 'The core stopped.',
          kind: FailureKind.serverError,
        )
        ..onState = (_) {
          if (rig.log.contains('end refused')) rig.replica.reachable = false;
        };

      await rig.controller.begin();

      expect(
        rig.state,
        isA<CopySignOutFailed>().having(
          (s) => s.reason,
          'reason',
          eraseOutcomeUnknown,
        ),
      );
      expect(rig.session, isA<SignedIn>(), reason: 'BR-50');
      expect(
        rig.container.read(instanceConfigProvider).localCopy?.ending,
        LocalCopyEnding.erase,
        reason: 'the next start checks (A55)',
      );
      expect(rig.keys.value, 'k1');
    });

    test('GivenRequestInFlight_WhenSigningOut_ThenStillSignedInWithBusy'
        'Reason (UC-60, BR-50, A54)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.access.gatedRequestStarted();

      final signingOut = rig.controller.begin();
      await _settle();
      rig.timers.elapse(drainBound);
      await signingOut;

      expect((rig.state as CopySignOutFailed).reason, copyBusyNotErased);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenTokenCannotBeCleared_WhenSigningOut_ThenFailureShown '
        '(UC-60, UC-12 AF-04)', () async {
      final rig = _Rig(tokens: _UnclearableTokens());
      await rig.holdCopy();

      await rig.controller.begin();

      expect(
        (rig.state as CopySignOutFailed).reason,
        contains('could not be ended on this device'),
      );
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenAsked_WhenCancelled_ThenNothingChanged (UC-60 AF-01)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();

      rig.controller.cancel();

      expect(rig.state, isA<CopySignOutIdle>());
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });
  });

  group('Fix round 1', () {
    test('GivenAnotherTabHoldsTheCopy_WhenSignedOut_ThenElsewhereTextAnd'
        'SessionKept (UC-60, FR-SY-15, A61)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.container.read(copyHeldElsewhereProvider.notifier).report(true);

      await rig.controller.begin();

      expect((rig.state as CopySignOutFailed).reason, copyHeldElsewhere);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenSignInHeldWhileSigningOut_WhenAsked_ThenNoSendThem '
        '(UC-60 AF-04, FR-SE-36)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      // Another account's sign-in is held while the count is read, and the
      // notice asks too: the question is then the held sign-in's.
      rig.replica.onState = (reads) {
        if (reads != 1) return;
        rig.holdSignIn('other-subject');
        unawaited(rig.controller.begin());
      };

      await rig.controller.begin();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.forAnotherSubject, isTrue);
      expect(asked.canSend, isFalse);
    });

    test('GivenServerUnreachableNothingLeft_WhenSendThem_ThenSignedOut '
        '(UC-60 AF-02)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();
      rig.cycle.onRun = rig.replica.pending.clear;
      rig.cycle.outcomes.add(
        const CycleStopped(SyncStop.unreachable, 'x', pending: 0),
      );

      await rig.controller.sendThem();

      await rig.expectCopyErased();
      expect(rig.session, isA<SignedOut>());
    });

    test('GivenHeldTokenRefused_WhenSaved_ThenSignedOutWithReason '
        '(UC-60 AF-04)', () async {
      final rig = _Rig(session: _session(server: ServerSession.ended));
      await rig.holdCopy();
      rig.deviceWrite();
      rig.container
          .read(heldSignInProvider.notifier)
          .hold(const HeldSignIn(token: 'unreadable', subject: 'other'));
      await rig.controller.begin();

      await rig.controller.saveAndSignOut();

      await rig.expectCopyErased();
      expect((rig.session as SignedOut).reason, heldSignInNotGranted);
      expect(rig.state, isA<CopySignOutIdle>());
    });
  });

  group('No unseen loss (UC-60, A56)', () {
    test('GivenWriteBeforeTheErase_WhenNothingWasUnsent_ThenAskedAndCopyKept '
        '(UC-60 AF-01, A56)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      // The question found nothing; a write lands before the erase.
      rig.replica.onState = (reads) {
        if (reads == 1) scheduleMicrotask(rig.deviceWrite);
      };

      await rig.controller.begin();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.unsent, 1);
      expect(asked.reason, changedSinceAsked);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenWriteBetweenSendingAndTheErase_WhenSendThem_ThenAskedAgain'
        'AndCopyKept (UC-60 AF-02, A56)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();
      rig.cycle.onRun = () {
        rig.replica.pending.clear();
        // Made after the send read the outbox.
        rig.deviceWrite();
      };

      await rig.controller.sendThem();

      expect((rig.state as CopySignOutAsk).unsent, 1);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenWriteAfterTheExport_WhenSaving_ThenAskedAgainAndCopyKept '
        '(UC-60 AF-03, A56)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();
      rig.exportCore.onExport = () => scheduleMicrotask(rig.deviceWrite);

      await rig.controller.saveAndSignOut();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.unsent, 2, reason: 'the new count');
      expect(asked.reason, changedSinceAsked);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenChangeSentAndWriteMadeAfterTheExport_WhenSaving_ThenAsked'
        'Again (UC-60 AF-03, A56)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();
      // The count stays 1: one change reached the server, one was made. The
      // count can't tell; the writes the core accepted can.
      rig.exportCore.onExport = () => scheduleMicrotask(() {
        rig.replica.pending.removeAt(0);
        rig.deviceWrite();
      });

      await rig.controller.saveAndSignOut();

      expect((rig.state as CopySignOutAsk).unsent, 1);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenWriteInAnotherTab_WhenSaving_ThenAskedAgainByTheTail '
        '(UC-60 AF-03, A56, A57)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();
      // Another tab's write is never signalled here: one change reached the
      // server and one was made, the count stays 1, and only the outbox's
      // tail has moved.
      rig.exportCore.onExport = () => scheduleMicrotask(() {
        rig.replica.pending.removeAt(0);
        rig.replica.write();
      });

      await rig.controller.saveAndSignOut();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.unsent, 1);
      expect(asked.reason, changedSinceAsked);
      await rig.expectCopyKept();
      expect(rig.session, isA<SignedIn>());
    });

    test('GivenConfirmedLoss_WhenErased_ThenEndedDiscardingPending '
        '(UC-60 AF-03, A57)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      await rig.controller.begin();

      await rig.controller.saveAndSignOut();

      await rig.expectCopyErased();
      expect(rig.replica.ends, [false]);
      expect(rig.replica.discards, [true]);
    });

    test('GivenChangeSentAfterTheQuestion_WhenSaving_ThenErased '
        '(UC-60 AF-03, A56)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig
        ..deviceWrite()
        ..deviceWrite();
      await rig.controller.begin();
      // A cycle sent one meanwhile: fewer unsent is no loss.
      rig.exportCore.onExport = () => rig.replica.pending.removeAt(0);

      await rig.controller.saveAndSignOut();

      await rig.expectCopyErased();
      expect(rig.session, isA<SignedOut>());
    });
  });

  group('Another account signing in over the copy (UC-60 AF-04)', () {
    test(
      'GivenAnotherSubjectHeld_WhenAsked_ThenNoSendThem (UC-60 AF-04)',
      () async {
        final rig = _Rig(session: _session(server: ServerSession.ended));
        await rig.holdCopy();
        rig.deviceWrite();
        rig.holdSignIn('other-subject');

        await rig.controller.begin();

        final asked = rig.state as CopySignOutAsk;
        expect(asked.forAnotherSubject, isTrue);
        expect(asked.canSend, isFalse, reason: 'FR-SE-36');
        expect(asked.unsent, 1);
        await rig.controller.sendThem();
        expect(rig.cycle.runs, isEmpty);
        await rig.expectCopyKept();
      },
    );

    test('GivenAnotherSubjectHeldOnline_WhenAsked_ThenNoSendThem '
        '(UC-60 AF-04, FR-SE-36)', () async {
      final rig = _Rig();
      await rig.holdCopy();
      rig.deviceWrite();
      rig.holdSignIn('other-subject');

      await rig.controller.begin();

      expect((rig.state as CopySignOutAsk).canSend, isFalse);
    });

    test('GivenAnotherSubjectHeldNothingUnsent_WhenAsked_ThenAskedNot'
        'Erased (UC-60 AF-04)', () async {
      final rig = _Rig(session: _session(server: ServerSession.ended));
      await rig.holdCopy();
      rig.holdSignIn('other-subject');

      await rig.controller.begin();

      final asked = rig.state as CopySignOutAsk;
      expect(asked.unsent, 0);
      expect(asked.forAnotherSubject, isTrue);
      await rig.expectCopyKept();
    });

    test('GivenAnotherSubjectHeld_WhenSaved_ThenCopyErasedThenNewSubject'
        'Granted (UC-60 AF-04)', () async {
      final rig = _Rig(session: _session(server: ServerSession.ended));
      await rig.holdCopy();
      rig.deviceWrite();
      rig.holdSignIn('other-subject');
      await rig.controller.begin();

      await rig.controller.saveAndSignOut();

      expect(rig.log, [
        'state',
        'export',
        'saved:fortuna-this-device-copy-2026-12-21.zip',
        'marker:erase',
        'state',
        'end keep:false',
        'marker:none',
        'signed out',
        'signed in:other-subject',
      ]);
      await rig.expectCopyErased();
      expect(rig.container.read(heldSignInProvider), isNull);
      expect(await rig.tokens.read(), _tokenFor('other-subject'));
      expect(rig.state, isA<CopySignOutIdle>());
    });

    test('GivenAnotherSubjectHeldNothingUnsent_WhenSignedOut_ThenCopy'
        'ErasedThenNewSubjectGranted (UC-60 AF-04)', () async {
      final rig = _Rig(session: _session(server: ServerSession.ended));
      await rig.holdCopy();
      rig.holdSignIn('other-subject');
      await rig.controller.begin();

      await rig.controller.signOut();

      expect(rig.saver.saved, isEmpty, reason: 'nothing to save');
      await rig.expectCopyErased();
      expect((rig.session as SignedIn).subjectReference, 'other-subject');
      expect(rig.container.read(heldSignInProvider), isNull);
    });

    test('GivenAnotherSubjectHeld_WhenEraseFails_ThenTokenKeptAndReason '
        '(UC-60 AF-04, BR-50)', () async {
      final rig = _Rig(session: _session(server: ServerSession.ended));
      await rig.holdCopy();
      rig.deviceWrite();
      rig.holdSignIn('other-subject');
      await rig.controller.begin();
      rig.replica.endFailure = const Failure(
        message: 'The core could not end the copy.',
        kind: FailureKind.serverError,
      );

      await rig.controller.saveAndSignOut();

      expect(
        (rig.state as CopySignOutFailed).reason,
        'The core could not end the copy.',
      );
      expect(rig.container.read(heldSignInProvider), isNotNull);
      expect((rig.session as SignedIn).subjectReference, _subject);
      expect(rig.instance.localCopy, _marker);

      // Cancel is still there: the held sign-in goes, the copy stays.
      rig.controller.cancel();
      expect(rig.container.read(heldSignInProvider), isNull);
      expect(rig.state, isA<CopySignOutIdle>());
    });

    test('GivenAnotherSubjectHeld_WhenCancelled_ThenTokenDroppedCopyKept '
        '(UC-60 AF-04)', () async {
      final rig = _Rig(session: _session(server: ServerSession.ended));
      await rig.holdCopy();
      rig.deviceWrite();
      rig.holdSignIn('other-subject');
      await rig.controller.begin();

      rig.controller.cancel();

      expect(rig.container.read(heldSignInProvider), isNull);
      expect(rig.state, isA<CopySignOutIdle>());
      await rig.expectCopyKept();
      expect((rig.session as SignedIn).subjectReference, _subject);
    });
  });
}
