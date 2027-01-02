---
title: First Working Slice and Build Order to v1 - Plan
type: feat
date: 2026-12-29
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# First Working Slice and Build Order to v1 - Plan

## Goal Capsule

- **Objective:** A person can open SpectroCapture, scan swatches with the Demo Device, see each color in a list, quit, and find every confirmed reading still there when they reopen it.
- **Means:** A thin path through every layer of the accepted architecture, on a temporary screen (KTD1, U10).
- **Authority:** The locked PRDs decide behavior. The accepted ADRs decide architecture. This plan decides build order, unit scope and the technical choices in its Planning Contract. Where it disagrees with either, they win and the plan is corrected.
- **Stop conditions:** Stop and return to the owner if a PRD row cannot be built as written, or if the ADR-0005 boundary proof in U5 fails.
- **Execution profile:** Three pull requests for slice 1, each merged with the owner's approval. Later slices each get their own detailed plan.
- **Who finishes:** The orchestrating session dispatches the units, reviews and verifies the results, and opens each PR. The owner approves each merge.

---

## Product Contract

### Summary

Slice 1 is planned in full: Demo Device scan, saved reading, visible color, reopen.
The slices after it are listed in build order, with what each delivers and what blocks it.
Row IDs below are written as document plus row: Device, Capture, Data Foundation (DF), Collection Mode (CM), Import and Export.

### Problem Frame

Every decision needed before code is accepted, and no code exists.
The largest untested risk is whether the Rust core, the Swift app, the device seam and the file work together.

### Requirements

Each requirement points to the rows that own the behavior. "Partly" means the named remainder waits for a later slice.

**The file**

- R1. The first launch asks where the file lives before anything else, and later launches do not ask again. (DF R1.8, partly: E13's text and both actions are built; R7.6c's full checks wait for slice 10)
- R2. One file holds every row, reading and session, states its format version, and can be read with plain `sqlite3` 3.43.2 while the app is closed. (DF R1.1, R1.2, R5.6, R7.1, partly: the tables for later features wait for slice 3; Capture R1.9)
- R3. A second running copy is refused, and a file with an unknown format version is never written to. (DF R1.5, R5.3, partly: read-only opening and the second-copy choices wait for slice 10)

**Device and session**

- R4. The user picks the Demo Device in the device picker, with no license prompt and no hardware. (Device R6.1, R6.2 partly, R6.3)
- R5. A simulated indicator stays visible whenever the Demo Device is in use, and every reading permanently records that it is simulated. (Device R6.4, R1.21; Capture E35)
- R6. Starting a session runs the four pre-flight checks and the muted-audio advisory. (Capture R3.10; Device R4.1, R6.7, partly: warning and blocked screens wait for slice 6)

**Scanning**

