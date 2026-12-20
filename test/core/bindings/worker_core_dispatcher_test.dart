import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/worker_core_dispatcher.dart';

/// What a [FakePort] answers a post with, or `null` to leave it pending.
typedef Answer = CoreWorkerReply? Function(
  int id,
  String symbol,
  String request,
);

/// Stands in for the browser's worker, so the dispatcher is tested on the VM.
class FakePort implements CoreWorkerPort {
  FakePort(this.answer);

  final Answer answer;
  final List<(int, String, String)> posts = [];
  final _replies = StreamController<CoreWorkerReply>();
  bool terminated = false;

  /// The symbols posted, in order.
  List<String> get symbols => [for (final post in posts) post.$2];

  @override
  void post(int id, String symbol, String request) {
    posts.add((id, symbol, request));
    final reply = answer(id, symbol, request);
    if (reply != null) _replies.add(reply);
  }

  /// Sends [reply] as though the worker posted it.
  void reply(CoreWorkerReply reply) => _replies.add(reply);

  @override
  Stream<CoreWorkerReply> get replies => _replies.stream;

  @override
  void terminate() => terminated = true;
}

/// Hands out a new port per call to the factory, answering with [answers] in
/// turn (the last one for every later port).
class FakePorts {
  FakePorts(this.answers);

  final List<Answer> answers;
  final List<FakePort> opened = [];

  FakePort open() {
    final answer = answers[opened.length.clamp(0, answers.length - 1)];
    final port = FakePort(answer);
    opened.add(port);
    return port;
  }
}

CoreWorkerReply? ok(int id, String symbol, String request) =>
    CoreWorkerReply.response(id: id, status: 200, body: '{"success":true}');

Answer failingWith(CoreUnavailableKind kind) =>
    (id, symbol, request) => CoreWorkerReply.error(
      id: id,
      kind: kind,
      message: 'The worker says ${kind.name}.',
    );

Matcher throwsKind(CoreUnavailableKind kind) =>
    throwsA(isA<CoreUnavailable>().having((error) => error.kind, 'kind', kind));

