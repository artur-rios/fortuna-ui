import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/data/sync_server_repository.dart';
import 'package:fortuna_ui/features/local_copy/domain/replica.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/conflicts_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';

import '../../../support/copy_instance.dart';
import '../support/fake_controllers.dart';
import '../support/replica_rig.dart';

const _subject = 'subject-1';
const _a = '9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d';
const _b = '1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed';
const _c = '6ec0bd7f-11c0-43da-975e-2a8ad9ebae0b';
const _created = 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11';

/// A GUID per [n], for the records a test needs many of.
String _id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

final _uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

SignedIn _session([ServerSession server = ServerSession.verified]) => SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: _subject,
  server: server,
);

class _Rig {
  _Rig({ServerSession server = ServerSession.verified}) {
    sync.onCycle = () => replica.log.add('cycle');
    container = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => FixedSession(_session(server))),
        instanceConfigProvider.overrideWith(() => CopyInstance(_subject)),
        // Where a stop for an erased account keeps itself (FR-SY-18).
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        replicaRepositoryProvider.overrideWithValue(replica),
        syncServerRepositoryProvider.overrideWithValue(serverRepo),
        syncControllerProvider.overrideWith(() => sync),
      ],
    );
    addTearDown(container.dispose);
  }

  final rig = ReplicaRig();
  FakeReplica get replica => rig.replica;
  FakeSyncServer get serverRepo => rig.server;
  final sync = FakeSync(const SyncStatus(SyncPhase.synced, conflicts: 1));
  late final ProviderContainer container;

  /// The server holds [id] at [version], journaled.
  void serverHas(String id, int version) {
    serverRepo.versions[id] = version;
    serverRepo.bodies[id] = upsert(id, version);
  }

  ConflictsController get controller =>
      container.read(conflictsProvider.notifier);

  Future<List<ReplicaConflict>> read() =>
      container.read(conflictsProvider.future);

  /// A write of the device's, refused: held as a conflict.
  FakeConflict conflict({
    String method = 'PUT',
    String? route,
    Object? body = const {'amount': '12.50'},
    Map<String, String> assignedIds = const {},
    Map<String, int> baseVersions = const {},
    String message = 'This record changed since.',
  }) {
    final entry = replica.write(
      method: method,
      route: route,
      body: body,
      assignedIds: assignedIds,
      baseVersions: baseVersions,
    );
    replica.pending.remove(entry);
    final conflict = FakeConflict(
      entry: entry,
      status: 412,
      code: 'changed-since',
      message: message,
      dependsOn: null,
    );
    replica.conflictList.add(conflict);
    return conflict;
  }

  Future<ReplicaConflict> listed(FakeConflict conflict) async =>
      (await read()).singleWhere((c) => c.id == conflict.id);
}

