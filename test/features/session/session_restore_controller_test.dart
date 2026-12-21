import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart' show serverDioProvider;
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/session/data/session_repository.dart';
import 'package:fortuna_ui/features/session/state/session_restore_controller.dart';
import 'package:mocktail/mocktail.dart';

import '../../core/session/token_claims_test.dart' show tokenWith;
import '../../support/api_stub.dart' show ApiStub;
import '../../support/copy_instance.dart';
import '../../support/core_session_token.dart';

/// A token store whose read always throws, for `AF-04`.
class UnavailableTokenStore implements TokenStore {
  @override
  Future<String?> read() async =>
      throw StateError('secure storage unavailable');

  @override
  Future<void> write(String token) async {}

  @override
  Future<void> clear() async {}

  @override
  bool get usable => true;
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

/// Secure storage whose token entry can't be read and can be deleted.
class _UnreadableTokenStorage extends Mock implements FlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(code: 'read', message: 'bad block');

  final deleted = <String>[];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => deleted.add(key);
}

class FakeSessionRepository implements SessionRepository {
  FakeSessionRepository(this._result);

  final Result<VerifiedProfile> _result;
  int calls = 0;

  @override
  Future<Result<VerifiedProfile>> verifyCurrentToken() async {
    calls++;
    return _result;
  }
}

const _ownerToken = {'id': 'subject-1', 'role': 3};