void main() {
  group('WorkerCoreDispatcher', () {
    test('GivenAReply_WhenCalled_ThenTheBodyIsReturnedByteForByte', () async {
      const body = '{"data":{"amount":123456789012345.6789}}';
      final ports = FakePorts([
        (id, symbol, request) =>
            CoreWorkerReply.response(id: id, status: 200, body: body),
      ]);
      final dispatcher = WorkerCoreDispatcher(ports.open);

      final response = await dispatcher.call('fortuna_api_tags_get', '{}');

      expect(response.status, 200);
      expect(response.body, equals(body));
      final (_, symbol, request) = ports.opened.single.posts.single;
      expect((symbol, request), ('fortuna_api_tags_get', '{}'));
    });

    test('GivenAnOpenElsewhereReply_WhenCalled_ThenItThrowsOpenElsewhere_AndTheNextCallUsesANewPort', () async {
      final ports = FakePorts([
        failingWith(CoreUnavailableKind.openElsewhere),
        ok,
      ]);
      final dispatcher = WorkerCoreDispatcher(ports.open);
      final problems = <CoreUnavailableKind>[];
      dispatcher.problems.listen(problems.add);

      await expectLater(
        dispatcher.call('fortuna_api_tags_get', '{}'),
        throwsKind(CoreUnavailableKind.openElsewhere),
      );
      expect(ports.opened.single.terminated, isTrue);

      final response = await dispatcher.call('fortuna_api_tags_get', '{}');

      expect(response.status, 200);
      expect(ports.opened, hasLength(2));
      expect(ports.opened[1].symbols, ['fortuna_api_tags_get']);
      expect(problems, [CoreUnavailableKind.openElsewhere]);
    });

    test('GivenAProblemBeforeAnyoneListens_WhenProblemsIsListenedTo_ThenTheLatestProblemIsDelivered', () async {
      // At start the first calls meet another tab's lock before the notice
      // is listening; a broadcast alone would drop the problem.
      final ports = FakePorts([failingWith(CoreUnavailableKind.openElsewhere)]);
      final dispatcher = WorkerCoreDispatcher(ports.open);

      await expectLater(
        dispatcher.call('fortuna_api_local_accounts_status_get', '{}'),
        throwsKind(CoreUnavailableKind.openElsewhere),
      );

      final problems = <CoreUnavailableKind>[];
      dispatcher.problems.listen(problems.add);
      await pumpEventQueue();

      expect(problems, [CoreUnavailableKind.openElsewhere]);
    });

    test('GivenASuccessfulCallAfterAProblem_WhenProblemsIsListenedTo_ThenNothingStaleIsDelivered', () async {
      final ports = FakePorts([
        failingWith(CoreUnavailableKind.openElsewhere),
        ok,
      ]);
      final dispatcher = WorkerCoreDispatcher(ports.open);
      await expectLater(
        dispatcher.call('fortuna_api_tags_get', '{}'),
        throwsKind(CoreUnavailableKind.openElsewhere),
      );
      await dispatcher.call('fortuna_api_tags_get', '{}');

      final problems = <CoreUnavailableKind>[];
      dispatcher.problems.listen(problems.add);
      await pumpEventQueue();

      expect(problems, isEmpty);
    });

    test(
      'GivenAListener_WhenAProblemIsReported_ThenItIsDeliveredOnce',
      () async {
        final ports = FakePorts([
          failingWith(CoreUnavailableKind.storageUnavailable),
        ]);
        final dispatcher = WorkerCoreDispatcher(ports.open);
        final problems = <CoreUnavailableKind>[];
        dispatcher.problems.listen(problems.add);

        await expectLater(
          dispatcher.call('fortuna_api_tags_get', '{}'),
          throwsKind(CoreUnavailableKind.storageUnavailable),
        );
        await pumpEventQueue();

        expect(problems, [CoreUnavailableKind.storageUnavailable]);
      },
    );

    test('GivenACrash_WhenTwoCallsArePending_ThenBothFailCrashed_AndTheNextCallReinitializesOnANewPort', () async {
      const configuration = '{"databasePath":"fortuna.db"}';
      final ports = FakePorts([
        (id, symbol, request) => symbol == initializeSymbol
            ? CoreWorkerReply.response(id: id, status: 200, body: '')
            : null,
        // 409 is "already initialized", which counts as ready.
        (id, symbol, request) => symbol == initializeSymbol
            ? CoreWorkerReply.response(id: id, status: 409, body: '')
            : CoreWorkerReply.response(id: id, status: 200, body: '[]'),
      ]);
      final dispatcher = WorkerCoreDispatcher(ports.open);
      final problems = <CoreUnavailableKind>[];
      dispatcher.problems.listen(problems.add);

      await dispatcher.initialize(configuration);
      final first = dispatcher.call('fortuna_api_tags_get', '{}');
      final second = dispatcher.call('fortuna_api_accounts_get', '{}');
      final firstFailure = expectLater(
        first,
        throwsKind(CoreUnavailableKind.crashed),
      );
      final secondFailure = expectLater(
        second,
        throwsKind(CoreUnavailableKind.crashed),
      );
      await pumpEventQueue();

      final crashed = ports.opened.single;
      crashed.reply(
        CoreWorkerReply.error(
          id: crashed.posts[1].$1,
          kind: CoreUnavailableKind.crashed,
          message: 'panicked at src/lib.rs',
        ),
      );
      await firstFailure;
      await secondFailure;
      expect(crashed.terminated, isTrue);

      final response = await dispatcher.call('fortuna_api_tags_get', '{}');

      expect((response.status, response.body), (200, '[]'));
      final fresh = ports.opened[1];
      expect(fresh.posts.first.$2, initializeSymbol);
      expect(fresh.posts.first.$3, configuration);
      expect(fresh.symbols, [initializeSymbol, 'fortuna_api_tags_get']);
      expect(problems, [CoreUnavailableKind.crashed]);
    });

    test(
      'GivenACoreModuleThatFailedToLoad_WhenCalledAgain_ThenANewWorkerLoadsIt',
      () async {
        const configuration = '{"databasePath":"fortuna.db"}';
        // The worker answers a module that would not load (a network
        // failure) `crashed`, not `storageUnavailable`: nothing is wrong with
        // the browser's storage, and a new worker fetches the module again.
        final ports = FakePorts([
          (id, symbol, request) => CoreWorkerReply.error(
            id: id,
            kind: CoreUnavailableKind.crashed,
            message: 'Failed to fetch dynamically imported module',
          ),
          ok,
        ]);
        final dispatcher = WorkerCoreDispatcher(ports.open);
        final problems = <CoreUnavailableKind>[];
        dispatcher.problems.listen(problems.add);

        await expectLater(
          dispatcher.initialize(configuration),
          throwsKind(CoreUnavailableKind.crashed),
        );
        expect(ports.opened.single.terminated, isTrue);

        final response = await dispatcher.call('fortuna_api_tags_get', '{}');

        expect(response.status, 200);
        expect(ports.opened[1].symbols, [
          initializeSymbol,
          'fortuna_api_tags_get',
        ]);
        expect(problems, [CoreUnavailableKind.crashed]);
      },
    );

    test(
      'GivenStorageUnavailable_WhenCalled_ThenItThrowsStorageUnavailable',
      () async {
        final ports = FakePorts([
          failingWith(CoreUnavailableKind.storageUnavailable),
        ]);
        final dispatcher = WorkerCoreDispatcher(ports.open);

        await expectLater(
          dispatcher.call('fortuna_api_tags_get', '{}'),
          throwsA(
            isA<CoreUnavailable>()
                .having(
                  (error) => error.kind,
                  'kind',
                  CoreUnavailableKind.storageUnavailable,
                )
                .having(
                  (error) => error.message,
                  'message',
                  'The worker says storageUnavailable.',
                ),
          ),
        );
      },
    );

    test(
      'GivenADisposedDispatcher_WhenCalled_ThenItThrowsUnavailable',
      () async {
        final ports = FakePorts([ok]);
        final dispatcher = WorkerCoreDispatcher(ports.open);

        await dispatcher.dispose();

        await expectLater(
          dispatcher.call('fortuna_api_tags_get', '{}'),
          throwsKind(CoreUnavailableKind.unavailable),
        );
        expect(ports.opened, isEmpty);
      },
    );

    test('GivenARunningWorker_WhenDisposed_ThenTheCoreIsShutDownAndTheWorkerTerminated', () async {
      final ports = FakePorts([ok]);
      final dispatcher = WorkerCoreDispatcher(ports.open);
      await dispatcher.call('fortuna_api_tags_get', '{}');

      await dispatcher.dispose();

      final port = ports.opened.single;
      expect(port.symbols.last, 'fortuna_shutdown');
      expect(port.terminated, isTrue);
    });

    test(
      'GivenARunningWorker_WhenAbandoned_ThenTerminatedWithoutTheCoreShutdown',
      () async {
        final ports = FakePorts([ok]);
        final dispatcher = WorkerCoreDispatcher(ports.open);
        await dispatcher.call('fortuna_api_tags_get', '{}');

        await dispatcher.abandon();

        final port = ports.opened.single;
        expect(port.symbols, isNot(contains('fortuna_shutdown')));
        expect(port.terminated, isTrue);
        await expectLater(
          dispatcher.call('fortuna_api_tags_get', '{}'),
          throwsKind(CoreUnavailableKind.unavailable),
        );
      },
    );

    test('GivenAReplayThatFails_WhenCalled_ThenItThrowsUnavailable_AndTheNextCallTriesANewPort', () async {
      final ports = FakePorts([
        // The first worker initializes, then dies.
        (id, symbol, request) => symbol == initializeSymbol
            ? CoreWorkerReply.response(id: id, status: 200, body: '')
            : CoreWorkerReply.error(
                id: id,
                kind: CoreUnavailableKind.crashed,
                message: 'trap',
              ),
        // The second cannot initialize.
        (id, symbol, request) =>
            CoreWorkerReply.response(id: id, status: 500, body: 'locked'),
        ok,
      ]);
      final dispatcher = WorkerCoreDispatcher(ports.open);
      await dispatcher.initialize('{}');
      await expectLater(
        dispatcher.call('a', '{}'),
        throwsKind(CoreUnavailableKind.crashed),
      );

      await expectLater(
        dispatcher.call('a', '{}'),
        throwsA(
          isA<CoreUnavailable>()
              .having((e) => e.kind, 'kind', CoreUnavailableKind.unavailable)
              .having((e) => e.message, 'message', coreCouldNotStartMessage),
        ),
      );
      expect(ports.opened[1].symbols, [initializeSymbol]);
      expect(ports.opened[1].terminated, isTrue);

      final response = await dispatcher.call('a', '{}');

      expect(response.status, 200);
      expect(ports.opened[2].symbols, [initializeSymbol, 'a']);
    });

    test(
      'GivenAWorkerThatCannotBeStarted_WhenCalled_ThenItThrowsUnavailable',
      () async {
        final dispatcher = WorkerCoreDispatcher(
          () => throw StateError('no workers here'),
        );

        await expectLater(
          dispatcher.call('a', '{}'),
          throwsKind(CoreUnavailableKind.unavailable),
        );
      },
    );

    test('GivenAWorkerThatCannotBeStarted_WhenCalled_ThenTheMessageIsTheGenericTextNotTheBrowsersError', () async {
      final dispatcher = WorkerCoreDispatcher(
        () => throw StateError("SecurityError: Failed to construct 'Worker'"),
      );

      await expectLater(
        dispatcher.call('a', '{}'),
        throwsA(
          isA<CoreUnavailable>()
              .having((e) => e.kind, 'kind', CoreUnavailableKind.unavailable)
              .having(
                (e) => e.message,
                'message',
                'Fortuna could not start its local core. Restart Fortuna, '
                    'or connect to an instance.',
              ),
        ),
      );
    });
  });

  group('coreUnavailableKindNamed', () {
    test('GivenTheWorkersKinds_WhenNamed_ThenEachIsItsKind', () {
      expect(
        coreUnavailableKindNamed('openElsewhere'),
        CoreUnavailableKind.openElsewhere,
      );
      expect(
        coreUnavailableKindNamed('storageUnavailable'),
        CoreUnavailableKind.storageUnavailable,
      );
      expect(coreUnavailableKindNamed('crashed'), CoreUnavailableKind.crashed);
    });

    test('GivenAnUnknownKind_WhenNamed_ThenItIsCrashed', () {
      expect(coreUnavailableKindNamed('timeout'), CoreUnavailableKind.crashed);
      expect(coreUnavailableKindNamed(null), CoreUnavailableKind.crashed);
    });
  });

  group('CoreUnavailable', () {
    test('GivenNoKind_WhenRaised_ThenItIsUnavailable', () {
      expect(
        const CoreUnavailable('gone').kind,
        CoreUnavailableKind.unavailable,
      );
    });
  });
}
