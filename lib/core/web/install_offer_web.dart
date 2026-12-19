/// Installing from the browser, through the prompt `web/index.html` kept.
///
/// Selected by the conditional import in `install_offer.dart`. A browser
/// without a prompt, or one that throws, answers as one that cannot install.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Where `web/index.html` keeps the `beforeinstallprompt` event.
const _promptProperty = 'fortunaInstallPrompt';

JSObject? _heldPrompt() {
  try {
    return web.window.getProperty<JSObject?>(_promptProperty.toJS);
  } on Object {
    return null;
  }
}

bool platformCanPromptInstall() => _heldPrompt() != null;

Future<bool> platformPromptInstall() async {
  final event = _heldPrompt();
  if (event == null) return false;

  // An event prompts once; it is let go whatever the answer.
  web.window.setProperty(_promptProperty.toJS, null);
  try {
    event.callMethod<JSAny?>('prompt'.toJS);
    final choice = await event
        .getProperty<JSPromise<JSObject>>('userChoice'.toJS)
        .toDart;
    final outcome = choice.getProperty<JSString?>('outcome'.toJS)?.toDart;
    return outcome == 'accepted';
  } on Object {
    return false;
  }
}

bool platformIsInstalled() {
  try {
    if (web.window.matchMedia('(display-mode: standalone)').matches) {
      return true;
    }
    // Safari's own flag for a Home Screen app.
    final standalone = web.window.navigator.getProperty<JSBoolean?>(
      'standalone'.toJS,
    );
    return standalone?.toDart ?? false;
  } on Object {
    return false;
  }
}

bool platformIsAppleMobile() {
  try {
    final navigator = web.window.navigator;
    final agent = navigator.userAgent;
    if (RegExp('iPhone|iPad|iPod').hasMatch(agent)) return true;
    // iPadOS reports itself as a Mac; a Mac has no touch screen.
    return agent.contains('Macintosh') && navigator.maxTouchPoints > 1;
  } on Object {
    return false;
  }
}
