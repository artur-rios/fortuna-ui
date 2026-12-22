/// The sign-out control (UC-12 main flow, AF-04; UC-60 on a device keeping
/// a copy).
///
/// Lives in the app bar of every signed-in screen, so ending a session is never
/// more than one action away — on a shared desktop that matters more than it
/// looks.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../local_copy/ui/copy_sign_out_dialog.dart';

class SignOutAction extends ConsumerWidget {
  const SignOutAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    icon: const Icon(Icons.logout),
    tooltip: 'Sign out',
    // UC-12 AF-04's failure is told by signOutOfDevice; on success nothing
    // is announced and nothing is navigated here: the guard sees the session
    // end and redirects. One place decides where a user may be, and this is
    // not it (IR-03). A device keeping a copy erases it first (UC-60).
    onPressed: () => signOutOfDevice(context, ref),
  );
}
