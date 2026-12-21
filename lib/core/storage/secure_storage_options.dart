/// The secure storage every store of this app shares (A74).
///
/// On Android, flutter_secure_storage keeps one native storage per
/// preferences name and key prefix, and configures it from the first call
/// that reaches it: the token store and the device key store share one, so
/// they must ask for the same options, or whichever is read first decides
/// for both.
///
/// With `resetOnError: true` (the package's default) a value that fails to
/// read is deleted, and a storage whose key can't be unwrapped is wiped
/// whole. The device key is all that opens this device's copy (A69): it is
/// never wiped for an error, so `resetOnError` is off. A storage that can't
/// open at all is reset only by the token store, deliberately
/// ([resettingAndroidOptions]), so the app is never stuck before sign-in.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The Android options of every secure store: nothing reset on an error.
const secureAndroidOptions = AndroidOptions(resetOnError: false);

/// The secure storage of every store, with [secureAndroidOptions].
const appSecureStorage = FlutterSecureStorage(aOptions: secureAndroidOptions);

/// As [secureAndroidOptions], with the reset on: used only where the storage
/// can't open at all, when nothing in it, the device key included, can be
/// read any more.
const resettingAndroidOptions = AndroidOptions();
