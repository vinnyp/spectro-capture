# Product Requirements Documents

This directory holds the product definition: [`vision.md`](vision.md) sets scope, personas, journeys, and the feature list; each PRD below takes a slice of that and specifies it to the level a builder can work from. Direction lives one level up in [STRATEGY.md](../../STRATEGY.md).

A PRD is not a decision about *how*. Architecture is decided only in [`docs/decisions/`](../decisions) ([AGENTS.md §2](../../AGENTS.md#2-read-before-changing-anything)) — but several ADRs are gated on a PRD answering the product question first. Those gates are tracked in the [ADR decision queue](../decisions/README.md#decision-queue) and restated in [PRD → ADR gates](#prd--adr-gates) below. A locked PRD settles what gets built; building starts only once every stop its own Build dependencies table names has cleared.

## The PRD set

Two PRDs remain to be written to cover v1 (six are locked). Priority is authoring order, not a cut line.

| # | PRD | Use cases | Status |
|---|---|---|---|
| 1 | [Device Management](device-management/prd-device-management.md) | U3, U8, U9 | **Locked** — refactored under fence F9 to the capture PRD's shape (row IDs, two-sentence rows, four companion files) and re-locked 2026-09-08 after five review rounds; 2026-09-18 agent-build amendment F10–F31; peer review closed 2026-09-18 (PR #19); re-locked on merge; Nix Toolkit mirror F33 (2026-09-26), peer review closed 2026-09-26 |
| 2 | [Capture Mode](capture-mode/prd-capture-mode.md) | U1, U2 | **Locked** — review gate closed 2026-09-07 after 24 rounds; cross-document amendment under Import F59 in PR #16; Device F16/F24/F28/F29/F31 / Capture F50 carries OQ 16, answered by PR #19; Capture agent-build amendment F51–F69 (2026-09-18), including individually ratified owner decisions D1–D14, peer review closed 2026-09-18 (PR #20); re-locked on merge; Nix Toolkit mirror F77 (2026-09-26), peer review closed 2026-09-26 |
| 3 | [Inventory Import](import/prd-inventory-import.md) | — (the first step of U1, which Capture Mode owns) | **Locked** — F49 split verified in rounds 25–26; agent-build amendment and owner decisions F51–F64 (2026-09-17) in [PR #16](https://github.com/vinnyp/spectro-capture/pull/16); Nix Toolkit export amendment F69–F92 (2026-09-26, §6: a Toolkit export imports with its readings), peer review closed 2026-09-26; PR #22's review follow-up (N28, §6's sub-rows) closed 2026-09-27 |
| 4 | [Data Foundation](data-foundation/prd-data-foundation.md) | U5, U6 | **Locked** — review gate closed 2026-09-16 after 12 rounds, both PRDs under one log; Import F59 amendment in PR #16; [PR #17](https://github.com/vinnyp/spectro-capture/pull/17) agent-build amendment under F33–F49 (2026-09-17), with OQ 17–21 retained; PR #18 Export-mirror amendment (R7.7a/e/i/l/n, Data Export obligation); PR #21 Collection Mode amendment (F50–F63), peer review closed 2026-09-26; Nix Toolkit mirror F64–F70 (2026-09-26), peer review closed 2026-09-26; R2.3j's key gains mode 2026-09-27 |
| 5 | [Data Export](export/prd-data-export.md) | U6 | **Locked** — split out of Data Foundation on 2026-09-09 under its fence F30 and locked with it 2026-09-16; cross-document amendment under Import F59 in PR #16; PR #17 fixture/export amendment under DE F14 (2026-09-17); [PR #18](https://github.com/vinnyp/spectro-capture/pull/18) agent-build amendment F15–F30 (2026-09-17–18), including Device/DF/Capture mirrors; Nix Toolkit mirror F35 (2026-09-26), peer review closed 2026-09-26; R1.2 merged 2026-09-27 |
| 6 | [Collection Mode](collection-mode/prd-collection-mode.md) | U5, U7 | **Locked** — review gate closed 2026-09-25 after nine rounds, the pre-lock round and a priority pass included; cross-document amendments to Data Foundation (F50–F63), Capture Mode (F70–F76), Inventory Import (F65–F68), Data Export (F31–F34) and Device Management (F32); first lock 2026-09-25 ([lock record](../agent-reviews/2026-09-24-prd-collection-mode-peer-reviews.md#lock-2026-09-25-record-written-2026-09-26)); amendment F202–F220 (2026-09-26), peer review closed 2026-09-26 (PR #21) ([re-lock record](../agent-reviews/2026-09-24-prd-collection-mode-peer-reviews.md#re-lock-2026-09-26-after-the-follow-up-review)); ready to build once ADR-0003, ADR-0005 and ADR-0006 are accepted (ADR-0004 for the capture seam), the first build PR that runs the Data Foundation PRD's DJ3 also waiting on post-lock's two DJ3 items; R1.7 is deferred past v1 (F224); R8.11's row-confirmation half builds against the engineering plan's declared ROW_CONFIRM_BUDGET until the capture PRD's OQ 5 closes (F120); Nix Toolkit mirror F221–F223 (2026-09-26), peer review closed 2026-09-26 |
| 7 | QC & Comparison | U4 | queued |
| 8 | Color Visualization | U7 | queued |
| 9 | Telemetry | — | queued — v1.x, gated on the provider spike |

### 1. Device Management — written

Connect (BLE + USB), known-device management, licensing and offline pre-authorization, guided calibration, the pre-flight readiness gate, mid-session device failure and recovery, and the mock-device layer. Owns device-level failure end-to-end: detect → alert → reconnect → resume.

The PRD is [prd-device-management.md](device-management/prd-device-management.md), with four companion files: the acceptance scenarios (stable UJ anchors) in [prd-device-management-journeys.md](device-management/prd-device-management-journeys.md), the shipping error and state copy in [prd-device-management-copy.md](device-management/prd-device-management-copy.md), the answers to part-closed open questions in [prd-device-management-oq-results.md](device-management/prd-device-management-oq-results.md), and the owner decisions in [prd-device-management-fences.md](device-management/prd-device-management-fences.md). Fence F9 split the journeys and the copy out, gave every requirement row, copy state, and metric a stable ID, and compacted the rows; no rule changed in that pass. F10–F31 subsequently replace narrative journeys with acceptance scenarios, clarify calibration and recovery, carry Capture OQ 16, and specify test controls and dogfood evidence; peer review closed 2026-09-18 (PR #19); re-locked on merge.

### 2. Capture Mode

The heads-down loop, and the product bet made tangible. The scan queue, which advances on each save · 1–5 sample averaging · inline per-scan failure handling (retry / skip / flag-row) and the dead-letter queue · ad-hoc single capture · session durability and resumability across launches.

The PRD is [prd-capture-mode.md](capture-mode/prd-capture-mode.md), with three companion files: the acceptance scenarios (stable UJ anchors) in [prd-capture-mode-journeys.md](capture-mode/prd-capture-mode-journeys.md), the shipping error and state copy in [prd-capture-mode-copy.md](capture-mode/prd-capture-mode-copy.md), and the answers to closed open questions in [prd-capture-mode-oq-results.md](capture-mode/prd-capture-mode-oq-results.md). Owner decisions are in [prd-capture-mode-fences.md](capture-mode/prd-capture-mode-fences.md). CSV inventory import moved out of this PRD under fence F49 and is now [Inventory Import](#3-inventory-import). F51–F69 agent-build amendment: peer review closed 2026-09-18 (PR #20); re-locked on merge.

**Also owns the seam re-open.** The two capture-mode research passes disagree on whether capture is a modal takeover that hands off at session end, or writes directly into the live collection; the v2 pass reverses the first and says explicitly to re-open it before the ADR is written. This PRD is where that gets settled at the product level, which is the sole gate on ADR-0004.

### 3. Inventory Import

Reading a spreadsheet export, mapping its columns onto swatches, and appending new rows as pending while preserving matched rows’ capture state — the step that fills the queue a bulk session then scans. A Nix Toolkit export is the one exception: its records arrive captured, each with its reading as the canonical value, marked imported (§6, 2026-09-26). Import ends at ready-to-capture and never starts a session. Owns the one matching rule for Swatch Codes and collection names, the all-or-none commit, and the idempotent re-import that never costs the Cataloger a measurement.

The PRD is [prd-inventory-import.md](import/prd-inventory-import.md), with four companion files: the user journeys in [prd-inventory-import-journeys.md](import/prd-inventory-import-journeys.md), the shipping error and state copy in [prd-inventory-import-copy.md](import/prd-inventory-import-copy.md), the answers to closed open questions in [prd-inventory-import-oq-results.md](import/prd-inventory-import-oq-results.md), and the owner decisions in [prd-inventory-import-fences.md](import/prd-inventory-import-fences.md).

Its rows were split out of the locked Capture Mode PRD under fence F49 with no rule changed in that split; verification rounds 25–26 are in the capture review log. The later [PR #16](https://github.com/vinnyp/spectro-capture/pull/16) agent-build amendment changes behavior under individual owner fences F51–F64, including column reuse, conflict-only keep, header disambiguation and guarded single-column reads; rows remain 🤝 Aligned, not implemented.

### 4. Data Foundation

The user-owned SQLite file. Canonical value as the stored mean of its samples · version history and the correction-vs-re-measurement model · derived spaces (Lab/XYZ/LCh/Luv/sRGB/HSL) and the gamut-clipped flag · what the app guarantees to someone querying the file directly.

The PRD is [prd-data-foundation.md](data-foundation/prd-data-foundation.md), with four companion files: the journeys, the shipping copy, the OQ results, and the owner decisions. Gates ADR-0003, the sharpest one-way door in the project: this schema ships inside users' own files.

### 5. Data Export

The CSV contract: what a canonical and a history export contain and which items get a row · column names, the reserved `sc_` prefix and collisions · the dialect, the wavelength column set and the export format version · what happens when an export cannot be written · the checked-in golden a test asserts against.

The PRD is [prd-data-export.md](export/prd-data-export.md), with four companion files: the user journeys in [prd-data-export-journeys.md](export/prd-data-export-journeys.md), the shipping error and state copy in [prd-data-export-copy.md](export/prd-data-export-copy.md), the answers to closed open questions in [prd-data-export-oq-results.md](export/prd-data-export-oq-results.md), and the owner decisions in [prd-data-export-fences.md](export/prd-data-export-fences.md).

Its rows were split out of the Data Foundation PRD on 2026-09-09 under that document's fence F30 with no rule changed — only IDs, citations, and sections. The two share one review log and one fresh-lens ledger.

### 6. Collection Mode — written

Browsing and working with a collection after capture. Browse at scale · search, filter, facet, sort · editing surfaces · selection and bulk operations · the version-history UI · the gamut-aware swatch grid.

The PRD is [prd-collection-mode.md](collection-mode/prd-collection-mode.md), with four companion files: the acceptance scenarios (stable UJ anchors) in [prd-collection-mode-journeys.md](collection-mode/prd-collection-mode-journeys.md), the shipping error and state copy in [prd-collection-mode-copy.md](collection-mode/prd-collection-mode-copy.md), the answers to closed open questions in [prd-collection-mode-oq-results.md](collection-mode/prd-collection-mode-oq-results.md), and the owner decisions in [prd-collection-mode-fences.md](collection-mode/prd-collection-mode-fences.md).

### 7. QC & Comparison

QC scan against a saved item, ΔE2000 verdict versus the canonical value, the delta stored as its own record, canonical never overwritten. Small by design — this is where the strategy deliberately holds at parity rather than building QC depth, and the PRD's job is as much to draw that line as to specify the feature.

### 8. Color Visualization

The 3D absolute-space plot (P2). Unserved anywhere in the market, per the competitive analysis.

### 9. Telemetry

Opt-in and off by default · per-fork provider ID so no fork data reaches the project · the opt-in UX · fire-and-forget delivery that can never block, delay, or halt capture. v1.x, and gated on a provider spike (device PRD [OQ 12](device-management/prd-device-management.md#open-questions)).

## Coverage

Every v1 use case and feature maps to exactly one owning PRD. This table is the check that the set is complete.

### Use cases

| # | Use case | Owner |
|---|---|---|
| U1 | Bulk-digitize a predefined inventory | Capture Mode — its first step is [Inventory Import](import/prd-inventory-import.md) |
| U2 | Capture a single new item ad hoc | Capture Mode |
| U3 | Start a session with a healthy device | [Device Management](device-management/prd-device-management.md) |
| U4 | Verify a color still matches | QC & Comparison |
| U5 | Fix a bad scan without losing history | Data Foundation (storage) · Collection Mode (UI) |
| U6 | Use the data outside the app | Data Foundation (the file) · [Data Export](export/prd-data-export.md) (the CSV contract) |
| U7 | See the collection honestly | Collection Mode (swatch grid) · Color Visualization (3D plot) |
| U8 | Scan where there is no internet | [Device Management](device-management/prd-device-management.md) |
| U9 | Contribute code without hardware | [Device Management](device-management/prd-device-management.md) §6 |

### v1 features

| Pri | Feature | Owner |
|---|---|---|
| P0 | Spectro 2/L connect (BLE + USB) | [Device Management](device-management/prd-device-management.md) |
| P0 | Known-device management | [Device Management](device-management/prd-device-management.md) |
| P0 | Tile calibration with due-prompts | [Device Management](device-management/prd-device-management.md) |
| P0 | CSV inventory import with column mapping | [Inventory Import](import/prd-inventory-import.md) |
| P0 | Queued bulk scan, 1–5 samples averaged | Capture Mode |
| P0 | Inline scan-failure handling | Capture Mode |
| P0 | Collections + version history | Data Foundation (model) · Collection Mode (UI) |
| P0 | CSV export, spectral + derived spaces | [Data Export](export/prd-data-export.md) |
| P0 | Local SQLite store, stored mean canonical, raw payload archived beside it | Data Foundation |
| P0 | Offline operation + per-device pre-authorization | [Device Management](device-management/prd-device-management.md) |
| P0 | Mock-device layer | [Device Management](device-management/prd-device-management.md) §6 |
| P1 | Ad-hoc single capture | Capture Mode |
| P1 | QC delta E vs canonical | QC & Comparison |
| P2 | 3D absolute-space plot | Color Visualization |
| P2 | Gamut-aware swatch grid | Collection Mode |

## Authoring order

**Capture Mode is locked** — its review gate closed after 24 rounds — and **Inventory Import**, split out of it under fence F49, is locked with it after verification rounds 25–26. Capture Mode still holds the seam re-open, the only thing that unblocks ADR-0004.

**Data Foundation and Data Export are locked** (2026-09-16, twelve rounds under one log). ADR-0003 covers measurement/versioning and Capture's session/queue persistence contracts, which hold under either navigation reading (Capture F54); ADR-0004 still decides navigation and placement after both prototypes. **Data Export was split out of it on 2026-09-09** under its fence F30, once the round-2 fix pass left the body 690 words over a 7,000-word budget with nothing to cut but rules; the two are authored and reviewed together against one log.

Collection Mode follows both, since it renders what the data model defines and inherits the seam's outcome. QC & Comparison and Color Visualization are P1/P2 and can follow at any point. Telemetry is last regardless — it is v1.x and blocked on a spike.

The follow-on work each locked PRD recorded at its lock lives in [the post-lock list](post-lock.md), grouped by the trigger that acts on it.

## PRD → ADR gates

| ADR | Decision | Gating PRD |
|---|---|---|
| [0003](../decisions/0003-storage.md) (accepted) | Storage schema: the stored mean canonical with the raw payload archived beside it, version history, derived-value recompute, migration mechanism and identifier-comparison data governance | Data Foundation; Inventory Import R2.3/F57 |
| [0004](../decisions/README.md#decision-queue) | The capture → collection seam | Capture Mode (the product-level re-open) |

ADRs 0002, 0005, 0006, 0007, and 0008 carry no PRD gate — they are decided from research and the existing vision.

## Inherited obligations already parked

The device-management PRD specifies behavior it does not own and hands the obligation forward. Each future PRD inherits these; they are requirements, not suggestions.

**Capture Mode inherits:**

- What happens to the un-scanned remainder of the queue when a session ends from a halted state
- Per-scan error UX — retry / skip / flag-row — and the dead-letter queue, including the ambient-light, out-of-range-temperature and measurement-time calibration drift cases the simulated layer must be able to inject
- Session and queue persistence across app launches

**Data Foundation inherits:**

- Every measurement permanently records the acquiring device's identity — kind (live, simulated or imported, an imported snapshot never a device record), model, serial, firmware version — as an immutable snapshot independent of saved-device records. Removing a saved device can never alter, orphan, or cascade into measurements, and a simulated device can never collide with a live device's record even on the same serial.

**Collection Mode inherits:**

- The simulated-readings collection banner, which renders in collection mode but is specified by the device PRD

**Telemetry inherits:**

- Fire-and-forget delivery that can never block, delay, or halt capture
- With telemetry off, zero telemetry network attempts, assertable via the outbound-attempt observability the device PRD requires
- The Add Device task-completion and task-duration metrics, which the device PRD defines but cannot measure without it

## Scoping calls made here

Two boundaries were judgment calls rather than readings of the vision. Both are cheap to revisit before the PRDs are written, and expensive after.

**QC is its own PRD rather than a section of Collection Mode.** It straddles three: it uses the device and multi-sample averaging, it starts from an item in the collection, and it writes a delta record into the schema. A separate document makes the parity-minimum boundary explicit instead of burying it. Folding it into Collection Mode is a reasonable cheaper alternative.

**The 3D plot splits out, but the swatch grid stays in Collection Mode.** Gamut honesty is not a separable feature — it is a property of any surface that renders or exports color, so it belongs wherever color appears. The absolute-space plot is a genuinely distinct P2 surface. This splits STRATEGY.md's single "Honest collection view" track across two PRDs.

## Deliberately not PRDs

- **Contributor experience (J5).** The mock-device layer is [device PRD §6](device-management/prd-device-management.md); the rest is [CONTRIBUTING.md](../../CONTRIBUTING.md) and the `needs-hardware-verify` workflow. Engineering process, not product.
- **Distribution, sandboxing, minimum macOS version.** ADRs 0006–0008 carry no PRD gate. The only user-facing residue is the software-update check, already constrained by [device PRD §2](device-management/prd-device-management.md#2-licensing--pre-authorization). Write one only if the sandbox decision changes where the user's SQLite file lives — that would be a product question about file ownership, not a packaging detail.
- **App architecture, module layout, state ownership.** ADR territory (0001, 0005).

## v2 backlog

Not written until v2 is scoped. From the vision's v2 candidates: CxF import/export and migration from vendor apps other than the Nix Toolkit, whose CSV v1 imports (J7) · multi-instrument support · printer/output-profile gamut analysis · Sheets/Excel direct import · density data for print workflows · multi-collection compare.
