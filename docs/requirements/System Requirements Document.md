# System Requirements Document — Fortuna UI

## 1. Introduction

### 1.1 Purpose

This document specifies the functional and non-functional requirements for **Fortuna UI**.

The concrete technology stack — framework and language versions, libraries, storage and tooling —
is defined in the [Technology Stack Document](Technology%20Stack%20Document.md). This document
states requirements and refers to that one for specific technologies and versions rather than
restating them.

The financial domain itself is specified by the
[Fortuna API](https://github.com/artur-rios/fortuna-api) and is not restated here either. Where a
requirement below concerns a financial rule, it states what the *client* must do about it — present
it, respect it, or refuse to work around it — never what the rule is.

### 1.2 Scope

Fortuna UI covers: session and identity; instance and mode configuration; the data access layer and
its two transports; holdings; money movement; organization and planning; ingestion; attachments; the
tabular view; charts and drill-down; position and projection; export; record lifecycle and audit;
privacy and data rights; administration; and presentation. Each is one subsection of §3, and each
owns one area code.

### 1.3 Definitions

Terms shared with the [Vision Document](Vision%20Document.md) are defined there and not repeated.
These are additional and specific to this document.

| Term | Definition |
| --- | --- |
| **Transport** | The mechanism by which a repository reaches the Fortuna core — HTTP or FFI. Selected by the device's mode at run time; a local copy uses both, chosen per operation (FR-SY-05). |
| **Repository** | A feature-owned interface over the operations that feature needs, with one implementation per transport. The seam every test substitutes at. |
| **View state** | The state of a data-backed screen: `Loading`, `Loaded`, `Empty` or `Failed`. |
| **Guard** | The single central route redirect that admits or refuses a route by session and role. |
| **Notice** | A message shown to the user, derived from an API answer or a local validation. Never invented. |
| **Reference data** | Currencies, categories, accounts, cards, tags and counterparties — the only data cached, and only in memory. |
| **Envelope** | The `DataOutput` wrapper the API returns, carrying the payload, the messages and the outcome. |
| **Local copy** | A subscriber's data kept in this device's core and synced with the server, which holds the real copy (§3.18). |
| **Device key** | 32 random bytes, made with a local copy and kept in secure storage, that open the copy in the core without a password. It does not encrypt the copy. |
| **Outbox** | The changes made in a local copy and not yet sent, recorded by the core in the same transaction as each change, in order. |
| **Conflict list** | The changes from a local copy that the server refused, each with the server's reason, until the user redoes or discards it. |

---

## 2. System Overview

```mermaid
graph LR
    subgraph Targets
        WEB[Web]
        WIN[Windows]
        LIN[Linux]
        AND[Android]
    end

    subgraph Fortuna UI
        APP[App shell, routing and guard]
        FEAT[Features]
        SHARED[Shared layout and widgets]
        CORE[Core: config, session, storage, result]
        REPO[Repositories]
        HTTPT[HTTP transport]
        FFIT[FFI bindings]
    end

    subgraph Outside
        API[(Fortuna API)]
        NATIVE[Fortuna core library]
        GOOGLE[Google Sign-In]
    end

    WEB --> APP
    WIN --> APP
    LIN --> APP
    AND --> APP
    APP --> FEAT
    FEAT --> SHARED
    FEAT --> CORE
    FEAT --> REPO
    REPO --> HTTPT
    REPO --> FFIT
    HTTPT --> API
    FFIT --> NATIVE
    CORE --> GOOGLE
```

The shape that matters: **features depend on repositories, never on a transport.** `HTTPT` and
`FFIT` are interchangeable below that line, and nothing above it may tell them apart.

---

## 3. Functional Requirements

### 3.1 Session and Identity — `SE`

| ID | Requirement |
| --- | --- |
| FR-SE-01 | The system shall let a user sign in with an email address and a password. |
| FR-SE-02 | The system shall let a user sign in with Google, and shall treat a first Google sign-in as account creation. |
| FR-SE-03 | The system shall present a two-factor challenge when the sign-in response carries one, and shall accept an authenticator code, an emailed code or a recovery code. |
| FR-SE-04 | The system shall grant no access while a two-factor challenge is outstanding, holding the same state as signed out. |
| FR-SE-05 | The system shall let a user of a desktop offline installation create a local account, and shall present its recovery codes once, stating that they cannot be retrieved again. |
| FR-SE-06 | The system shall let a user sign in to a desktop local account. |
| FR-SE-07 | The system shall let a user recover a desktop local account with a recovery code, and shall state that the code is spent. |
| FR-SE-08 | The system shall let a user regenerate their local account's recovery codes. |
| FR-SE-09 | The system shall offer no password reset path for a desktop local account, and shall explain why rather than failing silently. |
| FR-SE-10 | The system shall let a user request a password recovery message and complete a password reset. |
| FR-SE-11 | The system shall let a user verify their email address and request a new verification message. |
| FR-SE-12 | The system shall let a user enable two-factor authentication, choosing an authenticator app, email, or both. |
| FR-SE-13 | The system shall render the authenticator setup as a scannable code and offer the same secret as text. |
| FR-SE-14 | The system shall let a user confirm a pending two-factor setup, and shall present the resulting recovery codes once. |
| FR-SE-15 | The system shall let a user disable two-factor authentication and regenerate its recovery codes. |
| FR-SE-16 | The system shall store the session token only in the platform's secure storage. |
| FR-SE-17 | The system shall retain no credential beyond the request that carries it, and shall clear credential fields when the screen is left. |
| FR-SE-18 | The system shall restore a session at start, verify it against the API before showing any screen that depends on it, and discard it if the API rejects it. A device holding a local copy opens the copy while the API cannot be reached (FR-SY-06). |
| FR-SE-19 | The system shall end the session and ask for credentials again when a token is rejected mid-session, without attempting a silent refresh. On a device holding a local copy the copy stays open (FR-SY-07). |
| FR-SE-20 | The system shall not automatically replay an action interrupted by an authentication failure. A local copy's outbox is the one exception, under FR-SE-36. |
| FR-SE-21 | The system shall clear the token, all cached reference data and all view state on sign-out. |
| FR-SE-22 | The system shall obtain a Google ID token locally and submit it to the API, and shall reach no other external identity service. |
| FR-SE-23 | The system shall answer every sign-in rejection with the message the API returned, without distinguishing causes the API chose to make indistinguishable. |
| FR-SE-24 | The system shall offer account creation from the sign-in screen outside desktop offline mode, with Google and with a name, an email address and a password. |
| FR-SE-25 | The system shall present the API's answer to a credential sign-up as worded, without distinguishing a new address from a registered one. |
| FR-SE-26 | The system shall check a credential sign-up against the instance's rules before submitting it — a name of at most 200 characters, a plausible address of at most 256 characters, a password of at least 8 characters — and shall show each refusal under its field. |
| FR-SE-27 | The system shall ask for the password chosen at sign-up when a confirmation link requires it, and submit it only on the user's explicit action. |
| FR-SE-28 | A 401 from an anonymous authentication route shall not end the session. |
| FR-SE-29 | The system shall read the instance's registration mode once per visit to the sign-up screen, without holding the form for the answer, and shall offer an invitation code field by it: required where the mode is invite only; optional where it is open with invitations, or where the lookup failed or named a mode this build does not know; absent where the instance is closed or open without invitations. |
| FR-SE-30 | The system shall take the invitation code from the `code` parameter of a link to the sign-up screen into the code field, shall ignore any `scope` the link carries, and on the web shall replace the address with `/sign-up` so that no history entry keeps the code. |
| FR-SE-31 | The system shall check an invitation code with the API only once for a code that arrives from a link, after the mode lookup has answered or failed and not at all where the mode takes no code, and when the code field is left with a changed value, never per keystroke; shall send no blank code and none longer than 64 characters to the check; and shall present the result under the field without blocking the sign-up: "This code is valid until <date>." with the expiry in the local date and time; "This invitation code is not valid." where the API answers that the code is not valid; and, where the check cannot be completed, the API's message as worded when the answer carried one, otherwise the application's usual failure text for an unreachable instance. |
| FR-SE-32 | The system shall send an invitation code trimmed, and only where the code field is offered and the code is not blank; shall reject in the form a missing code where the mode is invite only and a code longer than 64 characters; and shall present the API's refusal of a credential sign-up's code under the code field as worded. |
| FR-SE-33 | The system shall tell an account created at once (201) from a sign-up awaiting email confirmation (202) by the API's status, never by its message, and on 201 shall present the API's message with a "Sign in" action. |
| FR-SE-34 | The system shall send the code field's invitation code with a Google sign-in started from the sign-up screen, under FR-SE-32's rules, and shall present the API's refusal as worded. |
| FR-SE-35 | The system shall never log or store an invitation code, and shall clear it with the other sign-up fields when the screen is left. |
| FR-SE-36 | The system shall resume sending a local copy's outbox after an authentication failure only once the same Heimdall subject that holds the copy has signed in again, and shall never send one subject's changes under another subject's session; another subject signing in on that device first signs the copy's subject out (FR-SY-16). |

### 3.2 Configuration and Modes — `CF`

| ID | Requirement |
| --- | --- |
| FR-CF-01 | The system shall read its API address and its identity client configuration from values supplied at build time. |
| FR-CF-02 | The system shall let a user of a self-hosted installation set the instance address, and shall validate that it is a well-formed URL before attempting a request. |
| FR-CF-03 | The system shall operate in one of three modes — connected, self-hosted or desktop offline — and shall present the same interface in all three. |
| FR-CF-04 | The system shall offer local mode on Windows, Linux and Android wherever the installation provides the core library, and start a new installation in it. |
| FR-CF-05 | The system shall offer local mode on the web where the browser supports Web Workers, WebAssembly and OPFS (`navigator.storage.getDirectory`). |
| FR-CF-06 | The system shall report a lost connection as a lost connection outside desktop offline mode, and shall not serve cached data as though it were current. A local copy works offline and its status line says so (FR-SY-11). |
| FR-CF-07 | The system shall present the sign-in paths its mode supports, offering local-account sign-in only in local mode and the identity-provider paths only outside it. |
| FR-CF-08 | The system shall confine platform-specific behavior to file selection, file saving, window chrome, secure-storage backing and offline availability. |
| FR-CF-11 | The system shall remember the mode the user chose for this installation, and start in it. |
| FR-CF-12 | The system shall let one browser tab at a time own the local database on the web, and one copy of the application at a time own it natively (a lock on `<database>.lock`); any other tab or copy shall say that Fortuna is open elsewhere and offer a retry. Another tab of a device holding a local copy works server only instead (FR-SY-15). |
| FR-CF-13 | The system shall request persistent storage when local mode is chosen on the web, and shall show whether the browser granted it. |
| FR-CF-14 | The system shall offer installing the application on the web where the browser allows it. |
| FR-CF-15 | The system shall remind the user on the web to save an archive of the local data once 7 days have passed since the last one, or 3 days while storage is not persistent. |
| FR-CF-16 | The system shall state, where local mode is picked on the web, that the data stays in this browser and can be lost if the browser clears its site data. |

### 3.3 Data Access and Transport — `DA`

| ID | Requirement |
| --- | --- |
| FR-DA-01 | The system shall reach the Fortuna core through repository interfaces, and no feature, provider, screen or widget shall depend on a transport directly. |
| FR-DA-02 | The system shall provide one repository implementation per transport, and shall select between them by the device's mode (per operation in a local copy, FR-SY-05). |
| FR-DA-03 | The system shall behave identically for the same input regardless of transport. |
| FR-DA-04 | The system shall generate its HTTP client from the API's published OpenAPI document, and shall never hand-edit the result. |
| FR-DA-05 | The system shall generate its FFI bindings from the core's published C header, and shall never hand-edit the result. |
| FR-DA-06 | The system shall vendor the core's C header verbatim and shall fail its build when the vendored copy differs from the published one. |
| FR-DA-07 | The system shall confine `dart:ffi` to the bindings layer, and shall enforce that by static analysis. |
| FR-DA-08 | The system shall perform every call across the FFI boundary off the UI isolate. |
| FR-DA-09 | The system shall release every string returned by the core, including on failure paths. |
| FR-DA-10 | The system shall return a result value from every repository operation rather than throwing, so that a failure is a value the interface renders. |
| FR-DA-11 | The system shall carry a monetary amount across either transport as an exact decimal, and shall never parse one through a floating-point type. |
| FR-DA-12 | The system shall attach the session token to every request that requires one, and shall never place it in a URL. |
| FR-DA-13 | The system shall not report a write as successful until the API's response confirms it. |
| FR-DA-14 | The system shall present the API's own reason for a refusal, without substituting, softening or generalizing it. |
| FR-DA-15 | The system shall treat client-side validation as feedback only, submitting and honoring the API's answer even where the client expected success. |
| FR-DA-16 | In desktop offline mode, the system shall read once, when the mode starts, which operations the core exports but does not implement, and shall present every entry point that depends on one as not available offline, with the core's reason and without a retry, rather than offering it. A refusal of that kind that still arrives shall be presented the same way. |

### 3.4 Presentation and Preferences — `PS`

| ID | Requirement |
| --- | --- |
| FR-PS-01 | The system shall support the locales `en-US`, `en-GB`, `en-150` and `pt-BR`, and shall let the user choose among them. |
| FR-PS-02 | The system shall format every number, date and monetary amount according to the chosen locale. |
| FR-PS-03 | The system shall not alter a value when the locale changes — only its rendering. |
| FR-PS-04 | The system shall display every monetary amount with its currency. |
| FR-PS-05 | The system shall not visually sum or compare amounts in different currencies unless the API has converted them. |
| FR-PS-06 | The system shall round only at display, to the currency's own minor-unit precision, and shall never carry a rounded value onward. |
| FR-PS-07 | The system shall let the user choose a display currency, and shall obtain converted figures from the API rather than converting them. |
| FR-PS-08 | The system shall offer light, dark and system theme modes, and shall persist the choice. |
| FR-PS-09 | The system shall persist locale, theme and display currency in non-secure preference storage, and shall never place a token or a credential there. |
| FR-PS-10 | The system shall render every data-backed screen in one of four states — loading, loaded, empty or failed — and shall offer a retry from the failed state. |
| FR-PS-11 | The system shall not present stale content as current while reloading. |
| FR-PS-12 | The system shall distinguish a projected or scheduled figure from a recorded one in every view that shows both. |
| FR-PS-13 | The system shall show a soft-deleted record only where deleted records were asked for, and shall mark it as deleted. |

### 3.5 Holdings — `HO`

| ID | Requirement |
| --- | --- |
| FR-HO-01 | The system shall let a user create, view, update and delete a financial account. |
| FR-HO-02 | The system shall display an account's balance as the API reports it, and shall not compute one. |
| FR-HO-03 | The system shall present an account's currency as fixed after creation. |
| FR-HO-04 | The system shall let a user create, view, update and delete a credit card, including its limit, closing day and due day. |
| FR-HO-05 | The system shall display a card's limit and its consumption as the API reports them. |
| FR-HO-06 | The system shall let a user view a card's billing cycles and the statement of each. |
| FR-HO-07 | The system shall let a user close a statement, and shall present closing as irreversible. |
| FR-HO-08 | The system shall let a user settle a statement from a financial account, and shall present the settlement as a transfer rather than an expense. |
| FR-HO-09 | The system shall mark a charge the API reports as late-arriving in the statement that received it. |
| FR-HO-10 | The system shall let a user create, view, update and delete an investment. |
| FR-HO-11 | The system shall let a user record an investment movement and an investment valuation. |
| FR-HO-12 | The system shall display an investment's position as the API reports it, and shall never price an instrument. |
| FR-HO-13 | The system shall offer only the user's own accounts, cards and investments in any selection. |

### 3.6 Money Movement — `MM`

| ID | Requirement |
| --- | --- |
| FR-MM-01 | The system shall let a user record a transaction with a date, an amount, a direction, an owning account and a category. |
| FR-MM-02 | The system shall accept an amount as an exact decimal and shall never parse one through a floating-point type. |
| FR-MM-03 | The system shall reject an amount that is not greater than zero, in the form, stating why. |
| FR-MM-04 | The system shall reject a date more than one day in the future, in the form, and shall explain that a future movement is a recurring rule or a projection. |
| FR-MM-05 | The system shall let a user attach an optional description, tags and a counterparty to a transaction. |
| FR-MM-06 | The system shall let a user update and delete a transaction. |
| FR-MM-07 | The system shall let a user record a transfer between two of their own accounts, and shall refuse an origin and destination that are the same. |
| FR-MM-08 | The system shall present a transfer as neither an earning nor an expense. |
| FR-MM-09 | The system shall let a user record an installment purchase with a count of at least two, and shall display the resulting installments as the API generated them. |
| FR-MM-10 | The system shall let a user define, update and delete a recurring commitment with a frequency, a start date and an optional end date not before it. |
| FR-MM-11 | The system shall present a recurring commitment as a rule, distinct from the occurrences it has produced. |
| FR-MM-12 | The system shall let a user reconcile a transaction. |
| FR-MM-13 | The system shall show a transaction's source and, where it was imported, the record it derives from. |

### 3.7 Organization and Planning — `OR`

| ID | Requirement |
| --- | --- |
| FR-OR-01 | The system shall let a user create, view, update and delete a category, and shall present the categories as a tree. |
| FR-OR-02 | The system shall not offer a parent category that would create a cycle. |
| FR-OR-03 | The system shall let a user reassign transactions from one category to another. |
| FR-OR-04 | The system shall let a user create, view, update and delete tags. |
| FR-OR-05 | The system shall let a user create, view, update and delete counterparties. |
| FR-OR-06 | The system shall let a user define, view, update and delete a budget for a category over a period. |
| FR-OR-07 | The system shall display budget consumption as the API computes it. |
| FR-OR-08 | The system shall let a user define, view, update and delete a goal with a target amount, a future target date, and at least one account or investment whose holdings it tracks. |
| FR-OR-09 | The system shall display goal progress as the API computes it. |

### 3.8 Ingestion — `IN`

| ID | Requirement |
| --- | --- |
| FR-IN-01 | The system shall list the data sources the instance supports, and shall indicate which are unavailable in the current mode. |
| FR-IN-02 | The system shall obtain the user's consent before initiating any connection that discloses data to an external processor. |
| FR-IN-03 | The system shall let a user connect an institution, reaching the aggregator only through the API. |
| FR-IN-04 | The system shall let a user trigger a synchronization of a connection. |
| FR-IN-05 | The system shall let a user reauthenticate a connection the API reports as requiring it. |
| FR-IN-06 | The system shall let a user revoke a connection, stating that imported data is kept. |
| FR-IN-07 | The system shall let a user select a spreadsheet or statement file and upload it unmodified. |
| FR-IN-08 | The system shall not parse, transform, filter or repair an import file. |
| FR-IN-09 | The system shall validate a selected file's type against what the chosen source accepts before uploading it. |
| FR-IN-10 | The system shall present an import or synchronization as a job with progress, and shall not block the interface while it runs. |
| FR-IN-11 | The system shall keep a running job findable after the user navigates away, and shall keep its outcome available afterwards. |
| FR-IN-12 | The system shall present a job's per-row outcomes as the API reported them — imported, skipped as duplicate, or rejected with a reason — without summarizing them away. |
| FR-IN-13 | The system shall let a user retry a failed import job. |
| FR-IN-14 | The system shall let a user review the raw imported records of a job. |

### 3.9 Attachments — `AT`

| ID | Requirement |
| --- | --- |
| FR-AT-01 | The system shall let a user attach a document to a transaction. |
| FR-AT-02 | The system shall check a selected attachment's type and size against the instance's limits before uploading. |
| FR-AT-03 | The system shall let a user download an attachment and save it through the platform's file saving. |
| FR-AT-04 | The system shall let a user remove an attachment. |
| FR-AT-05 | The system shall show a transaction's attachments alongside it. |

### 3.10 Tabular View — `TB`

| ID | Requirement |
| --- | --- |
| FR-TB-01 | The system shall present records as a paginated grid. |
| FR-TB-02 | The system shall perform filtering, sorting and pagination by asking the API, and shall not filter or sort a full set locally. |
| FR-TB-03 | The system shall let a user filter by date range, account, category, tag, counterparty, direction and amount range. |
| FR-TB-04 | The system shall reject a date range whose start is after its end, in the form. |
| FR-TB-05 | The system shall preserve a view's filters, sort and page position across navigation away and back. |
| FR-TB-06 | The system shall let a user open a record from the grid into its detail. |
| FR-TB-07 | The system shall present a grid with no matching records as an empty state, distinct from a failure. |
| FR-TB-08 | The system shall scroll a grid wider than the viewport within its own bounds, without the page scrolling horizontally. |

### 3.11 Charts and Drill-Down — `CH`

| ID | Requirement |
| --- | --- |
| FR-CH-01 | The system shall present aggregations as charts, in the groupings the API supports — by period, category, account and counterparty. |
| FR-CH-02 | The system shall obtain every aggregation from the API and shall compute none. |
| FR-CH-03 | The system shall let a user select a chart element and descend into the breakdown behind it. |
| FR-CH-04 | The system shall request each drill-down level from the API, and shall not subdivide an aggregate it already holds. |
| FR-CH-05 | The system shall resolve a drill-down at its finest level to the individual transactions behind it. |
| FR-CH-06 | The system shall let a user reverse a drill-down to the level it came from, at every level. |
| FR-CH-07 | The system shall show the current drill path, so that a user always knows what the figures on screen are bounded by. |
| FR-CH-08 | The system shall treat a chart coordinate as presentation only, and shall read a value from the data behind an element rather than from its position. |
| FR-CH-09 | The system shall render charts legibly under both the light and the dark theme. |
| FR-CH-10 | The system shall present a chart with no data as an empty state, distinct from a failure. |

### 3.12 Position and Projection — `PJ`

| ID | Requirement |
| --- | --- |
| FR-PJ-01 | The system shall present the user's net position as the API reports it. |
| FR-PJ-02 | The system shall present forward cash-flow projections over a period the user chooses. |
| FR-PJ-03 | The system shall present committed obligations — installments and recurring commitments not yet materialized. |
| FR-PJ-04 | The system shall mark every projected figure as projected, in every view that mixes it with recorded figures. |
| FR-PJ-05 | The system shall never present a projection as a recorded fact, and shall never persist one. |

### 3.13 Export — `EX`

| ID | Requirement |
| --- | --- |
| FR-EX-01 | The system shall let a user export a data set as CSV, Excel or PDF. |
| FR-EX-02 | The system shall ask the API to produce every export, and shall render none itself. |
| FR-EX-03 | The system shall apply the current view's filters to an export, and shall state what the export covers before producing it. |
| FR-EX-04 | The system shall present an export as a job with progress, without blocking the interface. |
| FR-EX-05 | The system shall save a completed export through the platform's own file saving. |

### 3.14 Lifecycle and Audit — `LC`

| ID | Requirement |
| --- | --- |
| FR-LC-01 | The system shall present deletion and permanent removal as two distinct actions, each separately confirmed. |
| FR-LC-02 | The system shall offer permanent removal only for a record already deleted. |
| FR-LC-03 | The system shall state that a permanent removal cannot be undone. |
| FR-LC-04 | The system shall let a user restore a deleted record. |
| FR-LC-05 | The system shall present the API's refusal to permanently remove a record that is still referenced, with its reason. |
| FR-LC-06 | The system shall let a user read the audit trail of their own records, filtered by period and kind of action. |

### 3.15 Privacy and Data Rights — `PR`

| ID | Requirement |
| --- | --- |
| FR-PR-01 | The system shall present the disclosure and record the user's decision before any data reaches an external processor. |
| FR-PR-02 | The system shall not infer consent from the use of a feature. |
| FR-PR-03 | The system shall let a user review the consents they hold, and the version of what they agreed to. |
| FR-PR-04 | The system shall let a user withdraw a consent wherever it can be granted, and shall state what withdrawing revokes. |
| FR-PR-05 | The system shall re-ask for consent when the API reports the agreed version as outdated. |
| FR-PR-06 | The system shall let a user request a complete export of everything the system holds about them, and retrieve it when ready. |
| FR-PR-07 | The system shall let a user erase their account, confirmed explicitly and separately from any record deletion. |
| FR-PR-08 | The system shall state, before an erasure is confirmed, that it is irreversible and that the audit trail survives without identifying them. |
| FR-PR-09 | The system shall identify the data controller for the current deployment shape, naming the user themselves in self-hosted and offline installations. |
| FR-PR-10 | The system shall surface the privacy notice and the route for rights requests when running against a shared instance. |
| FR-PR-11 | The system shall send no analytics, telemetry or crash report anywhere, and shall include no third-party component that observes use. |
| FR-PR-12 | The system shall write no financial data, credential or token to any log, and shall emit no log at all from a release build. |

### 3.16 Administration — `AD`

| ID | Requirement |
| --- | --- |
| FR-AD-01 | The system shall present an administrative area to an instance administrator and to no other role. |
| FR-AD-02 | The system shall present the instance's health and the status of its dependencies as the API reports them. |
| FR-AD-03 | The system shall present no financial figure, record or aggregate anywhere in the administrative area. |
| FR-AD-04 | The system shall present no financial data to an administrator in any error message or diagnostic. |
| FR-AD-05 | The system shall show an account owner no administrative surface, and no indication that one exists. |
| FR-AD-06 | The system shall guard every route centrally by session and role, and shall apply the same guard to a route reached by a typed URL, a deep link or a restored session. |
| FR-AD-07 | The system shall not rely on a hidden control as a protection, and nothing concealed shall be reachable by manipulating client state. |

### 3.17 Plans and Billing — `BL`

Fortuna is free on the device. On a hosted instance that takes payments, keeping the data on the server and
Open Finance are sold as two plans through Moneta (the API's FR-BL family). The application shows the plans,
hands the user to Moneta's pages to pay, tells them what their subscription allows, and moves their data
between the device and the server. Payment itself happens only on Moneta's pages.

| ID | Requirement |
| --- | --- |
| FR-BL-01 | The system shall read whether payments are enabled, and the plans, from the instance a user would subscribe on: the configured instance in connected and self-hosted modes, and the build's default instance in local mode; a build without a default instance offers no plans in local mode. |
| FR-BL-02 | The system shall show no plan, price, Billing section, subscription notice or billing refusal anywhere when the instance reports payments disabled. |
| FR-BL-03 | The system shall show the plans on a Plans screen: what each adds to the free app (the data on the server, synced between devices, with 1 GB of attachments; Open Finance with up to 5 bank connections), and its monthly and yearly price in the currency of the user's locale where the instance lists one (BRL for Portuguese, otherwise USD), or "Price at checkout" where it lists none; the screen shall say that everything else is free on the device, that there is no trial, and that an account on Fortuna's server needs an invitation; it shall link to the features, prices, terms, refund policy and privacy notice on Fortuna's documentation site (fortuna-api FR-BL-24). |
| FR-BL-04 | The system shall let a user subscribe only while signed in to the instance through Heimdall; from local mode, or signed out, subscribing leads to signing in or signing up by invitation (UC-03, UC-48), leaving the device's local data untouched. |
| FR-BL-05 | The system shall open Moneta's checkout, and Moneta's customer area, at the address the API answers, outside the application: on the web in a new tab opened by the user's own click, elsewhere in the system browser; it shall open only an `https` address on a host name. |
| FR-BL-06 | The system shall, after opening a checkout, say that it is waiting for Moneta to confirm the payment and read the subscription every 5 seconds, and when the application returns to the foreground, until it admits the server or an hour has passed, and let the user stop waiting. |
| FR-BL-07 | The web build shall serve the pages Moneta returns the user to after a checkout and after the customer area, saying what happened and to go back to Fortuna; they need no session, read nothing and send nothing. |
| FR-BL-08 | The system shall present a Billing section in Settings, to a user signed in through Heimdall on an instance that takes payments, with the subscription's source (paid or granted), plan, period, state, renewal or end date, cancellation, scheduled change, and the attachment storage and bank connections used against the plan's allowance. |
| FR-BL-09 | The system shall let a subscriber change their plan or period, saying before they confirm when the change applies and its new price, from the plans and Moneta's timing (a bigger plan or a longer period at once, a smaller plan or a shorter period at the end of the period paid) without asking Moneta; a change to Sync shall say that the bank connections are removed when it applies and that what they imported stays. |
| FR-BL-10 | The system shall let a subscriber cancel, confirmed, saying that the plan holds until the end of the period paid, that the server then stops serving their data and deletes it 30 days later unless they subscribe again, and that the bank connections are removed. |
| FR-BL-11 | The system shall, when the API reports that the user's subscription does not admit the server, show in place of the owner's screens a notice with the plans, the way to subscribe, the way to take the server's data into the device while it is kept, and the way to sign out or return to local mode. |
| FR-BL-12 | The system shall tell the API's billing refusals apart by the code they carry, never by their message, and state each in the place it occurs: a plan without Open Finance where bank connections are, the 5-connection limit, an overdue payment pausing bank synchronizations with the way to pay it, and full attachment storage with the bytes used and allowed. |
| FR-BL-13 | The system shall tell a signed-in subscriber, across the application, that a payment is late while Moneta retries it, that it is overdue and bank synchronizations are paused while Moneta holds it suspended (with the way to pay it), and, once the subscription has ended, the date the server deletes their data with the way to take it into the device and the way to subscribe again. |
| FR-BL-14 | The system shall, once a subscription admits the server and the server holds no data for the account, offer to bring this device's local data up: it unlocks the local account with its password for this transfer only, exports the core's archive, imports it into the server in `empty` mode, and switches the device to the server; or the user starts with an empty server. The device's local database is left in place, unused. |
| FR-BL-15 | The system shall, before a device holding local data switches to an account whose server copy holds data, save that local data as a personal-data archive where the user chooses, and switch only once it is saved. |
| FR-BL-16 | The system shall, while a subscription has ended and the server still keeps its data, offer to take that data into the device: it downloads the server's archive, saves the device's own local data first as an archive where the user chooses if it holds any, creates the device's local account if there is none (UC-06), imports the archive into the core (`empty` or `replace` mode) and switches the device to local mode. |
| FR-BL-17 | The system shall, when a user subscribes again while the server still keeps their data, keep the server's copy unless the user chooses this device's: the server's copy is then saved as an archive where the user chooses before this device's data replaces it (`replace` mode). |
| FR-BL-18 | The system shall present to an instance administrator, on an instance that takes payments, the users with their name, email address, creation date and subscription, and let the administrator grant a plan until a date or with no end, and remove a grant, confirmed, stating that the user's data is deleted 30 days later unless they subscribe. |

### 3.18 Local Copy and Sync — `SY`

A subscriber chooses, per device, between keeping the data on the server only and keeping a copy of it on the
device. A local copy works offline with the whole application except the operations that run only on the server.
The core records every change made in the copy in its outbox; the application sends the outbox to the server and
takes in the changes made elsewhere through the server's change feed (the API's FR-SY family). The server's copy
stays the real one: a change the server refuses goes to a conflict list, and nothing is dropped silently.

| ID | Requirement |
| --- | --- |
| FR-SY-01 | The system shall offer, in Settings → This device, the choice between *Server only* and *Keep a copy on this device*, at any time, only to a user signed in through Heimdall whom the server admits (a subscription or a grant, or an instance that takes no payments), on a platform where local mode is available (FR-CF-04, FR-CF-05), and on an instance whose `GET /api/server` says it offers local copies. |
| FR-SY-02 | The system shall, when the user chooses *Keep a copy on this device*, ask the device's core what it holds before anything is downloaded, and require it to hold no data, or data already settled (moved to the server or saved as an archive, FR-BL-14, FR-BL-15), leading the user through saving it first otherwise; data an earlier copy kept as local data is opened in local mode first and never discarded, and a copy this device has no key for, or data no account here can open, is discarded only once the user confirms it; then make the device key (FR-SY-04), download the account's copy into the core with its progress shown, and switch the device's data path to the core (FR-SY-05) only once the copy is complete. On the web it shall first request persistent storage and show whether the browser granted it, as FR-CF-13 does, because an evicted copy would lose the changes not yet sent. |
| FR-SY-03 | The system shall, when the user chooses *Server only* on a device holding a local copy, first send the whole outbox, which needs a connection; if conflicts remain, let the user redo or discard each (FR-SY-13) or keep the copy; and only then erase the copy and its device key and switch the device's data path to the server. |
| FR-SY-04 | The system shall open a local copy in the core with a device key of 32 random bytes made when the copy is made, without asking for a password; it shall keep the key only in the platform's secure storage, beside the session token, and never in preferences, a log or a request. The key authenticates the application to the core and does not encrypt the copy, which is stored on the device as local mode's database is. |
| FR-SY-05 | The system shall, in a local copy, send every operation the core answers to the core, and send to the server, needing a connection, the operations that run only there: sign-in, billing, Open Finance, consents, users, exchange-rate synchronization, manual exchange rates, file imports (Excel and PDF), import jobs with their review and reconciliation, the personal-data import, and erasure. Offline, these shall show the application's existing message that they need a connection. |
| FR-SY-06 | The system shall, at start on a device holding a local copy, open the copy with the device key when the API cannot be reached, and admit the subject that holds it to the screens the core answers; it shall verify the stored session against the API once the API is reachable, and sync only while that session is valid. |
| FR-SY-07 | The system shall, when the API rejects the token on a device holding a local copy, end the server session and keep the copy open: the token is discarded, sync and the server-only operations pause, and sign-in is offered from the status line. |
| FR-SY-08 | The system shall run sync application-wide while the application is open and a local copy is kept: at start, when the application returns to the foreground, a few seconds after a local write, and every 5 minutes, one cycle at a time and without blocking the interface. |
| FR-SY-09 | The system shall, in each sync cycle, send the whole outbox in order, then take in the server's changes page by page until the server reports no more, then download the attachment files the device lacks; when the server no longer serves the device's cursor, it shall send the outbox and then take a fresh copy. |
| FR-SY-10 | The system shall act on the server's answer to each change it sends: a 2xx settles the change (the record versions stored, the ids the server superseded rewritten, the records it dropped removed); an unreachable server, a timeout or a 5xx stops the cycle and retries it with backoff from 5 seconds, doubling to 5 minutes; a 401 stops sync until the same subject signs in again (FR-SE-36); a 402 stops sync and shows the billing notice (FR-BL-11 … FR-BL-13); a 400 with the code `invalid-cursor` (the app's own `Fortuna-Copy-Cursor` refused) stops the cycle as a server it can't go on with and retries it with the same backoff; a 409 with the code `copy-account-erased` stops sync as FR-SY-18 says; any other 400, 403, 404, 409, 412, 413 or 422 moves the change to the conflict list with the server's message, together with every later pending change that names a record it touched or created (its route or body holds that record's id, transitively), unsent, with the reason "depends on a refused change"; then takes the server's current state of those records, and goes on with the next change. |
| FR-SY-11 | The system shall show, across the owner's application while a local copy is kept, a status line with sync's state: synced, the number of changes waiting, offline, paused (sign in, or payment), stopped because the copy belongs to an account that was erased (FR-SY-18), or the number of conflicts. |
| FR-SY-12 | The system shall present the conflict list, oldest first, with each refused change: what it was, in words, when it was made, and the server's reason. |
| FR-SY-13 | The system shall let the user redo or discard a conflict. *Redo*, online only, sends the change straight to the server against its current data, not through the core: a new replay id, the same body and assigned ids, and the server's current version as the base; on success the records it touched arrive through the next pull of the feed (which waits for an empty outbox), and a second refusal keeps it in the list with the new reason. *Discard* removes it. A conflict shall leave the list in no other way. |
| FR-SY-14 | The system shall download a local copy's attachment files in the background after a catch-up, within the plan's 1 GB of attachments and the device's storage; open a file not yet downloaded only online; send a file uploaded offline through the outbox with its bytes; and treat a refusal over the storage allowance as a conflict. |
| FR-SY-15 | The system shall, on the web, open the local copy and sync it only in the tab that holds the core; another tab of the same application shall work server only, online, and its changes reach the first tab through the feed. |
| FR-SY-16 | The system shall, when the user signs out of a device holding a local copy with changes that have not reached the server, say how many, conflicts included, and let the user send them (online), save the whole copy as a personal-data archive where they choose and sign out, or cancel. Signing out shall erase the copy and its device key; the device keeps its choice, and the next sign-in on it downloads the copy again. |
| FR-SY-17 | The system shall, once the subscription no longer admits the server, keep a device's local copy as its free local data: the changes not sent stay applied on the device, the outbox and the conflict list are dropped after the system says how many changes will not reach the server, and the user sets a local-account password (UC-06) to go on in local mode. |
| FR-SY-18 | The app shall send the copy's feed cursor with every change it sends from the outbox and every Redo, and when the server answers that the copy belongs to an account that was erased (409 `copy-account-erased`) it shall stop syncing that copy, keep its pending changes and conflicts, never take it fresh, keep that stop with the copy (its marker), so that it holds across restarts until the copy ends, and offer to keep the copy as local data or to sign out; with nothing pending and no conflict, *Server only* erases the copy as UC-56 does. |

---

## 4. Data Model

### 4.0 Identifier Strategy

This application defines no identifiers of its own. Every record it displays is addressed by the
identifier the API assigned it, carried opaquely: the client neither parses, derives, orders nor
constructs one, and treats them as strings whose only meaningful operation is equality.

The two identifiers the client does own are local and non-durable: a **view key**, distinguishing
one open view's state from another's within a session, and a **job handle**, which wraps the API's
own job identifier for tracking purposes. Neither is ever sent to the API as though it were a
domain identifier, and neither survives a restart.

### 4.1 Entity Relationship Diagram

```mermaid
erDiagram
    APPLICATION ||--o| SESSION : "holds at most one"
    APPLICATION ||--|| INSTANCE_CONFIGURATION : "is bound to"
    APPLICATION ||--|| PREFERENCES : "holds"
    CREDENTIAL ||--o| SESSION : "may yield"
    CREDENTIAL ||--o| TWO_FACTOR_CHALLENGE : "may yield"
    TWO_FACTOR_CHALLENGE ||--o| SESSION : "completes into"
    SESSION ||--o{ VIEW : "scopes"
    VIEW ||--|| QUERY_STATE : "holds"
    VIEW ||--o| DRILL_PATH : "holds when charted"
    DRILL_PATH ||--|{ AGGREGATION_LEVEL : "is an ordered trail of"
    PENDING_UPLOAD ||--o| JOB_HANDLE : "yields once accepted"
    JOB_HANDLE ||--|{ NOTICE : "reports"
    MONEY_VALUE }o--|| CURRENCY : "is denominated in"
    SESSION ||--o{ REFERENCE_CACHE : "scopes"
    APPLICATION ||--o| LOCAL_COPY : "keeps at most one"
    SESSION ||--o| LOCAL_COPY : "holds through its subject"
```

### 4.2 Session Fields

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| SubjectReference | string | Required | The opaque subject the API's token names. Never displayed as an identity. |
| Role | enum | Required — account owner or instance administrator | What the guard admits. |
| Mode | enum | Required — connected, self-hosted or desktop offline | Which shape this installation runs in. |
| Token | string | Required; secure storage only | Never in preferences, never in a URL, never in state that outlives the session. |
| ExpiresAt | timestamp | Optional | When known, used to end the session proactively rather than on the next refusal. |

### 4.3 TwoFactorChallenge Fields

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| ChallengeToken | string | Required; held in memory only | Proves the first factor succeeded. Never written to storage. |
| Methods | list of enum | Required, at least one | Which second factors this account accepts. |
| ExpiresAt | timestamp | Required | After which the challenge is abandoned and sign-in restarts. |

### 4.4 InstanceConfiguration Fields

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| Address | string | Required in connected and self-hosted modes; a well-formed URL | Where the API is. Absent in desktop offline mode. |
| Mode | enum | Required | Which of the three shapes. |
| OfflineAvailable | bool | Required | Whether this installation carries the core library. On the web, true where the browser supports Web Workers, WebAssembly and OPFS. |

### 4.5 Preferences Fields

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| ThemeMode | enum | Required — light, dark or system | Defaults to system. |
| Locale | enum | Required — `en-US`, `en-GB`, `en-150` or `pt-BR` | Defaults to the platform's, falling back to `en-US`. |
| DisplayCurrency | string | Optional; an ISO 4217 code the API supports | Absent means each figure shows in its own currency. |

### 4.6 MoneyValue Fields

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| Amount | decimal | Required; **never a floating-point type** | Parsed from the API's string form and held exactly. |
| CurrencyCode | string | Required; ISO 4217 | An amount is never carried without it. |
| IsProjected | bool | Required | Whether this figure is a forecast rather than a record. Drives the distinction `FR-PS-12` requires. |

### 4.7 QueryState Fields

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| Filters | map | Optional | The filter set, submitted to the API rather than applied locally. |
| Sort | string | Optional | The field and direction, submitted to the API. |
| Page | int | Required; at least 1 | The current page. |
| PageSize | int | Required; bounded by what the API accepts | How many records per page. |

### 4.8 DrillPath Fields

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| Levels | ordered list | Required; at least one | The trail descended, coarsest first. Its length is the current depth. |
| Bounds | map | Required | What the current level is filtered by — what the figures on screen are bounded by. |

### 4.9 JobHandle Fields

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| JobId | string | Required | The API's own job identifier, carried opaquely. |
| Kind | enum | Required — import, synchronization or export | What is running. |
| Status | enum | Required | As the API reports it. |
| Progress | int | Optional | Where the API supplies one. |
| Outcome | object | Optional | The per-row results or the produced file, once finished. |

### 4.10 LocalCopy Fields

What the application holds about a local copy. The copy's records, its outbox, its conflict list, the server's
address, the subject and the feed's cursor are the core's, kept in its database (the API's FR-SY family).

| Field | Type | Constraints | Description |
| --- | --- | --- | --- |
| DeviceMode | enum | Required — server only or keep a copy | This device's choice (FR-SY-01). Kept after sign-out (FR-SY-16). |
| DeviceKey | bytes | 32 random bytes; secure storage only | Opens the copy in the core (FR-SY-04). Erased with the copy. |
| SyncState | enum | Held in memory only — synced, changes waiting, offline, paused for sign-in, paused for payment, or conflicts | What the status line shows (FR-SY-11). |

---

## 5. Screen Surface Overview

This application's interface surface is its screens, not endpoints. Each is reached by a route, and
every route passes the single central guard (`FR-AD-06`).

### 5.1 Session and configuration

| Route | Screen | Access | Requirement |
| --- | --- | --- | --- |
| `/setup` | Instance and mode configuration | Anonymous | FR-CF-02 |
| `/sign-in` | Credential and Google sign-in | Anonymous | FR-SE-01, FR-SE-02 |
| `/sign-up` | Sign-up with Google or with credentials (UC-47), and by invitation, `?code=` from the invitation's link (UC-48) | Anonymous | FR-SE-24, FR-SE-25, FR-SE-26, FR-SE-29 … FR-SE-35 |
| `/sign-in/two-factor` | Two-factor challenge | Challenge held | FR-SE-03 |
| `/sign-in/local` | Local account sign-in | Anonymous, offline mode | FR-SE-06 |
| `/sign-in/local/create` | Local account creation | Anonymous, offline mode | FR-SE-05 |
| `/sign-in/local/recover` | Local account recovery | Anonymous, offline mode; it stays open once recovery has signed the user in, to show the new codes | FR-SE-07 |
| `/password-recovery` | Password recovery and reset | Anonymous | FR-SE-10 |
| `/verify-email` | Email verification, and confirmation of a sign-up (UC-47) | Anonymous | FR-SE-11, FR-SE-27 |
| `/plans` | The plans and their prices (UC-49) | Anyone, in every mode, where the instance takes payments | FR-BL-03 |
| `/billing/subscribed`, `/billing/checkout-closed`, `/billing/done` | The pages Moneta returns the user to — *web build* | Anonymous | FR-BL-07 |

### 5.2 The owner's application

| Route | Screen | Access | Requirement |
| --- | --- | --- | --- |
| `/` | Overview: net position, recent movement, budget and goal summary | Owner | FR-PJ-01 |
| `/accounts`, `/accounts/:id` | Financial accounts | Owner | FR-HO-01 |
| `/cards`, `/cards/:id` | Credit cards | Owner | FR-HO-04 |
| `/cards/:id/statements/:statementId` | A statement, its charges and its settlement | Owner | FR-HO-06 |
| `/investments`, `/investments/:id` | Investments, movements and valuations | Owner | FR-HO-10 |
| `/transactions` | The spreadsheet view | Owner | FR-TB-01 |
| `/transactions/new`, `/transactions/:id` | Recording and editing money movement | Owner | FR-MM-01 |
| `/transfers/new` | Recording a transfer | Owner | FR-MM-07 |
| `/installments/new` | Recording an installment purchase | Owner | FR-MM-09 |
| `/recurring` | Recurring commitments | Owner | FR-MM-10 |
| `/categories` | The category tree | Owner | FR-OR-01 |
| `/tags`, `/counterparties` | Tags and counterparties | Owner | FR-OR-04, FR-OR-05 |
| `/budgets`, `/goals` | Budgets and goals | Owner | FR-OR-06, FR-OR-08 |
| `/insight` | Charts and drill-down | Owner | FR-CH-01 |
| `/insight/projections` | Projections and committed obligations | Owner | FR-PJ-02 |
| `/sources` | Data sources, connections and consent | Owner | FR-IN-01 |
| `/imports`, `/imports/:jobId` | Import files, jobs and imported records | Owner | FR-IN-07, FR-IN-10 |
| `/deleted` | Deleted records: restore or remove permanently | Owner | FR-LC-01 |
| `/audit` | The audit trail | Owner | FR-LC-06 |
| `/settings` | Theme, locale, display currency | Owner, administrator | FR-PS-01 |
| `/settings/security` | Two-factor setup and recovery codes | Owner | FR-SE-12 |
| `/settings/privacy` | Consents, complete export, erasure, controller and notice | Owner | FR-PR-03 |
| `/settings/billing` | The subscription, its usage, change, cancellation and the customer area (UC-51) | Owner signed in through Heimdall, where the instance takes payments | FR-BL-08 |
| `/settings/device` | This device: *Server only* or *Keep a copy on this device*, and the sync status (UC-55, UC-56, UC-58) | Owner signed in through Heimdall and admitted by the server, on a platform with the core, where the instance offers local copies | FR-SY-01 |
| `/settings/device/conflicts` | The conflict list (UC-59) | Owner, on a device holding a local copy | FR-SY-12 |

### 5.3 The administrator's application

| Route | Screen | Access | Requirement |
| --- | --- | --- | --- |
| `/admin` | Instance overview and health | Administrator | FR-AD-02 |
| `/admin/users` | The users and their subscriptions; grants (UC-54) | Administrator, where the instance takes payments | FR-BL-18 |

---

## 6. Non-Functional Requirements

| ID | Category | Requirement |
| --- | --- | --- |
| NFR-01 | Performance | The system shall hold 60 frames per second during scrolling and chart animation, with no frame exceeding 16 ms. |
| NFR-02 | Performance | The system shall paint a screen backed by a single API read within 100 ms of that response arriving. |
| NFR-03 | Performance | The system shall reach an interactive first screen within 3 seconds of a cold start on desktop, and within 5 seconds on the web over a normal connection. |
| NFR-04 | Performance | The system shall never block the interface on work the API defines as asynchronous. |
| NFR-05 | Performance | The system shall never block the UI isolate on a call across the FFI boundary. |
| NFR-06 | Correctness | The system shall represent no monetary value as a binary floating-point type, at any layer, and shall enforce this by static analysis and by test. |
| NFR-07 | Security | The system shall store the session token only in the platform's secure storage. |
| NFR-08 | Security | The system shall retain no credential beyond the request carrying it. |
| NFR-09 | Security | The system shall transmit no data to any destination other than the Fortuna API and the Google sign-in endpoint. |
| NFR-10 | Security | The system shall enforce access by a single central route guard rather than per screen. |
| NFR-11 | Privacy | The system shall include no analytics, telemetry or crash reporting. |
| NFR-12 | Privacy | The system shall satisfy the GDPR and the LGPD in the obligations that fall to a client: consent before disclosure, a complete export, and an erasure path. |
| NFR-13 | Reliability | The system shall release every string returned across the FFI boundary, including on failure paths. |
| NFR-14 | Reliability | The system shall present a failure as a failure, offering a retry, and shall never present stale data as current. |
| NFR-15 | Portability | The system shall build and run on web, Windows, Linux and Android from one source, with platform-specific code confined to what `FR-CF-08` names. |
| NFR-16 | Portability | The system shall render legibly under both light and dark themes, and at mobile, tablet and desktop widths. |
| NFR-17 | Accessibility | The system shall label every interactive element for assistive technology, and shall not convey meaning by color alone — including the distinction between projected and recorded figures. |
| NFR-18 | Maintainability | The system shall keep generated code generated: the API client and the FFI bindings are never hand-edited, and CI fails on drift. |
| NFR-19 | Maintainability | The system shall keep the transport invisible above the data layer, so that a feature is written once and works under both. |
| NFR-20 | Localization | The system shall present every user-facing string, number, date and amount in the chosen locale, with no hard-coded formatting. |
| NFR-21 | Performance | The system shall keep the web core's `.wasm` file within 2.5 MB gzip-compressed. |
| NFR-22 | Performance | The system shall load the web core only when local mode is in use, so that connected use downloads none of it. |

---

## 7. Authorization Matrix

| Operation | Anonymous | Account owner | Instance administrator |
| --- | --- | --- | --- |
| Configure the instance and mode | ✅ | ✅ | ✅ |
| Sign in, complete a challenge, recover a password | ✅ | ⚠️ already signed in | ⚠️ already signed in |
| Create or recover a desktop local account | ⚠️ offline mode only | ❌ | ❌ |
| Manage own two-factor authentication | ❌ | ✅ | ✅ |
| View and manage own holdings | ❌ | ✅ | ❌ |
| Record and manage own money movement | ❌ | ✅ | ❌ |
| Manage own categories, tags, counterparties, budgets and goals | ❌ | ✅ | ❌ |
| Manage own connections and imports | ❌ | ✅ | ❌ |
| Read own tables, charts, drill-downs, position and projections | ❌ | ✅ | ❌ |
| Export own data | ❌ | ✅ | ❌ |
| Restore or permanently remove own deleted records | ❌ | ✅ | ❌ |
| Read own audit trail | ❌ | ✅ | ❌ |
| Give, review or withdraw own consents | ❌ | ✅ | ❌ |
| Export all own personal data, or erase own account | ❌ | ✅ | ❌ |
| Choose theme, locale and display currency | ❌ | ✅ | ✅ |
| Reach the administrative area | ❌ | ❌ | ✅ |
| View instance health | ❌ | ❌ | ✅ |
| View the plans | ⚠️ where the instance takes payments | ✅ | ✅ |
| Subscribe, change plan, cancel, reach Moneta's customer area | ❌ | ⚠️ signed in through Heimdall | ❌ |
| Move own data between the device and the server | ❌ | ✅ | ❌ |
| Keep a copy on this device, sync it, redo or discard its conflicts | ❌ | ⚠️ signed in through Heimdall, admitted by the server, where the instance offers local copies | ❌ |
| List users and their subscriptions, grant a plan | ❌ | ❌ | ⚠️ where the instance takes payments |
| See any user's financial figures | ❌ | ⚠️ their own only | ❌ |

**Legend:** ✅ allowed · ⚠️ allowed under the stated condition · ❌ denied.

The last row is the one to read twice. An instance administrator is denied financial data
everywhere, without exception — the interface offers no path to it, and the API refuses it besides.

---

## 8. Lifecycle Strategy

Three lifecycles matter to this application: the session, a data-backed view, and a record's
deletion. The first two are the client's own; the third mirrors the API's and is presented, never
reimplemented.

```mermaid
flowchart TD
    START[Application start] --> CFG{Instance configured?}
    CFG -->|No| SETUP[Setup screen]
    SETUP --> CFG
    CFG -->|Yes| RESTORE{Token in secure storage?}
    RESTORE -->|No| SIGNIN[Sign-in screen]
    RESTORE -->|Yes| VERIFY{API accepts it?}
    VERIFY -->|No| DISCARD[Discard token] --> SIGNIN
    VERIFY -->|Yes| IN[Signed in]
    SIGNIN --> CRED{Credentials accepted?}
    CRED -->|No| SIGNIN
    CRED -->|Challenge| CHAL[Two-factor challenge]
    CHAL -->|Second factor accepted| IN
    CHAL -->|Expired or refused| SIGNIN
    CRED -->|Yes| IN
    IN -->|Token rejected mid-session| CLEAR[Clear token, cache and view state] --> SIGNIN
    IN -->|Sign out| CLEAR
```

**Deletion, as the interface presents it.** The API's two stages are two separate, separately
confirmed actions, and the interface never collapses them. Deleting a record removes it from every
view except the deleted-records view, where it is marked as deleted and can be restored. Permanent
removal is offered only from there, is stated to be irreversible, and is refused by the API while
any live record still references the target — a refusal presented with its reason rather than
pre-empted by a hidden control.

**Erasure is not that lifecycle.** Erasing an account is a single irreversible act with its own
confirmation, and the interface says plainly that it is not a deletion that can be restored, and
that the audit trail survives without identifying the user.

---

## 9. Traceability

### 9.1 Area codes

| Domain area | Code | Requirements |
| --- | --- | --- |
| Session and identity | `SE` | FR-SE-01 … FR-SE-36 |
| Configuration and modes | `CF` | FR-CF-01 … FR-CF-08, FR-CF-11 … FR-CF-16 |
| Data access and transport | `DA` | FR-DA-01 … FR-DA-16 |
| Presentation and preferences | `PS` | FR-PS-01 … FR-PS-13 |
| Holdings | `HO` | FR-HO-01 … FR-HO-13 |
| Money movement | `MM` | FR-MM-01 … FR-MM-13 |
| Organization and planning | `OR` | FR-OR-01 … FR-OR-09 |
| Ingestion | `IN` | FR-IN-01 … FR-IN-14 |
| Attachments | `AT` | FR-AT-01 … FR-AT-05 |
| Tabular view | `TB` | FR-TB-01 … FR-TB-08 |
| Charts and drill-down | `CH` | FR-CH-01 … FR-CH-10 |
| Position and projection | `PJ` | FR-PJ-01 … FR-PJ-05 |
| Export | `EX` | FR-EX-01 … FR-EX-05 |
| Lifecycle and audit | `LC` | FR-LC-01 … FR-LC-06 |
| Privacy and data rights | `PR` | FR-PR-01 … FR-PR-12 |
| Administration | `AD` | FR-AD-01 … FR-AD-07 |
| Plans and billing | `BL` | FR-BL-01 … FR-BL-18 |
| Local copy and sync | `SY` | FR-SY-01 … FR-SY-18 |

### 9.2 Feature to requirements

| Feature | Requirements |
| --- | --- |
| F-01 Sign in and session | FR-SE-01 through FR-SE-09, FR-SE-16 through FR-SE-35 |
| F-02 Credential and two-factor management | FR-SE-10 through FR-SE-15 |
| F-03 Instance and mode configuration | FR-CF-01 through FR-CF-08, FR-CF-11 through FR-CF-16 |
| F-04 Holdings | FR-HO-01 through FR-HO-05, FR-HO-10 through FR-HO-13 |
| F-05 Credit card cycles | FR-HO-06 through FR-HO-09 |
| F-06 Money movement | FR-MM-01 through FR-MM-13 |
| F-07 Organization | FR-OR-01 through FR-OR-05 |
| F-08 Planning | FR-OR-06 through FR-OR-09 |
| F-09 Ingestion | FR-IN-01 through FR-IN-14 |
| F-10 Attachments | FR-AT-01 through FR-AT-05 |
| F-11 Spreadsheet view | FR-TB-01 through FR-TB-08 |
| F-12 Charts and drill-down | FR-CH-01 through FR-CH-10 |
| F-13 Position and projection | FR-PJ-01 through FR-PJ-05 |
| F-14 Export | FR-EX-01 through FR-EX-05 |
| F-15 Lifecycle and audit | FR-LC-01 through FR-LC-06 |
| F-16 Data rights | FR-PR-01 through FR-PR-12 |
| F-17 Administration | FR-AD-01 through FR-AD-07 |
| F-18 Presentation | FR-PS-01 through FR-PS-13 |
| F-19 Plans and billing | FR-BL-01 through FR-BL-18 |
| F-20 Local copy synced with the server | FR-SY-01 through FR-SY-18, FR-SE-36 |

The `DA` area realizes no single feature: it is the layer every feature is built on, and it is
traced by business rule below and exercised by the use cases that cross it.

### 9.3 Business rule to requirements

| Business Rule | Realized by |
| --- | --- |
| BR-01 The API is the sole authority | FR-DA-01, FR-DA-13, FR-HO-02, FR-CH-02 |
| BR-02 No figure computed locally | FR-HO-02, FR-HO-05, FR-HO-12, FR-OR-07, FR-OR-09, FR-CH-02, FR-PJ-01 |
| BR-03 Validation is feedback, not permission | FR-DA-15, FR-MM-03, FR-MM-04 |
| BR-04 Nothing succeeds on optimism | FR-DA-13 |
| BR-05 The API's reason is shown | FR-DA-14, FR-LC-05, FR-SE-23 |
| BR-06 Money is an exact decimal | FR-DA-11, FR-MM-02, NFR-06 |
| BR-07 Currency always accompanies an amount | FR-PS-04, FR-PS-05 |
| BR-08 Rounding at display only | FR-PS-06 |
| BR-09 Locale formats, never alters | FR-PS-02, FR-PS-03, NFR-20 |
| BR-10 A chart coordinate is not a value | FR-CH-08 |
| BR-11 Projected is distinguishable | FR-PS-12, FR-PJ-04, NFR-17 |
| BR-12 Deleted records are marked | FR-PS-13 |
| BR-13 Aggregates are drillable and reversible | FR-CH-03, FR-CH-05, FR-CH-06, FR-CH-07 |
| BR-14 Drill-down is requested, not derived | FR-CH-04 |
| BR-15 Credentials are never retained | FR-SE-17, FR-SE-35, NFR-08 |
| BR-16 Tokens live in secure storage | FR-SE-16, FR-DA-12, NFR-07 |
| BR-17 Expiry ends the session | FR-SE-19, FR-SE-20 |
| BR-18 Sign-out clears everything | FR-SE-21 |
| BR-19 A challenge grants nothing | FR-SE-04 |
| BR-20 Authentication only through the API | FR-SE-22, NFR-09 |
| BR-21 The interface shows only what the role may do | FR-AD-01, FR-AD-03, FR-AD-05 |
| BR-22 Guarding is central | FR-AD-06, NFR-10 |
| BR-23 Hiding is not protection | FR-AD-07 |
| BR-24 One interface across modes | FR-CF-03 |
| BR-25 Local mode where the core is, by default | FR-CF-04, FR-CF-05, FR-CF-07, FR-CF-11, FR-CF-12, FR-CF-13, FR-CF-14, FR-CF-15, FR-CF-16, NFR-21, NFR-22 |
| BR-26 No pretending to be online | FR-CF-06, NFR-14 |
| BR-27 Platform branching is confined | FR-CF-08, NFR-15 |
| BR-28 Import files are untouched | FR-IN-07, FR-IN-08 |
| BR-29 Exports are the API's | FR-EX-02, FR-EX-05 |
| BR-30 Async work never blocks | FR-IN-10, FR-IN-11, FR-EX-04, NFR-04 |
| BR-31 Per-row outcomes are shown | FR-IN-12, FR-IN-14 |
| BR-32 No persistent financial data | FR-PR-12, NFR-11 |
| BR-33 Reference data is invalidated | FR-PS-11 |
| BR-34 Nothing is logged outward | FR-PR-11, FR-PR-12, NFR-09 |
| BR-35 The transport is invisible | FR-DA-01, FR-DA-02, FR-DA-03, NFR-19 |
| BR-36 Generated code is generated | FR-DA-04, FR-DA-05, FR-DA-06, NFR-18 |
| BR-37 The boundary is off-isolate and leak-free | FR-DA-07, FR-DA-08, FR-DA-09, NFR-05, NFR-13 |
| BR-38 The controller depends on the shape | FR-PR-09, FR-PR-10 |
| BR-39 Nothing observes the user | FR-PR-11, NFR-11 |
| BR-40 Consent precedes disclosure | FR-IN-02, FR-PR-01, FR-PR-02, FR-PR-04, FR-PR-05 |
| BR-41 Export and erasure are reachable | FR-PR-06, FR-PR-07, NFR-12 |
| BR-42 Erasure is presented as irreversible | FR-PR-08, FR-LC-03 |
| BR-43 Only the server and Open Finance are paid | FR-BL-02, FR-BL-03, FR-BL-11 |
| BR-44 Payment happens on Moneta's pages | FR-BL-05, FR-BL-06, FR-BL-07 |
| BR-45 Prices are Moneta's | FR-BL-01, FR-BL-03, FR-BL-09 |
| BR-46 Data moves whole, and the side replaced is saved first | FR-BL-14 … FR-BL-17 |
| BR-47 The server's copy is the real one | FR-SY-05, FR-SY-10, FR-SY-13 |
| BR-48 Nothing made on the device is dropped silently | FR-SY-03, FR-SY-09, FR-SY-10, FR-SY-12, FR-SY-13, FR-SY-14, FR-SY-16, FR-SY-17, FR-SY-18 |
| BR-49 Changes are sent only under their own subject | FR-SE-36, FR-SY-06, FR-SY-07, FR-SY-10 |
| BR-50 Signing out takes the copy away | FR-SY-04, FR-SY-16, FR-SE-21 |