ProviderContainer containerWith({
  required TokenStore tokenStore,
  required SessionRepository repository,
  bool copy = false,
}) {
  final container = ProviderContainer(
    overrides: [
      if (copy) instanceConfigProvider.overrideWith(CopyInstance.new),
      appConfigProvider.overrideWithValue(
        const AppConfig(
          apiBaseUrl: 'https://fortuna.example',
          googleClientId: '',
          transport: Transport.http,
          databasePath: '',
        ),
      ),
      tokenStoreProvider.overrideWithValue(tokenStore),
      sessionRepositoryProvider.overrideWithValue(repository),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// A container in core local mode: no address, and a core that loads.
ProviderContainer localContainerWith({
  required TokenStore tokenStore,
  required SessionRepository repository,
}) {
  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(
        const AppConfig(
          apiBaseUrl: '',
          googleClientId: '',
          transport: Transport.ffi,
          databasePath: '',
        ),
      ),
      preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
      coreLibraryProbeProvider.overrideWithValue(
        const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
      ),
      tokenStoreProvider.overrideWithValue(tokenStore),
      sessionRepositoryProvider.overrideWithValue(repository),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('SessionRestoreController in core local mode', () {
    test('Given a stored opaque core token the core still knows '
        'When the session is restored '
        'Then the core is asked, and a session is held as the account owner '
        'with the local subject marker', () async {
      final store = InMemoryTokenStore();
      await store.write(coreSessionToken);
      final repository = FakeSessionRepository(
        const Success(VerifiedProfile(displayName: 'Local User')),
      );
      final container = localContainerWith(
        tokenStore: store,
        repository: repository,
      );
      expect(container.read(instanceConfigProvider).mode, AppMode.local);

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(repository.calls, 1);
      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      final session = container.read(sessionProvider);
      expect(session, isA<SignedIn>());
      expect((session as SignedIn).role, Role.accountOwner);
      expect(session.mode, AppMode.local);
      expect(session.subjectReference, localSubjectReference);
    });

    test('Given a stored opaque core token the core has forgotten, as it '
        'does at every shutdown or reload '
        'When the session is restored '
        'Then the token is discarded and the user signs in again', () async {
      final store = InMemoryTokenStore();
      await store.write(coreSessionToken);
      final container = localContainerWith(
        tokenStore: store,
        repository: FakeSessionRepository(
          const Failure(
            message: 'Unauthorized.',
            kind: FailureKind.unauthenticated,
          ),
        ),
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(await store.read(), isNull);
    });
  });

  group('SessionRestoreController', () {
    test('Given a stored token the API confirms '
        'When the session is restored '
        'Then a session is held with the role the token names', () async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith(_ownerToken));
      final container = containerWith(
        tokenStore: store,
        repository: FakeSessionRepository(
          const Success(VerifiedProfile(displayName: 'Ada')),
        ),
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      final session = container.read(sessionProvider);
      expect(session, isA<SignedIn>());
      expect((session as SignedIn).role, Role.accountOwner);
      expect(session.subjectReference, 'subject-1');
    });

    test('GivenAStoredTokenThatCannotBeRead_WhenTheSessionIsRestored_Then'
        'ItIsDroppedAndSignInFollows (UC-11 AF-01, A74)', () async {
      final storage = _UnreadableTokenStorage();
      final repository = FakeSessionRepository(
        const Success(VerifiedProfile()),
      );
      final container = containerWith(
        tokenStore: SecureTokenStore(storage),
        repository: repository,
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      // Not AF-04's dead end: the start-up gate opens onto sign-in, whose
      // grant writes a new token over the one dropped.
      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(storage.deleted, ['fortuna.session.token']);
    });

    test('Given no token is stored '
        'When the session is restored '
        'Then it completes with no session and the API is never called '
        '(UC-11 AF-01)', () async {
      final repository = FakeSessionRepository(
        const Success(VerifiedProfile()),
      );
      final container = containerWith(
        tokenStore: InMemoryTokenStore(),
        repository: repository,
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(repository.calls, 0);
    });

    test(
      'Given the API rejects the stored token '
      'When the session is restored '
      'Then the token is discarded and no session is held (UC-11 AF-02)',
      () async {
        final store = InMemoryTokenStore();
        await store.write(tokenWith(_ownerToken));
        final container = containerWith(
          tokenStore: store,
          repository: FakeSessionRepository(
            const Failure(
              message: 'Unauthorized.',
              kind: FailureKind.unauthenticated,
            ),
          ),
        );

        await container.read(sessionRestoreProvider.notifier).restore();

        expect(
          container.read(sessionRestoreProvider),
          isA<SessionRestoreComplete>(),
        );
        expect(container.read(sessionProvider), isA<SignedOut>());
        expect(await store.read(), isNull);
      },
    );

    test('Given the API cannot be reached '
        'When the session is restored '
        'Then the user is not admitted, a retry is offered, and the token is '
        'kept (UC-11 AF-03)', () async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith(_ownerToken));
      final container = containerWith(
        tokenStore: store,
        repository: FakeSessionRepository(
          const Failure(
            message: 'The instance could not be reached.',
            kind: FailureKind.unreachable,
          ),
        ),
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      final state = container.read(sessionRestoreProvider);
      expect(state, isA<SessionRestoreFailed>());
      expect((state as SessionRestoreFailed).canRetry, isTrue);
      expect(state.message, 'The instance could not be reached.');
      expect(container.read(sessionProvider), isA<SignedOut>());
      // The token may well still be valid — we simply could not ask.
      expect(await store.read(), isNotNull);
    });

    test('Given the core does not implement the verification offline '
        'When the session is restored '
        "Then the token is discarded with the core's reason and nothing is "
        'retried, since it would be refused identically every time', () async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith(_ownerToken));
      final repository = FakeSessionRepository(
        const Failure(
          message: 'GET /api/me is not available offline.',
          kind: FailureKind.unavailableOffline,
        ),
      );
      final container = containerWith(
        tokenStore: store,
        repository: repository,
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      final session = container.read(sessionProvider);
      expect(session, isA<SignedOut>());
      expect(
        (session as SignedOut).reason,
        'GET /api/me is not available offline.',
      );
      expect(await store.read(), isNull);
      expect(repository.calls, 1);
    });

    test(
      'Given a token store whose read fails '
      'When the session is restored '
      'Then it goes on to sign-in, never stuck at start-up (UC-11 AF-04)',
      () async {
        final repository = FakeSessionRepository(
          const Success(VerifiedProfile()),
        );
        final container = containerWith(
          tokenStore: UnavailableTokenStore(),
          repository: repository,
        );

        await container.read(sessionRestoreProvider.notifier).restore();

        expect(
          container.read(sessionRestoreProvider),
          isA<SessionRestoreComplete>(),
        );
        expect(container.read(sessionProvider), isA<SignedOut>());
        expect(repository.calls, 0);
      },
    );

    test('GivenSecureStorageThatCanBeNeitherReadNorReset_WhenRestoredAndThen'
        'SignedIn_ThenTheSessionHoldsForThisRun (UC-11 AF-04)', () async {
      final store = SecureTokenStore(_UnusableStorage());
      final container = containerWith(
        tokenStore: store,
        repository: FakeSessionRepository(const Success(VerifiedProfile())),
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(store.usable, isFalse);

      final token = tokenWith(_ownerToken);
      await container
          .read(sessionProvider.notifier)
          .grant(
            token: token,
            session: const SignedIn(
              role: Role.accountOwner,
              mode: AppMode.connected,
              subjectReference: 'subject-1',
            ),
          );

      expect(container.read(sessionProvider), isA<SignedIn>());
      expect(await store.read(), token);
    });

    test('Given a stored token naming an unrecognized role '
        'When the session is restored '
        'Then it is discarded without asking the API (UC-11 AF-05)', () async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith({'id': 's', 'role': 99}));
      final repository = FakeSessionRepository(
        const Success(VerifiedProfile()),
      );
      final container = containerWith(
        tokenStore: store,
        repository: repository,
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(await store.read(), isNull);
      expect(repository.calls, 0);
    });

    test('Given a malformed stored token '
        'When the session is restored '
        'Then it is discarded without asking the API', () async {
      final store = InMemoryTokenStore();
      await store.write('not-a-token');
      final repository = FakeSessionRepository(
        const Success(VerifiedProfile()),
      );
      final container = containerWith(
        tokenStore: store,
        repository: repository,
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(container.read(sessionProvider), isA<SignedOut>());
      expect(await store.read(), isNull);
      expect(repository.calls, 0);
    });

    test('Given a restore that failed as unreachable '
        'When it is retried and the instance answers '
        'Then the session is admitted', () async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith(_ownerToken));
      var attempt = 0;
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            const AppConfig(
              apiBaseUrl: 'https://fortuna.example',
              googleClientId: '',
              transport: Transport.http,
              databasePath: '',
            ),
          ),
          tokenStoreProvider.overrideWithValue(store),
          sessionRepositoryProvider.overrideWithValue(
            _SwitchingRepository(() {
              attempt++;
              return attempt == 1
                  ? const Failure<VerifiedProfile>(
                      message: 'unreachable',
                      kind: FailureKind.unreachable,
                    )
                  : const Success(VerifiedProfile());
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(sessionRestoreProvider.notifier).restore();
      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreFailed>(),
      );

      await container.read(sessionRestoreProvider.notifier).restore();

      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      expect(container.read(sessionProvider), isA<SignedIn>());
    });
  });

  group('SessionRestoreController in a copy', () {
    const unreachable = Failure<VerifiedProfile>(
      message: 'The instance could not be reached.',
      kind: FailureKind.unreachable,
    );

    Future<(ProviderContainer, InMemoryTokenStore, FakeSessionRepository)>
    restored(Result<VerifiedProfile> answer, {String? token}) async {
      final store = InMemoryTokenStore();
      if (token != null) await store.write(token);
      final repository = FakeSessionRepository(answer);
      final container = containerWith(
        tokenStore: store,
        repository: repository,
        copy: true,
      );
      await container.read(sessionRestoreProvider.notifier).restore();
      return (container, store, repository);
    }

    test('GivenCopyAndUnreachableApi_WhenRestored_ThenSignedInUnverifiedAs'
        'CopySubject (FR-SY-06, UC-57 AF-01)', () async {
      final (container, store, _) = await restored(
        unreachable,
        token: tokenWith(_ownerToken),
      );

      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
      final session = container.read(sessionProvider) as SignedIn;
      expect(session.server, ServerSession.unverified);
      expect(session.subjectReference, 'subject-1');
      expect(await store.read(), isNotNull);
    });

    test(
      'GivenCopyAndServerError_WhenRestored_ThenSignedInUnverified (FR-SY-06)',
      () async {
        final (container, _, _) = await restored(
          const Failure(message: 'Oops', kind: FailureKind.serverError),
          token: tokenWith(_ownerToken),
        );

        expect(
          (container.read(sessionProvider) as SignedIn).server,
          ServerSession.unverified,
        );
      },
    );

    test('GivenCopyAndTokenOfAnotherSubject_WhenServerAccepts_ThenCopySession'
        'EndedAsNoToken (FR-SY-06, UC-57 AF-01)', () async {
      for (final answer in [const Success(VerifiedProfile()), unreachable]) {
        final (container, store, _) = await restored(
          answer,
          token: tokenWith({'id': 'someone-else', 'role': 3}),
        );

        final session = container.read(sessionProvider) as SignedIn;
        expect(session.server, ServerSession.ended);
        expect(session.subjectReference, 'subject-1');
        expect(session.role, Role.accountOwner);
        expect(
          container.read(sessionRestoreProvider),
          isA<SessionRestoreComplete>(),
        );
        // Not the copy's token to use: left in the store it would carry
        // the copy owner's server-bound requests as someone else.
        expect(await store.read(), isNull);
      }
    });

    test('GivenCopyAndTokenOfAnotherSubject_WhenRestored_ThenServerRequest'
        'CarriesNoAuthorization (FR-SY-06, UC-57 AF-01)', () async {
      final (container, _, _) = await restored(
        const Success(VerifiedProfile()),
        token: tokenWith({'id': 'someone-else', 'role': 3}),
      );
      final stub = ApiStub.data({'id': 'x'});
      container.read(serverDioProvider).httpClientAdapter = stub;

      await container.read(serverDioProvider).get<Object?>('/api/me');

      expect(stub.request.headers['Authorization'], isNull);
    });

    test('GivenCopyAndNoToken_WhenRestored_ThenSignedInEndedAsCopySubject (FR-SY-06)', () async {
      final (container, _, repository) = await restored(unreachable);

      final session = container.read(sessionProvider) as SignedIn;
      expect(session.server, ServerSession.ended);
      expect(session.subjectReference, 'subject-1');
      expect(session.role, Role.accountOwner);
      expect(repository.calls, 0);
      expect(
        container.read(sessionRestoreProvider),
        isA<SessionRestoreComplete>(),
      );
    });

    test(
      'GivenCopyAndRejectedToken_WhenRestored_ThenEndedTokenCleared (FR-SY-07)',
      () async {
        for (final kind in [
          FailureKind.unauthenticated,
          FailureKind.forbidden,
        ]) {
          final (container, store, _) = await restored(
            Failure(message: 'No.', kind: kind),
            token: tokenWith(_ownerToken),
          );

          final session = container.read(sessionProvider) as SignedIn;
          expect(session.server, ServerSession.ended);
          expect(await store.read(), isNull);
        }
      },
    );

    test(
      'GivenCopyAndAcceptedToken_WhenRestored_ThenVerified (FR-SY-06)',
      () async {
        final (container, _, _) = await restored(
          const Success(VerifiedProfile()),
          token: tokenWith(_ownerToken),
        );

        expect(
          (container.read(sessionProvider) as SignedIn).server,
          ServerSession.verified,
        );
      },
    );

    Future<ProviderContainer> unverifiedWith(
      FakeSessionRepository repository,
    ) async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith(_ownerToken));
      final container = containerWith(
        tokenStore: store,
        repository: repository,
        copy: true,
      );
      await container
          .read(sessionProvider.notifier)
          .grant(
            token: tokenWith(_ownerToken),
            session: const SignedIn(
              role: Role.accountOwner,
              mode: AppMode.connected,
              subjectReference: 'subject-1',
              server: ServerSession.unverified,
            ),
          );
      return container;
    }

    test(
      'GivenUnverified_WhenReverifiedAndAccepted_ThenVerified (FR-SY-06)',
      () async {
        final container = await unverifiedWith(
          FakeSessionRepository(const Success(VerifiedProfile())),
        );

        await container.read(sessionRestoreProvider.notifier).reverify();

        expect(
          (container.read(sessionProvider) as SignedIn).server,
          ServerSession.verified,
        );
      },
    );

    test(
      'GivenUnverified_WhenReverifiedAndRejected_ThenEnded (FR-SY-07)',
      () async {
        final container = await unverifiedWith(
          FakeSessionRepository(
            const Failure(message: 'No.', kind: FailureKind.unauthenticated),
          ),
        );

        await container.read(sessionRestoreProvider.notifier).reverify();

        expect(
          (container.read(sessionProvider) as SignedIn).server,
          ServerSession.ended,
        );
        expect(await container.read(tokenStoreProvider).read(), isNull);
      },
    );

    test('GivenUnverified_WhenReverifiedAndStillUnreachable_ThenUnverified (FR-SY-06)', () async {
      final container = await unverifiedWith(
        FakeSessionRepository(unreachable),
      );

      await container.read(sessionRestoreProvider.notifier).reverify();

      expect(
        (container.read(sessionProvider) as SignedIn).server,
        ServerSession.unverified,
      );
    });

    /// An unverified copy session whose copy was then discarded, its key
    /// lost (A69): the marker is gone and no ending was ever set.
    Future<ProviderContainer> discardedWith(
      FakeSessionRepository repository,
    ) async {
      final store = InMemoryTokenStore();
      await store.write(tokenWith(_ownerToken));
      final container = ProviderContainer(
        overrides: [
          instanceConfigProvider.overrideWith(CopyInstance.new),
          preferencesStoreProvider.overrideWithValue(
            InMemoryPreferencesStore(),
          ),
          tokenStoreProvider.overrideWithValue(store),
          sessionRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(sessionProvider.notifier)
          .grant(
            token: tokenWith(_ownerToken),
            session: const SignedIn(
              role: Role.accountOwner,
              mode: AppMode.connected,
              subjectReference: 'subject-1',
              server: ServerSession.unverified,
            ),
          );
      await container.read(instanceConfigProvider.notifier).leaveLocalCopy();
      return container;
    }

    test('GivenCopyDiscardedForLostKey_WhenReverifiedAndAccepted_ThenSigned'
        'InVerified (A74)', () async {
      final container = await discardedWith(
        FakeSessionRepository(const Success(VerifiedProfile())),
      );

      await container.read(sessionRestoreProvider.notifier).reverify();

      final session = container.read(sessionProvider);
      expect(session, isA<SignedIn>(), reason: 'the server accepted it');
      expect((session as SignedIn).server, ServerSession.verified);
    });

    test('GivenCopyDiscardedForLostKey_WhenReverifiedAndRefused_ThenSigned'
        'OutWithAReason (A74)', () async {
      final container = await discardedWith(
        FakeSessionRepository(
          const Failure(message: 'No.', kind: FailureKind.unauthenticated),
        ),
      );

      await container.read(sessionRestoreProvider.notifier).reverify();

      final session = container.read(sessionProvider);
      expect(session, isA<SignedOut>(), reason: 'no copy to stay open on');
      expect((session as SignedOut).reason, isNotNull);
      expect(await container.read(tokenStoreProvider).read(), isNull);
    });

    test(
      'GivenVerified_WhenReverified_ThenTheServerIsNotAsked (FR-SY-06)',
      () async {
        final repository = FakeSessionRepository(
          const Success(VerifiedProfile()),
        );
        final container = await unverifiedWith(repository);
        await container
            .read(sessionProvider.notifier)
            .grant(
              token: 't',
              session: const SignedIn(
                role: Role.accountOwner,
                mode: AppMode.connected,
                subjectReference: 'subject-1',
              ),
            );

        await container.read(sessionRestoreProvider.notifier).reverify();

        expect(repository.calls, 0);
      },
    );
  });
}

class _SwitchingRepository implements SessionRepository {
  _SwitchingRepository(this._next);

  final Result<VerifiedProfile> Function() _next;

  @override
  Future<Result<VerifiedProfile>> verifyCurrentToken() async => _next();
}
