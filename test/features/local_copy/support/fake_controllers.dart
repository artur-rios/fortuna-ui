/// The local copy's controllers, as the screens see them: a state the test
/// sets, and the calls the screens make, recorded.
library;

import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/start_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';

/// Sync's status, as the test sets it; no cycle, no timer.
class FakeSync extends SyncController {
  FakeSync([this.initial = const SyncStatus(SyncPhase.idle)]);

  final SyncStatus initial;

  @override
  SyncStatus build() => initial;

  void become(SyncStatus next) => state = next;

  /// The cycles requested, counted; none runs.
  int cycles = 0;

  /// Runs when a cycle is requested.
  void Function()? onCycle;

  @override
  Future<void> requestCycle() async {
    cycles++;
    onCycle?.call();
  }
}

/// A start the test drives: each call is recorded, and [onStart] says what
/// starting does.
class FakeStart extends StartCopyController {
  FakeStart([this.initial = const StartIdle()]);

  final StartCopyState initial;
  final calls = <String>[];

  /// What [start] does, after it is recorded.
  void Function(FakeStart start)? onStart;

  @override
  StartCopyState build() => initial;

  void become(StartCopyState next) => state = next;

  @override
  Future<void> start() async {
    calls.add('start');
    onStart?.call(this);
  }

  @override
  Future<void> submitPassword({
    required String name,
    required String password,
  }) async => calls.add('submit:$name:$password');

  @override
  void confirmSaved() => calls.add('confirmSaved');

  @override
  void declineSaved() => calls.add('declineSaved');

  @override
  void cancel() {
    calls.add('cancel');
    state = const StartIdle();
  }
}

/// A session the test sets.
class FixedSession extends SessionController {
  FixedSession(this.session);

  final SessionState session;

  @override
  SessionState build() => session;
}
