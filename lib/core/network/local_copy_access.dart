/// The app's access to the device's local copy in the native core (FR-SY-04,
/// FR-SY-15).
///
/// The copy's core is opened with the device key, which only secure storage
/// holds. The session the core answers with lives in memory only: it is never
/// written to preferences, and a restart opens the copy again with the key.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bindings/core_dispatcher.dart';
import '../config/instance_config.dart';
import '../storage/device_key_store.dart';
import '../time/clock.dart';
import 'api_client.dart';

/// The text shown where the copy could not be opened.
const copyCouldNotBeOpened = "This device's copy could not be opened.";

/// How close to its end a core session is renewed.
const _renewWithin = Duration(seconds: 60);

/// Whether another tab holds the copy's core, so this one works on the server
/// only (FR-SY-15).
final copyHeldElsewhereProvider = NotifierProvider<CopyHeldElsewhere, bool>(
  CopyHeldElsewhere.new,
);

class CopyHeldElsewhere extends Notifier<bool> {
  @override
  bool build() => false;

  /// Says whether another tab holds the core.
  void report(bool value) => state = value;
}

/// Where opening the copy stands.
sealed class CopyAccessState {
  const CopyAccessState();
}

/// Not opened, or ended.
class CopyAccessNone extends CopyAccessState {
  const CopyAccessNone();
}

/// Being opened.
class CopyAccessOpening extends CopyAccessState {
  const CopyAccessOpening();
}

/// Open: the core's session, in memory only.
@immutable
class CopyAccessOpen extends CopyAccessState {
  const CopyAccessOpen({required this.token, required this.expiresAt});

  final String token;
  final DateTime expiresAt;
}

/// Another tab holds the copy's core.
class CopyAccessElsewhere extends CopyAccessState {
  const CopyAccessElsewhere();
}

/// The copy is being taken fresh. The refresh's own calls keep a session of
/// their own here (renewed in place); only [LocalCopyAccess.endRefresh] and
/// [LocalCopyAccess.reset] leave this state.
@immutable
class CopyAccessRefreshing extends CopyAccessState {
  const CopyAccessRefreshing({this.token, this.expiresAt});

  final String? token;
  final DateTime? expiresAt;
}

/// The core holds no local copy (`409 not-a-replica`).
class CopyAccessNotAReplica extends CopyAccessState {
  const CopyAccessNotAReplica();
}

/// The core holds a copy and the device key that opens it is gone (A69):
/// missing or unreadable, so a throwaway key was refused, or a stored key
/// the core refuses (A74). Only discarding the copy (its marker and key),
/// or a key that opens it again, leaves this state.
class CopyAccessKeyLost extends CopyAccessState {
  const CopyAccessKeyLost();
}

/// The copy could not be opened.
@immutable
class CopyAccessFailed extends CopyAccessState {
  const CopyAccessFailed(this.message);

  final String message;
}

/// Gives the copy's core session to whoever sends to it.
abstract interface class CoreTokenSource {
  /// Whether the copy is being taken fresh, so the core is not to be asked.
  bool get refreshing;

  /// Whether the copy is being ended (A54), so the core is not to be asked.
  bool get closing;

  /// The current session token, renewed when it is about to end; `null`
  /// where there is none.
  Future<String?> token();

  /// Opens the session again with the device key and answers its token, or
  /// `null` where that fails.
  ///
  /// [failed] is the token the caller saw refused.
  Future<String?> renew({String? failed});

  /// A request that passed the refresh gate is on its way to the core: the
  /// refresh waits for it ([LocalCopyAccess.drained]).
  void gatedRequestStarted();

  /// A request [gatedRequestStarted] announced has finished, however.
  void gatedRequestEnded();
}

final localCopyAccessProvider =
    NotifierProvider<LocalCopyAccess, CopyAccessState>(LocalCopyAccess.new);

