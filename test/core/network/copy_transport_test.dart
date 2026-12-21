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
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';

const _address = 'https://fortuna.example';
const _key = 'a2V5LWtleS1rZXk=';
const _serverToken = 'server-token';

String _envelope(Object? data, {List<String> errors = const []}) => jsonEncode({
  'success': errors.isEmpty,
  'data': data,
  'messages': const <String>[],
  'errors': errors,
});

CoreResponse _opened(String token, DateTime expiresAt) => CoreResponse(
  status: 200,
  body: _envelope({'token': token, 'expiresAt': expiresAt.toIso8601String()}),
);

CoreResponse _ok([Object? data]) =>
    CoreResponse(status: 200, body: _envelope(data));

CoreResponse _refused(int status, {String? code, String message = 'no'}) =>
    CoreResponse(
      status: status,
      body: _envelope(code == null ? null : {'code': code}, errors: [message]),
    );

/// A core that answers by symbol, in order, and remembers each call.
class _Core implements CoreDispatcher {
  final calls = <(String, Map<String, Object?>)>[];
  final answers = <String, List<CoreResponse>>{};
  Object? throwing;

  List<String> get symbols => [for (final (s, _) in calls) s];

  List<String> tokensOf(String symbol) => [
    for (final (s, request) in calls)
      if (s == symbol) request['token']! as String,
  ];

  @override
  Future<CoreResponse> initialize(String requestJson) async => _ok();

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    calls.add((symbol, jsonDecode(requestJson) as Map<String, Object?>));
    final failure = throwing;
    if (failure != null) throw failure;
    final queue = answers[symbol];
    if (queue == null || queue.isEmpty) return _ok();
    return queue.length == 1 ? queue.first : queue.removeAt(0);
  }

  @override
  Future<void> dispose() async {}
}

/// The server leg: remembers the requests it was sent.
class _Server implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final authorizations = <Object?>[];
  int status = 200;
  String body = '{"success":true,"data":null,"messages":[],"errors":[]}';
  DioException? failure;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    authorizations.add(options.headers['Authorization']);
    final error = failure;
    if (error != null) throw error;
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Spy extends SessionController {
  int rejected = 0;

  @override
  Future<void> rejectedByApi({String? reason}) async => rejected++;
}

class _Rig {
  _Rig() {
    keys.write(_key);
    tokens.write(_serverToken);
    container = ProviderContainer(
      overrides: [
        deviceKeyStoreProvider.overrideWithValue(keys),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        tokenStoreProvider.overrideWithValue(tokens),
        clockProvider.overrideWithValue(() => now),
        coreDispatcherProvider.overrideWith(
          (ref) => ref.watch(copyHeldElsewhereProvider) ? null : core,
        ),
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
        copyServerAdapterProvider.overrideWithValue(server),
        serverSessionVerifiedProvider.overrideWith((ref) => verified),
        sessionProvider.overrideWith(() => spy),
      ],
    );
  }

  final keys = InMemoryDeviceKeyStore();
  final tokens = InMemoryTokenStore();
  final core = _Core();
  final server = _Server();
  final spy = _Spy();
  DateTime now = DateTime.utc(2026, 12, 21, 10);
  bool verified = true;
  late final ProviderContainer container;

  Dio get dio => container.read(dioProvider);

  LocalCopyAccess get access =>
      container.read(localCopyAccessProvider.notifier);

  /// Holds the copy and opens it with [token].
  Future<void> hold({String token = 'core-1'}) async {
    await container
        .read(instanceConfigProvider.notifier)
        .useLocalCopy(const LocalCopyMarker(address: _address, subject: 's1'));
    core.answers['fortuna_replica_open'] = [
      _opened(token, now.add(const Duration(hours: 1))),
    ];
    await access.open();
  }

  int get localWrites => container.read(localWriteSignalProvider);
}

