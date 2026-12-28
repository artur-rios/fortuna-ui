/// What the subscription allows, told across the signed-in screens (UC-52,
/// FR-BL-11, FR-BL-13).
///
/// [SubscriptionNotice] stands around the owner's screens: it shows the gate
/// in their place when the subscription does not admit the server, and a
/// banner above them for a late or overdue payment, or for an ended
/// subscription whose data the server still keeps. It says nothing where
/// payments are off or unknown, in local mode, to an administrator, or while
/// the subscription is in good standing (BR-43).
library;

import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/config/instance_config.dart';
import '../../../core/format/supported_locales.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/band_inset.dart';
import '../../../shared/widgets/entry_page.dart';
import '../../local_copy/state/keep_copy_controller.dart';
import '../../local_copy/ui/copy_sign_out_dialog.dart';
import '../../local_copy/ui/local_copy_texts.dart';
import '../../preferences/state/preferences_controller.dart';
import '../domain/subscription.dart';
import '../state/data_move_controller.dart';
import '../state/subscription_watch.dart';
import 'data_move_screens.dart';
import 'pay_now.dart';
import 'subscription_texts.dart';

/// Whether [location] stays reachable behind the gate: the plans, the
/// billing return pages, Settings (with Billing) and Privacy.
bool staysOpenBehindGate(String location) =>
    location == Routes.plans ||
    Routes.billingReturns.contains(location) ||
    location == Routes.settings ||
    location.startsWith('${Routes.settings}/') ||
    location == Routes.privacy;

/// Shows [child] (the owner's screens, for the route at [location]) unless the
/// subscription asks for a notice.
///
/// The subscription is read again when the application comes back to the
/// front and every hour, as the backup reminder is decided again; a `402`
/// anywhere and a change of session read it too
/// ([subscriptionWatchProvider]).
class SubscriptionNotice extends ConsumerStatefulWidget {
  const SubscriptionNotice({
    required this.location,
    required this.child,
    super.key,
  });

  /// How often the subscription is read again while the app stays open.
  static const recheckEvery = Duration(hours: 1);

  final String location;
  final Widget child;

  @override
  ConsumerState<SubscriptionNotice> createState() => _SubscriptionNoticeState();
}

