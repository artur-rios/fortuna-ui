/// Holds the application back until restoration has finished (UC-11).
///
/// This is what makes step 3 of the main flow true — "verifies the token
/// **before** presenting any screen that depends on it". Without it the router
/// would build a screen against a session that is still being checked, and the
/// user would see their overview flicker into a sign-in page.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/session_restore_controller.dart';

class StartupGate extends ConsumerStatefulWidget {
  const StartupGate({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends ConsumerState<StartupGate> {
  @override
  void initState() {
    super.initState();
    // Deferred to after the first frame: restore() writes provider state, and
    // doing that during a build is what produces the "modified a provider while
    // widgets were building" error.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(sessionRestoreProvider.notifier).restore());
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionRestoreProvider);

    return switch (state) {
      SessionRestoreInProgress() => const _RestoringScreen(),
      SessionRestoreFailed(
        :final message,
        :final canRetry,
        :final openElsewhere,
      ) =>
        _FailedScreen(
          message: message,
          canRetry: canRetry,
          // The open-elsewhere message names its action "Try again".
          retryLabel: openElsewhere ? 'Try again' : 'Retry',
          onRetry: () =>
              unawaited(ref.read(sessionRestoreProvider.notifier).restore()),
        ),
      SessionRestoreComplete() => widget.child,
    };
  }
}

/// Deliberately plain, and deliberately not a spinner over an empty overview:
/// nothing that depends on a session is built while one is being checked.
class _RestoringScreen extends StatelessWidget {
  const _RestoringScreen();

  @override
  Widget build(BuildContext context) => _StartupApp(
    builder: (context) => const Scaffold(
      body: Center(
        child: SizedBox(
          width: 32,
          height: 32,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
      ),
    ),
  );
}

/// `AF-03`, and a core open in another tab. Says which happened, and offers a
/// retry only where one could help — an offer to retry something that will
/// fail identically is worse than no offer. Storage that can't be used
/// (`AF-04`) never stops here: the restore goes on to sign-in.
class _FailedScreen extends StatelessWidget {
  const _FailedScreen({
    required this.message,
    required this.canRetry,
    required this.onRetry,
    this.retryLabel = 'Retry',
  });

  final String message;
  final bool canRetry;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => _StartupApp(
    builder: (context) => Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_outlined, size: 40),
                const SizedBox(height: 16),
                Text(
                  'Could not restore your session',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
                if (canRetry) ...[
                  const SizedBox(height: 24),
                  FilledButton(onPressed: onRetry, child: Text(retryLabel)),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// What the start-up screens are shown in: a [MaterialApp] for its theme,
/// media query, localizations, shortcuts and scaffold messenger, given a
/// [MaterialApp.builder] and no home or routes, so that it builds no
/// [Navigator] (#162).
///
/// An application's Navigator starts at the platform's default route, which is
/// the address the application was opened at: an emailed link with its token
/// (`/verify-email?token=…`). A debug build logs that address when no route
/// matches it, token and all; and on the web the Navigator switches the
/// browser to its single-entry history and reports its route, which leaves a
/// stray history entry at `/` on every load. These screens are not places
/// anyone navigates to, so they have no route to start at or report.
///
/// What the Navigator gave them is put back by hand where they need it: the
/// focus scope [WidgetsApp] wraps around its Navigator, which autofocuses, so
/// that Tab reaches Retry and Enter or Space presses it; and the edge
/// behaviour a page's route gives it, leaving the Flutter view on the web.
/// Without a Navigator there is also no [Overlay], so nothing that needs one
/// may be added to these screens: a [Tooltip], an [IconButton] with a
/// tooltip, a menu, a dialog or [SelectableText].
class _StartupApp extends StatefulWidget {
  const _StartupApp({required this.builder});

  final WidgetBuilder builder;

  @override
  State<_StartupApp> createState() => _StartupAppState();
}

class _StartupAppState extends State<_StartupApp> {
  final _focus = FocusScopeNode(
    debugLabel: 'Start-up screen',
    traversalEdgeBehavior: kIsWeb
        ? TraversalEdgeBehavior.leaveFlutterView
        : TraversalEdgeBehavior.closedLoop,
  );

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    builder: (context, _) => FocusScope(
      node: _focus,
      autofocus: true,
      child: Builder(builder: widget.builder),
    ),
  );
}
