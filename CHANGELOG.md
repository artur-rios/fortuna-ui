# Changelog

All notable changes to Fortuna UI are recorded in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Fortuna's logo, a gold wheel on a dark tile, in place of Flutter's placeholder icons: the browser tab's icon and
  the installed web app's, the Android launcher's (an adaptive icon, with the monochrome layer Android's themed icons
  use), the Windows executable's, and the Linux window's, which had none. The logo also stands beside the name at the
  head of the sidebar and above the signed-out screens.

### Changed

- Fortuna takes its look from Bifrost, the design system the platform's apps share, at every width from a phone's to
  a desktop's: its colours, in Fortuna's gold accent where the app had a green one, in the light theme and the dark
  one, and its typefaces, which are bundled with the app, in place of the platform's default font: Geist for the
  text, and JetBrains Mono for codes, identifiers and file names (recovery codes, the authenticator's secret, an
  imported row's own text and its reference, the audit trail's record ids, an attachment's file name and the name of
  the file chosen for an import). *Settings → Appearance* offers the same three choices as before, the system's theme
  by default. Nothing about the data, the API, the screens' addresses or what each screen does has changed.
- The themes' text and accent colours are the design system's, each held to WCAG AA contrast on the grounds it is
  drawn on, in both themes, by Bifrost's own check of its colours; a button with the keyboard's focus is ringed in the
  accent colour; and on the web and on Android buttons, checkboxes and dropdowns are at least 48 px high (44 px on
  Linux and Windows).
- The navigation keeps its two forms on either side of 840 px wide: from there, a sidebar on a floating panel, headed
  by Fortuna's logo and name; below it, a bottom bar. An account owner's bar holds four destinations and *More*,
  whose sheet now lists the destinations that are not in the bar (it listed all of them); an administrator's few
  destinations fit in the bar, with no *More*. A screen under no destination, such as *Plans* or the form of a
  transfer or of an installment purchase, highlights none in the sidebar and *More* in an owner's bar, as before.
  From 840 px a screen's title is drawn large, except in a window less than 480 px high and on the framed screens
  below, and a title too long for its bar at that size is drawn smaller rather than cut. The screens' lists, forms
  and filters start where their title starts.
- The signed-out screens (setup, the sign-ins, sign-up, the two-factor challenge, password recovery, local account
  recovery and creation), the pages Moneta's checkout returns to and the not-found page share one frame: Fortuna's
  logo and name above a card a form wide, floating on the page from 840 px and edge to edge on a phone. The
  subscription notice, moving data between this device and the server, and keeping this device's copy as local data
  take the same frame when they stand in for the whole window.
- Below 840 px, a question that asks for confirmation, such as deleting, cancelling or leaving, rises from the bottom
  as a sheet with its buttons full width, and an editor opens full screen with a close button and its main action at
  the bottom; from 840 px both stay centred dialogs. The question before signing out with a copy on this device, and
  the one that discards a lost copy, stay centred dialogs at every width. The date pickers keep their form, in the new
  colours and typeface.
- States are told by an icon beside their words, not by colour alone: a statement's state (open, closed or settled),
  the *Projected* pill, a budget over its limit, an overdue commitment in the projections, the health report's
  states, an import's outcome, a connection's state, a deleted record's mark and *Your plan* in *Plans*. Notices,
  banners and refusals in forms show their tone's icon beside words in the text colour, and the screens' empty lists
  and failures share one look.
- The Android launcher names the app Fortuna under its icon, and the Linux and Windows windows are titled Fortuna,
  as are the Windows executable's description and product name; all of them said `fortuna_ui`. The executable's
  file name is unchanged.

### Fixed

- On a 360 px phone, the transactions' filters, the new transaction form's dropdowns, a connection's state and date,
  and the category editor's choice of parent no longer run past the window's edge: a long choice wraps in its field,
  and the date goes under the state where the two do not fit.
- A long category name under a bar of the *Insight* chart no longer runs into the next bar's: each label keeps to
  its bar's room and ends in an ellipsis, and the list under the chart gives the whole name.
- The start-up screens (restoring the session, and its failure) were drawn in Flutter's default purple and font,
  always light: they now take Fortuna's theme, light or dark as the system is.
