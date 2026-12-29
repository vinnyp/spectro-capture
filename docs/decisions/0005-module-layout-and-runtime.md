# ADR-0005: Module layout, the device seam, and who runs the work

**Status:** Accepted — ratified 2026-12-29 by the project owner. Amended the same day: the vendor SDK moves to a separate live build ([ADR-0002](0002-v1-instrument-scope.md), Decision 7).
**Date:** 2026-12-29
**Depends on:** [ADR-0001](0001-rust-core-swiftui-shell.md) (Rust core, SwiftUI shell, UniFFI boundary)
**Evidence:** [boundary spike](../briefs/rust-boundary-spike-results.md); [Rust research §3, §6, §7](../briefs/rust-primary-language-research-results.md); [architecture research §2](../briefs/macos-swiftui-app-architecture-research-results.md). No shipped app was found with this exact shape, so the layout is reasoned from those sources rather than copied from a precedent.

## Context

ADR-0001 puts business logic, storage and color math in Rust, and the interface and vendor SDK in Swift. It leaves open where each piece lives, where the device seam sits, and which threads do the work. The locked PRDs add constraints:

- A plain clone with no instrument and no license runs the whole app against the Demo Device (Device R6.2, R6.3).
- One authority owns the device connection, and a user's action cancels a background attempt in flight (Device R1.15). A trigger press during a scan is rejected at once and never queued (Capture R4.3). A silent device halts within a time limit (Device R5.13).
- A capture save never waits on another app's read, and editing is never blocked by a clearing that is waiting (Data Foundation F60–F63).
- Tests control the clock, network, disk space, Bluetooth permission, audio state and store faults (Device R6.9–R6.20). Where the macOS-side test doubles live is Device OQ 21.
- Something must run the timer that retries clearing deleted text, and keep App Nap from slowing it (post-lock, ADR-0005 inputs).

## Decision

### 1. Repository layout

```
core/                     Cargo workspace. Builds and tests on Linux
  spectro-color/          spectra to XYZ, Lab, sRGB; ΔE2000; gamut test
  spectro-catalog/        collections, items, readings, the matching rule, capture sessions and queue rules
  spectro-device/         the SpectroDevice trait, its values and errors; connection, licensing and calibration rules
  spectro-device-sim/     the Demo Device
  spectro-store/          the SQLite file: schema, migrations, queries
  spectro-store-vfs/      SQLite file-access layer. Created only when first needed (see §2)
  spectro-csv/            reading and writing CSV: inventory import, Toolkit import, export
  spectro-engine/         composes the crates above; owns the coordinator, threads and transactions
  spectro-ffi/            the only crate that uses UniFFI
apple/
  SpectroKit/             Swift package, no vendor SDK
    SpectroCore           generated bindings plus a thin Swift wrapper
    SystemSeams           protocols for macOS services, and their live versions
    SystemSeamsTesting    controllable versions, and the hardware-free Swift fake device. Test targets only
    SpectroUI             views and view state
  NixDevice/              Swift package: the only code that imports the vendor SDK. Not part of the default project
  SpectroCapture.xcodeproj    two thin app targets
    SpectroCapture            the shipped app: composition root, resources, entitlements
    SpectroCaptureTestHost    never shipped: the same app with controllable services and the test-controls core, for UI tests
  SpectroCaptureLive.xcodeproj    the live build: the same app plus NixDevice. Built locally, never published
```

A new crate or target needs a dependency its neighbors must not have, or a boundary the compiler should enforce. There is no `Core`, `Common` or `Shared` module: names say what a module owns.

### 2. Dependency rules

- `spectro-color` depends on no other project crate.
- `spectro-catalog` may use `spectro-color`. `spectro-device` uses neither.
- `spectro-device-sim` uses only `spectro-device` and `spectro-color`.
- `spectro-store` is the only crate that contains SQL. Only it and `spectro-store-vfs` link SQLite, and only `spectro-store` may depend on `spectro-store-vfs`. `spectro-csv` is the only crate that parses or writes CSV. Both use `spectro-catalog` and `spectro-color`. `spectro-store` also uses `spectro-device`, because it saves device snapshots, known devices and halt records.
- `spectro-engine` may use every crate except `spectro-ffi`. Only `spectro-ffi` depends on `spectro-engine`. `spectro-ffi` may also use `spectro-device`, for the adapter in §3, and the value types of `spectro-catalog` and `spectro-color`.
- Every crate sets `#![forbid(unsafe_code)]` except two. `spectro-ffi` needs it for generated code. `spectro-store-vfs` is a small, separately reviewed exception: refused syncs, simulated power loss and a declared-full disk (Data Foundation R7.4, DJ3) have to be produced beneath SQLite, and no safe way to register such a layer in Rust was found. It is a test-only crate unless ADR-0003 needs it in the shipped app to guarantee that writes reach the disk.
- In Swift: `SystemSeams` depends on nothing in the project. `SpectroCore` depends only on the generated bindings. `SpectroUI` uses `SpectroCore` and `SystemSeams`. `NixDevice` uses `SpectroCore` and the vendor SDK. `SystemSeamsTesting` uses `SystemSeams` and `SpectroCore`. Only the live build links `NixDevice`, and `SpectroCapture.xcodeproj` does not reference it, so opening or building the default project never downloads the SDK. Only test targets and `SpectroCaptureTestHost` link `SystemSeamsTesting`.

