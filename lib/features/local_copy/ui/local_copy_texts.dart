/// Text the local copy's screens and states share.
library;

// What a request to the copy is told while the copy is being ended (A54):
// the transport refuses it, so the text lives beside its other refusals.
export '../../../core/network/copy_transport.dart' show copyClosingMessage;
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

// ---------------------------------------------------------------------------
// The fixed copy (Global Constraints).

const serverOnlyLabel = 'Server only';

const keepCopyLabel = 'Keep a copy on this device';

const syncedText = 'Synced';

/// Changes made on this device not yet on the server.
String changesWaitingText(int count) =>
    count == 1 ? '1 change waiting' : '$count changes waiting';

const offlineText = 'Offline';

const pausedSignInText = 'Paused — sign in';

const pausedPaymentText = 'Paused — payment';

/// Changes the server refused, waiting for Redo or Discard.
String conflictsText(int count) =>
    count == 1 ? '1 conflict' : '$count conflicts';

/// Another tab holds the core (FR-SY-15).
const copyHeldElsewhere =
    "Another tab keeps this device's copy. This tab works on the server.";

const takingFreshCopy = 'Taking a fresh copy of your data…';

/// A conflict's actions (UC-59).
const redoLabel = 'Redo';

const discardLabel = 'Discard';

/// Redo offline, or without the server's confirmation of the copy's
/// account (UC-59 AF-02).
const redoNeedsConnection = 'Redo needs a connection.';

/// UC-56 AF-01: sending the outbox before the copy is erased needs the
/// server.
const sendingNeedsConnection = 'Sending your changes needs a connection.';

/// UC-60 AF-01: the sign-out's question, conflicts included.
String unsentQuestion(int count) => count == 1
    ? "1 change hasn't reached the server."
    : "$count changes haven't reached the server.";

const sendThemLabel = 'Send them';

const saveCopyAndSignOutLabel = 'Save a copy and sign out';

const cancelLabel = 'Cancel';

/// UC-61 step 1: what keeping the copy leaves off the server, the changes
/// waiting to be sent only (never the conflicts, which aren't kept). The
/// fixed copy gives the plural; the singular is listed for the owner's
/// review.
String keepCopyUnsentText(int count) => count == 1
    ? "1 change made on this device won't reach the server. It stays on "
          'this device.'
    : "$count changes made on this device won't reach the server. They stay "
          'on this device.';

/// UC-61 step 1 (fortuna-docs #24 Q7): the conflicts, told apart from the
/// changes that stay. Keeping the copy ends it with `keep: true`, which
/// drops them, so they don't stay on this device.
String keepCopyConflictsDroppedText(int count) => count == 1
    ? "1 change the server refused won't be kept."
    : "$count changes the server refused won't be kept.";

/// UC-61: the same, once the copy ended and dropped them (the local
/// account still to be made).
String keepCopyConflictsNotKeptText(int count) => count == 1
    ? "1 change the server refused wasn't kept."
    : "$count changes the server refused weren't kept.";

const keepThisDevicesCopyLabel = "Keep this device's copy";

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (Task 11), listed for the owner's review.

/// The settings entry's and the screen's title (FR-SY-01).
const thisDeviceTitle = 'This device';

/// A start's steps (UC-55 step 4).
const stepCheckingText = "Checking this device's data…";
const stepSavingDeviceDataText = "Saving this device's data…";
const stepMakingServerCopyText = 'The server is making a copy of your data…';
const stepDownloadingText = 'Downloading your data…';
const stepPuttingOnDeviceText = 'Putting your data on this device…';

/// The status line's way to sign in again (FR-SY-07).
const signInLabel = 'Sign in';

/// The way to the conflict list (UC-59).
const seeConflictsLabel = 'See conflicts';

/// On the web, the browser keeps this site's storage (FR-SY-02).
const storageKeptText =
    "Kept: this browser will not clear this device's copy on its own.";

/// On the web, the browser may clear this site's storage (FR-SY-02).
const storageNotKeptText =
    "Not guaranteed: this browser may clear this device's copy when space "
    'runs low, and with it any changes not yet sent.';

