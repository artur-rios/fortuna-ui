import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/core_route.dart';
import 'package:fortuna_ui/core/network/ffi_transport.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/labels/data/label_repository.dart';

/// Records what the boundary was asked, and answers from memory.
class FakeDispatcher implements CoreDispatcher {
  FakeDispatcher({this.answer, this.fail});

  CoreResponse? answer;
  CoreUnavailable? fail;

  final List<String> symbols = [];
  final List<Map<String, Object?>> requests = [];

  @override
  Future<CoreResponse> initialize(String requestJson) async =>
      const CoreResponse(status: 200, body: '');

  @override
  Future<CoreResponse> call(String symbol, String requestJson) async {
    symbols.add(symbol);
    requests.add(jsonDecode(requestJson) as Map<String, Object?>);

    final failure = fail;
    if (failure != null) throw failure;

    return answer ?? const CoreResponse(status: 200, body: '{"success":true}');
  }

  @override
  Future<void> dispose() async {}
}

/// Answers HTTP from memory, for the two-transport comparison.
class StubHttpAdapter implements HttpClientAdapter {
  StubHttpAdapter(this.body, {this.status = 200});

  final String body;
  final int status;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    body,
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

Dio offlineDio(CoreDispatcher dispatcher) =>
    Dio(BaseOptions(baseUrl: 'core://fortuna/'))
      ..httpClientAdapter = FfiHttpClientAdapter(dispatcher);

void main() {
  test('Given the core answers an attachment record '
      'When the app downloads it '
      'Then it receives the decoded bytes with the record\'s content type '
      'and file name', () async {
    final dispatcher = FakeDispatcher(
      answer: CoreResponse(
        status: 200,
        body: jsonEncode({
          'data': {
            'id': 'at1',
            'fileName': 'a.pdf',
            'contentType': 'application/pdf',
            'content': base64Encode([1, 2, 3]),
          },
          'success': true,
        }),
      ),
    );

    final response = await offlineDio(dispatcher).get<List<int>>(
      '/api/attachments/at1',
      options: Options(responseType: ResponseType.bytes),
    );

    expect(dispatcher.symbols, ['fortuna_api_attachments_by_id_get']);
    expect(response.data, [1, 2, 3]);
    expect(response.headers.value('content-type'), 'application/pdf');
    expect(
      response.headers.value('content-disposition'),
      "attachment; filename=a.pdf; filename*=UTF-8''a.pdf",
    );
  });

  test('Given a file name with a space and an accent '
      'When the app downloads it '
      'Then the disposition is the one ASP.NET sends', () async {
    final dispatcher = FakeDispatcher(
      answer: CoreResponse(
        status: 200,
        body: jsonEncode({
          'data': {
            'fileName': 'Recibo março.pdf',
            'contentType': 'application/pdf',
            'content': base64Encode([1]),
          },
          'success': true,
        }),
      ),
    );

    final response = await offlineDio(dispatcher).get<List<int>>(
      '/api/attachments/at1',
      options: Options(responseType: ResponseType.bytes),
    );

    expect(
      response.headers.value('content-disposition'),
      'attachment; filename="Recibo mar_o.pdf"; '
      "filename*=UTF-8''Recibo%20mar%C3%A7o.pdf",
    );
  });

  test(
    'Given a successful answer that holds no file '
    'When the app downloads it '
    'Then it is an error response and not the envelope as file bytes',
    () async {
      final dispatcher = FakeDispatcher(
        answer: const CoreResponse(
          status: 200,
          body: '{"data":{"id":"at1","fileName":"a.pdf"},"success":true}',
        ),
      );

      final response = await offlineDio(dispatcher).get<Map<String, dynamic>>(
        '/api/attachments/at1',
        options: Options(validateStatus: (_) => true),
      );

      expect(response.statusCode, 502);
      expect(response.data!['success'], isFalse);
      expect(
        (response.data!['errors']! as List).first,
        'The core answered an attachment without its file.',
      );
    },
  );

  test('Given the core refuses an attachment read '
      'When the app downloads it '
      'Then the failure reaches it as the core wrote it', () async {
    final dispatcher = FakeDispatcher(
      answer: const CoreResponse(
        status: 404,
        body: '{"success":false,"errors":["The attachment was not found."]}',
      ),
    );

    final response = await offlineDio(dispatcher).get<Map<String, dynamic>>(
      '/api/attachments/at1',
      options: Options(validateStatus: (_) => true),
    );

    expect(response.statusCode, 404);
    expect(response.data!['errors'], ['The attachment was not found.']);
  });

  group('buildCoreRequest', () {
    RequestOptions options({
      String method = 'GET',
      String path = '/api/tags',
      Map<String, dynamic> headers = const {},
      Map<String, dynamic> query = const {},
      Object? data,
    }) => RequestOptions(
      method: method,
      path: path,
      headers: Map.of(headers),
      queryParameters: Map.of(query),
      data: data,
    );

    test('Given a request carrying a bearer token '
        'When the envelope is built '
        'Then the core receives the token without its scheme', () {
      final envelope = buildCoreRequest(
        options(headers: {'Authorization': 'Bearer abc.def.ghi'}),
        const ResolvedRoute(symbol: 's', values: {}),
      );

      expect(envelope['token'], 'abc.def.ghi');
    });

    test('Given a request with no token '
        'When the envelope is built '
        'Then the token is empty rather than absent or null', () {
      final envelope = buildCoreRequest(
        options(),
        const ResolvedRoute(symbol: 's', values: {}),
      );

      expect(envelope['token'], '');
    });

    test('Given a resolved route '
        'When the envelope is built '
        'Then its captured values travel under "route"', () {
      final envelope = buildCoreRequest(
        options(path: '/api/accounts/abc'),
        const ResolvedRoute(symbol: 's', values: {'id': 'abc'}),
      );

      expect(envelope['route'], {'id': 'abc'});
    });

    test('Given query parameters '
        'When the envelope is built '
        'Then they travel under "query" and a null is dropped', () {
      final envelope = buildCoreRequest(
        options(query: {'page': 2, 'includeDeleted': true, 'q': null}),
        const ResolvedRoute(symbol: 's', values: {}),
      );

      expect(envelope['query'], {'page': 2, 'includeDeleted': true});
    });

    test('Given a repeated query parameter '
        'When the envelope is built '
        'Then it stays a list rather than being flattened', () {
      final envelope = buildCoreRequest(
        options(
          query: {
            'tag': ['a', 'b'],
          },
        ),
        const ResolvedRoute(symbol: 's', values: {}),
      );

      expect((envelope['query']! as Map)['tag'], ['a', 'b']);
    });

    test('Given a body carrying a monetary amount as a decimal string '
        'When the envelope is built '
        'Then the amount travels unchanged, never through a double '
        '(UC-02 step 4, FR-DA-11)', () {
      final envelope = buildCoreRequest(
        options(
          method: 'POST',
          path: '/api/transactions',
          data: {'amount': '8017.61', 'currency': 'BRL'},
        ),
        const ResolvedRoute(symbol: 's', values: {}),
      );

      final body = envelope['body']! as Map;
      expect(body['amount'], '8017.61');
      expect(body['amount'], isA<String>());
      // The exact figure that a double would have corrupted.
      expect(jsonEncode(envelope), contains('"8017.61"'));
    });

    test('Given a body already encoded as a JSON string '
        'When the envelope is built '
        'Then it is carried as an object rather than as a quoted string', () {
      final envelope = buildCoreRequest(
        options(method: 'POST', data: '{"amount":"1.005"}'),
        const ResolvedRoute(symbol: 's', values: {}),
      );

      expect(envelope['body'], {'amount': '1.005'});
    });

    test('Given a request with no body '
        'When the envelope is built '
        'Then no body key is sent at all', () {
      final envelope = buildCoreRequest(
        options(),
        const ResolvedRoute(symbol: 's', values: {}),
      );

      expect(envelope.containsKey('body'), isFalse);
    });
  });

  group('FfiHttpClientAdapter', () {
    test('Given a route the core serves '
        'When a request is made '
        'Then it reaches the matching symbol and the answer comes back '
        '(UC-02 main flow)', () async {
      final dispatcher = FakeDispatcher(
        answer: const CoreResponse(
          status: 200,
          body: '{"data":[],"success":true}',
        ),
      );

      final response = await offlineDio(dispatcher)
          .get<Map<String, dynamic>>('/api/tags');

      expect(dispatcher.symbols, ['fortuna_api_tags_get']);
      expect(response.statusCode, 200);
      expect(response.data, {'data': <Object?>[], 'success': true});
    });

    test('Given a route the core does not export '
        'When a request is made '
        'Then it is refused as unavailable offline and the core is never '
        'called', () async {
      final dispatcher = FakeDispatcher();
      final dio = offlineDio(dispatcher);

      final response = await dio.post<Map<String, dynamic>>(
        '/api/auth/login',
        data: const {'email': 'someone@example.com'},
        options: Options(validateStatus: (_) => true),
      );

      expect(response.statusCode, 501);
      expect(
        (response.data!['errors']! as List).first,
        contains('not available offline'),
      );
      expect(dispatcher.symbols, isEmpty);
    });

    test('Given the core answers FORTUNA_STATUS_NOT_IMPLEMENTED '
        'When a request is made '
        'Then the 501 and its envelope reach dio unchanged', () async {
      const body =
          '{"data":null,"messages":[],"errors":["POST /api/transfers is not '
          'available offline. Transfers are not implemented by the native '
          'core."],"success":false}';
      final dispatcher = FakeDispatcher(
        answer: const CoreResponse(status: 501, body: body),
      );

      final response = await offlineDio(dispatcher).post<Map<String, dynamic>>(
        '/api/transfers',
        data: const {'amount': '10'},
        options: Options(validateStatus: (_) => true),
      );

      expect(dispatcher.symbols, ['fortuna_api_transfers_post']);
      expect(response.statusCode, 501);
      expect(response.data, jsonDecode(body));
    });

    test('Given a multipart upload '
        'When it is made offline '
        "Then the core receives the form's fields with the file as base64 content", () async {
      final dispatcher = FakeDispatcher();
      final bytes = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 0xFF]);

      final response = await offlineDio(dispatcher).post<Map<String, dynamic>>(
        '/api/imports/excel',
        data: FormData.fromMap({
          'File': MultipartFile.fromBytes(bytes, filename: 'statement.xlsx'),
          'TargetId': 'abc',
          'TargetType': '1',
        }),
        options: Options(validateStatus: (_) => true),
      );

      expect(response.statusCode, 200);
      expect(dispatcher.symbols, ['fortuna_api_imports_excel_post']);
      expect(dispatcher.requests.single['body'], {
        'TargetId': 'abc',
        'TargetType': '1',
        'fileName': 'statement.xlsx',
        // The part's type, as it would go over HTTP: dio infers it from the name.
        'contentType':
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'content': base64Encode(bytes),
      });
    });

    test('Given a multipart upload with a stated content type '
        'When it is made offline '
        'Then the content type travels beside the file', () async {
      final dispatcher = FakeDispatcher();

      await offlineDio(dispatcher).post<Map<String, dynamic>>(
        '/api/transactions/t-1/attachments',
        data: FormData.fromMap({
          'File': MultipartFile.fromBytes(
            [1, 2, 3],
            filename: 'receipt.pdf',
            contentType: DioMediaType('application', 'pdf'),
          ),
        }),
        options: Options(validateStatus: (_) => true),
      );

      expect(dispatcher.requests.single['body'], {
        'fileName': 'receipt.pdf',
        'contentType': 'application/pdf',
        'content': base64Encode([1, 2, 3]),
      });
    });

    test(
      'Given a multipart upload of more than one file '
      'When it is made offline '
      'Then it is refused with a reason and the core is never called',
      () async {
        final dispatcher = FakeDispatcher();

        final response = await offlineDio(dispatcher)
            .post<Map<String, dynamic>>(
              '/api/imports/excel',
              data: FormData.fromMap({
                'File': [
                  MultipartFile.fromBytes([1], filename: 'a.xlsx'),
                  MultipartFile.fromBytes([2], filename: 'b.xlsx'),
                ],
              }),
              options: Options(validateStatus: (_) => true),
            );

        expect(response.statusCode, 501);
        expect(
          (response.data!['errors']! as List).first,
          'Only one file can be uploaded offline: POST /api/imports/excel.',
        );
        expect(dispatcher.symbols, isEmpty);
      },
    );

    test('Given the core cannot be reached '
        'When a request is made '
        'Then a failure response says so and no exception escapes '
        '(UC-02 AF-01)', () async {
      final dispatcher = FakeDispatcher(
        fail: const CoreUnavailable('The core could not be loaded.'),
      );

      final response = await offlineDio(dispatcher).get<Map<String, dynamic>>(
        '/api/tags',
        options: Options(validateStatus: (_) => true),
      );

      expect(response.statusCode, 503);
      expect(
        (response.data!['errors']! as List).first,
        'Fortuna could not start its local core. Restart Fortuna, or connect '
        'to an instance.',
      );
    });

    test('Given the web worker could not be started '
        'When a request is made '
        "Then the user is told the core could not start, not the browser's "
        'error', () async {
      final dispatcher = FakeDispatcher(
        fail: const CoreUnavailable(
          'The core worker could not be started: SecurityError: Failed to '
          "construct 'Worker'.",
        ),
      );

      final response = await offlineDio(dispatcher).get<Map<String, dynamic>>(
        '/api/tags',
        options: Options(validateStatus: (_) => true),
      );

      expect(response.statusCode, 503);
      final said = (response.data!['errors']! as List).first as String;
      expect(
        said,
        'Fortuna could not start its local core. Restart Fortuna, or connect '
        'to an instance.',
      );
      expect(said, isNot(contains('SecurityError')));
    });

    test('Given a core that is unavailable in each way '
        'When a request is made '
        'Then it answers 503 with what the user can do, never the raw '
        'reason (FR-CF-12)', () async {
      const said = {
        CoreUnavailableKind.unavailable:
            'Fortuna could not start its local core. Restart Fortuna, or '
            'connect to an instance.',
        CoreUnavailableKind.openElsewhere:
            'Fortuna is open in another tab. Close it there, then select Try '
            'again.',
        CoreUnavailableKind.storageUnavailable:
            "This browser cannot keep Fortuna's data here, for example in a "
            'private window. Use a regular window, or connect to an instance.',
        CoreUnavailableKind.crashed:
            'Fortuna had a problem and restarted. Try again.',
      };
      for (final kind in CoreUnavailableKind.values) {
        final dispatcher = FakeDispatcher(
          fail: CoreUnavailable('The core is ${kind.name}.', kind: kind),
        );

        final response = await offlineDio(dispatcher).get<Map<String, dynamic>>(
          '/api/tags',
          options: Options(validateStatus: (_) => true),
        );

        expect(response.statusCode, 503, reason: kind.name);
        expect((response.data!['errors']! as List).first, said[kind]);
      }
    });

    test('Given the web core crashed with a panic '
        'When a request is made '
        'Then the user is told it restarted, not the panic', () async {
      final dispatcher = FakeDispatcher(
        fail: const CoreUnavailable(
          'panicked at src/lib.rs:42:7: called `Option::unwrap()` on a '
          '`None` value',
          kind: CoreUnavailableKind.crashed,
        ),
      );

      final response = await offlineDio(dispatcher).get<Map<String, dynamic>>(
        '/api/tags',
        options: Options(validateStatus: (_) => true),
      );

      expect(response.statusCode, 503);
      expect(
        (response.data!['errors']! as List).first,
        'Fortuna had a problem and restarted. Try again.',
      );
    });

    test(
      'Given the core refuses the operation '
      'When it answers with its own reason '
      'Then that reason reaches the caller unaltered (UC-02 AF-02, AF-03)',
      () async {
        final dispatcher = FakeDispatcher(
          answer: const CoreResponse(
            status: 400,
            body:
                '{"data":null,"messages":[],'
                '"errors":["A transaction needs a category."],"success":false}',
          ),
        );

        final response = await offlineDio(dispatcher)
            .post<Map<String, dynamic>>(
              '/api/transactions',
              data: const {'amount': '10.00'},
              options: Options(validateStatus: (_) => true),
            );

        // AF-03: the client believed this valid; the core's answer stands.
        expect(response.statusCode, 400);
        expect(
          (response.data!['errors']! as List).first,
          'A transaction needs a category.',
        );
      },
    );

    test('Given the same answer over either transport '
        'When a caller reads it '
        'Then it reads identically (UC-02, FR-DA-03)', () async {
      const body = '{"data":[{"id":"1","name":"Groceries"}],"success":true}';

      final overHttp = Dio(BaseOptions(baseUrl: 'https://fortuna.example'))
        ..httpClientAdapter = StubHttpAdapter(body);
      final overFfi = offlineDio(
        FakeDispatcher(answer: const CoreResponse(status: 200, body: body)),
      );

      final fromHttp = await overHttp.get<Map<String, dynamic>>('/api/tags');
      final fromFfi = await overFfi.get<Map<String, dynamic>>('/api/tags');

      expect(fromFfi.data, fromHttp.data);
      expect(fromFfi.statusCode, fromHttp.statusCode);
    });

    test('Given a response carrying a field the contract does not declare '
        'When a repository reads it '
        'Then it fails the way a malformed answer fails, rather than crashing '
        'or being read in part (UC-02 AF-07)', () async {
      final dispatcher = FakeDispatcher(
        answer: const CoreResponse(
          status: 200,
          body:
              '{"data":{"tags":[],"pageNumber":1,"pageSize":100,'
              '"totalPages":1},"messages":[],"errors":[],"success":true,'
              '"aFieldFromALaterContract":42}',
        ),
      );

      final result = await HttpTagRepository.fromDio(offlineDio(dispatcher))
          .list();

      expect(
        result,
        const Failure<List<Label>>(
          message: 'The request could not be completed.',
          kind: FailureKind.unreachable,
        ),
      );
    });

    test('Given the same answer without the undeclared field '
        'When a repository reads it '
        'Then it is read', () async {
      final dispatcher = FakeDispatcher(
        answer: const CoreResponse(
          status: 200,
          body:
              '{"data":{"tags":[{"id":"t1","name":"Trips","isDeleted":false}],'
              '"pageNumber":1,"pageSize":100,"totalPages":1},'
              '"messages":[],"errors":[],"success":true}',
        ),
      );

      final result = await HttpTagRepository.fromDio(offlineDio(dispatcher))
          .list();

      final labels = (result as Success<List<Label>>).value;
      expect(
        [for (final label in labels) (label.id, label.name)],
        [('t1', 'Trips')],
      );
    });

    test('Given a request with a route value that needs encoding '
        'When it is dispatched '
        'Then the core receives the decoded value', () async {
      final dispatcher = FakeDispatcher();

      await offlineDio(dispatcher)
          .get<Map<String, dynamic>>('/api/currencies/BRL');

      expect(dispatcher.requests.single['route'], {'code': 'BRL'});
    });
  });
}
