/// The application widget: theme, localization, and the router.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
// Only the widgets delegate: the Material and Cupertino ones come from
// material_ui and cupertino_ui (Flutter 3.50 deprecates these copies).
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format/supported_locales.dart';
import '../features/billing/ui/data_move_screens.dart';
import '../features/data_safety/ui/backup_reminder_banner.dart';
import '../features/data_safety/ui/core_problem_notice.dart';
import '../features/local_copy/ui/copy_sign_out_dialog.dart';
import '../features/local_copy/ui/local_copy_host.dart';
import '../features/preferences/state/preferences_controller.dart';
import 'navigation_shell.dart';
import 'router.dart';
import 'routes.dart';
import 'theme.dart';

class FortunaApp extends ConsumerWidget {
  const FortunaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final preferences = ref.watch(preferencesProvider);

    return MaterialApp.router(
      title: 'Fortuna',
      debugShowCheckedModeBanner: false,
      theme: FortunaTheme.light(),
      darkTheme: FortunaTheme.dark(),
      themeMode: preferences.themeMode,
      supportedLocales: SupportedLocales.all,
      // The chosen locale wins; resolution is only the fallback for a first run
      // where nothing has been chosen yet (AF-01).
      locale: preferences.locale,
      localeListResolutionCallback: SupportedLocales.resolve,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: router,
      // Above the router, so the web core's problems show over every screen:
      // another tab can hold the core at the sign-in as well as after it
      // (FR-CF-12). "Use a server instead" leaves local data where it is.
      //
      // The backup reminder sits under it, over every screen as well: in local
      // mode on the web the data is only in this browser (FR-CF-13).
      //
      // And what a data move ended in once it has left the server — the move
      // up refused and the device back in local mode — over the sign-in it
      // left the user at (FR-BL-14).
      //
      // The local copy's host keeps a copy this device holds open and syncing
      // while the app runs (FR-SY-08); without a copy it does nothing. Beside
      // it, another account's sign-in held over the copy asks the copy's
      // account what happens to it, over every screen (UC-60 AF-04).
      //
      // Outermost, drawing nothing, the window class every screen and overlay
      // draws in: compact below the wide layout, expanded from it. The shell
      // publishes the same class again around its own screens; this one is
      // for what is drawn outside it — the signed-out screens, the not-found
      // screen, the screens that stand in for the shell and these overlays.
      builder: (context, child) => BifrostWindowClassScope(
        windowClass: windowClassOf(MediaQuery.sizeOf(context).width),
        child: CoreProblemNotice(
          onUseServer: () => router.go(Routes.setup),
          child: BackupReminderBanner(
            onSaveArchive: () => router.go(Routes.privacy),
            child: LocalCopyHost(
              child: HeldSignInNotice(
                child: DataMoveOutcomeNotice(
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
