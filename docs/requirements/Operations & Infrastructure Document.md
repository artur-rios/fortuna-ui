# Operations & Infrastructure Document — Fortuna UI

## 1. Introduction

### 1.1 Purpose

This document captures **cross-cutting platform concerns** for **Fortuna UI** that fall outside the
business domain modeled in the [Vision Document](Vision%20Document.md),
[System Requirements Document](System%20Requirements%20Document.md) and
[Use Case Specification Document](Use%20Case%20Specification%20Document.md).

These are functional capabilities of the *platform* rather than the domain, so they are documented
here to keep the domain documents focused while still tracking the work formally. The specific
technologies and versions this platform is built on are defined once in the
[Technology Stack Document](Technology%20Stack%20Document.md) and referenced from here rather than
duplicated.

Platform requirements carry their own identifier space, `IR-xx`, so they never collide with the
domain's `FR-<AREA>-xx`.

### 1.2 Scope

- The technical foundation: repository layout, the application's internal structure, and the
  scaffolding every feature is built on.
- The two code generation pipelines and the drift checks that keep them honest.
- Configuration: what is supplied at build time, what at run time, and what is never in either.
- Logging and observability, and what is deliberately never recorded.
- Environments and how they differ.
- Build, packaging and delivery for each of the four targets.

---

## 2. Technical Foundation

### 2.1 Overview

