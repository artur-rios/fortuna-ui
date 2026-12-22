import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/bindings/locking_core_dispatcher.dart';

import 'core_dispatcher_test.dart' show FakeDispatcher;

/// A dispatcher beneath that can be stopped without the core's shutdown.
class _AbandonableDispatcher extends FakeDispatcher
    implements AbandonableCoreDispatcher {
  bool abandoned = false;

  @override
  Future<void> abandon() async => abandoned = true;
}

class FakeLock implements DatabaseLock {
  bool released = false;

  @override
  Future<void> release() async => released = true;
}

/// Hands out a lock for a path no other copy holds, and records every ask.
class FakeLocks {
  final Set<String> heldElsewhere = {};
  final List<String> asked = [];
  final List<FakeLock> given = [];

  Future<DatabaseLock?> acquire(String path) async {
    asked.add(path);
    if (heldElsewhere.contains(path)) return null;
    final lock = FakeLock();
    given.add(lock);
    return lock;
  }
}

const _configuration =
    '{"databasePath":"/data/fortuna.db","localAuthEnabled":true}';

void main() {
  group('LockingCoreDispatcher', () {
    test('Given no other copy has the database open '
        'When the core is initialized '
        'Then the lock beside the database is taken first', () async {
      final inner = FakeDispatcher();
      final locks = FakeLocks();
      final dispatcher = LockingCoreDispatcher(inner, acquire: locks.acquire);

      final response = await dispatcher.initialize(_configuration);

      expect(response.status, 200);
      expect(locks.asked, ['/data/fortuna.db.lock']);
      expect(inner.initializations, 1);
    });

    test('Given another copy of Fortuna has the database open '
        'When the core is initialized '
        'Then it is refused as open elsewhere and the core is not '
        'initialized', () async {
      final inner = FakeDispatcher();
      final locks = FakeLocks()..heldElsewhere.add('/data/fortuna.db.lock');
      final dispatcher = LockingCoreDispatcher(inner, acquire: locks.acquire);

      await expectLater(
        dispatcher.initialize(_configuration),
        throwsA(
          isA<CoreUnavailable>().having(
            (error) => error.kind,
            'kind',
            CoreUnavailableKind.openElsewhere,
          ),
        ),
      );
      expect(inner.initializations, 0);
    });

    test('Given a start refused because another copy had the database open '
        'When a screen starts listening for problems '
        'Then it is told, until a later start succeeds', () async {
      final locks = FakeLocks()..heldElsewhere.add('/data/fortuna.db.lock');
      final dispatcher = LockingCoreDispatcher(
        FakeDispatcher(),
        acquire: locks.acquire,
      );
      await expectLater(
        dispatcher.initialize(_configuration),
        throwsA(isA<CoreUnavailable>()),
      );

      expect(
        await dispatcher.problems.first,
        CoreUnavailableKind.openElsewhere,
      );

      locks.heldElsewhere.clear();
      await dispatcher.initialize(_configuration);

      final late = <CoreUnavailableKind>[];
      final subscription = dispatcher.problems.listen(late.add);
      await pumpEventQueue();
      await subscription.cancel();
      expect(late, isEmpty);
    });

    test('Given the lock was taken '
        'When the core is initialized again '
        'Then the lock is not asked for twice', () async {
      final locks = FakeLocks();
      final dispatcher = LockingCoreDispatcher(
        FakeDispatcher(),
        acquire: locks.acquire,
      );

      await dispatcher.initialize(_configuration);
      await dispatcher.initialize(_configuration);

      expect(locks.asked, hasLength(1));
    });

    test('Given the lock was taken '
        'When the dispatcher is disposed '
        'Then the core shuts down, and then the lock is released', () async {
      final inner = FakeDispatcher();
      final locks = FakeLocks();
      final dispatcher = LockingCoreDispatcher(inner, acquire: locks.acquire);
      await dispatcher.initialize(_configuration);

      await dispatcher.dispose();

      expect(inner.disposed, isTrue);
      expect(locks.given.single.released, isTrue);
    });

    test('Given a configuration with no database path '
        'When the core is initialized '
        'Then no lock is asked for and the core decides', () async {
      final inner = FakeDispatcher();
      final locks = FakeLocks();
      final dispatcher = LockingCoreDispatcher(inner, acquire: locks.acquire);

      await dispatcher.initialize('{"databasePath":""}');

      expect(locks.asked, isEmpty);
      expect(inner.initializations, 1);
    });

    test(
      'Given the lock was taken '
      'When the dispatcher is abandoned '
      'Then the core beneath is not shut down, and the lock is released',
      () async {
        final inner = _AbandonableDispatcher();
        final locks = FakeLocks();
        final dispatcher = LockingCoreDispatcher(inner, acquire: locks.acquire);
        await dispatcher.initialize(_configuration);

        await dispatcher.abandon();

        expect(inner.disposed, isFalse);
        expect(inner.abandoned, isTrue);
        expect(locks.given.single.released, isTrue);
      },
    );
  });
}
