import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/format/supported_locales.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/auth/data/credentials_repository.dart';
import 'package:fortuna_ui/features/auth/data/google_identity.dart';
import 'package:fortuna_ui/features/auth/data/registration_repository.dart';
import 'package:fortuna_ui/features/auth/state/sign_in_controller.dart';
import 'package:fortuna_ui/features/auth/state/sign_up_controller.dart';
import 'package:fortuna_ui/features/auth/ui/sign_up_screen.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'google_sign_in_test.dart' show FakeGoogle;
import 'sign_in_controller_test.dart' show FakeCredentials, tokenFor;
import 'sign_up_controller_test.dart'
    show FakeRegistration, checkYourEmail, codeRefused, inMode, validUntil;

Future<void> pumpSignUp(
  WidgetTester tester, {
  required RegistrationRepository registration,
  GoogleIdentityService? google,
  FakeCredentials? credentials,
  VoidCallback? onSignIn,
  String? initialInvitationCode,
  VoidCallback? onInvitationCodeTaken,
  List<Override> overrides = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...overrides,
        appConfigProvider.overrideWithValue(
          AppConfig(
            apiBaseUrl: 'https://fortuna.example',
            googleClientId: google == null ? '' : 'client-id',
            transport: Transport.http,
            databasePath: '',
          ),
        ),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        coreLibraryProbeProvider.overrideWithValue(
          const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
        ),
        tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
        registrationRepositoryProvider.overrideWithValue(registration),
        credentialsRepositoryProvider.overrideWithValue(
          credentials ??
              FakeCredentials(
                (_, _) => Success(
                  SignInGranted(token: tokenFor(), emailVerified: true),
                ),
              ),
        ),
        if (google != null)
          googleIdentityServiceProvider.overrideWithValue(google),
      ],
      child: MaterialApp(
        home: SignUpScreen(
          onSignIn: onSignIn,
          initialInvitationCode: initialInvitationCode,
          onInvitationCodeTaken: onInvitationCodeTaken,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> fillForm(
  WidgetTester tester, {
  String name = 'New Person',
  String email = 'new@example.com',
  String password = 'a-long-secret',
}) async {
  await tester.enterText(find.byKey(const Key('signUp.name')), name);
  await tester.enterText(find.byKey(const Key('signUp.email')), email);
  await tester.enterText(find.byKey(const Key('signUp.password')), password);
}

void main() {
  sharedStateTests();
  invitationTests();

  group('SignUpScreen', () {
    testWidgets('Given the screen is shown '
        'When it settles '
        'Then the three fields and the submit action are offered, and no Google '
        'option where none is configured', (tester) async {
      await pumpSignUp(tester, registration: FakeRegistration());

      expect(find.byKey(const Key('signUp.name')), findsOneWidget);
      expect(find.byKey(const Key('signUp.email')), findsOneWidget);
      expect(find.byKey(const Key('signUp.password')), findsOneWidget);
      expect(find.byKey(const Key('signUp.submit')), findsOneWidget);
      expect(find.byKey(const Key('signUp.google')), findsNothing);
    });

    testWidgets('Given the password field '
        'When the screen is shown '
        'Then it is obscured until the user asks otherwise', (tester) async {
      await pumpSignUp(tester, registration: FakeRegistration());

      TextField password() =>
          tester.widget<TextField>(find.byKey(const Key('signUp.password')));

      expect(password().obscureText, isTrue);
      await tester.tap(find.byKey(const Key('signUp.reveal')));
      await tester.pumpAndSettle();
      expect(password().obscureText, isFalse);
    });

    testWidgets(
      'Given a short password '
      'When it is submitted '
      'Then the reason is shown under the password field and nothing is sent',
      (tester) async {
        final registration = FakeRegistration();
        await pumpSignUp(tester, registration: registration);

        await fillForm(tester, password: '1234567');
        await tester.tap(find.byKey(const Key('signUp.submit')));
        await tester.pumpAndSettle();

        final field = tester.widget<TextField>(
          find.byKey(const Key('signUp.password')),
        );
        expect(field.decoration!.errorText, contains('at least 8'));
        expect(registration.submitted, isEmpty);
      },
    );

    testWidgets(
      'Given the API accepts '
      'When the form is submitted '
      'Then the form is replaced by the API message and a way back to sign in',
      (tester) async {
        var backToSignIn = 0;
        await pumpSignUp(
          tester,
          registration: FakeRegistration(() => const Success(checkYourEmail)),
          onSignIn: () => backToSignIn++,
        );

        await fillForm(tester);
        await tester.tap(find.byKey(const Key('signUp.submit')));
        await tester.pumpAndSettle();

        expect(find.text('Check your email.'), findsOneWidget);
        expect(find.byKey(const Key('signUp.name')), findsNothing);
        await tester.tap(find.byKey(const Key('signUp.done')));
        expect(backToSignIn, 1);
      },
    );

    testWidgets('Given a closed instance '
        'When it answers '
        'Then its reason is shown and no retry is offered', (tester) async {
      await pumpSignUp(
        tester,
        registration: FakeRegistration(
          () => const Failure(
            message: 'This instance is not accepting new accounts.',
            kind: FailureKind.forbidden,
          ),
        ),
      );

      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();

      expect(
        find.text('This instance is not accepting new accounts.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('signUp.retry')), findsNothing);
    });

    testWidgets('Given Heimdall is down '
        'When it answers '
        'Then a retry is offered and resubmits', (tester) async {
      final registration = FakeRegistration(
        () => const Failure(
          message: 'The identity service is temporarily unavailable.',
          kind: FailureKind.serverError,
        ),
      );
      await pumpSignUp(tester, registration: registration);

      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('signUp.retry')));
      await tester.pumpAndSettle();

      expect(registration.submitted, hasLength(2));
    });

    testWidgets('Given a request in flight '
        'When submit is tapped again '
        'Then only one request is sent', (tester) async {
      final pending = Completer<Result<SignUpAnswer>>();
      final registration = _PendingRegistration(pending.future);
      await pumpSignUp(tester, registration: registration);

      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pump();
      await tester.tap(
        find.byKey(const Key('signUp.submit')),
        warnIfMissed: false,
      );
      await tester.pump();

      expect(registration.calls, 1);
      pending.complete(const Success(checkYourEmail));
      await tester.pumpAndSettle();
    });

    testWidgets('Given the request was accepted '
        'When the form is shown again '
        'Then name, address and password are no longer in the fields', (
      tester,
    ) async {
      await pumpSignUp(tester, registration: FakeRegistration());
      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('signUp.done')), findsOneWidget);

      // The form is hidden while accepted; resetting brings the same fields
      // back.
      ProviderScope.containerOf(tester.element(find.byType(SignUpScreen)))
          .invalidate(signUpControllerProvider);
      await tester.pumpAndSettle();

      for (final key in ['name', 'email', 'password']) {
        final field = tester.widget<TextField>(find.byKey(Key('signUp.$key')));
        expect(field.controller!.text, isEmpty, reason: key);
      }
    });

    testWidgets('Given the fields hold what was typed '
        'When the screen is replaced '
        'Then they are cleared', (tester) async {
      await pumpSignUp(tester, registration: FakeRegistration());
      await fillForm(tester);
      final controllers = [
        for (final key in ['name', 'email', 'password'])
          tester.widget<TextField>(find.byKey(Key('signUp.$key'))).controller!,
      ];
      expect(controllers.map((c) => c.text), everyElement(isNotEmpty));

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(controllers.map((c) => c.text), everyElement(isEmpty));
    });

    testWidgets('Given Google is configured '
        'When "Continue with Google" is tapped '
        'Then the existing Google exchange runs', (tester) async {
      final google = FakeGoogle(const GoogleIdentityObtained('id-token'));
      final credentials =
          FakeCredentials(
              (_, _) => Success(
                SignInGranted(token: tokenFor(), emailVerified: true),
              ),
            )
            ..googleAnswer = (_) =>
                Success(SignInGranted(token: tokenFor(), emailVerified: true));
      await pumpSignUp(
        tester,
        registration: FakeRegistration(),
        google: google,
        credentials: credentials,
      );

      await tester.tap(find.byKey(const Key('signUp.google')));
      await tester.pumpAndSettle();

      expect(google.attempts, 1);
      expect(credentials.exchangedIdTokens, ['id-token']);
    });

    testWidgets('Given "Already have an account?" '
        'When it is tapped '
        'Then the screen asks to go to sign in', (tester) async {
      var backToSignIn = 0;
      await pumpSignUp(
        tester,
        registration: FakeRegistration(),
        onSignIn: () => backToSignIn++,
      );

      await tester.tap(find.byKey(const Key('signUp.signIn')));

      expect(backToSignIn, 1);
    });
  });
}

/// The overrides a sign-up screen needs, for tests that keep one container
/// across several screens.
List<Override> _overridesFor({
  required RegistrationRepository registration,
  GoogleIdentityService? google,
  FakeCredentials? credentials,
}) => [
  appConfigProvider.overrideWithValue(
    AppConfig(
      apiBaseUrl: 'https://fortuna.example',
      googleClientId: google == null ? '' : 'client-id',
      transport: Transport.http,
      databasePath: '',
    ),
  ),
  preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
  coreLibraryProbeProvider.overrideWithValue(
    const FixedCoreLibraryProbe(CoreLibraryAvailability.absent),
  ),
  tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
  registrationRepositoryProvider.overrideWithValue(registration),
  credentialsRepositoryProvider.overrideWithValue(
    credentials ??
        FakeCredentials(
          (_, _) =>
              Success(SignInGranted(token: tokenFor(), emailVerified: true)),
        ),
  ),
  if (google != null) googleIdentityServiceProvider.overrideWithValue(google),
];

Future<void> pumpIn(
  WidgetTester tester,
  ProviderContainer container,
  Widget home,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: home),
    ),
  );
  await tester.pumpAndSettle();
}

