import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_api_client/api.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/bindings/worker_core_dispatcher.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/network/copy_transport.dart';
import 'package:fortuna_ui/core/network/date_only_fields.dart';
import 'package:fortuna_ui/core/network/ffi_transport.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:json_annotation/json_annotation.dart'
    show CheckedFromJsonException, UnrecognizedKeysException;

import '../../support/api_stub.dart' show ApiStub;

/// Answers HTTP from memory and remembers the body it was sent.
class CapturingHttpAdapter implements HttpClientAdapter {
  CapturingHttpAdapter(
    this.body, {
    this.status = 200,
    this.contentType = Headers.jsonContentType,
  });

  final String body;
  final int status;
  final String contentType;
  Object? sent;
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    sent = options.data;
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Answers core calls from memory and remembers the envelope it was sent.
class CapturingDispatcher implements CoreDispatcher {
  CapturingDispatcher(this.answer);

  final CoreResponse answer;
  Map<String, Object?>? sent;

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    sent = jsonDecode(requestJson) as Map<String, Object?>;
    return answer;
  }

  @override
  Future<void> dispose() async {}
}

/// A web worker another tab already holds the core in.
class _OpenElsewherePort implements CoreWorkerPort {
  final _replies = StreamController<CoreWorkerReply>();

  @override
  void post(int id, String symbol, String request) => _replies.add(
    CoreWorkerReply.error(
      id: id,
      kind: CoreUnavailableKind.openElsewhere,
      message: 'Fortuna is open in another tab.',
    ),
  );

  @override
  Stream<CoreWorkerReply> get replies => _replies.stream;

  @override
  void terminate() {}
}

/// A core that cannot be used, as the dispatcher reports one (`UC-02 AF-01`).
class UnavailableDispatcher implements CoreDispatcher {
  const UnavailableDispatcher(this.reason);

  final String reason;

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      throw CoreUnavailable(reason);

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async =>
      throw CoreUnavailable(reason);

  @override
  Future<void> dispose() async {}
}

/// The API's own failure envelope, as both the API and the core write it.
String refusal(String reason) => jsonEncode({
  'data': null,
  'messages': <String>[],
  'errors': [reason],
  'timestamp': '2026-10-08T12:00:00Z',
  'success': false,
});

Dio httpDio(CapturingHttpAdapter adapter) => ApiClientFactory(
  baseUrl: 'https://fortuna.example',
  tokenStore: InMemoryTokenStore(),
).create()..httpClientAdapter = adapter;

Dio ffiDio(CoreDispatcher dispatcher) => ApiClientFactory(
  baseUrl: 'core://fortuna/',
  tokenStore: InMemoryTokenStore(),
  offlineDispatcher: dispatcher,
).create();

RecordTransactionCommand command(DateTime occurredOn) =>
    RecordTransactionCommand(
      occurredOn: wireDate(occurredOn),
      amount: '12.5',
      direction: TransactionDirection.earning,
      categoryId: 'c0ffee00-0000-0000-0000-000000000000',
      financialAccountId: 'acc00000-0000-0000-0000-000000000000',
    );

Future<Failure<void>> failureOf(Future<void> Function() call) async {
  try {
    await call();
  } on DioException catch (exception) {
    return failureFromDioException<void>(exception);
  }
  fail('The call was expected to fail.');
}

/// A client whose every answer is 401, and a record of each time it reported
/// the session as rejected.
({Dio dio, List<void> rejections}) unauthenticatedDio() {
  final rejections = <void>[];
  final dio =
      ApiClientFactory(
          baseUrl: 'https://fortuna.example',
          tokenStore: InMemoryTokenStore(),
          onUnauthenticated: () => rejections.add(null),
        ).create()
        ..httpClientAdapter = CapturingHttpAdapter(
          refusal('Refused.'),
          status: 401,
        );
  return (dio: dio, rejections: rejections);
}

/// A connected build pointed at `https://fortuna.example`.
const _connected = AppConfig(
  apiBaseUrl: 'https://fortuna.example',
  googleClientId: '',
  transport: Transport.http,
  databasePath: '',
);

/// A build wired for local mode, with its database at
/// [databasePath].
AppConfig _offline({String databasePath = ''}) => AppConfig(
  apiBaseUrl: '',
  googleClientId: '',
  transport: Transport.ffi,
  databasePath: databasePath,
);

const _signedIn = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'subject-1',
);