void main() {
  group('Redo (UC-59, FR-SY-13)', () {
    test('GivenOnline_WhenRedoAccepted_ThenNewReplayIdSameBodyAndIdsCurrent'
        'VersionThenSettledIntoTheCore (UC-59 main flow, A53)', () async {
      final rig = _Rig();
      rig.serverHas(_a, 7);
      final held = rig.conflict(
        route: '/api/transactions/$_a',
        assignedIds: const {'counterparty:acme': _created},
        baseVersions: const {_a: 3},
      );
      rig.serverRepo.answers[held.entry.sequence] = [
        const SendSettled(SettleHeaders(versions: {_a: 8, _created: 9})),
      ];
      // What the server holds once it applied the Redo.
      rig.serverRepo.onSend = () => rig.serverRepo.bodies
        ..[_a] = upsert(_a, 8)
        ..[_created] = upsert(_created, 9, resource: 'counterparties');

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, isNull);
      final sent = rig.serverRepo.sentEntries.single;
      expect(sent.route, '/api/transactions/$_a');
      expect(sent.method, 'PUT');
      expect(sent.body, const {'amount': '12.50'});
      expect(sent.assignedIds, const {'counterparty:acme': _created});
      final replayId = rig.serverRepo.sentReplayIds.single;
      expect(replayId, isNot(held.entry.replayId));
      expect(replayId, matches(_uuidV4));
      expect(rig.serverRepo.sent.single.ifMatch, 7);
      expect(rig.replica.conflictList, isEmpty);
      expect(await rig.read(), isEmpty);
      // The Redo's records are read and settled into the core at once (A53),
      // not discarded for the feed to bring back.
      expect(
        rig.rig.only(['send', 'records', 'conflictSettle', 'discard', 'cycle']),
        [
          'records 1',
          'send ${held.entry.sequence}',
          'records 2',
          'conflictSettle ${held.id}',
          'cycle',
        ],
      );
      expect(rig.replica.conflictSettledWith[held.id], {
        'superseded': const <String, String>{},
        'records': [
          upsert(_a, 8),
          upsert(_created, 9, resource: 'counterparties'),
        ],
      });
      expect(rig.replica.versions[_a], 8);
      expect(rig.replica.versions[_created], 9);
    });

    test('GivenBaseVersions_WhenRedone_ThenIfMatchIsGreatestCurrentVersion '
        '(FR-SY-13)', () async {
      final rig = _Rig();
      rig
        ..serverHas(_a, 9)
        ..serverHas(_b, 14);
      final held = rig.conflict(
        route: '/api/transactions/$_a',
        // _c was never journaled: the server answers it with version 0.
        baseVersions: const {_a: 2, _b: 5, _c: 1},
      );

      await rig.controller.redo(await rig.listed(held));

      // The first read is the base's; the one after the send, the settle's.
      expect(rig.serverRepo.recordReads.first.toSet(), {_a, _b, _c});
      expect(rig.serverRepo.sent.single.ifMatch, 14);
    });

    test(
      'GivenBaseVersionsNeverJournaled_WhenRedone_ThenIfMatchZero',
      () async {
        final rig = _Rig();
        rig.serverRepo.versions[_a] = 0;
        final held = rig.conflict(
          route: '/api/transactions/$_a',
          baseVersions: const {_a: 4},
        );

        await rig.controller.redo(await rig.listed(held));

        expect(rig.serverRepo.sent.single.ifMatch, 0);
      },
    );

    test(
      'GivenNullIfMatch_WhenRedone_ThenNothingReadBeforeSendingNoIfMatch',
      () async {
        final rig = _Rig();
        final held = rig.conflict(
          method: 'POST',
          route: '/api/transactions',
          assignedIds: const {'id': _created},
        );
        expect(held.entry.ifMatch, isNull);

        final message = await rig.controller.redo(await rig.listed(held));

        expect(message, isNull);
        // Nothing is read before sending: only the settle's read follows.
        expect(rig.rig.only(['records', 'send']).first, 'send 1');
        expect(rig.serverRepo.sent.single.ifMatch, isNull);
        expect(rig.serverRepo.sentEntries.single.assignedIds, {'id': _created});
        expect(rig.replica.conflictList, isEmpty);
        expect(rig.sync.cycles, 1);
      },
    );

    test('GivenRedoRefused_WhenRedone_ThenRefusedAgainRecordedAndListShows'
        'NewReason (AF-01)', () async {
      final rig = _Rig();
      rig.serverHas(_a, 7);
      final held = rig.conflict(
        route: '/api/transactions/$_a',
        baseVersions: const {_a: 3},
      );
      rig.serverRepo.answers[held.entry.sequence] = [
        const SendRefused(
          status: 422,
          code: 'validation',
          message: 'The amount must be positive.',
        ),
      ];

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, isNull);
      expect(rig.rig.only(['refusedAgain', 'discard', 'cycle']), [
        'refusedAgain ${held.id} 422',
      ]);
      final again = (await rig.read()).single;
      expect(again.id, held.id);
      expect(again.status, 422);
      expect(again.code, 'validation');
      expect(again.message, 'The amount must be positive.');
      // Read again from the core, so the reason is the one a restart shows.
      expect(rig.replica.conflictReads, 2);
    });

    test(
      'GivenRedoUnreachable_WhenRedone_ThenNothingRecordedAndMessage',
      () async {
        final rig = _Rig();
        final held = rig.conflict(method: 'POST', route: '/api/transactions');
        rig.serverRepo.answers[held.entry.sequence] = [
          const SendStopped(
            SyncStop.unreachable,
            'The server could not be reached.',
          ),
        ];

        final message = await rig.controller.redo(await rig.listed(held));

        expect(message, 'The server could not be reached.');
        expect(rig.rig.only(['refusedAgain', 'discard', 'cycle']), isEmpty);
        final kept = (await rig.read()).single;
        expect(kept.message, 'This record changed since.');
        expect(kept.status, 412);
      },
    );

    test('GivenACopyCursor_WhenRedone_ThenSentWithTheCopysCurrentCursor '
        '(FR-SY-18)', () async {
      final rig = _Rig();
      rig.replica.cursor = 'c42';
      final held = rig.conflict(method: 'POST', route: '/api/transactions');

      await rig.controller.redo(await rig.listed(held));

      expect(rig.serverRepo.sentCursors, ['c42']);
    });

    test('GivenRedoAnsweredCopyAccountErased_WhenRedone_ThenConflictKept'
        'AndSyncAccountErased (FR-SY-18)', () async {
      final rig = _Rig();
      final held = rig.conflict(method: 'POST', route: '/api/transactions');
      rig.serverRepo.answers[held.entry.sequence] = [
        const SendStopped(
          SyncStop.accountErased,
          'This copy belongs to an account that was erased.',
        ),
      ];

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, copyAccountErasedText);
      expect(
        rig.rig.only(['refusedAgain', 'discard', 'conflictSettle', 'cycle']),
        isEmpty,
      );
      final kept = (await rig.read()).single;
      expect(kept.id, held.id);
      expect(kept.status, 412);
      expect(
        rig.container.read(syncControllerProvider),
        const SyncStatus(SyncPhase.accountErased, conflicts: 1),
      );
      expect(
        rig.container.read(instanceConfigProvider).localCopy?.accountErased,
        isTrue,
        reason: 'the stop is kept with the copy',
      );
    });

    test('GivenSyncStoppedForAnErasedAccount_WhenRedone_ThenSaidAtOnce'
        'NothingSent (FR-SY-18)', () async {
      final rig = _Rig();
      rig.container.read(syncControllerProvider);
      rig.sync.become(const SyncStatus(SyncPhase.accountErased, conflicts: 1));
      final held = rig.conflict(method: 'POST', route: '/api/transactions');

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, copyAccountErasedText);
      expect(rig.serverRepo.sent, isEmpty);
      expect(rig.serverRepo.recordReads, isEmpty);
      expect((await rig.read()).single.id, held.id);
    });

    test(
      'GivenRecordsUnreadable_WhenRedone_ThenNothingSentAndMessage',
      () async {
        final rig = _Rig();
        final held = rig.conflict(
          route: '/api/transactions/$_a',
          baseVersions: const {_a: 3},
        );
        rig.serverRepo.recordsFailures.add(
          failure(FailureKind.serverError, message: 'The server failed.'),
        );

        final message = await rig.controller.redo(await rig.listed(held));

        expect(message, 'The server failed.');
        expect(rig.serverRepo.sent, isEmpty);
        expect(rig.replica.conflictList, hasLength(1));
      },
    );

    for (final server in [ServerSession.unverified, ServerSession.ended]) {
      test('GivenSession${server.name}_WhenRedone_ThenNeedsConnectionNothing'
          'Sent (AF-02)', () async {
        final rig = _Rig(server: server);
        final held = rig.conflict(method: 'POST', route: '/api/transactions');

        final message = await rig.controller.redo(await rig.listed(held));

        expect(message, redoNeedsConnection);
        expect(rig.serverRepo.sent, isEmpty);
        expect(rig.replica.conflictList, hasLength(1));
      });
    }

    test('GivenRedoAcceptedAndCoreFailed_WhenRedoneAgain_ThenOnlySettled'
        'NeverSentTwice', () async {
      final rig = _Rig();
      final held = rig.conflict(
        method: 'POST',
        route: '/api/transactions',
        assignedIds: const {'id': _created},
      );
      rig.serverRepo.bodies[_created] = upsert(_created, 100);
      final conflict = await rig.listed(held);
      rig.serverRepo.onSend = () => rig.replica.reachable = false;

      final first = await rig.controller.redo(conflict);
      expect(first, coreUnreachableMessage);
      expect(rig.replica.conflictList, hasLength(1));
      expect(rig.sync.cycles, 0);

      rig.serverRepo.onSend = null;
      rig.replica.reachable = true;
      final second = await rig.controller.redo(conflict);

      expect(second, isNull);
      expect(rig.serverRepo.sent, hasLength(1));
      expect(rig.replica.conflictList, isEmpty);
      // The server's first answer is settled: its created record is kept.
      expect(rig.rig.only(['conflictSettle', 'discard']), [
        'conflictSettle ${held.id}',
      ]);
      expect(rig.replica.conflictSettledWith[held.id]!['records'], [
        upsert(_created, 100),
      ]);
      expect(rig.sync.cycles, 1);
    });

    test('GivenRedoAcceptedAndSettleAndDiscardFailed_WhenRedoneAgain_Then'
        'NeverSentTwice', () async {
      final rig = _Rig();
      final held = rig.conflict(method: 'POST', route: '/api/transactions');
      final conflict = await rig.listed(held);
      // The settle is refused both times; the first discard fails.
      rig.replica.conflictSettleFailures.addAll([
        failure(FailureKind.invalidInput, message: 'Refused.'),
        failure(FailureKind.invalidInput, message: 'Refused.'),
      ]);
      rig.replica.discardFailures.add(
        failure(FailureKind.serverError, message: 'The core failed.'),
      );

      final first = await rig.controller.redo(conflict);
      expect(first, 'The core failed.');
      expect(rig.replica.conflictList, hasLength(1));

      final second = await rig.controller.redo(conflict);

      expect(second, isNull);
      expect(rig.serverRepo.sent, hasLength(1));
      expect(rig.replica.conflictList, isEmpty);
      expect(rig.rig.only(['send', 'conflictSettle', 'discard']), [
        'send ${held.entry.sequence}',
        'conflictSettle ${held.id} failed',
        'conflictSettle ${held.id} failed',
        'discard ${held.id}',
      ]);
    });

    test('GivenRedoRunning_WhenRedoneAgain_ThenSentOnce', () async {
      final rig = _Rig();
      final held = rig.conflict(method: 'POST', route: '/api/transactions');
      final conflict = await rig.listed(held);

      final first = rig.controller.redo(conflict);
      final second = rig.controller.redo(conflict);
      await Future.wait([first, second]);

      expect(rig.serverRepo.sent, hasLength(1));
    });
  });

  group('a Redo the server accepts settles into the core (A53)', () {
    test('GivenListAnswer_WhenRedoAccepted_ThenVersionsPurgedObserved'
        'SupersededTargetAndUnsupersededAssignedIdsRead', () async {
      final rig = _Rig();
      rig.serverHas(_a, 7);
      final (statement, device, server, moved, observed, gone) = (
        _id(1),
        _id(2),
        _id(3),
        _id(4),
        _id(5),
        _id(6),
      );
      final held = rig.conflict(
        route: '/api/transactions/$_a',
        assignedIds: {'statement': statement, 'counterparty': device},
        baseVersions: const {_a: 3},
      );
      rig.serverRepo.answers[held.entry.sequence] = [
        SendSettled(
          SettleHeaders(
            versions: {_a: 20, statement: 21, server: 22, moved: 23},
            purged: [gone],
            observed: [observed],
            superseded: {device: server},
          ),
        ),
      ];
      for (final (id, version) in [
        (_a, 20),
        (statement, 21),
        (server, 22),
        (moved, 23),
        (observed, 5),
      ]) {
        rig.serverRepo.bodies[id] = upsert(id, version);
      }

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, isNull);
      final read = rig.serverRepo.recordReads.skip(1).expand((ids) => ids);
      expect(read.toSet(), {_a, statement, server, moved, observed, gone});
      // The device id the server superseded is never asked for.
      expect(read, isNot(contains(device)));
      final settled = rig.replica.conflictSettledWith[held.id]!;
      expect(settled['superseded'], {device: server});
      final records = settled['records']! as List<Map<String, Object?>>;
      expect(records.map((r) => r['id']).toSet(), {
        _a,
        statement,
        server,
        moved,
        observed,
        gone,
      });
      // A purge is passed as the server answered it.
      expect(records.singleWhere((r) => r['id'] == gone), unknownRecord(gone));
      expect(rig.rig.only(['discard']), isEmpty);
    });

    test('GivenMoreThan200Ids_WhenRedoAccepted_ThenBodiesReadInChunksOf'
        'AtMost200', () async {
      final rig = _Rig();
      final held = rig.conflict(method: 'POST', route: '/api/transactions');
      rig.serverRepo.answers[held.entry.sequence] = [
        SendSettled(
          SettleHeaders(
            versions: {for (var i = 1; i <= 450; i++) _id(i): 100 + i},
          ),
        ),
      ];

      await rig.controller.redo(await rig.listed(held));

      expect(rig.serverRepo.recordReads.map((ids) => ids.length), [
        200,
        200,
        50,
      ]);
      expect(
        rig.replica.conflictSettledWith[held.id]!['records'],
        hasLength(450),
      );
    });

    test('GivenRangeAnswer_WhenRedoAccepted_ThenFeedExpandedAndRestRead'
        'ById', () async {
      final rig = _Rig();
      rig.serverHas(_a, 7);
      final (other, gone, later, created) = (_id(1), _id(2), _id(3), _id(4));
      final held = rig.conflict(
        route: '/api/transactions/$_a',
        assignedIds: {'id': created},
        baseVersions: const {_a: 3},
      );
      rig.serverRepo.answers[held.entry.sequence] = [
        const SendSettled(
          SettleHeaders(range: SettleRange(after: 'k1', through: 30)),
        ),
      ];
      rig.serverRepo.feed['k1'] = Success(
        feedPage(
          [upsert(_a, 27), upsert(other, 28), purge(gone, 29)],
          cursor: 'k2',
          hasMore: true,
        ),
      );
      rig.serverRepo.feed['k2'] = Success(
        feedPage([upsert(created, 30), upsert(later, 31)], cursor: 'k3'),
      );
      rig.serverRepo.bodies
        ..[_a] = upsert(_a, 27)
        ..[created] = upsert(created, 30);

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, isNull);
      expect(rig.rig.only(['changes']), ['changes k1', 'changes k2']);
      // The feed's body is used as it is; the target, the created record
      // and the purged one are read by id.
      final read = rig.serverRepo.recordReads.skip(1).expand((ids) => ids);
      expect(read.toSet(), {_a, created, gone});
      final records =
          rig.replica.conflictSettledWith[held.id]!['records']!
              as List<Map<String, Object?>>;
      expect(records.map((r) => r['id']).toSet(), {_a, other, gone, created});
      expect(records.singleWhere((r) => r['id'] == other), upsert(other, 28));
      expect(records.where((r) => r['id'] == later), isEmpty);
      expect(rig.rig.only(['discard']), isEmpty);
    });

    for (final code in ['cursor-expired', 'invalid-cursor']) {
      test('GivenRangeAnswerAndFeed410${code}_WhenRedoAccepted_ThenSafe'
          'SettlementRecordsSettled', () async {
        final rig = _Rig();
        rig.serverHas(_a, 7);
        final held = rig.conflict(
          route: '/api/transactions/$_a',
          baseVersions: const {_a: 3},
        );
        rig.serverRepo.answers[held.entry.sequence] = [
          const SendSettled(
            SettleHeaders(range: SettleRange(after: 'k1', through: 30)),
          ),
        ];
        rig.serverRepo.feed['k1'] = failure(
          FailureKind.serverError,
          code: code,
        );
        rig.serverRepo.bodies[_a] = upsert(_a, 27);

        final message = await rig.controller.redo(await rig.listed(held));

        expect(message, isNull);
        expect(rig.replica.conflictSettledWith[held.id], {
          'superseded': const <String, String>{},
          'records': [upsert(_a, 27)],
        });
        expect(rig.rig.only(['discard']), isEmpty);
        expect(rig.replica.conflictList, isEmpty);
      });
    }

    test('GivenACycleRunning_WhenRedoAccepted_ThenSentAtOnceAndSettled'
        'AfterTheCycleNotHeld (I2)', () async {
      final rig = _Rig();
      rig.serverHas(_a, 7);
      final held = rig.conflict(
        route: '/api/transactions/$_a',
        baseVersions: const {_a: 3},
      );
      rig.serverRepo.answers[held.entry.sequence] = [
        const SendSettled(SettleHeaders(versions: {_a: 8})),
      ];
      // A cycle holds the lock: it may pull the records the Redo settles.
      final cycle = Completer<void>();
      final running = rig.sync.serially(() async {
        rig.replica.log.add('cycle running');
        await cycle.future;
        rig.replica.log.add('cycle ended');
      });
      await pumpEventQueue();

      final redone = rig.controller.redo(await rig.listed(held));
      await pumpEventQueue();
      // The send is never under the lock; the settle's read and write are.
      expect(rig.rig.only(['send', 'records', 'conflictSettle']), [
        'records 1',
        'send ${held.entry.sequence}',
      ]);

      cycle.complete();
      await running;
      expect(await redone, isNull);

      final order = rig.rig.only(['cycle ended', 'records', 'conflictSettle']);
      expect(order, [
        'records 1',
        'cycle ended',
        'records 1',
        'conflictSettle ${held.id}',
      ]);
      expect(rig.sync.held, isFalse, reason: 'cycles go on afterwards');
    });

    test('GivenACycleRunning_WhenRedoAcceptedAndTheSettleFails_ThenThe'
        'FallbackDiscardWaitsForTheCycle (I2)', () async {
      final rig = _Rig();
      final held = rig.conflict(method: 'POST', route: '/api/transactions');
      rig.replica.conflictSettleFailures.add(
        failure(FailureKind.invalidInput, message: 'A record was refused.'),
      );
      final cycle = Completer<void>();
      final running = rig.sync.serially(() async {
        await cycle.future;
        rig.replica.log.add('cycle ended');
      });
      await pumpEventQueue();

      final redone = rig.controller.redo(await rig.listed(held));
      await pumpEventQueue();
      expect(rig.rig.only(['conflictSettle', 'discard']), isEmpty);

      cycle.complete();
      await running;
      expect(await redone, isNull);

      expect(rig.rig.only(['cycle ended', 'conflictSettle', 'discard']), [
        'cycle ended',
        'conflictSettle ${held.id} failed',
        'discard ${held.id}',
      ]);
      expect(rig.sync.held, isFalse);
    });

    test('GivenCoreRefusesTheSettlement_WhenRedoAccepted_ThenDiscardedAs'
        'Before', () async {
      final rig = _Rig();
      final held = rig.conflict(method: 'POST', route: '/api/transactions');
      rig.replica.conflictSettleFailures.add(
        failure(FailureKind.invalidInput, message: 'A record was refused.'),
      );

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, isNull);
      expect(rig.replica.conflictList, isEmpty);
      expect(rig.rig.only(['send', 'conflictSettle', 'discard', 'cycle']), [
        'send ${held.entry.sequence}',
        'conflictSettle ${held.id} failed',
        'discard ${held.id}',
        'cycle',
      ]);
    });

    test('GivenAnUpsertReadWithoutAVersion_WhenRedoAccepted_ThenDiscarded'
        'AsBefore', () async {
      final rig = _Rig();
      final held = rig.conflict(
        method: 'POST',
        route: '/api/transactions',
        assignedIds: const {'id': _created},
      );
      rig.serverRepo.bodies[_created] = {
        ...upsert(_created, 9),
        'version': null,
      };

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, isNull);
      expect(rig.rig.only(['conflictSettle', 'discard']), [
        'discard ${held.id}',
      ]);
    });

    test('GivenBodiesUnreadable_WhenRedoAccepted_ThenDiscardedAsBeforeAnd'
        'NotSentAgain', () async {
      final rig = _Rig();
      final held = rig.conflict(
        method: 'POST',
        route: '/api/transactions',
        assignedIds: const {'id': _created},
      );
      rig.serverRepo.recordsFailures.add(
        failure(FailureKind.unreachable, message: 'Offline.'),
      );

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, isNull);
      expect(rig.serverRepo.sent, hasLength(1));
      expect(rig.replica.conflictList, isEmpty);
      expect(rig.rig.only(['conflictSettle', 'discard', 'cycle']), [
        'discard ${held.id}',
        'cycle',
      ]);
    });

    test('GivenDependantOfARedoneCreateTheServerSuperseded_WhenDependant'
        'Redone_ThenSentWithTheServerId', () async {
      final rig = _Rig();
      final (device, server) = (_id(1), _id(2));
      final create = rig.conflict(
        method: 'POST',
        route: '/api/accounts',
        body: {'name': 'Wallet'},
        assignedIds: {'id': device},
      );
      final dependantEntry = rig.replica.write(
        body: {'accountId': device, 'amount': '3.00'},
      );
      rig.replica.pending.remove(dependantEntry);
      final dependant = FakeConflict(
        entry: dependantEntry,
        status: 412,
        code: 'depends-on-refused-change',
        message: 'depends on a refused change',
        dependsOn: create.entry.sequence,
      );
      rig.replica.conflictList.add(dependant);
      rig.serverRepo.answers[create.entry.sequence] = [
        SendSettled(
          SettleHeaders(versions: {server: 40}, superseded: {device: server}),
        ),
      ];
      rig.serverRepo.bodies[server] = upsert(server, 40, resource: 'accounts');

      expect(await rig.controller.redo(await rig.listed(create)), isNull);
      // The core rewrote the dependant: it names the server's id now, and
      // its dependsOn names a change no longer listed.
      final rewritten = await rig.listed(dependant);
      expect(rewritten.entry.body, {'accountId': server, 'amount': '3.00'});
      expect(rewritten.dependsOn, create.entry.sequence);

      expect(await rig.controller.redo(rewritten), isNull);

      expect(rig.serverRepo.sentEntries.last.body, {
        'accountId': server,
        'amount': '3.00',
      });
      expect(
        rig.serverRepo.recordReads.expand((ids) => ids),
        isNot(contains(device)),
      );
      expect(
        rig.replica.records[server],
        upsert(server, 40, resource: 'accounts'),
      );
      expect(rig.replica.conflictList, isEmpty);
    });
  });

  group('Discard (UC-59 AF-03)', () {
    test('GivenConflict_WhenDiscarded_ThenRemovedNothingSentAndCycle'
        'Requested (A44)', () async {
      final rig = _Rig();
      final kept = rig.conflict(method: 'POST', route: '/api/transactions');
      final dropped = rig.conflict(method: 'POST', route: '/api/transfers');
      await rig.read();

      final message = await rig.controller.discard(dropped.id);

      expect(message, isNull);
      expect(rig.serverRepo.sent, isEmpty);
      expect((await rig.read()).map((c) => c.id), [kept.id]);
      expect(rig.rig.only(['discard', 'cycle']), [
        'discard ${dropped.id}',
        'cycle',
      ]);
    });

    test('GivenOffline_WhenDiscarded_ThenRemoved', () async {
      final rig = _Rig(server: ServerSession.unverified);
      final held = rig.conflict(method: 'POST', route: '/api/transactions');

      expect(await rig.controller.discard(held.id), isNull);
      expect(await rig.read(), isEmpty);
    });

    test('GivenCoreFails_WhenDiscarded_ThenMessageAndNoCycle', () async {
      final rig = _Rig();
      final held = rig.conflict(method: 'POST', route: '/api/transactions');
      await rig.read();
      rig.replica.reachable = false;

      final message = await rig.controller.discard(held.id);

      expect(message, coreUnreachableMessage);
      expect(rig.sync.cycles, 0);
      expect(rig.replica.conflictList, hasLength(1));
    });
  });

  group('the list (FR-SY-12)', () {
    test(
      'GivenConflictsOutOfSequence_WhenRead_ThenOldestFirst (AF-04)',
      () async {
        final rig = _Rig();
        final first = rig.conflict(method: 'POST', route: '/api/accounts');
        final second = rig.conflict(method: 'POST', route: '/api/transactions');
        rig.replica.conflictList
          ..clear()
          ..addAll([
            FakeConflict(
              entry: second.entry,
              status: 412,
              code: 'depends-on-refused-change',
              message: 'depends on a refused change',
              dependsOn: first.entry.sequence,
            ),
            first,
          ]);

        final listed = await rig.read();

        expect(listed.map((c) => c.entry.sequence), [
          first.entry.sequence,
          second.entry.sequence,
        ]);
      },
    );

    test(
      'GivenConflictCountChanges_WhenSyncReports_ThenListReadAgain',
      () async {
        final rig = _Rig();
        rig.conflict(method: 'POST', route: '/api/accounts');
        await rig.read();
        rig.conflict(method: 'POST', route: '/api/transactions');

        rig.sync.become(const SyncStatus(SyncPhase.synced, conflicts: 2));

        expect(await rig.read(), hasLength(2));
      },
    );
  });
}
