import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/local_copy/data/sync_server_repository.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';

import '../../../support/api_stub.dart';

OutboxEntry _entry({
  String method = 'PUT',
  String route = '/api/transactions/abc',
  Object? query,
  Object? body,
  OutboxUpload? upload,
  Map<String, String> assigned = const {},
  Map<String, int> base = const {},
  int? ifMatch,
}) => OutboxEntry(
  sequence: 7,
  replayId: 'replay-1',
  method: method,
  route: route,
  query: query,
  body: body,
  upload: upload,
  assignedIds: assigned,
  baseVersions: base,
  ifMatch: ifMatch,
  madeAt: 't',
);

ResponseBody _ok(Map<String, String> headers, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(envelope(null)),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        for (final e in headers.entries) e.key: [e.value],
      },
    );

const _versions = {
  'fortuna-versions':
      '{"versions":{"abc":43,"n1":2},"purged":["p1"],"observed":["o1"]}',
};

/// A stub that also keeps the bytes the request put on the wire.
class _WireStub extends ApiStub {
  _WireStub(super.answer);

  final wire = <int>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        wire.addAll(chunk);
      }
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

bool _contains(List<int> haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length && match; j++) {
      match = haystack[i + j] == needle[j];
    }
    if (match) return true;
  }
  return false;
}

SyncServerRepository _repo(ApiStub stub) => HttpSyncServerRepository(stub.dio);

Future<SendOutcome> _send(
  ApiStub stub,
  OutboxEntry entry, {
  String copyCursor = 'cursor-1',
  String? replayId,
  int? baseVersion,
}) => _repo(stub).send(
  entry,
  copyCursor: copyCursor,
  replayId: replayId,
  baseVersion: baseVersion,
);

