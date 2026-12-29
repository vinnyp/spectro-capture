# ADR-0006: Minimum macOS version — macOS 15, Apple silicon

**Status:** Accepted — ratified 2026-12-29 by the project owner. Decision 4 amended in the pull request that adds the app skeleton: which Swift tests run on macOS 15. The amendment takes effect when the owner approves that merge.
**Date:** 2026-12-29
**Evidence:** [architecture research §3](../briefs/macos-swiftui-app-architecture-research-results.md); [collection-scale research](../briefs/browsing-a-collection-at-scale-research-results-v2.md); [endoflife.date macOS data](https://endoflife.date/macos) and the [GitHub runner image list](https://github.com/actions/runner-images), both read 2026-12-29.

## Context

No PRD sets a floor. Collection Mode R8.7 leaves the choice here and sends any row the floor cannot deliver back to the owner. The choice also fixes which system `sqlite3` a user has when reading their file directly (Data Foundation OQ 2), and the OS on which Import's text comparison must be verified (Import R2.3).

What limits the choice:

| Candidate | For | Against |
|---|---|---|
| macOS 14 | Has `@Observable`, `.inspector`, saved table-column layouts, and scroll position by item identity | Listed as end-of-life since 2026-09-14. No longer on GitHub's list of hosted runners, so the floor could not be tested in CI |
| **macOS 15** | Adds the newer `ScrollPosition` API and shared preview contexts. Oldest version not listed as end-of-life. GitHub hosts Apple-silicon runners for it | Lacks `Observations` (macOS 26). SwiftUI `Table` has reported hangs on 15.5 and later |
| macOS 26 | Adds `Observations`. One fewer OS to test | Excludes macOS 15 users for an API the design does not need: the Rust core already pushes changes to the shell as a stream |

The vendor SDK declares a macOS 10.13 minimum, so it does not limit the choice.

**Processor.** macOS 15 and 26 also run on some Intel Macs; macOS 27 does not. Collection Mode's speed budgets are defined on an M1 MacBook Air. The project has no Intel Mac on which to verify an instrument or a budget. The vendor SDK does include Intel code, so this is a choice about what can be tested, not a technical limit.

## Decision

1. The deployment target is **macOS 15.0**.
2. v1 ships for **Apple silicon only** (owner decision, 2026-12-29). The build has one architecture and no universal binary.
3. An API newer than macOS 15 may be used only behind an availability check, and only where the macOS 15 path delivers the same requirement.
4. CI builds on the newest macOS image GitHub offers as stable, then runs the Swift and Rust tests there and on its macOS 15 image. The build is not repeated on macOS 15, because that image carries an older Xcode. The macOS 15 image is a late 15.x release, so it stands in for 15.0 without proving it. Two kinds of test run there: the Rust tests, and the Swift tests written with XCTest, which include the boundary tests and the UI tests. Tests written with Swift Testing run only on the build image. The first CI PR showed why: no Xcode that runs on macOS 15 has a Swift Testing library new enough to load a test bundle built with Xcode 27, while XCTest bundles load and pass.
5. The floor is reviewed once a year, after Apple's autumn release. Raising it takes a superseding ADR. A version going end-of-life is a reason to review, not an automatic raise.

## Consequences

**Positive.** Users on the three most recent macOS versions are covered, and the floor can be tested on every PR.

**Negative.** Intel Mac owners cannot run v1. Adding Intel later is a build and test cost, not a redesign, provided the core has no processor-specific code.

A behavior checked only by a Swift Testing test is not checked on macOS 15. A test that must hold on the floor is therefore written with XCTest.

**What this does not settle**
- **The reader floor.** ADR-0003 lists the SQLite features the file needs. The owner then ratifies the reader floor against the `sqlite3` that ships with macOS 15.0, not a later 15.x. CI tests that floor with a pinned `sqlite3` build of the same version, because the hosted image's own copy may be newer. Which SQLite the app itself links is ADR-0003's decision.
- **The `Table` hangs.** Whether SwiftUI's `Table` meets the speed budgets on 15 and later is unproven. The first collection-table build measures it before other work depends on it. If it fails, the fallback is an AppKit table inside the SwiftUI shell, which does not change this floor.
- **Every requirement at the floor.** The PRDs were not checked row by row against macOS 15. A row it cannot deliver goes back to the owner under R8.7.

**What would reopen this.** A P0 requirement needs a newer API with no equivalent on 15; GitHub retires its macOS 15 image, [scheduled for 29 November 2027](https://github.com/actions/runner-images/issues/15456) with deprecation from 2 August, and no other macOS 15 test machine is available; or users with Intel Macs ask for support and someone can verify it on hardware.
