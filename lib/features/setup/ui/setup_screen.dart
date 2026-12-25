/// The setup screen (UC-01, steps 4-7).
///
/// The first screen a user without a configured instance sees, and the only one
/// reachable before there is somewhere to send requests. It offers exactly the
/// paths this installation can actually take: an instance address always, and
/// local mode only where the core is present and loads (`AF-03`).
///
/// On success the screen calls [SetupScreen.onComplete] and the router moves the
/// user on. It cannot leave that to the guard: setup is reachable while the
/// instance is resolved too (from the local sign-in, to choose a server), and
/// an anonymous route is admitted whatever the mode. The setup state starts
/// fresh each time the screen opens, so a completion is always a change.
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/web/storage_safety.dart';
import '../../../shared/widgets/entry_page.dart';
import '../../billing/data/billing_repository.dart';
import '../../data_safety/ui/web_risk_statement.dart';
import '../state/setup_controller.dart';

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({this.onComplete, super.key});

  /// Called when an instance or local mode has been chosen.
  final VoidCallback? onComplete;

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _address = TextEditingController();

  @override
  void initState() {
    super.initState();
    // The controller outlives the screen; a state left by an earlier visit
    // (SetupComplete) would swallow the next completion, which is only seen
    // as a change.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(setupControllerProvider.notifier).reset();
    });
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _submit() {
    unawaited(
      ref.read(setupControllerProvider.notifier).useAddress(_address.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(setupControllerProvider, (_, next) {
      if (next is SetupComplete) widget.onComplete?.call();
    });
    final state = ref.watch(setupControllerProvider);
    final instance = ref.watch(instanceConfigProvider);
    final isWeb = ref.watch(isWebProvider);
    // FR-BL-01: the build's own instance, when it names one and takes
    // payments. A build that names none has no plans to show here.
    final offersPlans =
        ref.watch(appConfigProvider).hasDefaultInstance &&
        (ref.watch(offerProvider).value?.paymentsEnabled ?? false);
    final theme = Theme.of(context);

    return Scaffold(
      body: EntryPage(
        title: const Text('Where to keep your data'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Fortuna keeps your data on this device, or on an instance '
              'you name.',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),

            // AF-03: offered only where it can work, and first, because
            // local mode is the default (FR-CF-11). Not on a browser that
            // cannot run the core, nor on a desktop or Android
            // installation without it. Nor while this device holds a
            // copy of a server's data (A73): the copy is ended first.
            if (instance.offlineAvailable && !instance.holdsLocalCopy) ...[
              OutlinedButton.icon(
                key: const Key('setup.offline'),
                onPressed: state.isBusy
                    ? null
                    : () => unawaited(
                        ref
                            .read(setupControllerProvider.notifier)
                            .useLocalMode(),
                      ),
                icon: const Icon(Icons.cloud_off_outlined),
                label: const Text('Use this device only'),
              ),
              const SizedBox(height: 8),
              // FR-CF-16: a browser's storage is not the device's, and
              // the browser may clear it, which is said where the choice
              // is made.
              if (isWeb)
                const WebRiskStatement(key: Key('setup.webRisk'))
              else
                Text(
                  'Your data stays on this device. No server, no network.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              const SizedBox(height: 24),
              const _OrDivider(),
              const SizedBox(height: 16),
            ],

            Text(
              'Connect to an instance',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('setup.address'),
              controller: _address,
              enabled: !state.isBusy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Instance address',
                hintText: 'https://fortuna.example',
                border: const OutlineInputBorder(),
                // AF-01 shows here rather than in a banner: the address is
                // what is wrong, so the message belongs against the field.
                errorText: state is SetupRejected ? state.reason : null,
              ),
              onChanged: (_) =>
                  ref.read(setupControllerProvider.notifier).reset(),
              onSubmitted: (_) => state.isBusy ? null : _submit(),
            ),
            const SizedBox(height: 16),

            FilledButton(
              key: const Key('setup.connect'),
              onPressed: state.isBusy ? null : _submit,
              child: state.isBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Connect'),
            ),

            if (offersPlans)
              TextButton(
                key: const Key('setup.plans'),
                onPressed: () => context.push<void>(Routes.plans),
                child: const Text('See plans'),
              ),

            if (state is SetupIncompatible) ...[
              const SizedBox(height: 16),
              _IncompatibleNotice(state: state),
            ],

            if (state is SetupUnreachable ||
                state is SetupOfflineUnavailable) ...[
              const SizedBox(height: 16),
              _ProblemNotice(message: state.message ?? ''),
            ],

            // The web core could not be reached in time: a connection
            // problem, not a broken installation, so it says what to try.
            if (instance.offlineUnreachable) ...[
              const SizedBox(height: 24),
              const _ProblemNotice(
                message:
                    'Local mode could not start: Fortuna could not reach '
                    'its local core in time. Check your connection, then '
                    'reload the page.',
              ),
            ]
            // AF-04: the installation meant to work offline and cannot (a
            // core that will not load, or a remembered local mode that
            // could not start), so it says so — and the connected paths
            // above remain on offer.
            else if (instance.offlineFailed) ...[
              const SizedBox(height: 24),
              const _ProblemNotice(
                message:
                    'Local mode could not start: this installation\'s '
                    'Fortuna core could not be loaded. Connect to an '
                    'instance instead.',
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// `AF-05`. Names both contracts, because "incompatible" without the two
/// versions gives the user nothing to act on.
class _IncompatibleNotice extends StatelessWidget {
  const _IncompatibleNotice({required this.state});

  final SetupIncompatible state;

  @override
  Widget build(BuildContext context) {
    final service = state.service;
    final named = service != null && service.trim().isNotEmpty
        ? ' It calls itself "${service.trim()}".'
        : '';

    return _Notice(
      icon: Icons.error_outline,
      message:
          'That instance speaks contract ${state.compatibility.reportedOrUnknown}, '
          'and this application was built for ${state.compatibility.expected}. '
          'Update whichever is older before continuing.$named',
    );
  }
}

class _ProblemNotice extends StatelessWidget {
  const _ProblemNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) =>
      _Notice(icon: Icons.cloud_off_outlined, message: message);
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = BifrostColors.of(context);

    // The icon in the error's colour and the words in the text colour, on
    // the error's tint.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.tint(colors.error),
        borderRadius: BorderRadius.circular(BifrostRadius.card),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BifrostSpace.s16,
          vertical: BifrostSpace.s12,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: BifrostSpace.s20, color: colors.error),
            const SizedBox(width: BifrostSpace.s12),
            Expanded(
              child: Text(message, style: TextStyle(color: colors.text)),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(child: Divider()),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: BifrostSpace.s12),
        child: Text(
          'or',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: BifrostColors.of(context).muted),
        ),
      ),
      const Expanded(child: Divider()),
    ],
  );
}