/// The password of this device's own account, whose data is saved first
/// (UC-55 AF-01).
const passwordSavesFirst =
    "This device holds data of its own that hasn't been saved. Enter its "
    'account name and secret: its data is saved as an archive where you '
    'choose, then erased to make room for the copy.';

/// The password of this device's own account, whose data is already saved.
const passwordErasesSettled =
    'This device holds an account of its own, whose data is already saved. '
    'Enter its account name and secret to erase it and make room for the '
    'copy.';

/// On the web: the browser said nothing about the download of [fileName].
String confirmSaveText(String fileName) =>
    'Your browser was asked to download $fileName. Check that it is in your '
    "downloads before going on: it is what you keep of this device's data, "
    'which is about to be erased.';

String savedConfirmLabel(String fileName) => 'I have saved $fileName';

const notSavedLabel = 'It was not saved';

/// The start finished: the device keeps a complete copy.
const copyKeptText =
    'This device keeps a copy of your data, and works in it offline too.';

/// A start that failed with a known end (UC-55 AF-02).
const startFailedStaysServerOnly = 'This device stays on the server only.';

/// Why *Keep a copy on this device* is not offered (UC-55 AF-03).
const notOfferedInLocalMode =
    'In local mode your data already lives on this device. A copy is kept '
    'of an account on a server.';

const notOfferedUntilVerified =
    'Keeping a copy needs your sign-in confirmed by the server. Sign in '
    'again while online.';

const notOfferedWithoutCore =
    'This device cannot keep a copy: Fortuna has no local database here.';

const notOfferedByServer =
    'This server does not offer keeping a copy on a device.';

/// Whether a copy may be kept could not be read (the offer or the
/// subscription): not a refusal.
const notOfferedUnchecked =
    'Fortuna could not check whether this device can keep a copy. Try again '
    'when the server can be reached.';

const tryAgainLabel = 'Try again';

const notOfferedWithoutAdmission =
    'Keeping a copy on this device needs your account admitted by the '
    'server: a subscription, or a grant.';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (Task 12), listed for the owner's review.

/// The conflict list's title (UC-59).
const conflictsTitle = 'Conflicts';

/// The conflict list with nothing in it.
const noConflictsText = 'No conflicts.';

/// When a refused change was made on the device.
String conflictMadeText(String date) => 'Made $date';

/// A dependant's reason once the change it depended on has left the list,
/// redone or discarded (M7): nothing holds it back any more.
const dependedOnChangeGoneText =
    'The change this one depended on has left this list: Redo sends this '
    'one again.';

/// Discard's question (UC-59 AF-03).
const discardQuestionTitle = 'Discard this change?';

const discardQuestionText =
    'It will not reach the server. This device already shows the '
    "server's data for what it changed.";

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (Task 13), listed for the owner's review.

/// UC-56 AF-03: nothing was sent, because work on the copy held it (A15).
const turnOffNotSent =
    "Your changes could not be sent: this device's copy is busy. Try again "
    'in a moment.';

/// UC-56 AF-02: conflicts left after sending.
const turnOffResolveConflicts =
    'Redo or discard each one before this device works on the server only.';

/// UC-56 AF-02: the copy is kept as it was.
const keepTheCopyLabel = 'Keep the copy';

/// UC-56: the copy and its key are erased.
const turnedOffText =
    "This device's copy was erased. It works on the server only.";

/// A device that chose to keep a copy, and holds none: the next sign-in
/// takes one (UC-60 AF-05).
const copyAtNextSignInText =
    'This device will take a copy at the next sign-in.';

const stayServerOnlyLabel = 'Stay on the server only';

/// The copy was not ended, because requests already on their way to it did
/// not finish in time (A54, A45). The copy is as it was.
const copyBusyNotErased =
    "This device's copy is busy, so it was not erased. Try again in a "
    'moment.';

/// Erasing the copy failed for a reason of this app's own, not the core's.
const copyNotErased = "This device's copy could not be erased.";

/// The account was erased on the server, and this device's copy of it with
/// it (UC-44 step 6).
const accountErasedText =
    'Your account was erased. Nothing of it remains here.';