void main() {
  serverDioTests();
  copyDioTests();
  group('A 402 and the subscription (UC-52)', () {
    Future<List<void>> signalsFor(String path, int status) async {
      final signals = <void>[];
      final dio =
          ApiClientFactory(
              baseUrl: 'https://fortuna.example',
              tokenStore: InMemoryTokenStore(),
              onPaymentRequired: () => signals.add(null),
            ).create()
            ..httpClientAdapter = CapturingHttpAdapter(
              refusal('Refused.'),
              status: status,
            );
      await failureOf(() => dio.get<Object?>(path));
      return signals;
    }

    test(
      'GivenA402_WhenAnythingIsRead_ThenTheSubscriptionIsToldToRead',
      () async {
        expect(await signalsFor('/api/transactions', 402), hasLength(1));
      },
    );

    test(
      'GivenA402OnTheSubscriptionRead_WhenAnswered_ThenNotToldToReadAgain',
      () async {
        expect(await signalsFor('/api/subscription', 402), isEmpty);
      },
    );

    test('GivenAnotherRefusal_WhenAnswered_ThenNotTold', () async {
      expect(await signalsFor('/api/transactions', 409), isEmpty);
    });
  });

  group('A 401 and the session (FR-SE-19)', () {
    test('Given the sign-up reads the mode and checks a code '
        'When their routes are looked up '
        'Then both are reached without a session (UC-48)', () {
      expect(
        anonymousAuthPaths,
        containsAll(<String>[
          '/api/auth/registration-mode',
          '/api/auth/invitations/check',
        ]),
      );
    });

    for (final path in anonymousAuthPaths) {
      test('Given the API answers 401 to POST $path '
          'When the request fails '
          'Then the session is not reported as rejected', () async {
        final (:dio, :rejections) = unauthenticatedDio();

        final failure = await failureOf(
          () => dio.post<void>(path, data: const {}),
        );

        expect(failure.kind, FailureKind.unauthenticated);
        expect(rejections, isEmpty);
      });
    }

    test('Given the API answers 401 to POST /api/auth/resend-verification '
        'When the request fails '
        'Then the session is reported as rejected, because that call needs '
        'one', () async {
      expect(
        anonymousAuthPaths,
        isNot(contains('/api/auth/resend-verification')),
      );
      final (:dio, :rejections) = unauthenticatedDio();

      await failureOf(
        () => dio.post<void>('/api/auth/resend-verification', data: const {}),
      );

      expect(rejections, hasLength(1));
    });

    test('Given the generated client signs in and the API answers 401 '
        'When the request fails '
        'Then the session is not reported as rejected', () async {
      final (:dio, :rejections) = unauthenticatedDio();

      await failureOf(
        () => AuthClient(dio).postApiAuthLogin(
          body: const LoginThroughApiCommand(email: 'a@b.c', password: 'x'),
        ),
      );

      expect(rejections, isEmpty);
    });

    test('Given the API answers 401 to an authenticated route '
        'When the request fails '
        'Then the session is reported as rejected, once', () async {
      final (:dio, :rejections) = unauthenticatedDio();

      await failureOf(() => dio.get<void>('/api/accounts'));

      expect(rejections, hasLength(1));
    });
  });

  group('failureFromDioException', () {
    test(
      'Given the core answers 413 with a code '
      'When the failure is read '
      'Then it is tooLarge with the code and details, as over HTTP',
      () async {
        final body = jsonEncode({
          'data': {'code': 'attachment-quota', 'storedBytes': 1073741000},
          'messages': <String>[],
          'errors': ['The storage is full.'],
          'success': false,
        });
        final overFfi = ffiDio(
          CapturingDispatcher(CoreResponse(status: 413, body: body)),
        );

        final failure = await failureOf(() => overFfi.get<void>('/api/tags'));

        expect(failure.kind, FailureKind.tooLarge);
        expect(failure.code, 'attachment-quota');
        expect(failure.details['storedBytes'], 1073741000);
      },
    );

    test('Given the API refuses with its reason in errors '
        'When the failure is read '
        "Then the API's own reason is what the user sees (FR-DA-14, "
        'UC-02 AF-02)', () async {
      final dio = httpDio(
        CapturingHttpAdapter(
          refusal('The category does not exist.'),
          status: 404,
        ),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(failure.message, 'The category does not exist.');
      expect(failure.kind, FailureKind.notFound);
    });

    test('Given several reasons '
        'When the failure is read '
        'Then all of them are shown', () async {
      final dio = httpDio(
        CapturingHttpAdapter(
          jsonEncode({
            'data': null,
            'messages': <String>[],
            'errors': ['Amount: too precise.', 'Tags: too many.'],
            'success': false,
          }),
          status: 400,
        ),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(failure.message, 'Amount: too precise. Tags: too many.');
      expect(failure.kind, FailureKind.invalidInput);
    });

    test('Given a failure whose envelope states no error '
        'When the failure is read '
        'Then its messages are shown rather than a generic sentence', () async {
      final dio = httpDio(
        CapturingHttpAdapter(
          jsonEncode({
            'data': null,
            'messages': ['Not available.'],
            'errors': <String>[],
            'success': false,
          }),
          status: 409,
        ),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(failure.message, 'Not available.');
      expect(failure.kind, FailureKind.conflict);
    });

    test('Given the same refusal over either transport '
        'When each failure is read '
        'Then both read identically (FR-DA-03)', () async {
      final overHttp = httpDio(
        CapturingHttpAdapter(
          refusal('A transaction needs a category.'),
          status: 400,
        ),
      );
      final overFfi = ffiDio(
        CapturingDispatcher(
          CoreResponse(
            status: 400,
            body: refusal('A transaction needs a category.'),
          ),
        ),
      );

      final fromHttp = await failureOf(
        () =>
            TransactionsClient(overHttp)
                .postApiTransactions(body: command(DateTime(2026, 10, 9))),
      );
      final fromFfi = await failureOf(
        () =>
            TransactionsClient(overFfi)
                .postApiTransactions(body: command(DateTime(2026, 10, 9))),
      );

      expect(fromHttp.message, 'A transaction needs a category.');
      expect(fromFfi, fromHttp);
    });

    test(
      'Given the core answers 501 for a route it does not implement '
      'When the failure is read '
      "Then it is unavailable offline, worded with the core's reason",
      () async {
        const reason =
            'POST /api/transfers is not available offline. Transfers are not '
            'implemented by the native core.';
        final dispatcher = CapturingDispatcher(
          CoreResponse(status: 501, body: refusal(reason)),
        );

        final failure = await failureOf(
          () =>
              ffiDio(dispatcher)
                  .post<void>('/api/transfers', data: const {'amount': '10'}),
        );

        expect(failure.kind, FailureKind.unavailableOffline);
        expect(failure.message, reason);
        // The core was asked: the 501 is the core's answer, not the adapter's.
        expect(dispatcher.sent, isNotNull);
      },
    );

    test('Given a route the core does not export at all '
        'When the adapter refuses it '
        'Then it reads as unavailable offline too', () async {
      final dispatcher = CapturingDispatcher(
        const CoreResponse(status: 200, body: '{"success":true}'),
      );

      final failure = await failureOf(
        () => ffiDio(dispatcher).post<void>('/api/auth/login', data: const {}),
      );

      expect(failure.kind, FailureKind.unavailableOffline);
      expect(failure.message, contains('not available offline'));
      expect(dispatcher.sent, isNull);
    });

    test('Given a 501 over HTTP '
        'When the failure is read '
        'Then it maps the same way on either transport', () async {
      final dio = httpDio(
        CapturingHttpAdapter(refusal('Not implemented here.'), status: 501),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(failure.kind, FailureKind.unavailableOffline);
      expect(failure.message, 'Not implemented here.');
    });

    test('Given a failure that is not an envelope but carries a message '
        'When the failure is read '
        'Then that message is shown', () async {
      final dio = httpDio(
        CapturingHttpAdapter(
          jsonEncode({'message': 'The gateway gave up.'}),
          status: 502,
        ),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(failure.message, 'The gateway gave up.');
      expect(failure.kind, FailureKind.serverError);
    });

    test('Given a download the API refuses with its envelope '
        'When the failure is read '
        "Then the API's reason is read out of the bytes (FR-DA-14, UC-43 "
        'AF-02)', () async {
      final dio = httpDio(
        CapturingHttpAdapter(refusal('The archive has expired.'), status: 404),
      );

      final failure = await failureOf(
        () => dio.get<List<int>>(
          '/api/me/data-export/j1',
          options: Options(responseType: ResponseType.bytes),
        ),
      );

      expect(failure.message, 'The archive has expired.');
      expect(failure.kind, FailureKind.notFound);
    });

    test('Given a download refused with a body that is not JSON '
        'When the failure is read '
        'Then a plain sentence is shown rather than the bytes', () async {
      final dio = httpDio(
        CapturingHttpAdapter('<html>502</html>', status: 502),
      );

      final failure = await failureOf(
        () => dio.get<List<int>>(
          '/api/exports/e1',
          options: Options(responseType: ResponseType.bytes),
        ),
      );

      expect(failure.message, instanceUnreachableMessage);
      expect(failure.kind, FailureKind.unreachable);
    });

    test('Given a failure that states no reason anywhere '
        'When the failure is read '
        'Then a plain sentence is shown rather than nothing', () async {
      final dio = httpDio(
        CapturingHttpAdapter(
          jsonEncode({
            'errors': ['  '],
            'messages': <String>[],
            'message': '',
          }),
          status: 429,
        ),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(failure.message, 'The request could not be completed.');
      expect(failure.kind, FailureKind.serverError);
    });
  });

  group('failureFromDioException and a 5xx (#156)', () {
    test("Given a reverse proxy's 502 page while the API is down "
        'When the failure is read '
        'Then the instance could not be reached', () async {
      final dio = httpDio(
        CapturingHttpAdapter(
          '<html><body><h1>502 Bad Gateway</h1></body></html>',
          status: 502,
          contentType: 'text/html',
        ),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(
        failure,
        const Failure<void>(
          message: instanceUnreachableMessage,
          kind: FailureKind.unreachable,
        ),
      );
    });

    for (final status in [500, 503, 504]) {
      test('Given a $status with an empty body '
          'When the failure is read '
          'Then the instance could not be reached', () async {
        final dio = httpDio(CapturingHttpAdapter('', status: status));

        final failure = await failureOf(() => dio.get<void>('/api/tags'));

        expect(
          failure,
          const Failure<void>(
            message: instanceUnreachableMessage,
            kind: FailureKind.unreachable,
          ),
        );
      });
    }

    test('Given a 5xx whose envelope states no reason '
        'When the failure is read '
        'Then the instance could not be reached', () async {
      final dio = httpDio(
        CapturingHttpAdapter(
          jsonEncode({
            'errors': ['  '],
            'messages': <String>[],
            'message': '',
          }),
          status: 500,
        ),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(failure.message, instanceUnreachableMessage);
      expect(failure.kind, FailureKind.unreachable);
    });

    test("Given the API's own 503 with its reason in the envelope "
        'When the failure is read '
        "Then it is the API's failure, worded as the API worded it", () async {
      final dio = httpDio(
        CapturingHttpAdapter(
          refusal('The identity service is temporarily unavailable.'),
          status: 503,
        ),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(
        failure,
        const Failure<void>(
          message: 'The identity service is temporarily unavailable.',
          kind: FailureKind.serverError,
        ),
      );
    });

    test('Given the offline core cannot be started '
        'When the failure is read '
        "Then the adapter's 503 keeps its reason", () async {
      final dio = ffiDio(
        UnavailableDispatcher('The core worker could not be started.'),
      );

      final failure = await failureOf(() => dio.get<void>('/api/tags'));

      expect(failure.kind, FailureKind.serverError);
      expect(failure.message, 'The core worker could not be started.');
    });

    for (final (label, body) in [
      ('a reason', refusal('Not implemented here.')),
      ('no body', ''),
    ]) {
      test('Given a 501 with $label '
          'When the failure is read '
          'Then it is still unavailable offline', () async {
        final dio = httpDio(CapturingHttpAdapter(body, status: 501));

        final failure = await failureOf(() => dio.get<void>('/api/tags'));

        expect(failure.kind, FailureKind.unavailableOffline);
        expect(
          failure.message,
          body.isEmpty
              ? 'The request could not be completed.'
              : 'Not implemented here.',
        );
      });
    }

    for (final (label, body, message) in [
      (
        'a reason',
        refusal('Too many requests. Try again in a minute.'),
        'Too many requests. Try again in a minute.',
      ),
      ('no body', '', 'The request could not be completed.'),
    ]) {
      test('Given a 429 with $label '
          'When the failure is read '
          'Then it is still a failure of the API, not an unreachable '
          'instance', () async {
        final dio = httpDio(CapturingHttpAdapter(body, status: 429));

        final failure = await failureOf(() => dio.get<void>('/api/tags'));

        expect(
          failure,
          Failure<void>(message: message, kind: FailureKind.serverError),
        );
      });
    }
  });

  group('failureFromUnreadableAnswer', () {
    test(
      'Given what the generated decoders throw for an answer that does not '
      'match the contract '
      'When it is translated '
      'Then it is the failure a malformed answer already is (UC-02 AF-07)',
      () {
        for (final error in <Object>[
          UnrecognizedKeysException(['surprise'], {'surprise': 1}, ['id']),
          CheckedFromJsonException({}, 'id', 'Tag', 'not a string'),
          TypeError(),
          ArgumentError.value('x', 'AuditOutcome'),
          const FormatException('not a date'),
        ]) {
          expect(
            failureFromUnreadableAnswer<void>(error, StackTrace.current),
            const Failure<void>(
              message: 'The request could not be completed.',
              kind: FailureKind.unreachable,
            ),
            reason: '${error.runtimeType}',
          );
        }
      },
    );

    test('Given an error that is not an unreadable answer '
        'When it is translated '
        'Then it is rethrown rather than reported as one', () {
      expect(
        () => failureFromUnreadableAnswer<void>(
          StateError('a bug'),
          StackTrace.current,
        ),
        throwsStateError,
      );
    });
  });

  group('Explicit nulls on the wire', () {
    const updated =
        '{"data":null,"messages":["Updated."],"errors":[],'
        '"timestamp":"2026-10-08T12:00:00Z","success":true}';

    test('Given an update that leaves nullable fields empty '
        'When it is sent offline '
        'Then the core receives each of them as null, which is what clears a '
        'stored field there', () async {
      final dispatcher = CapturingDispatcher(
        const CoreResponse(status: 200, body: updated),
      );

      await CategoriesClient(ffiDio(dispatcher)).putApiCategoriesById(
        id: 'c0ffee00-0000-0000-0000-000000000000',
        body: const UpdateCategoryCommand(name: 'Produce'),
      );

      expect(dispatcher.sent!['body'], {'name': 'Produce', 'parentId': null});
    });

    test('Given the same update '
        'When it is sent over either transport '
        'Then both receive the same body (FR-DA-03)', () async {
      final adapter = CapturingHttpAdapter(updated);
      final dispatcher = CapturingDispatcher(
        const CoreResponse(status: 200, body: updated),
      );
      const body = UpdateCategoryCommand(name: 'Produce');

      await CategoriesClient(httpDio(adapter))
          .putApiCategoriesById(id: 'c1', body: body);
      await CategoriesClient(ffiDio(dispatcher))
          .putApiCategoriesById(id: 'c1', body: body);

      expect(dispatcher.sent!['body'], adapter.sent);
    });

    test('Given a create that leaves nullable fields empty '
        'When it is sent '
        'Then they are left out: a create stores no field it is not given, '
        'and the API reads a missing field as null', () async {
      final adapter = CapturingHttpAdapter(updated, status: 201);

      await CategoriesClient(httpDio(adapter))
          .postApiCategories(body: const CreateCategoryCommand(name: 'Food'));

      expect(adapter.sent, {'name': 'Food'});
    });
  });

  group('An answer with no body', () {
    test(
      'Given a 200 with an empty body to a call that expects the envelope '
      'When the call is made '
      'Then it reads as an envelope with no data rather than throwing',
      () async {
        // No route of the API answers without its envelope (every success it
        // declares has one, and none is a 204); a proxy in front of it can.
        final dio = httpDio(CapturingHttpAdapter(''));

        final output = await GoalsClient(dio).putApiGoalsById(
          id: 'g1',
          body: const UpdateGoalCommand(name: 'New laptop'),
        );

        expect(output.data, isNull);
      },
    );

    test('Given an empty download '
        'When it is fetched as bytes '
        'Then it stays empty bytes, not an envelope', () async {
      final dio = httpDio(CapturingHttpAdapter(''));

      final response = await dio.get<List<int>>(
        '/api/exports/e1',
        options: Options(responseType: ResponseType.bytes),
      );

      expect(response.data, isEmpty);
    });
  });

  group('ApiClientFactory.create', () {
    test('Given a stored session token '
        'When a request is sent '
        'Then the token travels as a bearer Authorization header '
        '(IR-08)', () async {
      final store = InMemoryTokenStore();
      await store.write('a-token');
      final stub = ApiStub();
      final dio = ApiClientFactory(
        baseUrl: 'https://fortuna.example',
        tokenStore: store,
      ).create()..httpClientAdapter = stub;

      await dio.get<void>('/api/accounts');

      expect(stub.request.headers['Authorization'], 'Bearer a-token');
      expect(stub.request.uri.query, isEmpty);
    });

    test('Given no token, or an empty one '
        'When a request is sent '
        'Then no Authorization header is sent at all', () async {
      for (final token in [null, '']) {
        final store = InMemoryTokenStore();
        if (token != null) await store.write(token);
        final stub = ApiStub();
        final dio = ApiClientFactory(
          baseUrl: 'https://fortuna.example',
          tokenStore: store,
        ).create()..httpClientAdapter = stub;

        await dio.get<void>('/api/accounts');

        expect(stub.request.headers, isNot(contains('Authorization')));
      }
    });
  });

  group('coreProblemProvider', () {
    test(
      'GivenAWorkerCore_WhenItReportsAProblem_ThenTheProviderCarriesIt',
      () async {
        final dispatcher = InitializingCoreDispatcher(
          WorkerCoreDispatcher(_OpenElsewherePort.new),
          configurationJson: '{}',
        );
        final container = ProviderContainer(
          overrides: [coreDispatcherProvider.overrideWithValue(dispatcher)],
        );
        addTearDown(container.dispose);
        final seen = <CoreUnavailableKind>[];
        container.listen(
          coreProblemProvider,
          (_, next) => next.whenData(seen.add),
          fireImmediately: true,
        );

        await expectLater(
          dispatcher.call('fortuna_api_tags_get', '{}'),
          throwsA(isA<CoreUnavailable>()),
        );
        await pumpEventQueue();

        expect(seen, [CoreUnavailableKind.openElsewhere]);
      },
    );

    test('GivenNoWorkerCore_WhenAskedForProblems_ThenThereAreNone', () async {
      final container = ProviderContainer(
        overrides: [
          coreDispatcherProvider.overrideWithValue(
            InitializingCoreDispatcher(
              UnavailableDispatcher('native'),
              configurationJson: '{}',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(coreProblemProvider, (_, _) {});

      await pumpEventQueue();

      expect(container.read(coreProblemProvider).hasValue, isFalse);
    });
  });

  group('coreDispatcherProvider', () {
    test('GivenLocalModeOnTheWeb_WhenTheDispatcherIsBuilt_ThenTheDatabaseIsFortunaDb', () {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_offline()),
          // The web's answer, which the VM's platform cannot give.
          databasePathResolverProvider.overrideWithValue(
            (configured) => resolveDatabasePath(
              configured: configured,
              executableDirectory: '',
              separator: '/',
              fixedPath: defaultDatabaseFileName,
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

      final dispatcher = container.read(coreDispatcherProvider)!;

      expect(
        (dispatcher as InitializingCoreDispatcher).configurationJson,
        contains('"databasePath":"fortuna.db"'),
      );
    });

    test('Given a connected build '
        'When the dispatcher is asked for '
        'Then there is none, so requests go over HTTP', () {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_connected),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(
              CoreLibraryAvailability.available,
              libraryPath: 'fortuna_core.dll',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(coreDispatcherProvider), isNull);
    });

    test('Given an offline build whose probe found no library path '
        'When the dispatcher is asked for '
        'Then there is none rather than one with nothing to open', () {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_offline()),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(coreDispatcherProvider), isNull);
    });

    test('Given an offline build carrying its core '
        'When the dispatcher is asked for '
        'Then it initializes the core from the build database path, with '
        'local accounts and hour-long tokens (UC-02)', () {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            _offline(databasePath: 'D:/data/fortuna.db'),
          ),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(
              CoreLibraryAvailability.available,
              libraryPath: 'fortuna_core.dll',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final dispatcher = container.read(coreDispatcherProvider);

      expect(dispatcher, isA<InitializingCoreDispatcher>());
      expect(
        jsonDecode(
          (dispatcher! as InitializingCoreDispatcher).configurationJson,
        ),
        {
          'databasePath': 'D:/data/fortuna.db',
          'localAuthEnabled': true,
          'tokenLifetimeSeconds': 3600,
        },
      );
    });

    test(
      'GivenCopyHeld_WhenItsMarkerIsRewritten_ThenTheSameCoreIsKept',
      () async {
        // A refresh marks the copy's ending and clears it again: neither may
        // shut down the core it is working in.
        final container = ProviderContainer(
          overrides: [
            preferencesStoreProvider.overrideWithValue(
              InMemoryPreferencesStore(),
            ),
            appConfigProvider.overrideWithValue(
              const AppConfig(
                apiBaseUrl: 'https://fortuna.example',
                googleClientId: '',
                transport: Transport.http,
                databasePath: '',
              ),
            ),
            coreLibraryProbeProvider.overrideWithValue(
              const FixedCoreLibraryProbe(
                CoreLibraryAvailability.available,
                libraryPath: 'libfortuna_core.so',
              ),
            ),
          ],
        );
        addTearDown(container.dispose);
        const marker = LocalCopyMarker(
          address: 'https://fortuna.example',
          subject: 's1',
        );
        final instance = container.read(instanceConfigProvider.notifier);
        await instance.useLocalCopy(marker);
        final before = container.read(coreDispatcherProvider);
        expect(before, isNotNull);

        await instance.markLocalCopyEnding(LocalCopyEnding.refresh);
        final marked = container.read(coreDispatcherProvider);
        await instance.useLocalCopy(marker);

        expect(marked, same(before));
        expect(container.read(coreDispatcherProvider), same(before));
      },
    );

    test('Given an offline build with no FORTUNA_DB_PATH '
        'When the dispatcher is asked for '
        'Then the core is given fortuna.db beside the executable, not an '
        'empty path it would refuse (#113)', () {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_offline()),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(
              CoreLibraryAvailability.available,
              libraryPath: 'libfortuna_core.so',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final dispatcher =
          container.read(coreDispatcherProvider)! as InitializingCoreDispatcher;
      final configuration =
          jsonDecode(dispatcher.configurationJson) as Map<String, Object?>;

      expect(
        configuration['databasePath'],
        File(Platform.resolvedExecutable).parent.absolute.path +
            Platform.pathSeparator +
            defaultDatabaseFileName,
      );
    });
  });

  group('dioProvider', () {
    test('Given a connected instance and a session '
        'When a request is sent through the shared client '
        "Then it goes to the instance's address carrying the session "
        'token', () async {
      final store = InMemoryTokenStore();
      await store.write('a-token');
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_connected),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
          ),
          tokenStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
      final stub = ApiStub();
      final dio = container.read(dioProvider)..httpClientAdapter = stub;

      await dio.get<void>('/api/accounts');

      expect(dio.options.baseUrl, 'https://fortuna.example');
      expect(
        stub.request.uri.toString(),
        'https://fortuna.example/api/accounts',
      );
      expect(stub.request.headers['Authorization'], 'Bearer a-token');
    });

    test('Given a session the API stops accepting '
        'When a request through the shared client is answered 401 '
        'Then the session ends with the expiry reason (FR-SE-19)', () async {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_connected),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
          ),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _signedIn);
      final ended = Completer<SignedOut>();
      container.listen(sessionProvider, (_, next) {
        if (next is SignedOut && !ended.isCompleted) ended.complete(next);
      });
      final dio = container.read(dioProvider)
        ..httpClientAdapter = CapturingHttpAdapter(
          refusal('The session has expired.'),
          status: 401,
        );

      await failureOf(() => dio.get<void>('/api/accounts'));

      final state = await ended.future;
      expect(state.reason, 'Your session expired. Please sign in again.');
    });

    test('Given local mode '
        'When a request is sent through the shared client '
        'Then it reaches the in-process core, never a network address '
        '(UC-02, FR-DA-02)', () async {
      final dispatcher = CapturingDispatcher(
        const CoreResponse(
          status: 200,
          body:
              '{"data":null,"messages":["Recorded."],"errors":[],'
              '"timestamp":"2026-10-08T12:00:00Z","success":true}',
        ),
      );
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_offline()),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
          ),
          coreDispatcherProvider.overrideWithValue(dispatcher),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        ],
      );
      addTearDown(container.dispose);

      final dio = container.read(dioProvider);
      await TransactionsClient(dio)
          .postApiTransactions(body: command(DateTime(2026, 10, 9)));

      expect(dio.options.baseUrl, 'core://fortuna/');
      expect(dio.httpClientAdapter, isA<FfiHttpClientAdapter>());
      expect(dispatcher.sent, isNotNull);
    });
  });

  group('Calendar dates on the wire', () {
    const confirmed =
        '{"data":null,"messages":["Recorded."],"errors":[],'
        '"timestamp":"2026-10-08T12:00:00Z","success":true}';

    test('Given a transaction dated with a picked day '
        'When it is sent over HTTP '
        'Then the date travels as yyyy-MM-dd, which is all the API accepts '
        'for a calendar date', () async {
      final adapter = CapturingHttpAdapter(confirmed);

      await TransactionsClient(httpDio(adapter))
          .postApiTransactions(body: command(DateTime(2026, 10, 9, 14, 22, 5)));

      final body = adapter.sent! as Map<String, dynamic>;
      expect(body['occurredOn'], '2026-10-09');
      // Nothing else in the body is touched.
      expect(body['amount'], '12.5');
    });

    test(
      'Given the same transaction '
      'When it is sent over either transport '
      'Then the core receives exactly the body the API would (FR-DA-03)',
      () async {
        final adapter = CapturingHttpAdapter(confirmed);
        final dispatcher = CapturingDispatcher(
          const CoreResponse(status: 200, body: confirmed),
        );

        await TransactionsClient(httpDio(adapter))
            .postApiTransactions(body: command(DateTime(2026, 10, 9)));
        await TransactionsClient(ffiDio(dispatcher))
            .postApiTransactions(body: command(DateTime(2026, 10, 9)));

        expect(dispatcher.sent!['body'], adapter.sent);
        expect(
          (dispatcher.sent!['body']! as Map<String, Object?>)['occurredOn'],
          '2026-10-09',
        );
      },
    );

    test('Given a body with nested and unrelated values '
        'When it is normalized '
        'Then only the calendar-date fields change', () {
      expect(
        normalizeDateOnlyFields({
          'periodStart': '2026-10-01T00:00:00.000',
          'periodEnd': '2026-10-31',
          'targetDate': null,
          'name': '2026-10-01T00:00:00.000',
          'items': [
            {'occurredOn': '2026-09-30T23:59:59.999Z'},
          ],
        }),
        {
          'periodStart': '2026-10-01',
          'periodEnd': '2026-10-31',
          'targetDate': null,
          'name': '2026-10-01T00:00:00.000',
          'items': [
            {'occurredOn': '2026-09-30'},
          ],
        },
      );
    });

    test('Given the published contract '
        'When its request bodies are read '
        'Then the calendar-date fields are exactly the ones normalized, and '
        'none of them is a timestamp anywhere', () {
      final contract = jsonDecode(
        File('api/fortuna.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final schemas =
          (contract['components'] as Map<String, dynamic>)['schemas']
              as Map<String, dynamic>;

      final requestSchemas = <String>{};
      for (final operations in (contract['paths'] as Map).values) {
        for (final operation in (operations as Map).values) {
          final content =
              ((operation as Map)['requestBody'] as Map?)?['content'] as Map?;
          for (final media in (content ?? const {}).values) {
            final ref = ((media as Map)['schema'] as Map?)?[r'$ref'];
            if (ref is String) requestSchemas.add(ref.split('/').last);
          }
        }
      }

      final dates = <String>{};
      final timestamps = <String>{};
      final seen = <String>{};
      void walk(String name) {
        if (!seen.add(name)) return;
        final properties =
            (schemas[name] as Map)['properties'] as Map? ?? const {};
        for (final MapEntry(:key, :value) in properties.entries) {
          final property = value as Map;
          switch (property['format']) {
            case 'date':
              dates.add(key as String);
            case 'date-time':
              timestamps.add(key as String);
          }
          final ref =
              property[r'$ref'] ?? (property['items'] as Map?)?[r'$ref'];
          if (ref is String) walk(ref.split('/').last);
        }
      }

      requestSchemas.forEach(walk);

      expect(dates, dateOnlyRequestFields);
      expect(timestamps.intersection(dateOnlyRequestFields), isEmpty);
    });
  });
}

void copyDioTests() {
  Future<ProviderContainer> copyHeld(CoreDispatcher dispatcher) async {
    final container = ProviderContainer(
      overrides: [
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        appConfigProvider.overrideWithValue(_connected),
        coreDispatcherProvider.overrideWithValue(dispatcher),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(instanceConfigProvider.notifier)
        .useLocalCopy(
          const LocalCopyMarker(
            address: 'https://fortuna.example',
            subject: 's1',
          ),
        );
    return container;
  }

  group('dioProvider in a local copy', () {
    test('GivenCopyHeld_WhenServerRouteRequested_ThenServerNotCore', () async {
      final dispatcher = CapturingDispatcher(
        const CoreResponse(status: 200, body: '{}'),
      );
      final container = await copyHeld(dispatcher);

      final dio = container.read(dioProvider);
      expect(dio.options.baseUrl, 'https://fortuna.example');
      expect(dio.httpClientAdapter, isA<RoutingHttpClientAdapter>());
      final server = CapturingHttpAdapter('{"data":null}');
      final routing = RoutingHttpClientAdapter(
        core: (dio.httpClientAdapter as RoutingHttpClientAdapter).core,
        server: server,
        onLocalWrite: () {},
        serverSessionVerified: () => true,
      );
      dio.httpClientAdapter = routing;
      await dio.get<Object?>('/api/subscription');

      expect(server.requests, 1, reason: 'the server leg got it');
      expect(dispatcher.sent, isNull, reason: 'nothing reaches the core');
    });
  });
}

void serverDioTests() {
  group('serverDioProvider', () {
    test('GivenACoreInTheBuild_WhenServerDioRead_ThenItIsNeverTheCore', () {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_connected),
          coreDispatcherProvider.overrideWithValue(
            CapturingDispatcher(const CoreResponse(status: 200, body: '{}')),
          ),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        ],
      );
      addTearDown(container.dispose);

      // The same configuration sends dioProvider to the core.
      expect(
        container.read(dioProvider).httpClientAdapter,
        isA<FfiHttpClientAdapter>(),
      );
      final server = container.read(serverDioProvider);
      expect(server.httpClientAdapter, isNot(isA<FfiHttpClientAdapter>()));
      expect(server.options.baseUrl, 'https://fortuna.example');
    });

    test(
      'GivenServerDio_WhenRequestSent_ThenInstanceAddressWithBearer',
      () async {
        final store = InMemoryTokenStore();
        await store.write('a-token');
        final container = ProviderContainer(
          overrides: [
            appConfigProvider.overrideWithValue(_connected),
            coreLibraryProbeProvider.overrideWithValue(
              const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
            ),
            tokenStoreProvider.overrideWithValue(store),
          ],
        );
        addTearDown(container.dispose);
        final stub = ApiStub();
        final dio = container.read(serverDioProvider)..httpClientAdapter = stub;

        await dio.get<void>('/api/sync/changes');

        expect(
          stub.request.uri.toString(),
          'https://fortuna.example/api/sync/changes',
        );
        expect(stub.request.headers['Authorization'], 'Bearer a-token');
      },
    );

    test('GivenServerDio_When402_ThenPaymentSignalCounts', () async {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(_connected),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
          ),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        ],
      );
      addTearDown(container.dispose);
      final dio = container.read(
        serverDioProvider,
      )..httpClientAdapter = CapturingHttpAdapter(refusal('Pay.'), status: 402);
      await failureOf(() => dio.get<void>('/api/sync/changes'));
      expect(container.read(paymentRequiredSignalProvider), 1);
    });
  });
}