- The README says what the application keeps on a device, where it said there is no client-side database: the
  Fortuna core holds the data in local mode and in a local copy, and the application keeps no store of its own. It
  also names billing and the local copy among what the app does, gives 2.2.0 as the latest release and 49 backlog
  issues where it said 47, says that `FORTUNA_TRANSPORT_FFI` is for developer builds, names the Flutter release the
  checks build with, and points its status, milestones and counts at the git server in place of GitHub's badges and
  project board.

## [2.2.0] - 2026-12-22

### Added

- Billing, on an instance that takes payments through Moneta (nothing about billing shows on an instance without
  payments, or where payments cannot be read). *Plans* lists the plans with their prices and what each includes. It
  shows in local mode too, from *Settings → Plans* and setup's *See plans*, with the plans of the app's own instance;
  subscribing from there leads to signing in, or signing up with an invitation, and leaves this device's data as it
  is. An account owner signed in through Heimdall subscribes to one through Moneta's checkout, in the browser, and
  returns to the app with the subscription active. *Settings → Billing* shows the subscription and lets the owner
  change plan, from there or from *Plans*, cancel it, and see the payments and their receipts. An owner who has never
  subscribed is told so, with *Subscribe*. Administrators are offered neither *Plans* nor *Billing*.
- Moving data between this device and the server, whole, and never replacing anything before what it replaces is
  saved as an archive where the user chooses. Once a subscription admits the server and the account there holds no
  data, *Bring this device's data* sends this device's data up (or *Start with an empty server*); a move up the
  server refuses returns the device to local mode, with its data as it was. Before an account whose server copy holds
  data is used, *Save this device's data* saves this device's own data as an archive (or *Go back to local mode*).
  On subscribing again while the server still keeps the data, *Use this device's data* saves the server's copy as an
  archive and replaces it with this device's (or *Keep the server's copy*). *Take my data*, offered once a
  subscription has ended and while the server still keeps the data, saves this device's own data as an archive first
  if it holds any (or creates its local account if it has none), puts the server's data into this device and
  switches it to local mode.
- On an instance that takes payments, the administrator's *Users* screen lists the users of the instance and grants
  a plan to a user, or takes the grant back, without a payment.
- The subscription is told where it matters, on an instance that takes payments and only to an account owner signed in
  through Heimdall (never in local mode, and nothing where payments are off or cannot be read). A subscription the
  server does not admit, or none at all, shows a notice in place of the owner's screens, with the plans, *Take my data*
  while the server keeps it, Billing where there is a subscription to show, and sign-out, and leaves Plans, Settings
  and Privacy open. A late payment, an overdue one (with *Pay now*) and an ended subscription whose data is kept
  (with the deletion date, *Take my data* and *See plans*) show a banner over the screens. The subscription is read when the session starts, when the app returns to the front, every
  hour and whenever the API answers `402`. A bank connection refused for want of Open Finance or at the limit of five, a
  synchronization refused for an overdue payment, and an attachment or a file import refused for full storage (with
  the bytes used and allowed) say so in fixed words, told apart by the API's code and never by its message.