/// The account was erased on the server, and this device's copy of it could
/// not be: the marker keeps `ending: eraseAccount`, so the next start
/// finishes it whatever is unsent (A68).
const accountErasedCopyNotYet =
    "Your account was erased. This device's copy of it could not be erased "
    'yet: Fortuna erases it the next time it starts.';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (Task 14), listed for the owner's review.

/// UC-60 A56: the unsent count grew after the user chose (a write landed
/// between the question, or the archive, and the erase).
const changedSinceAsked =
    'Changes were made on this device since you chose. Nothing was erased.';

/// UC-60 AF-04 with nothing unsent: the copy's account is signed out and
/// its copy erased, with nothing to send or save.
const signOutLabel = 'Sign out';

/// UC-60: the sign-out under way (sending, saving or erasing).
const signingOutText = 'Signing out of this device…';

/// UC-60: what the sign-out could not do, before its reason.
const notSignedOutText = 'You are still signed in.';

const closeLabel = 'Close';

/// UC-60 AF-04: the copy was erased and its account signed out, and the
/// held sign-in could not be granted (a token this app can't read).
const heldSignInNotGranted =
    "This device's copy was erased, but your sign-in could not be "
    'completed. Sign in again.';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (Task 15), listed for the owner's review.

/// UC-61: what keeping the copy does, over the form for its local account.
const keepCopyExplained =
    "This device's data becomes a local account, used on this device without "
    'the server. Choose its name and secret.';

/// UC-61: the copy ended keeping its data, and has no local account yet
/// (FR-SY-17: an ending interrupted, or an account refused).
const keepCopyNeedsAccountText =
    "This device's copy no longer syncs with the server. Create its local "
    'account to go on using it on this device.';

/// UC-61: the keep under way.
const keepCopyWorkingText = "Keeping this device's copy…";

/// UC-61: the copy was not kept, and is as it was; the reason follows.
const keepCopyNotKept = "This device's copy was not kept. It is as it was.";

/// UC-61: requests on their way to the copy did not finish in time (A54).
const keepCopyBusy =
    "This device's copy is busy, so it was not kept. Try again in a moment.";

/// UC-61: the data is the local account's, and the sign-in to it did not
/// happen on its own (the same words as a move down's, UC-53).
const keepCopySignInText =
    "Your data is on this device. Sign in to this device's account to use "
    'it.';

/// UC-61: local mode could not be entered once the copy was handed to its
/// local account.
const keepCopyNoLocalMode =
    "Your data is on this device, but this device can't use local mode now.";

/// UC-61: the records are the local account's, and the hand-over to local
/// mode stopped (fix round 1).
const keepCopyNotFinished =
    'Your data is kept on this device in its local account, but switching '
    'to it did not finish. Try again.';

/// UC-61, A63: the local account was made, and its recovery codes were never
/// confirmed (fix round 1).
const keepCopyCodesNotConfirmed =
    "This device's local account was made, but its recovery codes were not "
    'confirmed. Enter its name and secret to get new recovery codes.';

/// A63: the button that gets the new codes.
const newCodesLabel = 'Get new codes';

/// The local account's form, as UC-06 words it.
const accountNameLabel = 'Name';
const accountSecretLabel = 'Secret';
const enterAccountName = 'Enter a name for this account.';
const enterAccountSecret = 'Enter a secret for this account.';
const createAccountLabel = 'Create account';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (Task 15, fix round 2), listed for the
// owner's review.

/// A66: the ways out of the codes never confirmed.
const useRecoveryCodeLabel = 'Use a recovery code';
const continueWithoutCodesLabel = 'Continue without new codes';
const useSecretLabel = 'Use the secret instead';
const backLabel = 'Back';

/// A66: recovering the local account with a code saved, as UC-08 does.
const keepCopyRecoverExplained =
    "Enter the account's name, one of the recovery codes you saved, and a "
    'new secret.';
const recoveryCodeLabel = 'Recovery code';
const newSecretLabel = 'New secret';
const recoverLabel = 'Recover';

/// UC-08's words for its form's checks.
const enterTheAccountName = 'Enter the account name.';
const enterRecoveryCode = 'Enter one of your recovery codes.';
const chooseNewSecret = 'Choose a new secret.';

