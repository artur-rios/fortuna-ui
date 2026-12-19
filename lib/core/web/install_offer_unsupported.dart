/// Installing where there is no browser: nothing to prompt, nothing
/// installed, and no Safari.
library;

bool platformCanPromptInstall() => false;

Future<bool> platformPromptInstall() async => false;

bool platformIsInstalled() => false;

bool platformIsAppleMobile() => false;