class _SubscriptionNoticeState extends ConsumerState<SubscriptionNotice> {
  late final AppLifecycleListener _lifecycle;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    // On the web, Flutter reports a tab coming back into view as a resume.
    _lifecycle = AppLifecycleListener(onResume: _recheck);
    _timer = Timer.periodic(SubscriptionNotice.recheckEvery, (_) => _recheck());
  }

  void _recheck() {
    if (mounted) ref.invalidate(subscriptionWatchProvider);
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // UC-61 AF-01: subscribed again before the copy was kept. The keep not
    // begun in the core is left, and sync goes on.
    ref.listen(subscriptionWatchProvider, (previous, next) {
      final was = previous?.value;
      final now = next.value;
      final session = ref.read(sessionProvider);
      // The gate was the signed-in account's; what lifts it may carry no
      // subject (nothing to say).
      if (was != null &&
          now != null &&
          was.kind == SubscriptionNoticeKind.gate &&
          now.kind != SubscriptionNoticeKind.gate &&
          session is SignedIn &&
          was.subject == session.subjectReference &&
          (now.subject == null || now.subject == was.subject)) {
        ref.read(keepCopyControllerProvider.notifier).subscribedAgain();
      }
    });
    // What was read for another account, while this one's is read, is
    // nothing: a gate or a banner never follows a user to another account.
    final subject = switch (ref.watch(sessionProvider)) {
      SignedIn(:final subjectReference) => subjectReference,
      _ => null,
    };
    final read = ref.watch(subscriptionWatchProvider).value;
    final watch = read != null && read.subject == subject
        ? read
        : SubscriptionWatch.none;
    final location = widget.location;
    final open = staysOpenBehindGate(location);

    if (watch.kind == SubscriptionNoticeKind.gate && !open) {
      return _Gate(watch: watch);
    }

    final banner = switch (watch.kind) {
      SubscriptionNoticeKind.pastDue => const _Banner(
        key: Key('billing.notice.banner'),
        textKey: Key('billing.notice.late'),
        text: 'Your payment is late. Moneta is retrying it.',
      ),
      SubscriptionNoticeKind.suspended => const _Banner(
        key: Key('billing.notice.banner'),
        textKey: Key('billing.notice.overdue'),
        text: 'Your payment is overdue, so bank synchronizations are paused.',
        payNow: true,
      ),
      // Over the screens that stay open: where the gate stands, it says it.
      SubscriptionNoticeKind.gate when watch.endedAndKept => _Banner(
        key: const Key('billing.notice.banner'),
        textKey: const Key('billing.notice.ended'),
        text: _endedText(context, ref, watch.status!),
        takeData: true,
        seePlans: true,
      ),
      _ => null,
    };
    if (banner == null) return widget.child;

    return Column(
      children: [
        banner,
        Expanded(
          // Keyed so the screens keep their state as the banner comes and
          // goes.
          key: const ValueKey('billing.notice.child'),
          child: MediaQuery.removePadding(
            context: context,
            // The banner takes the top inset.
            removeTop: true,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

String _dateOf(WidgetRef ref, DateTime date) => DateFormat.yMMMd(
  SupportedLocales.tagOf(ref.watch(preferencesProvider).locale),
).format(date.toLocal());

/// Whether this tab holds a local copy of the signed-in account's data: the
/// copy is then kept as a local account (UC-61), in place of taking the
/// server's data, which a device holding a copy can't (FR-BL-16).
bool _keepsCopy(WidgetRef ref) {
  final instance = ref.watch(instanceConfigProvider);
  final session = ref.watch(sessionProvider);
  return instance.holdsLocalCopy &&
      session is SignedIn &&
      instance.localCopy?.subject == session.subjectReference &&
      !ref.watch(copyHeldElsewhereProvider);
}

/// Whether another tab holds this device's copy: this tab can neither keep
/// it nor take the server's data into local mode (A65).
bool _copyElsewhere(WidgetRef ref) =>
    ref.watch(instanceConfigProvider.select((i) => i.holdsLocalCopy)) &&
    ref.watch(copyHeldElsewhereProvider);

/// UC-61: *Keep this device's copy*.
class _KeepCopy extends ConsumerWidget {
  const _KeepCopy({this.outlined = false});

  final bool outlined;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void keep() =>
        unawaited(ref.read(keepCopyControllerProvider.notifier).begin());
    const label = Text(keepThisDevicesCopyLabel);
    const key = Key('localCopy.keep');
    return outlined
        ? OutlinedButton(key: key, onPressed: keep, child: label)
        : TextButton(key: key, onPressed: keep, child: label);
  }
}

/// FR-BL-13's ended text, as Settings → Billing says it.
String _endedText(BuildContext context, WidgetRef ref, SubscriptionStatus s) =>
    subscriptionEndedText(s, (at) => _dateOf(ref, at));

class _Banner extends ConsumerWidget {
  const _Banner({
    required this.textKey,
    required this.text,
    this.payNow = false,
    this.takeData = false,
    this.seePlans = false,
    super.key,
  });

  final Key textKey;
  final String text;
  final bool payNow;
  final bool takeData;
  final bool seePlans;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BifrostColors.of(context);
    return Material(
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
            BifrostSpace.s4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: BifrostSpace.s8),
                // The error's icon in its colour, the words in the text
                // colour: never colour alone.
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: BifrostSpace.s20,
                      color: colors.error,
                    ),
                    const SizedBox(width: BifrostSpace.s12),
                    Expanded(
                      child: Semantics(
                        container: true,
                        liveRegion: true,
                        child: Text(
                          text,
                          key: textKey,
                          style: TextStyle(color: colors.text),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: BifrostSpace.s8,
                  children: [
                    if (payNow) const _PayNow(),
                    if (takeData && _keepsCopy(ref))
                      const _KeepCopy()
                    else if (takeData && !_copyElsewhere(ref))
                      TextButton(
                        key: const Key('billing.notice.takeData'),
                        onPressed: () => unawaited(_takeData(context)),
                        child: const Text('Take my data'),
                      ),
                    if (seePlans)
                      TextButton(
                        key: const Key('billing.notice.plans'),
                        onPressed: () => context.go(Routes.plans),
                        child: const Text('See plans'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PayNow extends ConsumerWidget {
  const _PayNow();

  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton(
    key: const Key('billing.notice.payNow'),
    onPressed: () {
      final messenger = ScaffoldMessenger.maybeOf(context);
      openCustomerArea(
        ref,
        onRefused: (message) =>
            messenger?.showSnackBar(SnackBar(content: Text(message))),
      );
    },
    child: const Text('Pay now'),
  );
}

Future<void> _takeData(BuildContext context) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => DataMoveScreen(
          kind: DataMoveKind.takeDown,
          onFinished: () => Navigator.of(context).pop(),
        ),
      ),
    );

/// FR-BL-11: in place of the owner's screens, the plans, the way to subscribe,
/// the way to take the server's data while it is kept (in a local copy, the
/// way to keep the copy, UC-61), and the way out.
class _Gate extends ConsumerWidget {
  const _Gate({required this.watch});

  final SubscriptionWatch watch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = watch.status;
    final text = watch.endedAndKept
        ? _endedText(context, ref, status!)
        : status?.state == SubscriptionStateKind.ended
        ? 'Your subscription has ended.'
        : "Using your account on Fortuna's server needs a subscription.";

    // In place of the shell: one question in the middle of the window, in
    // the entry screens' frame.
    return Scaffold(
      appBar: entryPageBar(
        context,
        title: const Text('Subscription'),
        automaticallyImplyLeading: false,
      ),
      body: EntryPage(
        child: Column(
          key: const Key('billing.notice.gate'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text, key: const Key('billing.notice.gateText')),
            const SizedBox(height: BifrostSpace.s8),
            const Text('Everything else in Fortuna is free on this device.'),
            const SizedBox(height: BifrostSpace.s24),
            FilledButton(
              key: const Key('billing.notice.plans'),
              onPressed: () => context.go(Routes.plans),
              child: const Text('See plans'),
            ),
            if (_copyElsewhere(ref)) ...[
              // A65: the copy is another tab's to keep.
              const SizedBox(height: BifrostSpace.s8),
              const Text(
                copyHeldElsewhere,
                key: Key('localCopy.heldElsewhere'),
              ),
            ] else if (_keepsCopy(ref)) ...[
              const SizedBox(height: BifrostSpace.s8),
              const _KeepCopy(outlined: true),
            ] else if (watch.endedAndKept) ...[
              const SizedBox(height: BifrostSpace.s8),
              OutlinedButton(
                key: const Key('billing.notice.takeData'),
                onPressed: () => unawaited(_takeData(context)),
                child: const Text('Take my data'),
              ),
            ],
            // Billing only says something to an account that holds a
            // subscription: one that never did subscribes from the plans.
            if (status?.hasSubscription ?? false) ...[
              const SizedBox(height: BifrostSpace.s8),
              TextButton(
                key: const Key('billing.notice.billing'),
                onPressed: () => context.go(Routes.settingsBilling),
                child: const Text('Billing'),
              ),
            ],
            const SizedBox(height: BifrostSpace.s8),
            TextButton(
              key: const Key('billing.notice.signOut'),
              onPressed: () => unawaited(_signOut(context, ref)),
              child: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
  }

  /// UC-12, and UC-60 on a device keeping a copy: the copy is erased first.
  Future<void> _signOut(BuildContext context, WidgetRef ref) =>
      signOutOfDevice(context, ref);
}
