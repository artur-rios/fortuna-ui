import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/route_guard.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';

import '../support/copy_instance.dart';

const _configured = InstanceConfig(
  address: 'https://fortuna.example',
  mode: AppMode.connected,
  coreLibrary: CoreLibraryAvailability.absent,
);

const _unconfigured = InstanceConfig(
  address: '',
  mode: AppMode.connected,
  coreLibrary: CoreLibraryAvailability.absent,
);

const _owner = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.connected,
  subjectReference: 'subject-1',
);

const _admin = SignedIn(
  role: Role.instanceAdministrator,
  mode: AppMode.connected,
  subjectReference: 'subject-2',
);

final _pending = ChallengePending(
  challengeToken: 'challenge',
  methods: const ['app'],
  expiresAt: DateTime.now().add(const Duration(minutes: 5)),
);

String? redirect({
  required InstanceConfig instance,
  required SessionState session,
  required String location,
  String? destination,
}) => resolveRedirect(
  instance: instance,
  session: session,
  location: location,
  destination: destination,
);

void main() {
  group('resolveRedirect', () {
    test('Given no instance is configured '
        'When any route is requested '
        'Then setup comes before even sign-in (UC-01)', () {
      for (final location in [Routes.home, Routes.signIn, Routes.admin]) {
        expect(
          redirect(
            instance: _unconfigured,
            session: const SignedOut(),
            location: location,
          ),
          Routes.setup,
          reason: '$location should redirect to setup',
        );
      }
    });

    test('Given no instance is configured '
        'When setup itself is requested '
        'Then it is admitted, so the redirect cannot loop', () {
      expect(
        redirect(
          instance: _unconfigured,
          session: const SignedOut(),
          location: Routes.setup,
        ),
        isNull,
      );
    });

    test(
      'Given no session '
      'When an authenticated route is requested '
      'Then it redirects to sign-in carrying the destination (UC-46 AF-02)',
      () {
        final target = redirect(
          instance: _configured,
          session: const SignedOut(),
          location: '/transactions',
        );

        expect(target, isNotNull);
        final uri = Uri.parse(target!);
        expect(uri.path, Routes.signIn);
        expect(
          uri.queryParameters[Routes.destinationParameter],
          '/transactions',
        );
      },
    );

    test('Given a remembered destination the role may reach '
        'When the user arrives at sign-in with a session '
        'Then they are sent there rather than to their home (UC-46 AF-02)', () {
      expect(
        redirect(
          instance: _configured,
          session: _owner,
          location: Routes.signIn,
          destination: Routes.settings,
        ),
        Routes.settings,
      );
    });

    test('Given a remembered destination the role may NOT reach '
        'When the user arrives at sign-in with a session '
        'Then it is refused and they go to their own home', () {
      // The remembered destination is a suggestion, not an instruction: an
      // owner who was sent away from /admin must not be delivered there by
      // having the guard trust its own query string.
      expect(
        redirect(
          instance: _configured,
          session: _owner,
          location: Routes.signIn,
          destination: Routes.admin,
        ),
        Routes.home,
      );
    });

    test('Given no remembered destination '
        'When the user arrives at sign-in with a session '
        'Then they go to their own home', () {
      expect(
        redirect(
          instance: _configured,
          session: _owner,
          location: Routes.signIn,
        ),
        Routes.home,
      );
    });

    test('Given a remembered destination that is sign-in itself '
        'When the user arrives with a session '
        'Then it does not loop', () {
      expect(
        redirect(
          instance: _configured,
          session: _owner,
          location: Routes.signIn,
          destination: Routes.signIn,
        ),
        Routes.home,
      );
    });

    test('Given settings '
        'When either role requests it '
        'Then both are admitted — presentation is not financial data', () {
      for (final session in [_owner, _admin]) {
        expect(
          redirect(
            instance: _configured,
            session: session,
            location: Routes.settings,
          ),
          isNull,
        );
      }
    });

    test(
      'Given a two-factor challenge is outstanding '
      'When an authenticated route is requested '
      'Then it is treated as having no session: the challenge is answered '
      'first, and the route remembered (UC-46 AF-03, BR-19, UC-04 AF-04)',
      () {
        final target = redirect(
          instance: _configured,
          session: _pending,
          location: Routes.home,
        );

        final uri = Uri.parse(target!);
        expect(uri.path, Routes.twoFactor);
        expect(uri.queryParameters[Routes.destinationParameter], Routes.home);
      },
    );

    test(
      'Given an account owner '
      'When the administrative area is requested '
      'Then they are redirected to their own home (UC-46 AF-01, FR-AD-05)',
      () {
        expect(
          redirect(
            instance: _configured,
            session: _owner,
            location: Routes.admin,
          ),
          Routes.home,
        );
      },
    );

    test(
      'Given an account owner '
      'When a route nested under the administrative area is requested '
      'Then it is refused too — the prefix is guarded, not just the root',
      () {
        expect(
          redirect(
            instance: _configured,
            session: _owner,
            location: '${Routes.admin}/instances/1',
          ),
          Routes.home,
        );
      },
    );

    test('Given an instance administrator '
        'When a financial route is requested '
        'Then they are kept out of it entirely (FR-AD-03)', () {
      expect(
        redirect(instance: _configured, session: _admin, location: Routes.home),
        Routes.admin,
      );
    });

    test('Given an instance administrator '
        'When the administrative area is requested '
        'Then it is admitted', () {
      expect(
        redirect(
          instance: _configured,
          session: _admin,
          location: Routes.admin,
        ),
        isNull,
      );
    });

    test(
      'Given a signed-in user '
      'When an anonymous route is requested '
      'Then they are sent to their own home rather than shown sign-in again',
      () {
        for (final location in Routes.anonymous) {
          expect(
            redirect(
              instance: _configured,
              session: _owner,
              location: location,
            ),
            Routes.home,
          );
          expect(
            redirect(
              instance: _configured,
              session: _admin,
              location: location,
            ),
            Routes.admin,
          );
        }
      },
    );

    test('Given an account owner '
        'When their own home is requested '
        'Then it is admitted', () {
      expect(
        redirect(instance: _configured, session: _owner, location: Routes.home),
        isNull,
      );
    });

    test('Given local mode and no session '
        'When setup is requested '
        'Then it is admitted, so the user can choose a server', () {
      const local = InstanceConfig(
        address: '',
        mode: AppMode.local,
        coreLibrary: CoreLibraryAvailability.available,
      );

      expect(
        redirect(
          instance: local,
          session: const SignedOut(),
          location: Routes.setup,
        ),
        isNull,
      );
    });

    test('Given local mode with no address '
        'When a route is requested '
        'Then the instance counts as resolved and setup is not forced', () {
      const offline = InstanceConfig(
        address: '',
        mode: AppMode.local,
        coreLibrary: CoreLibraryAvailability.available,
      );

      expect(
        redirect(
          instance: offline,
          session: const SignedOut(),
          location: Routes.localSignIn,
        ),
        isNull,
      );
    });

    test('Given no session '
        'When sign-up is requested '
        'Then it is admitted (UC-47)', () {
      expect(
        redirect(
          instance: _configured,
          session: const SignedOut(),
          location: Routes.signUp,
        ),
        isNull,
      );
    });

    test('Given a signed-in owner '
        'When sign-up is requested '
        'Then they are sent home rather than shown the form', () {
      expect(
        redirect(
          instance: _configured,
          session: _owner,
          location: Routes.signUp,
        ),
        Routes.home,
      );
    });
  });

  group('homeFor', () {
    test('Given each role '
        'When its home is resolved '
        'Then an administrator never lands in the financial application', () {
      expect(homeFor(Role.accountOwner), Routes.home);
      expect(homeFor(Role.instanceAdministrator), Routes.admin);
    });
  });

  group('Local-account and two-factor routes (#110)', () {
    const offline = InstanceConfig(
      address: '',
      mode: AppMode.local,
      coreLibrary: CoreLibraryAvailability.available,
    );
    const localOwner = SignedIn(
      role: Role.accountOwner,
      mode: AppMode.local,
      subjectReference: 'local-1',
    );

    test('Given local mode and no session '
        'When the local-account screens are requested '
        'Then they are admitted (UC-06 … UC-08)', () {
      for (final location in Routes.localAccount) {
        expect(
          redirect(
            instance: offline,
            session: const SignedOut(),
            location: location,
          ),
          isNull,
          reason: location,
        );
      }
    });

    test('Given a connected instance '
        'When a local-account screen is requested '
        'Then it is refused: a local account belongs to offline mode', () {
      for (final location in Routes.localAccount) {
        expect(
          redirect(
            instance: _configured,
            session: const SignedOut(),
            location: location,
          ),
          Routes.signIn,
          reason: location,
        );
        expect(
          redirect(instance: _configured, session: _owner, location: location),
          Routes.home,
          reason: location,
        );
      }
    });

    test('Given recovery has just signed the user in '
        'When the recovery screen is evaluated again '
        'Then it stays, so the new codes can be shown (UC-08)', () {
      expect(
        redirect(
          instance: offline,
          session: localOwner,
          location: Routes.localRecovery,
        ),
        isNull,
      );
    });

    test('Given a signed-in user offline '
        'When account creation is requested '
        'Then they are sent home: there is nothing to create', () {
      expect(
        redirect(
          instance: offline,
          session: localOwner,
          location: Routes.createLocalAccount,
        ),
        Routes.home,
      );
    });

    test(
      'Given local mode and no session '
      'When a protected screen or the connected sign-in is requested '
      'Then the local sign-in opens, remembering the destination (FR-CF-07)',
      () {
        expect(
          redirect(
            instance: offline,
            session: const SignedOut(),
            location: Routes.budgets,
          ),
          '${Routes.localSignIn}?from=%2Fbudgets',
        );
        expect(
          redirect(
            instance: offline,
            session: const SignedOut(),
            location: Routes.signIn,
            destination: Routes.budgets,
          ),
          '${Routes.localSignIn}?from=%2Fbudgets',
        );
        expect(
          redirect(
            instance: offline,
            session: const SignedOut(),
            location: Routes.signIn,
          ),
          Routes.localSignIn,
        );
      },
    );

    test('Given a local sign-in carrying a destination '
        'When the user is signed in '
        'Then they go where they were going', () {
      expect(
        redirect(
          instance: offline,
          session: localOwner,
          location: Routes.localSignIn,
          destination: Routes.budgets,
        ),
        Routes.budgets,
      );
    });

    test('Given a connected instance '
        'When the owner asks for two-factor settings '
        'Then they are admitted, and an administrator is not (UC-10)', () {
      expect(
        redirect(
          instance: _configured,
          session: _owner,
          location: Routes.twoFactorSettings,
        ),
        isNull,
      );
      expect(
        redirect(
          instance: _configured,
          session: _admin,
          location: Routes.twoFactorSettings,
        ),
        Routes.admin,
      );
    });

    test(
      'Given local mode '
      'When two-factor settings are requested '
      'Then settings opens instead: a local account has no second factor',
      () {
        expect(
          redirect(
            instance: offline,
            session: localOwner,
            location: Routes.twoFactorSettings,
          ),
          Routes.settings,
        );
      },
    );

    test('Given no session '
        'When two-factor settings are requested '
        'Then sign-in comes first', () {
      expect(
        redirect(
          instance: _configured,
          session: const SignedOut(),
          location: Routes.twoFactorSettings,
        ),
        startsWith(Routes.signIn),
      );
    });
  });
  group('UC-04 two-factor challenge', () {
    test('Given a sign-in answered with a challenge '
        'When the sign-in route is shown '
        'Then the challenge screen takes over, destination and all', () {
      expect(
        redirect(
          instance: _configured,
          session: _pending,
          location: Routes.signIn,
        ),
        Routes.twoFactor,
      );
      expect(
        redirect(
          instance: _configured,
          session: _pending,
          location: Routes.signIn,
          destination: Routes.transactions,
        ),
        '${Routes.twoFactor}?${Routes.destinationParameter}=%2Ftransactions',
      );
    });

    test('Given a challenge is outstanding '
        'When the challenge screen or another anonymous route is requested '
        'Then it is admitted: navigating away is being signed out (AF-04)', () {
      for (final location in [Routes.twoFactor, Routes.signUp]) {
        expect(
          redirect(
            instance: _configured,
            session: _pending,
            location: location,
          ),
          isNull,
          reason: location,
        );
      }
    });

    test('Given no challenge is held '
        'When the challenge screen is requested '
        'Then sign-in starts over, as nothing could be answered (AF-03)', () {
      expect(
        redirect(
          instance: _configured,
          session: const SignedOut(),
          location: Routes.twoFactor,
        ),
        Routes.signIn,
      );
      expect(
        redirect(
          instance: _configured,
          session: const SignedOut(),
          location: Routes.twoFactor,
          destination: Routes.transactions,
        ),
        '${Routes.signIn}?${Routes.destinationParameter}=%2Ftransactions',
      );
    });

    test('Given the challenge was answered '
        'When the challenge screen re-evaluates '
        'Then the remembered destination is where the user lands (main flow '
        'step 5)', () {
      expect(
        redirect(
          instance: _configured,
          session: _owner,
          location: Routes.twoFactor,
          destination: Routes.transactions,
        ),
        Routes.transactions,
      );
    });

    group('billing routes', () {
      test('Given a signed-out visitor '
          'When Plans is opened '
          'Then it is admitted', () {
        expect(
          redirect(
            instance: _configured,
            session: const SignedOut(),
            location: Routes.plans,
          ),
          isNull,
        );
      });

      test('Given a signed-in owner '
          'When Plans is opened '
          'Then it is admitted and not sent home', () {
        expect(
          redirect(
            instance: _configured,
            session: _owner,
            location: Routes.plans,
          ),
          isNull,
        );
      });

      test('Given no instance is resolved '
          'When Plans is opened '
          'Then setup comes first', () {
        expect(
          redirect(
            instance: _unconfigured,
            session: const SignedOut(),
            location: Routes.plans,
          ),
          Routes.setup,
        );
      });

      test('Given no instance is resolved '
          'When a return page is opened '
          'Then it is admitted', () {
        for (final location in [
          Routes.billingSubscribed,
          Routes.billingCheckoutClosed,
          Routes.billingDone,
        ]) {
          expect(
            redirect(
              instance: _unconfigured,
              session: const SignedOut(),
              location: location,
            ),
            isNull,
            reason: location,
          );
        }
      });

      test('Given an administrator '
          'When Settings billing is opened '
          'Then they are sent home', () {
        expect(
          redirect(
            instance: _configured,
            session: _admin,
            location: Routes.settingsBilling,
          ),
          Routes.admin,
        );
      });

      test('GivenAdministrator_WhenDeviceOpened_ThenSentHome (FR-SY-01, '
          'FR-AD-03)', () {
        for (final location in [
          Routes.settingsDevice,
          Routes.settingsDeviceConflicts,
        ]) {
          expect(
            redirect(
              instance: _configured,
              session: _admin,
              location: location,
            ),
            Routes.admin,
            reason: location,
          );
        }
      });

      test('GivenOwner_WhenDeviceOpened_ThenAdmitted (UC-55)', () {
        expect(
          redirect(
            instance: _configured,
            session: _owner,
            location: Routes.settingsDevice,
          ),
          isNull,
        );
      });

      test('Given an owner '
          'When Settings billing is opened '
          'Then it is admitted', () {
        expect(
          redirect(
            instance: _configured,
            session: _owner,
            location: Routes.settingsBilling,
          ),
          isNull,
        );
      });

      test('Given an owner '
          'When the administrators Users page is opened '
          'Then they are sent home', () {
        expect(
          redirect(
            instance: _configured,
            session: _owner,
            location: Routes.adminUsers,
          ),
          Routes.home,
        );
      });

      test('Given an administrator '
          'When the Users page is opened '
          'Then it is admitted', () {
        expect(
          redirect(
            instance: _configured,
            session: _admin,
            location: Routes.adminUsers,
          ),
          isNull,
        );
      });
    });
  });

  group('resolveRedirect with a server session that is not verified', () {
    SignedIn owner(ServerSession server) => SignedIn(
      role: Role.accountOwner,
      mode: AppMode.connected,
      subjectReference: 'subject-1',
      server: server,
    );

    test('GivenEndedServerSession_WhenSignInOpened_ThenAdmitted '
        '(FR-SE-18/19)', () {
      for (final server in [ServerSession.ended, ServerSession.unverified]) {
        expect(
          redirect(
            instance: _configured,
            session: owner(server),
            location: Routes.signIn,
          ),
          isNull,
          reason: '$server',
        );
      }
    });

    test('GivenEndedServerSession_WhenTwoFactorOpenedWithoutChallenge_'
        'ThenSentToSignIn (FR-SE-18/19)', () {
      for (final server in [ServerSession.ended, ServerSession.unverified]) {
        expect(
          redirect(
            instance: _configured,
            session: owner(server),
            location: Routes.twoFactor,
          ),
          Routes.signIn,
          reason: '$server',
        );
      }
    });

    test('GivenCopy_WhenChallengeAbandonedTwice_ThenRouterLandsOnSignIn'
        ' (FR-SE-18/19)', () async {
      final container = ProviderContainer(
        overrides: [
          instanceConfigProvider.overrideWith(CopyInstance.new),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        ],
      );
      addTearDown(container.dispose);
      final session = container.read(sessionProvider.notifier);
      await session.openCopySession(owner(ServerSession.ended));
      session.beginAuthentication();
      session.challenge(_pending);
      session.challengeAbandoned();

      String? where() => redirect(
        instance: _configured,
        session: container.read(sessionProvider),
        location: Routes.twoFactor,
      );

      expect(where(), Routes.signIn);
      session.challengeAbandoned();
      expect(container.read(sessionProvider), isA<SignedIn>());
      expect(where(), Routes.signIn);
    });

    test('GivenVerified_WhenSignInOpened_ThenSentHome (FR-SE-18/19)', () {
      expect(
        redirect(
          instance: _configured,
          session: owner(ServerSession.verified),
          location: Routes.signIn,
        ),
        Routes.home,
      );
    });

    test('GivenEndedServerSession_WhenAProtectedRouteOpened_ThenAdmitted (FR-SE-18/19)', () {
      expect(
        redirect(
          instance: _configured,
          session: owner(ServerSession.ended),
          location: Routes.home,
        ),
        isNull,
      );
    });
  });
}
