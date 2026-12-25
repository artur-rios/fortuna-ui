/// Administration → Users: who holds what, and grants (UC-54, FR-BL-18).
///
/// Names, addresses, creation dates and subscription facts only: no amount
/// and no financial record appears here (FR-AD-03). Where the instance takes
/// no payments the screen shows nothing of billing and asks the API for
/// nothing (FR-BL-02, BR-43).
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/supported_locales.dart';
import '../../../core/network/paging.dart';
import '../../../core/result/result.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/clock.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../../shared/widgets/page_bar.dart';
import '../../billing/data/billing_repository.dart';
import '../../billing/domain/billing_users.dart';
import '../../billing/domain/plans.dart';
import '../../billing/domain/subscription.dart';
import '../../billing/state/billing_refusals.dart';
import '../../preferences/state/preferences_controller.dart';
import '../../session/ui/sign_out_action.dart';
import '../state/users_controller.dart';

class UsersScreen extends ConsumerStatefulWidget {
  const UsersScreen({super.key});

  @override
  ConsumerState<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends ConsumerState<UsersScreen> {
  String? _notice;

  @override
  Widget build(BuildContext context) {
    final offer = ref.watch(offerProvider);
    final session = ref.watch(sessionProvider);
    final allowed =
        (offer.value?.paymentsEnabled ?? false) &&
        session is SignedIn &&
        session.role == Role.instanceAdministrator;

    // Only the first read waits: the offer is read again on every resume,
    // every hour and after a coded refusal, and the list (with its notice)
    // is kept while it is.
    if (offer.isLoading && !offer.hasValue) {
      return Scaffold(
        appBar: bifrostPageBar(context, AppBar(title: const Text('Users'))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!allowed) {
      return Scaffold(
        appBar: bifrostPageBar(
          context,
          AppBar(title: const Text('Administration')),
        ),
        body: const BifrostEmptyState(
          icon: Icons.group_outlined,
          title: 'Nothing to show here.',
        ),
      );
    }

    final users = ref.watch(usersProvider);
    final tag = SupportedLocales.tagOf(ref.watch(preferencesProvider).locale);

    return Scaffold(
      appBar: bifrostPageBar(
        context,
        AppBar(
          title: const Text('Users'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh',
              onPressed: () => ref.invalidate(usersProvider),
            ),
            const SignOutAction(),
          ],
        ),
      ),
      bottomNavigationBar: switch (users.value) {
        final PagedList<UserSummary> page => PageBar(
          page: page,
          keyPrefix: 'billing.users.pager',
          singular: 'user',
          plural: 'users',
          onGoTo: ref.read(usersPageProvider.notifier).goTo,
        ),
        _ => null,
      },
      body: users.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => BifrostErrorState(
          title: error is UsersUnavailable
              ? error.message
              : 'The users could not be read.',
          action: FilledButton(
            key: const Key('billing.users.retry'),
            onPressed: () => ref.invalidate(usersProvider),
            child: const Text('Try again'),
          ),
        ),
        // The rows on the page's keyline, where the title starts.
        data: (page) => ListView(
          padding: EdgeInsets.symmetric(horizontal: context.bifrostPageInset),
          children: [
            // Kept when the page it was given on is left empty.
            if (_notice != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: BifrostSpace.s16),
                child: Text(_notice!, key: const Key('billing.users.notice')),
              ),
            if (page.isEmpty)
              const BifrostEmptyState(
                icon: Icons.group_outlined,
                title: 'There are no users.',
              ),
            for (final user in page.items)
              _UserRow(
                user: user,
                tag: tag,
                onGrant: () => _grant(user),
                onRemove: () => _remove(user),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _grant(UserSummary user) async {
    final granted = await showAppDialogRoute<bool>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (_) => _GrantDialog(user: user),
    );
    if (granted != true || !mounted) return;
    setState(() => _notice = null);
    ref.invalidate(usersProvider);
  }

  Future<void> _remove(UserSummary user) async {
    final deletes = await showAppDialogRoute<_Removed>(
      context: context,
      size: BifrostDialogSize.confirmation,
      builder: (_) => _RemoveDialog(user: user),
    );
    if (deletes == null || !mounted) return;
    final tag = SupportedLocales.tagOf(ref.read(preferencesProvider).locale);
    final when = deletes.dataDeletesAt;
    setState(() {
      _notice = when == null
          ? '${_nameOf(user)} no longer has a grant. Their data is deleted '
                '30 days later unless they subscribe.'
          : '${_nameOf(user)} no longer has a grant. The server deletes '
                'their data on ${DateFormat.yMMMd(tag).format(when.toLocal())} '
                'unless they subscribe.';
    });
    ref.invalidate(usersProvider);
  }
}

String _nameOf(UserSummary user) =>
    user.displayName.isEmpty ? user.email : user.displayName;

String _subscriptionText(UserSummary user, String tag) {
  final subscription = user.subscription;
  // The API sends none when the user has never held a subscription.
  if (subscription == null) return 'No subscription';
  final state = switch (subscription.state) {
    SubscriptionStateKind.active => 'Active',
    SubscriptionStateKind.pastDue => 'Past due',
    SubscriptionStateKind.suspended => 'Suspended',
    SubscriptionStateKind.ended => 'Ended',
    // A value this app does not know is unknown, not "none".
    null => 'state unknown',
  };
  final source = switch (subscription.source) {
    SubscriptionSource.grant => 'Granted',
    SubscriptionSource.paid => 'Paid',
    null => 'source unknown',
  };
  final plan = subscription.plan == null
      ? 'plan unknown'
      : subscription.plan!.label;
  final end = subscription.endsAt;
  return [
    plan,
    source,
    state,
    if (end != null) 'until ${DateFormat.yMMMd(tag).format(end.toLocal())}',
  ].join(' · ');
}

class _UserRow extends StatelessWidget {
  const _UserRow({
    required this.user,
    required this.tag,
    required this.onGrant,
    required this.onRemove,
  });

  final UserSummary user;
  final String tag;
  final VoidCallback onGrant;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final id = user.id;
    final created = user.createdAt;
    // On a phone the buttons go under the text, at the row's end, so the
    // text keeps the row's width; wider, they sit beside it. One tree at
    // every width, so nothing is lost as the window changes, and the text
    // is read before the buttons either way.
    final compact = context.bifrostWindowClass == BifrostWindowClass.compact;
    return Flex(
      direction: compact ? Axis.vertical : Axis.horizontal,
      crossAxisAlignment: compact
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.center,
      children: [
        Flexible(
          flex: compact ? 0 : 1,
          child: ListTile(
            key: Key('billing.users.$id'),
            contentPadding: EdgeInsets.zero,
            isThreeLine: true,
            title: Text(_nameOf(user), key: Key('billing.users.$id.name')),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(user.email, key: Key('billing.users.$id.email')),
                if (created != null)
                  Text(
                    'Created ${DateFormat.yMMMd(tag).format(created.toLocal())}',
                    key: Key('billing.users.$id.created'),
                  ),
                Text(
                  _subscriptionText(user, tag),
                  key: Key('billing.users.$id.subscription'),
                ),
              ],
            ),
          ),
        ),
        Wrap(
          spacing: BifrostSpace.s8,
          children: [
            OutlinedButton(
              key: Key('billing.users.$id.grant'),
              onPressed: onGrant,
              child: const Text('Grant'),
            ),
            // An ended grant has nothing left to remove (the API refuses it).
            if (user.subscription
                case UserSubscription(
                  source: SubscriptionSource.grant,
                  :final state,
                )
                when state != SubscriptionStateKind.ended)
              TextButton(
                key: Key('billing.users.$id.remove'),
                onPressed: onRemove,
                child: const Text('Remove grant'),
              ),
          ],
        ),
      ],
    );
  }
}

class _GrantDialog extends ConsumerStatefulWidget {
  const _GrantDialog({required this.user});

  final UserSummary user;

  @override
  ConsumerState<_GrantDialog> createState() => _GrantDialogState();
}

class _GrantDialogState extends ConsumerState<_GrantDialog> {
  PlanId _plan = PlanId.sync;
  bool _noEnd = true;
  DateTime? _date;
  bool _busy = false;
  String? _error;

  Future<void> _pick() async {
    final today = ref.now();
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    // A grant that ends in the past is refused here, not sent.
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? tomorrow,
      firstDate: tomorrow,
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _confirm() async {
    final date = _date;
    if (!_noEnd && date == null) return;
    // The grant runs to the end of the chosen day.
    final until = _noEnd
        ? null
        : DateTime(date!.year, date.month, date.day, 23, 59, 59).toUtc();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(billingRepositoryProvider)
          .grant(widget.user.id, _plan, until);
      if (!mounted) return;
      switch (result) {
        case Success<void>():
          Navigator.of(context).pop(true);
        case Failure<void>():
          final refusal = await ref.read(billingRefusalProvider)(result);
          if (!mounted) return;
          setState(() {
            _error = refusal?.text ?? result.message;
            _busy = false;
          });
      }
    } on Object {
      if (!mounted) return;
      setState(() {
        _error = 'The grant could not be sent.';
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tag = SupportedLocales.tagOf(ref.watch(preferencesProvider).locale);
    final date = _date;
    return BifrostDialogLayout(
      title: 'Grant a plan to ${_nameOf(widget.user)}',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final plan in PlanId.values)
              ListTile(
                key: Key('billing.users.grant.plan.${plan.name}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _plan == plan
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                title: Text(plan.label),
                onTap: _busy ? null : () => setState(() => _plan = plan),
              ),
            SwitchListTile(
              key: const Key('billing.users.grant.noEnd'),
              contentPadding: EdgeInsets.zero,
              title: const Text('No end'),
              value: _noEnd,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _noEnd = value),
            ),
            if (!_noEnd)
              OutlinedButton(
                key: const Key('billing.users.grant.pickDate'),
                onPressed: _busy ? null : _pick,
                child: Text(
                  date == null
                      ? 'Choose the end date'
                      : 'Ends ${DateFormat.yMMMd(tag).format(date)}',
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: BifrostSpace.s12),
                // The error's icon in its colour, the words in the text colour.
                child: Row(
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
                        _error!,
                        key: const Key('billing.users.grant.error'),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('billing.users.grant.cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('billing.users.grant.confirm'),
          onPressed: _busy ? null : _confirm,
          child: const Text('Grant'),
        ),
      ],
    );
  }
}

/// What removing a grant answered: when the server deletes the data.
class _Removed {
  const _Removed(this.dataDeletesAt);

  final DateTime? dataDeletesAt;
}

class _RemoveDialog extends ConsumerStatefulWidget {
  const _RemoveDialog({required this.user});

  final UserSummary user;

  @override
  ConsumerState<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends ConsumerState<_RemoveDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _confirm() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(billingRepositoryProvider)
          .removeGrant(widget.user.id);
      if (!mounted) return;
      switch (result) {
        case Success<DateTime?>(:final value):
          Navigator.of(context).pop(_Removed(value));
        case Failure<DateTime?>():
          final refusal = await ref.read(billingRefusalProvider)(result);
          if (!mounted) return;
          setState(() {
            _error = refusal?.text ?? result.message;
            _busy = false;
          });
      }
    } on Object {
      if (!mounted) return;
      setState(() {
        _error = 'The grant could not be removed.';
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => BifrostDialogLayout(
    title: 'Remove the grant of ${_nameOf(widget.user)}?',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'The user loses the server. Their data is deleted 30 days after '
          'the grant ends unless they subscribe.',
          key: Key('billing.users.remove.text'),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: BifrostSpace.s12),
            // The error's icon in its colour, the words in the text colour.
            child: Row(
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
                    _error!,
                    key: const Key('billing.users.remove.error'),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        key: const Key('billing.users.remove.cancel'),
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Keep the grant'),
      ),
      FilledButton(
        key: const Key('billing.users.remove.confirm'),
        onPressed: _busy ? null : _confirm,
        child: const Text('Remove grant'),
      ),
    ],
  );
}
