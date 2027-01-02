# AGENTS.md

Rules for any agent (Claude Code, codex, agy, or otherwise) working in this repo. Terse and imperative. If you want narrative context or a human-facing pitch, read [README.md](README.md) instead.

## 1. What this is

SpectroCapture is an open-source macOS desktop app for **bulk color acquisition**: digitizing an entire physical color collection — a marker set, a swatch book, a product line — as fast as a person can physically scan it, at measurement-grade fidelity. Every existing desktop app for this hardware class is **verification software** (does this sample match the standard?), one scan at a time. SpectroCapture is **acquisition-first**: import an inventory, then scan heads-down through it with no per-item metadata entry between scans. That inversion is the entire product thesis, not a feature among features. The primary persona is the **Cataloger** — someone who wants their whole collection digitized accurately in one sitting, not a QC technician checking one sample against a standard.

## 2. Read before changing anything

Source of truth, in this order:

- [`docs/product/vision.md`](docs/product/vision.md) — what the product is, why it exists, and v1/v2/non-goal scope. Start here.
- [`docs/briefs/`](docs/briefs) — research, not decisions. Each topic is a `*-brief.md` (the questions asked) and a `*-results.md` (the findings). Where a `-results-v2.md` exists, it supersedes the first-pass results on any point where they conflict, and says so explicitly. Topics so far:
  - acquisition experience — the capture-mode design (queue model, error handling, the seam); has a `-results-v2.md` gap-closure pass
  - browsing a collection at scale — the collection-mode design (data model, rendering, color honesty)
  - macOS SwiftUI app architecture — the chassis: module boundaries, state ownership, concurrency, testability without hardware
  - the hardware spike — `hardware-spike-brief.md`, the questions a person with an instrument answers for the five locked PRDs; its results file lands beside it
- `docs/decisions/` — Architectural Decision Records: the accepted ADRs and the decision queue in its README. It is the only place a recommendation becomes a decision.
- [`docs/design/`](docs/design/README.md) — the approved design system: colors, type, components and marks. Read it before building or changing any screen. The PRDs still own behavior and wording.
- [`docs/product/post-lock.md`](docs/product/post-lock.md) — the post-lock list: the follow-on work every locked PRD recorded at lock, grouped by the trigger that acts on it (the spike, a pass over a locked PRD, the first build PR, ADR-0003, documentation). Check it before starting any of those; tick an item in the same PR that closes it; a new PRD's lock appends here, not to its review log.

**If it isn't in an ADR, it is not decided.** A research brief can recommend an approach with strong evidence behind it; that is still a recommendation, not a commitment, until someone writes the ADR. Do not treat brief language ("recommended," "best practice," "the evidence favors") as settled architecture.

## 3. Decided / Recommended / Open

**Decided** — settled in the product vision or an accepted ADR, and not up for re-litigation in code review:
- macOS-only (no iOS, Windows, or Linux)
- SwiftUI
- Local SQLite file, owned by the user, portable and directly queryable
- Offline-first, no server, no cloud sync — the SQLite file is the sync strategy
- Open source from day one
- CSV inventory import in v1
- `AsyncStream` bridge over the vendor SDK
- Rust core + SwiftUI shell ([ADR-0001](docs/decisions/0001-rust-core-swiftui-shell.md), accepted after the vision): the data layer lives in the Rust core on the rusqlite family, exact crate deferred. This supersedes the architecture research's GRDB recommendation — don't use GRDB
- v1 instruments: Nix Spectro 2 and Spectro L, with the Spectro 2 as the model the project verifies on; nothing the project publishes contains the Nix SDK or a license key, so the published app has no live instrument support and the live build is made locally with the builder's own SDK copy and key ([ADR-0002](docs/decisions/0002-v1-instrument-scope.md))
- Module layout, the `SpectroDevice` seam, threads and test controls ([ADR-0005](docs/decisions/0005-module-layout-and-runtime.md)): the seam is a Rust trait, the Demo Device is Rust, and only the `NixDevice` Swift package imports the vendor SDK
- macOS 15 or later, Apple silicon only ([ADR-0006](docs/decisions/0006-minimum-macos-version.md))
- Storage ([ADR-0003](docs/decisions/0003-storage.md)): the app bundles its own SQLite (3.55.0 or later), the file must stay readable by `sqlite3` 3.43.2, one writer connection, no stored search index, no `OR REPLACE` or `REPLACE INTO`, and no `ANALYZE`; the full table definitions are reviewed before any release writes a user's file
- Swift 6 strict concurrency from the first commit; Swift Testing for new tests; XCTest for UI tests and for tests that must also run on macOS 15 (ADR-0001, ADR-0006)