void main() {
  late _Rig rig;

  Future<_Rig> start({String token = 'core-1'}) async {
    rig = _Rig();
    addTearDown(rig.container.dispose);
    await rig.hold(token: token);
    return rig;
  }

  group('isReplicaServerOnly', () {
    test('GivenEachContractServerOnlyRoute_WhenAsked_ThenTrue', () {
      for (final (method, path) in const [
        ('POST', '/api/imports/excel'),
        ('GET', '/api/imports/abc'),
        ('POST', '/api/import-jobs/j1/retry'),
        ('GET', '/api/import-jobs'),
        ('GET', '/api/import-jobs/j1'),
        ('POST', '/api/transactions/9b1/reconcile'),
        ('POST', '/api/exchange-rates'),
        ('POST', '/api/me/data-import'),
        ('POST', '/api/me/erasure'),
        ('POST', '/api/local-accounts'),
        ('GET', '/api/local-accounts'),
        ('GET', '/api/me/data-import/job-1'),
        ('POST', '/api/exchange-rates?x=1'),
        ('POST', '/api/exchange-rates/'),
        ('POST', '//api/me/erasure'),
        ('GET', '/api//import-jobs'),
      ]) {
        expect(
          isReplicaServerOnly(method, path),
          isTrue,
          reason: '$method $path',
        );
      }
    });

    test('GivenCoreRoutes_WhenAsked_ThenFalse', () {
      for (final (method, path) in const [
        ('GET', '/api/exchange-rates'),
        ('POST', '/api/exchange-rates/convert'),
        ('GET', '/api/transactions/9b1'),
        ('POST', '/api/transactions'),
        ('GET', '/api/transactions/9b1/reconcile'),
        ('GET', '/api/me/data-export'),
        ('POST', '/api/me/data-export'),
        ('GET', '/api/replica/outbox'),
      ]) {
        expect(
          isReplicaServerOnly(method, path),
          isFalse,
          reason: '$method $path',
        );
      }
    });
  });

  group('routing in a copy', () {
    test(
      'GivenACopy_WhenItsMarkerIsRewritten_ThenTheClientIsKept (M1)',
      () async {
        await start();
        final before = rig.dio;

        await rig.container
            .read(instanceConfigProvider.notifier)
            .markLocalCopyEnding(LocalCopyEnding.keep);

        expect(identical(rig.dio, before), isTrue);
      },
    );

    test(
      'GivenCoreRoute_WhenRequested_ThenCoreWithCoreTokenNotServerToken',
      () async {
        await start();

        final response = await rig.dio.get<Object?>('/api/accounts');

        expect(response.statusCode, 200);
        expect(rig.core.tokensOf('fortuna_api_accounts_get'), ['core-1']);
        expect(rig.server.requests, isEmpty);
      },
    );

    test('GivenRouteCoreLacks_WhenRequested_ThenServer', () async {
      await start();

      await rig.dio.get<Object?>('/api/subscription');
      await rig.dio.post<Object?>(
        '/api/connections',
        data: <String, Object?>{},
      );

      expect(rig.server.requests.map((r) => '${r.method} ${r.path}'), [
        'GET /api/subscription',
        'POST /api/connections',
      ]);
      expect(rig.server.authorizations, everyElement('Bearer $_serverToken'));
      expect(rig.core.symbols, ['fortuna_replica_open']);
    });

    test('GivenEachContractServerOnlyRoute_WhenRequested_ThenServer', () async {
      await start();
      const routes = [
        ('POST', '/api/imports/excel'),
        ('POST', '/api/import-jobs/j1/retry'),
        ('GET', '/api/import-jobs'),
        ('POST', '/api/transactions/9b1/reconcile'),
        ('POST', '/api/exchange-rates'),
        ('POST', '/api/me/data-import'),
        ('POST', '/api/me/erasure'),
        ('POST', '/api/local-accounts'),
      ];

      for (final (method, path) in routes) {
        await rig.dio.request<Object?>(path, options: Options(method: method));
      }

      expect(rig.server.requests.length, routes.length);
      expect(rig.core.symbols, ['fortuna_replica_open']);
      expect(rig.localWrites, 0);
    });

    test('GivenExchangeRateConvert_WhenRequested_ThenCore', () async {
      await start();

      await rig.dio.post<Object?>(
        '/api/exchange-rates/convert',
        data: <String, Object?>{},
      );

      expect(rig.core.symbols.last, startsWith('fortuna_api_exchange_rates'));
      expect(rig.server.requests, isEmpty);
    });

    test(
      'GivenServerImportPoll_WhenRequested_ThenServer (UC-57, A3)',
      () async {
        await start();

        await rig.dio.get<Object?>('/api/me/data-import/job-1');

        expect(rig.server.requests.single.path, '/api/me/data-import/job-1');
        expect(rig.core.symbols, ['fortuna_replica_open']);
      },
    );

    test('GivenServerOnlyRouteOffline_WhenRequested_ThenInstanceUnreachableMessage '
        '(FR-SY-05, UC-57 AF-02)', () async {
      await start();
      rig.server.failure = DioException(
        requestOptions: RequestOptions(),
        type: DioExceptionType.connectionError,
      );

      final failure = await rig.dio
          .post<Object?>('/api/me/erasure')
          .then<Failure<Object?>?>((_) => null)
          .catchError(
            (Object e) => failureFromDioException<Object?>(e as DioException),
          );

      expect(failure?.message, instanceUnreachableMessage);
      expect(failure?.kind, FailureKind.unreachable);
    });
  });

  group('the core session', () {
    test('GivenCoreAnswers401_WhenRequested_ThenReopenedWithReplicaOpenRetriedOnceAndOnUnauthenticatedNeverCalled', () async {
      await start();
      rig.core.answers['fortuna_api_accounts_get'] = [_refused(401), _ok([])];
      rig.core.answers['fortuna_replica_open'] = [
        _opened('core-2', rig.now.add(const Duration(hours: 1))),
      ];

      final response = await rig.dio.get<Object?>('/api/accounts');

      expect(response.statusCode, 200);
      expect(rig.core.tokensOf('fortuna_api_accounts_get'), [
        'core-1',
        'core-2',
      ]);
      expect(
        rig.core.symbols.where((s) => s == 'fortuna_replica_open'),
        hasLength(2),
      );
      expect(rig.spy.rejected, 0);
      expect(rig.server.requests, isEmpty);
    });

    test('GivenReplicaDioCore401_WhenOutboxRead_ThenReopenedRetriedAndSessionStillSignedIn', () async {
      await start();
      rig.core.answers['fortuna_replica_outbox'] = [
        _refused(401),
        _ok({'entries': <Object?>[]}),
      ];
      rig.core.answers['fortuna_replica_open'] = [
        _opened('core-2', rig.now.add(const Duration(hours: 1))),
      ];

      final result = await rig.container
          .read(replicaRepositoryProvider)
          .outbox();

      expect(result, isA<Success<Object?>>());
      expect(rig.core.tokensOf('fortuna_replica_outbox'), ['core-1', 'core-2']);
      expect(rig.spy.rejected, 0);
      expect(
        rig.container.read(localCopyAccessProvider),
        isA<CopyAccessOpen>(),
      );
    });

    test('GivenRenewalFails_WhenRequested_Then503AndSessionNotEnded', () async {
      await start();
      rig.core.answers['fortuna_api_accounts_get'] = [_refused(401)];
      rig.core.answers['fortuna_replica_open'] = [_refused(500)];

      final error = await rig.dio
          .get<Object?>('/api/accounts')
          .then<DioException?>((_) => null)
          .catchError((Object e) => e as DioException);

      expect(error?.response?.statusCode, 503);
      expect(
        failureFromDioException<Object?>(error!).message,
        copyCouldNotBeOpened,
      );
      expect(rig.spy.rejected, 0);
    });

    test(
      'GivenRefreshing_WhenCoreRouteRequested_ThenFreshCopyMessage',
      () async {
        await start();
        rig.access.beginRefresh();

        final error = await rig.dio
            .get<Object?>('/api/accounts')
            .then<DioException?>((_) => null)
            .catchError((Object e) => e as DioException);

        expect(error?.response?.statusCode, 503);
        expect(
          failureFromDioException<Object?>(error!).message,
          freshCopyMessage,
        );
        expect(
          rig.core.symbols.where((s) => s == 'fortuna_api_accounts_get'),
          isEmpty,
        );
      },
    );

    test(
      'GivenClosing_WhenCoreRouteRequested_ThenClosingMessage (A54)',
      () async {
        await start();
        rig.access.beginClosing();

        final error = await rig.dio
            .get<Object?>('/api/accounts')
            .then<DioException?>((_) => null)
            .catchError((Object e) => e as DioException);

        expect(error?.response?.statusCode, 503);
        expect(
          failureFromDioException<Object?>(error!).message,
          'This device is returning to the server only. Try again in a moment.',
        );
        expect(
          rig.core.symbols.where((s) => s == 'fortuna_api_accounts_get'),
          isEmpty,
        );
      },
    );

    test('GivenClosing_WhenReplicaDioUsed_ThenCoreReached (A54)', () async {
      await start();
      rig.access.beginClosing();

      final response = await rig.container
          .read(replicaDioProvider)
          .post<Object?>('/api/replica/records', data: '{"records":[]}');

      expect(response.statusCode, 200);
      expect(rig.core.tokensOf('fortuna_replica_records'), ['core-1']);
      expect(rig.access.closing, isTrue);
    });

    test('GivenClosing_WhenReset_ThenGateOpenAgain (A54)', () async {
      await start();
      rig.access
        ..beginClosing()
        ..reset();

      expect(rig.access.closing, isFalse);
    });

    test('GivenRefreshing_WhenReplicaDioUsed_ThenCoreReached', () async {
      await start();
      rig.access.beginRefresh();

      final response = await rig.container
          .read(replicaDioProvider)
          .post<Object?>('/api/replica/records', data: '{"records":[]}');

      expect(response.statusCode, 200);
      expect(rig.core.symbols, contains('fortuna_replica_records'));
      expect(rig.core.tokensOf('fortuna_replica_records'), ['core-1']);
      expect(rig.access.refreshing, isTrue);
      final error = await rig.dio
          .get<Object?>('/api/accounts')
          .then<DioException?>((_) => null)
          .catchError((Object e) => e as DioException);
      expect(error?.response?.statusCode, 503);
      expect(
        failureFromDioException<Object?>(error!).message,
        freshCopyMessage,
      );
    });

    test(
      'GivenRefreshing_WhenReplicaDioGets401_ThenRenewedAndStillRefreshing',
      () async {
        await start();
        rig.access.beginRefresh();
        rig.core.answers['fortuna_replica_records'] = [_refused(401), _ok()];
        rig.core.answers['fortuna_replica_open'] = [
          _opened('core-2', rig.now.add(const Duration(hours: 1))),
        ];

        final response = await rig.container
            .read(replicaDioProvider)
            .post<Object?>('/api/replica/records', data: '{"records":[]}');

        expect(response.statusCode, 200);
        expect(rig.core.tokensOf('fortuna_replica_records'), [
          'core-1',
          'core-2',
        ]);
        expect(rig.access.refreshing, isTrue);
        final state = rig.container.read(localCopyAccessProvider);
        expect((state as CopyAccessRefreshing).token, 'core-2');
        expect(rig.spy.rejected, 0);
      },
    );

    test('GivenCore401AfterRenewal_WhenRequested_Then503', () async {
      await start();
      rig.core.answers['fortuna_api_accounts_get'] = [_refused(401)];
      rig.core.answers['fortuna_replica_open'] = [
        _opened('core-2', rig.now.add(const Duration(hours: 1))),
      ];

      final error = await rig.dio
          .get<Object?>('/api/accounts')
          .then<DioException?>((_) => null)
          .catchError((Object e) => e as DioException);

      expect(error?.response?.statusCode, 503);
      expect(
        failureFromDioException<Object?>(error!).message,
        copyCouldNotBeOpened,
      );
      expect(rig.spy.rejected, 0);
    });
  });

  group('counting the requests a refresh waits for (A45)', () {
    test(
      'GivenGatedRequestRetriedAfter401_WhenItEnds_ThenCountedOnce',
      () async {
        final tokens = _CountingTokens();
        final inner = _HeldAdapter([_held401(), null]);
        final dio = Dio(BaseOptions(baseUrl: 'core://fortuna/'))
          ..httpClientAdapter = CopyCoreAdapter(inner, tokens);

        final request = dio.get<Object?>('/api/accounts');
        await pumpEventQueue();
        expect(inner.calls, 2, reason: 'the 401 was retried');
        expect(tokens.started, 1);
        expect(tokens.ended, 0, reason: 'still on its way');

        inner.release();
        await request;

        expect(tokens.started, 1, reason: 'the retry is the same request');
        expect(tokens.ended, 1);
      },
    );

    test(
      'GivenGatedRequestRetriedAfter401_WhenHeld_ThenDrainedOnlyAfterIt',
      () async {
        await start();
        rig.core.answers['fortuna_replica_open'] = [
          _opened('core-2', rig.now.add(const Duration(hours: 1))),
        ];
        final inner = _HeldAdapter([_held401(), null]);
        final dio = Dio(BaseOptions(baseUrl: 'core://fortuna/'))
          ..httpClientAdapter = CopyCoreAdapter(inner, rig.access);

        final request = dio.get<Object?>('/api/accounts');
        await pumpEventQueue();
        var drained = false;
        unawaited(rig.access.drained().then((_) => drained = true));
        await pumpEventQueue();
        expect(drained, isFalse);

        inner.release();
        await request;
        await pumpEventQueue();

        expect(drained, isTrue);
        var again = false;
        unawaited(rig.access.drained().then((_) => again = true));
        await pumpEventQueue();
        expect(again, isTrue, reason: 'nothing left counted');
      },
    );

    test('GivenUngatedRequestHeld_WhenDrainedAsked_ThenCompleteAndNever'
        'Counted', () async {
      await start();
      final inner = _HeldAdapter([null, null]);
      final tokens = _CountingTokens();
      final dio = Dio(BaseOptions(baseUrl: 'core://fortuna/'))
        ..httpClientAdapter = CopyCoreAdapter(
          inner,
          rig.access,
          gateRefresh: false,
        );
      final counted = Dio(
        BaseOptions(baseUrl: 'core://fortuna/'),
      )..httpClientAdapter = CopyCoreAdapter(inner, tokens, gateRefresh: false);

      final request = dio.post<Object?>('/api/replica/records', data: '{}');
      final other = counted.post<Object?>('/api/replica/records', data: '{}');
      await pumpEventQueue();
      expect(inner.calls, 2, reason: 'both are held at the core');
      var drained = false;
      unawaited(rig.access.drained().then((_) => drained = true));
      await pumpEventQueue();

      expect(drained, isTrue, reason: 'an ungated request is not waited for');
      expect(tokens.started, 0);
      inner.release();
      await request;
      await other;
      expect(tokens.ended, 0);
    });
  });

  group('local writes', () {
    test('GivenCoreWriteOk_WhenRequested_ThenLocalWriteSignalled', () async {
      await start();

      await rig.dio.post<Object?>('/api/accounts', data: <String, Object?>{});
      expect(rig.localWrites, 1);

      await rig.dio.delete<Object?>('/api/accounts/a1');
      expect(rig.localWrites, 2);
    });

    test(
      'GivenCoreReadOrRefusedWrite_WhenRequested_ThenNotSignalled',
      () async {
        await start();
        rig.core.answers['fortuna_api_accounts_post'] = [_refused(422)];

        await rig.dio.get<Object?>('/api/accounts');
        await rig.dio
            .post<Object?>('/api/accounts', data: <String, Object?>{})
            .then<void>((_) {})
            .catchError((Object _) {});
        for (final path in const [
          '/api/exchange-rates/convert',
          '/api/exports',
          '/api/reports/table',
          '/api/me/data-export',
        ]) {
          await rig.dio.post<Object?>(path, data: <String, Object?>{});
        }

        expect(rig.localWrites, 0);
        expect(rig.server.requests, isEmpty);
        expect(
          rig.core.symbols.where((s) => s != 'fortuna_replica_open').length,
          6,
          reason: 'the get, the refused post and the four reads hit the core',
        );
      },
    );
  });

  group('attachments', () {
    const notDownloaded = 'attachment-not-downloaded';

    test(
      'GivenAttachmentNotDownloadedOnline_WhenOpened_ThenServerBytes',
      () async {
        await start();
        rig.core.answers['fortuna_api_attachments_by_id_get'] = [
          _refused(404, code: notDownloaded),
        ];
        rig.server.body = 'bytes';

        final response = await rig.dio.get<Object?>(
          '/api/attachments/at1',
          options: Options(responseType: ResponseType.bytes),
        );

        expect(response.statusCode, 200);
        expect(rig.server.requests.single.path, '/api/attachments/at1');
        expect(rig.server.authorizations.single, 'Bearer $_serverToken');
        expect(rig.core.tokensOf('fortuna_api_attachments_by_id_get'), [
          'core-1',
        ]);
      },
    );

    test(
      'GivenOther404FromCore_WhenAttachmentOpened_ThenNotFoundNotServer',
      () async {
        await start();
        rig.core.answers['fortuna_api_attachments_by_id_get'] = [
          _refused(404, code: 'not-found'),
        ];

        final error = await rig.dio
            .get<Object?>('/api/attachments/at1')
            .then<DioException?>((_) => null)
            .catchError((Object e) => e as DioException);

        expect(error?.response?.statusCode, 404);
        expect(rig.server.requests, isEmpty);
      },
    );

    test(
      'GivenFileNotOnDeviceSignedInButOffline_WhenOpened_ThenOpensOnlineOnly '
      '(UC-58 AF-06)',
      () async {
        await start();
        rig.core.answers['fortuna_api_attachments_by_id_get'] = [
          _refused(404, code: notDownloaded),
        ];
        rig.server.failure = DioException(
          requestOptions: RequestOptions(),
          type: DioExceptionType.connectionError,
        );

        final error = await rig.dio
            .get<Object?>('/api/attachments/at1')
            .then<DioException?>((_) => null)
            .catchError((Object e) => e as DioException);

        expect(error?.response?.statusCode, 503);
        expect(
          failureFromDioException<Object?>(error!).message,
          fileNotOnDeviceMessage,
        );
      },
    );

    test('GivenFileNotOnDeviceOffline_WhenOpened_ThenOpensOnlineOnly '
        '(UC-58 AF-06)', () async {
      await start();
      rig.verified = false;
      rig.container.invalidate(serverSessionVerifiedProvider);
      rig.core.answers['fortuna_api_attachments_by_id_get'] = [
        _refused(404, code: notDownloaded),
      ];

      final error = await rig.dio
          .get<Object?>('/api/attachments/at1')
          .then<DioException?>((_) => null)
          .catchError((Object e) => e as DioException);

      expect(error?.response?.statusCode, 503);
      expect(
        failureFromDioException<Object?>(error!).message,
        fileNotOnDeviceMessage,
      );
      expect(rig.server.requests, isEmpty);
    });
  });

  group('building dio', () {
    test('GivenCopyHeld_WhenDioBuilt_ThenRoutingOnInstanceAddress', () async {
      await start();

      expect(rig.dio.options.baseUrl, _address);
      expect(rig.dio.httpClientAdapter, isA<RoutingHttpClientAdapter>());
    });

    test('GivenHeldElsewhere_WhenDioBuilt_ThenPlainHttp', () async {
      await start();
      rig.container.read(copyHeldElsewhereProvider.notifier).report(true);

      final dio = rig.dio;

      expect(dio.httpClientAdapter, isNot(isA<RoutingHttpClientAdapter>()));
      expect(dio.options.baseUrl, _address);
    });
  });

  group('serverSessionVerifiedProvider', () {
    SignedIn signedIn(ServerSession server) => SignedIn(
      role: Role.accountOwner,
      mode: AppMode.connected,
      subjectReference: 's1',
      server: server,
    );

    bool verifiedWith(SessionState session) {
      final c = ProviderContainer(
        overrides: [sessionProvider.overrideWith(() => _FixedSession(session))],
      );
      addTearDown(c.dispose);
      return c.read(serverSessionVerifiedProvider);
    }

    test('GivenUnverifiedSession_WhenAsked_ThenNotVerified (FR-SY-06)', () {
      expect(verifiedWith(signedIn(ServerSession.unverified)), isFalse);
      expect(verifiedWith(signedIn(ServerSession.ended)), isFalse);
      expect(verifiedWith(const SignedOut()), isFalse);
    });

    test('GivenVerifiedSession_WhenAsked_ThenVerified', () {
      expect(verifiedWith(signedIn(ServerSession.verified)), isTrue);
    });
  });
}

class _FixedSession extends SessionController {
  _FixedSession(this._session);

  final SessionState _session;

  @override
  SessionState build() => _session;
}

/// A token source that counts the requests it is told about.
class _CountingTokens implements CoreTokenSource {
  int started = 0;
  int ended = 0;

  @override
  bool get refreshing => false;

  @override
  bool get closing => false;

  @override
  Future<String?> token() async => 'core-1';

  @override
  Future<String?> renew({String? failed}) async => 'core-2';

  @override
  void gatedRequestStarted() => started++;

  @override
  void gatedRequestEnded() => ended++;
}

ResponseBody _held401() => ResponseBody.fromString(
  _envelope(null, errors: ['expired']),
  401,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

/// The core beneath a [CopyCoreAdapter]: answers each call in order, a
/// `null` answer waiting for [release] and then answering 200.
class _HeldAdapter implements HttpClientAdapter {
  _HeldAdapter(this.answers);

  final List<ResponseBody?> answers;
  final _release = Completer<void>();
  int calls = 0;

  void release() => _release.complete();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final answer = answers[calls++];
    if (answer != null) return answer;
    await _release.future;
    return ResponseBody.fromString(
      _envelope(null),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
