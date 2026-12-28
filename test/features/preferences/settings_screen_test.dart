import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/billing/state/plans_controller.dart';
import 'package:fortuna_ui/features/billing/state/subscription_watch.dart';
import 'package:fortuna_ui/features/preferences/data/currency_repository.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:fortuna_ui/features/preferences/ui/settings_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/look_expectations.dart';

class _Currencies implements CurrencyRepository {
  _Currencies(this._result);

  final Result<List<SupportedCurrency>> _result;

  @override
  Future<Result<List<SupportedCurrency>>> listSupported() async => _result;
}

class _UnwritableStore implements PreferencesStore {
  @override
  Future<String?> read(PreferenceKey key) async => null;

  @override
  Future<void> write(PreferenceKey key, String value) async =>
      throw StateError('unavailable');

  @override
  Future<void> remove(PreferenceKey key) async =>
      throw StateError('unavailable');

  @override
  Future<void> reload() async {}
}

class _Subscriptions extends Fake implements BillingRepository {
  @override
  Future<Result<SubscriptionStatus>> subscription() async => const Success(
    SubscriptionStatus(
      admitsServer: true,
      holdsData: true,
      cancelsAtPeriodEnd: false,
      connections: 0,
      attachmentBytes: 0,
    ),
  );
}

class _Admission extends Fake implements BillingRepository {
  _Admission({required this.admits, this.readable = true});

  final bool admits;
  final bool readable;

  @override
  Future<Result<SubscriptionStatus>> subscription() async => !readable
      ? const Failure(
          message: 'The server could not be reached.',
          kind: FailureKind.unreachable,
        )
      : Success(
          SubscriptionStatus(
            admitsServer: admits,
            holdsData: true,
            cancelsAtPeriodEnd: false,
            connections: 0,
            attachmentBytes: 0,
          ),
        );
}

class _Instance extends InstanceConfigController {
  _Instance(this.config);

  final InstanceConfig config;

  @override
  InstanceConfig build() => config;
}

/// An instance in use on a device whose core can run.
const _withCore = InstanceConfig(
  address: 'https://fortuna.example',
  mode: AppMode.connected,
  coreLibrary: CoreLibraryAvailability.available,
);

class _SignedInConnected extends SessionController {
  @override
  SessionState build() => const SignedIn(
    role: Role.accountOwner,
    mode: AppMode.connected,
    subjectReference: 'subject',
  );
}

class _Session extends SessionController {
  _Session(this.session);

  final SessionState session;

  @override
  SessionState build() => session;
}

const _localOwner = SignedIn(
  role: Role.accountOwner,
  mode: AppMode.local,
  subjectReference: 'local',
);

const _administrator = SignedIn(
  role: Role.instanceAdministrator,
  mode: AppMode.connected,
  subjectReference: 'admin',
);

Future<ProviderContainer> pumpSettings(
  WidgetTester tester, {
  PreferencesStore? store,
  bool paymentsEnabled = false,
  bool Function()? paymentsNow,
  bool subscribed = false,
  bool signedInThroughHeimdall = false,
  SessionState? session,
  bool localCopies = false,
  InstanceConfig? instance,
  List<Override> overrides = const [],
  Result<List<SupportedCurrency>> currencies = const Success([
    SupportedCurrency(code: 'USD', name: 'US Dollar', minorUnitDigits: 2),
    SupportedCurrency(code: 'BRL', name: 'Brazilian Real', minorUnitDigits: 2),
  ]),
}) async {
  // A tall surface so the whole list is built: a ListView does not build its
  // offscreen children, and the currency section sits below an 800px fold.
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      preferencesStoreProvider.overrideWithValue(
        store ?? InMemoryPreferencesStore(),
      ),
      tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
      offerProvider.overrideWith(
        (ref) => ServerOffer(
          paymentsEnabled: paymentsNow?.call() ?? paymentsEnabled,
          plans: const [],
          localCopies: localCopies,
        ),
      ),
      ownSubscriptionProvider.overrideWith(
        (ref) => subscribed
            ? const SubscriptionStatus(
                admitsServer: true,
                holdsData: true,
                cancelsAtPeriodEnd: false,
                connections: 0,
                attachmentBytes: 0,
              )
            : null,
      ),
      if (session != null)
        sessionProvider.overrideWith(() => _Session(session))
      else if (signedInThroughHeimdall)
        sessionProvider.overrideWith(_SignedInConnected.new),
      currencyRepositoryProvider.overrideWithValue(_Currencies(currencies)),
      if (instance != null)
        instanceConfigProvider.overrideWith(() => _Instance(instance)),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: SettingsScreen()),
    ),
  );
  await tester.pumpAndSettle();

  return container;
}

