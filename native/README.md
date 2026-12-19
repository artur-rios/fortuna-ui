# Native

The Fortuna core, as this repository consumes it (IR-10, IR-11, IR-21).

```
native/
├── CORE_VERSION                 the fortuna-api version the builds' core is built from
├── include/fortuna_core.h       the core's C header, vendored verbatim
├── windows/fortuna_core.dll     the core library for Windows (a local build, not committed)
└── linux/libfortuna_core.so     the core library for Linux (a local build, not committed)
```

The names follow what `fortuna-api` actually publishes: its core is a Rust crate
called `fortuna_core`, whose cbindgen header is `fortuna_core.h` and whose
artifacts are `libfortuna_core.so` and `fortuna_core.dll`. Earlier drafts of this
file called all three `fortuna_ffi`; the publishing repository owns the name, so
this side follows it.

Nothing here is written by hand. The header is copied **verbatim** from the
[Fortuna API](https://github.com/artur-rios/fortuna-api), which publishes it, and
CI diffs the two so that drift fails the build rather than being discovered at
run time. The libraries are build artifacts of that repository, and the desktop
packages ship them beside the application.

`dart run tool/generate_bindings.dart` turns the header into
`lib/core/bindings/fortuna_bindings.dart`, which is committed and never
hand-edited. A wrong binding means a wrong header: fix it at the source and
regenerate.

## What is here, and what is not

The **header is vendored** — `include/fortuna_core.h`, copied verbatim from
[fortuna-api](https://github.com/artur-rios/fortuna-api), and diffed against the
published copy by CI so drift fails the build rather than surfacing at run time
(`FR-DA-06`, UC-02 `AF-04`).

The **libraries are not**, and will not be. `libfortuna_core.so` and
`fortuna_core.dll` are build artifacts of that repository; the desktop packages
ship them beside the executable, and a developer running from source drops a
locally built one into `linux/` or `windows/`. UC-01's probe looks in both
places, so an installation that carries no library is simply never offered
offline mode. On Android the APK carries `libfortuna_core.so` for `arm64-v8a`
and `x86_64` (`lib/<abi>/`), and the probe loads it by name from the app's
native library directory.

## Which core the builds ship

`CORE_VERSION` names the fortuna-api commit (its full 40-character sha) or tag
every build's core is built from: its first line that is not a `#` comment. A
branch name is refused, as it would build whatever the branch holds that day. `ci/fetch-core.sh
<linux|android|web> <destination>` fetches fortuna-api at that version and builds the
core — a release build of the crate for Linux, fortuna-api's own
`ci/native-android.sh` for Android and `ci/native-web.sh build` for the web
(`worker.js`, `fortuna_core.js` and `fortuna_core_bg.wasm`) — installing a pinned
Rust when the machine has none. `ci/release-build.sh` puts the web files in
`web/core/` (git-ignored) before `flutter build web`, so the web zip serves them
under `core/`, the Android ones in `android/app/src/main/jniLibs/` (git-ignored)
before the APK is built and the Linux one beside the bundle's executable, and
fails if one is missing from what it ships; the `Dockerfile`'s `core` stage builds
the web files the same way for the image. The `Release Windows` workflow builds
`fortuna_core.dll` at the same version and puts it beside the executable.

Change `CORE_VERSION` together with the vendored header when the core changes,
to a commit on fortuna-api's `develop` (or a tag) that holds every core change
the application relies on. Until then it names the head of fortuna-api's
`feature/web-core`, the branch that builds the web core (it holds everything on
`develop` the native builds use, and its native behaviour is the same). So the
local-mode-on-the-web work merges in this order:

1. fortuna-api's `feature/web-core` pull request into `develop`.
2. `CORE_VERSION` moves to its merge commit on `develop` (or a tag on a commit
   that holds it), with the vendored header regenerated from it if the contract
   changed.
3. Then this repository's pull request merges.

## Routes a core does not implement

Every route the core exports has a symbol and a line in the generated route
table. The core implements all of them today, and its `notImplemented` list is
empty. A route a core did not implement would always answer
`FORTUNA_STATUS_NOT_IMPLEMENTED` (`501`) with the reason in the envelope's
`errors`, and `fortuna_capabilities` would list it under `notImplemented` with
that reason.

The application reads `fortuna_capabilities` once when offline mode starts
(`lib/core/network/offline_capabilities.dart`) and shows the affected screens
and actions as "Not available offline", with the core's reason, instead of
offering them. A `501` that still arrives is a `FailureKind.unavailableOffline`
failure: its reason is shown and no retry is offered, because it will fail the
same way next time.

The header compiles without warnings, so `ffigen.yaml` runs with ffigen's
default strictness: a header that does not parse cleanly fails generation.
