---
title: "Seam Prototypes - Plan"
type: feat
date: 2027-01-01
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# Seam Prototypes - Plan

## Goal Capsule

- **Objective:** The owner can scan the same swatches in two working versions of the app, and choose how scanning and browsing fit together from counted results. The project also knows whether Apple's table is fast enough for a 10,000-swatch collection.
- **Means:** Two layouts over one engine (KTD1), a guided script with an interaction record (KTD5, KTD6), and a self-timing table harness (KTD9).
- **Authority:** the locked PRDs in `docs/product/`, then the accepted ADRs, then this plan. The design system governs appearance.
- **Execution profile:** one PR, one commit or more per unit. U1 to U8 need no owner input. U9 waits for the owner's six runs, and the PR merges only after it.
- **Stop conditions:** stop and ask the owner if a PRD row cannot be met as written outside the deferrals below, or if a file made by slice 1 would stop opening. A table failure on the M5 Max is reported to the owner and stops nothing else. The one approved departure from a PRD row is how slips are counted (Capture R10.7), which U9 amends.
- **Who finishes:** the builder opens the PR. The owner does the runs, makes the ADR-0004 call and approves the merge.

---

## Product Contract

### Summary

This is slice 2 of the [build order](2026-12-29-1620-feat-first-working-slice-plan.md#build-order-after-slice-1). It adds skip, flag, pause, resume, end, recent scans and the set-aside list to the engine, then puts two layouts over them. Version A is Reading A: scanning takes over the window and hands off to the collection at the end. Version B is Reading B: scanning is a state of the collection, which stays visible. The owner follows one script three times in each, and the result settles ADR-0004.

### Problem Frame

The two capture research passes disagree about the seam, and Capture R10.6 leaves the choice to the owner, made from a working prototype of each reading. Slice 1's screen is neither reading. It can only scan, re-take and save, so it cannot show what happens when someone leaves scanning to look something up. ADR-0006 separately requires SwiftUI's `Table` to be measured before other work depends on it, because of reported hangs on macOS 15.5 and later.

### Requirements

**Scanning actions, the same in both versions**

- R1. "Skip" before any sample leaves the swatch pending and moves on. After one or more samples it sets the swatch aside and keeps those samples (Capture R5.5, R6.4).
- R2. "Flag" follows Capture R5.6 to R5.8: it targets the swatch that just landed until the next accepted trigger press, changes nothing after a move that was not a save, and otherwise targets the current swatch.
- R3. "Pause" drops the unsaved samples and turns the trigger off. "Resume" returns to the same swatch at its first sample (Capture R7.3, R7.16).
- R4. Ending early shows what will happen first, and offers "End session", the set-aside swatches, or carrying on (Capture R7.5, copy E23).
- R5. Dropped samples play their own sound and leave a visible line naming the swatch and the count, including when sleep drops them (Capture R7.17, copy E42).
- R6. A complete set ignores "Save and continue" for half a second after its last sample lands, with the same rejected-press sound as the half second after a save.
- R7. No scanning shortcut is a bare letter or Space, and every one is off unless the scanning area has focus (Capture R4.4, R10.4).

**Set-aside swatches**

- R8. The set-aside list shows each swatch's code, name, cause, attempts and samples kept (Capture R8.2).
- R9. A session whose queue runs out with an undecided set-aside swatch opens the list as the end-of-run review. A session started with only such swatches opens straight into it (Capture R3.9, R8.1f, R8.1h).
- R10. In a review the owner can scan a swatch again, leave one set aside, or leave them all (Capture R8.3, R8.5, R8.15).
- R11. A session completes only when every swatch is captured or deliberately left set aside (Capture R8.6).

**The two versions**

- R12. Version A covers the whole window while scanning, and that takeover is its mode indicator. The collection can be opened from it while paused, not while scanning.
- R13. Version B keeps the collection visible and usable while scanning, and shows at least two countable indicators that the app is scanning (Capture R10.5).
- R14. Both versions show the last five captured swatches. Choosing one selects that swatch in the collection; in Version A this works while paused and after the session ends.
- R15. Row states, wording, counts and saved data are identical in both versions (Capture R10.3).

**Measuring the choice**

- R16. A guided run shows the script one step at a time in the same words for both versions, and uses a new test file each time.
- R17. During a guided run the app records every scanning shortcut and control press with its surface, outcome, time and current swatch (Capture R11.16). It also records each move between surfaces, recents choice, table selection and scroll, which the step counts need. Release builds never write this record.
- R18. The result states participants, runs, mode slips, and the time and steps to reach the just-captured swatch at a pause and at session end (Capture R10.7, R10.8).

**Table speed**

- R19. A Release build measures `Table` at 10,000 swatches against the Collection Mode R8.1 budgets that a table alone can miss, on both supported test systems.

### Key Decisions

- **The collection is reachable from Version A only while paused** (session-settled: user-approved — chosen over opening it at any time: a takeover that can be left mid-scan is no longer a takeover). Governs R12.
- **Choosing a recent scan goes to that swatch in the collection** (session-settled: user-approved — chosen over a display-only strip: it is the short path the runs measure). Governs R14.
- **Slips are counted from the record, and the owner reports any it cannot show** (session-settled: user-approved — chosen over a separate observer: there is one participant). Governs R17, R18.
- **The half-second pause after the last sample** (session-settled: user-approved — chosen over saving at once: an early press would save a set nobody has looked at). Governs R6.
- **A new test file for each of the six runs** (session-settled: user-approved — chosen over one shared file: every run starts from the same state). Governs R16.

### Acceptance Examples

- AE1. **Covers R1.** Given SC-003 with one of three samples, when the owner skips, then it is set aside as "skipped mid-set" with one sample kept and SC-004 is current.
- AE2. **Covers R1.** Given SC-004 with no samples, when the owner skips, then it stays pending, SC-005 is current, and the queue returns to SC-004 after the last swatch.
- AE3. **Covers R2.** Given SC-002 was just saved and nothing has been pressed since, when the owner flags, then SC-002 is set aside with its reading kept as history, and SC-003 stays current.
- AE4. **Covers R2.** Given SC-004 was just skipped with no samples, when the owner flags, then nothing changes and the app says SC-004 is still waiting in the queue.
- AE5. **Covers R3, R5.** Given one sample on SC-008, when the owner pauses, then that sample is dropped with the discard sound and line, and Return is rejected until "Resume".
- AE6. **Covers R9, R11.** Given SC-003 set aside and SC-012 the last pending swatch, when SC-012 is saved, then the review opens and the session is still active. Leaving SC-003 set aside then completes it.
- AE7. **Covers R9.** Given a closed collection with only undecided set-aside swatches, when capture starts, then it opens in the review.
- AE8. **Covers R7, R17.** Given focus in Version B's table during a guided run, when Return is pressed, then nothing is scanned and the record holds one ignored press.
- AE9. **Covers R15.** Given the same script run in both versions, when both files are read, then item states, set-aside causes and reading counts match.

### Scope Boundaries

**Left to slice 4**

- Failed and disagreeing scans, the repeated-failure guard, and the wrap check that offers "Flag remaining as missing" (Capture R6.6). The Demo Device cannot fail a scan in a normal build, so nothing here would reach them.
- Scanning or deciding a set-aside swatch outside a live session. With no live session, or while paused, the list is read-only here (Capture R8.1a to R8.1e).
- Scanning or deciding from the list while swatches are still pending (Capture R8.1j). Opened then in Version B, the list is read-only and drops no samples.
- Notes on a swatch left set aside. Storing one needs a schema change, and a note does not bear on the choice.
- Closing an interrupted session from the set-aside list (Capture R7.11), and resuming in a review while swatches are still pending (Capture R8.1k).

**Left to other slices**

- Search, filters, sorting and editing in the real collection table (slice 7). Reordering and its timing (P1, as Capture R10.7 says).
- Final visual design, which follows ADR-0004, and any real instrument.
- Collection Mode's formal timing on an M1 MacBook Air, which stays on the [post-lock list](../product/post-lock.md).

---

## Planning Contract

### Key Technical Decisions

- KTD1. **One engine, one model, two layouts.** Both versions use the same `CaptureModel`, wording, keys, sounds, recents strip and set-aside list, as ADR-0005 requires. Each layout file decides only what is on screen, where it sits, and what takes focus. That keeps the comparison about the seam.
- KTD2. **The losing layout never reaches `main`.** U9 removes it, with the version switch, before the PR merges. The winner stays in `SpectroUI/Temporary/` until slice 4 builds the approved design.
- KTD3. **Set-aside writes use the existing tables.** Each set-aside adds an `attempt` with outcome `set_aside` and a cause, and keeps its samples on that attempt. Flagging a saved swatch clears `is_current` on its reading. `save_set` already records the later re-scan as `initial`, which Data Foundation R2.9 requires. The development version is unchanged, so slice 1 files still open.
- KTD4. **The writer reports whether the session completed.** Today the store worker treats "no remembered row" as completion, while `save_set` leaves the session active if an undecided swatch remains. The writer's own session status becomes the only answer.
- KTD5. **The interaction record is one table, created by the first guided run.** `check_schema` in `core/spectro-store/src/open.rs` already accepts an extra table, so no version bump is needed and a release build leaves the table untouched (Data Foundation R6.5). The Swift recorder is compiled only into Debug builds, as the sample list is, and the Release inspection looks for its marker. It is active only during a guided run.
- KTD6. **Recording waits until nothing is being scanned.** Entries collect in memory and are written at a pause, a halt, the end of the session or quit, and when a run finishes or is abandoned. The app waits for that last write before it reopens the owner's file. A crash loses the unwritten entries, and that run is repeated.
- KTD7. **Every scanning command carries a number, and the engine answers each number once** as accepted, or rejected with a reason. Matching presses to outcomes by order would miscount when an unrelated event arrives between them. Existing events stay. A press that never becomes a command is recorded as ignored, seen by an app-level key monitor that observes and never consumes.
- KTD8. **Slips and steps are defined here, before any run.**
  - **Waiting:** a script step waits from the moment the previous one ends, except while a scan or save is in flight or a half-second pause is running. Being paused, or having focus elsewhere, does not stop it waiting.
  - **Slip:** a press of any scanning action the step needs, listed in the script table, that is rejected or ignored while the step waits. Other rejected or ignored presses are listed but not counted.
  - **Step to reach a swatch:** one deliberate input between the instruction appearing and the named swatch being selected. A shortcut, a button, a recents choice, a table selection and one continuous scroll each count as one.
  - **Tie-break:** the totals of script steps 12 and 18. Step 8 is reported but left out, because SC-001 is not the just-captured swatch.
- KTD9. **The table harness lives in the test host, built in Release configuration.** A new target would need an ADR-0005 change. The harness drives the table itself, because UI-test automation adds its own delay, and it times each input to the first display frame after the change.
- KTD10. **Version B returns focus to scanning after a recents click, and says when scanning lacks focus.** Clicking in the table does move focus there. Each version is built as its best self, so a loss reflects the reading rather than a careless build.

**Shortcuts for the prototypes.** They can all be pressed with the right hand while the left holds the instrument. They stay provisional until slice 4.

| Action | Key |
|---|---|
| Scan; "Save and continue" | Return |
| "Skip" | Command-Right Arrow |
| "Flag" | Command-Delete |
| "Pause" and "Resume" | Command-Period |
| "Re-take sample" 1 to 5 | Command-1 to Command-5 |
| "End session" (opens the offer, ends nothing) | Shift-Command-E |

### High-Level Technical Design

The shape below is directional. The PRD rows and KTDs decide behavior.

How the parts connect:

```mermaid
flowchart TB
  A[Version A: takeover] --> M[CaptureModel]
  B[Version B: live collection] --> M
  P[Shared: recents, set-aside list, keys] --> A
  P --> B
  M --> E[spectro-engine coordinator]
  E --> W[Store worker]
  W --> F[(SQLite file)]
  G[Guided run, Debug only] --> M
  G --> R[Interaction recorder]
  R -->|when not scanning| E
  F --> T[tally-seam-runs]
```

The session states this slice adds to slice 1's diagram:

```mermaid
stateDiagram-v2
  [*] --> Queue: pending swatches
  [*] --> Review: only undecided set-aside swatches
  Queue --> Paused: pause
  Paused --> Queue: resume
  Queue --> Queue: save, skip or flag
  Queue --> Review: queue runs out, undecided swatches remain
  Queue --> Review: end offer, review now
  Review --> Complete: every swatch captured or left
  Review --> Ended: leave with swatches undecided
  Queue --> Complete: nothing pending or undecided
  Queue --> Ended: end session
  Paused --> Ended: end session
  Complete --> [*]
  Ended --> [*]
```

What "Flag" does, given the last thing that happened:

```mermaid
flowchart TB
  S{Accepted trigger press since the queue last moved?} -->|yes| C[Set the current swatch aside, keep its samples]
  S -->|no| H{What moved it?}
  H -->|a save| J[Set the saved swatch aside, keep its reading as history]
  H -->|a skip with no samples| Q[Change nothing: still waiting]
  H -->|a skip or flag that set it aside| N[Change nothing: already set aside]
  H -->|nothing: session start or resume at a fresh row| C
```

Where things sit, which is part of what the owner judges:

| Item | Version A | Version B |
|---|---|---|
| Collection table | Hidden while scanning; opened from the paused screen | Always below the scanning area |
| Recent scans | Along the bottom of the takeover | In the scanning area |
| Set-aside list | Replaces the scanning area inside the takeover | Replaces the table; the scanning area stays |
| End offer | Inside the takeover | Inside the scanning area |
| Summary | On the collection, after the takeover closes | On the collection |
| Recent scans after the session ends | Beside the summary | Beside the summary |
| Mode indicators | The takeover | The scanning area's label, and a mark on the collection in the sidebar |

**Scanning from the review, the same in both versions.** Choosing a swatch to scan makes it current and gives the scanning area focus. In Version A the scanning area replaces the list; in Version B it is already above it. After a save or a skip the list returns with no current swatch. "Leave it set aside" is on the swatch's row. When a session ends, neither version selects or scrolls to a swatch by itself.

### The Script

The same 12 practice swatches, three samples each. The panel moves on by itself when a step's end is reached. "Resume" is also an action of any step that begins while paused.

| Step | Instruction | Scanning actions it needs | Ends when |
|---|---|---|---|
| 1 | Start scanning | none | SC-001 is current |
| 2 | Scan SC-001 and save it | Scan, save | SC-001 is saved |
| 3 | Scan SC-002 and save it | Scan, save | SC-002 is saved |
| 4 | That last one was wrong: flag it | Flag | SC-002 is set aside |
| 5 | Take one sample of SC-003, then skip it | Scan, skip | SC-003 is set aside |
| 6 | Skip SC-004 without scanning it | Skip | SC-005 is current |
| 7 | Scan SC-005, re-take sample 2, then save it | Scan, re-take, save | SC-005 is saved after a re-take |
| 8 | Look up SC-001 in the collection | Version A: pause. Version B: none | SC-001 is selected |
| 9 | Carry on: scan SC-006 and save it | Scan, save | SC-006 is saved |
| 10 | SC-007 is damaged: take one sample, then flag it | Scan, flag | SC-007 is set aside |
| 11 | Take one sample of SC-008, then pause | Scan, pause | The session is paused |
| 12 | Find the swatch you last saved in the collection | none | SC-006 is selected |
| 13 | Carry on: scan SC-008 and save it | Scan, save | SC-008 is saved |
| 14 | Stop here, and go to the set-aside swatches | End session | The review is open |
| 15 | Scan SC-002 again and save it | Scan, save | SC-002 is saved |
| 16 | Leave SC-003 set aside | none | SC-003 is decided |
| 17 | Leave the set-aside swatches | none | The session has ended |
| 18 | Find the swatch you last saved in the collection | none | SC-002 is selected |

The run order is A then B, B then A, A then B. Each run takes 22 measurements, which is 33 seconds of Demo Device time before any handling.

### Risks

- **Six runs by one person show a preference, not proof.** R10.8 fixed those numbers in advance. If slips and steps both tie, the owner decides (R10.6).
- **Practice favors whichever version comes second.** Alternating the order reduces this but does not remove it. The result lists every run, not only totals.
- **GitHub's Macs are virtual machines.** Their frame times can be worse than a real Mac's. Results name the machine, and a failure only there is investigated before it decides anything.
- **Slice 3 will change the schema.** This slice adds no required table or column, so the two do not conflict. The interaction table's definition goes to slice 3's review.

---

## Implementation Units

### U1. Store set-aside swatches

- **Goal:** the file can record and read back every set-aside outcome in this slice.
- **Requirements:** R1, R2, R8, R10, R11; KTD3, KTD4.
- **Dependencies:** none.
- **Files:** `core/spectro-store/src/writer.rs`, `core/spectro-store/src/reader.rs`, `core/spectro-catalog/src/lib.rs`, `core/spectro-store/tests/set_aside.rs`, `core/spectro-catalog/tests/rules.rs`.
- **Approach:** add one-transaction writes for setting a row aside with its samples, demoting a just-saved row, moving the remembered row, selecting a review row, and leaving one or all set aside. Share `save_set`'s next-row and completion logic instead of copying it. Add a query for the set-aside list. Causes are a closed set in `spectro-catalog`.
- **Test scenarios:**
  - AE1 and AE3 at the file level: item state, attempt cause, kept samples, and the flagged reading present with `is_current = 0`.
  - A re-scan of a flagged swatch becomes current with reason `initial` and the next sequence number.
  - Saving the last pending row with an undecided row leaves the session active; leaving that row set aside completes it.
  - Leaving all set aside changes only undecided rows.
  - A fault injected at each step of each write leaves the file exactly as it was.
  - A file made by slice 1 opens and accepts every new write.
- **Verification:** the new tests pass, and the pinned `sqlite3` floor check still reads the file.

### U2. Teach the engine to pause, skip, flag and review

- **Goal:** the coordinator runs the state diagram above.
- **Requirements:** R1 to R5, R9 to R11; KTD4, KTD7.
- **Dependencies:** U1.
- **Files:** `core/spectro-engine/src/capture.rs`, `core/spectro-engine/src/coordinator/mod.rs`, `core/spectro-engine/src/coordinator/storage.rs`, `core/spectro-engine/src/store_worker.rs`, `core/spectro-engine/tests/capture_session.rs`, `core/spectro-engine/tests/set_aside_review.rs`.
- **Approach:** `Capture` gains a place (queue or review), an optional current row, and what last moved the queue. Each write that moves the queue goes through the existing saving state, so a second command waits its turn and a refused write halts as a save does. Pause and end cancel a scan in flight; skip, flag and re-take are rejected during one. `StartSession` accepts a `SetAside` target. `SamplesDiscarded` carries the count. Ending reports the summary figures that completion already reports.
- **Execution note:** start with failing tests for the two known gaps: completion with an undecided row, and starting with only set-aside rows.
- **Test scenarios:**
  - AE1 to AE7 through the engine with the Demo Device and a controlled clock.
  - Flag after a resume still targets the swatch saved before the pause, until the next accepted trigger press. Resuming is not one.
  - Trigger while paused is rejected with the paused reason and starts no measurement.
  - Paused time is not counted as elapsed time.
  - Pause during a scan: the late result is ignored and one discard is reported only if samples existed.
  - Disconnect, sleep and quit while paused and while in a review: no sample survives, and reopening offers to resume.
  - A skip whose write is refused halts, and the swatch is unchanged in the file.
  - Skipping the only pending swatch returns to it.
  - In a review, skip leaves the swatch set aside and undecided, and moves to the list.
  - Every numbered command gets exactly one answer, including during a save, a halt and a quit.
- **Verification:** the Rust suites pass in both core variants.

### U3. Carry the new actions to the screen model

- **Goal:** `CaptureModel` exposes every new action and state, with its wording and sounds.
- **Requirements:** R2 to R7, R14; KTD7.
- **Dependencies:** U2.
- **Files:** `core/spectro-ffi/src/boundary.rs`, `core/spectro-ffi/src/boundary/capture.rs`, `apple/SpectroKit/Sources/SpectroUI/Temporary/CaptureModel.swift`, `CaptureState.swift`, `Copy.swift` and `TemporaryCopy.swift` beside it, `apple/SpectroKit/Sources/SystemSeams/CuePCM.swift`, `scripts/render-cues`, `apple/SpectroKit/Tests/SpectroUITests/CaptureModelTests.swift`, `apple/SpectroKit/Tests/BoundaryTests/CaptureSessionTests.swift`.
- **Approach:** the end offer is view state only, so cancelling it keeps the samples (Capture R7.1). Recents come from saved-row events and hold five; a flagged swatch leaves them. R6 reuses the existing lockout and covers both Return and the button. PRD wording comes from the copy file (E20, E22, E23, E27, E39, E42). E27 and E39 appear without their sentence about a note, because notes are not built. Anything the copy file does not name goes in `TemporaryCopy`.
- **Test scenarios:**
  - A save 0.49 s after the last sample is rejected with the sound; one at 0.5 s saves.
  - Opening and cancelling the end offer with two samples keeps both.
  - Each new event moves the model to the right state, with the right notice, sound and announcement.
  - Sleep with samples shows the dropped-samples line until the next accepted press.
  - Six saves leave the newest five in recents; flagging the newest removes it.
  - No shortcut in the model's list is a bare letter or Space.
- **Verification:** Swift tests pass, with the thread sanitizer on for the boundary tests.

### U4. Build the shared pieces

- **Goal:** both layouts draw from one set of controls.
- **Requirements:** R7, R8, R10, R14, R15; KTD1.
- **Dependencies:** U3.
- **Files:** in `apple/SpectroKit/Sources/SpectroUI/Temporary/`: `RecentsStrip.swift`, `SetAsideList.swift`, `CaptureControls.swift`, `CaptureRootView.swift`, `CaptureSwatchTable.swift`; tests in `apple/SpectroKit/Tests/SpectroUITests/CaptureViewTests.swift`.
- **Approach:** split the current scanning area out of `CaptureRootView`. Give the table single selection and scrolling to the selected swatch. "End session" sits apart from the controls that advance the queue (Capture R4.16). Chips sit only on the design system's approved backgrounds.
- **Test scenarios:**
  - The list shows cause, attempts and samples kept, and marks a decided swatch.
  - "Leave them all set aside" appears only while one is undecided.
  - Selecting a swatch from code scrolls it into view.
  - The scanning controls include no cancel or abandon action.
  - Every control and recents entry has an accessible name.
- **Verification:** view tests pass in light and dark appearance.

### U5. Version A: the takeover

- **Goal:** scanning covers the window until the session ends.
- **Requirements:** R12, R14, R15; KTD1.
- **Dependencies:** U4.
- **Files:** `apple/SpectroKit/Sources/SpectroUI/Temporary/TakeoverLayout.swift`, `apple/SpectroKit/Tests/SpectroUITests/TakeoverLayoutTests.swift`, `apple/SpectroCaptureUITests/SeamTests.swift`.
- **Approach:** follow the placement table. Starting a session opens the takeover. Pausing adds a way to the collection, and the collection then offers the way back. Visiting the collection never resumes or ends the session.
- **Test scenarios:**
  - While scanning, neither the table nor the sidebar can be reached by pointer, keyboard or VoiceOver.
  - Recents are inert while scanning. While paused, choosing one shows the collection with it selected.
  - Going to the collection and back leaves the session paused on the same swatch.
  - Ending and completing both close the takeover and show the summary on the collection, with nothing selected. Choosing a recent scan there selects it.
  - In the review, Return scans straight after a swatch is chosen.
- **Verification:** the UI test scans, pauses, visits the collection, resumes and ends on both test systems.

### U6. Version B: the live collection

- **Goal:** scanning happens with the collection in view and usable.
- **Requirements:** R7, R13, R14, R15; KTD1, KTD10.
- **Dependencies:** U4.
- **Files:** `apple/SpectroKit/Sources/SpectroUI/Temporary/LiveCollectionLayout.swift`, `apple/SpectroKit/Tests/SpectroUITests/LiveCollectionLayoutTests.swift`, `apple/SpectroCaptureUITests/SeamTests.swift`.
- **Approach:** follow the placement table. Each indicator has its own identifier so a test can count them. The table keeps the current swatch in view until the owner scrolls or selects another, then stays put until the next save.
- **Test scenarios:**
  - At least two indicators show during scanning and none after the session ends.
  - With focus in the table, every shortcut is ignored and the scanning area says so.
  - A recents click selects the swatch in the table, and Return still scans.
  - Opening the set-aside list with two samples keeps both, and the list offers no scan or decision until the review.
  - A table selection survives a save.
  - In the review, Return scans straight after a swatch is chosen in the list.
  - After the end, nothing is selected until the owner chooses, and a recents choice works as in Version A.
- **Verification:** the UI test does the same journey as Version A's on both test systems.

### U7. Guided runs and the interaction record

- **Goal:** the owner can do a run unaided, and the file shows what happened.
- **Requirements:** R16 to R18; KTD5, KTD6, KTD7, KTD8.
- **Dependencies:** U5, U6.
- **Files:** `core/spectro-store/src/interactions.rs`, `core/spectro-engine/src/store_worker.rs`, `core/spectro-ffi/src/boundary.rs`, `core/spectro-store/tests/interactions.rs`, `apple/SpectroKit/Sources/SpectroUI/Temporary/GuidedRun.swift` and `InteractionRecorder.swift` beside it, `apple/SpectroKit/Tests/SpectroUITests/GuidedRunTests.swift`, `apple/SpectroCapture/SpectroCaptureApp.swift`, `scripts/tally-seam-runs`, `scripts/tests/test_tally_seam_runs.py`, `scripts/check-release-app`.
- **Approach:** the Debug menu lists the six runs in order and marks those done. Starting one makes a dated folder under `~/SpectroCapture/Seam runs/`, creates the file, loads the practice swatches and connects the Demo Device. Afterwards the app reopens the owner's own file, whose remembered location never changes. Instructions sit in a small panel that never takes keyboard focus. Script events go in the same table as presses. A run can be abandoned and repeated, and the record says so. The tally script opens files read-only and prints one line per run plus totals.
- **Test scenarios:**
  - AE8, and the same press with scanning focused recorded as accepted.
  - At step 9, Return while paused in Version A and Return with table focus in Version B each count one slip.
  - A press during a scan, a save or a half-second pause is listed but not counted.
  - The same lookup done the same way gives the same step count in both versions.
  - Step 18's entries are in the run's file after the app has reopened the owner's file without quitting.
  - A click and its shortcut record the same action with different input kinds.
  - No entry is written while a scan, review or save is active; all are written after a pause and at quit.
  - Showing and advancing the panel never moves keyboard focus.
  - Starting a run while a session is live is unavailable.
  - Running the whole script by test in both versions gives zero slips and matching files (AE9).
  - The tally reports known slips, steps and times from a built fixture, and rejects an incomplete run by name.
  - A file with an interaction table opens in a build that never writes one, and the table is unchanged.
  - The Release inspection fails on a build with the recorder's marker.
- **Verification:** the scripted run passes in both versions, and the tally reads its two files.

### U8. Measure Apple's table

- **Goal:** the project knows whether to keep SwiftUI's `Table`.
- **Requirements:** R19; KTD9.
- **Dependencies:** U4, for selection.
- **Files:** `apple/SpectroCaptureTestHost/TableMeasurement.swift`, `apple/SpectroCaptureTestHost/SpectroCaptureTestHostApp.swift`, `.github/workflows/table-measurement.yml`, `docs/briefs/table-measurement-results.md`.
- **Approach:** an environment setting opens the harness instead of the app. It makes 10,000 invented swatches with 20 extra columns of 200 characters from a fixed seed. Searching, filtering and sorting run in memory, so the times cover the table and not a query design. The workflow runs on a pull request that changes the harness, and on request once it is on `main`, because GitHub cannot start a manual workflow that exists only on a branch. It builds once and runs on both the newest image and `macos-15`. Each input is repeated 100 times after a warm-up.

| Measured | Passes at |
|---|---|
| Search keystroke, filter change, sort | 95th percentile within 100 ms |
| Selecting one row, a range, all rows; toggling one | 95th percentile within 100 ms |
| One saved color reaching the table | 95th percentile within 100 ms |
| Showing the collection, from data in memory to first rows | within 1 s |
| Paging through every row | at most 1% of frames missed |
| Main thread blocked | never for 1 s or more |

- **Decision rule:** passing everywhere keeps `Table`. Failing on the M5 Max ends the question: slice 7 plans the AppKit table that ADR-0006 names. Failing only on GitHub's Macs means timing a minimal AppKit table in the same harness there; `Table` is kept only if both miss the same line.
- **Test scenarios:** the data is identical for the same seed, and a deliberately slowed table fails the harness. The rest is measurement, not behavior.
- **Verification:** the results file states each figure, machine, macOS version and build, and that none came from an M1 MacBook Air.

### U9. Run it, decide and keep one

- **Goal:** ADR-0004 is accepted and only the chosen layout remains.
- **Requirements:** R18; KTD2, KTD8.
- **Dependencies:** U7, and the owner's six runs. U8 must be finished before the merge, not before the runs.
- **Files:** `docs/briefs/seam-prototype-results.md`, `docs/decisions/0004-capture-collection-seam.md`, `docs/decisions/README.md`, `docs/product/capture-mode/` (R4.4, R4.27, R10.7, OQ 8, OQ 24 and the fences), `docs/product/post-lock.md`, `docs/plans/2026-12-29-1620-feat-first-working-slice-plan.md`, `AGENTS.md`, `README.md`, and the losing layout with its tests.
- **Approach:** run the tally, add any slip the owner reports, and apply R10.8's tie-break. Present the result with a recommendation; the owner makes the call before the ADR is marked accepted. Record the half-second pause (R6) as a new fence, closing the question F83 left open. Amend R10.7 to say slips are counted by KTD8's rule plus the owner's reports. In the same pass, fix the stray ",," in Capture R5.5 and add skip and flag to the parent plan's slice 2 row.
- **Test expectation:** none for the documents. After the losing layout is removed, every remaining test still passes.
- **Verification:** no reference to the losing layout remains in the code, and `AGENTS.md` no longer lists the seam as open.

---

## Verification Contract

| Gate | Command | Applies to |
|---|---|---|
| Rust format, lint and tests | `cargo fmt --check`, `cargo clippy --locked --workspace --all-targets -- -D warnings`, `cargo nextest run --locked --workspace`, then the last two again with `--all-features`, as `.github/workflows/core.yml` runs them | U1, U2, U3, U7 |
| Boundaries | `scripts/check-crate-deps`, `scripts/check-swift-imports` | all |
| Core variants | `scripts/build-core test-controls`, then `scripts/build-core shipping` | U3 on |
| Swift tests, then again with the thread sanitizer | `scripts/run-tests-counted` as `.github/workflows/shell.yml` runs it | U3 to U7 |
| Python tests | `python3 -m unittest discover -s scripts/tests` | U7 |
| UI journeys on the newest image and macOS 15 | the `app` workflow, on GitHub only | U5, U6, U7 |
| Release inspection | `scripts/check-release-app` on a Release build | U7, U9 |
| Secret scan | the `gitleaks` pre-commit hook and workflow | every commit |
| Table timing | the `table-measurement` workflow, and the harness on the M5 Max | U8 |

Two independent reviews run before the owner's runs: code (U1 to U7), and tests. By the owner's request, the code review also covers two things already on `main`: the code in PR #33, which merged unreviewed, and the final state of PR #32's scanning and saving code. The whole PR, including U8 and U9's removals, passes the peer-review gate on its final diff before the merge. A fault found later in either version voids the finished runs, because both versions must be final before the first one.

## Definition of Done

- R1 to R19 and AE1 to AE9 hold, each example with a passing test, on the commit used for the owner's runs. After the losing layout is removed, everything that does not need it still holds.
- The owner has tried both versions, done the six runs and made the call; ADR-0004 is accepted and links to the results.
- The table decision is recorded with its figures.
- The losing layout, the version switch and abandoned attempts are gone. The guided run and recorder stay in Debug builds until Capture OQ 24 is answered.
- The affected PRD rows, post-lock list, parent plan and `AGENTS.md` match what was built.
- All GitHub checks pass on the final commit, and the owner has approved the merge.
