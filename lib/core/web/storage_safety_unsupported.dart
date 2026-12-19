/// Browser storage where there is no browser: nothing is persistent, and
/// nothing can be estimated.
library;

Future<bool> platformRequestPersistentStorage() async => false;

Future<bool> platformIsStoragePersistent() async => false;

Future<({int usage, int quota})?> platformStorageEstimate() async => null;