**Recommended, no ADR yet** — the outcome of the architecture research, treat as a strong default rather than a rule until an ADR lands:
- MV over MVVM/TCA for app architecture
- Developer ID signing + notarization, Sparkle for updates
- gitleaks secret scanning — in place, not a design decision: `.gitleaks.toml` (default rules + a format-agnostic vendor-license-key rule), `lefthook.yml` pre-commit, `.github/workflows/gitleaks.yml` CI. Run `lefthook install` once per clone.
- a `needs-hardware-verify` PR label — proposed, not yet created; whoever opens the first device-touching PR that needs it creates the label

**Open** — no direction yet, don't assume one and don't build as if one exists:
- Sandboxed vs. unsandboxed. The architecture research is explicit that this is "a deliberate decision, not an assumed requirement" — don't default to either.
- The capture → collection "seam" — the two capture-mode research passes disagree on this. The first pass recommended capture as a full-window modal takeover that hands off to the collection when the session ends; the v2 pass reverses that, recommends writing directly into the live collection, and says explicitly it should be re-opened before the ADR is written. Do not implement either version's proposal as if it were settled.
- CxF import/export and migration from vendor apps other than the Nix Toolkit — the Toolkit's CSV export imports in v1 with its readings ([Inventory Import §6](docs/product/import/prd-inventory-import.md#6-nix-toolkit-exports)); the rest stays an open research gap.

## 4. Non-negotiables

- Local-first. The user owns the database file.
- No per-item metadata entry during capture — capture stays heads-down.
- Corrections never destroy data. A re-scan updates the canonical value; prior values persist as version history.
- Gamut honesty. Mark clipped / non-renderable colors explicitly. Never silently substitute the "closest color" as if it were faithful.
- One device at a time. The vendor SDK is architecturally single-device, single-session — do not design around concurrent devices.
- No PANTONE/RAL/NCS or other color-library matching.
- No iOS.

## 5. Hardware & the public-repo boundary

The v1 instrument family is the Nix Spectro 2 / Spectro L (Nix Sensor), connected over BLE or USB. The vendor SDK is a **package dependency of the live build only, never vendored and never redistributed** ([ADR-0002](docs/decisions/0002-v1-instrument-scope.md)).

