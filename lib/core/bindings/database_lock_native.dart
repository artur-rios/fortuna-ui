/// The database's lock file, natively (`dart:io`).
///
/// An exclusive, non-blocking lock on `<database>.lock`: the operating system
/// releases it when the process ends, so a copy of Fortuna that crashed never
/// leaves a lock behind. The file itself stays, empty; only the lock matters.
library;

import 'dart:io';

import 'locking_core_dispatcher.dart';

/// The locks this process holds, by path.
///
/// Shared within the process because the dispatcher is rebuilt (a mode
/// change, "Try again") while the previous one is still shutting down. On
/// POSIX a second lock from the same process would be granted anyway, but on
/// Windows it would be refused, and Fortuna would report itself as open
/// elsewhere.
final Map<String, _HeldFile> _held = {};

class _HeldFile {
  _HeldFile(this.file);

  final RandomAccessFile file;
  var holders = 0;
}

/// How many dispatchers of this process hold the lock at [path]. For tests.
int heldDatabaseLockCount(String path) => _held[path]?.holders ?? 0;

/// Takes the lock at [path], or answers `null` when another process holds it.
///
/// A lock file that cannot be made (a read-only or missing folder) does not
/// block the start: the core, opening the database beside it, reports what is
/// actually wrong.
Future<DatabaseLock?> acquireDatabaseFileLock(String path) async {
  final existing = _held[path];
  if (existing != null) {
    existing.holders++;
    return _SharedLock(path);
  }

  final RandomAccessFile file;
  try {
    file = await File(path).open(mode: FileMode.append);
  } on FileSystemException {
    return const _NoLock();
  }

  try {
    await file.lock(FileLock.exclusive);
  } on FileSystemException {
    await file.close();
    return null;
  }

  // Another dispatcher of this process may have taken it while this one
  // waited on the file system.
  final raced = _held[path];
  if (raced != null) {
    await file.close();
    raced.holders++;
    return _SharedLock(path);
  }

  _held[path] = _HeldFile(file)..holders = 1;
  return _SharedLock(path);
}

class _SharedLock implements DatabaseLock {
  _SharedLock(this.path);

  final String path;
  var _released = false;

  @override
  Future<void> release() async {
    if (_released) return;
    _released = true;

    final held = _held[path];
    if (held == null) return;
    held.holders--;
    if (held.holders > 0) return;

    _held.remove(path);
    // Closing the file releases its lock.
    await held.file.close();
  }
}

class _NoLock implements DatabaseLock {
  const _NoLock();

  @override
  Future<void> release() async {}
}
