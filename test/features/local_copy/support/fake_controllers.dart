/// The local copy's controllers, as the screens see them: a state the test
/// sets, and the calls the screens make, recorded.
library;

import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_sign_out.dart';
import 'package:fortuna_ui/features/local_copy/state/keep_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/start_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/turn_off_controller.dart';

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
  Future<void> discardUnownedData() async => calls.add('discardUnownedData');

  /// What [useThisDeviceOnly] answers.
  bool entersLocalMode = false;

  @override
  Future<bool> useThisDeviceOnly() async {
    calls.add('useThisDeviceOnly');
    return entersLocalMode;
  }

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

/// A return to server only the test drives: each call is recorded, and
/// [onTurnOff] says what turning off does.
class FakeTurnOff extends TurnOffController {
  FakeTurnOff([this.initial = const TurnOffIdle()]);

  final TurnOffState initial;
  final calls = <String>[];

  /// What [turnOff] does, after it is recorded.
  void Function(FakeTurnOff turnOff)? onTurnOff;

  @override
  TurnOffState build() => initial;

  void become(TurnOffState next) => state = next;

  @override
  Future<void> turnOff() async {
    calls.add('turnOff');
    onTurnOff?.call(this);
  }

  @override
  void dismiss() {
    calls.add('dismiss');
    state = const TurnOffIdle();
  }

  @override
  Future<void> discardLostCopy() async => calls.add('discardLostCopy');
}

/// A sign-out of a copy the test drives: each call is recorded, and
/// [onBegin] says what beginning does.
class FakeCopySignOut extends CopySignOutController {
  FakeCopySignOut([this.initial = const CopySignOutIdle()]);

  final CopySignOutState initial;
  final calls = <String>[];

  /// What [begin] does, after it is recorded.
  void Function(FakeCopySignOut signOut)? onBegin;

  @override
  CopySignOutState build() => initial;

  void become(CopySignOutState next) => state = next;

  @override
  Future<void> begin() async {
    calls.add('begin');
    onBegin?.call(this);
  }

  @override
  Future<void> sendThem() async => calls.add('sendThem');

  @override
  Future<void> saveAndSignOut() async => calls.add('saveAndSignOut');

  @override
  Future<void> signOut() async => calls.add('signOut');

  @override
  Future<void> discardLostAndSignOut() async =>
      calls.add('discardLostAndSignOut');

  @override
  void confirmSaved() => calls.add('confirmSaved');

  @override
  void declineSaved() => calls.add('declineSaved');

  @override
  void cancel() {
    calls.add('cancel');
    state = const CopySignOutIdle();
  }
}

/// Keeping the copy, driven by the test: each call is recorded, and
/// [onBegin] says what beginning does.
class FakeKeepCopy extends KeepCopyController {
  FakeKeepCopy([this.initial = const KeepCopyIdle()]);

  final KeepCopyState initial;
  final calls = <String>[];

  /// The figures the controller holds once the copy ended.
  @override
  int unsent = 0;
  @override
  int conflicts = 0;

  /// What [begin] does, after it is recorded.
  void Function(FakeKeepCopy keep)? onBegin;

  @override
  KeepCopyState build() => initial;

  void become(KeepCopyState next) => state = next;

  @override
  Future<void> begin() async {
    calls.add('begin');
    onBegin?.call(this);
  }

  @override
  Future<void> keep({required String name, required String secret}) async =>
      calls.add('keep:$name:$secret');

  @override
  Future<void> renewCodes({
    required String name,
    required String secret,
  }) async => calls.add('renewCodes:$name:$secret');

  @override
  void useRecoveryCode() => calls.add('useRecoveryCode');

  @override
  void useSecret() => calls.add('useSecret');

  @override
  void askContinueWithoutCodes() => calls.add('askContinueWithoutCodes');

  @override
  Future<void> continueWithoutCodes() async =>
      calls.add('continueWithoutCodes');

  @override
  Future<void> recoverWithCode({
    required String name,
    required String recoveryCode,
    required String newSecret,
  }) async => calls.add('recover:$name:$recoveryCode:$newSecret');

  @override
  Future<void> confirmCodes() async => calls.add('confirmCodes');

  @override
  Future<void> retry() async => calls.add('retry');

  @override
  void cancel() {
    calls.add('cancel');
    state = const KeepCopyIdle();
  }

  @override
  void subscribedAgain() {
    calls.add('subscribedAgain');
    state = const KeepCopyIdle();
  }
}

/// A session the test sets.
class FixedSession extends SessionController {
  FixedSession(this.session);

  final SessionState session;

  @override
  SessionState build() => session;
}