void main() {
  group('SettingsScreen', () {
    testWidgets('Given the screen is open '
        'When it settles '
        'Then all three choices are presented (UC-13 main flow)', (
      tester,
    ) async {
      await pumpSettings(tester);

      expect(find.text('Match the system'), findsOneWidget);
      expect(find.text('English (Europe)'), findsOneWidget);
      expect(find.text('Português (Brasil)'), findsOneWidget);
      expect(find.text('Each in its own currency'), findsOneWidget);
      expect(find.text('USD — US Dollar'), findsOneWidget);
    });

    testWidgets('Given a locale is chosen '
        'When it is selected '
        'Then it is applied immediately', (tester) async {
      final container = await pumpSettings(tester);

      await tester.tap(find.text('Português (Brasil)'));
      await tester.pumpAndSettle();

      expect(container.read(preferencesProvider).locale.countryCode, 'BR');
    });

    testWidgets('Given a display currency is chosen '
        'When it is selected '
        'Then it is applied immediately', (tester) async {
      final container = await pumpSettings(tester);

      await tester.tap(find.text('BRL — Brazilian Real'));
      await tester.pumpAndSettle();

      expect(container.read(preferencesProvider).displayCurrency, 'BRL');
    });

    testWidgets('Given the instance cannot supply the currency list '
        'When the screen settles '
        'Then it says so, keeps the current choice, and offers a retry '
        '(UC-13 AF-03)', (tester) async {
      await pumpSettings(
        tester,
        currencies: const Failure(
          message: 'The instance could not be reached.',
          kind: FailureKind.unreachable,
        ),
      );

      expect(find.text('The instance could not be reached.'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
      // The "each in its own currency" choice is still offered — the list
      // failing does not take the setting away.
      expect(find.text('Each in its own currency'), findsOneWidget);
    });

    testWidgets('Given preference storage refuses to save '
        'When a choice is made '
        'Then the screen says the choices will not be remembered '
        '(UC-13 AF-05)', (tester) async {
      await pumpSettings(tester, store: _UnwritableStore());

      expect(find.textContaining('could not be saved'), findsNothing);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(find.textContaining('could not be saved'), findsOneWidget);
    });

    testWidgets('Given preference storage refuses to save '
        'When the screen says so '
        "Then its notice is in the warning's tone: the icon in the warning "
        "colour, the words in the text colour, on the warning's tint", (
      tester,
    ) async {
      await pumpSettings(tester, store: _UnwritableStore());
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      final words = find.textContaining('could not be saved');
      final colors = BifrostColors.of(tester.element(words));
      final notice = tester.widget<DecoratedBox>(
        find.ancestor(of: words, matching: find.byType(DecoratedBox)).first,
      );
      final decoration = notice.decoration as BoxDecoration;
      expect(decoration.color, colors.tint(colors.warning));
      expect(
        decoration.borderRadius,
        BorderRadius.circular(BifrostRadius.card),
      );
      expect(
        tester.widget<Icon>(find.byIcon(Icons.warning_amber_outlined)).color,
        colors.warning,
      );
      expectInTextColour(tester, words);
    });

    testWidgets('Given a desktop window '
        'When the settings settle '
        "Then the section titles are the text theme's, and the rows start "
        "on the page's keyline, at most a form's width", (tester) async {
      await pumpSettings(tester);

      final heading = find.text('Appearance');
      expect(
        tester.widget<Text>(heading).style,
        Theme.of(tester.element(heading)).textTheme.titleSmall,
      );
      final inset = pageInsetAt(tester, find.byType(ListView));
      final title = tester.getRect(find.text('Appearance'));
      final radio = tester.getRect(
        find
            .descendant(
              of: find.widgetWithText(RadioListTile<ThemeMode>, 'Dark'),
              matching: find.byType(Radio<ThemeMode>),
            )
            .first,
      );
      final tile = tester.getRect(
        find.widgetWithText(RadioListTile<ThemeMode>, 'Dark'),
      );
      expect(title.left, inset);
      expect(radio.left, inset);
      expect(tile.width, BifrostSizes.formMax);
    });

    testWidgets('Given payments are on and no subscription '
        'When settings is shown '
        'Then Plans is offered (UC-49)', (tester) async {
      await pumpSettings(tester, paymentsEnabled: true, session: _localOwner);

      // In local mode too: the plans of the build's instance (FR-BL-01).
      expect(find.byKey(const Key('settings.plans')), findsOneWidget);
      expect(find.byKey(const Key('settings.billing')), findsNothing);
    });

    testWidgets('GivenAdministrator_WhenPaymentsOn_ThenNeitherPlansNorBilling '
        '(FR-BL-08)', (tester) async {
      await pumpSettings(
        tester,
        paymentsEnabled: true,
        session: _administrator,
      );

      expect(find.byKey(const Key('settings.plans')), findsNothing);
      expect(find.byKey(const Key('settings.billing')), findsNothing);
    });

    testWidgets('Given payments are off '
        'When settings is shown '
        'Then there is no Plans entry (FR-BL-02)', (tester) async {
      await pumpSettings(tester);

      expect(find.byKey(const Key('settings.plans')), findsNothing);
    });

    testWidgets('Given a subscription that admits the server '
        'When settings is shown '
        'Then there is no Plans entry', (tester) async {
      await pumpSettings(tester, paymentsEnabled: true, subscribed: true);

      expect(find.byKey(const Key('settings.plans')), findsNothing);
    });

    testWidgets('GivenPaymentsTurnedOffWhileOpen_WhenWatchReadsAgain_Then'
        'PlansEntryAndBillingSectionGone (Review Focus 5)', (tester) async {
      var paymentsOn = true;
      final container = await pumpSettings(
        tester,
        paymentsEnabled: true,
        signedInThroughHeimdall: true,
        paymentsNow: () => paymentsOn,
        overrides: [
          billingRepositoryProvider.overrideWithValue(_Subscriptions()),
        ],
      );
      container.listen(subscriptionWatchProvider, (_, _) {});
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings.plans')), findsOneWidget);
      expect(find.byKey(const Key('settings.billing')), findsOneWidget);

      paymentsOn = false;
      container.invalidate(subscriptionWatchProvider);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings.plans')), findsNothing);
      expect(find.byKey(const Key('settings.billing')), findsNothing);
    });

    testWidgets('GivenSignedInThroughHeimdallWithPaymentsOn_WhenShown_'
        'ThenBillingSection (UC-51)', (tester) async {
      await pumpSettings(
        tester,
        paymentsEnabled: true,
        subscribed: true,
        signedInThroughHeimdall: true,
      );

      expect(find.byKey(const Key('settings.billing')), findsOneWidget);
    });

    testWidgets(
      'GivenPaymentsOffOrNotSignedIn_WhenShown_ThenNoBillingSection',
      (tester) async {
        await pumpSettings(
          tester,
          paymentsEnabled: false,
          signedInThroughHeimdall: true,
        );
        expect(find.byKey(const Key('settings.billing')), findsNothing);

        await pumpSettings(tester, paymentsEnabled: true);
        expect(find.byKey(const Key('settings.billing')), findsNothing);
      },
    );
    testWidgets('GivenEligibleSubscriber_WhenSettingsShown_ThenThisDevice'
        'Entry (UC-55, FR-SY-01)', (tester) async {
      await pumpSettings(
        tester,
        paymentsEnabled: true,
        subscribed: true,
        signedInThroughHeimdall: true,
        localCopies: true,
        instance: _withCore,
        overrides: [
          billingRepositoryProvider.overrideWithValue(_Admission(admits: true)),
        ],
      );

      expect(find.byKey(const Key('settings.device')), findsOneWidget);
      expect(find.text('This device'), findsOneWidget);
    });

    testWidgets('GivenNotAdmittedOrNoLocalCopiesOrNoCoreOrLocalMode_When'
        'SettingsShown_ThenNoEntry (UC-55 AF-03)', (tester) async {
      final cases = <String, Future<void> Function()>{
        'not admitted': () => pumpSettings(
          tester,
          paymentsEnabled: true,
          signedInThroughHeimdall: true,
          localCopies: true,
          instance: _withCore,
          overrides: [
            billingRepositoryProvider.overrideWithValue(
              _Admission(admits: false),
            ),
          ],
        ),
        'subscription unreadable': () => pumpSettings(
          tester,
          paymentsEnabled: true,
          signedInThroughHeimdall: true,
          localCopies: true,
          instance: _withCore,
          overrides: [
            billingRepositoryProvider.overrideWithValue(
              _Admission(admits: true, readable: false),
            ),
          ],
        ),
        'no local copies': () => pumpSettings(
          tester,
          paymentsEnabled: true,
          signedInThroughHeimdall: true,
          instance: _withCore,
          overrides: [
            billingRepositoryProvider.overrideWithValue(
              _Admission(admits: true),
            ),
          ],
        ),
        'no core': () => pumpSettings(
          tester,
          paymentsEnabled: true,
          signedInThroughHeimdall: true,
          localCopies: true,
          instance: const InstanceConfig(
            address: 'https://fortuna.example',
            mode: AppMode.connected,
            coreLibrary: CoreLibraryAvailability.absent,
          ),
          overrides: [
            billingRepositoryProvider.overrideWithValue(
              _Admission(admits: true),
            ),
          ],
        ),
        'local mode': () => pumpSettings(
          tester,
          session: _localOwner,
          localCopies: true,
          instance: const InstanceConfig(
            address: '',
            mode: AppMode.local,
            coreLibrary: CoreLibraryAvailability.available,
          ),
        ),
        'administrator': () => pumpSettings(
          tester,
          session: _administrator,
          localCopies: true,
          instance: _withCore,
        ),
      };
      for (final MapEntry(key: name, value: pump) in cases.entries) {
        await pump();

        expect(
          find.byKey(const Key('settings.device')),
          findsNothing,
          reason: name,
        );
      }
    });

    testWidgets('GivenCopyHeldNoLongerEligible_WhenSettingsShown_ThenThis'
        'DeviceEntry (UC-56)', (tester) async {
      await pumpSettings(
        tester,
        signedInThroughHeimdall: true,
        instance: const InstanceConfig(
          address: 'https://fortuna.example',
          mode: AppMode.connected,
          coreLibrary: CoreLibraryAvailability.available,
          localCopy: LocalCopyMarker(
            address: 'https://fortuna.example',
            subject: 'subject',
          ),
        ),
      );

      expect(find.byKey(const Key('settings.device')), findsOneWidget);
    });
  });
}
