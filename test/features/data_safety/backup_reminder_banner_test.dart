import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/preferences_store.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/core/web/storage_safety.dart';
import 'package:fortuna_ui/features/data_safety/ui/backup_reminder_banner.dart';
import 'package:fortuna_ui/features/privacy/data/archive_saver.dart';
import 'package:fortuna_ui/features/privacy/data/personal_export_repository.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_browser.dart';
import '../privacy/data/archive_saver_test.dart' show AnsweringSaver;

class _SignedInSession extends SessionController {
  @override
  SessionState build() => const SignedIn(
    role: Role.accountOwner,
    mode: AppMode.local,
    subjectReference: 'subject',
  );
}

final _now = DateTime.utc(2026, 12, 19, 12);

const _never = 'Your data is only in this browser. Last archive saved: never.';

Future<ProviderContainer> pumpBanner(
  WidgetTester tester, {
  bool isWeb = true,
  bool local = true,
  bool signedIn = true,
  PreferencesStore? preferences,
  FakeBrowserStorage? storage,
  ArchiveSaver? platformSaver,
  VoidCallback? onSaveArchive,
  Clock? clock,
  bool overTheNavigator = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        isWebProvider.overrideWithValue(isWeb),
        appConfigProvider.overrideWithValue(
          AppConfig(
            apiBaseUrl: local ? '' : 'https://fortuna.example',
            googleClientId: '',
            transport: local ? Transport.ffi : Transport.http,
            databasePath: '',
          ),
        ),
        coreLibraryProbeProvider.overrideWithValue(
          FixedCoreLibraryProbe(
            local
                ? CoreLibraryAvailability.available
                : CoreLibraryAvailability.absent,
          ),
        ),
        preferencesStoreProvider.overrideWithValue(
          preferences ?? InMemoryPreferencesStore(),
        ),
        storageSafetyProvider.overrideWithValue(
          storage ?? FakeBrowserStorage(persistent: true),
        ),
        clockProvider.overrideWithValue(clock ?? () => _now),
        if (signedIn) sessionProvider.overrideWith(_SignedInSession.new),
        if (platformSaver != null)
          platformArchiveSaverProvider.overrideWithValue(platformSaver),
      ],
      // In the app the banner sits over the navigator, as MaterialApp's
      // builder, rather than inside a route.
      child: overTheNavigator
          ? MaterialApp(
              builder: (context, child) => BackupReminderBanner(
                onSaveArchive: onSaveArchive ?? () {},
                child: child!,
              ),
              home: const Text('The overview'),
            )
          : MaterialApp(
              home: BackupReminderBanner(
                onSaveArchive: onSaveArchive ?? () {},
                child: const Text('The overview'),
              ),
            ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.text('The overview')));
}

