/// Turning a token the server issued into the session the guard reads.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/session/session.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/token_claims.dart';

/// How [grantSession] ended.
@immutable
sealed class GrantResult {
  const GrantResult();
}

/// The session was granted and its token stored.
final class GrantGranted extends GrantResult {
  const GrantGranted();
}

/// The token names another subject than the copy this device keeps
/// (`UC-60 AF-04`, `FR-SE-36`): nothing was granted or stored, and the caller
/// decides where the token is held.
final class GrantHeld extends GrantResult {
  const GrantHeld({required this.token, required this.subject});

  final String token;
  final String subject;
}

/// The token could not be read, so the attempt ended.
final class GrantRefused extends GrantResult {
  const GrantRefused();
}

/// Turns a granted [token] into the session the guard reads, for every way in
/// (`UC-03`, `UC-04`, `UC-05`). A token this client cannot read is one it could
/// not act on even if the API meant well by it, so it ends the attempt signed
/// out ([GrantRefused]).
///
/// Where this device keeps a copy, a token of another subject is not granted
/// ([GrantHeld]): the attempt ends, and the copy's session is given back.
Future<GrantResult> grantSession(Ref ref, String token) async {
  final claims = TokenClaims.tryParse(token);

  if (claims == null) {
    ref.read(sessionProvider.notifier).challengeAbandoned();
    return const GrantRefused();
  }

  // A72: another tab may have taken or erased the copy since this one
  // read the marker.
  try {
    await ref.read(instanceConfigProvider.notifier).reloadLocalCopy();
  } on Object {
    // Unreadable: the marker as this tab knows it.
  }
  final instance = ref.read(instanceConfigProvider);
  if (instance.holdsLocalCopy &&
      claims.subject != instance.localCopy!.subject) {
    ref.read(sessionProvider.notifier).challengeAbandoned();
    return GrantHeld(token: token, subject: claims.subject);
  }

  await ref
      .read(sessionProvider.notifier)
      .grant(
        token: token,
        session: SignedIn(
          role: claims.role,
          // The mode is the installation's, as UC-01 resolved it.
          mode: instance.mode,
          subjectReference: claims.subject,
        ),
      );

  return const GrantGranted();
}
