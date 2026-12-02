/// Leaving the page for a new document, where there is one (#157).
///
/// In a browser a response header's policy belongs to the document it came
/// with, not to the address the application later shows. `docker/nginx.conf`
/// serves `/password-reset` and `/verify-email` with
/// `Referrer-Policy: no-referrer`, to keep a link's token out of the `Referer`
/// of the page's own requests; a screen reached from them inside the same
/// document still runs under it, and Google sign-in, which needs the default
/// `strict-origin-when-cross-origin`, may be refused there. Loading the next
/// page as a new document gives it the policy nginx sends for its own path.
///
/// Behind a provider so that a test can stand in for the browser: a real load
/// would end the test.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'platform_document_navigator.dart';

abstract interface class DocumentNavigator {
  /// Loads [location], a path of this application with whatever query it
  /// means to carry, as a new document in place of the current one.
  ///
  /// Replaced rather than followed by a new history entry, so that going back
  /// does not return to the address that was left, which for a token page
  /// holds its token.
  void replace(String location);
}

/// The browser's document navigator, or `null` where there is no document to
/// replace: off the web, the router navigates within the application instead.
final documentNavigatorProvider = Provider<DocumentNavigator?>(
  (ref) => platformDocumentNavigator(),
);