Fortuna UI is a single Flutter application with **no server component of its own**. Structurally it
is one package plus one generated package: the application in `lib/`, and the generated API client
in `packages/fortuna_api_client/`. The native library that desktop offline mode calls is produced by
the [Fortuna API](https://github.com/artur-rios/fortuna-api) and vendored here as a binary and a
header — it is not built in this repository.

The foundation this document specifies is what every use case is built on and what none of them
should have to establish: the folder structure, the app shell and its router, the single route
guard, the session and configuration providers, the result type, the money type and its formatting,
the storage wrappers, the two transports behind one repository seam, the localization setup, the
test scaffolding, and CI.

### 2.2 Solution Architecture

```mermaid
graph TD
    subgraph Application
        APP["app/<br/>shell, router, single guard, theme"]
        FEATURES["features/&lt;feature&gt;/<br/>data · state · validation · ui"]
        SHARED["shared/<br/>layout and reusable widgets"]
    end

    subgraph Core
        CONFIG["core/config/<br/>build-time and stored configuration"]
        SESSION["core/session/<br/>session state and role"]
        RESULT["core/result/<br/>sealed result type"]
        FORMAT["core/format/<br/>money, dates, numbers, locale"]
        STORAGE["core/storage/<br/>secure storage and preferences"]
        NETWORK["core/network/<br/>configured dio and interceptors"]
        BINDINGS["core/bindings/<br/>generated FFI, isolate, strings"]
    end

    subgraph Generated
        CLIENT["packages/fortuna_api_client/<br/>DTOs and retrofit clients"]
    end

    subgraph Vendored
        HEADER["native/include/<br/>the core's C header"]
        LIB["native/&lt;platform&gt;/<br/>the core library"]
    end

    subgraph Outside
        API[(Fortuna API)]
        CORE[(Fortuna core)]
    end

    APP --> FEATURES
    FEATURES --> SHARED
    FEATURES --> CONFIG
    FEATURES --> SESSION
    FEATURES --> RESULT
    FEATURES --> FORMAT
    FEATURES --> NETWORK
    FEATURES --> BINDINGS
    NETWORK --> CLIENT
    CLIENT --> API
    BINDINGS --> LIB
    LIB --> CORE
    HEADER -.generates.-> BINDINGS
    SESSION --> STORAGE
```

The dotted edge is the one that matters most operationally: the bindings are **generated from the
vendored header**, and the header is vendored from the API repository. Neither is written by hand,
and CI proves both.

### 2.3 Repository Layout

```
fortuna-ui/
├── ci/                              the scripts Jenkins runs for each check and the release build
├── yggdrasil.yml                    the checks and the release files, read by Jenkins
├── .github/workflows/
│   └── release-windows.yml          the Windows build of a release, dispatched on its tag
├── api/
│   └── fortuna.json                 the API's OpenAPI document, copied from fortuna-api
├── native/
│   ├── include/fortuna_core.h       the core's C header, vendored verbatim
│   ├── windows/fortuna_core.dll     the core library for Windows (not committed)
│   └── linux/libfortuna_core.so     the core library for Linux (not committed)
├── web/core/                        the web core assets: worker.js, fortuna_core.js, fortuna_core_bg.wasm (built by the Dockerfile's core stage, not committed)
├── packages/
│   └── fortuna_api_client/          generated: DTOs and retrofit clients
├── lib/
│   ├── app/                         shell, router, the single guard, theme
│   ├── core/
│   │   ├── bindings/                generated FFI bindings, worker isolate, string handling
│   │   ├── config/                  build-time and stored configuration
│   │   ├── format/                  money, number, date and currency formatting
│   │   ├── network/                 the configured dio instance and its interceptors
│   │   ├── result/                  the sealed result type every repository returns
│   │   ├── session/                 session state, role and restoration
│   │   └── storage/                 secure storage and preferences wrappers
│   ├── features/<feature>/
│   │   ├── data/                    repository interface and one implementation per transport
│   │   ├── state/                   providers, notifiers
│   │   ├── validation/              form validators
│   │   └── ui/                      screens and feature-local widgets
│   ├── l10n/                        ARB files for en-US, en-GB, en-150, pt-BR
│   ├── shared/                      layout and reusable widgets
│   └── main.dart
├── test/                            mirrors lib/ exactly
├── integration_test/                complete journeys
├── tool/
│   ├── generate_api_client.dart     the HTTP generation pipeline
│   └── generate_bindings.dart       the FFI generation pipeline
├── packaging/
│   ├── windows/                     installer definition and portable archive layout
│   └── linux/                       installer definition
├── android/ · linux/ · windows/ · web/
├── analysis_options.yaml
├── ffigen.yaml
├── swagger_parser.yaml
├── pubspec.yaml · pubspec.lock
└── docs/
    ├── initial/
    └── requirements/
```

There is no `ios/` and no `macos/` folder, and their absence is deliberate rather than pending.

### 2.4 Code Generation Pipelines

Two pipelines, each a single command, each rerun by CI and compared against what is committed.

**The API client.**

```bash
dart run tool/generate_api_client.dart
```

Empties `packages/fortuna_api_client/lib`, runs `swagger_parser` over `api/fortuna.json` into it,
then `build_runner` inside the generated package to emit the `.g.dart` bodies, then `dart format`
over the package — because the generators' own line
breaking differs from what a repository-root format would produce, and a difference there would fail
the drift check for no real reason.

`api/fortuna.json` is **copied from the Fortuna API repository**, where it is generated during that
project's own build. It is not authored here, and a change to it is a deliberate act of taking a new
API version.

**The FFI bindings.**

```bash
dart run tool/generate_bindings.dart
```

Runs `ffigen` over `native/include/fortuna_core.h`, which is vendored verbatim from the API
repository, then formats the output. CI diffs the vendored header against the published one, so a
header change surfaces as a build failure rather than as a runtime crash.

Both pipelines are deterministic: running one twice over unchanged input produces byte-identical
output, which is what makes the drift check meaningful.

### 2.5 Platform Requirements

| ID | Requirement |
| --- | --- |
| IR-01 | The repository shall follow the layout of §2.3, with tests mirroring `lib/` exactly. |
| IR-02 | The application shall be organized by feature, each feature owning its own data, state, validation and UI, and depending on `core` rather than on another feature. |
| IR-03 | The application shall expose one central route guard, and every route shall pass it regardless of how it was reached. |
| IR-04 | The application shall provide a single sealed result type that every repository returns, so that a failure is a value rather than an exception. |
| IR-05 | The application shall provide one money type carrying an exact decimal and its currency, and shall expose no conversion from it to a floating-point type. |
| IR-06 | The application shall provide locale-aware formatting for numbers, dates and currency, covering `en-US`, `en-GB`, `en-150` and `pt-BR`, with no hard-coded formatting anywhere else. |
| IR-07 | The application shall provide secure storage and preference wrappers, and the token shall be writable only through the secure one. |
| IR-08 | The application shall provide one configured HTTP client instance, carrying the bearer-token interceptor, base address and timeouts. |
| IR-09 | The application shall generate its API client from `api/fortuna.json` by a single command, and shall commit the result unmodified. |
| IR-10 | The application shall generate its FFI bindings from `native/include/fortuna_core.h` by a single command, and shall commit the result unmodified. |
| IR-11 | The build shall fail when the vendored C header differs from the version published by the API. |
| IR-12 | CI shall regenerate both the API client and the bindings and fail on any difference from what is committed. |
| IR-13 | Static analysis shall fail the build when `dart:ffi` is imported outside the bindings layer. |
| IR-14 | Static analysis shall fail the build when a monetary value is converted to or from a floating-point type. |
| IR-15 | Every FFI call shall be dispatched to a worker isolate, and every string the core returns shall be released, including on failure paths. |
| IR-16 | Configuration shall be supplied at build time by `--dart-define`, with no secret compiled into the artifact. |
| IR-17 | The application shall emit no log from a release build, and no log at any time shall carry a credential, a token, personal data or a financial figure. |
| IR-18 | The application shall include no analytics, telemetry, crash reporting or any third-party component that observes use. |
| IR-19 | CI shall run `flutter analyze` and `flutter test` on every pull request into, and every push to, `develop` and `main`, and shall fail on either. |
| IR-20 | CI shall build every target — web, Windows, Linux and Android — and publish the resulting artifacts. |
| IR-21 | The desktop and Android packages shall include the Flutter application, the Fortuna core native library and the SQLite database file, and shall work with nothing else installed. |
| IR-22 | The web image shall serve the built application as static files and shall carry no application secret. |

---

## 3. Configuration

Configuration reaches the application two ways, and the split is deliberate: **what the build
decides** versus **what the user decides**.

| Concern | Mechanism | Notes |
| --- | --- | --- |
| API base address | `--dart-define FORTUNA_API_BASE_URL` | The default instance for this build: the web UI's own origin in a deployed web build, the local API (`config/local.json`, via `--dart-define-from-file`) locally — see [section 5](#5-environments). Absent in a desktop offline build. |
| Google client identifier | `--dart-define FORTUNA_GOOGLE_CLIENT_ID` | Public by nature; not a secret. Absent where Google sign-in is not offered. |
| Forced local mode | `--dart-define FORTUNA_TRANSPORT_FFI` | Release builds do not set it: the mode is resolved at start-up (below), and local mode, with the FFI transport, is the default wherever the core loads. `true`, for developer builds, forces local mode on every start where the core loads, whatever was stored; unset or `false` leaves the choice to the start-up order. |
| Database path, local mode | `--dart-define FORTUNA_DB_PATH`, defaulting to `fortuna.db` beside the executable on Windows and Linux, and to `<documents>/fortuna.db` on Android (the app's documents directory, `getApplicationDocumentsDirectory()`) | So a portable desktop installation keeps its database with itself rather than in a user profile, and an Android update of the app keeps it; Android's installation directory is read-only. |
| Instance address, self-hosted | Stored locally, entered by the user (UC-01) | Overrides the build-time address where present. |
| Theme, locale, display currency | Stored locally as preferences (UC-13) | Never a token, never a credential. |
| Session token | Platform secure storage only | Never a `--dart-define`, never a preference, never a file this application writes. |

**No secret is ever compiled into an artifact.** A Flutter build is distributed to users, and
anything inside it is readable — which is why the token is obtained at run time and the only
compiled-in values are addresses and public identifiers.

A start resolves its mode in this order (FR-CF-11, UC-01): a stored local mode, where the core
loads; a stored instance address, which is self-hosted; the build's `FORTUNA_API_BASE_URL`; local
mode, as the default, wherever the core loads; and only then the setup screen. A stored local mode
whose core no longer loads skips the rest and opens setup, with the notice that local mode could not
start. So a build with no `FORTUNA_API_BASE_URL` and no stored address presents the setup screen,
rather than failing, only where the core does not load (a browser without Web Workers, WebAssembly or OPFS, or an installation without it). The hosted web app keeps opening connected, because a build address wins; local mode on the web is reached through "Use this device only", and a web build with no address defaults to local mode.

---

## 4. Logging & Observability

| Concern | Approach |
| --- | --- |
| Log format | Dart's `developer.log`, structured, **debug builds only** |
| Destination | The developer console. Nothing is written to a file, and nothing is transmitted anywhere. |
| Release builds | Emit no log at all |
| Never logged | Credentials, tokens, recovery codes, personal data, monetary values, record contents, API payloads carrying any of these |
| Crash reporting | **None.** No Sentry, no Crashlytics, no equivalent |
| Analytics | **None.** No third-party component observes use |

This is a deliberate consequence of `BR-34` and `BR-39`: the people who self-host Fortuna do so
precisely so that nobody else sees their financial history, and a diagnostic channel is a channel.
The cost is real — a crash on a user's machine produces no report — and it is accepted rather than
worked around.

**Server-side observability is the API's.** A shared instance is scraped by **Prometheus** and ships
its logs to **Loki**, both of which run against the API and its host, not against this application.
The same discipline applies there: those logs carry operational facts, never record contents. What
this application contributes to that picture is nothing at all, by design — and the instance health
an administrator reads through UC-45 comes from the API's own health surface.

---

## 5. Environments

Local runs on the developer's machine; development, homologation and production share one VPS,
deployed by [yggdrasil](https://github.com/artur-rios/yggdrasil), each with its own image build and
its own fortuna-api. `example.com` stands for the real domain, which is not recorded here.

| Environment | Purpose | Where | Web UI host | API address compiled in | Differences |
| --- | --- | --- | --- | --- | --- |
| **Local** | Development | The developer's Windows machine, Docker Desktop | `http://127.0.0.1:8082` (the container) or `flutter run` | `http://localhost:8083`, the local API (`config/local.json`) | Debug build, logs enabled, hot reload. The API has no CORS support, so a browser run needs its same-origin checks off; desktop targets need nothing. |
| **Development** | Integration of what is merged into `develop` | The VPS, on demand (started only when used) | `fortuna-dev.example.com` | `https://fortuna-dev.example.com` | Release build. Deployed on every push to `develop`; stays stopped if it was stopped. |
| **Homologation** | Verifying a release before it ships | The VPS, on demand | `fortuna-hml.example.com` | `https://fortuna-hml.example.com` | Release build of a `release/x.y.z` branch, so what is tested is what ships. |
| **Production** | The published application | The VPS, always on | `fortuna.example.com` | `https://fortuna.example.com` | Deployed when the release pull request passes every check. |
| **Desktop offline** | A self-contained installation | The user's machine | — | None | The FFI transport and a local database. Otherwise identical, except for the operations the core exports but does not implement, which it lists in `fortuna_capabilities` and the application shows as not available offline (`FR-DA-16`). |

**The only difference between local, development, homologation and production is the API
address.** No feature is enabled in one and not another, no code path branches on environment, and
there is no "homologation mode" inside the application — which is what keeps homologation a genuine
rehearsal rather than a different program.

**Host names follow one pattern.** Every environment on the VPS is reached at
`<host><suffix>.example.com`: `fortuna` for the web UI and `fortuna-api` for the API, with the suffix
`-dev` in development, `-hml` in homologation and none in production. One wildcard DNS record and
one wildcard certificate cover them all; the routing rules and the real domain belong to yggdrasil.

---

## 6. Build & Delivery

### 6.1 Continuous integration

Jenkins runs these checks (`yggdrasil.yml`, scripts under `ci/`) on every pull request into, and push to,
`develop` and `main`:

| Check | Does |
| --- | --- |
| `analyze-and-test` | Verifies formatting, `flutter analyze`, the boundary rules and `flutter test`, and fails on any of them. The gate for merging. |
| `api-client-drift` | Regenerates the API client and diffs it against what is committed. |
| `header-drift` | Diffs the vendored header against the API's published one. |
| `bindings-drift` | Regenerates the FFI bindings and diffs them against what is committed. |
| `branch-policy` | Enforces the branching model described in [CONTRIBUTING.md](../../CONTRIBUTING.md#branching-model). |

The release files are built by the pipeline when a release is merged: `ci/release-build.sh` on the release
agent (web, Android and Linux) and the `Release Windows` workflow (`release-windows.yml`, dispatched on the
tag, on the GitHub copy) for Windows.

### 6.2 Packaging per target

| Target | Artifact | Contents |
| --- | --- | --- |
| **Web** | A Docker image | The static build served by a minimal web server, with the web core under `core/` (`worker.js`, `fortuna_core.js`, `fortuna_core_bg.wasm`), built in the Dockerfile's `core` stage. No application secret is baked in. |
| **Windows** | An `.exe` installer **and** a portable `.zip` | The application, the Fortuna core `.dll`, and the SQLite database file. |
| **Linux** | An installer | The application, the Fortuna core `.so`, and the SQLite database file. |
| **Android** | An `.apk` | The application and the Fortuna core for arm64-v8a and x86_64. Local mode by default. |

The desktop and Android packages are the substantial ones: they carry the core library and the
database, which is what lets local mode work with no network, no server and nothing else installed
(`IR-21`). The portable archive keeps its database beside the executable, so that copying the folder
copies the installation.

### 6.3 Web deployment

**The web core.** The core assets are served from `core/` beside the application: `worker.js`, `fortuna_core.js` and `fortuna_core_bg.wasm`. The Dockerfile's `core` stage builds them, and `.wasm` stays within 2.5 MB gzip-compressed (`NFR-21`). nginx's `location /core/` answers 404 for a file that does not exist, never the `try_files` fallback to `index.html`, so a missing asset fails as a missing asset. At start-up the application sends one HEAD request for `core/fortuna_core_bg.wasm`, and offers local mode only when it answers 200 as `application/wasm` (the stock `mime.types`), or as a generic binary (`application/octet-stream` or `binary/octet-stream`) from a server whose types do not know `.wasm`, which the core's loader then compiles from its bytes; a server that answers a missing file with the application's page (`text/html`) therefore offers no local mode, rather than one that fails on every request. A request that fails or takes longer than 3 seconds offers no local mode on that start either, and setup says to check the connection and reload, because a reload that reaches the core runs local mode again. The application downloads these files only in local mode (`NFR-22`).

The web image runs on a **VPS under Docker**, once per environment (development, homologation and
production, each from its own build), behind **Traefik** as the reverse proxy and TLS terminator. Traefik routes to the container and obtains the certificate; the container serves static
files and holds no configuration of its own beyond the API address compiled into the build.

The API is **not** part of this deployment. It runs as its own service, deployed, upgraded and
rolled back independently — but the browser does not reach it at a separate address. A deployed web
build names its own origin as the API address (`https://<ui host>`), and Traefik routes
`https://<ui host>/api/…` to the API, whose routes all begin with `/api/`. The browser therefore makes
only same-origin calls, which matters because the API has no CORS support. The API keeps its own host
for the desktop and Android builds.

The routing rules and certificate configuration belong to the deployment platform,
[yggdrasil](https://github.com/artur-rios/yggdrasil) (`stacks/fortuna-ui.proxy.yml` and
`stacks/fortuna-api.proxy.yml`), which reads the host names and the build arguments from its own
environment files (`/etc/yggdrasil/<environment>/fortuna-ui.env` on the VPS).

**Emailed links.** The web build routes on the path, not the fragment
([#154](https://github.com/artur-rios/fortuna-ui/issues/154)), so the link bases configured in Heimdall for
Fortuna's scope are path URLs, with no `#/`:

| Link | Base | Heimdall appends | Read by |
| --- | --- | --- | --- |
| Email verification | `https://<ui host>/verify-email` | `?token=…` | UC-09, UC-47 |
| Password reset | `https://<ui host>/password-reset` | `?token=…` | UC-09 |
| Invitation | `https://<ui host>/sign-up` | `?code=…&scope=…` | UC-48 |

None of these paths is a file in the image: the `try_files` fallback in `docker/nginx.conf` serves
`index.html` for each, and the application reads the path and query from the address. The same file's
referrer map sends `Referrer-Policy: no-referrer` with `/password-reset` and `/verify-email`, so those pages'
own requests do not carry the token in a `Referer`. A browser keeps that policy for the whole document, so on the
web the application leaves those pages by loading the next one (sign-in or sign-up) as a new document, in place of
the token page's history entry, and the pages after them get the default policy
([#157](https://github.com/artur-rios/fortuna-ui/issues/157)); only a user already signed in, whom the route guard
sends home within the same document, keeps `no-referrer` until the page is reloaded. `/sign-up` is deliberately
not in that map: the sign-up page offers Google sign-in, and Google Identity Services needs the browser's default
`strict-origin-when-cross-origin`, which `no-referrer` would withhold from it.

**Billing return pages.** fortuna-api's `FORTUNA_MONETA_SUCCESS_URL`, `FORTUNA_MONETA_CANCEL_URL` and
`FORTUNA_MONETA_RETURN_URL` name pages of this build, served, like the emailed links, by the `try_files`
fallback:

| Moneta returns the user | Address | Read by |
| --- | --- | --- |
| After a paid checkout | `https://<ui host>/billing/subscribed` | UC-50 |
| After a closed checkout | `https://<ui host>/billing/checkout-closed` | UC-50 |
| From the customer area | `https://<ui host>/billing/done` | UC-51 |

Moneta adds nothing to these addresses that the pages read; the application that opened the checkout learns its
outcome from the API (FR-BL-06).

An emailed link's token or code is in the request line, and the container logs it: the base image's
`nginx.conf` writes every request to standard output in its `main` format, whose `"$request"` is the whole
request line, query included, and `docker/nginx.conf` changes that only for `/healthz`. On `/sign-up`, whose
referrer is not withheld, the page's first requests for its own scripts and assets also carry the code in
their `Referer`, which the `main` format logs as `"$http_referer"`. The application takes the code out of the
address once it has it. Heimdall's own web application, on the same base image, accepts the same trade-off.

### 6.4 Release

A release is cut from `develop` as a `release/x.y.z` branch and merged into `main` by the
deployment pipeline, which tags it `vx.y.z`; the steps are in
[CONTRIBUTING.md](../../CONTRIBUTING.md#releasing). On the tag the pipeline builds the release files (`ci/release-build.sh`, and the Windows
build in `release-windows.yml`) and publishes them with the release; the web image is the deployed one. The application's
version comes from `pubspec.yaml`, and the Fortuna core library it ships is recorded with it, so
that an offline installation's two halves are identifiable as a pair.

---

## 7. Traceability

| Platform capability | Requirements |
| --- | --- |
| Repository and application structure | IR-01, IR-02 |
| The foundation every feature builds on | IR-03 through IR-08 |
| Code generation and drift control | IR-09 through IR-12 |
| Enforced boundaries | IR-13, IR-14, IR-15 |
| Configuration and secrets | IR-16 |
| Logging and privacy | IR-17, IR-18 |
| Continuous integration | IR-19, IR-20 |
| Packaging and deployment | IR-21, IR-22 |

| Related domain requirements | Realized together with |
| --- | --- |
| FR-DA-04 … FR-DA-09 (generated code, the boundary) | IR-09 through IR-15 |
| FR-CF-01 (build-time configuration) | IR-16 |
| FR-PR-11, FR-PR-12 (nothing observes the user) | IR-17, IR-18 |
| NFR-05, NFR-13 (the boundary is off-isolate and leak-free) | IR-15 |
| NFR-06 (money is never floating point) | IR-05, IR-14 |
| NFR-18 (generated code stays generated) | IR-12 |