- R7. One accepted press makes exactly one measurement, belonging to the row that was current at the press. (Capture R4.1, R4.2, R4.18, partly: pauses and queue actions wait for slice 4, the instrument's button for slice 6)
- R8. A press during a scan is rejected with its own sound and never queued. (Capture R4.3)
- R9. The surface shows each sample in its own color and any one can be re-taken; when a row has all its samples it waits for "Save and continue" (Capture R4.19, R4.27, R4.28, F81). The app then saves every sample, the mean, the spread, the conditions and the device snapshot before it confirms the row and moves on. (Capture R4.5, R4.6, R4.12, R4.13; R4.9, R4.14, R4.23, partly: the recents strip waits for slice 2 and disagreement handling for slice 4; DF R1.10, R2.1)
- R10. Sample and row confirmations reach the user through two senses and are announced to assistive technology without needing focus. (Capture R4.7, R4.13, R4.17)
- R11. The Demo Device is paced and never instant. (Device R6.27; Capture R11.3)

**The list**

- R12. The list shows each row's chip, code, name, state and L\*, C\*, h° in queue order. (CM R2.11; R2.1, R2.2, partly: the remaining columns and entry points wait for slice 7)
- R13. A row with no value shows an empty chip. A color outside sRGB, or one this display cannot show, carries its mark. Simulated readings carry theirs. (CM R2.3, R2.5; R2.4, R2.6, partly: the other marks and the simulated-readings banner wait for slice 7; DF R3.4)
- R14. Every mark has a shape and a VoiceOver name, and every slice 1 control works from the keyboard. (CM R8.9; Capture R4.4, R10.4)

**Reopening and failure**

- R15. After a quit or crash, every confirmed reading is present once, the unfinished row restarts at its first sample, and "Resume capture" starts a new linked session. (Capture R3.4, R3.6, R3.7, R7.7, R7.8, R7.12, R7.18, partly: resuming after a pause or into the set-aside list waits for slice 4)
- R16. When every row is captured the session is recorded as complete and no further measurement is made. (Capture R3.2; R8.6, partly: rows left set aside wait for slice 4)
- R17. If a save fails for any reason, the row is neither confirmed nor advanced, and the app names the failure. (DF R1.10; Device R5.1, R5.2, partly: R5.10's held reading and retry wait for slice 6)
- R18. If the open file is renamed, moved or missing, the app stops writing and never silently creates a replacement. (ADR-0003 §5, partly: following the file waits for slice 3 and its recovery screens for slice 10)

### Key Decisions

- **The locked specs are not reopened by this plan.** Governs R1–R18. (session-settled: user-directed — chosen over redeciding scope during planning: the PRDs are already locked)
- **Early builds hold sample data only.** A real collection waits for gate G1. (session-settled: user-approved — chosen over using early builds on real data: the storage proofs are not done)
- **The two seam prototypes follow slice 1.** (session-settled: user-approved — chosen over deciding ADR-0004 on paper: most later screens depend on the result)
- **The first slice uses a built-in sample list and a temporary screen.** Governs R12. (session-settled: user-approved — chosen over building import and the final capture design first: it tests the whole path sooner)

### Acceptance Examples

All use a synthetic collection of rows A, B and C with three samples per row.

- AE1. **Covers R1, R2.** Given a clean Mac, when the user accepts the suggested location, quits and relaunches, then one file exists and the question is not asked again.
- AE2. **Covers R4, R5, R6.** Given no license and no hardware, when the user picks the Demo Device and starts a session, then no license prompt appears, the simulated indicator is visible and row A is current.
- AE3. **Covers R7, R8, R11.** Given a scan held open, when the user presses the trigger five times, then five rejection sounds play and exactly one measurement was requested.
- AE4. **Covers R9, R10, R12.** Given row A at two of three samples, when the third arrives and the user saves, then all three samples and the mean are in the file before the row confirmation, and B becomes current.
- AE5. **Covers R13.** Given a saved color outside sRGB, when the list is shown, then its chip carries the outside-sRGB mark and rows B and C have empty chips.
- AE6. **Covers R15.** Given A saved and B at two of three samples, when the user quits, relaunches, picks the Demo Device and resumes, then A appears once and B starts at its first sample.
- AE7. **Covers R15.** Given a save that committed just before the app was killed, when it reopens, then the reading is present once and the next pending row is current.
- AE8. **Covers R16.** Given C at two of three samples and A and B captured, when the third arrives, the user saves and then presses again, then the session is complete and no measurement is requested.
- AE9. **Covers R17.** Given a store that refuses the write, when a complete row is saved, then there is no row confirmation, no advance, and the failure is named.
- AE10. **Covers R3.** Given the app has the file open, when a second copy starts, then it is refused. After the first copy is killed, the file opens.
- AE11. **Covers R18.** Given the open file is renamed in the middle of a row, when the complete row is saved, then nothing is reported saved and earlier readings are intact in the renamed file.

### Scope Boundaries

**Not in slice 1**

- Spreadsheet import, creating a collection, editing, deleting, export, history and settings.
- The final capture layout. The temporary screen is neither Reading A nor Reading B of ADR-0004.
- A real instrument, licensing, and the calibration and pairing flows.
- Halt screens and automatic reconnection. U5 tests the coordinator's halt behavior without screens.

**Not in this plan**

- QC comparison and color visualization, because their PRDs are not written.

**Considered and not built**

- Moving to UniFFI 0.33: the design uses synchronous traits, which 0.32.2 supports. A needed async trait would reopen this through ADR-0001.
- Upgrading early development files: they hold only sample data. KTD7 keeps them from being mistaken for real files.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Slice 1 builds only what it uses.** It creates every ADR-0005 crate it needs, and leaves `spectro-csv`, `spectro-store-vfs` and `NixDevice` until a slice needs them.
- KTD2. **UniFFI is pinned to exactly 0.32.2, with synchronous foreign traits.** Research confirmed this path end to end under Swift 6 and the thread sanitizer. The binding generator is a binary target inside `spectro-ffi`, so no crate is added to ADR-0005's list.
- KTD3. **One script, `scripts/build-core`, produces the Rust library for Swift.** It takes a required variant, `shipping` or `test-controls`; the second also exports the conformance suite. It builds the static library, generates the bindings and lays out one local XCFramework under `apple/SpectroKit/`, with the variant recorded beside it. A build step in each app target fails if the variant is the wrong one: `shipping` for the app, `test-controls` for the test host. The output is ignored by git, and CI runs the script once per variant. Developers, agents and CI all run it before any Swift build.
- KTD4. **The Xcode project is kept in git without a generator.** Each app target has its own synchronized folder, and settings live in `.xcconfig` files, so adding a file does not edit the project file.
- KTD5. **CI builds on GitHub's `xcode-27` runner and runs the tests there and on `macos-15`.** Tests written with Swift Testing cannot load on macOS 15 when built with Xcode 27, so only the Rust and XCTest tests run there. ADR-0006 Decision 4 is amended to say so.
- KTD6. **Import rules are checked twice.** SwiftPM's flag misses an undeclared import of an indirect dependency, so a separate scan compares each target's imports with its direct dependencies. A planted violation proves both checks still work.
- KTD7. **Files made before gate G1 carry a development format version.** A build opens only the exact development version it knows and never upgrades one. Real format version 1 begins at G1, after the full table definitions are reviewed as ADR-0003 §2 requires.
- KTD8. **Tables that slice 1 creates take their final shape now.** They allow the missing values that an imported reading has: no samples, averaging basis, spread, serial or firmware. Tables slice 1 does not use are added later.
- KTD9. **The sample list is Swift code compiled only into Debug builds.** It calls the same engine operation that import will use later. CI checks that the Release app does not contain it, so the shipped app never creates a collection by itself (Capture R1.1).
- KTD10. **Color weights are computed from the CIE's published 1 nm tables** for D50 and the 2° observer, using the ASTM E308 method for 10 nm data. Weight for wavelengths outside 400–700 nm is added to the nearest end band. White is the sum of the same weights, so a perfect reflector lands on white. This is the naming that Import R6.10b asks of the plan.
- KTD11. **The chip is drawn from the stored color, not from stored sRGB.** Swift gives macOS the D50 Lab value, and macOS converts it for the display. The mark comes from the core's own gamut test, which takes the display's gamut as input.
- KTD12. **Provisional values are named constants in one place per crate.** The PRDs ask the plan to set these. None ships in a release until its open question closes.

| Constant | Value for development builds |
|---|---|
| DEMO_SCAN_CYCLE | 1.5 s |
| ROW_CONFIRM_BUDGET | 250 ms on an internal disk |
| RESULT_CUE_LATENCY | 100 ms |
| LIVENESS_TIMEOUT | 10 s |
| LOCK_RETRY_WINDOW | 2 s |
| DISCONNECT_DETECTION_TOLERANCE | 1 s |
| BATTERY_PREFLIGHT_WARN_LEVEL / BLOCK_LEVEL | 20% / 5% |
| Storage headroom, warn / block | 1 GB / 200 MB |

- KTD13. **The Demo Device's shipped defaults are fixed and plainly fake.** Serial `DEMO-0001`, full battery, calibration not due, and a repeating set of synthetic spectra in modes M0, M1 and M2. The set includes one color outside sRGB.

### High-Level Technical Design

How the parts connect in slice 1:

```mermaid
flowchart TB
  UI[SpectroUI: temporary screen] --> SC[SpectroCore: Swift bindings]
  SC --> FFI[spectro-ffi]
  FFI --> ENG[spectro-engine: coordinator]
  ENG --> DEV[spectro-device: seam]
  SIM[spectro-device-sim: Demo Device] --> DEV
  ENG --> CAT[spectro-catalog: queue rules]
  ENG --> COL[spectro-color]
  ENG --> STO[spectro-store: writer and readers]
  STO --> FILE[(SQLite file)]
```

What happens when a row's last sample is taken:

```mermaid
sequenceDiagram
  participant S as Screen
  participant C as Coordinator
  participant D as Demo Device
  participant W as Writer
  S->>C: trigger
  C->>D: start measurement, with its ID
  S->>C: trigger again
  C-->>S: rejected
  D-->>C: result, same ID
  C-->>S: sample's color, set complete
  S->>C: save and continue
  C->>W: save the whole set
  W-->>C: committed and flushed
  C-->>S: row confirmed, next row current
```

The states a capture session moves through:

```mermaid
stateDiagram-v2
  [*] --> Ready: Demo Device chosen
  Ready --> Waiting: checks pass
  Waiting --> Scanning: trigger accepted
  Scanning --> Waiting: more samples needed
  Waiting --> Waiting: re-take a sample
  Scanning --> Review: set complete
  Review --> Waiting: re-take a sample
  Review --> Saving: save and continue
  Review --> Halted: disconnect
  Saving --> Waiting: saved, next row
  Saving --> Complete: saved, no rows left
  Saving --> Halted: save refused
  Scanning --> Halted: disconnect or time limit
  Waiting --> Halted: disconnect
  Halted --> [*]
  Complete --> [*]
```

### Build Order After Slice 1

All P0 rows come before P1, as the PRDs recommend. Each slice below gets its own plan when it starts.

| Slice | What it delivers | Waits on |
|---|---|---|
| 2. Seam prototypes | Two working versions of how scanning and browsing fit together, with pause, end, recents, the set-aside list and the interaction record (Capture R10.5–R10.8, R11.16). The owner tries both and settles ADR-0004. Also measures SwiftUI's `Table` at ROWS_CEILING, as ADR-0006 requires, before anything depends on it | Slice 1 |
| 3. Storage safety | Every ADR-0003 "To prove" item, all remaining tables, the format upgrade with its checked snapshot (DF R5.1, R5.2, R5.8), the test-hook notes in the post-lock list, and reporting an idle log checkpoint that fails for any reason but a moved file (today it is dropped), and recording each discarded set with its session and time (Capture R8.17; today pausing, opening the review and leaving a swatch discard without a record). Runs beside slice 2 | Slice 1; ADR-0007, because a sandbox changes how renames and file access work; the DJ3 edits in the post-lock list |
| 4. Full scan loop | Pause, resume, bad scans, set-aside review and summaries (Capture §3–§8 P0) | ADR-0004; the approved screen designs |
| 5. Collections and import | Create collections, set them up, import a spreadsheet (Capture §1; Import §1–§4) | Slices 3 and 4: re-import replaces text, which must then be cleared from the file |
| 6. Real instrument | Device panel, pre-flight, calibration, halts, licensing and the live build (Device §1–§5 P0) | Hardware spike; ADR-0007; the owner's answer on what the published app shows |
| 7. Browse | The full table, search, filters and color honesty (CM P0 reading rows) | Slice 5 |
| 8. Export | CSV export (Export P0). It precedes delete, which offers "Export first" | Slice 7 |
| 9. Correct and delete | Re-scan answers, history, edits and deletes (DF §2, §6; CM §4–§5 P0) | Slices 3 and 8 |
| 10. Own the file | Move, switch, salvage, upgrade and rename recovery screens (DF §1, §5) | Slice 3; wording for three states |
| 11. Nix Toolkit import | In the order the post-lock list sets: Device R1.21 and DF R2.3j, then Import §6, then DF R7.7o and Export | Slices 5, 7 and 8 |
| 12. Recalculation | Change scan mode or color settings after scanning (DF R3.3, F72) | Slice 9 |
| 13. P1, then P2 | Re-scan and ad-hoc capture (Capture R8.7–R8.12, §9), restoring a reading, code changes, column rename, history export, bulk edits, All items, Find similar, reordering and every other P1 row; then P2, including the swatch grid | Slices 4, 7, 8 and 9 |
| 14. Release | Close provisional constants, timing, help docs, signing and updates | ADR-0007, ADR-0008; the two unwritten PRDs |

- **Visual design:** the PRDs fix what each screen shows, says and does, but not how it looks. The [design system](../design/README.md) sets that; the owner approved it on 2026-12-29. After ADR-0004, the main screens are drafted from it and the owner approves them before slice 4. Neither may change PRD behavior or wording.
- **Hardware spike:** the owner's session with the Spectro 2 runs beside slices 1 to 3. It does not block them.
- **Gate G1, before any real collection is entered:** slice 3 passes, including a working upgrade; the full table definitions are reviewed and checked against the hardware spike's answers on wavelengths, raw data, scan modes and light settings (its questions 1, 2, 20 and 24); and format version 1 is fixed. From then on, every file must keep opening in later versions.

---

## Implementation Units

| Unit | Title | Main files | Depends on |
|---|---|---|---|
| U1 | Review the 2026-12-29 spec changes | `docs/product/` | none |
| U2 | Rust workspace and core CI | `core/` | U1 |
| U3 | Swift app shell and Mac CI | `apple/`, `scripts/` | U2 |
| U4 | Device seam and Demo Device | `core/spectro-device*` | U2 |
| U5 | Coordinator and boundary proof | `core/spectro-engine`, `core/spectro-ffi` | U3, U4 |
| U6 | Color math | `core/spectro-color` | U5 |
| U7 | Collections, rows and the file | `core/spectro-catalog`, `core/spectro-store` | U5 |
| U8 | Opening the file safely | `core/spectro-store`, `core/spectro-engine` | U7 |
| U9 | Capture session | `core/spectro-engine` | U6, U8 |
| U10 | Temporary screen | `apple/SpectroKit/Sources/SpectroUI` | U9 |
| U11 | Sample list and end-to-end tests | `apple/` | U10 |

### PR1: Review the spec changes slice 1 depends on

Waits on: nothing.

### U1. Review the 2026-12-29 spec changes

- **Goal:** Close the peer review that the post-lock list requires before the first build PR.
- **Requirements:** R9, R17.
- **Dependencies:** none.
- **Files:** `docs/product/post-lock.md`; the Data Foundation, Device Management, Capture Mode and Collection Mode PRDs and their fences files.
- **Approach:**
  1. Review DF F71–F73, Device F34, Capture F78–F80, Collection Mode F224–F225, DF F75–F78, Device F35 and Export F36 against the rows they changed.
  2. Record that the picker lists the entry under Device R6.1's name, and a connected Demo Device shows R1.7's name with its serial.
  3. Before ticking the item, move its two unfinished parts to their own unticked entry: wording for the "updating" mark (DF F72), needed by slice 12, and trimming the leftover delete-undo mentions.
  4. Record any Open Questions the owner has already answered. Unanswered ones do not hold up this PR.
- **Test scenarios:** Test expectation: none -- documents only.
- **Verification:** The post-lock item is ticked and every changed row is marked aligned.

### PR2: The skeleton and the boundary proof

Waits on: PR1, needed before this group starts.
This is separate because the post-lock list requires that review to finish before the first build PR.

### U2. Rust workspace and core CI

- **Goal:** Create the Cargo workspace with the ADR-0005 dependency rules enforced.
- **Requirements:** Supports R2, R7.
- **Dependencies:** U1.
- **Files:** `core/Cargo.toml`, `core/rust-toolchain.toml`, `core/.cargo/config.toml`, a `Cargo.toml` and `src/lib.rs` for each crate U2–U9 use, `scripts/check-crate-deps`, `.github/workflows/core.yml`.
- **Approach:**
  1. Create the crates KTD1 names, with `#![forbid(unsafe_code)]` everywhere except `spectro-ffi`.
  2. Set the macOS 15.0 deployment target.
  3. Compare declared dependencies with ADR-0005 §2 in CI.
  4. Ban `INSERT OR REPLACE`, `ANALYZE` and `PRAGMA optimize` in CI, as ADR-0003 requires.
- **Test scenarios:**
  - A planted dependency from `spectro-color` to `spectro-store` fails the check.
  - A planted `INSERT OR REPLACE` fails the check.
- **Verification:** The Core lane passes on Linux with format, lint and tests.

### U3. Swift app shell and Mac CI

- **Goal:** An empty app launches and calls one Rust function, locally and in CI.
- **Requirements:** Supports R1, R12.
- **Dependencies:** U2.
- **Files:** `scripts/build-core`, `scripts/check-swift-imports`, `scripts/check-release-app`, `core/spectro-ffi/src/bin/`, `apple/SpectroKit/Package.swift`, `apple/SpectroKit/Sources/`, `apple/SpectroKit/Tests/SpectroCoreTests/`, `apple/SpectroCapture.xcodeproj`, `apple/Config/`, `.github/workflows/shell.yml`, `.github/workflows/app.yml`, `.gitignore`.
- **Approach:** KTD2–KTD6 govern. Pass the generator an explicit `--module-name` and omit its `--xcframework` flag, because the script lays the framework out itself; research showed that either mistake makes the import vanish without a clear error. Do not default the binding target to main-actor isolation. Leave development builds unsandboxed, labeled as an interim setting that does not decide ADR-0007. Add the Bluetooth usage-description check (Device R6.26).
- **Execution note:** Prove this with a real launch and a real CI run, not unit tests alone.
- **Test scenarios:**
  - A Swift test calls a Rust function and gets its result, with and without the thread sanitizer.
  - A planted undeclared import fails, both direct and indirect.
  - A UI test launches the app and finds its window.
  - Tests built on `xcode-27` run on `macos-15`.
  - An app target built against the wrong library variant fails.
  - Handwritten `@unchecked Sendable` fails the check.
- **Verification:** All three CI lanes in ADR-0005 §7 pass. `scripts/check-release-app` shows no test controls in the Release library and no vendor SDK in the app. U11 extends it for the sample list.

### U4. Device seam and Demo Device

- **Goal:** Define the `SpectroDevice` trait and a Demo Device that satisfies it.
- **Requirements:** R4, R5, R7, R11.
- **Dependencies:** U2.
- **Files:** `core/spectro-device/src/`, `core/spectro-device-sim/src/`, `core/spectro-device-sim/tests/conformance.rs`.
- **Approach:** ADR-0005 §3 owns the trait's shape. KTD13 sets the shipped defaults. Test controls sit behind the `test-controls` feature and fail when used without being configured (Device R6.25). Start the conformance suite here with the slice 1 operations.
- **Test scenarios:**
  - A measurement returns after DEMO_SCAN_CYCLE on the test clock, and never at once.
  - One request returns one result, carrying its operation and connection IDs.
  - A result has every scan mode the device declares.
  - The serial cannot be read before connecting.
  - An unconfigured test control fails the test.
- **Verification:** The conformance suite passes on the Demo Device.

### U5. Coordinator and boundary proof

- **Goal:** Prove the coordinator stays responsive when the Swift side hangs.
- **Requirements:** R7, R8, R17.
- **Dependencies:** U3, U4.
- **Files:** `core/spectro-engine/src/coordinator/`, `core/spectro-engine/tests/coordinator.rs`, `core/spectro-ffi/src/`, `apple/SpectroKit/Sources/SystemSeamsTesting/`, `apple/SpectroKit/Tests/BoundaryTests/`.
- **Approach:** ADR-0005 §4 owns the design. Build the event loop, injected clock, operation IDs and halts. Run the conformance suite on a hardware-free Swift fake through the real bindings.
- **Execution note:** Write the five hang tests first. If any cannot pass, stop: ADR-0005 has to be revisited.
- **Test scenarios:** With a Swift fake whose measurement never answers:
  - A trigger press is rejected at once.
  - A user's connect takes over from a background one.
  - A disconnect halts the session.
  - The time limit halts the session at LIVENESS_TIMEOUT.
  - A late result with an old ID changes nothing.
- **Verification:** All five pass from Rust and through the Swift bindings, with the thread sanitizer on.

### PR3: Scan, save, see, reopen

Waits on: PR2, needed before this group starts.
This is separate because ADR-0005 requires its boundary proof to pass before more is built on it.

### U6. Color math

- **Goal:** Turn a reflectance spectrum into the stored color values and the gamut flag.
- **Requirements:** R9, R12, R13.
- **Dependencies:** U5.
- **Files:** `core/spectro-color/src/`, `core/spectro-color/tests/published_values.rs`, `core/spectro-color/tests/properties.rs`.
- **Approach:** KTD10 owns the method. Produce XYZ, Lab, LCh, Luv, sRGB and HSL from the mean spectrum, plus ΔE2000. Check that the licence of the CIE tables allows them in this repo before committing them.
- **Test scenarios:**
  - A perfect reflector gives L\* 100, a\* 0, b\* 0 and is not flagged as outside sRGB.
  - A zero reflector gives L\* 0.
  - All 34 published Sharma, Wu and Dalal pairs match to four decimals.
  - Computed weights match a published D50/2° reference.
  - Colors just inside and just outside each sRGB face get the right flag.
  - The mean of identical spectra equals that spectrum.
- **Verification:** Published values match. If zero tolerance misflags white because of rounding, report it to the owner rather than adding a tolerance, because DF R3.4 fixes it at zero.

### U7. Collections, rows and the file

- **Goal:** Create the file and save a complete reading in one transaction.
- **Requirements:** R2, R5, R9.
- **Dependencies:** U5.
- **Files:** `core/spectro-catalog/src/`, `core/spectro-store/src/schema/`, `core/spectro-store/src/writer.rs`, `core/spectro-store/tests/schema.rs`, `core/spectro-store/tests/save_reading.rs`.
- **Approach:**
  1. Create the ADR-0003 §2 tables that slice 1 uses: collection, item, reading and its values, sample and its values, derived set and run, session and attempt, and comparison data. `pending_wipe` waits for slice 3, because nothing in slice 1 removes text.
  2. Apply ADR-0003 §1's settings and §3's triggers and indexes.
  3. Compute code and name keys by Import R2.3.
  4. Save samples, mean, derived values, row state and session progress together. The last row's save also completes the session.
- **Test scenarios:**
  - Covers AE4. A saved reading returns every sample, spectrum and condition exactly.
  - Changing a measured column is refused.
  - A second current reading for one item is refused.
  - Two codes that match under Import R2.3 are refused in one collection.
  - `sqlite3` 3.43.2 reads the closed file and finds each item's current color.
  - A reading with no samples, serial or firmware is accepted by the tables.
- **Verification:** Every ADR-0003 §1 setting reads back as set.

### U8. Opening the file safely

- **Goal:** Open, reopen or refuse a file without ever harming it.
- **Requirements:** R1, R2, R3, R17, R18.
- **Dependencies:** U7.
- **Files:** `core/spectro-store/src/open.rs`, `core/spectro-store/src/path_check.rs`, `core/spectro-engine/src/file_state.rs`, `core/spectro-store/tests/open_file.rs`, `core/spectro-store/tests/crash.rs`.
- **Approach:** Take the ownership lock before opening (ADR-0003 §6). Check the format version, settings, indexes and triggers. Check the path before and after each write (ADR-0003 §5). Slice 1 stops on a mismatch; following the file comes with slice 3. Empty the log when idle.
- **Test scenarios:**
  - Covers AE10. A second process is refused, and succeeds after the first is killed.
  - Covers AE11. A rename between two saves stops the second from being reported as saved.
  - Covers AE7. A kill after the save commits leaves the reading present once, with the next pending row current. A kill before it leaves the reading absent.
  - A file with an unknown version is refused and its bytes do not change.
  - A missing file is reported, and no new file appears.
  - An unwritable first location leaves no partial file and returns to the location choice.
  - An existing file at the chosen location is never overwritten.
- **Verification:** The crash test passes at every step. It shows survival of a process kill only; power loss is proven in slice 3.

### U9. Capture session

- **Goal:** Run a session from the Demo Device through to saved rows.
- **Requirements:** R4–R9, R11, R15–R17.
- **Dependencies:** U6, U8.
- **Files:** `core/spectro-catalog/src/session.rs`, `core/spectro-engine/src/capture.rs`, `core/spectro-engine/src/preflight.rs`, `core/spectro-engine/tests/capture_session.rs`, `core/spectro-ffi/src/`.
- **Approach:** The state diagram above shows the flow. Bind each reading to the row current at its accepted press. Record the spread and accept every set, as Capture R4.23 allows during development. Follow OQ1, OQ2 and OQ7: a sleep notification discards an unfinished sample set and saves nothing.
- **Test scenarios:**
  - Covers AE2. All four checks run, and authorization reports "not applicable — simulated".
  - Covers AE3. Five presses during a scan give five rejections and one measurement.
  - Covers AE6. Resuming starts a new session linked to the interrupted one.
  - Covers AE8. The last row completes the session, and a further press measures nothing.
  - Covers AE9. A refused save gives no confirmation and no advance.
  - A press during a save requests no measurement.
  - A session cannot start with no device chosen.
- **Verification:** The scenarios pass on the test clock with no real waiting.

### U10. Temporary screen

- **Goal:** Let a person carry out the whole flow in the app.
- **Requirements:** R1, R3–R6, R8, R10, R12–R18.
- **Dependencies:** U9.
- **Files:** `apple/SpectroKit/Sources/SpectroUI/Temporary/`, `apple/SpectroKit/Sources/SpectroUI/ColorChip/`, `apple/SpectroKit/Sources/SystemSeams/`, `apple/SpectroKit/Tests/SpectroUITests/`.
- **Approach:** One window holds the location choice, device picker, start control, current row, sample counter, trigger and list. It also shows the "Resume capture" offer (Capture E25), the finished state, and the refusals for a second copy (DF E10), a newer file (DF E1) and a moved or missing file (OQ8), and DF E37 when the first file can't be created. E25's "End that session" waits for slice 4. Take every label from the PRD copy files. Take colors, type, spacing, chips and marks from the [design system](../design/README.md), and keep its values in one Swift file. Bundle its two typefaces with their license texts. KTD11 governs the chip. Keep the temporary layout in its own folder so slice 2 can delete it; the chip and its marks stay.
- **Test scenarios:**
  - Covers AE5. An outside-sRGB color shows its mark, and an empty row shows no color.
  - The cannot-show mark follows the display's gamut, using a test display.
  - Sample, row and rejection sounds are three different recorded cues.
  - The row confirmation is announced while focus is elsewhere.
  - The capture shortcut does nothing when the capture area lacks focus, and is not a bare Space or letter.
  - The simulated indicator is present in every session state.
  - After a relaunch, the resume offer appears and starts the session.
  - Each refusal shows its message, and no trigger is available.
- **Verification:** The accessibility audit passes on the screen, with any ignored finding explained in the test.

### U11. Sample list and end-to-end tests

- **Goal:** Prove the objective through the real app.
- **Requirements:** R1–R18.
- **Dependencies:** U10.
- **Files:** `apple/SpectroCapture/Debug/SampleList.swift`, `apple/SpectroCaptureTestHost/`, `apple/SpectroCaptureUITests/`, `scripts/check-release-app`, `README.md`, `AGENTS.md`, `CONTRIBUTING.md`.
- **Approach:** KTD9 governs the sample list. Use invented names and codes only. Document how to build and run the app. Update the repo map in `AGENTS.md`.
- **Test scenarios:**
  - Covers AE1 and AE6 through the running app, including quit and relaunch.
  - Loading the sample list twice is refused by name.
  - The Release app contains no sample list and no test controls.
- **Verification:** The owner runs the Debug app, scans every sample row, quits and reopens it.

---

## Verification Contract

| Check | Command or place | Applies to |
|---|---|---|
| Rust format, lint, tests | `cargo fmt --check`, `cargo clippy -- -D warnings` and `cargo nextest run`, from `core/` | U2, U4–U9 |
| Rust library for Swift | `scripts/build-core` | U3, U5, U9–U11 |
| Swift tests, with and without the thread sanitizer | `swift test` and `swift test --sanitize thread`, from `apple/SpectroKit/` | U3, U5, U10 |
| Dependency and import rules | `scripts/check-crate-deps`, `scripts/check-swift-imports` | U2, U3 onward |
| App build and UI tests | `xcodebuild test` on the `SpectroCaptureTestHost` scheme | U3, U10, U11 |
| Release contents | `scripts/check-release-app` | U3, U11 |
| Secrets | gitleaks, before each commit and in CI | all |

Each PR also gets an independent code review, and PR3 gets a database review of its tables.
No unit needs an instrument. CI never downloads the vendor SDK.

---

## Definition of Done

- Every acceptance example passes in CI, and the owner has done the U11 walkthrough.
- The five boundary tests in U5 pass through the real Swift bindings.
- Each "partly" row still lists its remainder in the slice that will finish it. No PRD row is marked complete early.
- Slice 1's temporary wording for a refused save or a moved file (OQ8) is labeled as temporary in code.
- Abandoned experiments, unused crates and dead code are removed.
- `README.md`, `AGENTS.md` and `CONTRIBUTING.md` describe the code that exists.

---

## Risks & Dependencies

| Risk | What the plan does |
|---|---|
| The Xcode license is not accepted on the build Mac, so nothing through Xcode has been tried | The owner runs `sudo xcodebuild -license` before U3. U3 is early, so surprises surface early |
| Tests built with Xcode 27 may not run on macOS 15 | Happened for Swift Testing tests. The boundary tests use XCTest, which loads there (KTD5, ADR-0006 Decision 4) |
| Hosted UI tests may be unreliable | Most behavior is tested in Rust or in-process. UI tests cover only launch and the end-to-end path |
| Slice 1 is mistaken for safe storage | KTD7's development version and gate G1 keep real data out |
| Final screens are built before anyone has agreed how they look | The owner approved the design system on 2026-12-29, and approves the main screens before slice 4 |
| The prototypes need much more than slice 1 | Slice 2 gets its own detailed plan when it starts, sized as a full slice |

---

## Open Questions

The owner approved the eight product defaults on 2026-12-29. They now live in the specs, and slice 1 follows them.

- OQ1. A press while a completed row is saving is rejected with the same sound: Capture R4.3.
- OQ2. Quitting waits for a scan's save under way: Data Foundation R1.11.
- OQ3. Files from gate G1 on keep opening in every later version: Data Foundation R5.7.
- OQ4. A first file that can't be created shows Data Foundation E37 and asks again: R1.8.
- OQ5. With no device chosen, the start control is disabled with Device E35 beside it, "Resume capture" included: Device R4.2.
- OQ6. Outside sRGB, unclamped sRGB is stored and HSL comes from the clipped color: Data Foundation R3.1. Slice 1 shows neither.
- OQ7. Sleep mid-session drops an unfinished sample set, as Capture R3.4 and Device R5.15 already say. The halt screens wait for slice 6.
- OQ8. The specs already cover a moved or missing file: Capture E26, and Device E28 when a reading is held. Slice 1 has no "Find the file" or held reading, so it stops the session, creates nothing, and says in temporary wording that the last change was not saved and that the user should put the file back and reopen the app. The same temporary treatment covers every other refused scan save, and never claims the reading is kept.

---

## Sources

- Accepted decisions: `docs/decisions/0001-rust-core-swiftui-shell.md`, `0002-v1-instrument-scope.md`, `0003-storage.md`, `0005-module-layout-and-runtime.md`, `0006-minimum-macos-version.md`.
- Requirements: the PRDs under `docs/product/` and their journeys and copy files. Follow-on work: `docs/product/post-lock.md`.
- Evidence: `docs/briefs/rust-boundary-spike-results.md`, `docs/briefs/storage-spike-results.md`.
- UniFFI: [Swift bindings manual](https://github.com/mozilla/uniffi-rs/tree/main/docs/manual/src/swift), [changelog](https://github.com/mozilla/uniffi-rs/blob/main/CHANGELOG.md).
- SQLite in Rust: [rusqlite 0.44.0](https://github.com/rusqlite/rusqlite/releases/tag/v0.44.0), which bundles SQLite 3.55.0 and exposes the rename check safely.
- CI: [GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).
- Xcode folders: [Managing files and folders](https://developer.apple.com/documentation/xcode/managing-files-and-folders-in-your-xcode-project).
