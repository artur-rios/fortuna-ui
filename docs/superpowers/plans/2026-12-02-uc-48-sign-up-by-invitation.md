# UC-48 Sign Up by Invitation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a person sign up to Fortuna with an invitation code: opened from the invitation's link (`/sign-up?code=…`)
or pasted into the sign-up form, by password or by Google, ending in "account ready, sign in" when the code created
the account at once.

**Architecture:** fortuna-api (UC-82, issue #279) adds `invitationCode` to `POST /api/auth/register` and
`POST /api/auth/google`, answers `201` when a code created the account, and adds `POST /api/auth/invitations/check`
and `GET /api/auth/registration-mode`. This client vendors that contract, regenerates its API client, and extends
UC-47's sign-up: the repository reports the mode, checks a code and tells `201` from `202` by status; the
`SignUpController` holds the mode and the outcome; `SignUpScreen` shows a code field according to the mode and takes
the code from the route.

**Tech Stack:** Flutter 3.50.1, Riverpod, go_router, dio + generated `fortuna_api_client` (swagger_parser + retrofit),
flutter_test.

**Spec:** heimdall-api `docs/superpowers/specs/2026-12-02-registration-invitations-design.md` (§5.6 Fortuna);
fortuna-api branch `feature/uc-82-sign-up-by-invitation`: `docs/requirements/Use Case Specification Document.md`
UC-82 and `System Requirements Document.md` FR-ID-50..55 (the contract this client consumes); this repository's
UC-47 (the sign-up it extends) and `docs/superpowers/plans/2026-10-12-self-service-sign-up-3-fortuna-ui.md` (how
UC-47 was built).

**Issue:** #153 (UC-48 — Sign Up by Invitation).

## Global Constraints

- Branch `feature/uc-48-sign-up-by-invitation` from `develop`; no push until the owner's PR step.
- Commits: lowercase Conventional Commits, subject ≤ 50 characters, imperative, body at 72 saying why, no
  Co-Authored-By or other attribution line (the owner's rule overrides the old plan's trailer).
- Test names `'Given … When … Then …'` as in the existing suites. `flutter analyze` reports no issues.
- Never edit `packages/fortuna_api_client/lib` by hand; `api/fortuna.json` is copied unmodified from fortuna-api's
  `docs/openapi/fortuna.json` (IR-09) and the client regenerated with `dart run tool/generate_api_client.dart`;
  `ci/api-client-drift.sh` must pass.
- fortuna-api's answers, as its UC-82 states them: register with a code → `201`, message "Your account is ready. You
  can sign in now."; without → `202` as today; codeless register or Google into an invite-only scope → `403` "This
  scope accepts registrations by invitation only."; a code refused for any reason → `400` with one message ("This
  invitation code is not valid."); an address that has an account → `409`; code check → `200 { valid, expiresAt }`;
  mode → `200 { mode }`, `mode` one of `Closed`, `InviteOnly`, `OpenWithInvites`, `OpenWithoutInvites`.
- The API's message is shown as worded (FR-DA-14, FR-SE-23). The client tells account-ready from check-your-inbox by
  the HTTP status (`201`/`202`), never by reading the message.
- The invitation code is never logged, never kept after the screen goes away (cleared on dispose like the password),
  and is sent trimmed; a blank code is not sent. Client-side limit: at most 64 characters (feedback only).
- On the web, a code that arrives in the URL is read once and the address bar is replaced with `/sign-up` (no
  `code` left in the history entry). The invitation link carries `code` and `scope`; `scope` is ignored (fortuna-api
  attaches Fortuna's own scope).
- fortuna-api's anonymous auth routes share one budget of 10 requests a minute per address (mode, check,
  register, Google and the sign-in after). The screen reads the mode once per visit and checks a code only on load
  from the link and when the field loses focus with a changed value — never per keystroke.
- Which refusal is which comes from the status, and the message is shown as worded: Google's `409` carries
  Heimdall's own text ("A person with this email already exists."), not register's; in a Closed scope Google
  answers `401`. No client logic matches on a message.
- The sign-up link stays absent in desktop offline mode (FR-CF-07); `/sign-up` is unchanged there.
- Gate per task: `flutter analyze`, then `flutter test` on the touched test files; the last task runs the full
  `flutter test` and `ci/api-client-drift.sh`. One heavy process at a time.

## Review Focus

1. **The mode lookup fails, is slow or answers an unknown mode** — the form is usable at once; the code field shows
   as optional; nothing waits on the lookup. Pinned in Task 3 and Task 4.
2. **The code in the address bar** — after opening `/sign-up?code=ABCD-…` on the web, the URL is `/sign-up` and the
   code is in the field. Pinned in Task 4.
3. **Account ready vs check your inbox** — `201` shows the API's message with a "Sign in" action; `202` shows the
   API's message with "Back to sign in", exactly as today. Pinned in Tasks 2 and 3.
4. **A pasted code with spaces around it** — sent trimmed; a code of only spaces is no code. Pinned in Task 3.
5. **A signed-in user opening an invitation link** — routed home by the existing guard; the form never shows.
   Pinned in Task 4.

---

### Task 1: Requirements, contract and client

**Files:** `docs/requirements/Use Case Specification Document.md`, `System Requirements Document.md`,
`Testing Specification Document.md` (if it lists per-UC tests), `README.md` (tracker row ⬜ UC-48 in the existing
style, linking the issue), `api/fortuna.json`, `packages/fortuna_api_client/lib/**` (regenerated).

- [ ] **Step 1:** Add `### UC-48: Sign Up by Invitation` after UC-47, in UC-47's format. Actors: Account Owner, Google
  Sign-In, Fortuna API. Preconditions: as UC-47; the scope's mode accepts invitations. Main flow: the user opens the
  invitation link (`/sign-up?code=…`), the code is in the field and checked; the user enters name, email and
  password and submits; `201` → the API's message and "Sign in" (UC-03). AFs: the code is pasted instead; the mode
  is invite only and no code is entered (rejected in the form: "Enter the code from your invitation."); the code is
  not valid (the API's message, under the code field); the address has an account (`409`, the API's message); Google
  with the code (UC-05 with the code; an existing Google user signs in as before); the mode is open without
  invitations (no field; a code from a link is not sent); the mode lookup fails (the field is optional, the form
  works as UC-47); no code given in an open mode (UC-47 unchanged); desktop offline (not offered).
- [ ] **Step 2:** Amend UC-47 AF-03/AF-05 to point to UC-48 for invitations. Add FR-SE-29.. (the code field by mode;
  the link's code taken and cleared from the URL; the code check; the `201` outcome; Google with a code; the code
  never kept or logged) and the traceability rows.
- [ ] **Step 3:** Copy fortuna-api's `docs/openapi/fortuna.json` from the head of its
  `feature/uc-82-sign-up-by-invitation` branch (`git -C ~/repositories/fortuna-api show <sha>:docs/openapi/fortuna.json`,
  naming the sha in the commit body) to `api/fortuna.json`; regenerate; `ci/api-client-drift.sh` passes;
  `flutter analyze` clean (fix call sites only if the regeneration forces it).
- [ ] **Step 4:** Commit `docs: specify uc-48 sign up by invitation` (requirements) and
  `build: take fortuna-api's invitation contract` (contract and client) — two commits.

### Task 2: Repositories

**Files:** `lib/features/auth/data/registration_repository.dart`, `lib/features/auth/data/credentials_repository.dart`,
`test/features/auth/registration_repository_test.dart`, the Google exchange's existing test.

**Interfaces (produces):**
- `enum RegistrationMode { closed, inviteOnly, openWithInvites, openWithoutInvites, unknown }`.
- `final class SignUpAnswer { final String message; final bool accountCreated; }` (`accountCreated` true on `201`).
- `RegistrationRepository.register({name, email, password, String? invitationCode})` → `Future<Result<SignUpAnswer>>`.
- `RegistrationRepository.registrationMode()` → `Future<Result<RegistrationMode>>` (an unrecognised string →
  `unknown`).
- `RegistrationRepository.checkInvitationCode(String code)` → `Future<Result<InvitationCodeCheck>>`,
  `InvitationCodeCheck { bool valid; DateTime? expiresAt; }`.
- `CredentialsRepository.exchangeGoogleIdToken(String idToken, {String? invitationCode})`.

- [ ] **Step 1:** Failing tests (the file's fake-Dio style): `201` → `accountCreated: true` with the API's message;
  `202` → `false` and today's fallback text when the API sent none; `invitationCode` in the body only when given
  (trimmed; blank → absent); `400`/`403`/`409` → `Failure` carrying the API's message; the four mode strings and an
  unknown one; check `200` parses `valid`/`expiresAt`; Google body carries the code only when given.
- [ ] **Step 2:** Run: FAIL. Implement (read the status from the generated client's response or a `WithOptions`
  call; pick one way and use it for both). Run: PASS.
- [ ] **Step 3:** Commit `feat(uc-48): relay invitation codes`.

### Task 3: Controllers

**Files:** `lib/features/auth/state/sign_up_controller.dart`, `lib/features/auth/state/sign_in_controller.dart`
(`signInWithGoogle({String? invitationCode})`), their tests.

**Interfaces (produces):**
- `SignUpController.loadMode()` (called once by the screen; the state carries `RegistrationMode`, `unknown` until
  answered or on any failure).
- `SignUpController.submit({name, email, password, String? invitationCode})`.
- `SignUpController.checkCode(String code)` → state carries `InvitationCodeStatus` (`unchecked`, `checking`,
  `valid(expiresAt)`, `invalid(message)`, `unreachable`).
- New state `SignUpAccountReady(message)` beside `SignUpAccepted`; `SignUpField.invitationCode`.

- [ ] **Step 1:** Failing tests: mode lookup failure → `unknown`, submit still works; `inviteOnly` with no or a blank
  code → `SignUpInvalid(invitationCode, 'Enter the code from your invitation.')`, nothing sent; code over 64 →
  `SignUpInvalid(invitationCode, 'Use the code as it appears in your invitation.')`; code trimmed; in
  `openWithoutInvites` a code is not sent; `accountCreated` → `SignUpAccountReady`; `400` with a code →
  `SignUpRefused` shown under the code field (`SignUpField.invitationCode`); check valid/invalid/unreachable; Google
  passes the trimmed code.
- [ ] **Step 2:** Run: FAIL. Implement. Run: PASS.
- [ ] **Step 3:** Commit `feat(uc-48): sign up with an invitation code`.

### Task 4: Screen and route

**Files:** `lib/app/router.dart` (`/sign-up` reads `code` and passes `initialInvitationCode`; on the web the location
is replaced with `/sign-up`), `lib/features/auth/ui/sign_up_screen.dart`, `test/features/auth/sign_up_screen_test.dart`,
the router's test.

- [ ] **Step 1:** Failing widget tests: the field (`Key('signUp.invitationCode')`) is required with the hint "Enter
  the code from your invitation." in invite-only mode, optional ("Invitation code (optional)") in open-with-invites
  and unknown, absent in open-without-invites; a route code fills the field and is checked once on load, the
  result shown under the field ("This code is valid until <date>." / the API's message); the field loses focus with
  a changed code → checked; account ready → the API's message and `Key('signUp.signInNow')` "Sign in"; Google sends
  the field's code; the fields, the code included, are cleared on dispose; `/sign-up?code=X` ends at `/sign-up`;
  a signed-in user at `/sign-up?code=X` lands home.
- [ ] **Step 2:** Run: FAIL. Implement. Run: PASS.
- [ ] **Step 3:** Commit `feat(uc-48): take the invitation code on sign-up`.

### Task 5: Documentation and verification

**Files:** `CHANGELOG.md` (`[Unreleased]` `### Added`, UC-48, the issue), `README.md` (row → ✅), the screen's
user-facing docs if the repository has any for UC-47.

- [ ] **Step 1:** Edits.
- [ ] **Step 2:** Full `flutter analyze`, full `flutter test`, `ci/api-client-drift.sh`: all pass.
- [ ] **Step 3:** Commit `docs: record uc-48 sign up by invitation`.

## After merging (the PR body says so)

fortuna-ui's PR merges after fortuna-api's UC-82 PR. Then Fortuna's owner sets the scope's invitation link to
fortuna-ui's `/sign-up` page and only then switches Fortuna's scope to Invite only.
