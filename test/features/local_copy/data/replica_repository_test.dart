import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_repository.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';

import '../../../support/api_stub.dart';

Map<String, Object?> _sent(ApiStub stub) =>
    jsonDecode(stub.body! as String) as Map<String, Object?>;

OutboxEntry _entry({
  Map<String, String> assigned = const {},
  Map<String, int> base = const {},
}) => OutboxEntry(
  sequence: 7,
  replayId: 'r',
  method: 'POST',
  route: '/api/x',
  query: null,
  body: null,
  upload: null,
  assignedIds: assigned,
  baseVersions: base,
  ifMatch: null,
  madeAt: 't',
);

Headers _headers(Map<String, String> values) => Headers.fromMap({
  for (final e in values.entries) e.key: [e.value],
});

HttpReplicaRepository _repo(ApiStub stub) =>
    HttpReplicaRepository.fromDio(stub.dio);

Map<String, Object?> _entryJson(int sequence, {int? ifMatch}) => {
  'sequence': sequence,
  'replayId': 'r$sequence',
  'method': 'PUT',
  'route': '/api/transactions/abc',
  'query': null,
  'body': {'amount': '1.50'},
  'upload': sequence == 2
      ? {'fileName': 'a.png', 'contentType': 'image/png', 'content': 'AAEC'}
      : null,
  'assignedIds': {'id': 'abc'},
  'baseVersions': {'abc': 42},
  'ifMatch': ifMatch,
  'madeAt': '2026-12-20T10:00:00Z',
};