void sharedStateTests() {
  group('SignUpScreen and the controllers it shares', () {
    testWidgets('Given a refused sign-in left in the sign-in controller '
        'When the sign-up screen is opened '
        'Then that sign-in error is not shown on it', (tester) async {
      const reason = 'Those credentials were not accepted.';
      final container = ProviderContainer(
        overrides: _overridesFor(
          registration: FakeRegistration(),
          credentials: FakeCredentials(
            (_, _) => const Failure(
              message: reason,
              kind: FailureKind.unauthenticated,
            ),
          ),
        ),
      );
      addTearDown(container.dispose);
      await container
          .read(signInControllerProvider.notifier)
          .submit(email: 'a@example.com', password: 'a-long-secret');
      expect(container.read(signInControllerProvider), isA<SignInRefused>());

      await pumpIn(tester, container, const SignUpScreen());

      expect(find.text(reason), findsNothing);
      expect(container.read(signInControllerProvider).message, isNull);
    });

    testWidgets('Given Google is configured and its exchange fails '
        'When the user goes back to sign in '
        'Then the failure is not carried over to the sign-in screen', (
      tester,
    ) async {
      const reason = 'Google is not available right now.';
      final container = ProviderContainer(
        overrides: _overridesFor(
          registration: FakeRegistration(),
          google: FakeGoogle(const GoogleIdentityUnavailable(reason)),
        ),
      );
      addTearDown(container.dispose);
      var backToSignIn = 0;
      await pumpIn(
        tester,
        container,
        SignUpScreen(onSignIn: () => backToSignIn++),
      );

      await tester.tap(find.byKey(const Key('signUp.google')));
      await tester.pumpAndSettle();
      expect(find.text(reason), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('signUp.signIn')));
      await tester.tap(find.byKey(const Key('signUp.signIn')));

      expect(backToSignIn, 1);
      expect(container.read(signInControllerProvider).message, isNull);
    });

    testWidgets('Given an accepted sign-up '
        'When the sign-up screen is opened again '
        'Then it shows the empty form, not the old acceptance', (tester) async {
      final container = ProviderContainer(
        overrides: _overridesFor(
          registration: FakeRegistration(() => const Success(checkYourEmail)),
        ),
      );
      addTearDown(container.dispose);
      await pumpIn(tester, container, SignUpScreen(onSignIn: () {}));
      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('signUp.done')), findsOneWidget);

      await pumpIn(tester, container, const SizedBox());
      await pumpIn(tester, container, SignUpScreen(onSignIn: () {}));

      expect(find.byKey(const Key('signUp.done')), findsNothing);
      expect(find.byKey(const Key('signUp.name')), findsOneWidget);
      expect(find.text('Check your email.'), findsNothing);
    });
  });
}