/// A66: what continuing without new codes means, said before it is done.
const keepCopyWithoutCodesWarning =
    "This account's recovery codes were not confirmed. If you forget its "
    "secret and have no saved codes, the data on this device can't be "
    'recovered.';

/// The end of the keep could not be told: the next start finds out.
const keepCopyEndUnknown =
    "Fortuna could not tell whether this device's copy was ended. It finds "
    'out the next time it starts.';

/// The end of an erase could not be told: the next start checks, and
/// erases the copy only with nothing unsent (A55). Account erasure says
/// [accountErasedCopyNotYet] instead, since it erases whatever is unsent.
const eraseOutcomeUnknown =
    "Fortuna could not tell whether this device's copy was erased. It "
    'checks the next time it starts: the copy is erased then if every '
    'change made here has reached the server, and kept otherwise.';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (final fix wave), listed for the owner's
// review.

/// A69: the core holds this device's copy, and the key that opens it is no
/// longer on this device (a backup restored without it).
const copyKeyLostText =
    "This device's copy can't be opened: the key that opens it is no longer "
    "on this device. Discard this device's copy to go on working on the "
    'server.';

/// A69: drops the marker and the key of a copy whose key is lost.
const discardLostCopyLabel = "Discard this device's copy";

/// A69: said before the copy is discarded.
const discardLostCopyWarning =
    "Changes made on this device that haven't reached the server can't be "
    'recovered: they are lost with the copy.';

/// A69: discarding the copy whose key is lost failed (the core refused,
/// its open failed, or storage did).
const copyNotDiscarded = "This device's copy could not be discarded.";

/// Dismisses an outcome shown (M7).
const okLabel = 'OK';

/// M2: sync stopped by a server that answered in a way it can't go on
/// with: [message] says how, in the server's or the cycle's words.
String syncStoppedText(String? message) =>
    '${message ?? 'The server answered in a way Fortuna could not use.'} '
    'Changes made here wait, and Fortuna tries again shortly.';

/// M6: *Keep this device's copy* chosen while the copy is being ended (a
/// sign-out, a turn-off, a fresh copy or an erasure whose end wasn't
/// known): the next start finishes that first.
const keepBlockedByEnding =
    "This device's copy can't be kept now: it is being ended, and Fortuna "
    "couldn't tell how that went. It finds out the next time it starts.";

/// Goes on with a form (M7).
const continueLabel = 'Continue';

/// T15: recovered with a code, and the new codes could not be made.
const recoveredNoNewCodes =
    'The account was recovered: its secret is now the new one you chose, '
    'and the code you used no longer works. Enter the new secret to get new '
    'codes.';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (erased-account copy refusal), listed for
// the owner's review.

/// FR-SY-18: the server said this device's copy belongs to an account that
/// was erased. The copy no longer syncs: it is kept as local data or ended
/// by a sign-out.
const copyAccountErasedText =
    "This device's copy belongs to an account that was erased.";

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (a start that never dead-ends), listed for
// the owner's review.

/// A start found what a copy kept as local data left (`keptData`): the
/// local account made next adopts it, so it is never offered for
/// discarding.
const deviceKeepsKeptData =
    'This device keeps the data of an earlier copy. Open it in local mode '
    'before keeping a new copy here.';

/// A start found a copy this device has no key for, or data no account
/// here can open (`leftovers`): discarding it lets the start go on.
const deviceHoldsUnownedData =
    'This device holds data that no account here can open. Discard it to '
    'keep a copy on this device.';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (secure storage reset in this run, A74),
// listed for the owner's review.

/// A start after the token store reset the device's secure storage in this
/// run: the reset dropped the device key, and its options hold until the
/// app ends, so a key written now might not stay.
const startBlockedAfterStorageReset =
    'Restart Fortuna before keeping a copy on this device.';

// ---------------------------------------------------------------------------
// Text the fixed copy has none for (another tab's copy, A74), listed for the
// owner's review.

/// A74: what a tab is told when it was signed out because another tab of
/// this browser took a copy of another account's data, which this tab's
/// account can't use.
const signedOutForAnotherCopy =
    "Another tab took a copy of another account's data on this device, so "
    'you were signed out here.';
