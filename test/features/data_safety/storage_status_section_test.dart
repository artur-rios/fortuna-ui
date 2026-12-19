import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/web/install_offer.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';
import 'package:fortuna_ui/features/data_safety/ui/storage_status_section.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_browser.dart';

const _kept = 'Kept: this browser will not clear Fortuna\'s data on its own.';
const _notGuaranteed =
    'Not guaranteed: this browser may clear Fortuna\'s data when space runs '
    'low.';
const _safari =
    'In Safari, select Share, then Add to Home Screen. Installed, Fortuna\'s '
    'data is safe from Safari\'s 7-day clean-up.';

Future<void> pumpSection(
  WidgetTester tester, {
  FakeBrowserStorage? storage,
  FakeInstallOffer? install,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        storageSafetyProvider.overrideWithValue(
          storage ?? FakeBrowserStorage(),
        ),
        installOfferProvider.overrideWithValue(install ?? FakeInstallOffer()),
      ],
      child: const MaterialApp(home: Scaffold(body: StorageStatusSection())),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('StorageStatusSection', () {
    testWidgets(
      'GivenPersistentStorage_WhenShown_ThenItSaysKept_AndOffersNoRequest',
      (tester) async {
        await pumpSection(
          tester,
          storage: FakeBrowserStorage(persistent: true),
        );

        expect(find.text(_kept), findsOneWidget);
        expect(find.text(_notGuaranteed), findsNothing);
        expect(find.text('Ask the browser to keep it'), findsNothing);
      },
    );

    testWidgets(
      'GivenStorageNotPersistent_WhenShown_ThenItSaysNotGuaranteed_AndOffersTheRequest',
      (tester) async {
        await pumpSection(tester, storage: FakeBrowserStorage());

        expect(find.text(_notGuaranteed), findsOneWidget);
        expect(find.text(_kept), findsNothing);
        expect(find.text('Ask the browser to keep it'), findsOneWidget);
      },
    );

    testWidgets(
      'GivenStorageNotPersistent_WhenTheBrowserIsAsked_AndAgrees_ThenItSaysKept',
      (tester) async {
        final storage = FakeBrowserStorage(grants: true);
        await pumpSection(tester, storage: storage);

        await tester.tap(find.text('Ask the browser to keep it'));
        await tester.pumpAndSettle();

        expect(storage.requested, 1);
        expect(find.text(_kept), findsOneWidget);
        expect(find.text('Ask the browser to keep it'), findsNothing);
      },
    );

    testWidgets(
      'GivenStorageNotPersistent_WhenTheBrowserIsAskedTwice_ThenItIsAskedEachTime',
      (tester) async {
        // A direct request each time, not the once-per-run answer.
        final storage = FakeBrowserStorage();
        await pumpSection(tester, storage: storage);

        await tester.tap(find.text('Ask the browser to keep it'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ask the browser to keep it'));
        await tester.pumpAndSettle();

        expect(storage.requested, 2);
        expect(find.text(_notGuaranteed), findsOneWidget);
      },
    );

    testWidgets(
      'GivenTheBrowserCanPrompt_WhenShown_ThenInstallFortunaIsOffered',
      (tester) async {
        final install = FakeInstallOffer(canPrompt: true);
        await pumpSection(tester, install: install);

        expect(find.text('Install Fortuna'), findsOneWidget);
        expect(find.text(_safari), findsNothing);

        await tester.tap(find.text('Install Fortuna'));
        await tester.pumpAndSettle();

        expect(install.prompted, 1);
        expect(find.text('Install Fortuna'), findsNothing);
      },
    );

    testWidgets(
      'GivenTheBrowserOffersInstallLater_WhenTheAppResumes_ThenInstallFortunaShows',
      (tester) async {
        final install = FakeInstallOffer();
        await pumpSection(tester, install: install);
        expect(find.text('Install Fortuna'), findsNothing);

        install.canPrompt = true;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();

        expect(find.text('Install Fortuna'), findsOneWidget);
      },
    );

    testWidgets('GivenTheBrowserCannotPrompt_WhenShown_ThenNoInstallButton', (
      tester,
    ) async {
      await pumpSection(tester, install: FakeInstallOffer());

      expect(find.text('Install Fortuna'), findsNothing);
      expect(find.text(_safari), findsNothing);
    });

    testWidgets(
      'GivenAnAppleMobileBrowser_AndNotInstalled_WhenShown_ThenTheSafariStepsShow',
      (tester) async {
        await pumpSection(
          tester,
          install: FakeInstallOffer(isAppleMobile: true),
        );

        expect(find.text(_safari), findsOneWidget);
        expect(find.text('Install Fortuna'), findsNothing);
      },
    );

    testWidgets('GivenAnInstalledApp_WhenShown_ThenNoInstallOfferShows', (
      tester,
    ) async {
      await pumpSection(
        tester,
        install: FakeInstallOffer(
          canPrompt: true,
          isAppleMobile: true,
          isInstalled: true,
        ),
      );

      expect(find.text('Install Fortuna'), findsNothing);
      expect(find.text(_safari), findsNothing);
    });
  });
}
