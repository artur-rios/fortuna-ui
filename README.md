# Fortuna UI

Fortuna is a personal finance system that tracks a person's whole financial life — bank accounts,
credit cards, investments, expenses and earnings — in one place, and turns that history into tabular
views, charts and forward-looking projections. **This repository is the front end only:** a single
Flutter application that runs on the web, Windows, Linux and Android from one code base, and reads
and writes everything through the [Fortuna API](https://github.com/artur-rios/fortuna-api). The API
owns the domain, the money and the integrations; this application owns the experience.

> **Status:** the latest release is 2.2.0, of 2026-12-22 ([CHANGELOG.md](./CHANGELOG.md) lists every release), and
> all 49 backlog issues are closed. The [issues](https://git.techcraftsmen.net/artur-rios/fortuna-ui/issues) and
> [milestones](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestones) on the git server are the live view.

## What it does

- **Signs the user in** — email and password, or Google, with two-factor authentication where the
  account has it, and a local account for local mode.
- **Shows holdings** — bank accounts, credit cards with their billing cycles and statements, and
  investments with their positions.
- **Records money movement** — expenses, earnings, transfers, installment purchases and recurring
  commitments.
- **Brings data in** — bank connections, synchronizations, Excel workbooks and statement PDFs, each
  followed to its per-row outcome.
- **Presents data as a spreadsheet** — a filterable, sortable, paginated grid, with the work done by
  the API.
- **Presents data as charts** — aggregations that can be tapped and descended into, all the way down
  to the individual transactions, and back out again.
- **Shows the future** — net position, cash-flow projections and committed obligations, always
  visually distinct from what actually happened.
- **Exports** — CSV, Excel and PDF, produced by the API and saved by the platform.
- **Honors data rights** — consent before anything reaches a third party, a complete export, and
  account erasure.
- **Takes payments where the instance does** — the plans and their prices, subscribing through
  Moneta's checkout in the browser, the subscription and its payments, and moving data whole between
  the device and the server. Nothing about billing shows on an instance without payments.
- **Keeps a copy on the device** — on an instance that offers local copies, the device of an account
  owner the server admits holds a copy of the account's data in the Fortuna core, opened with a
  device key kept in secure storage. The copy works offline, except for what only the server can do;
  changes made on the device are sent to the server and the server's are taken in while the app is
  open, and a change the server refuses goes to a conflict list to be redone or discarded.
- **Runs offline, by default** — Windows, Linux and Android installations ship the Fortuna core as a
  native library and call it in process, with no network and no server. In a browser with Web
  Workers, WebAssembly and the origin-private file system, the same core runs as WebAssembly in a
  Web Worker and keeps its database in that browser, one tab at a time: "Use this device only"
  chooses it, says the browser may delete the data, and the app then reminds the user to save an
  archive and offers to install itself. The core implements every
  route it exports, imports, exports, transfers, installment purchases, card statements, charts and
  projections included; what needs a server (bank connections, remote exchange rates, Google
  sign-in, the server's password reset) is not exported. Should a core ever list a route under
  `notImplemented`, its screens show it as "Not available offline", with the core's reason, rather
  than offering it and then failing.

## What it doesn't do

- **It does not compute money.** Every balance, total, aggregation and projection is asked of the
  API. The client formats figures; it never derives them.
- **It does not own data.** The application has no database of its own for financial data; in memory
  it caches reference data only, for one session (`BR-32`). Where data is kept on the device, the
  Fortuna core holds it, in its SQLite database: in local mode, where the core is the data's only
  home, and in a local copy of an account on a server. In a local copy the server's copy is the real
  one (`BR-47`), and a change the server refuses stays in the conflict list until the user redoes or
  discards it (`BR-48`).
- **It does not parse or render files.** An import is uploaded whole; an export is produced by the
  API and merely saved.
- **It does not talk to external services.** Every integration is reached through the API — the one
  exception is Google, which issues a sign-in token the API exchanges.
- **It does not run on iOS or macOS.**
- **It does not work offline outside local mode and a local copy.** Without either, a lost
  connection is reported, never disguised by a cache. A local copy works offline, and says that it is
  offline (`BR-26`).

It also inherits every exclusion the API declares: it does not move money, give financial advice, do
tax filing, store bank credentials, or write back to any financial institution.

## Specifications

The project is specified before it is built. Start with the `initial/` documents for context, then
the `requirements/` documents for the normative detail.

| Document | What's in it |
|---|---|
| [Brainstorm](docs/initial/Brainstorm.md) | The original free-form notes this project grew from. |
| [Project Overview](docs/initial/Project%20Overview.md) | What the project is, who it's for, and how success is measured. |
| [Technology Stack](docs/initial/Technology%20Stack.md) | The informal stack decisions. |
| [Workflow](docs/initial/Workflow.md) | How one use case is delivered, step by step. |
| [Business Rules](docs/initial/Business%20Rules.md) | What the client owns, and the `BR-xx` rules. |
| [Vision Document](docs/requirements/Vision%20Document.md) | Stakeholders, positioning, and the `F-xx` features. |
| [System Requirements Document](docs/requirements/System%20Requirements%20Document.md) | The `FR-<AREA>-xx` and `NFR-xx` requirements, data model, screen surface, and traceability. |
| [Use Case Specification Document](docs/requirements/Use%20Case%20Specification%20Document.md) | The `UC-xx` use cases, their flows, and their `AF-xx` alternatives. |
| [Development Workflow Document](docs/requirements/Development%20Workflow%20Document.md) | The normative branch pattern, issue lifecycle, gates, and Definition of Done. |
| [Testing Specification Document](docs/requirements/Testing%20Specification%20Document.md) | How tests are written, named, and run. |
| [Technology Stack Document](docs/requirements/Technology%20Stack%20Document.md) | The single source of truth for every technology and version. |
| [Operations & Infrastructure Document](docs/requirements/Operations%20%26%20Infrastructure%20Document.md) | Layout, configuration, generation pipelines, CI, packaging, and the `IR-xx` platform requirements. |

## Installation

Prerequisites: the **Flutter SDK**, stable channel — with the desktop toolchain for whichever
platform you are building. The checks and the web image build with Flutter 3.50.4
([`ci/flutter-env.sh`](ci/flutter-env.sh), [`Dockerfile`](Dockerfile)). The version policy is in the
[Technology Stack Document](docs/requirements/Technology%20Stack%20Document.md) §1.1.

```bash
git clone https://git.techcraftsmen.net/artur-rios/fortuna-ui.git
cd fortuna-ui
flutter pub get
```

### Running

Configuration is supplied at build time, so a run names the instance it talks to. Locally that is
the fortuna-api started from its own repository on `http://localhost:8083`; copy the local
configuration and pass it to every run:

```bash
cp config/local.json.example config/local.json   # git-ignored
flutter run -d windows --dart-define-from-file=config/local.json
```

Replace `-d windows` with `linux`, `chrome` or your Android device (an Android emulator reaches the
machine at `http://10.0.2.2:8083`). The API has no CORS support, so a browser only reaches it on the
page's own origin, which a local run does not share. Run the web target with the browser's
same-origin checks off (Flutter starts Chrome with a temporary profile), or work on a desktop target
instead:

```bash
flutter run -d chrome --dart-define-from-file=config/local.json --web-browser-flag=--disable-web-security
```

A run with no `FORTUNA_API_BASE_URL` starts in local mode where the core loads, and at the setup
screen otherwise, instead of failing. The mode is resolved when the app starts, and release builds
leave it to that. A developer build forces local mode on every start with
`--dart-define=FORTUNA_TRANSPORT_FFI=true`, which requires the Fortuna core library to be present —
see the
[Operations & Infrastructure Document](docs/requirements/Operations%20%26%20Infrastructure%20Document.md) §3.

### Environments

The application runs against one Fortuna API per environment. `example.com` stands for the real
domain:

| Environment | Where | Deployed by | Web UI | `FORTUNA_API_BASE_URL` |
| --- | --- | --- | --- | --- |
| `local` | The developer's Windows machine, Docker Desktop | By hand: `flutter run`, or yggdrasil's `scripts/deploy.sh local fortuna-ui …` for the container | `http://127.0.0.1:8082` | `http://localhost:8083`, the local API |
| `development` | The VPS, on demand (started only when used) | Jenkins, on every push to `develop` | `https://fortuna-dev.example.com` | `https://fortuna-dev.example.com` |
| `homologation` | The VPS, on demand | Jenkins, on every push of a `release/x.y.z` branch | `https://fortuna-hml.example.com` | `https://fortuna-hml.example.com` |
| `production` | The VPS, always on | Jenkins, on a green `release/x.y.z → main` pull request | `https://fortuna.example.com` | `https://fortuna.example.com` |

A deployed web build names its own origin as the API address: Traefik serves fortuna-api under the
UI's host at `/api/`, so the browser never makes a cross-origin call. The API keeps its own host
(`fortuna-api-dev.example.com`, `fortuna-api-hml.example.com`, `fortuna-api.example.com`) for the
desktop and Android builds. The repository has no environment files of its own: the deployed build
arguments live in yggdrasil's, at `/etc/yggdrasil/<environment>/fortuna-ui.env` on the VPS.

## Container image (web)

`Dockerfile` builds the web target into a production image: a pinned Flutter SDK (3.50.4; 3.47.2,
the first 3.47 release, is the earliest Flutter whose Dart satisfies `sdk: ^3.13.2`) compiles
`build/web`, and `nginxinc/nginx-unprivileged:1.31.7-alpine3.24` serves it as a non-root user on port
**8080**, with a deep-link fallback to `index.html` and a `/healthz` probe. The server
configuration is [`docker/nginx.conf`](docker/nginx.conf). It expects TLS to be terminated in front
of it.

The image also carries the Fortuna core for the web, served under `core/` (`worker.js`,
`fortuna_core.js`, `fortuna_core_bg.wasm`): the Dockerfile's `core` stage builds it with
`ci/fetch-core.sh web` from the fortuna-api version [`native/CORE_VERSION`](native/CORE_VERSION)
names, and nginx answers a core file it does not hold with a 404, never with the app's page. The
browser downloads it only in local mode.

| Build argument | Required | Meaning |
| --- | --- | --- |
| `FORTUNA_API_BASE_URL` | No | The default Fortuna instance; empty starts the app in local mode where the browser can run the core, at the setup screen otherwise |
| `FORTUNA_GOOGLE_CLIENT_ID` | No | Google OAuth client id; empty hides Google sign-in |
| `FLUTTER_VERSION` / `FLUTTER_SHA256` | No | Override the SDK; pass both together (checksums are in Flutter's `releases_linux.json`) |

`FORTUNA_TRANSPORT_FFI` and `FORTUNA_DB_PATH` configure local mode over `dart:ffi`, which the web
does not have, so the image does not expose them. Local mode on the web needs neither: it is chosen
at run time, where the browser can run the core, and its database is `fortuna.db` in the browser's
origin-private file system. A build with an address opens connected, and "Use this device only" on
its sign-in switches to local mode. Only `native/CORE_VERSION` of the `native/` directory is part of
the build context.

```bash
docker build -t fortuna-ui:web \
  --build-arg FORTUNA_API_BASE_URL=https://fortuna.example.com \
  --build-arg FORTUNA_GOOGLE_CLIENT_ID=1234567890-abc.apps.googleusercontent.com \
  .
docker run --rm -p 8080:8080 fortuna-ui:web
```

> [!WARNING]
> The build arguments become `--dart-define` values, which are compiled into the JavaScript bundle
> and readable by anyone who loads the page. They are public. Never pass a secret as a build
> argument. Because the values are baked in, each environment needs its own image build.

## Roadmap

Seven milestones, in dependency order. Every milestone after `M-01` depends on it. The counts are as
of 2026-12-30 — the [milestones page](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestones) on the git
server is the live view. *Issues* counts the backlog below; *On the git server* counts every issue
the milestone holds there, which includes the bugs filed against it. UC-48 (#153) is counted under
`M-02` here and has no milestone on the git server. The
[project board](https://github.com/users/artur-rios/projects/14) dates from when the project was on
GitHub; its `Status` field carries the lifecycle the
[Development Workflow Document](docs/requirements/Development%20Workflow%20Document.md) defines:
**Todo → In Progress → Testing → Done**.

| Milestone | Delivers | Depends on | Issues | On the git server |
|---|---|---|---|---|
| [M-01 — Foundation](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestone/51) | The project scaffold, both transports, the generation pipelines and CI that every use case is built on | — | 1 | 3 / 3 closed |
| [M-02 — Access, shell and privacy](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestone/52) | Sign-in in every mode, the session, the app shell and its route guard, presentation preferences, the data rights screens and the administrative area | M-01 | 20 | 21 / 21 closed |
| [M-03 — Holdings](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestone/53) | Financial accounts, credit cards with billing cycles and statements, and investments | M-02 | 5 | 5 / 5 closed |
| [M-04 — Money movement and lifecycle](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestone/54) | Transactions, transfers, installments, recurrence, reconciliation, the spreadsheet view, and the deletion and audit surfaces | M-03 | 9 | 9 / 9 closed |
| [M-05 — Organization and planning](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestone/55) | Categories, tags, counterparties, budgets and goals | M-04 | 4 | 4 / 4 closed |
| [M-06 — Ingestion and attachments](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestone/56) | Connections, synchronization, file imports, job monitoring, imported records and attachments | M-04, M-05 | 6 | 7 / 7 closed |
| [M-07 — Insight and output](https://git.techcraftsmen.net/artur-rios/fortuna-ui/milestone/57) | Charts, drill-down, net position, projections and export | M-04, M-05 | 4 | 4 / 4 closed |

## Backlog

49 issues: one for each of the use cases UC-01 to UC-48, plus one foundation issue. All of them are
closed on the git server, whose [issues](https://git.techcraftsmen.net/artur-rios/fortuna-ui/issues) are the live
view of what is done. The use cases after UC-48 (billing, moving data, local copies) have no issue
and are not listed here; [CHANGELOG.md](./CHANGELOG.md) records them. The tables below list what
exists, where each issue's specification is, and the status each issue held when this page was last
edited.

**Legend:** ✅ merged and closed &nbsp;·&nbsp; 🚧 in progress &nbsp;·&nbsp; ⬜ not started

### Formerly blocked on the API

Nothing in this backlog is blocked any more. Every issue the earlier version of
this section recorded has closed upstream — the `api/auth` surface
(artur-rios/fortuna-api#153, #154), the C ABI, its offline operation surface and
the SQLite provider beneath it (#156, #157, #155), the data-rights and consent
routes (#158, #159, #160), a readable contract version on the anonymous health
check (#161), and the one that mattered most:

> **Money is no longer a `double`.** All 167 monetary fields were published as
> JSON numbers with `format: double`, so a figure was corrupted by the client's
> own parse before any code ran — `8017.61` arrived as `8017.60999999999967`.
> They are decimal strings now (artur-rios/fortuna-api#162), which is what makes
> `BR-05` achievable at all.

That contract was taken in #60, which regenerated the client against it. When a
newer one lands, copy `docs/openapi/fortuna.json` to `api/fortuna.json` and run
`dart run tool/generate_api_client.dart`; the version this build speaks is
asserted against that file by `test/core/config/api_contract_test.dart`, so
taking a contract without acknowledging it fails the suite rather than a user.

UC-02 has since vendored the C header, reconciled its name with what
`fortuna-api` publishes, generated the bindings and the offline route table from
it, and made both drift checks real — see [native/README.md](native/README.md).

### M-01 — Foundation

| Issue | Status | Work | Spec |
|---|---|---|---|
| [#1](https://github.com/artur-rios/fortuna-ui/issues/1) | ✅ | Project scaffold and initial infrastructure | [Operations & Infrastructure](docs/requirements/Operations%20%26%20Infrastructure%20Document.md) |

### M-02 — Access, shell and privacy

| Issue | Status | Work | Spec |
|---|---|---|---|
| [#2](https://github.com/artur-rios/fortuna-ui/issues/2) | ✅ | UC-01 — Configure the Instance and Mode | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#3](https://github.com/artur-rios/fortuna-ui/issues/3) | ✅ | UC-02 — Reach the Fortuna Core Over the Configured Transport | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#4](https://github.com/artur-rios/fortuna-ui/issues/4) | ✅ | UC-03 — Sign In with Credentials | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#5](https://github.com/artur-rios/fortuna-ui/issues/5) | ✅ | UC-04 — Complete a Two-Factor Challenge | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#6](https://github.com/artur-rios/fortuna-ui/issues/6) | ✅ | UC-05 — Sign In with Google | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#7](https://github.com/artur-rios/fortuna-ui/issues/7) | ✅ | UC-06 — Create a Desktop Local Account | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#8](https://github.com/artur-rios/fortuna-ui/issues/8) | ✅ | UC-07 — Sign In to a Desktop Local Account | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#9](https://github.com/artur-rios/fortuna-ui/issues/9) | ✅ | UC-08 — Recover a Desktop Local Account | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#10](https://github.com/artur-rios/fortuna-ui/issues/10) | ✅ | UC-09 — Recover a Password and Verify an Address | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#11](https://github.com/artur-rios/fortuna-ui/issues/11) | ✅ | UC-10 — Manage Two-Factor Authentication | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#12](https://github.com/artur-rios/fortuna-ui/issues/12) | ✅ | UC-11 — Restore a Session at Start | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#13](https://github.com/artur-rios/fortuna-ui/issues/13) | ✅ | UC-12 — End a Session | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#14](https://github.com/artur-rios/fortuna-ui/issues/14) | ✅ | UC-13 — Choose Theme, Locale and Display Currency | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#43](https://github.com/artur-rios/fortuna-ui/issues/43) | ✅ | UC-42 — Review, Give and Withdraw Consents | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#44](https://github.com/artur-rios/fortuna-ui/issues/44) | ✅ | UC-43 — Export All Personal Data | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#45](https://github.com/artur-rios/fortuna-ui/issues/45) | ✅ | UC-44 — Erase the Account | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#46](https://github.com/artur-rios/fortuna-ui/issues/46) | ✅ | UC-45 — View Instance Health | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#47](https://github.com/artur-rios/fortuna-ui/issues/47) | ✅ | UC-46 — Guard a Route by Session and Role | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#108](https://github.com/artur-rios/fortuna-ui/issues/108) | ✅ | UC-47 — Sign Up | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#153](https://git.techcraftsmen.net/artur-rios/fortuna-ui/issues/153) | ✅ | UC-48 — Sign Up by Invitation | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |

### M-03 — Holdings

| Issue | Status | Work | Spec |
|---|---|---|---|
| [#15](https://github.com/artur-rios/fortuna-ui/issues/15) | ✅ | UC-14 — Manage Financial Accounts | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#16](https://github.com/artur-rios/fortuna-ui/issues/16) | ✅ | UC-15 — Manage Credit Cards | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#17](https://github.com/artur-rios/fortuna-ui/issues/17) | ✅ | UC-16 — Review and Settle a Credit Card Statement | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#18](https://github.com/artur-rios/fortuna-ui/issues/18) | ✅ | UC-17 — Manage Investments | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#19](https://github.com/artur-rios/fortuna-ui/issues/19) | ✅ | UC-18 — Record an Investment Movement or Valuation | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |

### M-04 — Money movement and lifecycle

| Issue | Status | Work | Spec |
|---|---|---|---|
| [#20](https://github.com/artur-rios/fortuna-ui/issues/20) | ✅ | UC-19 — Record a Transaction | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#21](https://github.com/artur-rios/fortuna-ui/issues/21) | ✅ | UC-20 — Update or Delete a Transaction | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#22](https://github.com/artur-rios/fortuna-ui/issues/22) | ✅ | UC-21 — Record a Transfer | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#23](https://github.com/artur-rios/fortuna-ui/issues/23) | ✅ | UC-22 — Record an Installment Purchase | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#24](https://github.com/artur-rios/fortuna-ui/issues/24) | ✅ | UC-23 — Manage Recurring Commitments | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#25](https://github.com/artur-rios/fortuna-ui/issues/25) | ✅ | UC-24 — Reconcile a Transaction | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#26](https://github.com/artur-rios/fortuna-ui/issues/26) | ✅ | UC-25 — Explore Records as a Spreadsheet | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#41](https://github.com/artur-rios/fortuna-ui/issues/41) | ✅ | UC-40 — Restore or Permanently Remove a Deleted Record | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#42](https://github.com/artur-rios/fortuna-ui/issues/42) | ✅ | UC-41 — Read the Audit Trail | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |

### M-05 — Organization and planning

| Issue | Status | Work | Spec |
|---|---|---|---|
| [#27](https://github.com/artur-rios/fortuna-ui/issues/27) | ✅ | UC-26 — Manage the Category Tree | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#28](https://github.com/artur-rios/fortuna-ui/issues/28) | ✅ | UC-27 — Manage Tags and Counterparties | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#29](https://github.com/artur-rios/fortuna-ui/issues/29) | ✅ | UC-28 — Manage Budgets | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#30](https://github.com/artur-rios/fortuna-ui/issues/30) | ✅ | UC-29 — Manage Goals | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |

### M-06 — Ingestion and attachments

| Issue | Status | Work | Spec |
|---|---|---|---|
| [#31](https://github.com/artur-rios/fortuna-ui/issues/31) | ✅ | UC-30 — Connect an Institution | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#32](https://github.com/artur-rios/fortuna-ui/issues/32) | ✅ | UC-31 — Synchronize, Reauthenticate or Revoke a Connection | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#33](https://github.com/artur-rios/fortuna-ui/issues/33) | ✅ | UC-32 — Import a File | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#34](https://github.com/artur-rios/fortuna-ui/issues/34) | ✅ | UC-33 — Monitor an Import Job | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#35](https://github.com/artur-rios/fortuna-ui/issues/35) | ✅ | UC-34 — Review Imported Records | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#36](https://github.com/artur-rios/fortuna-ui/issues/36) | ✅ | UC-35 — Manage a Transaction's Attachments | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |

### M-07 — Insight and output

| Issue | Status | Work | Spec |
|---|---|---|---|
| [#37](https://github.com/artur-rios/fortuna-ui/issues/37) | ✅ | UC-36 — Read an Aggregation as a Chart | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#38](https://github.com/artur-rios/fortuna-ui/issues/38) | ✅ | UC-37 — Drill Into a Chart Aggregation | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#39](https://github.com/artur-rios/fortuna-ui/issues/39) | ✅ | UC-38 — View the Net Position, Projections and Obligations | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |
| [#40](https://github.com/artur-rios/fortuna-ui/issues/40) | ✅ | UC-39 — Export a Data Set | [Use Case Specification](docs/requirements/Use%20Case%20Specification%20Document.md) |

## Changelog

Notable changes in each release are recorded in [CHANGELOG.md](./CHANGELOG.md).

## Contributing

Regenerating the API client and the FFI bindings, running the tests, the delivery workflow, the
branching model and the release process are described in [CONTRIBUTING.md](./CONTRIBUTING.md).

The GitHub repository is a read-only mirror for the real, open-source code of fortuna-ui. Its home is Forgejo, at
https://git.techcraftsmen.net/artur-rios/fortuna-ui. If you want to contribute, e-mail me at arturdev@duck.com.

## Legal

This project is licensed under the [Artur Rios Attribution License](LICENSE). It is free and open source: you may view, use, fork, modify, and extend it, provided you credit the author, Artur Rios, with a link to [artur-rios.tech](https://artur-rios.tech) or [github.com/artur-rios](https://github.com/artur-rios).

Copyright (c) 2026 Artur Rios.
