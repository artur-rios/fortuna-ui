/// A sign-in held back because this device keeps another account's copy
/// (UC-60 AF-04, FR-SE-36).
///
/// The token is a credential: it lives in this provider's memory and nowhere
/// else. It never reaches the token store or the preferences.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../auth/state/grant_session.dart';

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
    final result = await grantSession(ref, held.token);
    if (result is GrantHeld) state = held;
    return result is GrantGranted;
  }

  /// Forgets the held sign-in.
  void drop() => state = null;
}

/// [grantSession], with a token held in memory when it is held, and a held
/// one forgotten once a session is granted.
Future<GrantResult> grantOrHold(Ref ref, String token) async {
  final result = await grantSession(ref, token);
  final held = ref.read(heldSignInProvider.notifier);
  switch (result) {
    case GrantHeld(:final token, :final subject):
      held.hold(HeldSignIn(token: token, subject: subject));
    case GrantGranted():
      held.drop();
    case GrantRefused():
      break;
  }
  return result;
}
