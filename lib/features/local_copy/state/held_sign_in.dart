/// A sign-in held back because this device keeps another account's copy
/// (UC-60 AF-04, FR-SE-36).
///
/// The token is a credential: it lives in this provider's memory and nowhere
/// else. It never reaches the token store or the preferences.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../auth/state/sign_in_controller.dart';

/// The token the server issued, and the subject it names.
@immutable
class HeldSignIn {
  const HeldSignIn({required this.token, required this.subject});

  final String token;
  final String subject;
}

final heldSignInProvider = NotifierProvider<HeldSignInController, HeldSignIn?>(
  HeldSignInController.new,
);

class HeldSignInController extends Notifier<HeldSignIn?> {
  @override
  HeldSignIn? build() => null;

  /// Keeps [signIn] aside.
  void hold(HeldSignIn signIn) => state = signIn;

  /// Grants the held sign-in, as a sign-in would. Returns whether it was: while
  /// the device still keeps the other account's copy it is held again.
  Future<bool> release() async {
    final held = state;
    if (held == null) return false;

    state = null;
    return grantSession(ref, held.token, holder: this);
  }

  /// Forgets the held sign-in.
  void drop() => state = null;
}
