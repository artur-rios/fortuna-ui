import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/copy_transport.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart'
    show importOutcomeUnknownCode;
import 'package:fortuna_ui/features/local_copy/data/replica_providers.dart';
import 'package:fortuna_ui/features/local_copy/data/sync_server_repository.dart';
import 'package:fortuna_ui/features/local_copy/domain/sync_status.dart';
import 'package:fortuna_ui/features/local_copy/state/conflicts_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/copy_ending_resolver.dart';
import 'package:fortuna_ui/features/local_copy/state/device_mode.dart';
import 'package:fortuna_ui/features/local_copy/state/start_copy_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_cycle.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_host.dart';
import 'package:fortuna_ui/features/local_copy/ui/local_copy_texts.dart';
import 'package:fortuna_ui/features/session/state/session_restore_controller.dart';

import '../support/fake_sync_timers.dart';
import '../support/replica_rig.dart';

const _address = 'https://fortuna.example';
const _subject = 'copy-subject';
const _marker = LocalCopyMarker(address: _address, subject: _subject);

SignedIn _session({
  String subject = _subject,
  ServerSession server = ServerSession.verified,
}) => SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: subject,
  server: server,
);

/// The marker as stored, decoded.
Map<String, Object?>? _stored(String? json) =>
    json == null ? null : jsonDecode(json) as Map<String, Object?>;

CycleStopped _stopped(SyncStop reason, {int pending = 1}) =>
    CycleStopped(reason, 'stopped', pending: pending);

/// A cycle that answers what the test queued, [CycleDone] otherwise, and can
/// be held mid-run.
class _Cycle implements SyncCycle {
  final runs = <bool>[];
  final outcomes = <CycleOutcome>[];
  Completer<void>? hold;
  Object? throws;
  int running = 0;
  int mostAtOnce = 0;

  @override
  Future<CycleOutcome> run({
    bool sendOnly = false,
    bool Function()? yieldTo,
  }) async {
    runs.add(sendOnly);
    running++;
    mostAtOnce = math.max(mostAtOnce, running);
    try {
      final held = hold;
      if (held != null) await held.future;
      final failure = throws;
      if (failure != null) throw failure;
      return outcomes.isEmpty ? const CycleDone() : outcomes.removeAt(0);
    } finally {
      running--;
    }
  }
}

/// The start controller, for its refresh and its start on a chosen device.
class _Start extends StartCopyController {
  final answers = <Result<void>>[];
  int refreshes = 0;
  int chosen = 0;

  /// Runs as the refresh does, before it answers.
  Future<void> Function()? during;

  @override
  Future<Result<void>> refresh() async {
    refreshes++;
    await during?.call();
    return answers.isEmpty ? const Success(null) : answers.removeAt(0);
  }

  @override
  Future<void> startIfChosen() async => chosen++;
}

/// The copy's access, opened to whatever the test says.
class _Access extends LocalCopyAccess {
  CopyAccessState opensTo = CopyAccessOpen(
    token: 'core-token',
    expiresAt: DateTime.utc(2027),
  );
  int opens = 0;

  @override
  Future<void> open() async {
    opens++;
    final next = opensTo;
    if (next is CopyAccessElsewhere) {
      ref.read(copyHeldElsewhereProvider.notifier).report(true);
    }
    state = next;
  }

  void set(CopyAccessState next) => state = next;

  int elsewhereRetries = 0;

  @override
  Future<void> retryElsewhere() async {
    elsewhereRetries++;
    ref.read(copyHeldElsewhereProvider.notifier).report(false);
    await open();
  }
}

/// Asks the server about an unverified session: verified when [apiBack].
class _Restore extends SessionRestoreController {
  bool apiBack = false;
  int reverified = 0;

  @override
  Future<void> reverify() async {
    reverified++;
    final session = ref.read(sessionProvider);
    if (apiBack && session is SignedIn) {
      await ref
          .read(sessionProvider.notifier)
          .openCopySession(session.copyWith(server: ServerSession.verified));
    }
  }
}

/// The resolver of a copy's ending, counted: nothing is resolved.
class _Resolver extends CopyEndingResolver {
  _Resolver(super.ref);

  int resolves = 0;

  @override
  Future<void> resolve() async => resolves++;
}

/// Preferences whose next write or remove of the marker is done at once
/// and answers only once [holdAck] completes: a write still in flight.
class _AckHeldStore extends InMemoryPreferencesStore {
  Completer<void>? holdAck;

  Future<void> _answer(PreferenceKey key) async {
    final held = holdAck;
    if (key != PreferenceKey.localCopy || held == null) return;
    holdAck = null;
    await held.future;
  }

  @override
  Future<void> write(PreferenceKey key, String value) async {
    await super.write(key, value);
    await _answer(key);
  }

  @override
  Future<void> remove(PreferenceKey key) async {
    await super.remove(key);
    await _answer(key);
  }
}

/// A device key store that must never be read.
class _UntouchableKeys implements DeviceKeyStore {
  int reads = 0;

  @override
  Future<String?> read() async {
    reads++;
    throw StateError('the device key was read');
  }

  @override
  Future<void> write(String key) async {}

  @override
  Future<void> clear() async {}
}

List<Override> _overrides(
  FakeSyncTimers timers,
  SyncCycle cycle,
  _Start start,
  _Access access,
  _Restore restore, [
  PreferencesStore? preferences,
]) => [
  preferencesStoreProvider.overrideWithValue(
    preferences ?? InMemoryPreferencesStore(),
  ),
  coreLibraryProbeProvider.overrideWithValue(
    const FixedCoreLibraryProbe(
      CoreLibraryAvailability.available,
      libraryPath: 'core/',
    ),
  ),
  appConfigProvider.overrideWithValue(
    const AppConfig(
      apiBaseUrl: _address,
      googleClientId: '',
      transport: Transport.http,
      databasePath: '',
    ),
  ),
  syncTimersProvider.overrideWithValue(timers),
  syncCycleProvider.overrideWithValue(cycle),
  startCopyControllerProvider.overrideWith(() => start),
  localCopyAccessProvider.overrideWith(() => access),
  sessionRestoreProvider.overrideWith(() => restore),
];

class _Rig {
  _Rig({
    List<Override> extra = const [],
    SyncCycle? realCycle,
    PreferencesStore? preferences,
  }) {
    container = ProviderContainer(
      overrides: [
        ..._overrides(
          timers,
          realCycle ?? cycle,
          start,
          access,
          restore,
          preferences,
        ),
        ...extra,
      ],
    );
    addTearDown(container.dispose);
    // Built now, so the test can drive the notifiers it holds.
    container
      ..read(localCopyAccessProvider)
      ..read(startCopyControllerProvider)
      ..read(sessionRestoreProvider);
  }

  final timers = FakeSyncTimers();
  final cycle = _Cycle();
  final start = _Start();
  final access = _Access();
  final restore = _Restore();
  late final ProviderContainer container;
  final statuses = <SyncStatus>[];

  /// The copy held and open, and its subject signed in and verified.
  Future<void> holdCopy({SignedIn? session}) async {
    await container.read(instanceConfigProvider.notifier).useLocalCopy(_marker);
    await access.open();
    await signIn(session ?? _session());
    access.opens = 0;
  }

  /// The app started again over what [holdCopy] left in preferences: the
  /// marker restored, the copy opened and its subject signed in, as the
  /// host and the session's restore do.
  Future<void> restart() async {
    await container.read(instanceConfigProvider.notifier).restore();
    expect(container.read(instanceConfigProvider).holdsLocalCopy, isTrue);
    await access.open();
    await signIn(_session());
    access.opens = 0;
  }

  Future<void> signIn(SessionState session) async {
    if (session is SignedIn) {
      await container.read(sessionProvider.notifier).openCopySession(session);
    }
  }

