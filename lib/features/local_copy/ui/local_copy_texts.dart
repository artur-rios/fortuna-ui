/// Text the local copy's screens and states share.
library;

// The core's access words a copy that won't open; the status line shows the
// same words for a cycle the core failed (A13).
export '../../../core/network/local_copy_access.dart' show copyCouldNotBeOpened;

/// What a sign-in as another account is told while this device keeps a copy
/// of someone else's data (UC-60 AF-04). The sign-in is held, not granted.
const signInHeldByCopy =
    "This device keeps another account's copy. Your sign-in is held until "
    'you choose what happens to that copy.';

/// A fresh copy that failed after the old copy was cleared. Only taken with
/// an empty outbox, so every change made on the device had reached the
/// server.
const freshCopyFailed =
    "This device's copy was cleared to take a fresh one, and the fresh copy "
    'could not be made. Your data is safe on the server: every change made '
    'here had reached it.';

/// A fresh copy whose making could not be followed to its end: it may be
/// there.
const freshCopyOutcomeUnknown =
    "This device's copy was cleared to take a fresh one, and Fortuna could "
    'not learn whether the fresh copy was made. It is checked again when the '
    'copy next opens.';

/// A fresh copy not taken, with the old copy untouched.
const freshCopyNotTaken =
    "A fresh copy of your data could not be taken. This device's copy is as "
    'it was.';

/// A fresh copy asked for without the copy's account verified by the server.
const freshCopyNeedsSignIn =
    'Taking a fresh copy needs you signed in on the server, as the account '
    "this device's copy belongs to. Nothing was changed.";

/// A copy found from an earlier start whose import has not finished, or
/// whose end is not known.
const copyStartNotFinished =
    "This device's copy is still being made, or its making was interrupted. "
    'Fortuna does not know yet whether it finished; try again in a moment.';

/// A copy that cannot catch up while conflicts wait for Redo or Discard
/// (contract section 4: a fresh copy would delete them).
const resolveConflictsToCatchUp =
    'Resolve the conflicts to catch up with the server.';

/// A fresh copy not taken because requests already on their way to the copy
/// did not finish in time (A45). The copy is as it was.
const copyBusyTryAgain =
    "This device's copy is busy, so a fresh copy was not taken. Try again in "
    'a moment.';