- A copy of the data on this device, for a subscriber on an instance that offers local copies. *Settings → This
  device* offers *Keep a copy on this device*, and the copy opens without a password and works offline, except for the
  operations that only the server can do. While the app is open, the changes made on the device are sent to the server
  and the server's are taken in, with a status line saying where that stands. Changes the server refuses go to a
  conflict list, where each one can be redone (*Redo*) or dropped (*Discard*). Signing out says how many changes
  haven't been sent yet. When the subscription ends, the copy can be kept as local data. On the web, only one tab
  keeps the copy. Turning the copy off returns the device to *Server only* once every change has been sent or settled
  (conflicts included), and erasing the account erases the device's copy too. A copy that needs a fresh start takes
  one from the server, but only once every change has been sent or settled. A copy whose key is lost from the device
  can be discarded, so the device works on the server again, and the copy is erased from the device with it. So can a
  copy its stored key no longer opens, as after a restore that brought the copy back without its key; a key back on
  the device before the discard opens the copy instead, a discard that fails says so and is offered again, and a
  discard another tab prevents says that tab keeps the copy. Once a copy is discarded, a session the server hadn't
  confirmed yet goes on if the server accepts it when it next answers, and ends with the reason if it refuses it. An
  account erased while its copy's key is lost has that copy discarded, or, where that fails, erased the next time
  Fortuna starts. A change made in another tab while the sign-out question is open is always noticed, and the question
  asked again. A change the server accepted is settled on the device even when the server can no longer list
  everything it changed, or the device's copy can't take that list: the records are read again from the server, and
  the sync goes on. A redone change shows on the device at once, and a change that depended on it is redone with the
  server's ids; once the change another one depended on has left the conflict list, that one says it can be redone.
  Keeping the copy as local data says how many changes stay on the device, and apart, how many changes the server
  refused won't be kept. Before anything is downloaded, a copy's start asks what the device already holds: data no
  account here can open, or a copy it has no key for, is said, with *Discard this device's copy* (after its warning),
  and once discarded the start goes on; data an earlier copy kept as local data is never offered for discarding: the
  start says to open it in local mode first and offers *Use this device only*, which signs out and leads to the local
  sign-in, where the local account created adopts it. On the web, a tab whose account no longer matches the copy
  another tab took signs out and says why, and an account erased from another tab has its copy erased by the tab that
  keeps it. On Android, an error reading the device's secure storage doesn't erase the key that opens the copy; the
  one exception is a storage that can't be opened at all, which is reset, and that drops the key: a copy can't then
  be started until Fortuna restarts, which the start says before anything is downloaded. A copy whose account
  was erased stops syncing, also after Fortuna starts again, keeps its changes and conflicts, and offers to keep it as
  local data or to sign out; with nothing left to send and no conflict, *Server only* erases it.

### Fixed

- A stored session that can't be read is dropped and the app goes on to sign-in, instead of stopping at start-up.
- On Android, a secure storage that can't be opened at all, as after a restore onto another phone, is reset instead of
  stopping the app at start-up. That also drops a local copy's key, so that copy can then only be discarded.
- A device whose secure storage can't be used at all (neither read nor reset) no longer stops at start-up: the app goes
  on to sign-in, and the session signed in holds until Fortuna closes, as it now does where the storage can't save the
  session. Where the storage can't be read, the sign-in screen says the device can't keep the user signed in; either
  way, a copy can't be started until Fortuna restarts. A copy's start whose device key can't be read or written fails
  and can be tried again, instead of staying at its first step.
- Local mode on the web is offered where the server sends the core's module, `core/fortuna_core_bg.wasm`, as a generic
  binary (`application/octet-stream` or `binary/octet-stream`), as a server whose types do not know `.wasm` does, and
  not only as `application/wasm`. The core loads the same way in Chromium, Firefox and WebKit, compiled from its bytes
  instead of as it downloads. A missing module answered with the app's page (`text/html`) still offers no local mode.

## [2.1.0] - 2026-12-19

### Added

- Local mode on the web, where the browser can run the core (Web Workers, WebAssembly and the origin-private file
  system) and the deployment serves it under `core/` (its module as `application/wasm`): the Fortuna core runs in a Web
  Worker (`core/worker.js`) and keeps its database, `fortuna.db`, in the browser. The browser downloads it only in local
  mode. Setup offers "Use this device only" and says under it that the data stays in this browser and can be deleted
  with the site's data (or by Safari after 7 days unused); the local sign-in and account creation say the same, since a
  web build without an address starts there, in local mode, without passing setup. There the local sign-in does not say
  the installation works offline, since the web app needs the network to load. A build with an address still opens
  connected, and its sign-in offers "Use this device only". When the check for the core fails or takes longer than 3
  seconds, setup says Fortuna could not reach its local core in time, to check the connection and reload, and the choice
  of local mode is kept for the next start.
- Local mode on desktop and Android runs one copy of Fortuna per database: the app holds a lock on
  `fortuna.db.lock`, beside the database, and a second copy says Fortuna is open in another tab or window, with
  "Try again", instead of opening the database too.
- Local mode on the web runs in one tab at a time: while another tab holds the core, every screen says Fortuna is
  open in another tab, with "Try again". Where the browser gives the core no storage (a private window), every screen
  says so with "Use a server instead", which opens setup and leaves the local data alone. A core that crashed is
  started again on the next request, which says Fortuna had a problem and restarted, and a core that could not start
  says so, never with the core's or the browser's own error. These notices, and the archive reminder below, are in the
  accessibility tree, the notice announced as it appears.