void main() {
  group('BackupReminderBanner', () {
    testWidgets(
      'GivenLocalModeOnTheWeb_AndNoArchiveEver_WhenShown_ThenItSaysNever',
      (tester) async {
        await pumpBanner(tester);

        expect(find.text(_never), findsOneWidget);
        expect(find.text('Save an archive'), findsOneWidget);
        expect(find.text('Later'), findsOneWidget);
        expect(find.text('The overview'), findsOneWidget);
      },
    );

    testWidgets(
      'GivenTheBannerOverTheNavigator_WhenTheSemanticsTreeIsRead_ThenItsMessageAndActionsAreInIt',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpBanner(tester, overTheNavigator: true);

        expect(find.bySemanticsLabel(_never), findsOneWidget);
        expect(find.bySemanticsLabel('Save an archive'), findsOneWidget);
        expect(find.bySemanticsLabel('Later'), findsOneWidget);
        expect(find.bySemanticsLabel('The overview'), findsOneWidget);
        semantics.dispose();
      },
    );

    testWidgets(
      'GivenAnArchive8DaysAgo_WhenShown_ThenItSaysTheDateInTheUsersLocale',
      (tester) async {
        final preferences = InMemoryPreferencesStore();
        await preferences.write(
          PreferenceKey.lastArchiveSavedAt,
          '2026-12-11T12:00:00.000Z',
        );

        await pumpBanner(tester, preferences: preferences);

        expect(
          find.text(
            'Your data is only in this browser. Last archive saved: '
            'Dec 11, 2026.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'GivenAnArchive2DaysAgo_AndPersistentStorage_WhenShown_ThenNoBanner',
      (tester) async {
        final preferences = InMemoryPreferencesStore();
        await preferences.write(
          PreferenceKey.lastArchiveSavedAt,
          '2026-12-17T12:00:00.000Z',
        );

        await pumpBanner(tester, preferences: preferences);

        expect(find.textContaining('Last archive saved'), findsNothing);
        expect(find.text('The overview'), findsOneWidget);
      },
    );

    testWidgets(
      'GivenTheBanner_WhenLaterIsSelected_ThenItHides_AndSnoozesForADay',
      (tester) async {
        final preferences = InMemoryPreferencesStore();
        await pumpBanner(tester, preferences: preferences);

        await tester.tap(find.text('Later'));
        await tester.pumpAndSettle();

        expect(find.text(_never), findsNothing);
        expect(
          await preferences.read(PreferenceKey.backupReminderSnoozedUntil),
          '2026-12-20T12:00:00.000Z',
        );
      },
    );

    testWidgets('GivenASnoozeUntilTomorrow_WhenShown_ThenNoBanner', (
      tester,
    ) async {
      final preferences = InMemoryPreferencesStore();
      await preferences.write(
        PreferenceKey.backupReminderSnoozedUntil,
        '2026-12-20T11:00:00.000Z',
      );

      await pumpBanner(tester, preferences: preferences);

      expect(find.text(_never), findsNothing);
    });

    testWidgets(
      'GivenTheBanner_WhenSaveAnArchiveIsSelected_ThenPrivacyIsOpened',
      (tester) async {
        var opened = 0;
        await pumpBanner(tester, onSaveArchive: () => opened++);

        await tester.tap(find.text('Save an archive'));
        await tester.pumpAndSettle();

        expect(opened, 1);
      },
    );

    testWidgets('GivenTheBanner_WhenAnArchiveIsSaved_ThenItHides', (
      tester,
    ) async {
      final container = await pumpBanner(
        tester,
        platformSaver: AnsweringSaver(const Success('/tmp/archive.zip')),
      );
      expect(find.text(_never), findsOneWidget);

      await container
          .read(archiveSaverProvider)
          .save(
            PersonalArchive(
              bytes: Uint8List.fromList([1]),
              fileName: 'archive.zip',
              contentType: 'application/zip',
            ),
          );
      await tester.pumpAndSettle();

      expect(find.textContaining('Last archive saved'), findsNothing);
    });

    testWidgets(
      'GivenLaterExpired_WhenAnHourPasses_ThenTheReminderShowsAgain',
      (tester) async {
        final preferences = InMemoryPreferencesStore();
        await preferences.write(
          PreferenceKey.backupReminderSnoozedUntil,
          '2026-12-19T12:30:00.000Z',
        );
        var now = _now;
        await pumpBanner(tester, preferences: preferences, clock: () => now);
        expect(find.text(_never), findsNothing);

        now = _now.add(const Duration(hours: 1));
        await tester.pump(const Duration(hours: 1));
        await tester.pumpAndSettle();

        expect(find.text(_never), findsOneWidget);
      },
    );

    testWidgets(
      'GivenTheAppResumes_WhenTheLastArchiveIsOld_ThenTheReminderShows',
      (tester) async {
        final preferences = InMemoryPreferencesStore();
        // Six days and 23 hours before _now: not due yet.
        await preferences.write(
          PreferenceKey.lastArchiveSavedAt,
          '2026-12-12T13:00:00.000Z',
        );
        var now = _now;
        await pumpBanner(tester, preferences: preferences, clock: () => now);
        expect(find.textContaining('Last archive saved'), findsNothing);

        // The tab comes back the next day, well within the hourly check.
        now = _now.add(const Duration(days: 1));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Your data is only in this browser. Last archive saved: '
            'Dec 12, 2026.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'GivenANarrowPhone_WhenTheBannerShows_ThenTheButtonsSitUnderTheText',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await pumpBanner(tester);

        expect(tester.takeException(), isNull);
        final text = tester.getRect(find.text(_never));
        expect(
          tester.getRect(find.text('Save an archive')).top,
          greaterThanOrEqualTo(text.bottom),
        );
        expect(
          tester.getRect(find.text('Later')).top,
          greaterThanOrEqualTo(text.bottom),
        );
        // The text has the banner's width, not what the buttons leave.
        expect(text.width, greaterThan(200));
      },
    );

    testWidgets('GivenConnectedMode_WhenShown_ThenNoBanner', (tester) async {
      await pumpBanner(tester, local: false);

      expect(find.textContaining('Last archive saved'), findsNothing);
      expect(find.text('The overview'), findsOneWidget);
    });

    testWidgets('GivenANativeLocalInstall_WhenShown_ThenNoBanner', (
      tester,
    ) async {
      await pumpBanner(tester, isWeb: false);

      expect(find.textContaining('Last archive saved'), findsNothing);
    });

    testWidgets('GivenNobodySignedIn_WhenShown_ThenNoBanner', (tester) async {
      await pumpBanner(tester, signedIn: false);

      expect(find.textContaining('Last archive saved'), findsNothing);
    });
  });
}
