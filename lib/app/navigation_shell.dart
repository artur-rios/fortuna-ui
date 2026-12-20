/// The signed-in application's navigation (#111): every screen the signed-in
/// role may open, reachable on every platform without typing an address.
///
/// A wide window keeps the whole list in a drawer beside the screen. A compact
/// one shows the most used screens in a bottom bar, and the rest under
/// **More**. The destinations follow the guard's role split
/// (`route_guard.dart`): an account owner sees the financial application, an
/// instance administrator the administrative area, and both see settings and
/// privacy. Hiding a destination is never the protection (`FR-AD-07`): the
/// guard still refuses a route the role may not open.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session/session.dart';
import '../core/session/session_controller.dart';
import '../features/billing/data/billing_repository.dart';
import 'routes.dart';

/// One place the navigation leads to.
class Destination {
  const Destination(this.label, this.icon, this.route);

  final String label;
  final IconData icon;
  final String route;
}

/// What an account owner can open, in the order the navigation lists it.
const ownerDestinations = <Destination>[
  Destination('Overview', Icons.dashboard_outlined, Routes.home),
  Destination('Transactions', Icons.receipt_long_outlined, Routes.transactions),
  Destination('Recurring', Icons.event_repeat_outlined, Routes.recurring),
  Destination('Accounts', Icons.account_balance_outlined, Routes.accounts),
  Destination('Credit cards', Icons.credit_card_outlined, Routes.creditCards),
  Destination('Investments', Icons.trending_up, Routes.investments),
  Destination('Insight', Icons.insights_outlined, Routes.insight),
  Destination('Budgets', Icons.savings_outlined, Routes.budgets),
  Destination('Goals', Icons.flag_outlined, Routes.goals),
  Destination('Categories', Icons.category_outlined, Routes.categories),
  Destination('Labels', Icons.label_outline, Routes.labels),
  Destination('Imports', Icons.upload_file_outlined, Routes.imports),
  Destination('Connections', Icons.link, Routes.connections),
  Destination('Data sources', Icons.source_outlined, Routes.dataSources),
  Destination('Deleted records', Icons.delete_outline, Routes.deleted),
  Destination('Audit trail', Icons.history, Routes.audit),
  Destination('Settings', Icons.settings_outlined, Routes.settings),
  Destination('Privacy', Icons.privacy_tip_outlined, Routes.privacy),
];

/// What an instance administrator can open.
const administratorDestinations = <Destination>[
  Destination('Instance health', Icons.monitor_heart_outlined, Routes.admin),
  Destination('Settings', Icons.settings_outlined, Routes.settings),
  Destination('Privacy', Icons.privacy_tip_outlined, Routes.privacy),
];

/// What an administrator can open where the instance takes payments (FR-BL-18).
const administratorUsersDestination = Destination(
  'Users',
  Icons.group_outlined,
  Routes.adminUsers,
);

/// The destinations [role] may open. [paymentsEnabled] adds the
/// administrator's Users, which an instance without payments does not offer
/// (FR-BL-02, UC-54 AF-03).
List<Destination> destinationsFor(Role role, {bool paymentsEnabled = false}) =>
    role == Role.instanceAdministrator
    ? [
        ...administratorDestinations.take(1),
        if (paymentsEnabled) administratorUsersDestination,
        ...administratorDestinations.skip(1),
      ]
    : ownerDestinations;

/// The index in [destinations] of the one [location] is in, or null.
///
/// A screen under a destination selects it (`/credit-cards/7/statements` is
/// under **Credit cards**); the overview, at `/`, only on its own address.
int? selectedIndexOf(List<Destination> destinations, String location) {
  int? best;
  var bestLength = -1;
  for (var i = 0; i < destinations.length; i++) {
    final route = destinations[i].route;
    final matches = route == Routes.home
        ? location == Routes.home
        : location == route || location.startsWith('$route/');
    if (matches && route.length > bestLength) {
      best = i;
      bestLength = route.length;
    }
  }
  return best;
}

/// From this width the whole list stays open beside the screen.
const wideLayoutWidth = 840.0;

/// The width of that list: a drawer destination needs 288 for its indicator
/// and padding, and the longest label fits in what is left.
const drawerWidth = 304.0;

/// How many destinations the compact bottom bar shows before **More**.
const compactBarDestinations = 4;

/// Wraps every signed-in screen in the navigation for the signed-in role.
class NavigationShell extends ConsumerWidget {
  const NavigationShell({
    required this.location,
    required this.child,
    super.key,
  });

  /// The address being shown, to mark its destination.
  final String location;

  /// The screen being shown.
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    // The guard sends a signed-out request to sign-in before any shell is
    // built; this is only the moment between the two.
    if (session is! SignedIn) return child;

    final destinations = destinationsFor(
      session.role,
      paymentsEnabled: ref.watch(offerProvider).value?.paymentsEnabled ?? false,
    );
    final selected = selectedIndexOf(destinations, location);
    void open(int index) => context.go(destinations[index].route);

    if (MediaQuery.sizeOf(context).width >= wideLayoutWidth) {
      return Scaffold(
        body: Row(
          children: [
            SizedBox(
              width: drawerWidth,
              child: NavigationDrawer(
                selectedIndex: selected,
                onDestinationSelected: open,
                children: [
                  const SizedBox(height: 16),
                  for (final destination in destinations)
                    NavigationDrawerDestination(
                      icon: Icon(destination.icon),
                      label: Text(destination.label),
                    ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: child),
          ],
        ),
      );
    }

    final inBar = destinations.length <= compactBarDestinations + 1
        ? destinations
        : destinations.take(compactBarDestinations).toList();
    final hasMore = inBar.length < destinations.length;
    final barIndex = selected != null && selected < inBar.length
        ? selected
        : (hasMore ? inBar.length : 0);

    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: barIndex,
        onDestinationSelected: (index) => index < inBar.length
            ? open(index)
            : _showMore(context, destinations, selected),
        destinations: [
          for (final destination in inBar)
            NavigationDestination(
              icon: Icon(destination.icon),
              label: destination.label,
            ),
          if (hasMore)
            const NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
        ],
      ),
    );
  }

  Future<void> _showMore(
    BuildContext context,
    List<Destination> destinations,
    int? selected,
  ) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (var i = 0; i < destinations.length; i++)
            ListTile(
              leading: Icon(destinations[i].icon),
              title: Text(destinations[i].label),
              selected: i == selected,
              onTap: () {
                Navigator.of(sheetContext).pop();
                context.go(destinations[i].route);
              },
            ),
        ],
      ),
    ),
  );
}
