import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/local_copy_access.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/session/session_teardown.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';

import '../../support/copy_instance.dart';

/// A store whose `clear` always fails, for `AF-04`.
class UnclearableTokenStore implements TokenStore {
  UnclearableTokenStore(this._token);

  String? _token;

  @override
  Future<String?> read() async => _token;

  @override
  Future<void> write(String token) async => _token = token;

  @override
  Future<void> clear() async => throw StateError('cannot clear');

  @override
  bool get usable => true;
}

/// A store whose `read` always fails, as a store other than the platform's
/// may.
class _UnreadableTokenStore extends InMemoryTokenStore {
  @override
  Future<String?> read() async => throw StateError('cannot read');
}

/// Secure storage where nothing can be read, written or deleted, reset
/// included (UC-11 AF-04).
class _UnusableStorage extends Fake implements FlutterSecureStorage {
  Never _fail() => throw PlatformException(code: 'init', message: 'none');

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _fail();

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _fail();

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _fail();
}

/// Secure storage that reads and deletes, and whose writes fail.
class _UnwritableStorage extends _UnusableStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => null;

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {}
}

const _session = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'subject-1',
);

ProviderContainer containerWith(
  TokenStore store, [
  SessionTeardown? teardown,
  bool copy = false,
]) {
  final container = ProviderContainer(
    overrides: [
      if (copy) instanceConfigProvider.overrideWith(CopyInstance.new),
      tokenStoreProvider.overrideWithValue(store),
      if (teardown != null) sessionTeardownProvider.overrideWithValue(teardown),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('SessionController.restore', () {
    test(
      'Given no stored token, or an empty one '
      'When the session is restored '
      'Then it stays signed out and the API is not asked (UC-11 AF-01)',
      () async {
        for (final token in [null, '']) {
          final store = InMemoryTokenStore();
          if (token != null) await store.write(token);
          final asked = <String>[];
          final container = containerWith(store);

          await container
              .read(sessionProvider.notifier)
              .restore(
                verify: (token) async {
                  asked.add(token);
                  return _session;
                },
              );

          expect(container.read(sessionProvider), isA<SignedOut>());
          expect(asked, isEmpty);
        }
      },
    );

    test(
      'Given a stored token the API still accepts '
      'When the session is restored '
      'Then the session the API vouched for is granted (UC-11 main flow)',
      () async {
        final store = InMemoryTokenStore();
        await store.write('a-token');
        final asked = <String>[];
        final container = containerWith(store);

        await container
            .read(sessionProvider.notifier)
            .restore(
              verify: (token) async {
                asked.add(token);
                return _session;
              },
            );

        expect(asked, ['a-token']);
        expect(container.read(sessionProvider), _session);
        expect(await store.read(), 'a-token');
      },
    );

    test('Given a stored token the API no longer accepts '
        'When the session is restored '
        'Then the token is discarded and the user is signed out, never '
        'admitted on the token alone (UC-11 AF-02)', () async {
      final store = InMemoryTokenStore();
      await store.write('a-stale-token');
      final container = containerWith(store);

      await container
          .read(sessionProvider.notifier)
          .restore(verify: (_) async => null);

      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(await store.read(), isNull);
    });
  });

  group('SessionController with secure storage that cannot be used', () {
    test('GivenAStoreWhoseReadFails_WhenTheSessionIsRestored_ThenItIsSigned'
        'OutWithoutThrowing (UC-11 AF-04)', () async {
      final container = containerWith(_UnreadableTokenStore());
      final asked = <String>[];

      await container
          .read(sessionProvider.notifier)
          .restore(
            verify: (token) async {
              asked.add(token);
              return _session;
            },
          );

      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(asked, isEmpty);
    });

    test('GivenStorageThatCanBeNeitherReadNorReset_WhenSignedIn_ThenThe'
        'SessionHoldsWithItsTokenInMemory (UC-11 AF-04)', () async {
      final store = SecureTokenStore(_UnusableStorage());
      final container = containerWith(store);
      await container
          .read(sessionProvider.notifier)
          .restore(verify: (_) async => _session);
      expect(container.read(sessionProvider), isA<SignedOut>());

      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _session);

      expect(container.read(sessionProvider), _session);
      expect(await store.read(), 'a-token');
      expect(store.usable, isFalse);
    });

    test('GivenAWriteThatFails_WhenSignedIn_ThenTheSessionHoldsWithItsToken'
        'InMemory', () async {
      final store = SecureTokenStore(_UnwritableStorage());
      final container = containerWith(store);

      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _session);

      expect(container.read(sessionProvider), _session);
      expect(await store.read(), 'a-token');
      expect(store.usable, isFalse);
    });
  });

  group('SessionController.signOut', () {
    test('Given a session '
        'When the user signs out '
        'Then the token is cleared, the caches are torn down, and the session '
        'ends (UC-12 main flow)', () async {
      final store = InMemoryTokenStore();
      await store.write('a-token');
      final teardown = SessionTeardown();
      var cleared = false;
      teardown.register('accounts', () async => cleared = true);

      final container = containerWith(store, teardown);
      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _session);

      final outcome = await container.read(sessionProvider.notifier).signOut();

      expect(outcome, isA<SignedOutCleanly>());
      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(await store.read(), isNull);
      expect(cleared, isTrue);
    });

    test(
      'Given the token cannot be removed '
      'When the user signs out '
      'Then the session is NOT ended and they are told (UC-12 AF-04)',
      () async {
        final teardown = SessionTeardown();
        var cleared = false;
        teardown.register('accounts', () async => cleared = true);

        final container = containerWith(
          UnclearableTokenStore('a-token'),
          teardown,
        );
        await container
            .read(sessionProvider.notifier)
            .grant(token: 'a-token', session: _session);

        final outcome = await container
            .read(sessionProvider.notifier)
            .signOut();

        expect(outcome, isA<SignOutFailed>());
        // Still signed in: telling someone they signed out when their token is
        // still on the device is the one outcome worse than refusing.
        expect(container.read(sessionProvider), isA<SignedIn>());
        // And nothing was half-cleared.
        expect(cleared, isFalse);
      },
    );

    test('Given a signed-out session '
        'When the user signs out again '
        'Then it is harmless', () async {
      final container = containerWith(InMemoryTokenStore());

      final outcome = await container.read(sessionProvider.notifier).signOut();

      expect(outcome, isA<SignedOutCleanly>());
      expect(container.read(sessionProvider), isA<SignedOut>());
    });
  });

  group('SessionController.rejectedByApi', () {
    test('Given a token the API rejected mid-session '
        'When the session ends '
        'Then it ends with a reason and the caches are torn down '
        '(UC-12 AF-01)', () async {
      final store = InMemoryTokenStore();
      await store.write('a-token');
      final teardown = SessionTeardown();
      var cleared = false;
      teardown.register('accounts', () async => cleared = true);

      final container = containerWith(store, teardown);
      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _session);

      await container.read(sessionProvider.notifier).rejectedByApi();

      final state = container.read(sessionProvider);
      expect(state, isA<SignedOut>());
      expect((state as SignedOut).reason, isNotNull);
      expect(await store.read(), isNull);
      expect(cleared, isTrue);
    });

    test('Given a rejected token that also cannot be cleared '
        'When the session ends '
        'Then it ends anyway — a rejected token is worthless', () async {
      final container = containerWith(UnclearableTokenStore('a-token'));
      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _session);

      await container.read(sessionProvider.notifier).rejectedByApi();

      expect(container.read(sessionProvider), isA<SignedOut>());
    });

    test(
      'Given a session ended by the API '
      'When it ends '
      'Then nothing is retried, refreshed or replayed (UC-12 AF-02)',
      () async {
        final store = InMemoryTokenStore();
        await store.write('a-token');
        var writes = 0;
        final container = containerWith(_CountingStore(store, () => writes++));

        await container
            .read(sessionProvider.notifier)
            .grant(token: 'a-token', session: _session);
        final writesAfterGrant = writes;

        await container.read(sessionProvider.notifier).rejectedByApi();

        // No new token was written: no silent refresh was attempted, which is
        // what FR-SE-19 forbids and what would otherwise hide an expiry from
        // the user.
        expect(writes, writesAfterGrant);
        expect(container.read(sessionProvider), isA<SignedOut>());
      },
    );

    test('Given a custom reason '
        'When the session ends '
        'Then that reason is carried, not a generic expiry message', () async {
      final container = containerWith(InMemoryTokenStore());

      await container
          .read(sessionProvider.notifier)
          .rejectedByApi(reason: 'The stored session could not be read.');

      expect(
        (container.read(sessionProvider) as SignedOut).reason,
        'The stored session could not be read.',
      );
    });
  });

  group('SessionController in a copy', () {
    Future<(ProviderContainer, InMemoryTokenStore, SessionTeardown)> open({
      ServerSession server = ServerSession.verified,
      String subject = 'subject-1',
    }) async {
      final store = InMemoryTokenStore();
      await store.write('a-token');
      final teardown = SessionTeardown();
      final container = containerWith(store, teardown, true);
      await container
          .read(sessionProvider.notifier)
          .grant(
            token: 'a-token',
            session: SignedIn(
              role: Role.accountOwner,
              mode: AppMode.connected,
              subjectReference: subject,
              server: server,
            ),
          );
      return (container, store, teardown);
    }

    test('GivenCopyMarkedForAccountErasure_WhenCopySessionOpened_ThenSigned'
        'Out (UC-44, C1, A68)', () async {
      final container = ProviderContainer(
        overrides: [
          instanceConfigProvider.overrideWith(CopyInstance.new),
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(instanceConfigProvider.notifier)
          .markLocalCopyEnding(LocalCopyEnding.eraseAccount);

      await container
          .read(sessionProvider.notifier)
          .openCopySession(_session.copyWith(server: ServerSession.ended));

      expect(container.read(sessionProvider), isA<SignedOut>());
    });

    test('GivenTheCopyGoneBeforeAnUnverifiedSessionOpens_WhenOpened_Then'
        'SignedOutWithNoReasonAndTheTokenKept (A74)', () async {
      final store = InMemoryTokenStore();
      await store.write('a-token');
      final teardown = SessionTeardown();
      var tornDown = false;
      teardown.register('accounts', () async => tornDown = true);
      final container = ProviderContainer(
        overrides: [
          instanceConfigProvider.overrideWith(CopyInstance.new),
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          tokenStoreProvider.overrideWithValue(store),
          sessionTeardownProvider.overrideWithValue(teardown),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _session);
      // Discarded (its key lost) after the restore read the marker.
      await container.read(instanceConfigProvider.notifier).leaveLocalCopy();

      await container
          .read(sessionProvider.notifier)
          .openCopySession(_session.copyWith(server: ServerSession.unverified));

      final session = container.read(sessionProvider);
      expect(session, isA<SignedOut>());
      expect((session as SignedOut).reason, isNull, reason: 'never refused');
      expect(await store.read(), 'a-token', reason: 'the server may take it');
      expect(tornDown, isTrue);
    });

    test('GivenCopyHeldElsewhere_When401_ThenSessionEndedWithTeardown '
        '(I3, A72)', () async {
      final (container, store, teardown) = await open();
      var tornDown = false;
      teardown.register('accounts', () async => tornDown = true);
      container.read(copyHeldElsewhereProvider.notifier).report(true);

      await container.read(sessionProvider.notifier).rejectedByApi();

      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(tornDown, isTrue, reason: 'this tab holds no copy');
      expect(await store.read(), isNull);
    });

    test('GivenCopy_When401_ThenTokenClearedServerEndedNoTeardown (FR-SY-07, UC-57 AF-03)', () async {
      final (container, store, teardown) = await open();
      var tornDown = false;
      teardown.register('accounts', () async => tornDown = true);

      await container.read(sessionProvider.notifier).rejectedByApi();

      final session = container.read(sessionProvider) as SignedIn;
      expect(session.server, ServerSession.ended);
      expect(session.subjectReference, 'subject-1');
      expect(await store.read(), isNull);
      expect(tornDown, isFalse);
    });

    test(
      'GivenCopyEnded_When401Again_ThenSessionNotReassigned (FR-SY-07)',
      () async {
        final (container, _, _) = await open(server: ServerSession.ended);
        final before = container.read(sessionProvider);
        var changes = 0;
        container.listen(sessionProvider, (_, _) => changes++);

        await container.read(sessionProvider.notifier).rejectedByApi();
        await container.read(sessionProvider.notifier).rejectedByApi();

        expect(changes, 0);
        expect(identical(container.read(sessionProvider), before), isTrue);
      },
    );

    test(
      'GivenCopy_WhenEndSession_ThenSignedOutWithReasonAndTornDown (UC-44)',
      () async {
        final (container, store, teardown) = await open();
        var tornDown = false;
        teardown.register('accounts', () async => tornDown = true);

        await container
            .read(sessionProvider.notifier)
            .endSession(reason: 'Gone.');

        expect((container.read(sessionProvider) as SignedOut).reason, 'Gone.');
        expect(await store.read(), isNull);
        expect(tornDown, isTrue);
      },
    );

    test('GivenCopySession_WhenChallengeAbandonedWithNoAttempt_ThenNoOp (FR-SY-06)', () async {
      final (container, _, _) = await open(server: ServerSession.unverified);
      final before = container.read(sessionProvider);

      container.read(sessionProvider.notifier).challengeAbandoned();

      expect(identical(container.read(sessionProvider), before), isTrue);
    });

    test('GivenNoCopy_When401_ThenSignedOutAsToday (UC-12 AF-01)', () async {
      final store = InMemoryTokenStore();
      final container = containerWith(store);
      await container
          .read(sessionProvider.notifier)
          .grant(token: 'a-token', session: _session);

      await container.read(sessionProvider.notifier).rejectedByApi();

      expect(container.read(sessionProvider), isA<SignedOut>());
    });

    test(
      'GivenCopyOfAnotherSubject_When401_ThenSignedOutAsToday (FR-SY-07)',
      () async {
        final (container, _, _) = await open(subject: 'someone-else');

        await container.read(sessionProvider.notifier).rejectedByApi();

        expect(container.read(sessionProvider), isA<SignedOut>());
      },
    );

    test(
      'GivenCopyEnded_WhenSignInRefused_ThenCopySessionKept (FR-SY-06)',
      () async {
        final (container, _, _) = await open(server: ServerSession.ended);
        final session = container.read(sessionProvider.notifier);

        session.beginAuthentication();
        expect(container.read(sessionProvider), isA<Authenticating>());
        session.challengeAbandoned();

        final restored = container.read(sessionProvider) as SignedIn;
        expect(restored.server, ServerSession.ended);
        expect(restored.subjectReference, 'subject-1');
      },
    );

    test('GivenCopyUnverified_WhenChallengeAbandoned_ThenSessionAsItWas (FR-SY-06)', () async {
      final (container, _, _) = await open(server: ServerSession.unverified);
      final session = container.read(sessionProvider.notifier);

      session.beginAuthentication();
      session.challenge(
        ChallengePending(
          challengeToken: 'c',
          methods: const ['app'],
          expiresAt: DateTime.utc(2030),
        ),
      );
      session.challengeAbandoned();

      expect(
        (container.read(sessionProvider) as SignedIn).server,
        ServerSession.unverified,
      );
    });

    test(
      'GivenCopy_WhenChallengeAbandoned_ThenCopySessionEnded (FR-SY-06)',
      () async {
        final (container, store, _) = await open();
        final session = container.read(sessionProvider.notifier);

        session.beginAuthentication();
        await session.rejectedByApi();
        session.challengeAbandoned();

        final restored = container.read(sessionProvider) as SignedIn;
        expect(restored.server, ServerSession.ended);
        expect(await store.read(), isNull);
      },
    );

    test(
      'GivenCopy_WhenChallengeAbandonedWithoutCopySession_ThenSignedOut',
      () async {
        final container = containerWith(InMemoryTokenStore(), null, true);

        container.read(sessionProvider.notifier).beginAuthentication();
        container.read(sessionProvider.notifier).challengeAbandoned();

        expect(container.read(sessionProvider), isA<SignedOut>());
      },
    );
  });
}

class _CountingStore implements TokenStore {
  _CountingStore(this._inner, this._onWrite);

  final TokenStore _inner;
  final void Function() _onWrite;

  @override
  Future<String?> read() => _inner.read();

  @override
  Future<void> write(String token) {
    _onWrite();
    return _inner.write(token);
  }

  @override
  Future<void> clear() => _inner.clear();

  @override
  bool get usable => _inner.usable;
}
