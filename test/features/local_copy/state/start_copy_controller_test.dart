import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/copy_transport.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/secure_storage_health.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/data/local_core_session.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';
import 'package:fortuna_ui/features/local_copy/state/eligibility.dart';
import 'package:fortuna_ui/features/local_copy/state/start_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_timers.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';

import '../../../support/api_stub.dart';
import '../../../support/fake_browser.dart';
import '../../billing/support/data_move_rig.dart';
import '../support/fake_sync_timers.dart';
import '../support/replica_rig.dart';

const _offer = ServerOffer(paymentsEnabled: true, plans: [], localCopies: true);

const _copyMarker = LocalCopyMarker(
  address: instanceAddress,
  subject: serverSubject,
);

String _envelope(Object? data, {List<String> errors = const []}) => jsonEncode({
  'success': errors.isEmpty,
  'data': data,
  'messages': const <String>[],
  'errors': errors,
});

CoreResponse _refused(int status, String code, String message) => CoreResponse(
  status: status,
  body: jsonEncode({
    'success': false,
    'data': {'code': code},
    'messages': const <String>[],
    'errors': [message],
  }),
);

/// The device key's storage, writing each change into the events.
class _Keys implements DeviceKeyStore {
  _Keys(this.events);

  final List<String> events;
  String? value;

  /// The secure storage fails the read, the write, or the clear.
  bool readFails = false;
  bool writeFails = false;
  bool clearFails = false;

  @override
  Future<String?> read() async {
    if (readFails) throw StateError('secure storage unreadable');
    return value;
  }

  @override
  Future<void> write(String key) async {
    if (writeFails) throw StateError('secure storage unwritable');
    events.add('key.write');
    value = key;
  }

  @override
  Future<void> clear() async {
    if (clearFails) throw StateError('secure storage unwritable');
    events.add('key.clear');
    value = null;
  }
}

/// A core as fortuna-core answers the routes a copy's start and refresh use,
/// writing each call into the events.
class _Core implements CoreDispatcher {
  _Core(this.events);

  final List<String> events;
  final calls = <(String, Map<String, Object?>)>[];

  /// Whether the core holds a local copy, so `replica/open` opens it.
  bool replica = false;

  /// What the reads of the start's job answer, in order; completed after.
  final polls = <CoreResponse>[];
  int starts = 0;

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    final request = jsonDecode(requestJson) as Map<String, Object?>;
    calls.add((symbol, request));
    events.add('core:$symbol');
    switch (symbol) {
      case 'fortuna_api_local_accounts_status_get':
        return CoreResponse(status: 200, body: _envelope({'exists': false}));
      case 'fortuna_replica_vacancy':
        return CoreResponse(
          status: 200,
          body: _envelope({'holds': replica ? 'replica' : null}),
        );
      case 'fortuna_replica_open':
        if (!replica) {
          return _refused(409, 'not-a-replica', 'No local copy here.');
        }
        return CoreResponse(
          status: 200,
          body: _envelope({
            'token': 'open-token',
            'expiresAt': '2026-12-20T11:00:00Z',
          }),
        );
      case 'fortuna_replica_start':
        starts++;
        return CoreResponse(
          status: 202,
          body: _envelope({'jobId': 'r$starts', 'token': 'start-$starts'}),
        );
      case 'fortuna_api_me_data_import_by_job_id_get':
        if (polls.isNotEmpty) return polls.removeAt(0);
        replica = true;
        return CoreResponse(
          status: 200,
          body: _envelope({'jobId': 'r$starts', 'status': 3, 'counts': {}}),
        );
    }
    return CoreResponse(status: 501, body: _envelope(null, errors: [symbol]));
  }

  /// The requests sent to [symbol], in order.
  List<Map<String, Object?>> sent(String symbol) => [
    for (final (called, request) in calls)
      if (called == symbol) request,
  ];

  @override
  Future<void> dispose() async {}
}

/// The server's personal-data export, reached only through the server's
/// `dio` ([serverDioProvider]).
class _Server {
  _Server(this.events);

  final List<String> events;
  bool fails = false;

  /// Called as the archive is downloaded.
  void Function()? onDownload;

  late final stub = ApiStub(_answer);

  ResponseBody _answer(RequestOptions request) {
    if (request.method == 'POST' && request.path == '/api/me/data-export') {
      events.add('serverDio:export');
      if (fails) return refusal(503, ['The server is unavailable.']);
      return json(
        202,
        envelope({'jobId': 'export-1', 'status': 1, 'progress': 0}),
      );
    }
    if (request.method == 'GET' &&
        request.path == '/api/me/data-export/export-1') {
      if (request.responseType == ResponseType.bytes) {
        events.add('serverDio:download');
        onDownload?.call();
        return ResponseBody.fromBytes(
          serverBytes,
          200,
          headers: {
            Headers.contentTypeHeader: ['application/zip'],
          },
        );
      }
      events.add('serverDio:read');
      return json(
        200,
        envelope({
          'jobId': 'export-1',
          'status': 3,
          'progress': 100,
          'fileName': 'fortuna-personal-data.zip',
          'contentType': 'application/zip',
        }),
      );
    }
    return refusal(404, ['Not found.']);
  }
}

/// The core behind a gated [CopyCoreAdapter]: holds each request until the
/// test releases it, then lands it (or fails it).
class _HeldCore implements HttpClientAdapter {
  _HeldCore({this.onLanded, this.fails = false});

  final void Function()? onLanded;
  final bool fails;
  final _release = Completer<void>();
  bool entered = false;

  void release() => _release.complete();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    entered = true;
    await _release.future;
    if (fails) throw StateError('the core went away');
    onLanded?.call();
    return json(201, envelope({'id': 't9'}));
  }

  @override
  void close({bool force = false}) {}
}

/// A `dio` whose requests reach [inner] through the copy's gate.
Dio _gatedDio(_Rig rig, HttpClientAdapter inner) =>
    Dio(BaseOptions(baseUrl: 'core://fortuna/'))
      ..httpClientAdapter = CopyCoreAdapter(
        inner,
        rig.container.read(localCopyAccessProvider.notifier),
      );

class _Rig {
  _Rig({
    bool realCoreSession = false,
    bool web = false,
    bool saveUnconfirmed = false,
    List<Override> overrides = const [],
  }) {
    // The fakes write into the data move rig's events, so they are made
    // after it; the overrides reach them lazily.
    data = DataMoveRig(
      realCoreSession: realCoreSession,
      libraryPath: '/opt/fortuna/libfortuna_core.so',
      dispatcherFactory: realCoreSession ? (_) => core : null,
      saveUnconfirmed: saveUnconfirmed,
      extraOverrides: [
        deviceKeyStoreProvider.overrideWith((ref) => keys),
        offerProvider.overrideWith((ref) async => offer),
        serverDioProvider.overrideWith((ref) => server.stub.dio),
        isWebProvider.overrideWithValue(web),
        storageSafetyProvider.overrideWithValue(storage),
        syncTimersProvider.overrideWithValue(timers),
        ...overrides,
      ],
    );
    addTearDown(data.container.dispose);
    keys = _Keys(events);
    core = _Core(events);
    server = _Server(events);
    replica = FakeReplica(events);
    data.copyCore = core;
    container
      ..listen(instanceConfigProvider.select((i) => i.localCopy), (_, next) {
        events.add(
          next == null ? 'marker:none' : 'marker:${next.ending?.name ?? 'set'}',
        );
      })
      ..listen(startCopyControllerProvider, (_, next) => states.add(next));
  }

  List<String> get events => data.events;
  late final DataMoveRig data;
  late final _Keys keys;
  late final _Core core;
  late final _Server server;
  late final FakeReplica replica;
  final storage = FakeBrowserStorage(grants: true);
  final timers = FakeSyncTimers();
  ServerOffer? offer = _offer;
  final states = <StartCopyState>[];

  ProviderContainer get container => data.container;

  StartCopyController get controller =>
      container.read(startCopyControllerProvider.notifier);

  StartCopyState get state => container.read(startCopyControllerProvider);

  InstanceConfig get instance => container.read(instanceConfigProvider);

  Future<DeviceMode> get deviceMode =>
      container.read(deviceModeProvider.future);

  /// The device as a complete copy leaves it: the marker, the key, the core
  /// holding the copy and its session open.
  Future<void> holdCopy() async {
    keys.value = 'k1';
    core.replica = true;
    await container
        .read(instanceConfigProvider.notifier)
        .useLocalCopy(_copyMarker);
    await container.read(localCopyAccessProvider.notifier).open();
    events.clear();
  }

  CopyAccessState get access => container.read(localCopyAccessProvider);
}

_Rig _rig({
  bool realCoreSession = false,
  bool web = false,
  bool saveUnconfirmed = false,
  List<Override> overrides = const [],
}) => _Rig(
  realCoreSession: realCoreSession,
  web: web,
  saveUnconfirmed: saveUnconfirmed,
  overrides: overrides,
);

/// The rig for a refresh: the copy's routes on [FakeReplica].
_Rig _refreshRig() {
  late final _Rig rig;
  rig = _rig(
    overrides: [replicaRepositoryProvider.overrideWith((ref) => rig.replica)],
  );
  return rig;
}

/// A write of the device's held as a conflict, for Redo.
void _conflict(FakeReplica replica) {
  final entry = replica.write();
  replica.pending.remove(entry);
  replica.conflictList.add(
    FakeConflict(
      entry: entry,
      status: 409,
      code: null,
      message: 'Refused.',
      dependsOn: null,
    ),
  );
}

