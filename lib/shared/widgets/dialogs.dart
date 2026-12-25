/// The app's dialogs, adapted to the window: Bifrost's dialog routes, opened
/// on the root navigator as `showDialog` opens a dialog.
///
/// Below the wide layout (840 px, where the bottom bar shows) a
/// [BifrostDialogSize.confirmation] is a bottom sheet and a
/// [BifrostDialogSize.form] a full-screen dialog; from it both are a centred
/// dialog. The window class is read where the dialog is opened, and the
/// route keeps it while it is open.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:material_ui/material_ui.dart';

/// The root navigator's own context: a route opened from it is pushed there
/// and reads the window class above the router, the one the shell publishes
/// again around its screens.
///
/// `showDialog` pushes on the root navigator, but the bottom sheet Bifrost
/// opens on a phone is pushed on the nearest one, which inside the shell is
/// the shell's own: the sheet would then sit inside its panel, above a
/// bottom bar left free to be tapped under it.
BuildContext _root(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).context;

/// `showBifrostDialogRoute`, on the root navigator.
Future<T?> showAppDialogRoute<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  BifrostDialogSize size = BifrostDialogSize.form,
}) => showBifrostDialogRoute<T>(
  context: _root(context),
  builder: builder,
  size: size,
);

/// `showBifrostDialog`, on the root navigator.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder content,
  List<Widget> Function(BuildContext)? actions,
  BifrostDialogSize size = BifrostDialogSize.form,
}) => showBifrostDialog<T>(
  context: _root(context),
  title: title,
  content: content,
  actions: actions,
  size: size,
);
