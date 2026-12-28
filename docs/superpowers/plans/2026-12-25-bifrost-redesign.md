# fortuna-ui on Bifrost Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild fortuna-ui's look, logo and icons on Bifrost 0.2.0 without changing a flow, a text or a Key, and end with a pull request that shows before and after.

**Architecture:** fortuna-ui takes `bifrost_ui` as a git dependency pinned to a tag. `FortunaTheme` returns Bifrost's themes with Fortuna's gold accent. `NavigationShell` becomes Bifrost's `BifrostScaffold` (bottom bar with **More** below 840 px, sidebar on a floating panel from 840 px). Every screen keeps its own `Scaffold` and `AppBar`; a signed-in screen's bar is drawn as the shell's page bar through Bifrost's `bifrostPageBar`, and the signed-out screens share one centred frame. The many private widgets (`_Notice`, `_Empty`, `_Failed`, chips) keep their names and Keys and are redrawn from Bifrost's tokens and widgets where they stand.

**Tech Stack:** Flutter 3.50.1 (web, Android, Linux, Windows), `material_ui`, Riverpod, go_router, `fl_chart`, `bifrost_ui` 0.2.0.

**Spec:** `docs/superpowers/specs/2026-12-24-bifrost-design.md` in the bifrost repository (`/home/dev/repositories/bifrost`): "Layout", "Components", "Theme switch", "Logo family", "Rollout after the pilot" (Fortuna's row). How an app adopts Bifrost: `docs/adopting.md` and `docs/components.md` there. The two apps already rebuilt are the worked examples: `/home/dev/repositories/heimdall-ui` (an app with a shell, four platforms) and `/home/dev/repositories/moneta-ui` (focused pages, dialogs on a phone), both on `develop`.

Work happens in `/home/dev/repositories/fortuna-ui` on branch `feature/bifrost-redesign` from `develop`.

## Global Constraints

- Look only: no API, data, route or flow change. No new screen, setting or navigation. Use cases keep their main and alternative flows; every test named after a `UC-` or `AF-` still passes with its assertions as strict as before.
- Every user-facing string stays byte-identical (the app has no localisation files: strings are literals and tests find them by text). The only new strings allowed are tooltips Bifrost's own widgets need, listed in the pull request.
- Every widget Key stays (826 in `lib/`), on the same kind of widget where a test reads the widget. A test may change only where it asserted the old look (a widget type that the shell replaced, a composite text that became a pill); each change is listed with its reason, and no assertion is weakened.
- The one rule (`docs/adopting.md`): no `Color(0x`, `Colors.`, `styleFrom`, `ButtonStyle(`, `Theme(data:` or `ThemeData` override in `lib/`, except the destructive button the guide allows. Colours from `Theme.of(context)` / `BifrostColors.of(context)`; sizes from `BifrostSpace`, `BifrostRadius`, `BifrostSizes`; monospace text is `BifrostTextStyles.mono`. A look problem every app would have is reported for Bifrost, not patched here.
- Do not refactor beyond what the look needs: private widgets stay private and where they are; no shared page widget replaces the 51 files' own `Scaffold`s.
- Fortuna's one layout threshold stays: `wideLayoutWidth = 840`. Below it the shell and everything under it are Bifrost's compact class; from it, expanded. `compactBarDestinations = 4` and the **More** sheet keep their behaviour.
- The app-wide overlays in `lib/app/app.dart`'s `builder:` (`CoreProblemNotice`, `BackupReminderBanner`, `LocalCopyHost`, `HeldSignInNotice`, `DataMoveOutcomeNotice`) and `LocalDataGate` stay above the router, in their order.
- `tool/check_boundaries.dart` keeps passing unchanged; generated code (`packages/fortuna_api_client`, the FFI bindings, `native/`) is not touched; `yggdrasil.yml`, `ci/`, `Dockerfile`, `docker/` and `.github/` are not touched. `pubspec.lock` is committed with the new dependency (the image build uses `--enforce-lockfile`).
- App ids, package names, bundle identifiers and binary names do not change. The visible window title and the Android launcher label become `Fortuna` (the owner's answer 1 in the spec).
- Tests first, named Given-When-Then in the repository's spelling. The gate is `ci/analyze-and-test.sh` (format, analyze, boundaries, the bundled tests, the web build), run with `FLUTTER_SDK_DIR=~/sdk/flutter`; never two heavy runs at once (6 CPUs, 8 GB for everything). Commits: lowercase Conventional Commits, subject at most 50 characters, body wrapped at 72 saying why, authored as the owner, no trailer.
- No release, no merge: the pull request is the owner's to merge.

## Review Focus

1. A 360 px phone on the money screens (overview, transactions, budgets, accounts, a record form): no overflow, every action reachable, the transactions table still never scrolls the page sideways (FR-TB-08). Test in Task 5.
2. A window resized across 840 px with a half-filled record form: what was typed, the focus and the scroll position are kept. Test in Task 3.
3. Eighteen destinations on a short window (1280 by 600): every one reachable in the sidebar by scrolling, the selected one visible. Test in Task 3.
4. Gold as accent beside the semantic colours: a warning notice, an over-budget figure and a primary button are told apart without relying on hue alone (icon or label), and the chart's lines are legible in both themes (FR-CH-09). Tests in Tasks 4 and 5.
5. The app-wide overlays and the local-copy gate drawn over a restyled screen in both themes: readable, not covering the bottom bar's items, dismissible as before. Test in Task 7.

---

### Task 1: Screenshot harness and the "before" set

**Files:**
- Create: `tool/screenshots/capture_test.dart`, `tool/screenshots/screenshot_support.dart`, `tool/screenshots/screens.dart` (the fixtures)

**Interfaces:**
- Produces: `flutter test tool/screenshots/capture_test.dart --dart-define=SHOTS=<set>` writes `build/screenshots/<set>/<screen>_<light|dark>_<360|768|1440>.png` and, for the secondary screens, `build/screenshots/<set>/extra/<screen>_<light|dark>_<360|1440>.png`; `exceptions.txt` beside them if any capture threw. Later tasks rerun it with `SHOTS=after`.

- [ ] **Step 1:** Build the harness after `/home/dev/repositories/moneta-ui/tool/screenshots/` (same file naming, the brightness guard that reads the theme under the app, exceptions recorded and failing the run). It pumps the real `FortunaApp` at a route with a signed-in owner, the API stubbed as `test/app/router_test.dart`'s `pumpApp` and `test/support/api_stub.dart` do, with fixture data that fills each screen (several rows, a long name, an amount in each sign, one state of each kind the screen shows). Real fonts: none are bundled today, so "before" uses the test font's replacement only if nothing else is possible — prefer loading the platform's Roboto the way Heimdall's "before" did (read its `screenshot_support.dart`).
- [ ] **Step 2: Main screens (16), at 360x760, 768x1024, 1440x900, light and dark:** `sign-in`, `setup`, `overview` (`/`), `insight`, `transactions`, `transaction-new`, `budgets`, `goals`, `accounts`, `credit-cards`, `statement`, `investments`, `settings`, `billing`, `plans`, `more-sheet` (the **More** sheet open; at 1440 the sidebar scrolled to its end).
- [ ] **Step 3: Extra screens, at 360 and 1440:** `sign-up`, `two-factor`, `recurring`, `categories`, `labels`, `imports`, `connections`, `data-sources`, `deleted`, `audit`, `privacy`, `device`, `admin-health`, `admin-users`, `category-dialog` (an edit dialog open), `delete-confirm` (a confirmation open), `date-picker`, `not-found`, `overlay-backup` (the backup reminder over the overview).
- [ ] **Step 4:** Run with `SHOTS=before`; look at six of the images (one per width and theme); copy the set to `/home/dev/repositories/.superpowers/pilot/fortuna/before/`. `dart format` and `flutter analyze` clean (CI formats `tool/`). The harness is outside `test/`, so `tool/test_bundles.dart` does not pick it up: confirm.
- [ ] **Step 5: Commit** (`test: add a screenshot harness`).

### Task 2: Depend on Bifrost and swap the theme

**Files:**
- Modify: `pubspec.yaml`, `pubspec.lock`, `lib/app/theme.dart`, `lib/features/insight/ui/aggregation_chart.dart`, the five files that set `fontFamily: 'monospace'`, `two_factor_screen.dart:320` and `copy_sign_out_dialog.dart:191` (the two `Colors.` uses)
- Test: `test/app/theme_test.dart` (create or extend), `test/features/insight/` (chart colours)

**Interfaces:**
- Produces: `FortunaTheme.light()` / `.dark()` returning `BifrostTheme.light(accent: BifrostAccents.fortuna)` / `.dark(...)`, same call sites.

- [ ] **Step 1:** The dependency as `docs/adopting.md` §1 says, `ref:` as the dispatch gives it (the tag `0.2.0` once it exists). `flutter pub get`; commit the lock file.
- [ ] **Step 2: Failing tests:** the theme's primary is Bifrost's Fortuna accent in each brightness; no `fontFamilyFallback` of `monospace` on the text theme; recovery codes and imported-record references use `BifrostTextStyles.mono`'s family; the chart's series, grid and labels take `primary`, `outlineVariant` and `onSurfaceVariant` from the theme in both brightnesses and each pair meets 3:1 against the chart's surface.
- [ ] **Step 3:** Implement. Remove the theme's own `AppBarTheme` and `InputDecorationTheme` (Bifrost's rule). The two `Colors.` literals become tokens of the same role (a scrim, an on-colour).
- [ ] **Step 4:** Run the gate. A test that fails only because the theme changed a default (a dropdown now too wide, a text now two lines) is a layout fault to fix in `lib/` with `isExpanded`, `Flexible` or the like, never by loosening the test; list each.
- [ ] **Step 5: Commit** (`feat: take the theme from bifrost`).

### Task 3: The shell, the page bars and the signed-out frame

**Files:**
- Modify: `lib/app/navigation_shell.dart`, `lib/app/shell.dart` (`NotFoundScreen`, `PlaceholderScreen`), every screen file with an `AppBar(` inside the shell (59 occurrences in 51 files), the signed-out screens under `lib/features/auth/ui/`, `lib/features/setup/`, `lib/features/billing/ui/` (`BillingReturnPage`)
- Create: `lib/shared/widgets/entry_page.dart` (the signed-out frame), `assets/brand/mark.png` (+2.0x, 3.0x; from Bifrost's set in Task 8 — until then the frame takes the mark as an optional asset and the test pins its place)
- Test: `test/app/router_test.dart` (the Navigation group), `test/app/navigation_shell_test.dart` (create), `test/shared/entry_page_test.dart` (create)

**Interfaces:**
- Consumes: `BifrostScaffold`, `BifrostDestination`, `bifrostPageBar(BuildContext, AppBar)` (0.2.0), `BifrostWindowClassScope`, `BifrostPanel`.
- Produces: `NavigationShell` with the same constructor; `destinationsFor`, `selectedIndexOf`, `ownerDestinations`, `wideLayoutWidth`, `compactBarDestinations` unchanged. `EntryPage({required Widget child, Widget? title})`: the mark and "Fortuna" above one centred card at most `BifrostSizes.formMax` wide, edge to edge on a phone.

- [ ] **Step 1: Failing tests for the shell:** at 400 px a `NavigationBar` with the first four destinations and **More**, the sheet listing the rest as `ListTile`s (the existing tests, unchanged); at 1280 px a sidebar that shows all eighteen labels and marks the selected one, on Bifrost's floating panel (`find.byType(NavigationDrawer)` becomes the type Bifrost builds: the one allowed change, listed); at 1280x600 the last destination is reachable by scrolling and the selected one is visible after opening `/privacy`; the administrator's list with and without **Users**; crossing 840 px in both directions with text typed into `/transactions/new` keeps the field's State, text, focus and scroll offset.
- [ ] **Step 2:** `NavigationShell` builds `BifrostScaffold(windowClass: width < 840 ? compact : expanded, destinations: …, brand: mark and name, body: child)` with no `appBar` (screens own theirs). Signed-out it still returns `child`.
- [ ] **Step 3: Page bars.** In every signed-in screen, `appBar: AppBar(…)` becomes `appBar: bifrostPageBar(context, AppBar(…))`, the `AppBar` itself unchanged (title, actions, `SignOutAction`, Keys, automatic back button). A screen's own content takes the page inset (`context.bifrostPageInset`) where it had a typed 16 or 24. Test: on `/budgets` at 1440 the title's left edge and the list's left edge are the same x, and the last action's right edge mirrors it.
- [ ] **Step 4: Signed-out frame.** Setup, sign-in, local sign-in, sign-up, two-factor, the three recovery screens, the two local-account screens, the billing return pages, not found and the placeholder use `EntryPage`; their `ConstrainedBox(maxWidth: …)` wrappers go where the frame already bounds the form (keep any alignment they also did). Tests: equal insets left and right of the first field at 1440; edge to edge at 360; the title is a heading for screen readers.
- [ ] **Step 5:** Gate, then capture `SHOTS=after` and look at `overview`, `more-sheet` and `sign-in` at each width and theme.
- [ ] **Step 6: Commits** (`feat: move the shell onto bifrost`, `feat: draw page bars as the shell's`, `feat: frame the signed-out screens`).

### Task 4: The repeated private widgets

**Files:**
- Modify: each definition of `_Notice` (11), `_Failed` (9), `_Empty` (8), `_Banner` (4), `_OrDivider` (3), `_Figure` (3), `_StatusChip`, `_StateChip`, `_Progress`, `_Outcome`, `_Confirmation` and `lib/shared/widgets/` (`offline_unavailable.dart`, `page_bar.dart`, `money_text.dart`)
- Test: `test/shared/private_widgets_look_test.dart` (create: one case per kind, through the screens that hold them)

- [ ] **Step 1: Failing tests:** an error or warning notice shows an icon with its text (not colour alone) in both themes; an empty and a failed state use Bifrost's state views (`BifrostStateView` or its named constructors: read `docs/components.md`) with the same text, the same retry button Key and callback; a status or state chip is a `BifrostStatusPill` with the same label and a tone by meaning (success, warning, error, neutral); `PageBar` keeps its four Keys and draws no typed elevation; an over-budget or negative figure is marked by sign or icon as well as colour.
- [ ] **Step 2:** Redraw each in place: same class name, constructor, Keys and texts. Where the copies of one name differ in content, each keeps its own content.
- [ ] **`PageBar`'s inset (added after Task 3's review):** its typed horizontal 16 becomes `context.bifrostPageInset`, so the pager lines up with the title and the rows from 840 px.
- [ ] **Step 3:** Gate; list every existing assertion that changed (a chip's widget type) with its reason.
- [ ] **Step 4: Commit** (`feat: redraw notices, states and chips`).

### Task 5: Screen pass, the money screens

**Files:**
- Modify: `lib/features/insight/ui/` (overview/projections, insight, chart), `lib/features/transactions/ui/` (list, record, transfer, instalment, detail), `lib/features/planning/ui/` (budgets, goals), `lib/features/recurring/ui/`, `lib/features/holdings/ui/` (accounts, credit cards, statements, statement, investments, investment)
- Test: `test/app/compact_screens_test.dart` (create), the screens' own test files (additions)

- [ ] **Step 1: Failing test:** `compact_screens_test.dart` opens each of this task's routes in the real app at 360x760 and at 1440x900, light and dark, with the harness's fixtures: no exception (overflow included), no text cut past its line limit, every button the screen shows is at least 48 px high and reachable by scrolling.
- [ ] **Step 2: Per screen:** spacing and sizes from tokens where a line is touched; cards and list tiles as the theme draws them (drop local shapes, elevations and typed radii); forms at most `BifrostSizes.formMax` wide and their primary button full width in compact; section titles from the text theme; figures with `MoneyText` unchanged.
- [ ] **Keyline (added after Task 3's review):** from 840 px the shell's title sits on `context.bifrostPageInset` (40), so a screen's `ListTile` rows, section headers, filters, notices and empty/failed states sit on it too (a list padded by the inset with `contentPadding: EdgeInsets.zero`, as heimdall-ui does, or `contentPadding` horizontal = the inset). Test per screen of this task: at 1440 the title's left edge equals the first row's text left edge; at 360 both are 16.
- [ ] **Step 3: Transactions.** From 840 px the `DataTable` stays, in its two-way scroll view under `transactions.grid`. Below 840 px the same rows are cards (Bifrost's `BifrostAdaptiveCollection` if it can keep the row Keys and the tap targets the tests use; otherwise the table stays and its container is restyled: say which and why). The page never scrolls sideways (FR-TB-08) at 360 px: test it. `PageBar` stays the `bottomNavigationBar`.
- [ ] **Step 4:** Gate; `SHOTS=after`; look at every main screen of this task at 360 and 1440 in both themes.
- [ ] **Step 5: Commits**, one per feature folder (`feat: restyle the insight screens`, …).

### Task 6: Screen pass, records and connections

**Files:**
- Modify: `lib/features/categories/ui/`, `labels/`, `ingestion/ui/` (imports, import file, imported records, connections, data sources), `lifecycle/ui/` (deleted records), `audit/ui/`, `attachments/`
- Test: `test/app/compact_screens_test.dart` (these routes added)

- [ ] **Step 1:** Add the routes to the compact test; see them fail where they do.
- [ ] **Step 2:** The same per-screen rules as Task 5. Lists with a trailing state use the pill; filters wrap instead of overflowing; an imported record's reference is mono.
- [ ] **Keyline (added after Task 3's review):** from 840 px the shell's title sits on `context.bifrostPageInset` (40), so a screen's `ListTile` rows, section headers, filters, notices and empty/failed states sit on it too (a list padded by the inset with `contentPadding: EdgeInsets.zero`, as heimdall-ui does, or `contentPadding` horizontal = the inset). Test per screen of this task: at 1440 the title's left edge equals the first row's text left edge; at 360 both are 16.
- [ ] **Step 3:** Gate; `SHOTS=after`; look at each of these screens at 360 and 1440.
- [ ] **Step 4: Commits**, one per feature folder.

### Task 7: Screen pass, settings, billing, device, privacy, administration and the overlays

**Files:**
- Modify: `lib/features/preferences/ui/`, `auth/ui/two_factor_screen.dart`, `billing/ui/` (billing settings, subscribe flow, data-move screens), `local_copy/` (device, conflicts, the host and its dialogs), `privacy/`, `administration/`, `data_safety/`, `session/ui/`, and the overlay widgets named in `lib/app/app.dart`
- Test: `test/app/compact_screens_test.dart` (these routes), `test/app/overlays_look_test.dart` (create)

- [ ] **Step 1: Failing tests:** the routes in the compact test; each overlay over the overview at 360 and 1440, light and dark: its text meets 4.5:1 on its surface, it does not cover the bottom bar's items, its action keeps its Key and callback.
- [ ] **Step 2:** The same per-screen rules. The theme choice in *Settings* stays the three radio tiles under "Appearance", drawn by the theme (the spec keeps Fortuna's switch where it is).
- [ ] **Keyline (added after Task 3's review):** from 840 px the shell's title sits on `context.bifrostPageInset` (40), so a screen's `ListTile` rows, section headers, filters, notices and empty/failed states sit on it too (a list padded by the inset with `contentPadding: EdgeInsets.zero`, as heimdall-ui does, or `contentPadding` horizontal = the inset). Test per screen of this task: at 1440 the title's left edge equals the first row's text left edge; at 360 both are 16.
- [ ] **The stand-in screens' bars (added after Task 3's review):** the two data-move screens, the subscription gate and the keep-a-copy screen are drawn above the shell; their `AppBar`s are wrapped in `bifrostPageBar` now that the app publishes its window class above the router, and their content takes the page inset. Look at each at 360 and 1440.
- [ ] **Step 3:** Gate; `SHOTS=after`; look at settings, billing, plans, device, privacy and the overlay capture.
- [ ] **Step 4: Commits**, one per feature folder.

### Task 8: Dialogs on a phone

**Files:**
- Modify: the 33 `showDialog` call sites and their dialog widgets; the 4 `showModalBottomSheet` sites (restyle only)
- Test: `test/shared/dialogs_test.dart` (create), the features' dialog tests (additions)

**Interfaces:**
- Consumes: `showBifrostDialog`, `showBifrostDialogRoute`, `BifrostDialogLayout`, `BifrostDialogSize.confirmation|form` — read how moneta-ui used them (`lib/features/**` there) and its rulings: a dialog that shows something once (a recovery code, a secret) stays a centred dialog that a tap outside does not close, at every size.

- [ ] **Step 1: Failing tests** at 360x760: a confirmation opens as a bottom sheet with the same title, text and the same two buttons by type and Key; a form dialog opens full screen with a close button and its primary action; the recovery-code and two-factor secret dialogs stay centred and are not closed by a tap outside or a drag; at 1280 every existing dialog test still finds its `AlertDialog`.
- [ ] **Step 2:** Move each call site; date and date-range pickers stay Material's, themed. A dialog whose title would be cut at 360 takes the size whose title wraps; list any that still cut.
- [ ] **Step 3:** Gate; capture; look at `category-dialog`, `delete-confirm` and `date-picker` at 360 and 1440 in both themes.
- [ ] **Step 4: Commit** (`feat: adapt dialogs to a phone`).

### Task 9: Logo, icons, titles and the platform shells

**Files:**
- In the bifrost repository, on a branch `feature/fortuna` from its `develop`: `logos/logos.json` (Fortuna's `render: true`), the generated `logos/fortuna/dist/`, `CHANGELOG.md`
- Modify here: `web/index.html`, `web/manifest.json`, `web/favicon.png`, `web/icons/*`, `android/app/src/main/res/**`, `android/app/src/main/AndroidManifest.xml` (label), `linux/runner/my_application.cc` (title), `linux/CMakeLists.txt` and the runner (window icon, installed icon), `windows/runner/main.cpp` (title), `windows/runner/Runner.rc` (visible strings only), `windows/runner/resources/app_icon.ico`, `pubspec.yaml` (the mark asset), `assets/brand/`
- Test: `test/platform/shells_test.dart` (create: reads the files), `test/support/icon_fingerprints.dart`

- [ ] **Step 1: Render Fortuna's set in bifrost** (`ci/tools.sh` passes with it; look at `logos/fortuna/dist/contact-sheet.png`); commit there as the owner. Do not push.
- [ ] **Step 2: Failing tests here:** every icon file equals Bifrost's by SHA-256; `index.html` links the SVG favicon, the 16, 32 and 48 px PNGs and the Apple touch icon, and has the two `theme-color` metas with Bifrost's background tokens; `manifest.json` names the four icons and its colours are Bifrost's; every icon file under `web/` is referenced; Android has the adaptive icon XML with foreground, background and monochrome layers and the legacy PNG of each density, and the manifest's label is `Fortuna`; the Linux and Windows window titles are `Fortuna`; the Windows icon is Bifrost's; no file is byte-identical to Flutter's template icon (fingerprints of the placeholders in the test).
- [ ] **Step 3:** Copy and wire as `docs/adopting.md` §6 and heimdall-ui did (`git -C /home/dev/repositories/heimdall-ui log --oneline -- linux windows android web` shows its commits): the Linux runner sets the window icon and CMake installs it. `applicationId`, `APPLICATION_ID`, `BINARY_NAME` and the `.exe` name stay.
- [ ] **Step 4:** Gate (it builds the web app). The Android, Linux and Windows builds are not run here: say so in the report.
- [ ] **Step 5: Commits** (`feat: replace the placeholder icons`, `feat: name the windows fortuna`).

### Task 10: Changelog, evidence and the pull request

**Files:**
- Modify: `CHANGELOG.md`

- [ ] **Step 1: CHANGELOG** under `[Unreleased]`, in the file's style (full sentences, italic screen names): `### Changed` the new look (light and dark, phone to desktop), the sidebar and bottom bar, states as pills, dialogs as sheets on a phone, the transactions list on a phone, the window and launcher name; `### Added` Fortuna's logo and icons. Every sentence true of the code: name where something applies to some screens only.
- [ ] **Step 2: Final run:** the gate, `ci/api-client-drift.sh`, `ci/bindings-drift.sh`, one at a time (`ci/header-drift.sh` compares with fortuna-api's develop: run it and report, a difference there is not this branch's). Capture the final sets and copy `after` to `/home/dev/repositories/.superpowers/pilot/fortuna/after/`.
- [ ] **Step 3: Stop.** The controller builds the comparison sheets, pushes and opens the pull request after the whole-branch review.
