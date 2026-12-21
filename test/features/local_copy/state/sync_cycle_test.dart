import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/data/sync_server_repository.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_cycle.dart';

import '../support/replica_rig.dart';

String _id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

SyncCycle _cycle(
  ReplicaRig rig, {
  Future<bool> Function()? storageLeft,
  List<String>? logs,
}) => SyncCycle(
  replica: rig.replica,
  server: rig.server,
  storageLeft: storageLeft ?? () async => true,
  log: logs?.add,
);

TypeMatcher<CycleDone> _done({int pending = 0, int conflicts = 0}) =>
    isA<CycleDone>()
        .having((o) => o.pending, 'pending', pending)
        .having((o) => o.conflicts, 'conflicts', conflicts);

TypeMatcher<CycleStopped> _stopped(
  SyncStop reason, {
  int pending = 0,
  int conflicts = 0,
}) => isA<CycleStopped>()
    .having((o) => o.reason, 'reason', reason)
    .having((o) => o.pending, 'pending', pending)
    .having((o) => o.conflicts, 'conflicts', conflicts);

const _sendAndSettle = ['send', 'settle', 'refuse', 'records', 'applyRecords'];
const _pull = ['changes', 'applyChanges'];

Uint8List _bytes(int n) => Uint8List.fromList([n, n, n]);

class _Storage implements StorageSafety {
  _Storage(this.estimate);

  final ({int usage, int quota})? estimate;
  int asked = 0;

  @override
  Future<({int usage, int quota})?> storageEstimate() async {
    asked++;
    return estimate;
  }

  @override
  Future<bool> isStoragePersistent() async => true;

  @override
  Future<bool> requestPersistentStorage() async => true;
}