- Local mode on the web keeps the data safer. Choosing it, or the first local sign-in or account creation, asks the
  browser to keep the site's storage, and a refusal does not stop local mode. Every screen reminds a signed-in user
  to save an archive when none was saved in the last 7 days (3 days where the browser may clear the site's storage),
  with the date of the last one, "Save an archive" (which opens Privacy) and "Later" (a day's pause); it is checked
  again every hour and when the app comes back to the front, so an app left open still reminds. Privacy shows
  whether the browser keeps Fortuna's data, with "Ask the browser to keep it" when it does not, and offers "Install
  Fortuna" where the browser can install it, or the Share, Add to Home Screen steps in Safari on an iPhone or iPad.
- The web zip of a release and the web image ship the Fortuna core for the web (`core/worker.js`,
  `core/fortuna_core.js` and `core/fortuna_core_bg.wasm`), built from the fortuna-api version `native/CORE_VERSION`
  names by `ci/fetch-core.sh web` and the Dockerfile's `core` stage. The release build fails if the zip comes out
  without it, and the image answers a core file it does not hold with a 404, never with the app's page.
- Attachments work in local mode: a file is attached to a transaction and downloaded again, as the same bytes with
  their content type and file name, instead of the section saying attaching is unavailable offline. The core holds
  an attachment to the server's 10 MB limit.
- Local mode on Android: the app loads the Fortuna core from its APK and keeps the database in the app's documents
  directory, which an update of the app keeps. The APK is built for arm64-v8a and x86_64, the ABIs the core is built
  for. Android's cloud backup leaves the database (`fortuna.db` and its journal files) out, so the data stays on the
  device, while a device-to-device transfer to a new phone still carries it; before Android 12, where the two are not
  told apart, it is left out of both.
- The Android APK, the Linux archive and the Windows zip of a release ship the Fortuna core (`libfortuna_core.so` or
  `fortuna_core.dll` beside the executable, in the APK under `lib/<abi>/`), built from the fortuna-api version
  `native/CORE_VERSION` names by `ci/fetch-core.sh` and the `Release Windows` workflow. The release build fails if
  the APK or the Linux archive comes out without it.
- In desktop offline mode a file import reaches the core: the form's fields travel with the file as base64 in the
  request's JSON body, as the native core reads them, so Excel workbooks and PDF invoices import offline with a core
  that implements them (fortuna-api #200). An upload of more than one file is refused offline with the reason.
- The vendored core header and its FFI bindings follow the one fortuna-api now publishes, which lists no route as not
  implemented offline.
- UC-35: a transaction shows its attachments alongside it. A PDF, JPEG or PNG is attached through the platform's file
  picker, refused before upload when its type is not one of those or it is over 10 MB (the API's defaults; an
  instance set otherwise has its own refusal shown), and offered again after a failed upload without being chosen
  again. An attachment is downloaded and saved through the platform's file saving, with another location offered
  when the platform refuses one, or removed after confirming. In local mode attaching works as well (see the entry on
  attachments above).
- UC-23: a Recurring screen lists the recurring commitments as rules, each with its schedule, its next date and how
  far it has recorded, apart from the transactions it produced. A rule is defined and edited with an amount, a
  direction, an account or card, a category, one of the frequencies the API recognizes, a start date and an optional
  end date not before it. An edit says it applies from the next occurrence, a deletion says, before it is sent, that
  the transactions already recorded are kept, and a rule that is gone reads as not found.
- UC-04: an account with a second factor now completes its sign-in on the two-factor challenge screen, where the
  route placeholder stood. It takes the authenticator or emailed code, or a recovery code, refuses an empty or
  malformed one before sending it, shows the API's one message for a wrong, expired or spent code with the challenge
  still usable, and emails a fresh code where the challenge accepts one. An expired challenge is discarded and the
  sign-in screen says why; until the code is accepted every protected route leads to the challenge, and once it is
  the user lands where they were going.

### Changed

- The web app is named "Fortuna" and described as "Personal finance" in its page title and install manifest, which
  said "fortuna_ui" and "A new Flutter project.", so an installed copy is named Fortuna.
- The Android APK of a release is signed with Fortuna's release key, from yggdrasil's release credentials, so
  installed copies take later updates. A release build without the key fails instead of publishing a
  debug-signed APK, and checks the APK's signature before publishing it. A copy installed from an earlier,
  debug-signed APK must be uninstalled once before installing a signed one.
- Local mode is the default: where the installation carries the core, the first start opens in it, and the mode
  the user chooses is stored and restored on the next start. A stored instance address keeps the app self-hosted, and
  a stored local mode whose core no longer loads, or is no longer found (as Android reports a core that will not
  load), shows setup with the notice that local mode could not start. A build that names an instance keeps it. The
  setup screen offers "Use this device only" first and "Connect to an instance" second, the local sign-in and
  account creation screens offer "Use a server instead", which opens it, and the server sign-in offers "Use this
  device only" wherever the core loads, which switches back to local mode and remembers it.
- The requirements make local mode the default on Windows, Linux and Android wherever the installation carries the
  core library (BR-25, FR-CF-04, FR-CF-05, FR-CF-07), and a new installation starts in it. The web offers it wherever
  the browser can run the core, by default in a build without an address (FR-CF-05, FR-CF-12 to FR-CF-16, NFR-21,
  NFR-22). The mode the user chose is remembered (FR-CF-11), and UC-01 offers local mode first, with "Connect to an
  instance" as the alternative. The Android package carries the core for arm64-v8a and x86_64.
- Offline, the local sign-in asks the core whether this installation has its local account
  (`GET /api/local-accounts/status`, artur-rios/fortuna-api#308): with none it offers creation alone, as UC-07 AF-04
  specifies, and with one the form alone. A core from a fortuna-api release without that route cannot say,
  and then both are offered, as in 2.0.2. The API client and the core bindings are regenerated from that contract.

### Fixed

- Privacy no longer says the consents could not be read in local mode: local mode sends nothing anywhere and asks
  for no consents, and Privacy now says so.
- Local mode no longer says "this computer", which was wrong on a phone: creating a local account and the local
  sign-in's "There is no password reset here" say the account exists only "on this device" (on the web, "in this
  browser"), and the native local sign-in says the data never leaves "this device".
- Signing in to a local account, or recovering one, always failed against a real Fortuna core with "The core issued a
  session this application could not read.": the app required a JWT, and the core issues an opaque session token by
  design (fortuna-api NFR-33). In local mode the core's token is now taken as it is, for the account owner, and a
  stored one is restored only when the core still knows it; the core forgets its sessions when it stops, so after a
  restart or a reload the user signs in again. A connected instance's own local accounts are read as before.
- An import started from the Import a file screen was always refused: the screen sent the file alone, and the API
  requires the holding it belongs to and, for a workbook, the columns that hold the date, the amount and the
  direction (#112). The screen now asks for them once a file is chosen: a credit card for a PDF invoice; an account
  or card and the column headers for a workbook, with the description, category and reference columns optional and
  the choice to create the categories it names. A required column left blank, or one column named twice, is refused
  in the form as the API would refuse it.
- Editing a transaction no longer sends its account or card and currency, which the API refuses on an update
  ("FinancialAccountId and CreditCardId cannot be supplied"), so a correction was refused online. The editor shows
  the account or card as fixed, as the API keeps a transaction on what it was recorded on.
- An offline build made without `--dart-define=FORTUNA_DB_PATH` could not start its core: it passed an empty database
  path, which the core refuses (#113). An empty `FORTUNA_DB_PATH` now means `fortuna.db` beside the executable, as
  the Operations & Infrastructure Document says, resolved to an absolute path before the core is initialized.

## [2.0.2] - 2026-12-18

### Fixed

- Desktop offline mode could not be signed into: the sign-in posted to an instance that offline mode does not have,
  and the local-account screens were not routed (#110). Offline, signing in is now the local account's
  (`/sign-in/local`), with **No local account yet? Create one** (`/sign-in/local/create`) and recovery with a code
  (`/sign-in/local/recover`) a step away. Nothing yet tells the application whether this installation has a local
  account, so creation is always offered, and the core refuses a second one.
- Two-factor authentication could not be managed from the application (UC-10). An account owner now finds it under
  **Settings → Security** (`/settings/security`). It is not offered offline, where a local account has no second
  factor, nor to an instance administrator.

## [2.0.1] - 2026-12-17

### Fixed

- Most screens could not be reached: there was no navigation, and the home screen was a placeholder (#111). Every
  signed-in screen now has the navigation of the signed-in role: a list beside the screen in a window 840 pixels wide
  or more, and a bottom bar with the most used screens and **More** in a narrower one. An account owner reaches the
  financial screens, an instance administrator the instance's health, and both settings and privacy; the guard still
  refuses a route the role may not open. The home screen, `/`, is now the net position, projections and obligations
  (UC-38), whose horizon choice moves under its title on a phone instead of overflowing it.

## [2.0.0] - 2026-12-02

### Upgrading from 1.x to 2.0

- **Requires fortuna-api 4.3.0 or later**, which in turn needs heimdall-api 7.0.0 for sign-up by invitation. The
  deleted records screen asks for `DeletedOnly`, the sign-up screen reads the registration mode and checks invitation
  codes, and the client is generated from the 4.3.0 contract, which refuses an answer whose fields it does not know.
  Deploy fortuna-api first.
- **Operators:** the web build routes on paths, not on a `#/` fragment (#154). Set the links Heimdall mails for
  Fortuna's scope to `https://<ui host>/verify-email`, `/password-reset` and `/sign-up`, with no `#/`.

### Added

- The goal editor asks which accounts and investments a goal tracks, and refuses a goal that tracks neither, as
  the instance does. A goal could not be created before: the instance requires at least one, and the editor
  offered none. An existing goal's links can be changed the same way (UC-29).
- The sign-up screen shows an invitation code field when the instance asks for one, by its registration mode,
  and none when the instance is closed or takes no invitations. Opening an invitation link fills the code and
  checks it, then clears it from the address bar. An account created with a code is ready at once and the screen
  offers "Sign in"; signing up with Google passes the code along (UC-48, #153).

### Changed

- Built with Flutter 3.50.1 (from 3.47.4). Not 3.50.0: on an NVIDIA graphics card, a Linux build made with it
  shows only the application's top-right quarter, drawn into the window's bottom-left quarter
  (flutter/flutter#196418).
- The Linux runner makes Flutter's Wayland subsurface again when the window's display scale changes: Flutter 3.50
  sets its scale once, so after a move between monitors of different scales the contents came out twice their
  size or shrunk into a corner.
- The API client is generated by swagger_parser 2 from the instance's OpenAPI 3.1 contract (fortuna-api#266),
  which closes every object it describes. An answer carrying a field the contract does not declare is no longer
  read with that field ignored: it fails as a malformed answer does, with "The request could not be completed."
  So does an answer holding a value of the wrong type, which ended in an unhandled error before (UC-02 AF-07).
  An instance that answers with fields this build does not know is therefore refused, not read in part.
- The API client is regenerated from the contract that names the file types the instance sends: an export, an
  attachment and the personal data archive (fortuna-api#268). Exports and the archive are downloaded as before.
- The API client is regenerated from the contract that describes every error the instance answers with
  (fortuna-api#269). Errors are shown as before.
- The API client is regenerated from the contract that lists, for each request, only the errors the instance can
  actually answer it with (fortuna-api#270). Nothing the app shows changes.
- The vendored contract also describes the answers the web server and the proxy in front of the instance give
  before a request reaches it (fortuna-api#271). The API client is unchanged by it.
- The vendored contract also describes how the instance refuses a request body it cannot read: malformed, too
  slow or too large (fortuna-api#272). The API client is unchanged by it.
- A request leaves out the optional fields it has no value for, where it used to send them as null. An update
  still sends every one of them, null included, so that clearing a field (a description, a parent category, the
  account a transaction was on) clears it in offline mode too, where a field left out of an update is kept.
- A calendar date in a query (the From and To of the transactions and of a chart) is sent as `2026-03-05`
  rather than `2026-03-05T00:00:00.000`. The instance reads both as the same day.
- The audit trail and the import jobs are shown a page at a time, newest first, with a pager under the list, as
  the transactions are. Both only grow, so each visit no longer reads all of them. Changing the audit trail's
  filters starts again at the first page. Whether a connection already has a synchronization running is still
  answered from every running job, not only those on the page shown.
- The deleted records screen asks the instance for the deleted transactions and accounts alone, instead of reading
  every live one to find them. This needs a fortuna-api that accepts `DeletedOnly` (FR-RL-12); an older instance
  refuses the parameter.

### Fixed

- On the web, signing in or signing up with Google works straight after a password reset or an address
  verification. Those pages are served without a referrer, to keep the link's token private, and the sign-in and
  sign-up screens reached from them kept that policy, under which Google may refuse to sign in until the page is
  reloaded. Leaving them now loads the next screen as a new page, which takes the place of the link's page in the
  browser's history, so going back does not open the link again (#157).
- Exporting the transactions works. The export named no columns, which the instance requires, so every export
  was refused ("columns required") or failed outright. It now asks for the grid's own columns: date,
  amount, category, account, card and description, with each amount's currency (UC-39).

- A goal that tracks only accounts, or only investments, sends an empty list for the other instead of nothing,
  which the instance could not count.

- A transaction's tags are shown, and kept when the transaction is edited: they were read as nothing, so saving
  an edit could remove them.
- A refused download (an export or the personal data archive that has expired, or a format the instance does not
  produce) shows the API's reason instead of "The request could not be completed."
- When connecting an institution is refused for want of a consent, "Review the disclosure" can be agreed to: it
  re-reads the consents, records the version the instance now asks about and tries the connection again. Agreeing
  always stopped at "did not say which version" before.
- A committed obligation the instance converted, but without naming the currency it converted into, shows its own
  amount in its own currency rather than the converted number labelled with the original currency.
- Editing a goal keeps the accounts and investments it draws on: the update named none, and the API replaces a
  goal's links with what an update names.
- A success answered with no body (a 204) no longer fails with an unhandled error where the screen expected the
  instance's answer; it is treated as an answer with nothing in it.
- When the instance refuses to set up two-factor authentication, the methods stay ticked as the user left them
  instead of going back to the authenticator app alone.
- Lists show every record, not only the first page the instance served: tags, counterparties, budgets and goals
  stopped at 100, and accounts, cards, investments, valuations, statements, connections, import jobs and the audit
  trail at the instance's default page. Deleted records are found on every page, not only among the first 100
  transactions and accounts.
- On the web, a link opened from an email reaches its screen: the address verification, password reset and
  invitation links open their screen with their token or code. They used to open the home address without it, which
  sent a signed-out user to sign-in (#154). The web build routes on the address's path rather than on a `#/`
  fragment, so the link bases configured in Heimdall for Fortuna's scope are the path form:
  `https://<ui host>/verify-email`, `/password-reset` and `/sign-up`, with no `#/`.
- A server error the instance did not word itself, such as the 502, 503 or 504 page of a proxy in front of an
  instance that is down, reads as an instance that could not be reached instead of "The request could not be
  completed." Signing in offers a retry for it, and the sign-up's code check says the instance could not be
  reached. A server error the instance words, such as its own 503, still shows its reason (#156).
- "Try again" after a Google sign-in that could not reach the instance asks Google again. It submitted the
  password form instead, which with empty fields only answered "Enter the email address for your account." The
  sign-up screen offers the same retry for Google, with the invitation code in its field (UC-05, #159).
- The screen shown while a session is restored, and the one shown when restoring fails, no longer take the
  address the application was opened at as a route. A debug build opened from an emailed link logged that
  address, token included, as a route it could not open; release builds never logged it. On the web, every
  fresh load also left a stray forward entry at `/` in the browser's history, which is gone (#162).

## [1.1.1] - 2026-10-30

### Fixed

- The Android release build can reach the API: its manifest now declares the INTERNET permission, which only
  the debug and profile builds had.

## [1.1.0] - 2026-10-20

### Added

- UC-47: "New to Fortuna? Create an account" on the sign-in screen opens a sign-up screen offering Google, where
  configured, and a name, email and password form. The account exists only once the emailed link is followed and
  the password chosen at sign-up is entered again, on an explicit "Create my account"; the verification screen then
  offers "Sign in", and a link that is bad, expired or used offers "Sign in" and "Sign up again". A network or server
  failure while confirming keeps the password form so the user can retry.

### Fixed

- The password-reset and verify-email pages, opened with a token in their address, send no Referer, so the token
  never travels in the Referer of the requests those pages make. Every other page keeps
  strict-origin-when-cross-origin.
- A 401 from an anonymous authentication route, such as a wrong sign-in or confirmation password, no longer ends
  the session with "Your session expired".

## [1.0.0] - 2026-10-12

### Added

- One Flutter application for the web, Windows, Linux and Android, reaching the Fortuna API over HTTP or, in
  desktop offline mode, the Fortuna core in process through FFI.
- Instance and mode setup, sign-in with credentials, Google or a desktop local account, account recovery,
  two-factor management, session restore and sign-out, and presentation preferences.
- Financial accounts, credit cards and their statements, investments, transactions, transfers, installment
  purchases and reconciliation.
- Categories, tags, counterparties, budgets and goals.
- Institution connections, file imports, import job monitoring and imported record review.
- A spreadsheet view, charts with drill-down, net position, projections and obligations, and data set export.
- Consents, a complete personal data export, account erasure, deleted record restoration, the audit trail and
  instance health.
- A web container image served by nginx.

### Changed

- In desktop offline mode, the features the Fortuna core does not implement offline are shown as "Not available
  offline", with the core's reason, instead of being offered and then failing: file imports and import retry,
  data-set export, charts, net position and projections, transfers, installment purchases, card statements and
  closing or settling them, budget consumption, goal progress and reconciliation. The application asks the core
  once, when offline mode starts. Connected installations are unchanged.
- A refusal the core answers with `501` ("not available offline") shows the core's reason and offers no retry,
  since it would be refused the same way again. A stored session the core cannot verify offline is discarded with
  that reason, so the user signs in again instead of stopping at the start screen.
- Requires the Fortuna core with `FORTUNA_STATUS_NOT_IMPLEMENTED` and `fortuna_capabilities.notImplemented`. An
  older core still works; its features are offered as before.
- The application is deployed to four environments: `local` on Docker Desktop, and `development`, `homologation`
  and `production` on one VPS (development and homologation on demand). A deployed web build names its own origin
  (`https://fortuna-dev.example.com`, `fortuna-hml`, `fortuna`) as the API address, since the API is served under it
  at `/api/`. For local runs, `config/local.json.example` holds the local API address (`http://localhost:8083`), for
  `--dart-define-from-file`; the copy, `config/local.json`, is git-ignored.

### Fixed

- A refusal from the API or the offline core now shows its own reason instead of "The request could not be
  completed." The reason travels in the envelope's `errors`, which the client never read.
- Transactions, transfers, installment purchases, investment movements and valuations, budgets, goals, statement
  settlements and other dated records are no longer refused by the API: their dates are sent as `yyyy-MM-dd`, the
  only form it accepts for a calendar date, on both transports.
- Exporting a filtered data set by date no longer fails with an invalid filter value.
- A credit card limit, an investment movement or valuation, and an account's opening balance are read in the
  chosen locale, like every other amount. `5.000` typed in pt-BR was sent as five instead of five thousand.
- An amount whose separators are not where the chosen locale puts them, such as `10.50` in pt-BR or `1,5` in
  en-US, is refused as unreadable rather than read as a different number.
- A negative amount shows its minus sign before the currency symbol (`-$1,234.50`), the spacing between symbol and
  number follows the locale, and an amount shown without a symbol rounds to the instance's precision for the
  currency.
- Audit entries, import jobs, connections and consents show their times in the device's time zone rather than UTC.
- Deleted transactions show their amount and date formatted for the chosen locale.
- A file import attempted in desktop offline mode is refused with a reason instead of an anonymous failure.
- The vendored core header is the one fortuna-api publishes with `FORTUNA_STATUS_NOT_IMPLEMENTED`. The header drift
  check passes once that fortuna-api change is on its `develop` branch. The header no longer produces comment
  warnings, so the bindings are generated without ignoring source errors.
- The bindings generator reports how many routes it wrote, instead of printing the literal
  `${matches.length}`.

[Unreleased]: https://github.com/artur-rios/fortuna-ui/compare/v2.2.0...HEAD
[2.2.0]: https://github.com/artur-rios/fortuna-ui/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/artur-rios/fortuna-ui/compare/v2.0.2...v2.1.0
[2.0.2]: https://github.com/artur-rios/fortuna-ui/compare/v2.0.1...v2.0.2
[2.0.1]: https://github.com/artur-rios/fortuna-ui/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/artur-rios/fortuna-ui/compare/v1.1.1...v2.0.0
[1.1.1]: https://github.com/artur-rios/fortuna-ui/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/artur-rios/fortuna-ui/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/artur-rios/fortuna-ui/releases/tag/v1.0.0
