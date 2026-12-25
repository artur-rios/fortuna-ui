/// Subscribing around the Plans screen (UC-50): the explanation for a user in
/// local mode or signed out, the waiting view, and what went wrong.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../preferences/state/preferences_controller.dart';
import '../state/billing_controller.dart';
import '../state/data_move_controller.dart';
import '../state/plans_controller.dart';
import '../state/subscribe_controller.dart';
import 'data_move_screens.dart';
import 'plan_change.dart';
import 'plans_screen.dart';

class SubscribeFlow extends ConsumerStatefulWidget {
  const SubscribeFlow({
    required this.onSignIn,
    required this.onSignUp,
    super.key,
  });

  /// Where *Sign in* and *Sign up with an invitation* lead, once the device
  /// uses the server.
  final VoidCallback onSignIn;
  final VoidCallback onSignUp;

  @override
  ConsumerState<SubscribeFlow> createState() => _SubscribeFlowState();
}

class _SubscribeFlowState extends ConsumerState<SubscribeFlow> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Moneta confirms to the server while the user is in another tab or app:
    // coming back reads the subscription at once.
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.read(subscribeControllerProvider.notifier).resumed(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _go(VoidCallback destination) async {
    final ready = await ref
        .read(subscribeControllerProvider.notifier)
        .chooseSignIn();
    if (ready && mounted) destination();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(subscribeControllerProvider);
    final controller = ref.read(subscribeControllerProvider.notifier);

    // After the subscription is confirmed again: this device's copy (UC-50
    // AF-03), for as long as it lasts, and for the account it was offered
    // to only. The move-up offer (step 5) is the gate's, from what is stored.
    final session = ref.watch(sessionProvider);
    final move = moveStateShownTo(
      ref.watch(dataMoveControllerProvider),
      movedBy: ref.read(dataMoveControllerProvider.notifier).moveSubject,
      subject: session is SignedIn && session.mode != AppMode.local
          ? session.subjectReference
          : null,
    );
    if (move.kind == DataMoveKind.replaceServer) {
      return const DataMoveScreen(kind: DataMoveKind.replaceServer);
    }

    return switch (state) {
      SubscribeNeedsAccount() => _Explanation(
        onSignIn: () => _go(widget.onSignIn),
        onSignUp: () => _go(widget.onSignUp),
        onBack: controller.dismiss,
      ),
      SubscribeWaiting() => _Waiting(onStop: controller.stopWaiting),
      _ => PlansScreen(
        // Called synchronously from the tap: the controller begins the
        // checkout tab before anything is awaited.
        onSubscribe: controller.subscribe,
        // A subscriber's Change (UC-49 AF-05): FR-BL-09's confirmation, as
        // Settings → Billing asks it.
        onChange: (plan, period) => unawaited(
          changePlanConfirmed(
            context,
            ref,
            opened: switch (ref.read(plansProvider).value) {
              PlansShown(:final subscription) => subscription,
              _ => null,
            },
            plan: plan,
            period: period,
          ),
        ),
        notice:
            _changeNotice(ref.watch(billingControllerProvider)) ??
            _notice(state),
      ),
    };
  }

  /// What a plan change from here did, while it is the latest thing said.
  Widget? _changeNotice(BillingActionState action) {
    final tag = SupportedLocales.tagOf(ref.watch(preferencesProvider).locale);
    String date(DateTime at) => DateFormat.yMMMd(tag).format(at.toLocal());
    return switch (action) {
      BillingWorking() => const LinearProgressIndicator(
        key: Key('billing.plans.changing'),
      ),
      BillingChanged(:final plan, :final period, :final change) => Text(
        planChangedText(plan, period, change, date),
        key: const Key('billing.plans.changed'),
      ),
      // The error's icon beside the words, in the text colour.
      BillingRefused(:final message) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline,
            size: BifrostSpace.s20,
            color: BifrostColors.of(context).error,
          ),
          const SizedBox(width: BifrostSpace.s8),
          Expanded(
            child: Text(message, key: const Key('billing.plans.changeError')),
          ),
        ],
      ),
      _ => null,
    };
  }

  Widget? _notice(SubscribeState state) => switch (state) {
    SubscribeOpening() => const Text(
      'Opening the checkout…',
      key: Key('billing.subscribe.opening'),
    ),
    SubscribeStopped() => const Text(
      'Waiting has stopped. Fortuna has charged nothing. You can subscribe '
      'again whenever you like.',
      key: Key('billing.subscribe.stopped'),
    ),
    SubscribeFailed(:final failure) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.error_outline,
          size: BifrostSpace.s20,
          color: BifrostColors.of(context).error,
        ),
        const SizedBox(width: BifrostSpace.s8),
        Expanded(
          child: Text(
            failure.message,
            key: const Key('billing.subscribe.error'),
          ),
        ),
      ],
    ),
    SubscribeConfirmed() => const Text(
      'Your subscription is active.',
      key: Key('billing.subscribe.confirmed'),
    ),
    _ => null,
  };
}

class _Explanation extends StatelessWidget {
  const _Explanation({
    required this.onSignIn,
    required this.onSignUp,
    required this.onBack,
  });

  final VoidCallback onSignIn;
  final VoidCallback onSignUp;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: bifrostPageBar(context, AppBar(title: const Text('Subscribe'))),
    // On the page's keyline, at most a form's width.
    body: LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(
          context.bifrostPageInset,
          BifrostSpace.s24,
          math.max(
            context.bifrostPageInset,
            constraints.maxWidth -
                context.bifrostPageInset -
                BifrostSizes.formMax,
          ),
          BifrostSpace.s24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Subscribing needs an account on Fortuna\'s server. '
              'Everything else in Fortuna is free on this device.',
            ),
            const SizedBox(height: BifrostSpace.s8),
            const Text(
              "An account on Fortuna's server needs an invitation.",
              key: Key('billing.subscribe.invitation'),
            ),
            const SizedBox(height: BifrostSpace.s8),
            const Text(
              'Your data on this device stays as it is. If you cannot '
              'sign up, you can come back to it.',
            ),
            const SizedBox(height: BifrostSpace.s24),
            FilledButton(
              key: const Key('billing.subscribe.signIn'),
              onPressed: onSignIn,
              child: const Text('Sign in'),
            ),
            const SizedBox(height: BifrostSpace.s8),
            OutlinedButton(
              key: const Key('billing.subscribe.signUp'),
              onPressed: onSignUp,
              child: const Text('Sign up with an invitation'),
            ),
            TextButton(
              key: const Key('billing.subscribe.back'),
              onPressed: onBack,
              child: const Text('Back to the plans'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.onStop});

  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: bifrostPageBar(context, AppBar(title: const Text('Subscribe'))),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(BifrostSpace.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: BifrostSpace.s16),
            const Text(
              'Waiting for Moneta to confirm your payment…',
              key: Key('billing.subscribe.waiting'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: BifrostSpace.s16),
            OutlinedButton(
              key: const Key('billing.subscribe.stop'),
              onPressed: onStop,
              child: const Text('Stop waiting'),
            ),
          ],
        ),
      ),
    ),
  );
}