  SyncController get controller {
    if (statuses.isEmpty && !_listening) {
      _listening = true;
      container.listen(syncControllerProvider, (_, next) => statuses.add(next));
    }
    return container.read(syncControllerProvider.notifier);
  }

  bool _listening = false;

  SyncStatus get status => container.read(syncControllerProvider);

  /// Advances the timers by [duration] and lets what they started run.
  Future<void> elapse(Duration duration) async {
    timers.elapse(duration);
    await pumpEventQueue();
  }
}

Future<_Rig> _held({SignedIn? session, List<Override> extra = const []}) async {
  final rig = _Rig(extra: extra);
  await rig.holdCopy(session: session);
  return rig;
}

void main() {
  group('triggers (FR-SY-08)', () {
    testWidgets('GivenCopyOpen_WhenHostStarts_ThenOneCycle (FR-SY-08)', (
      tester,
    ) async {
      final rig = _Rig();
      await tester.runAsync(rig.holdCopy);
      rig.access.set(const CopyAccessNone());

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: const LocalCopyHost(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();

      expect(rig.access.opens, 1, reason: 'the host opens the copy');
      expect(rig.cycle.runs, [false]);
      expect(rig.status.phase, SyncPhase.synced);
      expect(rig.start.chosen, 1);
    });

    testWidgets('GivenNoCopy_WhenHostStarts_ThenNothingOpenedNoCycleKeyNever'
        'Read', (tester) async {
      final keys = _UntouchableKeys();
      final timers = FakeSyncTimers();
      final cycle = _Cycle();
      final start = _Start();
      // The real access: it reads the key only when a copy is held.
      final real = ProviderContainer(
        overrides: [
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          coreLibraryProbeProvider.overrideWithValue(
            const FixedCoreLibraryProbe(
              CoreLibraryAvailability.available,
              libraryPath: 'core/',
            ),
          ),
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: _address,
              googleClientId: '',
              transport: Transport.http,
              databasePath: '',
            ),
          ),
          syncTimersProvider.overrideWithValue(timers),
          syncCycleProvider.overrideWithValue(cycle),
          startCopyControllerProvider.overrideWith(() => start),
          deviceKeyStoreProvider.overrideWithValue(keys),
        ],
      );
      addTearDown(real.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: real,
          child: const LocalCopyHost(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      real.read(localWriteSignalProvider.notifier).signal();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      timers.elapse(const Duration(minutes: 10));
      await tester.pumpAndSettle();

      expect(cycle.runs, isEmpty);
      expect(keys.reads, 0, reason: 'the key is read only with a copy held');
      expect(real.read(localCopyAccessProvider), isA<CopyAccessNone>());
      expect(timers.afterDelays, isEmpty, reason: 'no timer at all');
    });

    testWidgets('GivenHost_WhenLocalWriteSignalledAndResumed_ThenDebounced'
        'CycleAndResumeCycle', (tester) async {
      final rig = _Rig();
      await tester.runAsync(rig.holdCopy);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: const LocalCopyHost(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      expect(rig.cycle.runs, hasLength(1));

      rig.container.read(localWriteSignalProvider.notifier).signal();
      await tester.pumpAndSettle();
      expect(rig.cycle.runs, hasLength(1), reason: 'debounced');
      rig.timers.elapse(syncDebounce);
      await tester.pumpAndSettle();
      expect(rig.cycle.runs, hasLength(2));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(rig.cycle.runs, hasLength(3));
    });

    testWidgets('GivenAnotherTabHeldTheCopy_WhenThisTabIsFocused_ThenOpen'
        'RetriedAndFlagCleared (I3, A72)', (tester) async {
      final rig = _Rig();
      await tester.runAsync(rig.holdCopy);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: const LocalCopyHost(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      rig.container.read(copyHeldElsewhereProvider.notifier).report(true);
      await tester.pumpAndSettle();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(rig.access.elsewhereRetries, 1);
      expect(rig.container.read(copyHeldElsewhereProvider), isFalse);
    });

    testWidgets('GivenAnotherTabErasedTheCopy_WhenThisTabIsFocused_ThenThe'
        'MarkerIsReadAgain (I3, A72)', (tester) async {
      final preferences = InMemoryPreferencesStore();
      final rig = _Rig(preferences: preferences);
      await tester.runAsync(rig.holdCopy);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: const LocalCopyHost(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => preferences.remove(PreferenceKey.localCopy));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(rig.container.read(instanceConfigProvider).localCopy, isNull);
    });

    testWidgets('GivenAnotherTabKeepsAnotherAccountsCopy_WhenThisTabIs'
        'Focused_ThenItsSessionEndsWithTheReasonAndTheTokenStays (A74)', (
      tester,
    ) async {
      final preferences = InMemoryPreferencesStore();
      final tokens = InMemoryTokenStore();
      final rig = _Rig(
        preferences: preferences,
        extra: [tokenStoreProvider.overrideWithValue(tokens)],
      );
      await tester.runAsync(
        () => rig.signIn(_session(subject: 'this-tab-subject')),
      );
      // The tabs share the stored token: the other tab's, once it signed in.
      await tester.runAsync(() => tokens.write('other-tab-token'));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: const LocalCopyHost(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      expect(rig.container.read(sessionProvider), isA<SignedIn>());
      // Another tab took a copy of another account's data.
      await tester.runAsync(
        () => preferences.write(
          PreferenceKey.localCopy,
          jsonEncode(_marker.toJson()),
        ),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(rig.container.read(instanceConfigProvider).localCopy, _marker);
      final session = rig.container.read(sessionProvider);
      expect(session, isA<SignedOut>());
      expect((session as SignedOut).reason, signedOutForAnotherCopy);
      expect(
        await tester.runAsync(tokens.read),
        'other-tab-token',
        reason: "the other tab's session still needs it",
      );
    });

    testWidgets('GivenAnotherTabKeepsThisAccountsCopy_WhenThisTabIsFocused_'
        'ThenTheSessionStays (A74)', (tester) async {
      final preferences = InMemoryPreferencesStore();
      final rig = _Rig(preferences: preferences);
      await tester.runAsync(() => rig.signIn(_session()));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: const LocalCopyHost(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => preferences.write(
          PreferenceKey.localCopy,
          jsonEncode(_marker.toJson()),
        ),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(rig.container.read(instanceConfigProvider).localCopy, _marker);
      expect(rig.container.read(sessionProvider), isA<SignedIn>());
    });

    testWidgets('GivenAnotherTabMarkedTheAccountErased_WhenTheTabHoldingThe'
        'CopyIsFocused_ThenTheEndingIsResolved (A74)', (tester) async {
      final preferences = InMemoryPreferencesStore();
      late final _Resolver resolver;
      final rig = _Rig(
        preferences: preferences,
        extra: [
          copyEndingResolverProvider.overrideWith(
            (ref) => resolver = _Resolver(ref),
          ),
        ],
      );
      await tester.runAsync(rig.holdCopy);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: const LocalCopyHost(child: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      final atStart = resolver.resolves;
      // The other tab erased the account: it marks the copy, which only
      // this tab can erase.
      await tester.runAsync(
        () => preferences.write(
          PreferenceKey.localCopy,
          jsonEncode(_marker.withEnding(LocalCopyEnding.eraseAccount).toJson()),
        ),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(resolver.resolves, atStart + 1);

      // Focused again with nothing new: not resolved again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(resolver.resolves, atStart + 1);
    });

    test('GivenResume_WhenResumed_ThenCycle', () async {
      final rig = await _held();

      rig.controller.resumed();
      await pumpEventQueue();

      expect(rig.cycle.runs, [false]);
      expect(rig.status.phase, SyncPhase.synced);
    });

    test(
      'GivenThreeWritesWithin3s_WhenDebounced_ThenOneCycle3sAfterTheLast',
      () async {
        final rig = await _held();
        final controller = rig.controller;

        controller.localWrite();
        await rig.elapse(const Duration(seconds: 1));
        controller.localWrite();
        await rig.elapse(const Duration(seconds: 2));
        controller.localWrite();
        await rig.elapse(const Duration(milliseconds: 2999));
        expect(rig.cycle.runs, isEmpty);

        await rig.elapse(const Duration(milliseconds: 1));

        expect(rig.cycle.runs, [false]);
        expect(rig.timers.now, const Duration(seconds: 6));
      },
    );

    test('GivenFiveMinutes_WhenElapsed_ThenCycle', () async {
      final rig = await _held();
      rig.controller;

      await rig.elapse(syncInterval - const Duration(seconds: 1));
      expect(rig.cycle.runs, isEmpty);
      await rig.elapse(const Duration(seconds: 1));
      expect(rig.cycle.runs, [false]);
      await rig.elapse(syncInterval);
      expect(rig.cycle.runs, [false, false]);
    });

    test('GivenCycleRunning_WhenTriggeredTwice_ThenOneMoreAfterItNeverTwoAt'
        'Once', () async {
      final rig = await _held();
      final held = rig.cycle.hold = Completer<void>();

      unawaited(rig.controller.requestCycle());
      await pumpEventQueue();
      expect(rig.cycle.runs, hasLength(1));
      expect(rig.status.phase, SyncPhase.syncing);
      unawaited(rig.controller.requestCycle());
      rig.controller.resumed();
      await pumpEventQueue();
      expect(rig.cycle.runs, hasLength(1), reason: 'never two at once');

      rig.cycle.hold = null;
      held.complete();
      await pumpEventQueue();

      expect(rig.cycle.runs, hasLength(2), reason: 'one more after it');
      expect(rig.cycle.mostAtOnce, 1);
    });

    test('GivenNoCopy_WhenTriggered_ThenIdle', () async {
      final rig = _Rig();
      await rig.signIn(_session());

      await rig.controller.requestCycle();
      rig.controller.resumed();
      await rig.elapse(syncInterval);

      expect(rig.cycle.runs, isEmpty);
      expect(rig.status.phase, SyncPhase.idle);
      expect(rig.access.opens, 0);
    });
  });

  group('backoff (UC-58 AF-01)', () {
    test('GivenUnreachable_WhenStoppedRepeatedly_ThenRetriesAt5_10_20UpTo300s '
        '(UC-58 AF-01)', () async {
      final rig = await _held();
      rig.cycle.outcomes.addAll(
        List.generate(10, (_) => _stopped(SyncStop.unreachable, pending: 2)),
      );

      await rig.controller.requestCycle();
      expect(rig.status, const SyncStatus(SyncPhase.offline, pending: 2));

      final expected = [5, 10, 20, 40, 80, 160, 300, 300, 300];
      for (final (i, seconds) in expected.indexed) {
        expect(rig.timers.pendingAfters, [Duration(seconds: seconds)]);
        await rig.elapse(
          Duration(seconds: seconds) - const Duration(milliseconds: 1),
        );
        expect(
          rig.cycle.runs,
          hasLength(i + 1),
          reason: 'not before ${seconds}s',
        );
        await rig.elapse(const Duration(milliseconds: 1));
        expect(rig.cycle.runs, hasLength(i + 2), reason: 'at ${seconds}s');
      }
    });

    test(
      'GivenDoneAfterBackoff_WhenNextStop_ThenBackoffRestartsAt5s',
      () async {
        final rig = await _held();
        rig.cycle.outcomes.addAll([
          _stopped(SyncStop.unreachable),
          _stopped(SyncStop.unreachable),
          const CycleDone(pending: 0),
          _stopped(SyncStop.unreachable),
        ]);

        await rig.controller.requestCycle();
        await rig.elapse(const Duration(seconds: 5));
        expect(rig.timers.pendingAfters, [const Duration(seconds: 10)]);
        await rig.elapse(const Duration(seconds: 10));
        expect(rig.status.phase, SyncPhase.synced);
        expect(rig.timers.pendingAfters, isEmpty, reason: 'no retry once done');

        await rig.controller.requestCycle();

        expect(rig.status.phase, SyncPhase.offline);
        expect(rig.timers.pendingAfters, [const Duration(seconds: 5)]);
      },
    );

    test('GivenCoreUnreachable_WhenCycleFails_ThenBacksOff (A13)', () async {
      final rig = await _held();
      rig.cycle.outcomes.addAll([
        const CycleFailed(copyCouldNotBeOpened),
        const CycleFailed(copyCouldNotBeOpened),
      ]);

      await rig.controller.requestCycle();

      expect(rig.status.phase, SyncPhase.failed);
      expect(rig.timers.pendingAfters, [const Duration(seconds: 5)]);
      await rig.elapse(const Duration(seconds: 5));
      expect(rig.cycle.runs, hasLength(2));
      expect(rig.timers.pendingAfters, [const Duration(seconds: 10)]);
    });

    test('GivenDone_WhenChangesStillPending_ThenWaiting', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleDone(pending: 3, conflicts: 1));

      await rig.controller.requestCycle();

      expect(
        rig.status,
        const SyncStatus(SyncPhase.waiting, pending: 3, conflicts: 1),
      );
    });
  });

  group('who sync sends for (FR-SE-36, BR-49)', () {
    test('Given401_WhenStopped_ThenPausedSignInUntilSameSubjectVerified '
        '(FR-SE-36, AF-02)', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(_stopped(SyncStop.signIn));

      await rig.controller.requestCycle();
      expect(rig.status.phase, SyncPhase.pausedSignIn);
      expect(rig.timers.pendingAfters, isEmpty, reason: 'no backoff');

      rig.controller.resumed();
      await rig.elapse(syncInterval);
      expect(rig.cycle.runs, hasLength(1), reason: 'no retry while paused');

      await rig.signIn(_session(server: ServerSession.ended));
      await rig.signIn(_session(subject: 'someone-else'));
      await pumpEventQueue();
      expect(rig.cycle.runs, hasLength(1), reason: 'another subject');

      await rig.signIn(_session());
      await pumpEventQueue();

      expect(rig.cycle.runs, hasLength(2));
      expect(rig.status.phase, SyncPhase.synced);
    });

    test(
      'GivenSessionOfAnotherSubject_WhenTriggered_ThenNothingSent (BR-49)',
      () async {
        final rig = await _held(session: _session(subject: 'someone-else'));

        await rig.controller.requestCycle();
        rig.controller.resumed();
        await rig.elapse(syncInterval);

        expect(rig.cycle.runs, isEmpty);
        expect(rig.status.phase, SyncPhase.pausedSignIn);
      },
    );

    test('Given402_WhenStopped_ThenPausedPayment (AF-03)', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(_stopped(SyncStop.payment));

      await rig.controller.requestCycle();

      expect(rig.status.phase, SyncPhase.pausedPayment);
      expect(rig.timers.pendingAfters, isEmpty, reason: 'no backoff');
      await rig.elapse(syncInterval);
      expect(rig.cycle.runs, hasLength(2), reason: 'the 5-minute trigger');
      expect(rig.status.phase, SyncPhase.synced);
    });

    test('GivenUnverifiedAndApiBack_WhenTriggered_ThenReverifiedThenCycle '
        '(FR-SY-06)', () async {
      final rig = await _held(
        session: _session(server: ServerSession.unverified),
      );
      rig.restore.apiBack = true;

      await rig.controller.requestCycle();
      await pumpEventQueue();

      expect(rig.restore.reverified, 1);
      expect(rig.cycle.runs, [false], reason: 'one cycle, after reverify');
      expect(rig.status.phase, SyncPhase.synced);
    });

    test('GivenSignedOutAtStart_WhenCopySessionRestored_ThenCycleFor'
        'EachVerifiedOrUnverified (FR-SY-06)', () async {
      final rig = _Rig();
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useLocalCopy(_marker);
      await rig.container.read(localCopyAccessProvider.notifier).open();
      await rig.controller.requestCycle();
      expect(rig.status.phase, SyncPhase.pausedSignIn, reason: 'no session');
      rig.restore.apiBack = true;

      // As start-up's restore leaves a copy's session the server can't vouch
      // for: asked again by the cycle it starts.
      await rig.signIn(_session(server: ServerSession.unverified));
      await pumpEventQueue();

      expect(rig.restore.reverified, 1);
      expect(rig.cycle.runs, [false]);
      expect(rig.status.phase, SyncPhase.synced);
    });

    test('GivenUnverifiedAndApiStillDown_WhenTriggered_ThenOfflineAndBacksOff '
        '(FR-SY-06)', () async {
      final rig = await _held(
        session: _session(server: ServerSession.unverified),
      );

      await rig.controller.requestCycle();

      expect(rig.restore.reverified, 1);
      expect(rig.cycle.runs, isEmpty);
      expect(rig.status.phase, SyncPhase.offline);
      expect(rig.timers.pendingAfters, [const Duration(seconds: 5)]);

      rig.restore.apiBack = true;
      await rig.elapse(const Duration(seconds: 5));
      expect(rig.restore.reverified, 2);
      expect(rig.cycle.runs, [false]);
    });
  });

  group('taking a fresh copy (contract section 4)', () {
    test('GivenFreshCopyNeededNoConflicts_WhenCycleEnds_ThenRefreshedThenCycle'
        'Again', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      final phases = <SyncPhase>[];
      rig.start.during = () async => phases.add(rig.status.phase);

      await rig.controller.requestCycle();

      expect(phases, [SyncPhase.refreshing]);
      expect(rig.start.refreshes, 1);
      expect(rig.cycle.runs, [false, false]);
      expect(rig.status.phase, SyncPhase.synced);
    });

    test('GivenFreshCopyNeededWithConflicts_WhenCycleEnds_ThenFreshCopyNeeded'
        'NoRefresh', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy(conflicts: 2));

      await rig.controller.requestCycle();

      expect(rig.start.refreshes, 0);
      expect(rig.cycle.runs, hasLength(1));
      expect(
        rig.status,
        const SyncStatus(SyncPhase.freshCopyNeeded, conflicts: 2),
      );
      expect(rig.timers.pendingAfters, isEmpty);
    });

    test('GivenFreshCopyNeededWithOneConflict_WhenItIsDiscarded_ThenFresh'
        'CopyTakenThenCycle (UC-59 AF-03, A44)', () async {
      final replica = ReplicaRig().replica;
      final entry = replica.write();
      replica.pending.remove(entry);
      final conflict = FakeConflict(
        entry: entry,
        status: 412,
        code: 'changed-since',
        message: 'This record changed since.',
        dependsOn: null,
      );
      replica.conflictList.add(conflict);
      final rig = await _held(
        extra: [replicaRepositoryProvider.overrideWithValue(replica)],
      );
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy(conflicts: 1));
      await rig.controller.requestCycle();
      expect(rig.status.phase, SyncPhase.freshCopyNeeded);
      await rig.container.read(conflictsProvider.future);

      // The last conflict gone: the cursor is still lost, with none left.
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      final message = await rig.container
          .read(conflictsProvider.notifier)
          .discard(conflict.id);
      await pumpEventQueue();

      expect(message, isNull);
      expect(rig.start.refreshes, 1);
      expect(rig.cycle.runs, [false, false, false]);
      expect(rig.status.phase, SyncPhase.synced);
    });

    test('GivenRefreshAnswersOutboxNotEmpty_WhenCycleEnds_ThenCyclesAgain'
        'WithoutBackoff', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      rig.start.answers.add(
        const Failure(
          message: 'pending',
          kind: FailureKind.conflict,
          code: 'outbox-not-empty',
        ),
      );

      await rig.controller.requestCycle();

      expect(rig.start.refreshes, 1);
      expect(rig.cycle.runs, hasLength(2));
      expect(rig.timers.afterDelays, isEmpty, reason: 'no backoff');
      expect(rig.status.phase, SyncPhase.synced);
    });

    test('GivenRefreshAnswersConflictsUnresolved_WhenCycleEnds_ThenFreshCopy'
        'NeededNoBackoff (A44)', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      rig.start.answers.add(
        const Failure(
          message: resolveConflictsToCatchUp,
          kind: FailureKind.conflict,
          code: 'conflicts-unresolved',
        ),
      );

      await rig.controller.requestCycle();

      expect(rig.status.phase, SyncPhase.freshCopyNeeded);
      expect(rig.cycle.runs, hasLength(1));
      expect(rig.timers.afterDelays, isEmpty, reason: 'not unreachable');
    });

    test(
      'GivenRefreshFails_WhenCycleEnds_ThenOfflineAndBacksOff (A45)',
      () async {
        final rig = await _held();
        rig.cycle.outcomes.addAll([
          const CycleNeedsFreshCopy(),
          const CycleNeedsFreshCopy(),
        ]);
        rig.start.answers.add(
          const Failure(
            message: copyBusyTryAgain,
            kind: FailureKind.unreachable,
          ),
        );

        await rig.controller.requestCycle();

        expect(rig.status.phase, SyncPhase.offline);
        expect(rig.cycle.runs, hasLength(1));
        expect(rig.timers.pendingAfters, [const Duration(seconds: 5)]);
        await rig.elapse(const Duration(seconds: 5));
        expect(rig.start.refreshes, 2);
      },
    );

    Future<(_Rig, InMemoryDeviceKeyStore)> ended() async {
      final keys = InMemoryDeviceKeyStore();
      await keys.write('k1');
      final rig = await _held(
        extra: [deviceKeyStoreProvider.overrideWithValue(keys)],
      );
      await rig.container
          .read(deviceModeProvider.notifier)
          .choose(DeviceMode.keepCopy);
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      // As Task 9 leaves it: ending marked, the core no longer a copy.
      rig.start.during = () async =>
          rig.access.set(const CopyAccessNotAReplica());
      return (rig, keys);
    }

    test('GivenRefreshFailsAfterEnd_WhenCycleEnds_ThenServerPathTextShown'
        'AndStartRetriedWithBackoff (I2, A71)', () async {
      final (rig, keys) = await ended();
      const failed = '$freshCopyFailed The core failed.';
      rig.start.answers.add(
        const Failure(message: failed, kind: FailureKind.serverError),
      );

      await rig.controller.requestCycle();

      expect(rig.container.read(instanceConfigProvider).localCopy, isNull);
      expect(await keys.read(), isNull);
      expect(rig.access.state, isA<CopyAccessNone>());
      expect(rig.container.read(freshCopyFailureProvider), failed);
      expect(rig.start.chosen, 0, reason: 'not in a tight loop');

      await rig.elapse(const Duration(seconds: 5));
      expect(rig.start.chosen, 1);
      await rig.elapse(const Duration(seconds: 9));
      expect(rig.start.chosen, 1);
      await rig.elapse(const Duration(seconds: 1));
      expect(rig.start.chosen, 2, reason: 'then 10 s');
      expect(rig.cycle.runs, hasLength(1));
    });

    test('GivenRefreshOutcomeUnknownAndNoCopyInCore_WhenCycleEnds_ThenServer'
        'PathAndFailedTextShown (I2, A71)', () async {
      final (rig, keys) = await ended();
      rig.start.answers.add(
        const Failure(
          message: freshCopyOutcomeUnknown,
          kind: FailureKind.unreachable,
          code: importOutcomeUnknownCode,
        ),
      );

      await rig.controller.requestCycle();

      expect(rig.container.read(instanceConfigProvider).localCopy, isNull);
      expect(await keys.read(), isNull);
      expect(
        rig.container.read(freshCopyFailureProvider),
        freshCopyFailed,
        reason: 'the core holds no copy: the fresh one was not made',
      );
    });

    test('GivenRefreshOutcomeUnknownCopyNotReady_WhenCycleEnds_ThenCopyKept'
        'AndBacksOff (I2, Task 9)', () async {
      final (rig, keys) = await ended();
      rig.start.during = () async => rig.access.set(
        CopyAccessOpen(token: 'core-token', expiresAt: DateTime.utc(2027)),
      );
      rig.start.answers.add(
        const Failure(
          message: freshCopyOutcomeUnknown,
          kind: FailureKind.unreachable,
          code: importOutcomeUnknownCode,
        ),
      );

      await rig.controller.requestCycle();

      expect(rig.container.read(instanceConfigProvider).localCopy, _marker);
      expect(await keys.read(), 'k1');
      expect(
        rig.container.read(freshCopyFailureProvider),
        freshCopyOutcomeUnknown,
      );
      expect(rig.timers.pendingAfters, [const Duration(seconds: 5)]);
    });

    test('GivenRefreshNotTaken_WhenCycleEnds_ThenTextShownUntilDismissed '
        '(I2, A71)', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      rig.start.answers.add(
        const Failure(message: freshCopyNotTaken, kind: FailureKind.conflict),
      );

      await rig.controller.requestCycle();

      expect(rig.container.read(freshCopyFailureProvider), freshCopyNotTaken);
      expect(rig.container.read(instanceConfigProvider).localCopy, _marker);
      rig.container.read(freshCopyFailureProvider.notifier).dismiss();
      expect(rig.container.read(freshCopyFailureProvider), isNull);
    });

    test('GivenFailureShown_WhenACopyOpens_ThenItGoes (I2, A71)', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      rig.start.answers.add(
        const Failure(message: copyBusyTryAgain, kind: FailureKind.unreachable),
      );
      await rig.controller.requestCycle();
      expect(rig.container.read(freshCopyFailureProvider), copyBusyTryAgain);

      rig.access.set(const CopyAccessNone());
      rig.access.set(
        CopyAccessOpen(token: 'core-token-2', expiresAt: DateTime.utc(2027)),
      );

      expect(rig.container.read(freshCopyFailureProvider), isNull);
    });
  });

  group('serially (I2)', () {
    test(
      'GivenACycleRunning_WhenWorkRunSerially_ThenItWaitsForTheCycle',
      () async {
        final rig = await _held();
        final held = rig.cycle.hold = Completer<void>();
        unawaited(rig.controller.requestCycle());
        await pumpEventQueue();
        expect(rig.cycle.running, 1);

        // What the work saw as it ran: cycles running, and cycles run.
        (int, int)? seen;
        final work = rig.controller.serially(
          () async => seen = (rig.cycle.running, rig.cycle.runs.length),
        );
        await pumpEventQueue();
        expect(seen, isNull, reason: 'not while the cycle runs');

        rig.cycle.hold = null;
        held.complete();
        await work;

        expect(seen, (0, 1), reason: 'after the cycle, never during it');
      },
    );

    test('GivenWorkRunSerially_WhenItEnds_ThenTheCopyIsNotHeld', () async {
      final rig = await _held();

      await rig.controller.serially(() async {});
      await rig.controller.requestCycle();

      expect(rig.controller.held, isFalse);
      expect(rig.cycle.runs, [false], reason: 'a cycle runs afterwards');
    });
  });

  group('fix round 1', () {
    test('GivenExclusiveWork_WhenTokenRenewedDuringIt_ThenStillHeld', () async {
      final rig = await _held();

      await rig.controller.exclusive(() async {
        // The ordinary in-place renewal: Open to Open, a new token.
        rig.access.set(
          CopyAccessOpen(token: 'core-token-2', expiresAt: DateTime.utc(2027)),
        );
      });
      await rig.controller.requestCycle();
      rig.controller.resumed();
      await rig.elapse(syncInterval);

      expect(rig.cycle.runs, isEmpty, reason: 'a renewal is not a reopen');
    });

    test('GivenFreshCopyNeededAgainAfterARefresh_WhenCycleEnds_ThenOneRefresh'
        'ThenBackoff (A48)', () async {
      final rig = await _held();
      rig.cycle.outcomes.addAll([
        const CycleNeedsFreshCopy(),
        const CycleNeedsFreshCopy(),
      ]);

      await rig.controller.requestCycle();

      expect(rig.start.refreshes, 1);
      expect(rig.cycle.runs, hasLength(2));
      expect(rig.status.phase, SyncPhase.offline);
      expect(rig.timers.pendingAfters, [const Duration(seconds: 5)]);

      // A completed cycle lets the next lost cursor refresh again.
      rig.cycle.outcomes.addAll([
        const CycleDone(),
        const CycleNeedsFreshCopy(),
      ]);
      await rig.elapse(const Duration(seconds: 5));
      await rig.controller.requestCycle();
      expect(rig.start.refreshes, 2);
    });

    test(
      'GivenHeldAfterExclusiveWork_WhenSentNow_ThenNullAndNothingSent',
      () async {
        final rig = await _held();
        await rig.controller.exclusive(() async {});

        final sent = await rig.controller.sendNow();

        expect(sent, isNull, reason: 'skipped, told apart from a send');
        expect(rig.cycle.runs, isEmpty);
      },
    );

    test('GivenExclusiveQueuedBehindACycle_WhenTheCycleLosesItsCursor_Then'
        'NoRefreshAfterTheWork', () async {
      final rig = await _held();
      final held = rig.cycle.hold = Completer<void>();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      unawaited(rig.controller.requestCycle());
      await pumpEventQueue();

      final work = rig.controller.exclusive(() async {});
      rig.cycle.hold = null;
      held.complete();
      await work;
      await pumpEventQueue();

      expect(rig.start.refreshes, 0, reason: 'held: the copy may be ending');
    });

    test('GivenExclusiveQueuedBehindACycle_WhenTheRefreshIsSkipped_ThenNot'
        'LeftRefreshing (T10)', () async {
      final rig = await _held();
      final held = rig.cycle.hold = Completer<void>();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      unawaited(rig.controller.requestCycle());
      await pumpEventQueue();

      final work = rig.controller.exclusive(() async {});
      rig.cycle.hold = null;
      held.complete();
      await work;
      await pumpEventQueue();

      expect(rig.start.refreshes, 0);
      expect(rig.status.phase, isNot(SyncPhase.refreshing));
    });

    test('GivenRefreshFailsLeavingTheCopyFailed_WhenCycleEnds_ThenOffline'
        'AndBacksOff', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      rig.start.during = () async =>
          rig.access.set(const CopyAccessFailed(copyCouldNotBeOpened));
      rig.start.answers.add(
        const Failure(message: freshCopyNotTaken, kind: FailureKind.conflict),
      );

      await rig.controller.requestCycle();

      expect(rig.status.phase, SyncPhase.offline);
      expect(rig.timers.pendingAfters, [const Duration(seconds: 5)]);
    });

    test('GivenCycleThrows_WhenRun_ThenReportedFailedAndBacksOff', () async {
      final rig = await _held();
      final reported = <Object>[];
      final previous = FlutterError.onError;
      FlutterError.onError = (details) => reported.add(details.exception);
      addTearDown(() => FlutterError.onError = previous);
      rig.cycle.throws = StateError('the cycle broke');

      await rig.controller.requestCycle();

      expect(reported, [isA<StateError>()]);
      expect(rig.status.phase, SyncPhase.failed);
      expect(rig.timers.pendingAfters, [const Duration(seconds: 5)]);
    });

    test(
      'GivenExclusiveWork_WhenItCallsSendNow_ThenAssertionNotDeadlock',
      () async {
        final rig = await _held();

        await expectLater(
          rig.controller.exclusive(() => rig.controller.sendNow()),
          throwsA(isA<AssertionError>()),
        );
      },
      // Only so a deadlock fails fast; a pass never waits.
      timeout: const Timeout(Duration(seconds: 5)),
    );
  });

  group('a server that answers but can\'t be used (M2)', () {
    test(
      'GivenServerProblem_WhenCycleStops_ThenItsMessageShownAndRetried',
      () async {
        final rig = await _held();
        rig.cycle.outcomes.add(
          const CycleStopped(
            SyncStop.serverProblem,
            'The server does not keep local copies.',
            pending: 2,
          ),
        );

        await rig.controller.requestCycle();

        expect(rig.status.phase, SyncPhase.serverProblem);
        expect(rig.status.message, 'The server does not keep local copies.');
        expect(rig.status.pending, 2);
        expect(rig.timers.pendingAfters, contains(firstBackoff));
      },
    );

    test(
      'GivenServerProblem_WhenTheNextCycleCompletes_ThenTheMessageGoes',
      () async {
        final rig = await _held();
        rig.cycle.outcomes
          ..add(const CycleStopped(SyncStop.serverProblem, 'Down.', pending: 1))
          ..add(const CycleDone(pending: 0, conflicts: 0));

        await rig.controller.requestCycle();
        await rig.controller.requestCycle();

        expect(rig.status, const SyncStatus(SyncPhase.synced));
        expect(rig.status.message, isNull);
      },
    );
  });

  group('attachments give way (I1, A70)', () {
    test('GivenFilesDownloading_WhenExclusiveAsked_ThenItRunsAfterThe'
        'CurrentFileNotAfterAll (FR-SY-14)', () async {
      final copy = ReplicaRig();
      for (final id in ['a1', 'a2', 'a3']) {
        copy.replica.missing.add(id);
        copy.server.files[id] = Uint8List.fromList([1]);
      }
      final first = Completer<void>();
      copy.server.beforeAttachment = (id) async {
        if (id == 'a1') await first.future;
      };
      final rig = _Rig(
        realCycle: SyncCycle(
          replica: copy.replica,
          server: copy.server,
          storageLeft: () async => true,
        ),
      );
      await rig.holdCopy();

      final cycling = rig.controller.requestCycle();
      await pumpEventQueue();
      expect(copy.log, contains('attachment a1'));
      final work = rig.controller.exclusive(() async {
        copy.log.add('exclusive');
      });
      first.complete();
      await work;
      await cycling;

      expect(copy.only(['attachment', 'store', 'exclusive']), [
        'attachment a1',
        'store a1',
        'exclusive',
      ]);
    });

    test(
      'GivenFilesLeftWhenStopped_WhenNextCycle_ThenTheyAreDownloaded',
      () async {
        final copy = ReplicaRig();
        for (final id in ['a1', 'a2']) {
          copy.replica.missing.add(id);
          copy.server.files[id] = Uint8List.fromList([1]);
        }
        final first = Completer<void>();
        copy.server.beforeAttachment = (id) async {
          if (id == 'a1') await first.future;
        };
        final rig = _Rig(
          realCycle: SyncCycle(
            replica: copy.replica,
            server: copy.server,
            storageLeft: () async => true,
          ),
        );
        await rig.holdCopy();

        final cycling = rig.controller.requestCycle();
        await pumpEventQueue();
        // A cycle asked for while a file downloads: the next one goes on.
        unawaited(rig.controller.requestCycle());
        first.complete();
        await cycling;
        await pumpEventQueue();

        expect(copy.only(['store']), ['store a1', 'store a2']);
        expect(copy.replica.missing, isEmpty);
      },
    );
  });

  group('exclusive work (A15)', () {
    test('GivenExclusiveWork_WhenTriggered_ThenNoCycleUntilReopened', () async {
      final rig = await _held();
      final working = Completer<void>();

      final work = rig.controller.exclusive(() => working.future);
      await pumpEventQueue();
      rig.controller.resumed();
      rig.controller.localWrite();
      await rig.elapse(syncInterval);
      expect(rig.cycle.runs, isEmpty, reason: 'none while the work runs');

      working.complete();
      await work;
      await pumpEventQueue();
      rig.controller.resumed();
      await rig.elapse(syncInterval);
      expect(rig.cycle.runs, isEmpty, reason: 'none until reopened');

      rig.access.set(const CopyAccessNone());
      await rig.access.open();
      await pumpEventQueue();
      rig.controller.resumed();
      await pumpEventQueue();
      expect(rig.cycle.runs, isNotEmpty);
    });

    test(
      'GivenExclusiveWork_WhenAccessResetDuringIt_ThenNotHeldAfter',
      () async {
        final rig = await _held();

        await rig.controller.exclusive(() async {
          rig.access.reset();
          await rig.access.open();
        });
        await rig.controller.requestCycle();

        expect(rig.cycle.runs, [false]);
      },
    );

    test('GivenCycleRunning_WhenExclusive_ThenWaitsForTheCycleFirst', () async {
      final rig = await _held();
      final held = rig.cycle.hold = Completer<void>();
      unawaited(rig.controller.requestCycle());
      await pumpEventQueue();
      final order = <String>[];

      final work = rig.controller.exclusive(() async {
        order.add('work running=${rig.cycle.running}');
        return 7;
      });
      await pumpEventQueue();
      expect(order, isEmpty, reason: 'waits for the running cycle');

      rig.cycle.hold = null;
      held.complete();

      expect(await work, 7);
      expect(order, ['work running=0']);
      expect(rig.cycle.runs, hasLength(1));
    });
  });

  group('elsewhere (FR-SY-15)', () {
    test(
      'GivenCopyHeldElsewhere_WhenTriggered_ThenElsewhereAndNoCycle',
      () async {
        final rig = await _held();
        rig.access.set(const CopyAccessElsewhere());

        await rig.controller.requestCycle();
        await rig.elapse(syncInterval);

        expect(rig.cycle.runs, isEmpty);
        expect(rig.status.phase, SyncPhase.elsewhere);
      },
    );

    test(
      'GivenHeldElsewhereReported_WhenTriggered_ThenElsewhereAndNoCycle',
      () async {
        final rig = await _held();
        rig.controller;
        rig.container.read(copyHeldElsewhereProvider.notifier).report(true);
        await pumpEventQueue();
        expect(rig.status.phase, SyncPhase.elsewhere);

        await rig.controller.requestCycle();

        expect(rig.cycle.runs, isEmpty);
        expect(rig.status.phase, SyncPhase.elsewhere);
      },
    );

    test('GivenCycleFailsAndAnotherTabHoldsTheCore_WhenReopened_Then'
        'ElsewhereNoBackoff', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(const CycleFailed('the core went away'));
      rig.access.opensTo = const CopyAccessElsewhere();

      await rig.controller.requestCycle();

      expect(rig.access.opens, 1, reason: 'reopened to learn why');
      expect(rig.status.phase, SyncPhase.elsewhere);
      expect(rig.timers.pendingAfters, isEmpty);
    });
  });

  group('sendNow (UC-56, UC-60)', () {
    test('GivenCopyOpen_WhenSentNow_ThenSendOnlyAndItsStatus', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(_stopped(SyncStop.payment, pending: 4));

      final status = await rig.controller.sendNow();

      expect(rig.cycle.runs, [true]);
      expect(status, const SyncStatus(SyncPhase.pausedPayment, pending: 4));
    });

    test('GivenCycleRunning_WhenSentNow_ThenAfterIt', () async {
      final rig = await _held();
      final held = rig.cycle.hold = Completer<void>();
      unawaited(rig.controller.requestCycle());
      await pumpEventQueue();

      final sending = rig.controller.sendNow();
      await pumpEventQueue();
      expect(rig.cycle.runs, [false]);
      rig.cycle.hold = null;
      held.complete();
      await sending;

      expect(rig.cycle.runs, [false, true]);
      expect(rig.cycle.mostAtOnce, 1);
    });
  });

  group('a copy of an erased account (FR-SY-18)', () {
    test('GivenCopyAccountErased_WhenStopped_ThenAccountErasedWithTheCounts'
        'AndNoCycleOnAnyTrigger', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(
        const CycleStopped(
          SyncStop.accountErased,
          'This copy belongs to an account that was erased.',
          pending: 2,
          conflicts: 1,
        ),
      );

      await rig.controller.requestCycle();
      expect(
        rig.status,
        const SyncStatus(SyncPhase.accountErased, pending: 2, conflicts: 1),
      );
      expect(rig.timers.pendingAfters, isEmpty, reason: 'no backoff');

      await rig.elapse(syncInterval);
      rig.controller.resumed();
      await pumpEventQueue();
      rig.controller.localWrite();
      await rig.elapse(syncDebounce);
      await rig.signIn(_session());
      await pumpEventQueue();

      expect(rig.cycle.runs, hasLength(1), reason: 'no cycle after the stop');
      expect(rig.start.refreshes, 0, reason: 'never taken fresh');
      expect(
        rig.status,
        const SyncStatus(SyncPhase.accountErased, pending: 2, conflicts: 1),
      );
    });

    test('GivenAccountErased_WhenTheCopyEnds_ThenIdleAndANextCopySyncs '
        '(kept or signed out)', () async {
      final rig = await _held();
      rig.cycle.outcomes.add(
        const CycleStopped(SyncStop.accountErased, 'erased', pending: 1),
      );
      await rig.controller.requestCycle();
      expect(rig.status.phase, SyncPhase.accountErased);

      // Kept as local data, or erased by the sign-out: the marker goes.
      await rig.container
          .read(instanceConfigProvider.notifier)
          .leaveLocalCopy();
      rig.access.reset();
      expect(rig.status, const SyncStatus(SyncPhase.idle));

      await rig.holdCopy();
      await rig.controller.requestCycle();

      expect(rig.cycle.runs, hasLength(2));
      expect(rig.status.phase, SyncPhase.synced);
    });

    test('GivenAccountErasedWithStaleCounts_WhenAnotherCycleIsAsked_Then'
        'TheCountsAreTheCopysNow', () async {
      final replica = ReplicaRig().replica;
      final entry = replica.write();
      replica.pending.remove(entry);
      replica.conflictList.add(
        FakeConflict(
          entry: entry,
          status: 412,
          code: 'changed-since',
          message: 'This record changed since.',
          dependsOn: null,
        ),
      );
      final rig = await _held(
        extra: [replicaRepositoryProvider.overrideWithValue(replica)],
      );
      rig.cycle.outcomes.add(
        const CycleStopped(
          SyncStop.accountErased,
          'erased',
          pending: 2,
          conflicts: 3,
        ),
      );
      await rig.controller.requestCycle();
      expect(rig.status.conflicts, 3);

      // A discard and a local write later, the copy says otherwise.
      replica.conflictList.clear();
      replica.write();
      await rig.controller.requestCycle();

      expect(
        rig.status,
        const SyncStatus(SyncPhase.accountErased, pending: 1, conflicts: 0),
      );
      expect(rig.cycle.runs, hasLength(1), reason: 'still nothing sent');
    });

    test('GivenARedoAnsweredAccountErased_WhenReported_ThenAccountErasedAnd'
        'NoCycle', () async {
      final rig = await _held();
      await rig.controller.requestCycle();
      expect(rig.status.phase, SyncPhase.synced);

      await rig.controller.stopForErasedAccount();
      await rig.controller.requestCycle();

      expect(rig.status.phase, SyncPhase.accountErased);
      expect(rig.cycle.runs, hasLength(1));
    });

    test('GivenCopyAccountErased_WhenStopped_ThenTheMarkerSaysSo', () async {
      final preferences = InMemoryPreferencesStore();
      final rig = _Rig(preferences: preferences);
      await rig.holdCopy();
      rig.cycle.outcomes.add(
        const CycleStopped(SyncStop.accountErased, 'erased', pending: 1),
      );

      await rig.controller.requestCycle();

      expect(_stored(await preferences.read(PreferenceKey.localCopy)), {
        'address': _address,
        'subject': _subject,
        'accountErased': true,
      });
      expect(
        rig.container.read(instanceConfigProvider).localCopy?.accountErased,
        isTrue,
      );
    });

    test('GivenARedoAnsweredAccountErased_WhenReported_ThenTheMarkerSays'
        'So', () async {
      final preferences = InMemoryPreferencesStore();
      final rig = _Rig(preferences: preferences);
      await rig.holdCopy();

      await rig.controller.stopForErasedAccount();

      expect(
        _stored(await preferences.read(PreferenceKey.localCopy))?['account'
            'Erased'],
        true,
      );
    });

    test('GivenTheStopKeptWithTheCopy_WhenTheAppStartsAgain_ThenAccount'
        'ErasedWithTheCopysCountsAndNoCycle', () async {
      final preferences = InMemoryPreferencesStore();
      final before = _Rig(preferences: preferences);
      await before.holdCopy();
      before.cycle.outcomes.add(
        const CycleStopped(SyncStop.accountErased, 'erased', pending: 1),
      );
      await before.controller.requestCycle();

      final replica = ReplicaRig().replica
        ..write()
        ..write();
      final after = _Rig(
        preferences: preferences,
        extra: [replicaRepositoryProvider.overrideWithValue(replica)],
      );
      await after.restart();
      await after.controller.requestCycle();
      after.controller.resumed();
      await after.elapse(syncInterval);

      expect(
        after.status,
        const SyncStatus(SyncPhase.accountErased, pending: 2),
      );
      expect(after.cycle.runs, isEmpty, reason: 'nothing sent or pulled');
      expect(after.start.refreshes, 0, reason: 'never taken fresh');
    });

    test('GivenTheStopKept_WhenTheCopyEndsAndANewOneIsTakenAcrossARestart_'
        'ThenItSyncs (kept, signed out, discarded or turned off)', () async {
      final preferences = InMemoryPreferencesStore();
      final before = _Rig(preferences: preferences);
      await before.holdCopy();
      await before.controller.stopForErasedAccount();
      // Every end of a copy removes its marker.
      await before.container
          .read(instanceConfigProvider.notifier)
          .leaveLocalCopy();
      before.access.reset();
      expect(before.status, const SyncStatus(SyncPhase.idle));
      // The next copy's start writes its own marker.
      await before.holdCopy();
      await before.controller.requestCycle();
      expect(before.status.phase, SyncPhase.synced);
      expect(
        _stored(await preferences.read(PreferenceKey.localCopy)),
        isNot(contains('accountErased')),
      );

      final after = _Rig(preferences: preferences);
      await after.restart();
      await after.controller.requestCycle();

      expect(after.cycle.runs, [false]);
      expect(after.status.phase, SyncPhase.synced);
    });

    test('GivenAnEndRemovingTheMarker_WhenARedoStopsForTheErasedAccount_'
        'ThenNoMarkerIsWrittenBackForTheEndedCopy (FR-SY-18)', () async {
      final preferences = _AckHeldStore();
      final rig = _Rig(preferences: preferences);
      await rig.holdCopy();
      final instances = rig.container.read(instanceConfigProvider.notifier);
      final ack = preferences.holdAck = Completer<void>();
      final ending = rig.controller.exclusive(() async {
        await instances.leaveLocalCopy();
        rig.access.reset();
      });
      await pumpEventQueue();
      expect(
        await preferences.read(PreferenceKey.localCopy),
        isNull,
        reason: 'removed, and its answer not in yet',
      );

      final stopping = rig.controller.stopForErasedAccount();
      ack.complete();
      await ending;
      await stopping;

      expect(await preferences.read(PreferenceKey.localCopy), isNull);
      expect(rig.container.read(instanceConfigProvider).localCopy, isNull);
      expect(rig.status, const SyncStatus(SyncPhase.idle));
    });

    test('GivenAnEndingBeingMarked_WhenARedoStopsForTheErasedAccount_Then'
        'TheEndingIsKeptWithTheStop (FR-SY-18, A8a)', () async {
      final preferences = _AckHeldStore();
      final rig = _Rig(preferences: preferences);
      await rig.holdCopy();
      final instances = rig.container.read(instanceConfigProvider.notifier);
      final ack = preferences.holdAck = Completer<void>();
      final ending = rig.controller.exclusive(
        () => instances.markLocalCopyEnding(LocalCopyEnding.erase),
      );
      await pumpEventQueue();

      final stopping = rig.controller.stopForErasedAccount();
      expect(rig.status.phase, SyncPhase.accountErased, reason: 'at once');
      ack.complete();
      await ending;
      await stopping;

      expect(_stored(await preferences.read(PreferenceKey.localCopy)), {
        'address': _address,
        'subject': _subject,
        'ending': 'erase',
        'accountErased': true,
      });
      final marker = rig.container.read(instanceConfigProvider).localCopy;
      expect(marker?.ending, LocalCopyEnding.erase);
      expect(marker?.accountErased, isTrue);
    });

    test('GivenTheStopKeptWithTheCopyAndAnotherTabHoldingIt_WhenACycleIs'
        'Asked_ThenElsewhere (FR-SY-15, FR-SY-18)', () async {
      final rig = _Rig();
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useLocalCopy(_marker.withAccountErased());
      rig.access.opensTo = const CopyAccessElsewhere();
      await rig.access.open();
      await rig.signIn(_session());

      await rig.controller.requestCycle();

      expect(rig.status.phase, SyncPhase.elsewhere);
      expect(rig.cycle.runs, isEmpty);
    });

    test('GivenTheStopKeptWithACopyWhoseKeyIsLost_WhenACycleIsAsked_Then'
        'KeyLost (A69, FR-SY-18)', () async {
      final rig = _Rig();
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useLocalCopy(_marker.withAccountErased());
      rig.access.opensTo = const CopyAccessKeyLost();
      await rig.signIn(_session());

      await rig.controller.requestCycle();

      expect(rig.status.phase, SyncPhase.keyLost);
      expect(rig.cycle.runs, isEmpty);
    });

    test('GivenTheStopSet_WhenAnotherAccountsCopyReplacesTheMarker_ThenThe'
        'StopDoesNotCarryOver (A74)', () async {
      final rig = await _held();
      await rig.controller.stopForErasedAccount();
      expect(rig.status.phase, SyncPhase.accountErased);

      // Another tab took a copy of another account's data, read back here
      // with no copy in between.
      const other = LocalCopyMarker(address: _address, subject: 'other');
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useLocalCopy(other);
      await rig.signIn(_session(subject: 'other'));
      await rig.controller.requestCycle();

      expect(rig.cycle.runs, isNotEmpty, reason: "the other copy's sent");
      expect(rig.status.phase, SyncPhase.synced);
    });

    test('GivenACycleRunning_WhenARedoStopsForTheErasedAccountAndTheCycle'
        'EndsDone_ThenStillAccountErased', () async {
      final rig = await _held();
      final held = rig.cycle.hold = Completer<void>();
      rig.cycle.outcomes.add(const CycleDone(pending: 0, conflicts: 1));
      final cycling = rig.controller.requestCycle();
      await pumpEventQueue();

      // Kept with the copy once the cycle lets go of the lock.
      final stopping = rig.controller.stopForErasedAccount();
      expect(rig.status.phase, SyncPhase.accountErased, reason: 'at once');
      held.complete();
      await cycling;
      await stopping;

      expect(
        rig.status,
        const SyncStatus(SyncPhase.accountErased, conflicts: 1),
      );
      expect(rig.statuses.last.phase, isNot(SyncPhase.synced));
    });

    test('GivenACycleRunning_WhenARedoStopsForTheErasedAccountAndTheCycle'
        'AsksForAFreshCopy_ThenNoneTaken', () async {
      final rig = await _held();
      final held = rig.cycle.hold = Completer<void>();
      rig.cycle.outcomes.add(const CycleNeedsFreshCopy());
      final cycling = rig.controller.requestCycle();
      await pumpEventQueue();

      // Kept with the copy once the cycle lets go of the lock.
      final stopping = rig.controller.stopForErasedAccount();
      expect(rig.status.phase, SyncPhase.accountErased, reason: 'at once');
      held.complete();
      await cycling;
      await stopping;
      await pumpEventQueue();

      expect(rig.status.phase, SyncPhase.accountErased);
      expect(rig.start.refreshes, 0);
    });

    test('GivenAccountErased_WhenTheCountsCantBeRead_ThenStillAccountErased'
        'WithTheCountsItHad', () async {
      final replica = ReplicaRig().replica;
      final rig = await _held(
        extra: [replicaRepositoryProvider.overrideWithValue(replica)],
      );
      rig.cycle.outcomes.add(
        const CycleStopped(
          SyncStop.accountErased,
          'erased',
          pending: 2,
          conflicts: 1,
        ),
      );
      await rig.controller.requestCycle();

      replica.reachable = false;
      await rig.controller.requestCycle();

      expect(
        rig.status,
        const SyncStatus(SyncPhase.accountErased, pending: 2, conflicts: 1),
      );
      expect(rig.cycle.runs, hasLength(1));
    });
  });

  group('a copy erased, another taken (UC-60 AF-04, AF-05)', () {
    test('GivenPausedForSignIn_WhenCopyErasedAndAnotherSubjectTakesACopy_'
        'ThenItSyncs (UC-60 AF-04, AF-05)', () async {
      final rig = await _held(
        extra: [tokenStoreProvider.overrideWithValue(InMemoryTokenStore())],
      );
      rig.cycle.outcomes.add(
        const CycleStopped(
          SyncStop.signIn,
          'stopped',
          pending: 2,
          conflicts: 1,
        ),
      );
      await rig.controller.requestCycle();
      expect(
        rig.status,
        const SyncStatus(SyncPhase.pausedSignIn, pending: 2, conflicts: 1),
      );

      // A's copy erased (the eraser's end): marker gone, access reset.
      await rig.container
          .read(instanceConfigProvider.notifier)
          .leaveLocalCopy();
      rig.access.reset();
      expect(
        rig.status,
        const SyncStatus(SyncPhase.idle),
        reason: "A's pause and counts go with A's copy",
      );

      // B is granted, then takes a copy of their own (AF-05): B's sign-in
      // comes while no copy is held.
      rig.statuses.clear();
      // Granted, as a sign-in is: a copy's session opens only over a copy.
      await rig.container
          .read(sessionProvider.notifier)
          .grant(
            token: 't',
            session: _session(subject: 'other'),
          );
      const other = LocalCopyMarker(address: _address, subject: 'other');
      await rig.container
          .read(instanceConfigProvider.notifier)
          .useLocalCopy(other);
      await rig.access.open();
      await rig.controller.requestCycle();
      await pumpEventQueue();

      expect(rig.cycle.runs, hasLength(2), reason: "B's copy is sent");
      expect(rig.status.phase, SyncPhase.synced);
      for (final status in rig.statuses) {
        expect(status.phase, isNot(SyncPhase.pausedSignIn));
        expect(
          (status.pending, status.conflicts),
          (0, 0),
          reason: "A's counts never show on B's copy",
        );
      }
    });
  });
}
