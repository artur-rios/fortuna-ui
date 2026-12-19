@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/database_lock_native.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('fortuna-lock-');
    addTearDown(() => directory.delete(recursive: true));
  });

  group('acquireDatabaseFileLock', () {
    test('Given no lock file yet '
        'When the lock is taken '
        'Then the file is created and the lock is held', () async {
      final path = '${directory.path}/fortuna.db.lock';

      final lock = await acquireDatabaseFileLock(path);

      expect(lock, isNotNull);
      expect(File(path).existsSync(), isTrue);
      await lock!.release();
    });

    test('Given this process already holds the lock '
        'When another dispatcher in it asks for it '
        'Then it shares the lock, which is held until both release', () async {
      final path = '${directory.path}/fortuna.db.lock';

      final first = await acquireDatabaseFileLock(path);
      final second = await acquireDatabaseFileLock(path);
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(heldDatabaseLockCount(path), 2);

      await first!.release();
      expect(heldDatabaseLockCount(path), 1);
      await second!.release();
      expect(heldDatabaseLockCount(path), 0);
    });

    test('Given a lock released twice '
        'When it is released again '
        'Then the count does not go below what others hold', () async {
      final path = '${directory.path}/fortuna.db.lock';
      final first = await acquireDatabaseFileLock(path);
      final second = await acquireDatabaseFileLock(path);

      await first!.release();
      await first.release();

      expect(heldDatabaseLockCount(path), 1);
      await second!.release();
    });

    test(
      'Given a folder the lock file cannot be made in '
      'When the lock is asked for '
      'Then the start is not blocked: the core reports its own error',
      () async {
        final path = '${directory.path}/missing/fortuna.db.lock';

        final lock = await acquireDatabaseFileLock(path);

        expect(lock, isNotNull);
        await lock!.release();
      },
    );
  });
}
