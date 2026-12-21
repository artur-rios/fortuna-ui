/// The app's access to the device's local copy in the native core (FR-SY-04,
/// FR-SY-15).
///
/// The copy's core is opened with the device key, which only secure storage
/// holds. The session the core answers with lives in memory only: it is never
/// written to preferences, and a restart opens the copy again with the key.
library;

import 'dart:async';
import 'dart:convert';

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

/// The copy is being taken fresh; the session is let go until it is reopened.
class CopyAccessRefreshing extends CopyAccessState {
  const CopyAccessRefreshing();
}

/// The core holds no local copy (`409 not-a-replica`).
class CopyAccessNotAReplica extends CopyAccessState {
  const CopyAccessNotAReplica();
}

/// The copy could not be opened.
@immutable
class CopyAccessFailed extends CopyAccessState {
  const CopyAccessFailed(this.message);

  final String message;
}

/// Gives the copy's core session to whoever sends to it.
abstract interface class CoreTokenSource {
  /// The current session token, renewed when it is about to end; `null`
  /// where there is none.
  Future<String?> token();

  /// Opens the session again with the device key and answers its token, or
  /// `null` where that fails.
  Future<String?> renew();
}

final localCopyAccessProvider =
    NotifierProvider<LocalCopyAccess, CopyAccessState>(LocalCopyAccess.new);

class LocalCopyAccess extends Notifier<CopyAccessState>
    implements CoreTokenSource {
  Future<void>? _opening;

  @override
  CopyAccessState build() => const CopyAccessNone();

  /// Opens the copy with the device key. A second call while one runs
  /// waits for it.
  Future<void> open() => _opening ??= _open().whenComplete(() {
    _opening = null;
  });

  Future<void> _open() async {
    if (!ref.read(instanceConfigProvider).holdsLocalCopy) {
      state = const CopyAccessNone();
      return;
    }
    state = const CopyAccessOpening();

    final key = await ref.read(deviceKeyStoreProvider).read();
    if (!ref.mounted) return;
    if (key == null || key.isEmpty) {
      state = const CopyAccessFailed(copyCouldNotBeOpened);
      return;
    }
    final dispatcher = ref.read(coreDispatcherProvider);
    if (dispatcher == null) {
      state = const CopyAccessElsewhere();
      return;
    }

    final CoreResponse response;
    try {
      response = await dispatcher.call(
        'fortuna_replica_open',
        jsonEncode({
          'token': '',
          'route': <String, Object?>{},
          'query': <String, Object?>{},
          'body': {'deviceKey': key},
        }),
      );
    } on CoreUnavailable catch (unavailable) {
      if (!ref.mounted) return;
      if (unavailable.kind == CoreUnavailableKind.openElsewhere) {
        state = const CopyAccessElsewhere();
        ref.read(copyHeldElsewhereProvider.notifier).report(true);
      } else {
        state = const CopyAccessFailed(copyCouldNotBeOpened);
      }
      return;
    }
    if (!ref.mounted) return;
    state = _stateFor(response);
  }

  CopyAccessState _stateFor(CoreResponse response) {
    final envelope = _decode(response.body);
    final data = envelope?['data'];
    if (response.status == 200 && data is Map<String, Object?>) {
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
    return const CopyAccessFailed(copyCouldNotBeOpened);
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
    final current = state;
    if (current is! CopyAccessOpen) return null;
    if (current.expiresAt.difference(ref.now()) <= _renewWithin) {
      return renew();
    }
    return current.token;
  }

  @override
  Future<String?> renew() async {
    await open();
    return switch (state) {
      CopyAccessOpen(:final token) => token,
      _ => null,
    };
  }

  /// The copy is about to be taken fresh: the session is let go.
  void beginRefresh() => state = const CopyAccessRefreshing();

  /// The fresh copy is in place: opens it again.
  Future<void> endRefresh() => open();

  /// Forgets everything, as when the copy ended.
  void reset() {
    state = const CopyAccessNone();
    ref.read(copyHeldElsewhereProvider.notifier).report(false);
  }
}
