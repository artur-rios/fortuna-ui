/// The secure storage every store of this app shares (A74).
///
/// On Android, flutter_secure_storage keeps one native storage per
/// preferences name and key prefix for the life of the process. The first
/// call whose initialization succeeds fixes that storage's options until
/// the process ends: later calls' options are ignored, and a call whose
/// initialization fails fixes nothing. The token store and the device key
/// store share one, so they must ask for the same options, or whichever
/// reaches it first decides for both.
///
/// With `resetOnError: true` (the package's default) a value that fails to
/// read is deleted, and a storage whose key can't be unwrapped is wiped
/// whole. The device key is all that opens this device's copy (A69): it is
/// never wiped for an error, so `resetOnError` is off. The one exception is
/// the token store's explicit reset of a storage that can't open at all
/// ([resettingAndroidOptions]), so the app is never stuck before sign-in:
/// that reset already wiped the device key, and its options then hold for
/// the rest of the process (see `SecureTokenStore.read`), so a copy's start
/// is refused until the app restarts (`SecureStorageHealth.resetThisRun`).
/// A storage that can't be reset either leaves the token in memory for the
/// run (UC-11 AF-04), and a copy's start is refused then too
/// (`SecureStorageHealth.usable`).
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The Android options of every secure store: nothing deleted or wiped on
/// an error. Only [resettingAndroidOptions], used by the token store's
/// explicit reset, turns that on.
const secureAndroidOptions = AndroidOptions(resetOnError: false);

/// The secure storage of every store, with [secureAndroidOptions].
const appSecureStorage = FlutterSecureStorage(aOptions: secureAndroidOptions);

/// As [secureAndroidOptions], with the reset on: used only where the storage
/// can't open at all, when nothing in it, the device key included, can be
/// read any more.
const resettingAndroidOptions = AndroidOptions();
