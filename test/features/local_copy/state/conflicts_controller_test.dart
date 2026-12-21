import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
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
        'VersionThenRemoved (UC-59 main flow)', () async {
      final rig = _Rig();
      rig.serverHas(_a, 7);
      final held = rig.conflict(
        route: '/api/transactions/$_a',
        assignedIds: const {'counterparty:acme': _created},
        baseVersions: const {_a: 3},
      );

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
      // Settled, discarded, then a cycle brings the records in through the
      // feed (design 3.5): nothing is applied directly.
      expect(rig.rig.only(['send', 'discard', 'cycle', 'apply', 'settle']), [
        'send ${held.entry.sequence}',
        'discard ${held.id}',
        'cycle',
      ]);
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

      expect(rig.serverRepo.recordReads.single.toSet(), {_a, _b, _c});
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

    test('GivenNullIfMatch_WhenRedone_ThenNoRecordsReadNoIfMatch', () async {
      final rig = _Rig();
      final held = rig.conflict(
        method: 'POST',
        route: '/api/transactions',
        assignedIds: const {'id': _created},
      );
      expect(held.entry.ifMatch, isNull);

      final message = await rig.controller.redo(await rig.listed(held));

      expect(message, isNull);
      expect(rig.serverRepo.recordReads, isEmpty);
      expect(rig.serverRepo.sent.single.ifMatch, isNull);
      expect(rig.serverRepo.sentEntries.single.assignedIds, {'id': _created});
      expect(rig.replica.conflictList, isEmpty);
      expect(rig.sync.cycles, 1);
    });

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

    test('GivenRedoAcceptedAndDiscardFailed_WhenRedoneAgain_ThenOnly'
        'DiscardedNeverSentTwice', () async {
      final rig = _Rig();
      final held = rig.conflict(method: 'POST', route: '/api/transactions');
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
      expect(rig.sync.cycles, 1);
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
