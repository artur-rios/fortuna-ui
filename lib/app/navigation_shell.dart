/// The signed-in application's navigation (#111): every screen the signed-in
/// role may open, reachable on every platform without typing an address.
///
/// A wide window keeps the whole list in Bifrost's sidebar beside the screen.
/// A compact one shows the most used screens in a bottom bar, and the rest
/// under **More**. The destinations follow the guard's role split
/// (`route_guard.dart`): an account owner sees the financial application, an
/// instance administrator the administrative area, and both see settings and
/// privacy. Hiding a destination is never the protection (`FR-AD-07`): the
/// guard still refuses a route the role may not open.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session/session.dart';
import '../core/session/session_controller.dart';
import '../features/billing/data/billing_repository.dart';
import '../shared/widgets/brand.dart';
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

/// From this width the whole list stays open beside the screen, in Bifrost's
/// sidebar; below it the screen has Bifrost's bottom bar. Fortuna's one
/// layout threshold: the shell is Bifrost's compact class below it and its
/// expanded class from it, with no rail in between.
const wideLayoutWidth = 840.0;

/// How many destinations the compact bottom bar shows before **More**.
const compactBarDestinations = 4;

/// The window class Fortuna draws a window of [width] in.
BifrostWindowClass windowClassOf(double width) => width < wideLayoutWidth
    ? BifrostWindowClass.compact
    : BifrostWindowClass.expanded;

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
    final windowClass = windowClassOf(MediaQuery.sizeOf(context).width);
    final session = ref.watch(sessionProvider);
    // The guard sends a signed-out request to sign-in before any shell is
    // built; this is only the moment between the two, and Plans, which is
    // also open without a session. Nothing is drawn around it, but what it
    // draws follows the same threshold.
    if (session is! SignedIn) {
      return BifrostWindowClassScope(windowClass: windowClass, child: child);
    }

    final destinations = destinationsFor(
      session.role,
      paymentsEnabled: ref.watch(offerProvider).value?.paymentsEnabled ?? false,
    );

    return BifrostScaffold(
      windowClass: windowClass,
      destinations: [
        for (final destination in destinations)
          BifrostDestination(icon: destination.icon, label: destination.label),
      ],
      // Null under no destination: the sidebar marks none, and the bar marks
      // More.
      selectedIndex: selectedIndexOf(destinations, location),
      onDestinationSelected: (index) => context.go(destinations[index].route),
      brand: const FortunaBrand(),
      moreIcon: Icons.menu,
      // The first destinations, then More for the rest.
      maxBarItems: compactBarDestinations + 1,
      // The screens own their app bars.
      body: child,
    );
  }
}
