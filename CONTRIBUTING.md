# Contributing

This repository lives at <https://git.techcraftsmen.net/artur-rios/fortuna-ui>. GitHub is a read-only mirror:
open pull requests on the git server, not on GitHub.

One use case = one branch = one issue = one pull request. The full process — branch naming, the
issue status lifecycle, the four approval gates, the testing gate, and the Definition of Done — is
in the
[Development Workflow Document](docs/requirements/Development%20Workflow%20Document.md). Work
branches are cut from and merged into `develop`; see the [branching model](#branching-model) below.

## Prerequisites

The **Flutter SDK**, stable channel, at the latest stable release — with the desktop toolchain for
whichever platform you are building. The version policy, and why no number is pinned here, is in the
[Technology Stack Document](docs/requirements/Technology%20Stack%20Document.md) §1.1.

```bash
git clone https://git.techcraftsmen.net/artur-rios/fortuna-ui.git
cd fortuna-ui
flutter pub get
```

## Generated code

The generated API client is committed, so a clean clone needs no generation step. Regenerate it only
after taking a new API contract into `api/fortuna.json`:

```bash
dart run tool/generate_api_client.dart
```

The FFI bindings have their own generator, which reads the Fortuna core's C header vendored from
`fortuna-api` at `native/include/fortuna_core.h`, and refuses to run, saying why, when that header is
absent. See [native/README.md](native/README.md).

```bash
dart run tool/generate_bindings.dart
```

Never hand-edit the generated code. The `api-client-drift` and `bindings-drift` checks, run by Jenkins, regenerate the API client and
the bindings and fail on any difference from what is committed, and the `header-drift` check fails
when the vendored header differs from the one `fortuna-api` publishes.

## Testing

The suite described in the
[Testing Specification Document](docs/requirements/Testing%20Specification%20Document.md) runs with:

```bash
flutter analyze
flutter test
```

An analyzer failure is a failure. CI runs the same tests as four bundles side by side, each a
generated file that imports a share of the test files (`tool/test_bundles.dart` says why); to run
them that way:

```bash
dart run tool/test_bundles.dart build/test-bundles 4
flutter test --concurrency 4 build/test-bundles
```

The test files of a bundle share one isolate, so a test that sets process-wide state (a mock
platform channel, `SharedPreferences.setMockInitialValues`, a plugin's platform instance) puts it
back in a tear-down.

Integration tests belong in `integration_test/` and are invoked
deliberately, so the fast suite stays fast:

```bash
flutter test integration_test -d windows
```

The suite covers **unit**, **widget** and **integration** tests. There is no numeric coverage floor:
the standard is that every use case's main flow and each of its `AF-xx` alternative flows has a test
that names it. Every use case ships with its tests before its pull request is opened.

CI also verifies formatting and the boundary rules on every pull request into `develop` and `main`:

```bash
dart format --output=none --set-exit-if-changed lib test tool
dart run tool/check_boundaries.dart
```

and it compiles the web app, so the code only the web compiles (the `dart.library.js_interop`
files: the web core's worker dispatcher and probe, the storage and install interop) fails a pull
request rather than the release:

```bash
flutter build web --release --no-web-resources-cdn
```

`ci/analyze-and-test.sh` runs all of it in that order, as the `analyze-and-test` check does. It
removes `web/core/` before its web build, so build the core again afterwards if you run local mode in
a browser.

## Building the web app with the core

That build has no core, so local mode is not offered in it: the app's probe finds `core/` empty.
To run local mode in a browser, build the web core into `web/core/` (git-ignored) first, then build
or run the app, which serves it under `core/`:

```bash
ci/fetch-core.sh web web/core
flutter build web --release --no-web-resources-cdn
```

`ci/fetch-core.sh web` builds the core from the fortuna-api version `native/CORE_VERSION` names with
fortuna-api's `ci/native-web.sh`, which installs Rust, the wasm32 target, wasm-bindgen and wasm-opt
at its own pins, and clang, lld and llvm with apt, so a machine without clang needs root. Without
it, build the image instead (`docker build -t fortuna-ui:web .`, see the
[README](README.md#container-image-web)): its `core` stage does the same as root. Serve the result
over `http://localhost` or HTTPS, as a browser gives the origin-private file system only to a secure
context, and from one tab at a time: a second tab says Fortuna is open in another tab.

## Branching model

```
feature/<name> ─┐
fix/<name> ─────┴─▶ develop ──▶ release/x.y.z ──▶ main  (tag vx.y.z)
```

| Branch | Cut from | Merges into | How |
|---|---|---|---|
| `feature/<name>`, `fix/<name>` | `develop` | `develop` | Pull request, squash or merge. The branch is deleted on merge. |
| `release/x.y.z` | `develop` | `main` | Pull request. **Never merged by hand** — see below. |
| `develop`, `main` | — | — | Protected: no direct pushes, no force pushes, no deletion. |

Names are lowercase: letters, digits, `.`, `_` and `-`. A `release/` branch is a snapshot of
`develop` and carries no commits of its own: a fix for a release lands on `develop` through a
`fix/` branch and a new release branch is cut.

The `branch-policy` check, run by Jenkins, checks all of this on every pull request and is a required
check on `develop` and `main`.

## Commits and the changelog

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/) with a lowercase
subject, e.g. `feat: record a transfer (UC-21)` or `fix: re-vendor core header from fortuna-api`.

Record every change a user would notice under `## [Unreleased]` in [CHANGELOG.md](./CHANGELOG.md),
in the same pull request that makes it.

## Versioning

The application follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html). A release is
numbered `<major>.<minor>.<patch>`, and each part is measured against what users, operators and
existing installations depend on:

- **Major** — a change someone has to act on: a supported platform dropped; a desktop offline
  installation whose data the new version cannot open or migrate; a build-time setting
  (`--dart-define` or Docker build argument) removed or renamed; a feature removed; or a
  requirement for a Fortuna API contract or core library that a deployment still running the
  previous one does not provide.
- **Minor** — a backward-compatible addition: a new screen or feature, a new optional setting, or
  support for something the API added while still working with the contract it replaces.
- **Patch** — a fix that changes nothing anyone depends on: a bug fix, a layout or wording
  correction, or a dependency upgrade.

The version is set in two places that must agree. `version: x.y.z+n` in `pubspec.yaml` is what
every build embeds — the web build's `version.json`, the Windows executable's version resource
and the Android package's version name and code; the build number `n` only ever increases, because
Android refuses to install a package over one with a higher number. The release branch `release/x.y.z` names the release:
Jenkins takes the number from the branch name, tags the deployed image `x.y.z-<short sha>` (the
version the yggdrasil console shows) and creates the tag `vx.y.z` when the release merges. The
`branch-policy` check rejects a release branch whose version already has a tag.

## Releasing

Code travels through three environments on the VPS, each deployed by Jenkins (the four
environments, and the API address each build names, are in the
[README](./README.md#environments)):

| Push | Deploys to |
|---|---|
| A merge into `develop` | **development**, on demand: if it is stopped, the build is deployed, checked healthy and stopped again. |
| A `release/x.y.z` branch | **homologation**, on demand the same way. |
| The pull request `release/x.y.z → main` | **production**, always on. |

Development and homologation are turned on only while they are used. On the VPS, from the
yggdrasil checkout:

```bash
scripts/ygg.sh env start homologation   # or development
scripts/ygg.sh env stop homologation    # when done
```

Releasing:

1. Because a release branch carries no commits of its own, finalize the changelog on `develop`
   first: in a `feature/` branch, set `version:` in `pubspec.yaml` to `x.y.z+n` with the next
   build number, rename `## [Unreleased]` in [CHANGELOG.md](./CHANGELOG.md) to
   `## [x.y.z] - <yyyy-mm-dd>` above a fresh, empty `## [Unreleased]`, update the links at the
   bottom, and merge it into `develop`.
2. `git switch develop && git pull && git switch -c release/1.4.0 && git push -u origin release/1.4.0`
   — Jenkins deploys the branch to **homologation**. Turn homologation on first to try the release
   there (`https://fortuna-hml.example.com`, `example.com` standing for the real domain).
3. Open a pull request `release/1.4.0 → main`.
4. When every check on the pull request passes, Jenkins deploys to **production**. On
   success it sets the `deploy/production` status, merges the pull request with a merge commit,
   creates the tag `v1.4.0`, builds the release files (web, Android and Linux from Jenkins,
   Windows from the `Release Windows` workflow on the GitHub copy), publishes the release
   `v1.4.0`, and deletes the release branch.
5. If the production deploy fails, Jenkins rolls back to the previous image and the pull request
   stays open. Fix on `develop`, then cut a new release.

The release files come from `ci/release-build.sh` (web, Android and Linux, on the release agent)
and the `Release Windows` workflow (`release-windows.yml`, dispatched on the tag and runnable by
hand on the GitHub copy); there is no longer a build on every `v*` tag push. The web, Android,
Linux and Windows files carry the Fortuna core, built from the fortuna-api version
`native/CORE_VERSION` names (see [native/README.md](native/README.md)).

The Android APK is signed with Fortuna's release key: a PKCS12 keystore whose key shares its
password. Jenkins binds it from three yggdrasil release credentials (`fortuna-ui-android-keystore`,
base64-encoded, `fortuna-ui-android-keystore-password` and `fortuna-ui-android-key-alias`), and
`ci/release-build.sh` refuses to build a release without it. Android installs an update only when it
is signed with the same key, so the keystore and its password are backed up off the server: losing
them strands every installed copy, and uninstalling deletes a local-mode user's data.

To sign a local release build, set `FORTUNA_UI_KEYSTORE_PATH`, `FORTUNA_UI_KEYSTORE_PASSWORD` and
`FORTUNA_UI_KEY_ALIAS`, or `storeFile`, `storePassword` and `keyAlias` in `android/key.properties`
(git-ignored). With none of them, `flutter build apk --release` signs with the debug key and says so:
never distribute that APK.

Follow a release in the **yggdrasil console** (`https://yggdrasil.<domain>`, or the Android app).
The system card shows development, homologation and production side by side, with this
application's version, commit, deploy time and health in each; an on-demand environment that is
turned off shows as **Stopped**.

The repository owner can bypass these rules. That is for emergencies, not for routine work.

## Where this is deployed from

Deployment is managed by [yggdrasil](https://github.com/artur-rios/yggdrasil). This repository is
the application `fortuna-ui` in its `catalog.yaml`, which is what gives it:
- its Jenkins deploy job
- its branch rules and required checks (the catalog's `checks`)
- its health check (`/healthz`) and its place in the console

The web UI serves no metrics, so Prometheus does not scrape it.

If a required check is renamed or added here, update the catalog entry, then apply the branch rules
with yggdrasil's `scripts/rules.py`.
