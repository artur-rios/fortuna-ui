/// The web core's problems a user has to act on, over every screen
/// (FR-CF-12, UC-01 AF-11).
///
/// Two of the web worker's problems are not this request's but the
/// installation's: another tab holds the core, or the browser will not give it
/// storage (a private window). Every screen would fail the same way, so they
/// are said once, above whichever screen is shown — the sign-in included,
/// which is where both usually surface — with the one thing that helps.
///
/// A crash is not here: the next request starts the core again, so the
/// request that failed says so itself.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/bindings/core_dispatcher.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/ffi_transport.dart';
import '../../../core/network/offline_capabilities.dart';
import '../../../shared/widgets/band_inset.dart';

/// Shows [child], with the core's problem above it while there is one.
class CoreProblemNotice extends ConsumerStatefulWidget {
  const CoreProblemNotice({
    required this.child,
    required this.onUseServer,
    super.key,
  });

  /// The application's screens.
  final Widget child;

  /// Goes to setup, where an instance can be chosen. Local data is left as
  /// it is.
  final VoidCallback onUseServer;

  @override
  ConsumerState<CoreProblemNotice> createState() => _CoreProblemNoticeState();
}

class _CoreProblemNoticeState extends ConsumerState<CoreProblemNotice> {
  /// The problem on show, or `null` when there is none (or it was answered).
  CoreUnavailableKind? _shown;

  /// The dispatcher has already stopped its worker, which released the other
  /// tab's lock or the storage it was refused. A new dispatcher starts a new
  /// worker at its first call, and rebuilds every provider over it, so the
  /// screen underneath asks again; the capabilities are asked for at once, so
  /// a tab that still holds the core is reported again without waiting for a
  /// screen to ask.
  void _tryAgain() {
    setState(() => _shown = null);
    ref.invalidate(coreDispatcherProvider);
    ref.read(coreCapabilitiesProvider.future).ignore();
  }

  void _useServer() {
    setState(() => _shown = null);
    widget.onUseServer();
  }

  @override
  Widget build(BuildContext context) {
    // Only a report counts: while the provider restarts after "Try again" it
    // still carries the problem it had, which is no longer current.
    ref.listen(coreProblemProvider, (_, next) {
      // The tab works on the server only while another holds the copy's core
      // (FR-SY-15): no banner, the copy's own indicator says so.
      if (ref.read(instanceConfigProvider).holdsLocalCopy &&
          next.value == CoreUnavailableKind.openElsewhere) {
        return;
      }
      if (next case AsyncData(:final value)
          when value == CoreUnavailableKind.openElsewhere ||
              value == CoreUnavailableKind.storageUnavailable) {
        setState(() => _shown = value);
      }
    });

    final shown = _shown;

    return Column(
      children: [
        if (shown != null)
          _Banner(kind: shown, onTryAgain: _tryAgain, onUseServer: _useServer),
        Expanded(
          // Keyed so the screens keep their state as the banner comes and
          // goes.
          key: const ValueKey('core.problem.child'),
          child: MediaQuery.removePadding(
            context: context,
            // The banner takes the top inset.
            removeTop: shown != null,
            // A semantics container of its own: a route blocks the semantics
            // of what was painted before it in its container, which would
            // otherwise take the banner above out of the semantics tree.
            child: Semantics(container: true, child: widget.child),
          ),
        ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.kind,
    required this.onTryAgain,
    required this.onUseServer,
  });

  final CoreUnavailableKind kind;
  final VoidCallback onTryAgain;
  final VoidCallback onUseServer;

  @override
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);
    final openElsewhere = kind == CoreUnavailableKind.openElsewhere;

    return Material(
      // The error's tint, its icon in its colour, the words in the text
      // colour.
      color: colors.tint(colors.error),
      child: SafeArea(
        bottom: false,
        child: Padding(
          // From the shell's edge: the page's inset on a phone, where the
          // panels start from the wide layout up.
          padding: EdgeInsets.fromLTRB(
            bandInset(context),
            BifrostSpace.s12,
            BifrostSpace.s8,
            BifrostSpace.s12,
          ),
          child: Row(
            children: [
              Icon(
                openElsewhere ? Icons.tab_outlined : Icons.storage_outlined,
                size: BifrostSpace.s20,
                color: colors.error,
              ),
              const SizedBox(width: BifrostSpace.s12),
              Expanded(
                // Its own node, announced when it appears, so assistive
                // technology hears what every screen below now depends on.
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  child: Text(
                    coreProblemMessage(kind)!,
                    key: Key(
                      openElsewhere
                          ? 'core.openElsewhere'
                          : 'core.storageUnavailable',
                    ),
                    style: TextStyle(color: colors.text),
                  ),
                ),
              ),
              const SizedBox(width: BifrostSpace.s8),
              TextButton(
                onPressed: openElsewhere ? onTryAgain : onUseServer,
                child: Text(
                  openElsewhere ? 'Try again' : 'Use a server instead',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