**How the rules are enforced.** Cargo rejects an undeclared dependency. SwiftPM does not do so by default: the review built a target that imported an undeclared sibling. CI therefore runs `swift build --explicit-target-dependency-import-check error`, scans every app target's imports, and compares every declared dependency with this list, because an agent could otherwise add one.

### 3. The device seam

- The seam is a plain Rust trait in `spectro-device`, with no UniFFI types in it.
- `spectro-device-sim` implements it directly. The Demo Device is therefore Rust, ships in every build, and needs no Swift to test.
- **Every call on the seam starts an operation and returns at once.** `start_measure(operation_id)` does not wait. Results, disconnects and device events come back later through an event sink. Every event carries the ID of the connection it belongs to, plus the operation's ID where there is one, so a late disconnect from the previous device cannot halt a session on the new one.
- `spectro-ffi` declares the matching foreign trait, with synchronous methods only, and adapts it to the Rust one. `NixDevice` implements it in Swift, does its waiting inside Swift, and reports back through the exported sink. Synchronous methods are also what the UniFFI 0.32 line in ADR-0001 supports: in the review's build, bindings for an async foreign trait did not compile under Swift 6 strict concurrency.
- `NixDevice` translates and does nothing else. It turns SDK calls and events into seam values, and an unrecognized SDK error into the named "unrecognized device error". Retry, reconnect, renewal, calibration and halt rules live in Rust, where the Demo Device exercises them.
- The license key is the user's own and is never built in ([ADR-0002](0002-v1-instrument-scope.md)). It stays in Swift: the app reads it from the credential store and hands it to `NixDevice`. It never crosses into Rust. Rust sees only the activation outcome.
- The conformance suite (Device R6.21) is written once, against the Rust trait. It runs on the Demo Device, on a hardware-free Swift fake through the real bindings, and on the live instrument. The last two reach it through a test-only build of `spectro-ffi` that exports the suite.

The cost is a hand-written mapping between two forms of the same trait. It is accepted because it keeps UniFFI, which is pre-1.0, out of every crate but one.

### 4. Who runs the work

The core does not use tokio or another general async runtime. `spectro-engine` has one coordinator that makes decisions and a few threads that do slow work for it.

| Thread | Owns | Rule |
|---|---|---|
| Coordinator | Capture session, device connection and file state, plus every deadline | An event loop that **never waits** on Swift, the disk or another thread. It starts work, and the result arrives as a later message |
| Writer | The only read-write database connection | Runs one write at a time, and runs clearing |
| Readers | Read-only connections | Short transactions only. An export or Save a copy gets its own connection, so a long one never holds up browsing |
| Worker | Import parsing, export formatting, regenerating derived values | Never holds the write connection. It hands finished changes to the writer |

**How the hard cases work**
- **Trigger during a scan.** The coordinator checks each press against the current state when it arrives, and accepts or rejects it on the spot. A rejected press leaves nothing behind to run later.
- **User connects during a background attempt.** The coordinator cancels the background operation and marks its ID stale. It starts the user's connect as soon as the first ends, or when a short deadline passes. At the deadline it asks the SDK to disconnect, abandons the old operation and goes ahead. If the SDK then refuses, the user sees a named connection failure rather than a wait. A late result with a stale ID is recorded but never applied. Whether the SDK tolerates an abandoned attempt is a question for the hardware spike.
- **Silent device or mid-scan disconnect.** The deadline or the disconnect is just another message, so the halt does not wait for the reading.
- **Saving a scan.** The coordinator sends the completed set to the writer and moves to the next row only after the writer confirms the save. A reading stays tied to the row that was current when its trigger was accepted (Capture R4.18).
- **Opening, switching, moving or re-reading the file.** The coordinator stops new work, waits for messages that the writer, readers and worker have finished, then changes the file. This is how Data Foundation R1.11 is enforced.
- **Clearing deleted text.** Its order against other writes follows Data Foundation R6.2a, and ADR-0003 owns the mechanism. It is attempted at each write start and when one of the app's own reads ends, as well as on the retry deadline.

**Rules at the boundary**
- **No call from Swift blocks the main thread.** Work that needs the disk or the device returns at once, and the result arrives through an async call or an event. No thread holds a lock while calling into Swift.
- **Events reach Swift as `AsyncStream`s,** and the shell moves them to the main actor. Rust never calls AppKit or SwiftUI.
- **Device and capture events are never dropped.** Collection changes are merged per item in Rust before they cross, because the spike showed that Swift's newest-only buffer can lose changes to different items.
- **Cancelling uses an explicit message or token.** UniFFI documents no cancellation support, so the design does not rely on dropping a future.
- **A panic in a core thread is a fatal, reported error.** The app does not carry on without its coordinator or writer. Panic messages never contain the user's text, because they can end up in a crash report.