/// Holds its answer until the test releases it, counting calls meanwhile.
class _PendingRegistration implements RegistrationRepository {
  _PendingRegistration(this.answer);

  final Future<Result<SignUpAnswer>> answer;
  int calls = 0;

  @override
  Future<Result<SignUpAnswer>> register({
    required String name,
    required String email,
    required String password,
    String? invitationCode,
  }) {
    calls++;
    return answer;
  }

  @override
  Future<Result<SignUpMode>> registrationMode() async =>
      const Success(SignUpMode.openWithoutInvites);

  @override
  Future<Result<InvitationCodeCheck>> checkInvitationCode(String code) async =>
      const Success(InvitationCodeCheck(valid: true));
}

Finder _codeField() => find.byKey(const Key('signUp.invitationCode'));

TextField _code(WidgetTester tester) => tester.widget<TextField>(_codeField());

/// [text] shown under the code field, as its helper or its error.
Finder _underCode(String text) =>
    find.descendant(of: _codeField(), matching: find.text(text));

/// What the screen shows for the usual valid code, in [tester]'s locale.
String _validUntilText(WidgetTester tester) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(SignUpScreen)),
  );
  final tag = SupportedLocales.tagOf(
    container.read(preferencesProvider).locale,
  );
  return 'This code is valid until '
      '${DateFormat.yMMMd(tag).add_Hm().format(validUntil.toLocal())}.';
}

/// Leaves the code field for the name field, as a user moving on would.
Future<void> _leaveCodeField(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('signUp.name')));
  await tester.pumpAndSettle();
}

const _accountReady = SignUpAnswer(
  message: 'Your account is ready. You can sign in now.',
  accountCreated: true,
);

