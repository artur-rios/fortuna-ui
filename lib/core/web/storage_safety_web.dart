/// Browser storage on the web, through `navigator.storage`.
///
/// Selected by the conditional import in `storage_safety.dart`. A browser
/// without the Storage API, or one that throws, answers as one that refuses.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

bool _hasStorage() => web.window.navigator.has('storage');

Future<bool> platformRequestPersistentStorage() async {
  if (!_hasStorage()) return false;
  try {
    return (await web.window.navigator.storage.persist().toDart).toDart;
  } on Object {
    return false;
  }
}

Future<bool> platformIsStoragePersistent() async {
  if (!_hasStorage()) return false;
  try {
    return (await web.window.navigator.storage.persisted().toDart).toDart;
  } on Object {
    return false;
  }
}

Future<({int usage, int quota})?> platformStorageEstimate() async {
  if (!_hasStorage()) return null;
  try {
    final estimate = await web.window.navigator.storage.estimate().toDart;
    // Both are optional in the dictionary; read rather than assumed.
    final usage = estimate.getProperty<JSNumber?>('usage'.toJS);
    final quota = estimate.getProperty<JSNumber?>('quota'.toJS);
    if (usage == null || quota == null) return null;
    return (
      usage: usage.toDartDouble.toInt(),
      quota: quota.toDartDouble.toInt(),
    );
  } on Object {
    return null;
  }
}