void main() {
  group('send (FR-SY-10, contract 2)', () {
    test(
      'GivenUpdateEntry_WhenSent_ThenReplayAssignedIdsAndIfMatchHeaders',
      () async {
        final stub = ApiStub((_) => _ok(_versions));
        await _send(
          stub,
          _entry(
            assigned: {'id': 'abc'},
            base: {'abc': 42},
            ifMatch: 42,
            body: {'a': 1},
          ),
        );
        final r = stub.request;
        expect(r.method, 'PUT');
        expect(r.path, '/api/transactions/abc');
        expect(r.headers['Fortuna-Replay-Id'], 'replay-1');
        expect(jsonDecode(r.headers['Fortuna-Assigned-Ids']! as String), {
          'id': 'abc',
        });
        expect(r.headers['If-Match'], '"42"');
      },
    );

    test('GivenACopyCursor_WhenSent_ThenFortunaCopyCursorCarriesIt', () async {
      final stub = ApiStub((_) => _ok(_versions));
      await _send(stub, _entry(), copyCursor: 'MTIzOjQ1Ng');
      expect(stub.request.headers['Fortuna-Copy-Cursor'], 'MTIzOjQ1Ng');
      expect(stub.request.headers['Fortuna-Replay-Id'], 'replay-1');
    });

    test('GivenIfMatch_WhenSent_ThenSentAsGivenNeverFromThePath', () async {
      final stub = ApiStub((_) => _ok(_versions));
      await _send(
        stub,
        _entry(route: '/api/transactions/9b1/other/77', ifMatch: 5),
      );
      expect(stub.request.headers['If-Match'], '"5"');
    });

    test('GivenNullIfMatch_WhenSent_ThenNoIfMatchHeader', () async {
      final stub = ApiStub((_) => _ok(_versions));
      await _send(stub, _entry(method: 'POST'));
      expect(stub.request.headers.containsKey('If-Match'), isFalse);
      expect(stub.request.headers.containsKey('Fortuna-Assigned-Ids'), isFalse);
    });

    test('GivenBodyWithDecimalAndNull_WhenSent_ThenBodySentVerbatim', () async {
      final stub = ApiStub((_) => _ok(_versions));
      final body = {'amount': 1.50, 'note': null, 'on': '2026-12-20T10:00:00Z'};
      await _send(stub, _entry(method: 'POST', body: body));
      expect(stub.body, isA<String>());
      expect(stub.body, jsonEncode(body));
    });

    test('GivenUploadEntry_WhenSent_ThenMultipartWithCapitalFileFieldNameTypeAndBytes', () async {
      final stub = ApiStub((_) => _ok(_versions));
      await _send(
        stub,
        _entry(
          method: 'POST',
          route: '/api/transactions/abc/attachments',
          body: {'description': 'receipt'},
          upload: OutboxUpload(
            fileName: 'a.png',
            contentType: 'image/png',
            content: base64Encode([0, 1, 2]),
          ),
        ),
      );
      final data = stub.body! as FormData;
      expect(
        {for (final f in data.fields) f.key: f.value},
        {'description': 'receipt'},
      );
      expect(data.files.single.key, 'File');
      final file = data.files.single.value;
      expect(file.filename, 'a.png');
      expect(file.contentType.toString(), 'image/png');
      expect(file.length, 3);
    });

    test('GivenUploadEntry_WhenSent_ThenFileBytesReachTheWire', () async {
      final stub = _WireStub((_) => _ok(_versions));
      await _send(
        stub,
        _entry(
          method: 'POST',
          route: '/api/transactions/abc/attachments',
          upload: OutboxUpload(
            fileName: 'a.bin',
            contentType: 'application/octet-stream',
            content: base64Encode([0xff, 0xfe, 0x01, 0x80]),
          ),
        ),
      );
      expect(_contains(stub.wire, [0xff, 0xfe, 0x01, 0x80]), isTrue);
    });

    test(
      'GivenAccentedRoleName_WhenSent_ThenAssignedIdsHeaderIsAsciiJson',
      () async {
        final assigned = {
          'id': 'abc',
          'counterparty:PÃO DE AÇÚCAR': 'g1',
          'tag:\u{1F600}x': 'g2',
          'tag:日本': 'g3',
        };
        final stub = ApiStub((_) => _ok(_versions));
        await _send(stub, _entry(assigned: assigned));
        final header = stub.request.headers['Fortuna-Assigned-Ids']! as String;
        expect(header.codeUnits.every((c) => c < 0x80), isTrue);
        expect(jsonDecode(header), assigned);
        expect(header, contains(r'\ud83d\ude00'));
      },
    );

    test(
      'GivenMultiValuedVersionsHeader_WhenSent_ThenStoppedServerProblem',
      () async {
        final stub = ApiStub(
          (_) => ResponseBody.fromString(
            jsonEncode(envelope(null)),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
              'fortuna-versions': ['{"versions":{}}', '{"versions":{}}'],
            },
          ),
        );
        final out = await _send(stub, _entry());
        expect((out as SendStopped).reason, SyncStop.serverProblem);
      },
    );

    test(
      'GivenBadUpload_WhenSent_ThenRefused400WithMessageAndNoRequest',
      () async {
        for (final upload in [
          const OutboxUpload(
            fileName: 'a',
            contentType: 'image/png',
            content: '!!not base64!!',
          ),
          OutboxUpload(
            fileName: 'a',
            contentType: 'not a media type',
            content: base64Encode([1]),
          ),
        ]) {
          final stub = ApiStub((_) => _ok(_versions));
          final out = await _send(stub, _entry(method: 'POST', upload: upload));
          final refused = out as SendRefused;
          expect(refused.status, 400);
          expect(refused.code, isNull);
          expect(refused.message.trim(), isNotEmpty);
          expect(stub.requests, isEmpty);
        }
      },
    );

    test('GivenOkWithHeaders_WhenSent_ThenSettledWithVersionsPurgedObservedSuperseded', () async {
      final stub = ApiStub(
        (_) => _ok({..._versions, 'fortuna-superseded': '{"dev1":"srv1"}'}),
      );
      final out = await _send(stub, _entry());
      final settled = out as SendSettled;
      expect(settled.replayed, isFalse);
      expect(settled.headers.versions, {'abc': 43, 'n1': 2});
      expect(settled.headers.purged, ['p1']);
      expect(settled.headers.observed, ['o1']);
      expect(settled.headers.superseded, {'dev1': 'srv1'});
      expect(settled.headers.records, isEmpty);
      expect(settled.headers.range, isNull);
    });

    test('GivenRangeAnswer_WhenSent_ThenSettledWithRange', () async {
      final stub = ApiStub(
        (_) =>
            _ok({'fortuna-versions': '{"range":{"after":"c1","through":90}}'}),
      );
      final settled = await _send(stub, _entry()) as SendSettled;
      expect(settled.headers.range!.after, 'c1');
      expect(settled.headers.range!.through, 90);
      expect(settled.headers.versions, isEmpty);
      expect(settled.headers.records, isEmpty);
    });

    test('GivenReplayedAnswer_WhenSent_ThenSettledReplayed', () async {
      final stub = ApiStub(
        (_) => _ok({..._versions, 'fortuna-replayed': 'true'}),
      );
      final settled = await _send(stub, _entry()) as SendSettled;
      expect(settled.replayed, isTrue);
    });

    test(
      'GivenOkWithoutVersionsHeader_WhenSent_ThenStoppedServerProblem (M2)',
      () async {
        final stub = ApiStub((_) => _ok({}));
        final out = await _send(stub, _entry());
        expect((out as SendStopped).reason, SyncStop.serverProblem);
        expect(out.message, 'The server does not keep local copies.');
      },
    );

    test(
      'GivenMalformedVersionsHeader_WhenSent_ThenStoppedServerProblem (M2)',
      () async {
        for (final headers in [
          {'fortuna-versions': 'not json'},
          {'fortuna-versions': '{"versions":{"a":"x"}}'},
          {..._versions, 'fortuna-superseded': '{oops'},
        ]) {
          final stub = ApiStub((_) => _ok(headers));
          final out = await _send(stub, _entry());
          expect(out, isA<SendStopped>());
          expect((out as SendStopped).reason, SyncStop.serverProblem);
        }
      },
    );

    for (final status in refusedStatuses.toList()..sort()) {
      test('GivenEachRefusedStatus_WhenSent_ThenRefusedWithCodeAndApiMessage '
          '($status)', () async {
        final stub = ApiStub(
          (_) => json(status, {
            'success': false,
            'data': {'code': 'some-code'},
            'messages': <String>[],
            'errors': ['First reason.', 'Second reason.'],
          }),
        );
        final out = await _send(stub, _entry());
        final refused = out as SendRefused;
        expect(refused.status, status);
        expect(refused.code, 'some-code');
        expect(refused.message, 'First reason.');
      });
    }

    test(
      'GivenA409CopyAccountErased_WhenSent_ThenStoppedAccountErased',
      () async {
        final stub = ApiStub(
          (_) => json(409, {
            'success': false,
            'data': {'code': 'copy-account-erased'},
            'messages': <String>[],
            'errors': ['This copy belongs to an account that was erased.'],
          }),
        );
        final out = await _send(stub, _entry());
        expect(out, isA<SendStopped>(), reason: 'never a conflict');
        final stopped = out as SendStopped;
        expect(stopped.reason, SyncStop.accountErased);
        expect(
          stopped.message,
          'This copy belongs to an account that was erased.',
        );
      },
    );

    test('GivenA400InvalidCursor_WhenSent_ThenStoppedServerProblemNever'
        'AConflict', () async {
      final stub = ApiStub(
        (_) => json(400, {
          'success': false,
          'data': {'code': 'invalid-cursor'},
          'messages': <String>[],
          'errors': [
            'The Fortuna-Copy-Cursor header is missing or is not a cursor.',
          ],
        }),
      );
      final out = await _send(stub, _entry());
      expect(out, isA<SendStopped>());
      final stopped = out as SendStopped;
      expect(stopped.reason, SyncStop.serverProblem);
      expect(
        stopped.message,
        'The Fortuna-Copy-Cursor header is missing or is not a cursor.',
      );
    });

    test('GivenA409WithAnotherCode_WhenSent_ThenStillRefused', () async {
      final stub = ApiStub(
        (_) => json(409, {
          'success': false,
          'data': {'code': 'id-taken'},
          'messages': <String>[],
          'errors': ['This id is taken.'],
        }),
      );
      final refused = await _send(stub, _entry()) as SendRefused;
      expect(refused.status, 409);
      expect(refused.code, 'id-taken');
      expect(refused.message, 'This id is taken.');
    });

    test(
      'GivenRefusedWithBlankFirstError_WhenSent_ThenFailureMessage',
      () async {
        final stub = ApiStub(
          (_) => json(412, {
            'success': false,
            'data': null,
            'errors': ['  ', 'Second.'],
          }),
        );
        final refused = await _send(stub, _entry()) as SendRefused;
        expect(refused.code, isNull);
        expect(refused.message, 'Second.');
      },
    );

    test('GivenNoResponseOrTimeout_WhenSent_ThenStoppedUnreachable', () async {
      final answers = <StubAnswer>[
        unreachable,
        (r) => throw DioException(
          requestOptions: r,
          type: DioExceptionType.receiveTimeout,
        ),
      ];
      for (final answer in answers) {
        final out = await _send(ApiStub(answer), _entry());
        expect(out, isA<SendStopped>());
        expect((out as SendStopped).reason, SyncStop.unreachable);
        expect(out.message, isNotEmpty);
      }
    });

    test(
      'GivenServerAnswered503429Or500_WhenSent_ThenStoppedServerProblem (M2)',
      () async {
        final answers = <StubAnswer>[
          (_) => refusal(503, ['Down.']),
          (_) => refusal(429, ['Slow down.']),
          (_) => refusal(500, ['Boom.']),
        ];
        for (final answer in answers) {
          final out = await _send(ApiStub(answer), _entry());
          expect(out, isA<SendStopped>());
          expect((out as SendStopped).reason, SyncStop.serverProblem);
          expect(out.message, isNotEmpty);
        }
      },
    );

    test('Given401_WhenSent_ThenStoppedSignIn', () async {
      final out = await _send(ApiStub((_) => refusal(401, ['No.'])), _entry());
      expect((out as SendStopped).reason, SyncStop.signIn);
    });

    test('Given402_WhenSent_ThenStoppedPayment', () async {
      final out = await _send(ApiStub((_) => refusal(402, ['Pay.'])), _entry());
      expect((out as SendStopped).reason, SyncStop.payment);
    });

    test('GivenRedoBaseVersion_WhenSent_ThenIfMatchFromOverride', () async {
      final stub = ApiStub((_) => _ok(_versions));
      await _send(
        stub,
        _entry(ifMatch: 5),
        baseVersion: 99,
        replayId: 'redo-2',
      );
      expect(stub.request.headers['If-Match'], '"99"');
      expect(stub.request.headers['Fortuna-Replay-Id'], 'redo-2');
    });
  });

  group('reads', () {
    test(
      'Given500Ids_WhenRecordsRead_ThenCallsOf200200And100InOrder',
      () async {
        final ids = [for (var i = 0; i < 500; i++) 'id$i'];
        final stub = ApiStub((r) {
          final asked = (r.queryParameters['ids'] as String).split(',');
          return json(
            200,
            envelope({
              'records': [
                for (final id in asked) {'id': id, 'kind': 'upsert'},
              ],
            }),
          );
        });
        final result = await _repo(stub).records(ids);
        final sizes = [
          for (final r in stub.requests)
            (r.queryParameters['ids'] as String).split(',').length,
        ];
        expect(sizes, [200, 200, 100]);
        expect(stub.requests.first.path, '/api/sync/records');
        final records = (result as Success<List<Map<String, Object?>>>).value;
        expect([for (final r in records) r['id']], ids);
      },
    );

    test(
      'GivenMalformedRecord_WhenRecordsRead_ThenUnreadableFailure',
      () async {
        final stub = ApiStub.data({
          'records': ['not an object'],
        });
        final result = await _repo(stub).records(['a']);
        expect(result, isA<Failure<List<Map<String, Object?>>>>());
      },
    );

    test('GivenNoIds_WhenRecordsRead_ThenNoCall', () async {
      final stub = ApiStub();
      final result = await _repo(stub).records(const []);
      expect((result as Success<List<Map<String, Object?>>>).value, isEmpty);
      expect(stub.requests, isEmpty);
    });

    test(
      'GivenCursorAndLimit_WhenChangesRead_ThenQueryAndDataReturned',
      () async {
        final stub = ApiStub.data({
          'changes': [],
          'cursor': 'c2',
          'hasMore': false,
        });
        final result = await _repo(stub).changes(after: 'c1');
        expect(stub.request.path, '/api/sync/changes');
        expect(stub.request.queryParameters, {'after': 'c1', 'limit': 500});
        expect((result as Success<Map<String, Object?>>).value['cursor'], 'c2');
      },
    );

    test(
      'GivenExpiredCursor_WhenChangesRead_ThenFailureCodeCursorExpired',
      () async {
        final stub = ApiStub(
          (_) => json(410, {
            'success': false,
            'data': {'code': 'cursor-expired'},
            'errors': ['Expired.'],
          }),
        );
        final result = await _repo(stub).changes(after: 'old');
        expect(
          (result as Failure<Map<String, Object?>>).code,
          'cursor-expired',
        );
      },
    );

    test(
      'GivenSyncOff404_WhenChangesRead_ThenFailureNotFoundWithNoCode',
      () async {
        final stub = ApiStub((_) => refusal(404, ['Not found.']));
        final result = await _repo(stub).changes();
        final failure = result as Failure<Map<String, Object?>>;
        expect(failure.kind, FailureKind.notFound);
        expect(failure.code, isNull);
      },
    );

    test('GivenAttachment_WhenFetched_ThenBytes', () async {
      final stub = ApiStub((_) => download([1, 2, 3]));
      final result = await _repo(stub).attachment('a b');
      expect(stub.request.path, '/api/attachments/a%20b');
      expect((result as Success<Uint8List>).value, [1, 2, 3]);
    });
  });
}