class LocalCopyAccess extends Notifier<CopyAccessState>
    implements CoreTokenSource {
  Future<void>? _opening;

  /// Bumped when a refresh begins or the access is reset, so an open already
  /// in flight cannot overwrite what came after it.
  int _generation = 0;

  /// The token the caller of [renew] saw refused, while its open runs.
  String? _rejected;

  /// Gated core requests past the gate and not yet finished.
  int _inFlight = 0;

  /// The copy is being ended: gated requests are refused ([beginClosing]).
  bool _closing = false;
  Completer<void>? _drained;

  @override
  CopyAccessState build() => const CopyAccessNone();

  @override
  bool get refreshing => state is CopyAccessRefreshing;

  @override
  bool get closing => _closing;

  /// Opens the copy with the device key. A call while one runs waits for it.
  Future<void> open() {
    final running = _opening;
    if (running != null) return running;
    late final Future<void> started;
    started = _open(_generation).whenComplete(() {
      if (identical(_opening, started)) _opening = null;
    });
    return _opening = started;
  }

  Future<void> _open(int generation) async {
    bool stale() => !ref.mounted || generation != _generation;

    final previous = state;
    final refreshing = previous is CopyAccessRefreshing;
    if (!ref.read(instanceConfigProvider).holdsLocalCopy) {
      if (!refreshing) state = const CopyAccessNone();
      return;
    }
    // A renewal keeps the session it replaces until the new one is there.
    final rejected = _rejected;
    _rejected = null;
    if (previous is! CopyAccessOpen && !refreshing) {
      state = const CopyAccessOpening();
    }

    CopyAccessState outcome = await _attempt();
    if (stale()) return;

    final (heldToken, heldUntil) = switch (previous) {
      CopyAccessOpen(:final token, :final expiresAt) => (token, expiresAt),
      CopyAccessRefreshing(:final token, :final expiresAt) => (
        token,
        expiresAt,
      ),
      _ => (null, null),
    };
    if (outcome is CopyAccessFailed &&
        heldToken != null &&
        heldToken != rejected &&
        heldUntil!.isAfter(ref.now())) {
      // A renewal that fails does not take away a session still good: it is
      // asked again when the token is next read.
      outcome = previous;
    }
    if (outcome is CopyAccessElsewhere) {
      ref.read(copyHeldElsewhereProvider.notifier).report(true);
    }
    // A refresh is left by endRefresh or reset alone: it keeps the session.
    state = !refreshing
        ? outcome
        : switch (outcome) {
            CopyAccessOpen(:final token, :final expiresAt) =>
              CopyAccessRefreshing(token: token, expiresAt: expiresAt),
            CopyAccessRefreshing() => outcome,
            _ => const CopyAccessRefreshing(),
          };
  }

  Future<CopyAccessState> _attempt() async {
    String? stored;
    try {
      stored = await ref.read(deviceKeyStoreProvider).read();
    } on Object {
      // Unreadable is as good as gone: the core still says whether it
      // holds a copy (A69).
      stored = null;
    }
    if (!ref.mounted) return const CopyAccessNone();
    // A69: a key missing or unreadable (Android restores preferences from
    // a backup, never the keystore) still asks the core, with a throwaway
    // key that is never stored. The core then says whether it holds a copy
    // at all (`not-a-replica`) or one this device can no longer open (401).
    final throwaway = stored == null || stored.isEmpty;
    final key = throwaway ? _throwawayKey() : stored;
    final dispatcher = ref.read(coreDispatcherProvider);
    if (dispatcher == null) {
      // Only another tab's hold is "elsewhere"; no core library is a failure.
      return ref.read(copyHeldElsewhereProvider)
          ? const CopyAccessElsewhere()
          : const CopyAccessFailed(copyCouldNotBeOpened);
    }

    try {
      final response = await dispatcher.call(
        'fortuna_replica_open',
        jsonEncode({
          'token': '',
          'route': <String, Object?>{},
          'query': <String, Object?>{},
          'body': {'deviceKey': key},
        }),
      );
      return _stateFor(response, throwaway: throwaway);
    } on CoreUnavailable catch (unavailable) {
      return unavailable.kind == CoreUnavailableKind.openElsewhere
          ? const CopyAccessElsewhere()
          : const CopyAccessFailed(copyCouldNotBeOpened);
    } on Object {
      // Anything else must not leave the state stuck in Opening.
      return const CopyAccessFailed(copyCouldNotBeOpened);
    }
  }

  CopyAccessState _stateFor(CoreResponse response, {required bool throwaway}) {
    final envelope = _decode(response.body);
    final data = envelope?['data'];
    // A key that is not kept never holds a session.
    if (response.status == 200 && !throwaway && data is Map<String, Object?>) {
      final token = data['token'];
      final expiresAt = DateTime.tryParse('${data['expiresAt']}');
      if (token is String && token.isNotEmpty && expiresAt != null) {
        return CopyAccessOpen(token: token, expiresAt: expiresAt);
      }
    }
    // The code is in `data.code`, never read from a status or a message.
    if (response.status == 409 &&
        data is Map<String, Object?> &&
        data['code'] == 'not-a-replica') {
      return const CopyAccessNotAReplica();
    }
    // The core refused the key, a stored one too (A74): a partial restore
    // can bring the core back with another key, or none. Either way this
    // device can't open the copy it holds again.
    if (response.status == 401) return const CopyAccessKeyLost();
    return const CopyAccessFailed(copyCouldNotBeOpened);
  }

  /// 32 random bytes, base64, as a device key is: never stored.
  static String _throwawayKey() {
    final random = Random.secure();
    return base64Encode(List<int>.generate(32, (_) => random.nextInt(256)));
  }

  static Map<String, Object?>? _decode(String body) {
    if (body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<String?> token() async {
    final running = _opening;
    if (running != null) await running;
    final (token, expiresAt) = switch (state) {
      CopyAccessOpen(:final token, :final expiresAt) => (token, expiresAt),
      CopyAccessRefreshing(:final token, :final expiresAt) => (
        token,
        expiresAt,
      ),
      _ => (null, null),
    };
    if (token == null || expiresAt == null) return null;
    if (expiresAt.difference(ref.now()) <= _renewWithin) return renew();
    return token;
  }

  /// Opens the session again and answers its token. [failed] is the token the
  /// caller saw refused: when the session already holds a newer one, that one
  /// is answered and nothing is reopened. (A token compared by value is
  /// simpler than a counter, and the core issues a new one each open.)
  @override
  Future<String?> renew({String? failed}) async {
    if (_opening == null && failed != null) {
      final current = state;
      if (current is CopyAccessOpen && current.token != failed) {
        return current.token;
      }
      if (current is CopyAccessRefreshing &&
          current.token != null &&
          current.token != failed) {
        return current.token;
      }
    }
    if (_opening == null) _rejected = failed;
    await open();
    return switch (state) {
      CopyAccessOpen(:final token) => token,
      CopyAccessRefreshing(:final token) => token,
      _ => null,
    };
  }

  @override
  void gatedRequestStarted() => _inFlight++;

  @override
  void gatedRequestEnded() {
    if (_inFlight > 0) _inFlight--;
    if (_inFlight == 0) {
      final waiting = _drained;
      _drained = null;
      waiting?.complete();
    }
  }

  /// Completes once no gated request is on its way to the core. The gate is
  /// checked as a request starts, not as it reaches the core: after
  /// [beginRefresh], a request already past it (waiting for its token, or
  /// streaming a file) may still land, and the refresh waits for it here.
  Future<void> drained() {
    if (_inFlight == 0) return Future.value();
    return (_drained ??= Completer<void>()).future;
  }

  /// The copy is about to be taken fresh: the open session moves into
  /// Refreshing, for the refresh's own calls.
  void beginRefresh() {
    _generation++;
    _opening = null;
    state = switch (state) {
      CopyAccessOpen(:final token, :final expiresAt) => CopyAccessRefreshing(
        token: token,
        expiresAt: expiresAt,
      ),
      final CopyAccessRefreshing refreshing => refreshing,
      _ => const CopyAccessRefreshing(),
    };
  }

  /// The fresh copy is in place: opens it again, which leaves Refreshing.
  Future<void> endRefresh() {
    _generation++;
    _opening = null;
    state = const CopyAccessNone();
    return open();
  }

  /// The copy is about to be ended (A54): gated requests are refused from
  /// now on, while the session stays open for the end's own calls, which
  /// are not gated. [reset] opens the gate again.
  void beginClosing() => _closing = true;

  /// A72: asked as this tab comes back into focus, while another tab held
  /// the copy. The core is asked again: once that tab let it go, the open
  /// succeeds and the flag clears; while it holds it, the flag is set again.
  ///
  /// The flag stays down only once the core has answered (A74): an open
  /// that never reached it ([CopyAccessFailed]) puts the flag back up, so
  /// the tab goes on working on the server as before the retry, and the
  /// next focus asks again.
  Future<void> retryElsewhere() async {
    if (!ref.read(copyHeldElsewhereProvider)) return;
    _generation++;
    _opening = null;
    state = const CopyAccessNone();
    // The core this tab would open is built only while the flag is down.
    final flag = ref.read(copyHeldElsewhereProvider.notifier)..report(false);
    final generation = _generation;
    await open();
    if (!ref.mounted || generation != _generation) return;
    if (state is CopyAccessFailed) {
      flag.report(true);
      state = const CopyAccessElsewhere();
    }
  }

  /// A69: the copy is left as one whose key is lost, whatever an open found
  /// since: a discard that failed offers the discard again. An open in
  /// flight can't overwrite it.
  void markKeyLost() {
    _generation++;
    _opening = null;
    state = const CopyAccessKeyLost();
  }

  /// Forgets everything, as when the copy ended, and opens the gate.
  void reset() {
    _closing = false;
    _generation++;
    _opening = null;
    state = const CopyAccessNone();
    ref.read(copyHeldElsewhereProvider.notifier).report(false);
  }
}