void main() {
  group('HttpReplicaRepository (FR-SY, contract 4)', () {
    test('GivenOutboxPage_WhenRead_ThenEntriesInOrderWithUploadAssignedIdsBaseVersionsAndIfMatch', () async {
      final stub = ApiStub.data({
        'entries': [_entryJson(1, ifMatch: 42), _entryJson(2)],
      });
      final result = await _repo(stub).outbox();

      final entries = (result as Success<List<OutboxEntry>>).value;
      expect(entries.map((e) => e.sequence), [1, 2]);
      expect(entries[0].ifMatch, 42);
      expect(entries[0].upload, isNull);
      expect(entries[0].baseVersions, {'abc': 42});
      expect(entries[0].baseVersions['abc'], isA<int>());
      expect(entries[0].assignedIds, {'id': 'abc'});
      expect(entries[1].ifMatch, isNull);
      expect(entries[1].upload!.fileName, 'a.png');
      expect(entries[1].upload!.content, 'AAEC');
      expect(stub.request.queryParameters['limit'], 100);
      expect(stub.request.path, '/api/replica/outbox');
    });

    test('GivenServerHeaders_WhenSettled_ThenBodyIsVersionsPurgedSupersededRecords', () async {
      final stub = ApiStub();
      final headers = SettleHeaders.fromResponseHeaders(
        _headers({
          'fortuna-versions':
              '{"versions":{"a":5},"purged":["p"],"observed":[]}',
          'fortuna-superseded': '{"d":"s"}',
        }),
      );

      final result = await _repo(stub).settle(7, headers);

      expect(result, isA<Success<void>>());
      expect(stub.request.method, 'POST');
      expect(stub.request.path, '/api/replica/outbox/7/settle');
      expect(_sent(stub), {
        'versions': {'a': 5},
        'purged': ['p'],
        'superseded': {'d': 's'},
        'records': <Object?>[],
      });
    });

    test('GivenNoSupersededHeader_WhenParsed_ThenEmptyMap', () {
      final headers = SettleHeaders.fromResponseHeaders(
        _headers({'fortuna-versions': '{"versions":{},"purged":[]}'}),
      );
      expect(headers.superseded, isEmpty);
    });

    test('GivenAHeaderThatIsNotAnObject_WhenParsed_ThenFormatException '
        '(M3)', () {
      for (final header in ['fortuna-versions', 'fortuna-superseded']) {
        for (final text in ['[]', '"x"', '3', 'null']) {
          expect(
            () => SettleHeaders.fromResponseHeaders(_headers({header: text})),
            throwsFormatException,
            reason: '$header: $text',
          );
        }
      }
    });

    test('GivenRangeHeader_WhenParsed_ThenRangeSetAndListsEmpty', () {
      final headers = SettleHeaders.fromResponseHeaders(
        _headers({'fortuna-versions': '{"range":{"after":"c1","through":9}}'}),
      );
      expect(headers.range!.after, 'c1');
      expect(headers.range!.through, 9);
      expect(headers.versions, isEmpty);
      expect(headers.purged, isEmpty);
      expect(headers.observed, isEmpty);
      expect(headers.toJson, throwsStateError);
    });

    test('GivenVersionsBesidesTargetAndCreated_WhenSettled_ThenTheirBodiesAreReadAndSentAsRecords', () async {
      // A card charge: no target, `id` assigned; answered with the
      // statement's version too (R38).
      final headers = SettleHeaders.fromResponseHeaders(
        _headers({
          'fortuna-versions':
              '{"versions":{"charge":3,"statement":4},"purged":[],'
              '"observed":[]}',
        }),
      );
      final entry = _entry(assigned: {'id': 'charge'});

      expect(headers.idsToRead(entry), {'statement'});

      final statement = <String, Object?>{
        'sequence': 4,
        'resource': 'credit-card-statements',
        'id': 'statement',
        'kind': 'upsert',
        'version': 4,
        'record': {'closing': '2026-12-01'},
      };
      final stub = ApiStub();
      await _repo(stub).settle(7, headers.withRecords([statement]));
      expect(_sent(stub)['records'], [statement]);
    });

    test(
      'GivenObservedAssignedId_WhenSettled_ThenItsBodyIsReadAndSentAsRecords',
      () async {
        const id = '11111111-1111-1111-1111-111111111111';
        final repeat = SettleHeaders.fromResponseHeaders(
          _headers({
            'fortuna-versions':
                '{"versions":{"$id":8},"purged":[],"observed":["$id"]}',
          }),
        );
        final plain = SettleHeaders.fromResponseHeaders(
          _headers({
            'fortuna-versions':
                '{"versions":{"$id":8},"purged":[],"observed":[]}',
          }),
        );
        final entry = _entry(assigned: {'id': id});

        expect(repeat.idsToRead(entry), {id});
        expect(plain.idsToRead(entry), isEmpty);

        final change = <String, Object?>{
          'sequence': 8,
          'resource': 'transactions',
          'id': id,
          'kind': 'upsert',
          'version': 8,
          'record': {'a': 1},
        };
        final stub = ApiStub();
        await _repo(stub).settle(7, repeat.withRecords([change]));
        final body = _sent(stub);
        expect(body['records'], [change]);
        expect(body.containsKey('observed'), isFalse);

        final emptyStub = ApiStub();
        await _repo(emptyStub).settle(7, plain);
        expect(_sent(emptyStub)['records'], isEmpty);
      },
    );

    test('GivenSupersededAssignedId_WhenIdsRead_ThenServerIdIsRead', () {
      final headers = SettleHeaders.fromResponseHeaders(
        _headers({
          'fortuna-versions':
              '{"versions":{"s":2},"purged":[],"observed":["s"]}',
          'fortuna-superseded': '{"d":"s"}',
        }),
      );
      final entry = _entry(assigned: {'id': 'd'});
      expect(headers.idsToRead(entry), {'s'});
    });

    test('GivenUnexpandedRange_WhenToJson_ThenStateError', () {
      final headers = SettleHeaders.fromResponseHeaders(
        _headers({'fortuna-versions': '{"range":{"after":"c","through":3}}'}),
      );
      expect(headers.toJson, throwsStateError);
    });

    test('GivenMalformedEntry_WhenOutboxRead_ThenFailureNoThrow', () async {
      final stub = ApiStub.data({
        'entries': [
          {'replayId': 'x'},
        ],
      });
      expect(await _repo(stub).outbox(), isA<Failure<List<OutboxEntry>>>());
    });

    test('GivenNonStringIds_WhenRefused_ThenFailureNoThrow', () async {
      final stub = ApiStub.data({
        'ids': [1, 2],
      });
      final result = await _repo(stub).refuse(1, status: 400, message: 'm');
      expect(result, isA<Failure<List<String>>>());
    });

    test('GivenDataNotAnObject_WhenStateRead_ThenFailure', () async {
      final stub = ApiStub.data(null);
      expect(await _repo(stub).state(), isA<Failure<ReplicaState>>());
    });

    test(
      'GivenRefusal_WhenRefused_ThenStatusCodeMessageSentAndIdsReturned',
      () async {
        final stub = ApiStub.data({
          'ids': ['a', 'b'],
        });
        final result = await _repo(stub)
            .refuse(7, status: 412, code: 'changed-since', message: 'Changed.');

        expect((result as Success<List<String>>).value, ['a', 'b']);
        expect(stub.request.path, '/api/replica/outbox/7/refuse');
        expect(_sent(stub), {
          'status': 412,
          'code': 'changed-since',
          'message': 'Changed.',
        });
      },
    );

    test('GivenPage_WhenChangesApplied_ThenBodyIsThePageVerbatim', () async {
      final stub = ApiStub();
      final page = <String, Object?>{
        'changes': [
          {
            'sequence': 1,
            'resource': 'transactions',
            'id': 'x',
            'kind': 'upsert',
            'version': 1,
            'record': {'date': '2026-12-01T10:00:00Z', 'note': null},
          },
        ],
        'rates': [
          {
            'baseCurrency': 'USD',
            'quoteCurrency': 'BRL',
            'rateDate': '2026-12-01',
            'source': 'published',
            'rate': '5.1234',
          },
        ],
        'cursor': 'c',
        'hasMore': false,
      };
      await _repo(stub).applyChanges(page);

      expect(stub.request.path, '/api/replica/changes');
      expect(_sent(stub), page);
      final sentRate = ((_sent(stub)['rates']! as List).single as Map)['rate'];
      expect(sentRate, '5.1234');
    });

    test('GivenDateTimeInRecord_WhenRecordsApplied_ThenItReachesTheAdapterUnchanged', () async {
      final stub = ApiStub();
      final records = <Map<String, Object?>>[
        {
          'id': 'x',
          'record': {
            'date': '2026-12-01T10:00:00Z',
            'occurredAt': '2026-12-01T00:00:00',
            'note': null,
          },
        },
      ];
      await _repo(stub).applyRecords(records);

      expect(stub.body, isA<String>());
      expect(stub.body, jsonEncode({'records': records}));
      expect(stub.request.path, '/api/replica/records');
    });

    test(
      'GivenPendingEntry_WhenChangesApplied_ThenFailureCodeOutboxNotEmpty',
      () async {
        final stub = ApiStub.json(409, {
          'success': false,
          'data': {'code': 'outbox-not-empty'},
          'messages': <String>[],
          'errors': ['Pending changes.'],
        });
        final result = await _repo(stub).applyChanges({'changes': []});

        final failure = result as Failure<void>;
        expect(failure.code, 'outbox-not-empty');
        expect(failure.message, 'Pending changes.');
      },
    );

    test('GivenNotAReplica_WhenStateRead_ThenFailureCodeNotAReplica', () async {
      final stub = ApiStub.json(409, {
        'success': false,
        'data': {'code': 'not-a-replica'},
        'messages': <String>[],
        'errors': ['Not a replica.'],
      });
      final result = await _repo(stub).state();

      expect((result as Failure<ReplicaState>).code, 'not-a-replica');
    });

    test('GivenStateWithToRefresh_WhenRead_ThenIdsKept', () async {
      final stub = ApiStub.data({
        'serverAddress': 'https://s',
        'subject': 'u',
        'cursor': 'c',
        'pending': 2,
        'conflicts': 1,
        'missingAttachments': 3,
        'toRefresh': ['a', 'b'],
      });
      final state =
          ((await _repo(stub).state()) as Success<ReplicaState>).value;

      expect(state.toRefresh, ['a', 'b']);
      expect(state.pending, 2);
      expect(state.conflicts, 1);
      expect(state.missingAttachments, 3);
      expect(state.cursor, 'c');
    });

    test('GivenOutboxTail_WhenStateRead_ThenTailKept', () async {
      final stub = ApiStub.data({
        'serverAddress': 'https://s',
        'subject': 'u',
        'cursor': 'c',
        'pending': 0,
        'conflicts': 0,
        'missingAttachments': 0,
        'outboxTail': 7,
        'toRefresh': <String>[],
      });
      final state =
          ((await _repo(stub).state()) as Success<ReplicaState>).value;

      expect(state.outboxTail, 7);
    });

    test(
      'GivenDiscardPending_WhenEndedWithoutKeep_ThenBodyCarriesIt',
      () async {
        final stub = ApiStub();
        await _repo(stub).end(keep: false, discardPending: true);

        expect(_sent(stub), {'keep': false, 'discardPending': true});
      },
    );

    test(
      'GivenNoDiscardPending_WhenEndedWithoutKeep_ThenFalseIsSent',
      () async {
        final stub = ApiStub();
        await _repo(stub).end(keep: false);

        expect(_sent(stub), {'keep': false, 'discardPending': false});
      },
    );

    test('GivenForget_WhenCalled_ThenPostsEmptyObject', () async {
      final stub = ApiStub();
      await _repo(stub).forget();

      expect(stub.request.method, 'POST');
      expect(stub.request.path, '/api/replica/forget');
      expect(_sent(stub), <String, Object?>{});
    });

    test('GivenKeep_WhenEnded_ThenBodyKeepTrue', () async {
      final stub = ApiStub();
      await _repo(stub).end(keep: true);

      expect(stub.request.path, '/api/replica/end');
      expect(_sent(stub), {'keep': true});
    });

    test(
      'GivenRedoRefusedAgain_WhenRecorded_ThenPutStatusCodeMessage',
      () async {
        final stub = ApiStub();
        await _repo(
          stub,
        ).refusedAgain('c1', status: 412, code: 'changed-since', message: 'm');

        expect(stub.request.method, 'PUT');
        expect(stub.request.path, '/api/replica/conflicts/c1');
        expect(_sent(stub), {
          'status': 412,
          'code': 'changed-since',
          'message': 'm',
        });
      },
    );

    test('GivenConflicts_WhenRead_ThenEntryAndReasonKept', () async {
      final stub = ApiStub.data({
        'conflicts': [
          {
            ..._entryJson(3),
            'id': 'c1',
            'refusedAt': 't',
            'status': 412,
            'code': 'changed-since',
            'message': 'm',
            'dependsOn': null,
          },
        ],
      });
      final list =
          ((await _repo(stub).conflicts()) as Success<List<ReplicaConflict>>)
              .value;
      expect(list.single.id, 'c1');
      expect(list.single.entry.sequence, 3);
      expect(list.single.code, 'changed-since');
      expect(list.single.dependsOn, isNull);
    });

    test('GivenAttachment_WhenStored_ThenContentIsBase64', () async {
      final stub = ApiStub();
      await _repo(stub).storeAttachment('a1', Uint8List.fromList([0, 1, 2]));
      expect(stub.request.method, 'PUT');
      expect(stub.request.path, '/api/replica/attachments/a1/content');
      expect(_sent(stub), {'content': 'AAEC'});
    });

    test('GivenRedoAccepted_WhenConflictSettled_ThenPostsSupersededAnd'
        'Records (contract 4, conflict settle)', () async {
      final stub = ApiStub();
      final record = {
        'sequence': 9,
        'resource': 'accounts',
        'id': 's1',
        'kind': 'upsert',
        'version': 9,
        'record': {'publicId': 's1', 'at': '2026-12-21T10:00:00Z'},
      };

      final result = await _repo(
        stub,
      ).conflictSettle('c1', superseded: const {'d1': 's1'}, records: [record]);

      expect(result, isA<Success<void>>());
      expect(stub.request.method, 'POST');
      expect(stub.request.path, '/api/replica/conflicts/c1/settle');
      // Exactly the two keys the core takes: any other is refused.
      expect(_sent(stub), {
        'superseded': {'d1': 's1'},
        'records': [record],
      });
    });

    test('GivenConflict_WhenDiscarded_ThenDeleteSent', () async {
      final stub = ApiStub();
      await _repo(stub).discard('c1');
      expect(stub.request.method, 'DELETE');
      expect(stub.request.path, '/api/replica/conflicts/c1');
    });

    test('GivenMissing_WhenRead_ThenIdsAndLimit', () async {
      final stub = ApiStub.data({
        'ids': ['a'],
      });
      final ids =
          ((await _repo(stub).missingAttachments()) as Success<List<String>>)
              .value;
      expect(ids, ['a']);
      expect(stub.request.queryParameters['limit'], 20);
    });
  });
}