- No SDK binaries, headers, or license keys go in this repo, ever, in any commit.
- Never publish a live build, attach one to a PR or release, or upload one as a CI artifact.
- Never publish results obtained with the SDK (spike results, conformance results, measured values) until Nix consents in writing. A PR says only that hardware verification was done, and by whom.
- CI builds the published app only. It never downloads the SDK, so it **cannot** compile `NixDevice` or exercise any device code path.
- Every PR that touches device-facing code needs a human with real hardware to verify it before merge.
- All device access must go through the `SpectroDevice` seam so that everything above it is testable against the Demo Device without hardware. If you're writing code that talks to the instrument directly instead of through that seam, stop and reconsider.
- A real vendor-app export — anyone's collection — and any value from it (names, codes, notes, collection names, dates, record counts — format facts and Import M2's cross-file tallies aside — measured values, screenshots) never enter the repo; fixtures are synthetic ([Inventory Import R6.10](docs/product/import/prd-inventory-import.md#6-nix-toolkit-exports)).
- Never bypass the pre-commit secret scan (`--no-verify`) to get past a gitleaks finding. If it's a false positive, add a narrow allowlist entry and say why in the PR.

## 6. How work lands

Worktree → branch → PR → attended merge. Never commit or push directly to `main` — there is no "tiny fix" exception; a one-character typo goes through a PR too. Every PR that contains code, however small, needs an independent code review and must pass the peer-review gate before it merges: no open blocker or major finding, and any code changed after the review reviewed again. The PR body says what was reviewed, at which commit, and what was not. Commit messages are imperative ("add X", not "added X" or "adds X"). If a PR touches device code, say in the PR body what needs to be verified on real hardware. See [CONTRIBUTING.md](CONTRIBUTING.md) for the full human-facing procedure — this file doesn't duplicate it.

## 7. Repo map

The Rust workspace is in place. Current tree:

```
core/                         — Rust workspace, toolchain and crate boundaries (ADR-0005)
apple/                        — Swift 6 package, app/test-host project and xcconfig settings
  SpectroCapture/             — one-window Demo Device app and Debug-only invented sample list
  SpectroCaptureTestHost/     — isolated UI host; requires SPECTRO_TEST_FOLDER
  SpectroCaptureUITests/      — XCTest quit/reopen/resume and duplicate-list journeys
  SpectroKit/                 — core bridge, system services, capture model, views and unit tests
scripts/                      — core build, dependency/import/release checks and Python tests
docs/
  product/vision.md          — product vision, scope, personas, journeys
  product/README.md          — the PRD index
  product/post-lock.md       — the post-lock list (see §2)
  product/capture-mode/      — the Capture Mode PRD and its companions
  product/import/            — the Inventory Import PRD and its companions
  product/device-management/ — the Device Management PRD
  product/data-foundation/   — the Data Foundation PRD and its companions
  product/export/            — the Data Export PRD, split out of Data Foundation
  product/collection-mode/   — the Collection Mode PRD and its companions
  briefs/                    — research briefs + results (see §2)
  design/                    — the design system: tokens, marks, fonts, component rules (see §2)
  plans/                     — the engineering plan: the first slice and the build order to v1
docs/solutions/               — documented solutions to past problems (bugs, best practices, workflow patterns), organized by category with YAML frontmatter (module, tags, problem_type); created with the first one
docs/decisions/               — ADRs (0001, 0002, 0003, 0005 and 0006 accepted; the README holds the queue)
.compound-engineering/        — Compound Engineering config; docs/ is the CE artifact root
.gitleaks.toml                 — gitleaks config: default rules + vendor license-key rule
lefthook.yml                   — pre-commit hook config (runs gitleaks)
.github/workflows/core.yml     — CI: Rust format, dependency checks, lint and tests
.github/workflows/shell.yml    — CI: bindings, Swift/TSan and minimum-OS tests
.github/workflows/app.yml      — CI: published app, release inspection and test-host UI tests
.github/workflows/gitleaks.yml — CI: gitleaks on push/PR
LICENSE                       — MIT
```

Source code lands where [ADR-0005](docs/decisions/0005-module-layout-and-runtime.md) says: the Rust workspace in `core/`, and the Swift packages and Xcode project in `apple/`. Follow its dependency rules. A crate, target or dependency it does not list needs a change to the ADR first. The ADRs product code waited on are accepted. ADR-0004 is still open, because its two prototypes have to be built before it can be decided.

Build the shell on Apple silicon with full Xcode: set `DEVELOPER_DIR` if needed, run `scripts/build-core shipping`, then open `apple/SpectroCapture.xcodeproj` and run the `SpectroCapture` scheme. Use `scripts/build-core test-controls` before building the test-host scheme. Generated bindings and the local XCFramework are ignored. See CONTRIBUTING.md for commands.

## 8. Vocabulary

- **Capture mode** — heads-down, hardware-paced scanning through a queue.
- **Collection mode** — browsing, searching, and editing after capture.
- **The seam** — the boundary between capture mode and collection mode (see §3, open).
- **Cataloger** — the primary persona: someone digitizing their whole collection in one sitting.
- **Canonical value** — an item's current authoritative measurement: the stored mean of a saved set of samples, not a vendor raw payload and not a derived value, carrying the measurement conditions, the device snapshot, the basis the mean was taken on, and the derivation version — or, for a reading imported from a Nix Toolkit export, the file's spectrum as given, with no samples or basis recorded (Inventory Import §6, Data Foundation R2.3j). A re-scan supersedes it into version history, never overwrites it, and QC scans compare against it. (Data Foundation fence F10.)
- **Raw payload** — the instrument's raw measurement bytes. It is an archived artifact kept beside the canonical value rather than being it, one per sample where the instrument supplies one — an imported Toolkit reading has none, one never supplied — and may be compressed; Lab/XYZ/LCh/Luv/sRGB/HSL are derived from the stored mean, not from it. (Data Foundation fences F10, F11, F25.)
- **Multi-sample averaging** — 1–5 readings of one item averaged into a single value.
- **ΔE / ΔE2000** — the color-difference metric used for QC comparisons.
- **Gamut-clipped** — the flag on a derived sRGB value that fell outside the display gamut.
- **Dead-letter / deferred-error queue** — failed scan items set aside and resolved at the end of a session, not mid-queue.
- **Pre-authorization window** — the offline license-validity period for the vendor SDK.
- **Version history** — prior measurements kept, never destroyed, after a correction.

## 9. Agent-specific notes

- **Claude Code**: `CLAUDE.md` at the repo root imports this file (`@AGENTS.md`) — it is not a separate set of rules. The Compound Engineering artifact root is `docs/` (`.compound-engineering/config.yaml`). `.claude/settings.local.json`, if present, is untracked local config — don't assume its contents apply to other agents or other machines.
- **Codex / agy**: read this file natively; no import step needed.
- After a solved, verified problem, automatically invoke the `ce-compound` skill with `mode:non-interactive` at the completion checkpoint when the work corrected a wrong belief about how something behaves: an approach that failed, a review finding that exposed a real defect, or an assumption, document, or first diagnosis that turned out wrong. A naming, style, or preference change does not count. Work that went as first planned does not need it. Do not judge whether the lesson deserves a document: `ce-compound` decides whether it qualifies and what holds it (a test, a lint rule, a coding standard, or a learning), and writes nothing when nothing qualifies. Capture at the checkpoint so what it writes can ship in the PR that produced it, and only where the repository treats captured learnings as tracked, committed knowledge.
- Write every report, summary, or handoff to the user through the `ce-noslop` skill. This applies when you are the top-level agent writing to the user, not when you are a subagent reporting to its caller. Do not apply it to code, config, verbatim quotes, or text the user asked to post as written.