Map<String, Object?> _startBody(_Core core) =>
    core.sent('fortuna_replica_start').single['body']! as Map<String, Object?>;

void main() {
  group('Starting a copy (UC-55)', () {
    test('GivenEmptyCore_WhenStarted_ThenKeyStoredBeforeStartAndMarkerAfter'
        'Completion (UC-55)', () async {
      final rig = _rig(realCoreSession: true);

      await rig.controller.start();

      expect(rig.state, isA<StartDone>());
      expect(
        rig.events.where(
          (e) =>
              e.startsWith('key.') ||
              e.startsWith('marker:') ||
              e.startsWith('serverDio:') ||
              e == 'core:fortuna_replica_start' ||
              e == 'core:fortuna_api_me_data_import_by_job_id_get',
        ),
        [
          'key.write',
          'serverDio:export',
          'serverDio:read',
          'serverDio:download',
          'core:fortuna_replica_start',
          'core:fortuna_api_me_data_import_by_job_id_get',
          'marker:set',
        ],
      );
      final body = _startBody(rig.core);
      expect(body['deviceKey'], rig.keys.value);
      expect(base64Decode(rig.keys.value!), hasLength(32));
      expect(body['serverAddress'], instanceAddress);
      expect(body['subject'], serverSubject);
      final archive = body['archive']! as Map;
      expect(base64Decode(archive['content']! as String), serverBytes);
      final poll = rig.core
          .sent('fortuna_api_me_data_import_by_job_id_get')
          .single;
      expect(poll['token'], 'start-1', reason: "the start's own session");
      expect(rig.instance.localCopy, _copyMarker);
      expect(await rig.deviceMode, DeviceMode.keepCopy);
      expect(
        rig.data.events.where((e) => e.startsWith('server.')),
        isEmpty,
        reason: "the app's own export repository is not asked",
      );
    });

    test(
      'GivenSettledData_WhenStarted_ThenPasswordThenErasedThenStarted',
      () async {
        final rig = _rig();
        await rig.data.settle(serverSubject);

        await rig.controller.start();

        expect(rig.state, isA<StartNeedsPassword>());
        expect((rig.state as StartNeedsPassword).saveFirst, isFalse);
        expect(rig.keys.value, isNull);

        await rig.controller.submitPassword(
          name: 'Ana',
          password: 'correct horse',
        );

        expect(rig.state, isA<StartDone>());
        expect(
          rig.events.where(
            (e) =>
                e.startsWith('core.') ||
                e.startsWith('save:') ||
                e == 'key.write',
          ),
          [
            'core.open',
            'core.vacancy',
            'core.unlock',
            'core.erase',
            'core.vacancy',
            'key.write',
            'core.replicaStart',
            'core.close',
          ],
        );
        expect(rig.instance.localCopy, _copyMarker);
      },
    );

    test('GivenUnsettledData_WhenStarted_ThenSavedSettledErasedThenStarted (AF-01)', () async {
      final rig = _rig();

      await rig.controller.start();
      expect((rig.state as StartNeedsPassword).saveFirst, isTrue);
      await rig.controller.submitPassword(
        name: 'Ana',
        password: 'correct horse',
      );

      expect(rig.state, isA<StartDone>());
      expect(
        rig.events.where(
          (e) =>
              e.startsWith('core.') ||
              e.startsWith('save:') ||
              e == 'key.write',
        ),
        [
          'core.open',
          'core.vacancy',
          'core.unlock',
          'core.export',
          'save:1',
          'core.erase',
          'core.vacancy',
          'key.write',
          'core.replicaStart',
          'core.close',
        ],
      );
      expect(await rig.data.settled, {serverSubject});
      expect(
        rig.states.whereType<StartWorking>().map((s) => s.step),
        contains(StartStep.savingDeviceData),
      );
    });

    test('GivenWebSave_WhenConfirmed_ThenSettledAndStarted', () async {
      final rig = _rig(saveUnconfirmed: true);

      await rig.controller.start();
      final submitted = rig.controller.submitPassword(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.data.until((_) => rig.state is StartConfirmSave);
      expect(rig.events, isNot(contains('core.erase')));
      rig.controller.confirmSaved();
      await submitted;

      expect(rig.state, isA<StartDone>());
      expect(await rig.data.settled, {serverSubject});
    });

    test(
      'GivenSaveCancelled_WhenStarted_ThenNothingChangedAndNoKey (AF-01)',
      () async {
        final rig = _rig();
        rig.data.saver.closes = true;

        await rig.controller.start();
        await rig.controller.submitPassword(
          name: 'Ana',
          password: 'correct horse',
        );

        expect(rig.state, isA<StartNothingChanged>());
        expect(rig.keys.value, isNull);
        expect(rig.events, isNot(contains('core.erase')));
        expect(rig.events, isNot(contains('key.write')));
        expect(rig.data.core.accountExists, isTrue);
        expect(rig.data.core.openSessions, 0);
        expect(await rig.data.settled, isEmpty);
        expect(rig.instance.localCopy, isNull);
      },
    );

    test(
      'GivenWrongPassword_WhenSubmitted_ThenAskedAgainWithCoreWords',
      () async {
        final rig = _rig();
        await rig.controller.start();

        await rig.controller.submitPassword(name: 'Ana', password: 'wrong');

        final asked = rig.state as StartNeedsPassword;
        expect(asked.error, coreWrongSecret);
        expect(asked.saveFirst, isTrue);
        await rig.controller.submitPassword(
          name: 'Ana',
          password: 'correct horse',
        );
        expect(rig.state, isA<StartDone>());
      },
    );

    test('GivenAccountChangedWhileTheCoreStarts_WhenStarted_ThenNoMarker'
        'CopyEndedAndKeyCleared (M4, BR-50)', () async {
      final rig = _rig();
      rig.data.core.accountExists = false;
      final hold = Completer<void>();
      rig.data.core.startHold = hold.future;

      final started = rig.controller.start();
      await rig.data.until((_) => rig.data.core.starts.isNotEmpty);
      rig.data.becomeSession(
        const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.connected,
          subjectReference: 'subject-2',
        ),
      );
      hold.complete();
      await started;

      // A52: the earlier account's outcome is not shown to this one.
      expect(rig.state, isA<StartIdle>());
      expect(rig.instance.localCopy, isNull);
      expect(rig.events, contains('core.replicaEnd'));
      expect(rig.data.core.copy, isNull);
      expect(rig.keys.value, isNull);
      expect(await rig.deviceMode, DeviceMode.serverOnly);
      expect(rig.data.core.openSessions, 0);
    });

    test(
      'GivenDownloadFails_WhenStarted_ThenServerOnlyAndKeyCleared (AF-02)',
      () async {
        final rig = _rig();
        rig.data.core.accountExists = false;
        rig.server.fails = true;

        await rig.controller.start();

        expect(rig.state, isA<StartFailed>());
        expect(
          (rig.state as StartFailed).failure.message,
          'The server is unavailable.',
        );
        expect(rig.events.where((e) => e.startsWith('key.')), [
          'key.write',
          'key.clear',
        ]);
        expect(rig.keys.value, isNull);
        expect(rig.data.core.starts, isEmpty);
        expect(rig.instance.localCopy, isNull);
        expect(await rig.deviceMode, DeviceMode.serverOnly);
        expect(rig.data.core.openSessions, 0);
      },
    );

    test(
      'GivenImportFails_WhenStarted_ThenServerOnlyKeyClearedAndStartableAgain '
      '(AF-02)',
      () async {
        final rig = _rig(realCoreSession: true);
        // A start that fails is undone with its job: its poll answers 404.
        rig.core.polls.add(
          CoreResponse(
            status: 404,
            body: _envelope(
              null,
              errors: ['The personal data archive import was not found.'],
            ),
          ),
        );

        await rig.controller.start();

        expect(rig.state, isA<StartFailed>());
        expect((rig.state as StartFailed).failure.code, importFailedCode);
        expect(rig.keys.value, isNull);
        expect(rig.instance.localCopy, isNull);
        expect(await rig.deviceMode, DeviceMode.serverOnly);
        final firstKey = _startBody(rig.core)['deviceKey']! as String;

        await rig.controller.start();

        expect(rig.state, isA<StartDone>());
        expect(rig.core.starts, 2);
        expect(rig.instance.localCopy, _copyMarker);
        // Each start asks the core what it holds; no key was left behind
        // to try, and no key is made up to ask with.
        expect(
          rig.core.sent('fortuna_replica_vacancy'),
          hasLength(2),
          reason: 'one question per start',
        );
        expect(rig.core.sent('fortuna_replica_open'), isEmpty);
        final second = rig.core.sent('fortuna_replica_start').last['body']!;
        expect((second as Map)['deviceKey'], isNot(firstKey));
      },
    );

    test(
      'GivenStartOutcomeUnknown_WhenStarted_ThenKeyKeptAndReported',
      () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..startResult = importOutcomeUnknown(
            'This device took more than 15 minutes to import your data.',
          );

        await rig.controller.start();

        final failed = rig.state as StartFailed;
        expect(failed.failure.code, importOutcomeUnknownCode);
        expect(rig.keys.value, isNotNull, reason: 'the copy may be there');
        expect(rig.events, isNot(contains('key.clear')));
        expect(rig.instance.localCopy, isNull);
        expect(rig.data.core.openSessions, 0);
      },
    );

    test('GivenKeyWithoutMarker_WhenStarted_ThenOpenedFirstAndClearedOnlyWhen'
        'NotAReplica', () async {
      final rig = _rig();
      rig.data.core.accountExists = false;
      rig.keys.value = 'left-over';

      await rig.controller.start();

      expect(rig.state, isA<StartDone>());
      expect(
        rig.events.where(
          (e) => e.startsWith('key.') || e.startsWith('core.replica'),
        ),
        ['core.replicaOpen', 'key.clear', 'key.write', 'core.replicaStart'],
      );
      expect(rig.keys.value, isNot('left-over'));

      // Any other answer says nothing of the copy: the key stays.
      final other = _rig();
      other.data.core
        ..accountExists = false
        ..openReplicaFailure = const Failure(
          message: 'The core could not be read.',
          kind: FailureKind.serverError,
        );
      other.keys.value = 'left-over';

      await other.controller.start();

      expect(other.state, isA<StartFailed>());
      expect(other.keys.value, 'left-over');
      expect(other.events, isNot(contains('key.clear')));
      expect(other.data.core.starts, isEmpty);
      expect(other.data.core.openSessions, 0);
    });

    group('What the core holds, asked before anything is downloaded', () {
      /// What a start that stopped before the download leaves: nothing
      /// downloaded, no key, no copy started, the core let go.
      void nothingDownloaded(_Rig rig) {
        expect(
          rig.events.where((e) => e.startsWith('serverDio:')),
          isEmpty,
          reason: 'a start that cannot finish downloads nothing',
        );
        expect(rig.data.core.starts, isEmpty);
        expect(rig.keys.value, isNull);
        expect(rig.events, isNot(contains('key.write')));
        expect(rig.instance.localCopy, isNull);
        expect(rig.data.core.openSessions, 0);
      }

      const lostCopy = ReplicaState(
        serverAddress: instanceAddress,
        subject: serverSubject,
        cursor: 'c1',
        pending: 0,
        conflicts: 0,
        missingAttachments: 0,
      );

      test('GivenVacantCore_WhenStarted_ThenVacancyAskedBeforeTheDownload'
          'AndNoKeyMadeUpToAsk', () async {
        final rig = _rig();
        rig.data.core.accountExists = false;

        await rig.controller.start();

        expect(rig.state, isA<StartDone>());
        final asked = rig.events.indexOf('core.vacancy');
        expect(asked, isNonNegative);
        expect(asked, lessThan(rig.events.indexOf('serverDio:export')));
        expect(rig.events, isNot(contains('core.replicaOpen')));
      });

      test('GivenKeptData_WhenStarted_ThenDeviceKeepsKeptDataNoDiscard'
          'OfferedAndNothingDownloaded', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.keptData;

        await rig.controller.start();

        expect(rig.state, const StartKeepsKeptData());
        expect(rig.states, isNot(contains(isA<StartBlockedByUnownedData>())));
        expect(rig.events, isNot(contains('core.forget')));
        expect(rig.data.core.holds, CoreVacancy.keptData);
        nothingDownloaded(rig);
      });

      test('GivenCopyThisDeviceHasNoKeyFor_WhenStarted_ThenBlockedByUnowned'
          'DataAndNothingDownloaded', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..copyKey = 'lost-key'
          ..copy = lostCopy;

        await rig.controller.start();

        expect(rig.state, const StartBlockedByUnownedData());
        expect(rig.events, isNot(contains('core.forget')));
        expect(rig.data.core.copy, isNotNull, reason: 'the user decides');
        nothingDownloaded(rig);
      });

      test('GivenLeftovers_WhenStarted_ThenBlockedByUnownedDataAndNothing'
          'Downloaded', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers;

        await rig.controller.start();

        expect(rig.state, const StartBlockedByUnownedData());
        expect(rig.data.core.holds, CoreVacancy.leftovers);
        nothingDownloaded(rig);
      });

      test('GivenBlockedByLeftovers_WhenDiscarded_ThenForgottenAndTheStart'
          'BeginsAgainFromTheVacancy', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers;
        await rig.controller.start();
        rig.events.clear();

        await rig.controller.discardUnownedData();

        expect(rig.state, isA<StartDone>());
        expect(rig.data.core.forgets, 1);
        expect(
          rig.events.where(
            (e) =>
                e == 'core.forget' ||
                e == 'core.vacancy' ||
                e == 'serverDio:export' ||
                e == 'core.replicaStart',
          ),
          [
            // Asked again first: what was found may be stale (I1).
            'core.vacancy',
            'core.forget',
            'core.vacancy',
            'serverDio:export',
            'core.replicaStart',
          ],
        );
        expect(rig.instance.localCopy, _copyMarker);
        expect(rig.data.core.openSessions, 0);
      });

      test('GivenBlockedByACopyWithoutItsKey_WhenDiscarded_ThenTheCopyIs'
          'ForgottenAndTheStartTakesOne', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..copyKey = 'lost-key'
          ..copy = lostCopy;
        await rig.controller.start();

        await rig.controller.discardUnownedData();

        expect(rig.state, isA<StartDone>());
        expect(rig.data.core.forgets, 1);
        expect(rig.data.core.starts, hasLength(1));
        expect(rig.data.core.copyKey, rig.keys.value);
      });

      test('GivenALeftOverKeyTheCopyRefuses_WhenStarted_ThenBlockedByUnowned'
          'DataNotAFailure', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..copyKey = 'lost-key'
          ..copy = lostCopy;
        rig.keys.value = 'left-over';

        await rig.controller.start();

        expect(rig.state, const StartBlockedByUnownedData());
        expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
        expect(rig.data.core.starts, isEmpty);

        await rig.controller.discardUnownedData();

        expect(rig.state, isA<StartDone>());
        expect(rig.keys.value, isNot('left-over'));
        expect(rig.data.core.copyKey, rig.keys.value);
      });

      test('GivenBlocked_WhenTheForgetIsRefused_ThenCopyNotDiscardedSaid'
          'AndOfferedAgain', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers
          ..forgetFailure = const Failure(
            message: 'An import is running.',
            kind: FailureKind.conflict,
            code: coreNotEmptyCode,
          );
        await rig.controller.start();

        await rig.controller.discardUnownedData();

        expect(rig.state, const StartBlockedByUnownedData(discardFailed: true));
        expect(rig.data.core.holds, CoreVacancy.leftovers);
        nothingDownloaded(rig);

        rig.data.core.forgetFailure = null;
        await rig.controller.discardUnownedData();

        expect(rig.state, isA<StartDone>());
      });

      test('GivenBlocked_WhenAnotherTabTookACopyMeanwhile_ThenAlreadyKept'
          'AndNothingForgotten (I1)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers;
        await rig.controller.start();
        // Another tab of this account discarded, then took a copy: its
        // marker is stored and its copy is in the core.
        rig.data.core
          ..holds = null
          ..copyKey = 'other-tab-key'
          ..copy = lostCopy;
        await rig.data.preferences.write(
          PreferenceKey.localCopy,
          jsonEncode(_copyMarker.toJson()),
        );
        rig.keys.value = 'other-tab-key';
        rig.events.clear();

        await rig.controller.discardUnownedData();

        expect(
          (rig.state as StartNothingChanged).reason,
          "This device already keeps a copy of someone's data.",
        );
        expect(rig.events, isNot(contains('core.forget')));
        expect(rig.data.core.copy, isNotNull, reason: 'the other tab keeps it');
        expect(rig.keys.value, 'other-tab-key');
      });

      test('GivenBlocked_WhenTheKeyHereNowOpensTheCopy_ThenItIsKeptAndNot'
          'Forgotten (I1)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..copyKey = 'lost-key'
          ..copy = lostCopy;
        await rig.controller.start();
        // The marker not written yet: the key is what tells.
        rig.keys.value = 'lost-key';

        await rig.controller.discardUnownedData();

        expect(rig.state, isA<StartDone>());
        expect(rig.events, isNot(contains('core.forget')));
        expect(rig.data.core.starts, isEmpty);
        expect(rig.instance.localCopy, _copyMarker);
      });

      test('GivenBlocked_WhenTheCoreNowKeepsKeptData_ThenNothingForgotten'
          '(I1)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers;
        await rig.controller.start();
        rig.data.core.holds = CoreVacancy.keptData;

        await rig.controller.discardUnownedData();

        expect(rig.state, const StartKeepsKeptData());
        expect(rig.events, isNot(contains('core.forget')));
      });

      test('GivenTheForgetFindsNothingToForget_WhenDiscarded_ThenTheStart'
          'GoesOnFromTheVacancy (M1)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers;
        await rig.controller.start();
        // Cleared underneath, after the discard's own question.
        rig.data.core
          ..vacancyAnswers.add(CoreVacancy.leftovers)
          ..holds = null
          ..forgetFailure = const Failure(
            message: 'This core holds no local copy.',
            kind: FailureKind.conflict,
            code: notAReplicaCode,
          );

        await rig.controller.discardUnownedData();

        expect(rig.state, isA<StartDone>());
        expect(rig.data.core.starts, hasLength(1));
      });

      test('GivenTheCoreCannotBeOpened_WhenDiscarded_ThenCopyNotDiscarded'
          'Said (M3)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers;
        await rig.controller.start();
        rig.data.core.openRefusal = const Failure(
          message: 'Fortuna is open in another tab.',
          kind: FailureKind.conflict,
          code: openElsewhereCode,
        );

        await rig.controller.discardUnownedData();

        expect(rig.state, const StartBlockedByUnownedData(discardFailed: true));
        expect(rig.events, isNot(contains('core.forget')));
      });

      test('GivenARefusedDiscardShown_WhenStartIfChosen_ThenItsMessage'
          'Stays (M3)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers
          ..forgetFailure = const Failure(
            message: 'Refused.',
            kind: FailureKind.conflict,
          );
        await rig.container
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.keepCopy);
        await rig.controller.start();
        await rig.controller.discardUnownedData();
        expect(rig.state, const StartBlockedByUnownedData(discardFailed: true));

        await rig.controller.startIfChosen();

        expect(rig.state, const StartBlockedByUnownedData(discardFailed: true));
      });

      test('GivenTheLocalAccountErased_WhenTheCoreStillHoldsLeftovers_Then'
          'BlockedAndNothingDownloaded (M2)', () async {
        final rig = _rig();
        await rig.data.settle(serverSubject);
        await rig.controller.start();
        expect(rig.state, isA<StartNeedsPassword>());
        rig.data.core.holds = CoreVacancy.leftovers;

        await rig.controller.submitPassword(
          name: 'Ana',
          password: 'correct horse',
        );

        expect(rig.state, const StartBlockedByUnownedData());
        expect(rig.events, contains('core.erase'));
        expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
        expect(rig.keys.value, isNull);
        expect(rig.data.core.openSessions, 0);
      });

      test('GivenKeptData_WhenUseThisDeviceOnly_ThenSignedOutInLocalMode'
          '(M4)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.keptData;
        await rig.controller.start();

        final entered = await rig.controller.useThisDeviceOnly();

        expect(entered, isTrue);
        expect(rig.container.read(sessionProvider), isA<SignedOut>());
        expect(rig.instance.mode, AppMode.local);
        expect(rig.state, isA<StartIdle>());
        expect(rig.data.core.openSessions, 0);
      });

      test('GivenTheSignOutFails_WhenUseThisDeviceOnly_ThenSaidAndStill'
          'ServerMode (M4)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.keptData;
        rig.data.signOutRefusal = const SignOutFailed('Not signed out.');
        await rig.controller.start();

        final entered = await rig.controller.useThisDeviceOnly();

        expect(entered, isFalse);
        expect(rig.state, const StartKeepsKeptData(error: 'Not signed out.'));
        expect(rig.instance.mode, isNot(AppMode.local));
      });

      test(
        'GivenNoKeptData_WhenUseThisDeviceOnly_ThenNothingChanges (M4)',
        () async {
          final rig = _rig();

          final entered = await rig.controller.useThisDeviceOnly();

          expect(entered, isFalse);
          expect(rig.container.read(sessionProvider), isA<SignedIn>());
          expect(rig.instance.mode, isNot(AppMode.local));
        },
      );

      test('GivenNotBlocked_WhenDiscardAsked_ThenNothingForgotten', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.keptData;
        await rig.controller.start();

        await rig.controller.discardUnownedData();

        expect(rig.events, isNot(contains('core.forget')));
        expect(rig.state, const StartKeepsKeptData());
      });

      test('GivenBlocked_WhenAnotherAccountSignsIn_ThenIdleAndNothing'
          'Forgotten (A52)', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..holds = CoreVacancy.leftovers;
        await rig.controller.start();

        rig.data.becomeSession(
          const SignedIn(
            role: Role.accountOwner,
            mode: AppMode.connected,
            subjectReference: 'another-subject',
          ),
        );
        await pumpEventQueue();
        await rig.controller.discardUnownedData();

        expect(rig.state, isA<StartIdle>());
        expect(rig.events, isNot(contains('core.forget')));
      });

      test('GivenAnImportRunning_WhenStarted_ThenTheCoreHoldsACopyAnd'
          'NothingDownloaded', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..vacancyFailure = const Failure(
            message: 'A start is under way.',
            kind: FailureKind.conflict,
            code: coreNotEmptyCode,
          );

        await rig.controller.start();

        final failed = (rig.state as StartFailed).failure;
        expect(failed.code, coreNotEmptyCode);
        expect(
          failed.message,
          "This device already keeps a copy of someone's data.",
        );
        nothingDownloaded(rig);
      });

      test('GivenTheCoreFilledAfterItsVacancy_WhenStarted_ThenTheCore'
          'RefusesAndTheKeyIsCleared', () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..vacancyAnswers.add(CoreVacancy.vacant)
          ..holds = CoreVacancy.leftovers;

        await rig.controller.start();

        expect((rig.state as StartFailed).failure.code, coreNotEmptyCode);
        expect(rig.data.core.copy, isNull);
        expect(rig.keys.value, isNull);
        expect(rig.events, contains('key.clear'));
      });

      test(
        'GivenLocalAccount_WhenStarted_ThenItsPasswordAskedAsBefore',
        () async {
          final rig = _rig();

          await rig.controller.start();

          expect(rig.state, const TypeMatcher<StartNeedsPassword>());
          expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
          expect(rig.events, isNot(contains('core.forget')));
        },
      );

      test('GivenThisDevicesOwnCopy_WhenStarted_ThenAlreadyKeptAndThe'
          'CoreNotAsked', () async {
        final rig = _rig();
        await rig.holdCopy();

        await rig.controller.start();

        expect(
          (rig.state as StartNothingChanged).reason,
          "This device already keeps a copy of someone's data.",
        );
        expect(rig.data.core.opens, 0);
        expect(rig.events, isNot(contains('core.vacancy')));
      });
    });

    test(
      'GivenStartCompletedButMarkerMissing_WhenStarted_ThenCopyKept',
      () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..copyKey = 'k1'
          ..copy = const ReplicaState(
            serverAddress: instanceAddress,
            subject: serverSubject,
            cursor: 'c1',
            pending: 0,
            conflicts: 0,
            missingAttachments: 0,
          );
        rig.keys.value = 'k1';

        await rig.controller.start();

        expect(rig.state, isA<StartDone>());
        expect(rig.keys.value, 'k1');
        expect(rig.data.core.starts, isEmpty);
        expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
        expect(rig.instance.localCopy, _copyMarker);
        expect(await rig.deviceMode, DeviceMode.keepCopy);
        expect(rig.data.core.openSessions, 0);
      },
    );

    test(
      'GivenLeftOverCopyOfAnotherAccount_WhenStarted_ThenNothingMarked',
      () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..copyKey = 'k1'
          ..copy = const ReplicaState(
            serverAddress: instanceAddress,
            subject: 'someone-else',
            cursor: 'c1',
            pending: 0,
            conflicts: 0,
            missingAttachments: 0,
          );
        rig.keys.value = 'k1';

        await rig.controller.start();

        expect(rig.state, isA<StartFailed>());
        expect(rig.instance.localCopy, isNull);
        expect(rig.keys.value, 'k1');
        expect(rig.data.core.starts, isEmpty);
      },
    );

    test(
      'GivenWeb_WhenStarted_ThenStorageAskedBeforeAnyAwaitAndAnswerShown',
      () async {
        final rig = _rig(web: true);
        rig.data.core.accountExists = false;

        final started = rig.controller.start();
        // Within the user's gesture: before the first await.
        expect(rig.storage.requested, 1);
        await started;

        expect(rig.state, isA<StartDone>());
        expect(
          rig.states.whereType<StartWorking>().map((s) => s.storagePersistent),
          contains(isTrue),
        );
      },
    );

    test('GivenNotEligible_WhenStarted_ThenNothingTouched (AF-03)', () async {
      final rig = _rig();
      rig.offer = const ServerOffer(paymentsEnabled: true, plans: []);

      await rig.controller.start();

      expect(rig.state, isA<StartNothingChanged>());
      expect(rig.data.core.opens, 0);
      expect(rig.keys.value, isNull);
      expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
      expect(rig.instance.localCopy, isNull);
    });

    test(
      'GivenOtherTabHoldsCore_WhenStarted_ThenOpenElsewhereReason (AF-04)',
      () async {
        final rig = _rig();
        rig.data.core.openRefusal = const Failure(
          message: 'Fortuna is open in another tab.',
          kind: FailureKind.conflict,
          code: openElsewhereCode,
        );

        await rig.controller.start();

        final failed = rig.state as StartFailed;
        expect(failed.failure.code, openElsewhereCode);
        expect(failed.failure.message, 'Fortuna is open in another tab.');
        expect(rig.keys.value, isNull);
        expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
      },
    );

    test('GivenLeftOverCopyStillBeingMade_WhenStarted_ThenKeyKeptAndOutcome'
        'Unknown', () async {
      final rig = _rig();
      rig.data.core
        ..accountExists = false
        ..copyKey = 'k1'
        ..copy = const ReplicaState(
          serverAddress: instanceAddress,
          subject: serverSubject,
          cursor: '',
          pending: 0,
          conflicts: 0,
          missingAttachments: 0,
          ready: false,
        );
      rig.keys.value = 'k1';

      await rig.controller.start();

      final failed = rig.state as StartFailed;
      expect(failed.failure.code, importOutcomeUnknownCode);
      expect(failed.failure.message, copyStartNotFinished);
      expect(rig.keys.value, 'k1');
      expect(rig.instance.localCopy, isNull, reason: 'not adopted');
      expect(rig.data.core.starts, isEmpty);
      expect(rig.data.core.openSessions, 0);
    });

    test(
      'GivenPasswordAsked_WhenSessionChanges_ThenCancelledAndCoreLetGo',
      () async {
        final rig = _rig();
        await rig.controller.start();
        expect(rig.state, isA<StartNeedsPassword>());
        expect(rig.data.core.openSessions, 1);

        rig.data.becomeSession(const SignedOut());
        await pumpEventQueue();

        expect(rig.state, isA<StartIdle>());
        expect(rig.data.core.openSessions, 0);
        await rig.controller.submitPassword(
          name: 'Ana',
          password: 'correct horse',
        );
        expect(rig.events, isNot(contains('core.erase')));
      },
    );

    test('GivenWebSaveAwaitingConfirmation_WhenSessionChanges_ThenNothing'
        'ChangedNotShownToTheNewSessionAndCoreLetGo (A52)', () async {
      final rig = _rig(saveUnconfirmed: true);
      await rig.controller.start();
      final submitted = rig.controller.submitPassword(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.data.until((_) => rig.state is StartConfirmSave);

      rig.data.becomeSession(const SignedOut());
      await submitted;

      expect(rig.state, isA<StartIdle>());
      expect(rig.events, isNot(contains('core.erase')));
      expect(rig.keys.value, isNull);
      expect(await rig.data.settled, isEmpty);
      expect(rig.data.core.openSessions, 0);
    });

    test('GivenNeedsPassword_WhenCancelled_ThenIdleAndSessionClosed', () async {
      final rig = _rig();
      await rig.controller.start();

      rig.controller.cancel();
      await pumpEventQueue();

      expect(rig.state, isA<StartIdle>());
      expect(rig.data.core.openSessions, 0);
      expect(rig.keys.value, isNull);
    });

    test('GivenPasswordAsked_WhenLeftWhileWaiting_ThenIdleAndCoreLetGo '
        '(A9)', () async {
      final rig = _rig();
      await rig.controller.start();
      expect(rig.data.core.openSessions, 1);

      rig.controller.leaveIfWaiting();
      await pumpEventQueue();

      expect(rig.state, isA<StartIdle>());
      expect(rig.data.core.openSessions, 0);
    });

    test('GivenWebSaveAsked_WhenLeftWhileWaiting_ThenNothingChanged '
        '(UC-55 AF-01)', () async {
      final rig = _rig(saveUnconfirmed: true);
      await rig.controller.start();
      final submitted = rig.controller.submitPassword(
        name: 'Ana',
        password: 'correct horse',
      );
      await rig.data.until((_) => rig.state is StartConfirmSave);

      rig.controller.leaveIfWaiting();
      await submitted;

      expect(rig.state, isA<StartNothingChanged>());
      expect(rig.events, isNot(contains('core.erase')));
      expect(rig.data.core.openSessions, 0);
    });

    test(
      'GivenOutcomeShown_WhenLeftWhileWaiting_ThenOutcomeKept (UC-55)',
      () async {
        final rig = _rig();
        rig.data.core.openRefusal = const Failure(
          message: 'Fortuna is open in another tab.',
          kind: FailureKind.conflict,
          code: openElsewhereCode,
        );
        await rig.controller.start();

        rig.controller.leaveIfWaiting();
        await pumpEventQueue();

        expect(rig.state, isA<StartFailed>());
      },
    );

    Future<_Rig> failedStart() async {
      final rig = _rig();
      rig.data.core.openRefusal = const Failure(
        message: 'Fortuna is open in another tab.',
        kind: FailureKind.conflict,
        code: openElsewhereCode,
      );
      await rig.controller.start();
      expect(rig.state, isA<StartFailed>());
      return rig;
    }

    test('GivenOutcomeShown_WhenAnotherAccountSignsIn_ThenIdle (A52, UC-60 '
        'AF-05)', () async {
      final rig = await failedStart();

      rig.data.becomeSession(
        const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.connected,
          subjectReference: 'another-subject',
        ),
      );
      await pumpEventQueue();

      expect(rig.state, isA<StartIdle>());
    });

    test('GivenOutcomeShown_WhenSignedOut_ThenIdle (A52)', () async {
      final rig = await failedStart();

      rig.data.becomeSession(const SignedOut());
      await pumpEventQueue();

      expect(rig.state, isA<StartIdle>());
    });

    test('GivenAnotherAccountSignsInDuringTheDownload_WhenTheStartStops_Then'
        'ItsOutcomeIsNotShownToThem (A52)', () async {
      final rig = _rig();
      rig.data.core.accountExists = false;
      rig.server.onDownload = () => rig.data.becomeSession(
        const SignedIn(
          role: Role.accountOwner,
          mode: AppMode.connected,
          subjectReference: 'another-subject',
        ),
      );

      await rig.controller.start();

      expect(rig.state, isA<StartIdle>());
      expect(rig.keys.value, isNull);
      expect(rig.instance.localCopy, isNull);
    });

    test(
      'GivenOutcomeShown_WhenTheSameSessionStays_ThenOutcomeKept (A52)',
      () async {
        final rig = await failedStart();

        rig.data.becomeSession(
          serverSession.copyWith(server: ServerSession.unverified),
        );
        await pumpEventQueue();

        expect(rig.state, isA<StartFailed>());
      },
    );

    test('GivenOutcomeShown_WhenCancelled_ThenDismissedToIdle', () async {
      final rig = _rig();
      rig.data.core.openRefusal = const Failure(
        message: 'Fortuna is open in another tab.',
        kind: FailureKind.conflict,
        code: openElsewhereCode,
      );
      await rig.controller.start();
      expect(rig.state, isA<StartFailed>());

      rig.controller.cancel();

      expect(rig.state, isA<StartIdle>());
    });
  });

  group('Who may keep a copy (FR-SY-01)', () {
    Future<bool> eligible(_Rig rig) =>
        rig.container.read(localCopyEligibilityProvider.future);

    test('GivenSubscriberOnOfferingInstance_WhenRead_ThenEligible', () async {
      expect(await eligible(_rig()), isTrue);
    });

    test('GivenPaymentsOff_WhenRead_ThenEligibleWithoutSubscription', () async {
      final rig = _rig();
      rig.offer = const ServerOffer(
        paymentsEnabled: false,
        plans: [],
        localCopies: true,
      );
      rig.data.billing.status = const Failure(
        message: 'x',
        kind: FailureKind.notFound,
      );

      expect(await eligible(rig), isTrue);
    });

    test('GivenSubscriptionUnreadable_WhenRead_ThenUnknownNotIneligible '
        '(UC-55 AF-03)', () async {
      final rig = _rig();
      rig.data.billing.status = const Failure(
        message: 'The server could not be reached.',
        kind: FailureKind.unreachable,
      );

      await expectLater(
        eligible(rig),
        throwsA(isA<LocalCopyEligibilityUnknown>()),
      );
    });

    test('GivenOfferUnreadable_WhenRead_ThenUnknownNotIneligible (UC-55 '
        'AF-03)', () async {
      final rig = _rig()..offer = null;

      await expectLater(
        eligible(rig),
        throwsA(isA<LocalCopyEligibilityUnknown>()),
      );
    });

    test('GivenEligibilityUnknown_WhenStarted_ThenNotOfferedAndNothing'
        'Touched (UC-55 AF-03)', () async {
      final rig = _rig()..offer = null;

      await rig.controller.start();

      expect(rig.state, isA<StartNothingChanged>());
      expect(rig.keys.value, isNull);
      expect(rig.data.core.openSessions, 0);
    });

    test('GivenSubscriptionNotAdmitting_WhenRead_ThenNotEligible', () async {
      final rig = _rig();
      rig.data.billing.status = const Success(
        SubscriptionStatus(
          admitsServer: false,
          holdsData: false,
          cancelsAtPeriodEnd: false,
          connections: 0,
          attachmentBytes: 0,
        ),
      );

      expect(await eligible(rig), isFalse);
    });
  });

  group('Taking a fresh copy (contract section 4)', () {
    test('GivenCursorExpired_WhenRefreshed_ThenArchiveDownloadedBeforeEndThen'
        'StartedAndReopened', () async {
      final rig = _refreshRig();
      await rig.holdCopy();

      final refreshed = await rig.controller.refresh();

      expect(refreshed, isA<Success<void>>());
      expect(rig.events, [
        'state',
        'serverDio:export',
        'serverDio:read',
        'serverDio:download',
        'marker:refresh',
        'state',
        'end keep:false',
        'core:fortuna_replica_start',
        'core:fortuna_api_me_data_import_by_job_id_get',
        'core:fortuna_replica_open',
        'marker:set',
      ]);
      expect(rig.replica.ends, [false]);
      expect(rig.replica.discards, [
        false,
      ], reason: 'a fresh copy never discards');
      final body = _startBody(rig.core);
      expect(body['deviceKey'], 'k1', reason: 'the key the copy has');
      expect(body['serverAddress'], instanceAddress);
      expect(body['subject'], serverSubject);
      final archive = body['archive']! as Map;
      expect(base64Decode(archive['content']! as String), serverBytes);
      final poll = rig.core
          .sent('fortuna_api_me_data_import_by_job_id_get')
          .single;
      expect(poll['token'], 'start-1');
      expect(rig.access, isA<CopyAccessOpen>());
      expect(rig.instance.localCopy, _copyMarker);
      expect(
        rig.data.events.where((e) => e.startsWith('server.')),
        isEmpty,
        reason: 'the export reaches the server, never the copy',
      );
    });

    test(
      'GivenRefresh_WhenStartedAndPolled_ThenNotThroughReplicaDio (A1)',
      () async {
        final copyRoutes = ApiStub((request) {
          if (request.path == '/api/replica') {
            return json(
              200,
              envelope({
                'serverAddress': instanceAddress,
                'subject': serverSubject,
                'cursor': 'c1',
                'pending': 0,
                'conflicts': 0,
                'missingAttachments': 0,
                'toRefresh': const <String>[],
              }),
            );
          }
          return json(200, envelope(null));
        });
        final rig = _rig(
          overrides: [replicaDioProvider.overrideWithValue(copyRoutes.dio)],
        );
        await rig.holdCopy();

        final refreshed = await rig.controller.refresh();

        expect(refreshed, isA<Success<void>>());
        expect(
          [for (final r in copyRoutes.requests) '${r.method} ${r.path}'],
          ['GET /api/replica', 'GET /api/replica', 'POST /api/replica/end'],
        );
        expect(rig.core.sent('fortuna_replica_start'), hasLength(1));
        expect(
          rig.core.sent('fortuna_api_me_data_import_by_job_id_get'),
          hasLength(1),
        );
      },
    );

    test('GivenWriteBetweenCycleAndRefresh_WhenRefreshed_ThenNothingEndedAnd'
        'EntryStillPending', () async {
      final rig = _refreshRig();
      await rig.holdCopy();
      rig.server.onDownload = () => rig.replica.write();

      final refreshed = await rig.controller.refresh();

      expect((refreshed as Failure<void>).code, 'outbox-not-empty');
      expect(rig.replica.ends, isEmpty);
      expect(rig.replica.pending, hasLength(1));
      expect(rig.core.sent('fortuna_replica_start'), isEmpty);
      expect(rig.access, isA<CopyAccessOpen>());
      expect(rig.instance.localCopy, _copyMarker);
    });

    test('GivenWriteAfterTheLastCheck_WhenRefreshed_ThenNothingEndedAndEntry'
        'StillPending (A43)', () async {
      final rig = _refreshRig();
      await rig.holdCopy();
      // A write the core takes while the refresh marks the copy: the gate
      // closes only at beginRefresh, so it must be checked for after it.
      rig.container.listen(
        instanceConfigProvider.select((i) => i.localCopy?.ending),
        (_, ending) {
          if (ending == LocalCopyEnding.refresh &&
              !rig.container
                  .read(localCopyAccessProvider.notifier)
                  .refreshing) {
            rig.replica.write();
          }
        },
      );

      final refreshed = await rig.controller.refresh();

      expect((refreshed as Failure<void>).code, 'outbox-not-empty');
      expect(rig.replica.ends, isEmpty, reason: 'nothing erased');
      expect(rig.replica.pending, hasLength(1));
      expect(rig.core.sent('fortuna_replica_start'), isEmpty);
      expect(rig.access, isA<CopyAccessOpen>(), reason: 'reopened');
      expect(rig.instance.localCopy, _copyMarker, reason: 'ending cleared');
    });

    test('GivenGatedWriteInFlight_WhenRefreshed_ThenWaitsForItThenOutboxNot'
        'Empty (A43a)', () async {
      final rig = _refreshRig();
      await rig.holdCopy();
      final core = _HeldCore(onLanded: () => rig.replica.write());
      final write = _gatedDio(
        rig,
        core,
      ).post<Object?>('/api/transactions', data: {'amount': '1.00'});
      await pumpEventQueue();
      expect(core.entered, isTrue, reason: 'past the gate, in flight');

      final refreshing = rig.controller.refresh();
      await pumpEventQueue();
      expect(
        rig.container.read(localCopyAccessProvider.notifier).refreshing,
        isTrue,
      );
      expect(
        rig.events.where((e) => e == 'state'),
        hasLength(1),
        reason: 'the second check waits for the write in flight',
      );

      core.release();
      final refreshed = await refreshing;
      await write;

      expect((refreshed as Failure<void>).code, 'outbox-not-empty');
      expect(rig.replica.ends, isEmpty, reason: 'nothing erased');
      expect(rig.replica.pending, hasLength(1));
      expect(rig.access, isA<CopyAccessOpen>());
      expect(rig.instance.localCopy, _copyMarker);
    });

    test('GivenGatedRequestHeldPastTheBound_WhenRefreshed_ThenCopyBusyNothing'
        'EndedAndReopened (A45)', () async {
      final rig = _refreshRig();
      await rig.holdCopy();
      final core = _HeldCore(onLanded: () => rig.replica.write());
      final write = _gatedDio(
        rig,
        core,
      ).post<Object?>('/api/transactions', data: {'amount': '1.00'});
      await pumpEventQueue();
      expect(core.entered, isTrue, reason: 'past the gate, in flight');

      final refreshing = rig.controller.refresh();
      await pumpEventQueue();
      expect(rig.timers.pendingAfters, [refreshDrainBound]);
      rig.timers.elapse(refreshDrainBound - const Duration(milliseconds: 1));
      await pumpEventQueue();
      expect(
        rig.container.read(localCopyAccessProvider.notifier).refreshing,
        isTrue,
        reason: 'still waiting within the bound',
      );
      rig.timers.elapse(const Duration(milliseconds: 1));
      final refreshed = await refreshing;

      expect((refreshed as Failure<void>).message, copyBusyTryAgain);
      expect(rig.replica.ends, isEmpty, reason: 'end never called');
      expect(
        rig.events.where((e) => e == 'state'),
        hasLength(1),
        reason: 'the second check is never reached',
      );
      expect(rig.core.sent('fortuna_replica_start'), isEmpty);
      expect(rig.access, isA<CopyAccessOpen>(), reason: 'reopened');
      expect(rig.instance.localCopy, _copyMarker, reason: 'ending cleared');

      core.release();
      await write;
      expect(rig.replica.pending, hasLength(1), reason: 'the write kept');
    });

    test('GivenGatedRequestDrainedInTime_WhenRefreshed_ThenBoundCancelled '
        '(A45)', () async {
      final rig = _refreshRig();
      await rig.holdCopy();

      final refreshed = await rig.controller.refresh();

      expect(refreshed, isA<Success<void>>());
      expect(rig.timers.pendingAfters, isEmpty, reason: 'nothing left timed');
    });

    test(
      'GivenGatedRequestsFinished_WhenRefreshed_ThenNothingToWaitFor (A43a)',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        final done = _HeldCore()..release();
        await _gatedDio(rig, done).get<Object?>('/api/tags');
        final failing = _HeldCore(fails: true)..release();
        await expectLater(
          _gatedDio(rig, failing).get<Object?>('/api/tags'),
          throwsA(isA<DioException>()),
        );

        final refreshed = await rig.controller.refresh();

        expect(refreshed, isA<Success<void>>());
        expect(rig.replica.ends, [false]);
      },
    );

    test('GivenConflicts_WhenRefreshed_ThenConflictsUnresolvedAndNothing'
        'Touched (A44)', () async {
      final rig = _refreshRig();
      await rig.holdCopy();
      _conflict(rig.replica);

      final refreshed = await rig.controller.refresh();

      expect((refreshed as Failure<void>).code, 'conflicts-unresolved');
      expect(refreshed.message, resolveConflictsToCatchUp);
      expect(rig.events, ['state']);
      expect(rig.replica.ends, isEmpty);
      expect(rig.replica.conflictList, hasLength(1));
    });

    test(
      'GivenConflictDuringDownload_WhenRefreshed_ThenNothingEnded (A44)',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.server.onDownload = () => _conflict(rig.replica);

        final refreshed = await rig.controller.refresh();

        expect((refreshed as Failure<void>).code, 'conflicts-unresolved');
        expect(rig.replica.ends, isEmpty);
        expect(rig.replica.conflictList, hasLength(1));
        expect(rig.access, isA<CopyAccessOpen>());
        expect(rig.instance.localCopy, _copyMarker);
      },
    );

    test(
      'GivenSessionEndsAfterTheLastCheck_WhenRefreshed_ThenNothingEnded',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.container.listen(
          instanceConfigProvider.select((i) => i.localCopy?.ending),
          (_, ending) {
            if (ending == LocalCopyEnding.refresh) {
              rig.data.becomeSession(
                serverSession.copyWith(server: ServerSession.ended),
              );
            }
          },
        );

        final refreshed = await rig.controller.refresh();

        expect((refreshed as Failure<void>).message, freshCopyNeedsSignIn);
        expect(rig.replica.ends, isEmpty);
        expect(rig.access, isA<CopyAccessOpen>());
        expect(rig.instance.localCopy, _copyMarker);
      },
    );

    test('GivenWriteAfterTheStateRead_WhenEndRefused_ThenOutboxNotEmptyAnd'
        'CopyKept (A57)', () async {
      final rig = _refreshRig();
      await rig.holdCopy();
      // The core's guard: a write landed after the state said empty.
      rig.replica.endFailure = const Failure(
        message: 'Pending changes.',
        kind: FailureKind.conflict,
        code: 'outbox-not-empty',
      );

      final refreshed = await rig.controller.refresh();

      expect((refreshed as Failure<void>).code, 'outbox-not-empty');
      expect(rig.replica.ends, isEmpty);
      expect(rig.core.sent('fortuna_replica_start'), isEmpty);
      expect(rig.access, isA<CopyAccessOpen>());
    });

    test(
      'GivenEndFails_WhenRefreshed_ThenCopyReopenedAndEndingCleared',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.replica.endFailure = const Failure(
          message: 'The core could not end the copy.',
          kind: FailureKind.serverError,
        );

        final refreshed = await rig.controller.refresh();

        expect((refreshed as Failure<void>).message, freshCopyNotTaken);
        expect(rig.core.sent('fortuna_replica_start'), isEmpty);
        expect(rig.access, isA<CopyAccessOpen>());
        expect(rig.instance.localCopy, _copyMarker);
        expect(rig.keys.value, 'k1');
      },
    );

    test('GivenFreshStartOutcomeUnknownAndCopyNotReady_WhenRefreshed_Then'
        'EndingKeptAndReported', () async {
      final rig = _refreshRig();
      await rig.holdCopy();
      rig.core.polls.add(const CoreResponse(status: 200, body: '{nope'));
      rig.replica.ready = false;

      final refreshed = await rig.controller.refresh();

      expect((refreshed as Failure<void>).code, importOutcomeUnknownCode);
      expect(refreshed.message, startsWith(freshCopyOutcomeUnknown));
      expect(refreshed.message, isNot(contains('safe on the server')));
      expect(
        rig.instance.localCopy,
        _copyMarker.withEnding(LocalCopyEnding.refresh),
      );
      expect(rig.keys.value, 'k1');
    });

    test(
      'GivenFreshStartOutcomeUnknownButCopyReady_WhenRefreshed_ThenDone',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.core.polls.add(const CoreResponse(status: 200, body: '{nope'));

        final refreshed = await rig.controller.refresh();

        expect(refreshed, isA<Success<void>>());
        expect(rig.instance.localCopy, _copyMarker);
      },
    );

    test(
      'GivenSessionNotVerified_WhenRefreshed_ThenNothingTouched (FR-SE-36)',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.data.becomeSession(
          serverSession.copyWith(server: ServerSession.unverified),
        );

        final refreshed = await rig.controller.refresh();

        expect((refreshed as Failure<void>).message, freshCopyNeedsSignIn);
        expect(rig.events.where((e) => !e.startsWith('signedIn:')), isEmpty);
        expect(rig.instance.localCopy, _copyMarker);
      },
    );

    test(
      'GivenAnotherAccountSignedIn_WhenRefreshed_ThenNothingTouched (BR-49)',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.data.becomeSession(
          const SignedIn(
            role: Role.accountOwner,
            mode: AppMode.connected,
            subjectReference: 'someone-else',
          ),
        );

        final refreshed = await rig.controller.refresh();

        expect((refreshed as Failure<void>).message, freshCopyNeedsSignIn);
        expect(rig.events.where((e) => !e.startsWith('signedIn:')), isEmpty);
      },
    );

    test(
      'GivenSessionEndsDuringDownload_WhenRefreshed_ThenNothingEnded',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.server.onDownload = () => rig.data.becomeSession(
          serverSession.copyWith(server: ServerSession.ended),
        );

        final refreshed = await rig.controller.refresh();

        expect((refreshed as Failure<void>).message, freshCopyNeedsSignIn);
        expect(rig.replica.ends, isEmpty);
        expect(rig.access, isA<CopyAccessOpen>());
        expect(rig.instance.localCopy, _copyMarker);
      },
    );

    test(
      'GivenPendingEntries_WhenRefreshed_ThenOutboxNotEmptyAndNothingAsked',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.replica.write();

        final refreshed = await rig.controller.refresh();

        expect((refreshed as Failure<void>).code, 'outbox-not-empty');
        expect(rig.events, ['state']);
      },
    );

    test('GivenDownloadFails_WhenRefreshed_ThenOldCopyIntact', () async {
      final rig = _refreshRig();
      await rig.holdCopy();
      rig.replica.records['t1'] = upsert('t1', 3);
      rig.server.fails = true;

      final refreshed = await rig.controller.refresh();

      expect(refreshed, isA<Failure<void>>());
      expect(rig.replica.ends, isEmpty);
      expect(rig.replica.records.keys, ['t1']);
      expect(rig.replica.pending, isEmpty);
      expect(rig.access, isA<CopyAccessOpen>());
      expect((rig.access as CopyAccessOpen).token, 'open-token');
      expect(rig.instance.localCopy, _copyMarker);
      expect(rig.core.sent('fortuna_replica_start'), isEmpty);
    });

    test(
      'GivenFreshStartFails_WhenRefreshed_ThenMarkedRefreshAndReported (A8a)',
      () async {
        final rig = _refreshRig();
        await rig.holdCopy();
        rig.core.replica = false;
        rig.core.polls.add(
          CoreResponse(
            status: 404,
            body: _envelope(
              null,
              errors: ['The personal data archive import was not found.'],
            ),
          ),
        );

        final refreshed = await rig.controller.refresh();

        expect((refreshed as Failure<void>).code, importFailedCode);
        expect(refreshed.message, startsWith(freshCopyFailed));
        expect(
          rig.instance.localCopy,
          _copyMarker.withEnding(LocalCopyEnding.refresh),
          reason: 'the copy is gone; the marker says how',
        );
        expect(rig.keys.value, 'k1');
        expect(rig.access, isA<CopyAccessNotAReplica>());
      },
    );
  });

  group('After the secure storage was reset in this run (A74)', () {
    _Rig resetRig() => _rig(
      overrides: [
        secureStorageHealthProvider.overrideWithValue(
          SecureStorageHealth()..markReset(),
        ),
      ],
    );

    test('GivenTheStorageResetInThisRun_WhenStarted_ThenRefusedBeforeThe'
        'VacancyOrAnyDownload', () async {
      final rig = resetRig();
      rig.data.core.accountExists = false;

      await rig.controller.start();

      expect(
        rig.state,
        isA<StartNothingChanged>().having(
          (s) => s.reason,
          'reason',
          startBlockedAfterStorageReset,
        ),
      );
      expect(rig.events, isNot(contains('core.vacancy')));
      expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
      expect(rig.events.where((e) => e.startsWith('key.')), isEmpty);
      expect(rig.data.core.opens, 0);
      expect(rig.data.core.starts, isEmpty);
      expect(rig.instance.localCopy, isNull);
    });

    test('GivenTheStorageResetInThisRun_WhenTheDeviceKeepsACopyByChoice_Then'
        'TheAutomaticStartIsRefusedToo', () async {
      final rig = resetRig();
      rig.data.core.accountExists = false;
      await rig.container
          .read(deviceModeProvider.notifier)
          .choose(DeviceMode.keepCopy);

      await rig.controller.startIfChosen();

      expect(
        rig.state,
        isA<StartNothingChanged>().having(
          (s) => s.reason,
          'reason',
          startBlockedAfterStorageReset,
        ),
      );
      expect(rig.events, isNot(contains('core.vacancy')));
      expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
      expect(rig.data.core.starts, isEmpty);
    });

    test('GivenTheStorageResetInThisRun_WhenStarted_ThenTheSessionAndTheMode'
        'AreUnaffected', () async {
      final rig = resetRig();
      rig.data.core.accountExists = false;
      final session = rig.container.read(sessionProvider);
      final mode = rig.instance.mode;

      await rig.controller.start();

      expect(rig.container.read(sessionProvider), session);
      expect(rig.instance.mode, mode);
    });

    test('GivenALocalAccountAskedFor_WhenTheStorageIsResetBeforeThePassword_'
        'ThenTheStartIsRefusedBeforeTheUnlock', () async {
      final health = SecureStorageHealth();
      final rig = _rig(
        overrides: [secureStorageHealthProvider.overrideWithValue(health)],
      );
      await rig.data.settle(serverSubject);
      await rig.controller.start();
      expect(rig.state, isA<StartNeedsPassword>());
      health.markReset();

      await rig.controller.submitPassword(
        name: 'Ana',
        password: 'correct horse',
      );

      expect(
        (rig.state as StartNothingChanged).reason,
        startBlockedAfterStorageReset,
      );
      expect(rig.events, isNot(contains('core.unlock')));
      expect(rig.events, isNot(contains('core.erase')));
      expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
      expect(rig.keys.value, isNull);
      expect(rig.data.core.openSessions, 0);
    });

    test('GivenBlockedByLeftovers_WhenTheStorageIsResetBeforeTheDiscard_Then'
        'NothingIsForgotten', () async {
      final health = SecureStorageHealth();
      final rig = _rig(
        overrides: [secureStorageHealthProvider.overrideWithValue(health)],
      );
      rig.data.core
        ..accountExists = false
        ..holds = CoreVacancy.leftovers;
      await rig.controller.start();
      expect(rig.state, const StartBlockedByUnownedData());
      rig.events.clear();
      health.markReset();

      await rig.controller.discardUnownedData();

      expect(
        (rig.state as StartNothingChanged).reason,
        startBlockedAfterStorageReset,
      );
      expect(rig.data.core.forgets, 0);
      expect(rig.events, isNot(contains('core.vacancy')));
      expect(rig.events, isNot(contains('core.forget')));
      expect(rig.data.core.holds, CoreVacancy.leftovers);
    });

    test('GivenTheStorageResetWhileTheVacancyIsAsked_WhenTheCopyWouldBe'
        'Taken_ThenNoKeyIsWrittenAndNothingDownloaded', () async {
      final rig = _rig(
        overrides: [
          secureStorageHealthProvider.overrideWithValue(_ResetAfterFirstLook()),
        ],
      );
      rig.data.core.accountExists = false;

      await rig.controller.start();

      expect(rig.events, contains('core.vacancy'));
      expect(
        (rig.state as StartNothingChanged).reason,
        startBlockedAfterStorageReset,
      );
      expect(rig.events.where((e) => e.startsWith('key.')), isEmpty);
      expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
      expect(rig.data.core.starts, isEmpty);
      expect(rig.data.core.openSessions, 0);
    });

    test(
      'GivenNoReset_WhenStarted_ThenTheVacancyIsAskedAndTheCopyTaken',
      () async {
        final rig = _rig(
          realCoreSession: true,
          overrides: [
            secureStorageHealthProvider.overrideWithValue(
              SecureStorageHealth(),
            ),
          ],
        );

        await rig.controller.start();

        expect(rig.state, isA<StartDone>());
        expect(rig.core.sent('fortuna_replica_vacancy'), hasLength(1));
      },
    );
  });

  group('Secure storage that cannot be used in this run (UC-11 AF-04)', () {
    _Rig unusableRig() => _rig(
      overrides: [
        secureStorageHealthProvider.overrideWithValue(
          SecureStorageHealth()..markUnusable(),
        ),
      ],
    );

    test('GivenUnusableStorage_WhenStarted_ThenRefusedBeforeTheCoreOrAny'
        'Download', () async {
      final rig = unusableRig();
      rig.data.core.accountExists = false;

      await rig.controller.start();

      expect(
        (rig.state as StartNothingChanged).reason,
        startBlockedAfterStorageReset,
      );
      expect(rig.data.core.opens, 0);
      expect(rig.events, isNot(contains('core.vacancy')));
      expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
      expect(rig.events.where((e) => e.startsWith('key.')), isEmpty);
    });

    test('GivenUnusableStorage_WhenTheDeviceKeepsACopyByChoice_ThenThe'
        'AutomaticStartIsRefused', () async {
      final rig = unusableRig();
      rig.data.core.accountExists = false;
      await rig.container
          .read(deviceModeProvider.notifier)
          .choose(DeviceMode.keepCopy);

      await rig.controller.startIfChosen();

      expect(
        (rig.state as StartNothingChanged).reason,
        startBlockedAfterStorageReset,
      );
      expect(rig.events, isNot(contains('core.vacancy')));
      expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
      expect(rig.data.core.starts, isEmpty);
    });

    for (final (what, fail) in [
      ('Read', (_Keys keys) => keys.readFails = true),
      ('Write', (_Keys keys) => keys.writeFails = true),
    ]) {
      test('GivenADeviceKeyStoreWhose${what}Throws_WhenStarted_ThenTheStart'
          'FailsAndCanBeTriedAgain', () async {
        final rig = _rig();
        rig.data.core.accountExists = false;
        fail(rig.keys);

        await rig.controller.start();

        expect(rig.state, isA<StartFailed>());
        expect(
          (rig.state as StartFailed).failure.message,
          startBlockedAfterStorageReset,
        );
        expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
        expect(rig.data.core.starts, isEmpty);
        expect(rig.data.core.openSessions, 0, reason: 'the session closed');

        // Not left busy: once the storage works, the next start goes on.
        rig.keys
          ..readFails = false
          ..writeFails = false;
        await rig.controller.start();
        expect(rig.state, isA<StartDone>());
      });
    }

    test('GivenADeviceKeyStoreWhoseClearThrows_WhenTheDownloadFails_Then'
        'TheFailureIsShownAndTheStartCanBeTriedAgain', () async {
      final rig = _rig();
      rig.data.core.accountExists = false;
      rig.server.fails = true;
      rig.keys.clearFails = true;

      await rig.controller.start();

      expect(rig.state, isA<StartFailed>());
      expect(rig.data.core.starts, isEmpty);
      expect(rig.data.core.openSessions, 0, reason: 'the session closed');

      rig.server.fails = false;
      rig.keys.clearFails = false;
      await rig.controller.start();
      expect(rig.state, isA<StartDone>());
    });
  });

  group('Starting where the device keeps a copy (UC-60 AF-05)', () {
    test(
      'GivenKeepCopyAndEmptyCore_WhenSignedInEligible_ThenStartedAutomatically '
      '(UC-60 AF-05)',
      () async {
        final rig = _rig();
        rig.data.core.accountExists = false;
        await rig.container
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.keepCopy);

        await rig.controller.startIfChosen();

        expect(rig.state, isA<StartDone>());
        expect(rig.data.core.starts, hasLength(1));
        expect(rig.instance.localCopy, _copyMarker);
      },
    );

    test('GivenUnseenFailureOfTheAutomaticStart_WhenStartIfChosenAgain_Then'
        'NextAttemptRuns (A52, UC-60 AF-05)', () async {
      final rig = _rig();
      rig.data.core.accountExists = false;
      await rig.container
          .read(deviceModeProvider.notifier)
          .choose(DeviceMode.keepCopy);
      rig.server.fails = true;
      await rig.controller.startIfChosen();
      expect(rig.state, isA<StartFailed>());

      rig.server.fails = false;
      await rig.controller.startIfChosen();

      expect(rig.state, isA<StartDone>());
      expect(rig.instance.localCopy, _copyMarker);
    });

    test(
      'GivenKeepCopyAndCoreHoldsData_WhenSignedIn_ThenNotStarted (UC-60 AF-05)',
      () async {
        final rig = _rig();
        await rig.container
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.keepCopy);

        await rig.controller.startIfChosen();

        expect(rig.state, isA<StartIdle>());
        expect(rig.data.core.starts, isEmpty);
        expect(rig.keys.value, isNull);
        expect(rig.data.core.openSessions, 0);
      },
    );

    group('on a core holding what no start takes (M5)', () {
      Future<_Rig> chosen(void Function(FakeCore core) holding) async {
        final rig = _rig();
        rig.data.core.accountExists = false;
        holding(rig.data.core);
        await rig.container
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.keepCopy);
        await rig.controller.startIfChosen();
        expect(rig.events.where((e) => e.startsWith('serverDio:')), isEmpty);
        expect(rig.data.core.starts, isEmpty);
        expect(rig.keys.value, isNull);
        expect(rig.events, isNot(contains('core.forget')));
        expect(rig.data.core.openSessions, 0);
        return rig;
      }

      test('GivenKeptData_WhenStartIfChosen_ThenKeptDataSaidAndNothing'
          'Downloaded', () async {
        final rig = await chosen((core) => core.holds = CoreVacancy.keptData);

        expect(rig.state, const StartKeepsKeptData());
      });

      test('GivenLeftovers_WhenStartIfChosen_ThenBlockedAndNothing'
          'Downloaded', () async {
        final rig = await chosen((core) => core.holds = CoreVacancy.leftovers);

        expect(rig.state, const StartBlockedByUnownedData());
      });

      test('GivenACopyWithoutItsKey_WhenStartIfChosen_ThenBlockedAndNothing'
          'Downloaded', () async {
        final rig = await chosen(
          (core) => core
            ..copyKey = 'lost-key'
            ..copy = const ReplicaState(
              serverAddress: instanceAddress,
              subject: serverSubject,
              cursor: 'c1',
              pending: 0,
              conflicts: 0,
              missingAttachments: 0,
            ),
        );

        expect(rig.state, const StartBlockedByUnownedData());
      });

      // F5: what only the user's action changes is not re-run by the
      // automatic start's backoff (A71): the core isn't even opened.
      for (final (what, StartCopyState shown) in [
        ('KeptData', const StartKeepsKeptData()),
        ('UnownedData', const StartBlockedByUnownedData()),
      ]) {
        test(
          'Given${what}Shown_WhenStartIfChosenAgain_ThenNothingRuns',
          () async {
            final rig = await chosen(
              (core) => core.holds = shown is StartKeepsKeptData
                  ? CoreVacancy.keptData
                  : CoreVacancy.leftovers,
            );
            expect(rig.state, shown);
            final opens = rig.data.core.opens;

            await rig.controller.startIfChosen();

            expect(rig.state, shown);
            expect(rig.data.core.opens, opens, reason: 'the core not opened');
            expect(rig.data.core.starts, isEmpty);
          },
        );
      }
    });

    test(
      'GivenTwoCallsAtOnce_WhenStartIfChosen_ThenOneCheckAndOneStart',
      () async {
        final rig = _rig();
        rig.data.core
          ..accountExists = false
          ..oneSessionAtATime = true;
        await rig.container
            .read(deviceModeProvider.notifier)
            .choose(DeviceMode.keepCopy);

        await Future.wait([
          rig.controller.startIfChosen(),
          rig.controller.startIfChosen(),
        ]);

        expect(rig.state, isA<StartDone>());
        expect(rig.data.core.opens, 2, reason: 'one check, one start');
        expect(rig.events, isNot(contains('core.open refused')));
        expect(rig.data.core.starts, hasLength(1));
      },
    );

    test('GivenServerOnly_WhenSignedIn_ThenNotStarted', () async {
      final rig = _rig();
      rig.data.core.accountExists = false;

      await rig.controller.startIfChosen();

      expect(rig.state, isA<StartIdle>());
      expect(rig.data.core.opens, 0);
    });
  });
}

/// Healthy when a start first looks, reset by the time it would write the
/// key: a reset in the middle of the start.
class _ResetAfterFirstLook extends SecureStorageHealth {
  int _looks = 0;

  @override
  bool get resetThisRun => ++_looks > 1;
}