void invitationTests() {
  setUpAll(initializeDateFormatting);

  group('SignUpScreen by invitation (UC-48)', () {
    testWidgets('Given an invite-only instance '
        'When the screen settles '
        'Then the code field is offered as required, with its hint', (
      tester,
    ) async {
      await pumpSignUp(tester, registration: inMode(SignUpMode.inviteOnly));

      expect(_codeField(), findsOneWidget);
      expect(_code(tester).decoration!.labelText, 'Invitation code');
      expect(_underCode('Enter the code from your invitation.'), findsOne);
    });

    testWidgets('Given an invite-only instance and no code '
        'When the form is submitted '
        'Then the code field says so and nothing is sent (AF-02)', (
      tester,
    ) async {
      final registration = inMode(SignUpMode.inviteOnly);
      await pumpSignUp(tester, registration: registration);

      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();

      expect(
        _code(tester).decoration!.errorText,
        'Enter the code from your invitation.',
      );
      expect(registration.submitted, isEmpty);
    });

    for (final (mode, why) in [
      (SignUpMode.openWithInvites, 'open with invitations'),
      (SignUpMode.unknown, 'a mode this build does not know'),
    ]) {
      testWidgets('Given an instance $why '
          'When the screen settles '
          'Then the code field is offered as optional', (tester) async {
        await pumpSignUp(tester, registration: inMode(mode));

        expect(
          _code(tester).decoration!.labelText,
          'Invitation code (optional)',
        );
      });
    }

    testWidgets('Given the mode lookup fails '
        'When the screen settles '
        'Then the code field is offered as optional (AF-12)', (tester) async {
      final registration = FakeRegistration()
        ..modeAnswer = () => const Failure(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        );
      await pumpSignUp(tester, registration: registration);

      expect(_code(tester).decoration!.labelText, 'Invitation code (optional)');
      expect(find.text('The instance could not be reached.'), findsNothing);
    });

    for (final mode in [SignUpMode.openWithoutInvites, SignUpMode.closed]) {
      testWidgets('Given an instance in mode ${mode.name} '
          'When the screen settles '
          'Then no code field is offered (AF-10, AF-11)', (tester) async {
        await pumpSignUp(tester, registration: inMode(mode));

        expect(_codeField(), findsNothing);
        expect(find.byKey(const Key('signUp.name')), findsOneWidget);
      });
    }

    testWidgets('Given a code from the invitation link '
        'When the screen settles '
        'Then the code is in the field, checked once, and the result shown '
        'under it', (tester) async {
      final registration = inMode(SignUpMode.openWithInvites);
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );

      expect(_code(tester).controller!.text, 'ABCD-1234');
      expect(registration.checkedCodes, ['ABCD-1234']);
      expect(_underCode(_validUntilText(tester)), findsOneWidget);
    });

    testWidgets('Given a link code and an instance in British English '
        'When the code is valid '
        'Then its expiry is shown in that locale', (tester) async {
      await pumpSignUp(
        tester,
        registration: inMode(SignUpMode.openWithInvites),
        initialInvitationCode: 'ABCD-1234',
        overrides: [
          platformLocalesProvider.overrideWithValue([SupportedLocales.enGB]),
        ],
      );

      final expected =
          'This code is valid until '
          '${DateFormat.yMMMd('en_GB').add_Hm().format(validUntil.toLocal())}.';
      expect(_underCode(expected), findsOneWidget);
    });

    testWidgets('Given a link code the API says is not valid '
        'When the screen settles '
        'Then that is shown under the field and the form stays usable', (
      tester,
    ) async {
      final registration = inMode(SignUpMode.openWithInvites)
        ..checkAnswer = (_) => const Success(InvitationCodeCheck(valid: false));
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'USED-CODE',
      );

      expect(_underCode('This invitation code is not valid.'), findsOneWidget);
      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();
      expect(registration.submitted.single.invitationCode, 'USED-CODE');
    });

    testWidgets('Given a link code and a check that is rate-limited '
        'When the screen settles '
        "Then the API's message is shown under the field (AF-04)", (
      tester,
    ) async {
      const limited = 'Too many requests. Try again in a minute.';
      final registration = inMode(SignUpMode.openWithInvites)
        ..checkAnswer = (_) =>
            const Failure(message: limited, kind: FailureKind.serverError);
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );

      expect(_underCode(limited), findsOneWidget);
    });

    testWidgets('Given a link code and an instance that takes no code '
        'When the screen settles and the form is submitted '
        'Then the code is neither checked nor sent (AF-10)', (tester) async {
      final registration = inMode(SignUpMode.openWithoutInvites);
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );

      expect(_codeField(), findsNothing);
      expect(registration.checkedCodes, isEmpty);
      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();
      expect(registration.submitted.single.invitationCode, isNull);
    });

    testWidgets('Given a code from the link '
        'When the screen has taken it '
        'Then the route is told once, so the address can drop it', (
      tester,
    ) async {
      var taken = 0;
      await pumpSignUp(
        tester,
        registration: inMode(SignUpMode.openWithInvites),
        initialInvitationCode: 'ABCD-1234',
        onInvitationCodeTaken: () => taken++,
      );

      expect(taken, 1);
    });

    testWidgets('Given no code from the link '
        'When the screen settles '
        'Then the route is not told and nothing is checked', (tester) async {
      var taken = 0;
      final registration = inMode(SignUpMode.openWithInvites);
      await pumpSignUp(
        tester,
        registration: registration,
        onInvitationCodeTaken: () => taken++,
      );

      expect(taken, 0);
      expect(registration.checkedCodes, isEmpty);
      expect(registration.modeLookups, 1);
    });

    testWidgets('Given a pasted code '
        'When it is typed, and only then the field is left '
        'Then it is checked once on leaving, never per keystroke (AF-01)', (
      tester,
    ) async {
      final registration = inMode(SignUpMode.openWithInvites);
      await pumpSignUp(tester, registration: registration);

      await tester.enterText(_codeField(), 'AB');
      await tester.enterText(_codeField(), 'ABCD');
      await tester.enterText(_codeField(), ' ABCD-1234 ');
      await tester.pumpAndSettle();
      expect(registration.checkedCodes, isEmpty);

      await _leaveCodeField(tester);

      expect(registration.checkedCodes, ['ABCD-1234']);
      expect(_underCode(_validUntilText(tester)), findsOneWidget);
    });

    testWidgets('Given a link code already checked '
        'When the field is entered and left unchanged '
        'Then it is not checked again', (tester) async {
      final registration = inMode(SignUpMode.openWithInvites);
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );

      await tester.tap(_codeField());
      await tester.pumpAndSettle();
      await _leaveCodeField(tester);

      expect(registration.checkedCodes, ['ABCD-1234']);
    });

    testWidgets('Given a link code and a mode lookup not yet answered '
        'When the screen is left and the mode then answers '
        'Then the code is not checked: a visit left sends nothing', (
      tester,
    ) async {
      final mode = Completer<Result<SignUpMode>>();
      final registration = _GatedMode(mode.future);
      final container = ProviderContainer(
        overrides: _overridesFor(registration: registration),
      );
      addTearDown(container.dispose);
      await pumpIn(
        tester,
        container,
        const SignUpScreen(initialInvitationCode: 'ABCD-1234'),
      );

      await pumpIn(tester, container, const SizedBox());
      mode.complete(const Success(SignUpMode.inviteOnly));
      await tester.pumpAndSettle();

      expect(registration.modeLookups, 1);
      expect(registration.checkedCodes, isEmpty);
    });

    testWidgets('Given a link code and a mode lookup not yet answered '
        'When the pre-filled field is entered and left unchanged '
        'Then nothing is checked until the mode answers, and then once (U7)', (
      tester,
    ) async {
      final mode = Completer<Result<SignUpMode>>();
      final registration = _GatedMode(mode.future);
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );

      await tester.tap(_codeField());
      await tester.pumpAndSettle();
      await _leaveCodeField(tester);
      expect(registration.checkedCodes, isEmpty);

      mode.complete(const Success(SignUpMode.inviteOnly));
      await tester.pumpAndSettle();

      expect(registration.checkedCodes, ['ABCD-1234']);
    });

    testWidgets('Given a link code and a mode lookup not yet answered '
        'When another code is typed and the field left before it answers '
        'Then only that code is checked, and its verdict is shown', (
      tester,
    ) async {
      final mode = Completer<Result<SignUpMode>>();
      final registration = _GatedMode(mode.future)
        ..checkAnswer = (code) => code == 'XYZ-9876'
            ? Success(InvitationCodeCheck(valid: true, expiresAt: validUntil))
            : const Success(InvitationCodeCheck(valid: false));
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );

      await tester.enterText(_codeField(), 'XYZ-9876');
      await _leaveCodeField(tester);
      mode.complete(const Success(SignUpMode.openWithInvites));
      await tester.pumpAndSettle();

      expect(registration.checkedCodes, ['XYZ-9876']);
      expect(_underCode(_validUntilText(tester)), findsOneWidget);
      expect(find.text('This invitation code is not valid.'), findsNothing);
    });

    testWidgets('Given a checked code '
        'When it is edited '
        'Then the verdict is gone until the new code is checked', (
      tester,
    ) async {
      final registration = inMode(SignUpMode.inviteOnly);
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );
      expect(_underCode(_validUntilText(tester)), findsOneWidget);

      await tester.enterText(_codeField(), 'ABCD-12345');
      await tester.pumpAndSettle();

      expect(find.text(_validUntilText(tester)), findsNothing);
      // Nothing else to say: the field's hint is back.
      expect(_underCode('Enter the code from your invitation.'), findsOne);

      await _leaveCodeField(tester);
      expect(registration.checkedCodes, ['ABCD-1234', 'ABCD-12345']);
      expect(_underCode(_validUntilText(tester)), findsOneWidget);
    });

    testWidgets('Given a checked code edited and then put back '
        'When the field is left '
        'Then its verdict is shown again without a second check', (
      tester,
    ) async {
      final registration = inMode(SignUpMode.openWithInvites);
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );

      await tester.enterText(_codeField(), 'ABCD-123');
      await tester.enterText(_codeField(), 'ABCD-1234');
      await _leaveCodeField(tester);

      expect(registration.checkedCodes, ['ABCD-1234']);
      expect(_underCode(_validUntilText(tester)), findsOneWidget);
    });

    testWidgets('Given a checked code changed and submitted with Enter '
        'When the API answers 409 '
        'Then no verdict is under the field', (tester) async {
      const taken = 'This address already has an account. Sign in instead.';
      final answer = Completer<Result<SignUpAnswer>>();
      final registration = _GatedSubmit(answer.future);
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );
      expect(_underCode(_validUntilText(tester)), findsOneWidget);

      await fillForm(tester);
      await tester.enterText(_codeField(), 'OTHER-CODE');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump();
      answer.complete(
        const Failure(message: taken, kind: FailureKind.conflict),
      );
      await tester.pumpAndSettle();

      expect(find.text(taken), findsOneWidget);
      expect(find.text(_validUntilText(tester)), findsNothing);
      expect(registration.checkedCodes, ['ABCD-1234']);
    });

    testWidgets('Given a changed code with the field still focused '
        'When the form is submitted from the field '
        'Then the code goes with the sign-up and is not also checked', (
      tester,
    ) async {
      final answer = Completer<Result<SignUpAnswer>>();
      final registration = _GatedSubmit(answer.future);
      await pumpSignUp(tester, registration: registration);

      await fillForm(tester);
      await tester.enterText(_codeField(), 'ABCD-1234');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      // The submission is in flight: the spinner never settles.
      await tester.pump();
      await tester.pump();
      answer.complete(codeRefused);
      await tester.pumpAndSettle();

      expect(registration.submitted.single.invitationCode, 'ABCD-1234');
      expect(registration.checkedCodes, isEmpty);
    });

    testWidgets('Given a code checked as valid '
        'When the API refuses the sign-up with a 400 '
        'Then its message is shown under the code field in place of the '
        'check, and not in the panel (AF-05)', (tester) async {
      final registration = inMode(
        SignUpMode.openWithInvites,
        () => codeRefused,
      );
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );
      expect(_underCode(_validUntilText(tester)), findsOneWidget);

      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();

      expect(_code(tester).decoration!.errorText, codeRefused.message);
      expect(find.text(codeRefused.message), findsOneWidget);
      expect(find.text(_validUntilText(tester)), findsNothing);
    });

    testWidgets('Given a code '
        'When the API refuses with a reason not about the code '
        'Then the reason is shown in the panel as worded (AF-06)', (
      tester,
    ) async {
      const taken = 'This address already has an account. Sign in instead.';
      await pumpSignUp(
        tester,
        registration: inMode(
          SignUpMode.openWithInvites,
          () => const Failure(message: taken, kind: FailureKind.conflict),
        ),
        initialInvitationCode: 'ABCD-1234',
      );

      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();

      expect(find.text(taken), findsOneWidget);
      expect(_underCode(taken), findsNothing);
    });

    testWidgets('Given a code typed with spaces around it '
        'When the form is submitted '
        'Then it is sent trimmed with the rest', (tester) async {
      final registration = inMode(SignUpMode.inviteOnly);
      await pumpSignUp(tester, registration: registration);

      await fillForm(tester);
      await tester.enterText(_codeField(), '  ABCD-1234 ');
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();

      expect(registration.submitted.single.invitationCode, 'ABCD-1234');
    });

    testWidgets('Given an instance that cannot be reached on sign-up '
        'When the retry is used '
        'Then the code is sent again with the form (AF-14)', (tester) async {
      final registration = inMode(
        SignUpMode.openWithInvites,
        () => const Failure(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
      );

      await fillForm(tester);
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('signUp.retry')));
      await tester.tap(find.byKey(const Key('signUp.retry')));
      await tester.pumpAndSettle();

      expect(registration.submitted.map((s) => s.invitationCode), [
        'ABCD-1234',
        'ABCD-1234',
      ]);
    });

    testWidgets('Given a code that creates the account at once '
        'When the API answers 201 '
        "Then the form is replaced by the API's message and a Sign in action", (
      tester,
    ) async {
      var signIn = 0;
      final registration = inMode(
        SignUpMode.inviteOnly,
        () => const Success(_accountReady),
      );
      await pumpSignUp(
        tester,
        registration: registration,
        initialInvitationCode: 'ABCD-1234',
        onSignIn: () => signIn++,
      );

      await fillForm(tester);
      final code = _code(tester).controller!;
      final others = [
        for (final key in ['name', 'email', 'password'])
          tester.widget<TextField>(find.byKey(Key('signUp.$key'))).controller!,
      ];
      await tester.tap(find.byKey(const Key('signUp.submit')));
      await tester.pumpAndSettle();

      expect(find.text(_accountReady.message), findsOneWidget);
      expect(find.byKey(const Key('signUp.name')), findsNothing);
      expect(find.byKey(const Key('signUp.done')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('signUp.signInNow')),
          matching: find.text('Sign in'),
        ),
        findsOneWidget,
      );
      // The account exists; nothing typed, the code included, is kept.
      expect(code.text, isEmpty);
      expect(others.map((c) => c.text), everyElement(isEmpty));

      await tester.tap(find.byKey(const Key('signUp.signInNow')));
      expect(signIn, 1);
    });

    testWidgets('Given the fields, the code included, hold what was typed '
        'When the screen is replaced '
        'Then they are all cleared (FR-SE-35)', (tester) async {
      await pumpSignUp(
        tester,
        registration: inMode(SignUpMode.openWithInvites),
        initialInvitationCode: 'ABCD-1234',
      );
      await fillForm(tester);
      final code = _code(tester).controller!;
      expect(code.text, 'ABCD-1234');

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(code.text, isEmpty);
    });

    group('with Google', () {
      FakeCredentials googleCredentials() =>
          FakeCredentials(
              (_, _) => Success(
                SignInGranted(token: tokenFor(), emailVerified: true),
              ),
            )
            ..googleAnswer = (_) =>
                Success(SignInGranted(token: tokenFor(), emailVerified: true));

      testWidgets('Given a code in the field '
          'When "Continue with Google" is tapped '
          'Then the exchange carries the code, trimmed (AF-07)', (
        tester,
      ) async {
        final credentials = googleCredentials();
        await pumpSignUp(
          tester,
          registration: inMode(SignUpMode.inviteOnly),
          google: FakeGoogle(const GoogleIdentityObtained('id-token')),
          credentials: credentials,
        );

        await tester.enterText(_codeField(), ' ABCD-1234 ');
        await tester.tap(find.byKey(const Key('signUp.google')));
        await tester.pumpAndSettle();

        expect(credentials.exchangedInvitationCodes, ['ABCD-1234']);
      });

      testWidgets('Given an empty code field '
          'When "Continue with Google" is tapped '
          'Then the exchange carries no code', (tester) async {
        final credentials = googleCredentials();
        await pumpSignUp(
          tester,
          registration: inMode(SignUpMode.openWithInvites),
          google: FakeGoogle(const GoogleIdentityObtained('id-token')),
          credentials: credentials,
        );

        await tester.tap(find.byKey(const Key('signUp.google')));
        await tester.pumpAndSettle();

        expect(credentials.exchangedInvitationCodes, [null]);
      });

      testWidgets('Given a link code and an instance that takes no code '
          'When "Continue with Google" is tapped '
          'Then the exchange carries no code (AF-10)', (tester) async {
        final credentials = googleCredentials();
        await pumpSignUp(
          tester,
          registration: inMode(SignUpMode.openWithoutInvites),
          google: FakeGoogle(const GoogleIdentityObtained('id-token')),
          credentials: credentials,
          initialInvitationCode: 'ABCD-1234',
        );

        await tester.tap(find.byKey(const Key('signUp.google')));
        await tester.pumpAndSettle();

        expect(credentials.exchangedIdTokens, ['id-token']);
        expect(credentials.exchangedInvitationCodes, [null]);
      });

      testWidgets('Given a code longer than 64 characters '
          'When "Continue with Google" is tapped '
          'Then the code field says so and Google is not asked (FR-SE-32)', (
        tester,
      ) async {
        final google = FakeGoogle(const GoogleIdentityObtained('id-token'));
        final credentials = googleCredentials();
        await pumpSignUp(
          tester,
          registration: inMode(SignUpMode.openWithInvites),
          google: google,
          credentials: credentials,
        );

        await tester.enterText(_codeField(), 'A' * 65);
        await tester.tap(find.byKey(const Key('signUp.google')));
        await tester.pumpAndSettle();

        expect(
          _code(tester).decoration!.errorText,
          'Use the code as it appears in your invitation.',
        );
        expect(google.attempts, 0);
        expect(credentials.exchangedIdTokens, isEmpty);

        // Correcting the code clears the complaint.
        await tester.enterText(_codeField(), 'ABCD-1234');
        await tester.pumpAndSettle();
        expect(_code(tester).decoration!.errorText, isNull);
      });

      testWidgets(
        'Given a code '
        'When Google sign-in is refused with a 400 '
        "Then the API's message is shown where Google's failures show (AF-05)",
        (tester) async {
          const refused = 'This invitation code is not valid.';
          final credentials = googleCredentials()
            ..googleAnswer = (_) =>
                const Failure(message: refused, kind: FailureKind.invalidInput);
          await pumpSignUp(
            tester,
            registration: inMode(SignUpMode.openWithInvites),
            google: FakeGoogle(const GoogleIdentityObtained('id-token')),
            credentials: credentials,
          );

          await tester.enterText(_codeField(), 'ABCD-1234');
          await tester.tap(find.byKey(const Key('signUp.google')));
          await tester.pumpAndSettle();

          expect(find.text(refused), findsOneWidget);
          expect(_underCode(refused), findsNothing);
        },
      );

      testWidgets('Given a code and a Google sign-in that could not reach '
          'the instance '
          'When the retry is used '
          'Then Google is asked again with the code, and the sign-up form is '
          'not submitted (UC-05 AF-06, #159)', (tester) async {
        final google = FakeGoogle(const GoogleIdentityObtained('id-token'));
        final registration = inMode(SignUpMode.openWithInvites);
        final credentials = googleCredentials()
          ..googleAnswer = (_) => const Failure(
            message: 'The instance could not be reached.',
            kind: FailureKind.unreachable,
          );
        await pumpSignUp(
          tester,
          registration: registration,
          google: google,
          credentials: credentials,
        );

        await tester.enterText(_codeField(), ' ABCD-1234 ');
        await tester.tap(find.byKey(const Key('signUp.google')));
        await tester.pumpAndSettle();
        expect(find.text('The instance could not be reached.'), findsOneWidget);
        // The sign-up's own retry is not the one offered.
        expect(find.byKey(const Key('signUp.retry')), findsNothing);
        expect(google.attempts, 1);

        await tester.ensureVisible(find.byKey(const Key('signUp.googleRetry')));
        await tester.tap(find.byKey(const Key('signUp.googleRetry')));
        await tester.pumpAndSettle();

        expect(google.attempts, 2);
        expect(credentials.exchangedInvitationCodes, [
          'ABCD-1234',
          'ABCD-1234',
        ]);
        expect(registration.submitted, isEmpty);
        expect(credentials.submitted, isEmpty);
      });

      testWidgets('Given a Google sign-in refused by the API '
          'When its reason is shown '
          'Then no retry is offered for it', (tester) async {
        final credentials = googleCredentials()
          ..googleAnswer = (_) => const Failure(
            message: 'That Google account is not permitted.',
            kind: FailureKind.forbidden,
          );
        await pumpSignUp(
          tester,
          registration: inMode(SignUpMode.openWithInvites),
          google: FakeGoogle(const GoogleIdentityObtained('id-token')),
          credentials: credentials,
        );

        await tester.tap(find.byKey(const Key('signUp.google')));
        await tester.pumpAndSettle();

        expect(
          find.text('That Google account is not permitted.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('signUp.googleRetry')), findsNothing);
      });

      testWidgets('Given a Google sign-in that could not reach the instance '
          'When a sign-up is in flight '
          "Then Google's retry is not offered until it ends, and Google is "
          'asked nothing more (#159)', (tester) async {
        final answer = Completer<Result<SignUpAnswer>>();
        final registration = _GatedSubmit(answer.future);
        final google = FakeGoogle(const GoogleIdentityObtained('id-token'));
        final credentials = googleCredentials()
          ..googleAnswer = (_) => const Failure(
            message: 'The instance could not be reached.',
            kind: FailureKind.unreachable,
          );
        await pumpSignUp(
          tester,
          registration: registration,
          google: google,
          credentials: credentials,
        );
        await fillForm(tester);
        await tester.enterText(_codeField(), 'ABCD-1234');
        await tester.tap(find.byKey(const Key('signUp.google')));
        await tester.pumpAndSettle();
        final retry = find.byKey(const Key('signUp.googleRetry'));
        expect(retry, findsOneWidget);

        // Create account does not clear Google's failure: its retry stays.
        await tester.ensureVisible(find.byKey(const Key('signUp.submit')));
        await tester.tap(find.byKey(const Key('signUp.submit')));
        await tester.pump();
        expect(registration.submitted, hasLength(1));

        // Google's failure is still shown, without a retry beside the
        // request in flight.
        expect(find.text('The instance could not be reached.'), findsOneWidget);
        expect(retry, findsNothing);
        expect(google.attempts, 1);
        expect(credentials.exchangedIdTokens, ['id-token']);

        answer.complete(
          const Failure(
            message: 'The identity service is temporarily unavailable.',
            kind: FailureKind.serverError,
          ),
        );
        await tester.pumpAndSettle();

        expect(retry, findsOneWidget);
        expect(google.attempts, 1);
        expect(registration.submitted, hasLength(1));
      });

      testWidgets('Given a sign-up that could not reach the instance '
          'When a Google sign-in is in flight '
          "Then the sign-up's retry is not offered until it ends, and "
          'nothing more is submitted (#159)', (tester) async {
        final registration = inMode(
          SignUpMode.openWithInvites,
          () => const Failure(
            message: 'The instance could not be reached.',
            kind: FailureKind.unreachable,
          ),
        );
        final google = _GatedGoogle();
        final credentials = googleCredentials();
        await pumpSignUp(
          tester,
          registration: registration,
          google: google,
          credentials: credentials,
        );
        await fillForm(tester);
        await tester.enterText(_codeField(), 'ABCD-1234');
        await tester.tap(find.byKey(const Key('signUp.submit')));
        await tester.pumpAndSettle();
        final retry = find.byKey(const Key('signUp.retry'));
        expect(retry, findsOneWidget);

        await tester.ensureVisible(find.byKey(const Key('signUp.google')));
        await tester.tap(find.byKey(const Key('signUp.google')));
        await tester.pump();
        expect(google.attempts, 1);

        // The sign-up's failure is still shown, without a retry beside the
        // Google sign-in in flight.
        expect(find.text('The instance could not be reached.'), findsOneWidget);
        expect(retry, findsNothing);
        expect(registration.submitted, hasLength(1));
        expect(credentials.exchangedIdTokens, isEmpty);

        google.outcome.complete(const GoogleIdentityCancelled());
        await tester.pumpAndSettle();

        expect(retry, findsOneWidget);
        expect(registration.submitted, hasLength(1));
      });
    });
  });
}

/// Holds the mode lookup until the test answers it; checks answer valid.
class _GatedMode extends FakeRegistration {
  _GatedMode(this.mode);

  final Future<Result<SignUpMode>> mode;

  @override
  Future<Result<SignUpMode>> registrationMode() {
    modeLookups++;
    return mode;
  }
}

/// Holds the sign-up's answer until the test releases it, in a mode that
/// offers the code field.
class _GatedSubmit extends FakeRegistration {
  _GatedSubmit(this.answerLater) {
    modeAnswer = () => const Success(SignUpMode.openWithInvites);
  }

  final Future<Result<SignUpAnswer>> answerLater;

  @override
  Future<Result<SignUpAnswer>> register({
    required String name,
    required String email,
    required String password,
    String? invitationCode,
  }) {
    submitted.add((
      name: name,
      email: email,
      password: password,
      invitationCode: invitationCode,
    ));
    return answerLater;
  }
}

/// Holds Google's answer until the test gives it, counting the asks.
class _GatedGoogle implements GoogleIdentityService {
  final outcome = Completer<GoogleIdentityOutcome>();
  int attempts = 0;

  @override
  Future<GoogleIdentityOutcome> obtainIdToken() {
    attempts++;
    return outcome.future;
  }
}