### 5. Timers and App Nap

The coordinator keeps every deadline, using the injected clock, and sleeps until the next message or deadline. That includes the retry that clears deleted text. It tells the shell when time-sensitive work starts and ends, and the shell holds the macOS activity assertion for that period. The assertion is a `SystemSeams` service, so a test can check that it is held and released.

### 6. macOS services and test controls (Device OQ 21)

Facts the Rust rules need, such as free space and reachability, are passed into the core as inputs. The core never asks macOS itself.

| Control or reading | Lives in | Present in |
|---|---|---|
| Bluetooth permission, free disk space, credential store, audio output, network reachability, file permission, displays and their gamuts, activity assertion | `SystemSeams`, with controllable versions in `SystemSeamsTesting` | Live version ships; controllable version in tests and the test host |
| Record of sounds and announcements, and of outbound requests the app makes | Recorded by `SystemSeamsTesting` in place of the live service | Tests and the test host |
| Named screen states, and the device picker and panel actions (Device R6.29) | View state in `SpectroUI`, read and invoked directly by in-process tests | Tests and the test host |
| Demo Device and the behavior it ships with | `spectro-device-sim` | Every build |
| Demo Device fault and state injection, and the test-only instrument that reads as live (Device R6.9–R6.30) | `spectro-device-sim`, behind the `test-controls` Cargo feature | Tests and the test host |
| Injected clock, held writes, simple store faults | `spectro-engine` and `spectro-store`, behind `test-controls` | Tests and the test host |
| Refused syncs, power loss, declared-full disk | `spectro-store-vfs` | Tests and the test host, unless ADR-0003 says otherwise |

- **Two clocks.** Demo pacing and deadlines use the injected clock. Acknowledgement and cue timings use a second, real clock that a test cannot move (Capture R11.7).
- **Strict in tests, usable when shipped.** With `test-controls` on, a control that a test uses without configuring fails the test (Device R6.25). The shipped Demo Device has working defaults.
- **Tests that change conditions mid-run execute inside the app process.** Collection Mode R8.10 bars any build from opening a socket or cross-process service for testing. UI tests run in a separate process, so they drive `SpectroCaptureTestHost` and set its conditions at launch only.
- **Release builds are checked, not trusted.** The release library is built on its own, because building the whole workspace together can switch features on. CI then inspects that library for test controls, and confirms that the shipped app links neither them nor `SystemSeamsTesting`, and contains no part of the vendor SDK.

This table names an owner for each group of controls. The engineering plan maps each PRD row to one, and a row that fits nowhere comes back to this ADR.

### 7. CI lanes

| Lane | Runner | Runs on every PR |
|---|---|---|
| Core | Linux | Format, `clippy -D warnings`, `cargo nextest`, property tests, the Rust dependency check |
| Shell | macOS, per [ADR-0006](0006-minimum-macos-version.md) | Binding generation, the core's tests, Swift tests with and without the thread sanitizer, the boundary contract test, the Swift import checks, the check for handwritten `@unchecked Sendable` |
| App | macOS | Full build of the published app, the Demo Device UI tests, the Bluetooth usage-description check, the release-library check |

No lane downloads the vendor SDK, holds a license key or exercises live device code. CI therefore cannot tell whether `NixDevice` still compiles. The hardware-free Swift fake implements the same generated protocol, so a change to the seam breaks it in CI too. A PR that changes the seam or `NixDevice` also needs the live build made, and checked on an instrument, by a person who has both.

## Consequences

**Positive.** Nearly all behavior is testable on Linux in Rust. The vendor SDK and the license key are each confined to a small part of the Swift side. One writer thread makes the PRDs' single-writer rule structural.

**Negative.** Eight crates, a possible ninth, and two Swift packages is a lot of structure before the first feature. A change to what the interface sees touches the engine, the FFI crate, the bindings and Swift. A coordinator that never waits is harder to follow than straight-line code, because each multi-step action is spread across messages.

**Left to others.** ADR-0003 decides the schema, SQLite settings, which SQLite is linked, how clearing works, and how many reader connections there are. This design needs a journal mode in which a long read does not block a save, such as WAL. ADR-0004 decides where capture sits in the interface; both of its prototypes live in `SpectroUI` over the same engine. The view pattern inside `SpectroUI` stays a deferred choice.

**To prove in the first slice.** The spike showed streams, payloads and cancellation across the boundary, but not this coordinator. The first build PR that includes `spectro-ffi` tests it with a Swift fake that never answers. While that call hangs, a trigger press is rejected, a user's connect takes over, a disconnect halts the session, the time limit fires, and a late result changes nothing. If any of these fails, this ADR is revisited before more is built on it.

**What would reopen this.** That proof fails; a needed crate requires tokio; or most changes turn out to touch three or more crates for no enforcement benefit, in which case crates merge.