void main() {
  group('SyncCycle: send (UC-58, FR-SY-10, contract 2 and 4)', () {
    test(
      'GivenThreeEntries_WhenRun_ThenSentInOrderSettledThenPulled (UC-58)',
      () async {
        final rig = ReplicaRig()
          ..seed(_id(2), 5)
          ..seed(_id(3), 6);
        rig.replica
          ..write(assignedIds: {'id': _id(1)})
          ..write(
            method: 'PUT',
            route: '/api/transactions/${_id(2)}',
            baseVersions: {_id(2): 5},
          )
          ..write(
            method: 'DELETE',
            route: '/api/transactions/${_id(3)}',
            baseVersions: {_id(3): 6},
          );

        final outcome = await _cycle(rig).run();

        expect(outcome, _done());
        expect(rig.only([..._sendAndSettle, ..._pull]), [
          'send 1',
          'settle 1',
          'send 2',
          'settle 2',
          'send 3',
          'settle 3',
          'changes c0',
          'applyChanges c0',
        ]);
        expect(rig.replica.pending, isEmpty);
        expect(rig.server.sentReplayIds, ['r1', 'r2', 'r3']);
        expect(rig.server.sent, [
          (sequence: 1, route: '/api/transactions', ifMatch: null),
          (sequence: 2, route: '/api/transactions/${_id(2)}', ifMatch: 5),
          (sequence: 3, route: '/api/transactions/${_id(3)}', ifMatch: 6),
        ]);
      },
    );

    test('GivenCreateThenEditQueued_WhenRun_ThenEditSentWithSettledVersionAndSettled (UC-58)', () async {
      final rig = ReplicaRig();
      final a = _id(1);
      rig.replica
        ..write(assignedIds: {'id': a}, body: {'amount': '1.00'})
        ..write(
          method: 'PUT',
          route: '/api/transactions/$a',
          body: {'amount': '2.00'},
          baseVersions: {a: 0},
        );

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      // The version the server gave the create, settled before the edit.
      final created = (rig.replica.settledWith[1]!['versions']! as Map)[a];
      expect(created, isA<int>());
      expect(rig.server.sent, [
        (sequence: 1, route: '/api/transactions', ifMatch: null),
        (sequence: 2, route: '/api/transactions/$a', ifMatch: created),
      ]);
      expect(rig.only(['send', 'settle', 'refuse']), [
        'send 1',
        'settle 1',
        'send 2',
        'settle 2',
      ]);
      expect(rig.replica.conflictList, isEmpty);
    });

    test('GivenLaterEntryNamesSupersededId_WhenRun_ThenSentWithServerIdAndSettled (UC-58)', () async {
      final rig = ReplicaRig();
      final device = _id(1);
      final serverId = _id(2);
      final other = _id(3);
      rig.seed(other, 4);
      rig.server.versions[serverId] = 7;
      rig.server.bodies[serverId] = upsert(serverId, 7);
      rig.replica
        ..write(
          route: '/api/counterparties',
          body: {'name': 'Acme'},
          assignedIds: {'id': device},
        )
        ..write(
          route: '/api/counterparties/$device/merge',
          body: {'into': other},
        );
      rig.server.answers[1] = [
        SendSettled(
          SettleHeaders(
            versions: {serverId: 7},
            superseded: {device: serverId},
          ),
        ),
      ];

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      expect(rig.server.sent.map((s) => s.route), [
        '/api/counterparties',
        '/api/counterparties/$serverId/merge',
      ]);
      expect(rig.only(['send', 'settle', 'refuse']), [
        'send 1',
        'settle 1',
        'send 2',
        'settle 2',
      ]);
      expect(rig.replica.conflictList, isEmpty);
    });

    test('GivenSettleLostBeforeStop_WhenRunAgain_ThenSameReplayIdSettledOnce (Review Focus 1)', () async {
      final rig = ReplicaRig();
      rig.replica
        ..write(assignedIds: {'id': _id(1)})
        ..settleFailures.add(
          failure(FailureKind.serverError, message: coreUnreachableMessage),
        );

      final first = await _cycle(rig).run();
      expect(first, isA<CycleFailed>());
      expect(rig.replica.pending, hasLength(1));

      final second = await _cycle(rig).run();

      expect(second, _done());
      expect(rig.server.sentReplayIds, ['r1', 'r1']);
      expect(rig.server.applied, ['r1']);
      expect(rig.only(['settle']), ['settle 1 failed', 'settle 1']);
      expect(rig.replica.conflictList, isEmpty);
      expect(rig.replica.pending, isEmpty);
    });

    test('GivenSecondEntryUnreachable_WhenRun_ThenFirstSettledSecondKeptStopped (UC-58 AF-01)', () async {
      final rig = ReplicaRig();
      rig.replica
        ..write(assignedIds: {'id': _id(1)})
        ..write(assignedIds: {'id': _id(2)})
        ..write(assignedIds: {'id': _id(3)});
      rig.server.answers[2] = [
        const SendStopped(SyncStop.unreachable, 'The server is unreachable.'),
      ];

      final outcome = await _cycle(rig).run();

      expect(
        outcome,
        _stopped(
          SyncStop.unreachable,
          pending: 2,
        ).having((o) => o.message, 'message', 'The server is unreachable.'),
      );
      expect(rig.only([..._sendAndSettle, ..._pull]), [
        'send 1',
        'settle 1',
        'send 2',
      ]);
      expect(rig.replica.pending.map((e) => e.sequence), [2, 3]);
    });

    test(
      'Given401_WhenRun_ThenStoppedSignInNothingLaterSent (UC-58 AF-02)',
      () async {
        final rig = ReplicaRig();
        rig.replica
          ..write(assignedIds: {'id': _id(1)})
          ..write(assignedIds: {'id': _id(2)});
        rig.server.answers[1] = [
          const SendStopped(SyncStop.signIn, 'Sign in again.'),
        ];

        final outcome = await _cycle(rig).run();

        expect(outcome, _stopped(SyncStop.signIn, pending: 2));
        expect(rig.only([..._sendAndSettle, ..._pull]), ['send 1']);
      },
    );

    test(
      'GivenACopyCursor_WhenRun_ThenEachSendCarriesTheCopysCurrentCursor',
      () async {
        final rig = ReplicaRig();
        rig.replica
          ..cursor = 'c7'
          ..write(assignedIds: {'id': _id(1)});
        rig.server.feed['c7'] = Success(
          feedPage(const [], cursor: 'c8', hasMore: true),
        );
        var reads = 0;
        rig.server.onChanges = () {
          // A write made while the second page is read: sent from c8.
          if (++reads == 2) rig.replica.write(assignedIds: {'id': _id(2)});
        };

        final outcome = await _cycle(rig).run();

        expect(outcome, _done());
        expect(rig.only(['send']), ['send 1', 'send 2']);
        expect(rig.server.sentCursors, ['c7', 'c8']);
      },
    );

    test('GivenCopyAccountErased_WhenRun_ThenStoppedEntryPendingNothing'
        'SettledOrRefused', () async {
      final rig = ReplicaRig();
      rig.replica
        ..write(assignedIds: {'id': _id(1)})
        ..write(assignedIds: {'id': _id(2)});
      rig.server.answers[1] = [
        const SendStopped(
          SyncStop.accountErased,
          'This copy belongs to an account that was erased.',
        ),
      ];

      final outcome = await _cycle(rig).run();

      expect(outcome, _stopped(SyncStop.accountErased, pending: 2));
      expect(rig.only([..._sendAndSettle, ..._pull]), ['send 1']);
      expect(rig.replica.pending, hasLength(2));
      expect(rig.replica.conflictList, isEmpty);
    });

    test('Given402_WhenRun_ThenStoppedPayment (UC-58 AF-03)', () async {
      final rig = ReplicaRig();
      rig.replica.write(assignedIds: {'id': _id(1)});
      rig.server.answers[1] = [
        const SendStopped(SyncStop.payment, 'A subscription is needed.'),
      ];

      final outcome = await _cycle(rig).run();

      expect(outcome, _stopped(SyncStop.payment, pending: 1));
      expect(rig.only(_pull), isEmpty);
    });

    test('GivenRefused412_WhenRun_ThenRecordsFetchedAppliedAndNextEntrySent (UC-58 AF-04)', () async {
      final rig = ReplicaRig();
      final x = _id(1);
      rig.seed(x, 3);
      rig.replica
        ..write(
          method: 'PUT',
          route: '/api/transactions/$x',
          body: {'amount': '2.00'},
          baseVersions: {x: 3},
        )
        ..write(assignedIds: {'id': _id(2)});
      rig.server.answers[1] = [
        const SendRefused(
          status: 412,
          code: 'changed-since',
          message: 'This transaction changed since you edited it.',
        ),
      ];
      final serverBody = upsert(x, 9, record: {'id': x, 'amount': '5.00'});
      rig.server.bodies[x] = serverBody;

      final outcome = await _cycle(rig).run();

      expect(outcome, _done(conflicts: 1));
      expect(rig.only(_sendAndSettle), [
        'send 1',
        'refuse 1',
        'records 1',
        'applyRecords 1',
        'send 2',
        'settle 2',
      ]);
      final conflict = rig.replica.conflictList.single;
      expect(conflict.status, 412);
      expect(conflict.code, 'changed-since');
      expect(conflict.message, 'This transaction changed since you edited it.');
      expect(rig.replica.records[x], same(serverBody));
      expect(rig.replica.toRefresh, isEmpty);
    });

    test(
      'GivenRefusalTakesDependants_WhenRun_ThenDependantsNotSent (UC-58 AF-04)',
      () async {
        final rig = ReplicaRig();
        final a = _id(1);
        rig.replica
          ..write(assignedIds: {'id': a})
          ..write(
            method: 'PUT',
            route: '/api/transactions/$a',
            baseVersions: {a: 0},
          )
          ..write(assignedIds: {'id': _id(3)});
        rig.server.answers[1] = [
          const SendRefused(
            status: 409,
            code: 'id-taken',
            message: 'That id is taken.',
          ),
        ];

        final outcome = await _cycle(rig).run();

        expect(outcome, _done(conflicts: 2));
        expect(rig.only(['send']), ['send 1', 'send 3']);
        expect(rig.replica.conflictList[1].dependsOn, 1);
        expect(rig.server.recordReads, [
          [a],
        ]);
      },
    );

    test('GivenRefusalAnswers1200Ids_WhenRun_ThenSixChunksAppliedBeforeNextEntry (Review Focus 5)', () async {
      final rig = ReplicaRig();
      final ids = [for (var i = 1; i <= 1200; i++) _id(1000 + i)];
      rig.replica
        ..write(
          route: '/api/categories/${_id(1)}/reassign',
          touches: ids.toSet(),
        )
        ..write(assignedIds: {'id': _id(5)});
      rig.server.answers[1] = [
        const SendRefused(status: 422, message: 'Not valid.'),
      ];

      final outcome = await _cycle(rig).run();

      expect(outcome, _done(conflicts: 1));
      expect(rig.only(_sendAndSettle), [
        'send 1',
        'refuse 1',
        for (var i = 0; i < 6; i++) ...['records 200', 'applyRecords 200'],
        'send 2',
        'settle 2',
      ]);
      expect(rig.server.recordReads.expand((r) => r).toList(), ids..sort());
      expect(rig.replica.toRefresh, isEmpty);
    });

    test('GivenObservedAssignedId_WhenSettled_ThenBodyReadAndSentAsRecords (FR-SY-12, R41)', () async {
      final rig = ReplicaRig();
      final a = _id(1);
      rig.replica.write(assignedIds: {'id': a});
      final body = upsert(a, 7, record: {'id': a, 'description': 'made'});
      rig.server.bodies[a] = body;
      rig.server.answers[1] = [
        SendSettled(
          SettleHeaders(versions: {a: 7}, observed: [a]),
          replayed: true,
        ),
      ];

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      expect(rig.server.recordReads, [
        [a],
      ]);
      final settled = rig.replica.settledWith[1]!;
      expect(settled['records'], [body]);
      expect(settled['versions'], {a: 7});
      expect(settled.containsKey('observed'), isFalse);
      expect(rig.replica.records[a], same(body));
      expect(rig.only(['records', 'settle']), ['records 1', 'settle 1']);
    });

    test('GivenRangeAnswer_WhenSettled_ThenFeedReadToThroughAndUnnamedAssignedIdsRead (R24, R25, R36)', () async {
      final rig = ReplicaRig();
      final target = _id(1);
      final named = _id(2);
      final unnamed = _id(3);
      final device = _id(4);
      final serverId = _id(5);
      final moved = _id(6);
      final purged = _id(7);
      final later = _id(8);
      rig.replica.write(
        route: '/api/categories/$target/reassign',
        baseVersions: {target: 3},
        assignedIds: {
          'id': named,
          'tag:foo': unnamed,
          'counterparty:bar': device,
        },
      );
      rig.server.answers[1] = [
        SendSettled(
          SettleHeaders(
            superseded: {device: serverId},
            range: const SettleRange(after: 'r0', through: 13),
          ),
        ),
      ];
      final movedChange = upsert(moved, 11);
      rig.server.feed['r0'] = Success(
        feedPage(
          [upsert(target, 10), movedChange],
          cursor: 'r1',
          hasMore: true,
        ),
      );
      rig.server.feed['r1'] = Success(
        feedPage([
          upsert(named, 12),
          purge(purged, 13),
          upsert(later, 14),
        ], cursor: 'r2'),
      );
      final unnamedBody = upsert(unnamed, 5);
      final serverBody = upsert(serverId, 4);
      rig.server.bodies[unnamed] = unnamedBody;
      rig.server.bodies[serverId] = serverBody;

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      expect(rig.only([..._sendAndSettle, ..._pull]), [
        'send 1',
        'changes r0',
        'changes r1',
        'records 3',
        'settle 1',
        'changes c0',
        'applyChanges c0',
      ]);
      expect(
        rig.server.recordReads.single,
        unorderedEquals([unnamed, device, serverId]),
      );
      final settled = rig.replica.settledWith[1]!;
      expect(settled.containsKey('range'), isFalse);
      expect(settled['versions'], {
        target: 10,
        moved: 11,
        named: 12,
        unnamed: 5,
        serverId: 4,
      });
      expect(settled['purged'], [purged]);
      expect(settled['superseded'], {device: serverId});
      expect(
        settled['records'],
        unorderedEquals([movedChange, unnamedBody, serverBody]),
      );
      // The range read neither applies the feed nor moves the cursor.
      expect(rig.replica.appliedPages, hasLength(1));
      expect(rig.replica.cursor, 'c0');
    });

    test('GivenRangeAnswerWithMoreThan200UnnamedIds_WhenSettled_ThenTheyAreReadInChunksOf200 (R31)', () async {
      final rig = ReplicaRig();
      final made = [for (var i = 1; i <= 250; i++) _id(2000 + i)];
      rig.replica.write(
        route: '/api/categories/${_id(1)}/reassign',
        assignedIds: {for (final id in made) 'tag:$id': id},
      );
      rig.server.answers[1] = [
        const SendSettled(
          SettleHeaders(range: SettleRange(after: 'r0', through: 13)),
        ),
      ];
      rig.server.feed['r0'] = Success(feedPage(const [], cursor: 'r1'));
      for (final id in made) {
        rig.server.bodies[id] = upsert(id, 5);
      }

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      expect(rig.only(['records', 'settle']), [
        'records 200',
        'records 50',
        'settle 1',
      ]);
      expect(
        rig.server.recordReads.expand((r) => r).toList(),
        unorderedEquals(made),
      );
      expect((rig.replica.settledWith[1]!['versions'] as Map).length, 250);
    });

    test('GivenAnUnnamedIdReadWithoutAVersion_WhenSettled_ThenStoppedUnreadableNothingSettled (contract 3)', () async {
      final rig = ReplicaRig();
      final made = _id(2);
      rig.replica.write(
        route: '/api/categories/${_id(1)}/reassign',
        assignedIds: {'id': made},
      );
      rig.server.answers[1] = [
        const SendSettled(
          SettleHeaders(range: SettleRange(after: 'r0', through: 13)),
        ),
      ];
      rig.server.feed['r0'] = Success(feedPage(const [], cursor: 'r1'));
      rig.server.bodies[made] = {...upsert(made, 5), 'version': null};

      final outcome = await _cycle(rig).run();

      expect(outcome, _stopped(SyncStop.serverProblem, pending: 1));
      expect(rig.only(['settle']), isEmpty);
    });

    test('GivenRangeChangeOfUnknownKind_WhenSettled_ThenStoppedUnreadableNothingSettled (contract 3)', () async {
      final rig = ReplicaRig();
      rig.replica.write(route: '/api/categories/${_id(1)}/reassign');
      rig.server.answers[1] = [
        const SendSettled(
          SettleHeaders(range: SettleRange(after: 'r0', through: 13)),
        ),
      ];
      rig.server.feed['r0'] = Success(
        feedPage([
          {...upsert(_id(2), 12), 'kind': 'restore'},
        ], cursor: 'r1'),
      );

      final outcome = await _cycle(rig).run();

      expect(outcome, _stopped(SyncStop.serverProblem, pending: 1));
      expect(
        (outcome as CycleStopped).message,
        'The server answered with a change feed that could not be read.',
      );
      expect(rig.only(['settle', 'applyChanges']), isEmpty);
    });

    test('GivenBodyReadUnreachable_WhenSettled_ThenStoppedAndEntryKeptForSafeResend (A11)', () async {
      final rig = ReplicaRig();
      final a = _id(1);
      rig.replica.write(assignedIds: {'id': a});
      rig.server.bodies[a] = upsert(a, 7);
      rig.server.answers[1] = [
        SendSettled(SettleHeaders(versions: {a: 7}, observed: [a])),
      ];
      rig.server.recordsFailures.add(
        failure(FailureKind.unreachable, message: 'The server is unreachable.'),
      );

      final first = await _cycle(rig).run();

      expect(first, _stopped(SyncStop.unreachable, pending: 1));
      expect(rig.only(['settle']), isEmpty);

      final second = await _cycle(rig).run();

      expect(second, _done());
      expect(rig.server.sentReplayIds, ['r1', 'r1']);
      expect(rig.server.applied, ['r1']);
      expect(rig.only(['settle']), ['settle 1']);
    });

    test('GivenRangeReadSignedOut_WhenSettled_ThenStoppedSignInAndEntryKept (A11, AF-02)', () async {
      final rig = ReplicaRig();
      rig.replica.write(
        route: '/api/categories/${_id(1)}/reassign',
        baseVersions: {_id(1): 3},
      );
      rig.server.answers[1] = [
        const SendSettled(
          SettleHeaders(range: SettleRange(after: 'r0', through: 13)),
        ),
      ];
      rig.server.feed['r0'] = failure(FailureKind.unauthenticated);

      final outcome = await _cycle(rig).run();

      expect(outcome, _stopped(SyncStop.signIn, pending: 1));
      expect(rig.only(['settle', 'applyChanges']), isEmpty);
    });

    for (final code in ['cursor-expired', 'invalid-cursor']) {
      test(
        'GivenARangeAnswerWhoseFeedExpired_WhenSettled_ThenEntrySettlesWithRecordsAndNothingSubstituted ($code, A38, R38a)',
        () async {
          final rig = ReplicaRig();
          final target = _id(1);
          final made = _id(2);
          final gone = _id(3);
          final device = _id(4);
          final serverId = _id(5);
          final moved = _id(6);
          // The records this device created, before the server answered.
          rig.replica.records[made] = upsert(made, 0);
          rig.replica.records[gone] = upsert(gone, 0);
          rig.replica
            ..write(
              route: '/api/categories/$target/reassign',
              baseVersions: {target: 3},
              assignedIds: {
                'id': made,
                'tag:x': gone,
                'counterparty:y': device,
              },
            )
            // Made against the device's own creation body.
            ..write(
              method: 'PUT',
              route: '/api/transactions/$made',
              baseVersions: {made: 0},
            );
          rig.server.answers[1] = [
            SendSettled(
              SettleHeaders(
                superseded: {device: serverId},
                range: const SettleRange(after: 'r0', through: 13),
              ),
            ),
          ];
          rig.server.versions.addAll({target: 10, made: 12, serverId: 4});
          // The range expires while it is paged: what was read is dropped.
          rig.server.feed['r0'] = Success(
            feedPage([upsert(moved, 11)], cursor: 'r1', hasMore: true),
          );
          rig.server.feed['r1'] = failure(FailureKind.serverError, code: code);
          // The next pull can't read from the copy's cursor either.
          rig.server.feed['c0'] = failure(FailureKind.serverError, code: code);
          final targetBody = upsert(target, 10);
          final madeBody = upsert(made, 12);
          final serverBody = upsert(serverId, 4);
          rig.server.bodies
            ..[target] = targetBody
            ..[made] = madeBody
            ..[serverId] = serverBody;
          final logs = <String>[];

          final outcome = await _cycle(rig, logs: logs).run();

          expect(rig.only([..._sendAndSettle, 'changes']), [
            'send 1',
            'changes r0',
            'changes r1',
            'records 5',
            'settle 1',
            'send 2',
            'refuse 2',
            'records 1',
            'applyRecords 1',
            'changes c0',
          ]);
          expect(
            rig.server.recordReads.first,
            unorderedEquals([target, made, gone, device, serverId]),
          );
          final settled = rig.replica.settledWith[1]!;
          expect(settled['versions'], {target: 10, made: 12, serverId: 4});
          expect(
            settled['records'],
            unorderedEquals([targetBody, madeBody, serverBody]),
          );
          expect(settled['purged'], isEmpty);
          expect(settled['superseded'], {device: serverId});
          // An id the server answered `purge` is dropped by the settle.
          expect(rig.replica.records.containsKey(gone), isFalse);
          // Nothing substituted: the edit still carries the device's base, and
          // the server's 412 makes it a conflict instead of an overwrite.
          expect(rig.server.sent[1].ifMatch, 0);
          expect(rig.replica.conflictList.single.entry.sequence, 2);
          // The cycle goes on, and the next pull's 410 takes a fresh copy once
          // the outbox is empty.
          expect(
            outcome,
            isA<CycleNeedsFreshCopy>().having(
              (o) => o.conflicts,
              'conflicts',
              1,
            ),
          );
          expect(logs, hasLength(1));
          expect(logs.single, contains(code));
          expect(logs.single, isNot(contains('{')));
        },
      );
    }

    group('GivenACoreThatRefusesASettle_WhenSettled_ThenTheSafeSettlementIsTried (A38)', () {
      final a = _id(1);
      final madeBody = upsert(a, 7);

      ReplicaRig refusingRig(int refusals) {
        final rig = ReplicaRig();
        rig.replica
          ..records[a] = upsert(a, 0)
          ..write(assignedIds: {'id': a});
        rig.server.answers[1] = [
          SendSettled(SettleHeaders(versions: {a: 7})),
        ];
        rig.server.bodies[a] = madeBody;
        for (var i = 1; i <= refusals; i++) {
          rig.replica.settleFailures.add(
            failure(FailureKind.invalidInput, message: 'Refused $i.'),
          );
        }
        return rig;
      }

      test('the safe settlement accepted', () async {
        final rig = refusingRig(1);
        final logs = <String>[];

        final outcome = await _cycle(rig, logs: logs).run();

        expect(outcome, _done());
        expect(rig.only(['records', 'settle']), [
          'settle 1 failed',
          'records 1',
          'settle 1',
        ]);
        expect(rig.server.recordReads.single, [a]);
        final settled = rig.replica.settledWith[1]!;
        expect(settled['versions'], {a: 7});
        expect(settled['records'], [madeBody]);
        expect(settled['purged'], isEmpty);
        expect(rig.replica.records[a], same(madeBody));
        expect(logs, hasLength(1));
        expect(logs.single, isNot(contains('{')));
      });

      test('the safe settlement refused too: settled with nothing', () async {
        final rig = refusingRig(2);
        final logs = <String>[];

        final outcome = await _cycle(rig, logs: logs).run();

        expect(outcome, _done());
        expect(rig.only(['records', 'settle']), [
          'settle 1 failed',
          'records 1',
          'settle 1 failed',
          'settle 1',
        ]);
        expect(rig.replica.settledWith[1], {
          'versions': <String, int>{},
          'purged': <String>[],
          'superseded': <String, String>{},
          'records': <Map<String, Object?>>[],
        });
        // The device's created record is dropped, for the feed to bring back.
        expect(rig.replica.records.containsKey(a), isFalse);
        expect(rig.replica.pending, isEmpty);
        expect(logs, hasLength(2));
        expect(logs.any((l) => l.contains('{')), isFalse);
      });

      test('the safe settlement refused too: the last one keeps '
          'Fortuna-Superseded', () async {
        final s = _id(2);
        final rig = ReplicaRig();
        rig.replica
          ..records[a] = upsert(a, 0)
          ..write(assignedIds: {'id': a});
        rig.server.answers[1] = [
          SendSettled(SettleHeaders(versions: {s: 7}, superseded: {a: s})),
        ];
        rig.server.bodies[s] = upsert(s, 7);
        rig.replica.settleFailures.addAll([
          failure(FailureKind.invalidInput, message: 'Refused 1.'),
          failure(FailureKind.invalidInput, message: 'Refused 2.'),
        ]);

        final outcome = await _cycle(rig).run();

        expect(outcome, _done());
        expect(rig.replica.settledWith[1], {
          'versions': <String, int>{},
          'purged': <String>[],
          'superseded': {a: s},
          'records': <Map<String, Object?>>[],
        });
        // The device's id still takes the server's, as the feed will.
        expect(rig.replica.records.containsKey(a), isFalse);
        expect(rig.replica.records.containsKey(s), isTrue);
      });

      test('every settlement refused: the cycle fails', () async {
        final rig = refusingRig(3);
        final logs = <String>[];

        final outcome = await _cycle(rig, logs: logs).run();

        expect(
          outcome,
          isA<CycleFailed>().having((o) => o.message, 'message', 'Refused 3.'),
        );
        expect(rig.only(['settle']), [
          'settle 1 failed',
          'settle 1 failed',
          'settle 1 failed',
        ]);
        expect(rig.replica.pending, hasLength(1));
        expect(logs, hasLength(2));
      });

      test(
        'a range whose feed expired, refused: settled with nothing',
        () async {
          final rig = ReplicaRig();
          rig.replica
            ..records[a] = upsert(a, 0)
            ..write(assignedIds: {'id': a})
            ..settleFailures.add(
              failure(FailureKind.invalidInput, message: 'Refused.'),
            );
          rig.server.answers[1] = [
            const SendSettled(
              SettleHeaders(range: SettleRange(after: 'r0', through: 13)),
            ),
          ];
          rig.server.feed['r0'] = failure(
            FailureKind.serverError,
            code: 'cursor-expired',
          );
          rig.server.bodies[a] = madeBody;
          final logs = <String>[];

          final outcome = await _cycle(rig, logs: logs).run();

          expect(outcome, _done());
          // The safe settlement is not tried twice.
          expect(rig.only(['records', 'settle']), [
            'records 1',
            'settle 1 failed',
            'settle 1',
          ]);
          expect(rig.replica.settledWith[1]!['versions'], isEmpty);
          expect(logs, hasLength(2));
        },
      );
    });

    // Only the core's 400 refuses a settlement: anything else (its 404 for
    // an entry it doesn't hold, a 409, a 5xx, no answer) has no fallback.
    for (final kind in [
      FailureKind.serverError,
      FailureKind.unreachable,
      FailureKind.unavailableOffline,
      FailureKind.notFound,
      FailureKind.conflict,
      FailureKind.unauthenticated,
    ]) {
      test(
        'GivenACoreFailureNotA400_WhenSettled_ThenNoFallbackAndTheCycleFails (${kind.name}, A38)',
        () async {
          final rig = ReplicaRig();
          final a = _id(1);
          rig.replica
            ..write(assignedIds: {'id': a})
            ..settleFailures.add(
              failure(kind, message: coreUnreachableMessage),
            );
          rig.server.answers[1] = [
            SendSettled(SettleHeaders(versions: {a: 7})),
          ];
          rig.server.bodies[a] = upsert(a, 7);
          final logs = <String>[];

          final outcome = await _cycle(rig, logs: logs).run();

          expect(
            outcome,
            isA<CycleFailed>().having(
              (o) => o.message,
              'message',
              coreUnreachableMessage,
            ),
          );
          expect(rig.only(['records', 'settle']), ['settle 1 failed']);
          expect(rig.replica.pending, hasLength(1));
          expect(logs, isEmpty);
        },
      );
    }

    test('GivenRefreshAnswersOutboxNotEmpty_WhenRun_ThenSentThenRefreshedOnceTheOutboxIsEmpty (R39)', () async {
      final rig = ReplicaRig();
      final x = _id(1);
      rig.seed(x, 3);
      rig.replica.toRefresh.add(x);
      rig.replica.write(
        method: 'PUT',
        route: '/api/transactions/$x',
        baseVersions: {x: 3},
      );
      rig.server.bodies[x] = upsert(x, 200);

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      expect(rig.only([..._sendAndSettle, ..._pull]), [
        'records 1',
        'applyRecords 409',
        'send 1',
        'settle 1',
        'records 1',
        'applyRecords 1',
        'changes c0',
        'applyChanges c0',
      ]);
      expect(rig.replica.toRefresh, isEmpty);
    });

    test('GivenRecordsFailedAfterRefuse_WhenNextCycleRuns_ThenToRefreshFetchedAndAppliedFirst (UC-58 AF-04)', () async {
      final rig = ReplicaRig();
      final x = _id(1);
      rig.replica
        ..write(
          method: 'PUT',
          route: '/api/transactions/$x',
          baseVersions: {x: 3},
        )
        ..write(assignedIds: {'id': _id(2)});
      rig.server.answers[1] = [
        const SendRefused(status: 412, code: 'changed-since', message: 'x'),
      ];
      rig.server.bodies[x] = upsert(x, 9);
      rig.server.recordsFailures.add(
        failure(FailureKind.unreachable, message: 'The server is unreachable.'),
      );

      final first = await _cycle(rig).run();

      expect(first, _stopped(SyncStop.unreachable, pending: 1, conflicts: 1));
      expect(rig.replica.toRefresh, [x]);

      rig.log.clear();
      final second = await _cycle(rig).run();

      expect(second, _done(conflicts: 1));
      expect(rig.only(_sendAndSettle).take(3), [
        'records 1',
        'applyRecords 1',
        'send 2',
      ]);
      expect(rig.replica.toRefresh, isEmpty);
    });

    test(
      'GivenSettleFails_WhenRun_ThenCycleFailedNothingLaterSent (A13)',
      () async {
        final rig = ReplicaRig();
        rig.replica
          ..write(assignedIds: {'id': _id(1)})
          ..write(assignedIds: {'id': _id(2)})
          // The settle, the safe settle and the empty one (A38).
          ..settleFailures.addAll([
            for (var i = 0; i < 3; i++)
              failure(
                FailureKind.invalidInput,
                message: 'A record was refused.',
              ),
          ]);

        final outcome = await _cycle(rig).run();

        expect(
          outcome,
          isA<CycleFailed>().having(
            (o) => o.message,
            'message',
            'A record was refused.',
          ),
        );
        expect(rig.only(['send']), ['send 1']);
      },
    );

    test('GivenCoreUnreachable_WhenRun_ThenCycleFailed (A13)', () async {
      final rig = ReplicaRig();
      rig.replica
        ..write(assignedIds: {'id': _id(1)})
        ..reachable = false;

      final outcome = await _cycle(rig).run();

      expect(
        outcome,
        isA<CycleFailed>().having(
          (o) => o.message,
          'message',
          coreUnreachableMessage,
        ),
      );
      expect(rig.only(['send', 'changes']), isEmpty);
    });

    test('GivenSendOnly_WhenRun_ThenNoPull (UC-56, UC-60)', () async {
      final rig = ReplicaRig();
      rig.replica.write(assignedIds: {'id': _id(1)});
      rig.replica.missing.add('a1');
      rig.server.files['a1'] = _bytes(1);

      final outcome = await _cycle(rig).run(sendOnly: true);

      expect(outcome, _done());
      expect(rig.only(['send', 'settle']), ['send 1', 'settle 1']);
      expect(rig.only([..._pull, 'missing', 'attachment']), isEmpty);
    });
  });

  group('SyncCycle: pull (FR-SY-08, contract 3)', () {
    test(
      'GivenTwoFeedPages_WhenPulled_ThenBothAppliedVerbatimAndCursorAdvanced',
      () async {
        final rig = ReplicaRig();
        final first = feedPage(
          [upsert(_id(1), 11)],
          cursor: 'c1',
          hasMore: true,
        );
        final second = feedPage([upsert(_id(2), 12)], cursor: 'c2');
        rig.server.feed['c0'] = Success(first);
        rig.server.feed['c1'] = Success(second);

        final outcome = await _cycle(rig).run();

        expect(outcome, _done());
        expect(rig.only(_pull), [
          'changes c0',
          'applyChanges c1',
          'changes c1',
          'applyChanges c2',
        ]);
        expect(rig.replica.appliedPages, hasLength(2));
        expect(rig.replica.appliedPages[0], same(first));
        expect(rig.replica.appliedPages[1], same(second));
        expect(rig.replica.cursor, 'c2');
      },
    );

    test('GivenWriteDuringPull_WhenOutboxNotEmpty_ThenSentAgainThenPulled (Review Focus 2)', () async {
      final rig = ReplicaRig();
      rig.replica.write(assignedIds: {'id': _id(1)});
      var wrote = false;
      rig.server.onChanges = () {
        if (wrote) return;
        wrote = true;
        rig.replica.write(assignedIds: {'id': _id(2)});
      };

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      expect(rig.only([..._sendAndSettle, ..._pull]), [
        'send 1',
        'settle 1',
        'changes c0',
        'applyChanges 409',
        'send 2',
        'settle 2',
        'changes c0',
        'applyChanges c0',
      ]);
    });

    test('GivenOutboxNeverEmpties_WhenThreeRounds_ThenDoneWithPending (Review Focus 2)', () async {
      final rig = ReplicaRig();
      var n = 0;
      rig.server.onChanges = () =>
          rig.replica.write(assignedIds: {'id': _id(++n)});

      final outcome = await _cycle(rig).run();

      expect(outcome, _done(pending: 1));
      expect(rig.only(['changes']), hasLength(3));
      expect(rig.only(['send']), ['send 1', 'send 2']);
      expect(rig.only(['missing']), isEmpty);
    });

    test('GivenCursorExpired_WhenPulled_ThenNeedsFreshCopyWithConflictCount (UC-58 AF-05)', () async {
      final rig = ReplicaRig();
      rig.replica.write(
        method: 'PUT',
        route: '/api/transactions/${_id(1)}',
        baseVersions: {_id(1): 3},
      );
      rig.server.answers[1] = [
        const SendRefused(status: 412, code: 'changed-since', message: 'x'),
      ];
      rig.server.feed['c0'] = failure(
        FailureKind.serverError,
        code: 'cursor-expired',
      );

      final outcome = await _cycle(rig).run();

      expect(
        outcome,
        isA<CycleNeedsFreshCopy>().having((o) => o.conflicts, 'conflicts', 1),
      );
    });

    test('GivenCursorExpiredAndEntriesStayPending_WhenPulled_ThenDoneWithPendingNotNeedsFreshCopy', () async {
      final rig = ReplicaRig();
      var n = 0;
      rig.server.onChanges = () =>
          rig.replica.write(assignedIds: {'id': _id(++n)});
      rig.server.feed['c0'] = failure(
        FailureKind.serverError,
        code: 'cursor-expired',
      );

      final outcome = await _cycle(rig).run();

      expect(outcome, _done(pending: 1));
      expect(rig.only(['changes']), hasLength(3));
    });

    test('GivenInvalidCursor_WhenPulled_ThenSentAgainAndNeedsFreshCopyOnlyOnceNothingPending (A19)', () async {
      final rig = ReplicaRig();
      var wrote = false;
      rig.server.onChanges = () {
        if (wrote) return;
        wrote = true;
        rig.replica.write(assignedIds: {'id': _id(1)});
      };
      rig.server.feed['c0'] = failure(
        FailureKind.invalidInput,
        code: 'invalid-cursor',
      );

      final outcome = await _cycle(rig).run();

      expect(
        outcome,
        isA<CycleNeedsFreshCopy>().having((o) => o.conflicts, 'conflicts', 0),
      );
      expect(rig.only(['send', 'changes']), [
        'changes c0',
        'send 1',
        'changes c0',
      ]);
    });

    test(
      'GivenFeedNotFound_WhenPulled_ThenStoppedServerProblem (A18, M2)',
      () async {
        final rig = ReplicaRig();
        rig.replica.missing.add('a1');
        rig.server.feed['c0'] = failure(FailureKind.notFound);

        final outcome = await _cycle(rig).run();

        expect(outcome, _stopped(SyncStop.serverProblem));
        expect(rig.only(['applyChanges', 'missing', 'attachment']), isEmpty);
      },
    );

    test(
      'GivenFeedUnauthenticated_WhenPulled_ThenStoppedSignIn (UC-58 AF-02)',
      () async {
        final rig = ReplicaRig();
        rig.server.feed['c0'] = failure(FailureKind.unauthenticated);

        final outcome = await _cycle(rig).run();

        expect(outcome, _stopped(SyncStop.signIn));
      },
    );
  });

  group('SyncCycle: attachments (FR-SY-14)', () {
    test(
      'GivenMissingFiles_WhenCaughtUp_ThenDownloadedAndStored (FR-SY-14)',
      () async {
        final rig = ReplicaRig();
        rig.replica.missing.addAll(['a1', 'a2']);
        rig.server.files
          ..['a1'] = _bytes(1)
          ..['a2'] = _bytes(2);

        final outcome = await _cycle(rig).run();

        expect(outcome, _done());
        expect(rig.only(['applyChanges', 'attachment', 'store']), [
          'applyChanges c0',
          'attachment a1',
          'store a1',
          'attachment a2',
          'store a2',
        ]);
        expect(rig.replica.files, {'a1': _bytes(1), 'a2': _bytes(2)});
        expect(rig.replica.missing, isEmpty);
      },
    );

    test('GivenFileGoneOnServer_WhenCaughtUp_ThenSkipped (FR-SY-14)', () async {
      final rig = ReplicaRig();
      rig.replica.missing.addAll(['a1', 'a2']);
      rig.server.files['a2'] = _bytes(2);

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      expect(rig.only(['attachment', 'store']), [
        'attachment a1',
        'attachment a2',
        'store a2',
      ]);
      expect(rig.replica.missing, ['a1']);
    });

    test('GivenTwentyFilesGone_WhenCaughtUp_ThenTheTwentyFirstStillStored (FR-SY-14)', () async {
      final rig = ReplicaRig();
      rig.replica.missing.addAll([for (var i = 1; i <= 21; i++) 'a$i']);
      rig.server.files['a21'] = _bytes(21);

      final outcome = await _cycle(rig).run();

      expect(outcome, _done());
      expect(rig.only(['store']), ['store a21']);
      expect(rig.only(['attachment']), hasLength(21));
    });

    test(
      'GivenDownloadFails_WhenCaughtUp_ThenAttachmentsStopCycleDone (FR-SY-14)',
      () async {
        final rig = ReplicaRig();
        rig.replica.missing.addAll(['a1', 'a2']);
        rig.server.files['a2'] = _bytes(2);
        rig.server.attachmentFailures['a1'] = failure(FailureKind.unreachable);

        final outcome = await _cycle(rig).run();

        expect(outcome, _done());
        expect(rig.only(['attachment', 'store']), ['attachment a1']);
      },
    );

    test(
      'GivenStorageLow_WhenCaughtUp_ThenAttachmentsStop (FR-SY-14)',
      () async {
        final rig = ReplicaRig();
        rig.replica.missing.addAll(['a1', 'a2']);
        rig.server.files
          ..['a1'] = _bytes(1)
          ..['a2'] = _bytes(2);
        final left = [true, false];

        final outcome = await _cycle(
          rig,
          storageLeft: () async => left.removeAt(0),
        ).run();

        expect(outcome, _done());
        expect(rig.only(['attachment', 'store']), [
          'attachment a1',
          'store a1',
        ]);
        expect(rig.replica.missing, ['a2']);
      },
    );
  });

  group('attachmentStorageLeft (FR-SY-14, the web)', () {
    test('GivenWebWithLessThan100MiBLeft_WhenAsked_ThenNoRoom', () async {
      final storage = _Storage((
        usage: 950 * 1024 * 1024,
        quota: 1024 * 1024 * 1024,
      ));

      expect(
        await attachmentStorageLeft(isWeb: true, storage: storage),
        isFalse,
      );
    });

    test('GivenWebWith100MiBLeft_WhenAsked_ThenRoom', () async {
      final storage = _Storage((usage: 0, quota: 100 * 1024 * 1024));

      expect(
        await attachmentStorageLeft(isWeb: true, storage: storage),
        isTrue,
      );
    });

    test('GivenWebThatCannotSay_WhenAsked_ThenRoom', () async {
      expect(
        await attachmentStorageLeft(isWeb: true, storage: _Storage(null)),
        isTrue,
      );
    });

    test('GivenNotWeb_WhenAsked_ThenRoomWithoutAskingTheBrowser', () async {
      final storage = _Storage((usage: 1, quota: 1));

      expect(
        await attachmentStorageLeft(isWeb: false, storage: storage),
        isTrue,
      );
      expect(storage.asked, 0);
    });
  });

  test('GivenProviderOnWebWithLittleRoom_WhenRun_ThenSentPulledNoFileDownloaded (FR-SY-14)', () async {
    final rig = ReplicaRig();
    rig.replica
      ..write(assignedIds: {'id': _id(1)})
      ..missing.add('a1');
    rig.server.files['a1'] = _bytes(1);
    final container = ProviderContainer(
      overrides: [
        replicaRepositoryProvider.overrideWithValue(rig.replica),
        syncServerRepositoryProvider.overrideWithValue(rig.server),
        isWebProvider.overrideWithValue(true),
        storageSafetyProvider.overrideWithValue(
          _Storage((usage: 10, quota: 10 + 1024)),
        ),
      ],
    );
    addTearDown(container.dispose);

    final outcome = await container.read(syncCycleProvider).run();

    expect(outcome, _done());
    expect(rig.only(['send', 'settle', ..._pull, 'attachment']), [
      'send 1',
      'settle 1',
      'changes c0',
      'applyChanges c0',
    ]);
  });
}
