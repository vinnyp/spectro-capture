# Capture Mode PRD — fences

Owner decisions and owner-rejected findings for `prd-capture-mode.md`. Every entry is settled: it is carried into every review brief and editing dispatch, and is not re-litigated. F51–F55 record the initial agent-build amendment; F56–F69 individually ratify its WHAT choices under owner decisions D1–D14 (2026-09-18); peer review closed 2026-09-18 (PR #20); re-locked on merge. F70 mirrors the Collection Mode PRD's F10, F11 and F19, and is clarified by its F22 and F23 (2026-09-24); peer review closed 2026-09-25 (PR #21). F71 mirrors its F30, F55, F56, F80, F84 and F90 (2026-09-25); peer review closed 2026-09-25 (PR #21). F77 mirrors the Inventory Import PRD's F76 and F70 (2026-09-26); peer review pending.

Review log: docs/agent-reviews/2026-09-06-prd-capture-mode-peer-reviews.md (created round 1, 2026-09-06; later rounds append)
Historical baseline at commit 6e0ec45: rows R1.1–R11.10, E1–E37, M1–M8 were Ready for Alignment. Current row statuses are in the PRD; the original review gate and the PR #19 amendment are closed. For F51–F69, peer review closed 2026-09-18 (PR #20); re-locked on merge (closure recorded under F51).

## Fences

### F1 — No Library in v1 (2026-09-06)

**Decision:** The Library > Collection hierarchy is dropped from v1. The organizational model is flat collections, matching the vision and AGENTS.md vocabulary. "Move a collection to another library" and "rename/delete a library" journeys are removed. One SQLite file holds the user's collections; whether a user can have several files is a Data Foundation question, not a capture one.

**Why:** Library was introduced by the journey bootstrap, not the vision. The collection-browsing research leans toward one flat store with shallow collections (calibre: virtual libraries are "superior to splitting up your library into multiple smaller libraries"), and no source endorses Library > Collection containment. Dropping it removes a data-model decision that was arriving through journey steps.

**Applies to:** UJ1, UJ1.1, UJ1.2, UJ2 (target choice), UJ3 step 2, UJ4 step 2, the surfaced-questions list, the assumptions list.

### F2 — Measurement settings scope (2026-09-06)

**Decision:** Illuminant and observer are optional collection-level display defaults (D50/2°), never required at creation, editable at any time without re-scanning. Samples-per-row (1–5) is the acquisition setting: required at collection creation, changeable between sessions. Which ISO 13655 scan modes (M0/M1/M2) a capture records remains an open question against the SDK. Whether samples-per-row can change mid-session remains an open question.

**Why:** The raw payload is canonical; colour values are derived from it (AGENTS.md §8; SDK audit: colour data is XYZ-backed and freely convertible). "Observer (2°, M1)" in the bootstrap conflated the CIE observer with the measurement condition, which is a scan mode of the instrument.

### F3 — Rename and delete belong to Collection Mode (2026-09-06)

**Decision:** Create-collection stays in this PRD because it is on the capture critical path. Rename-collection and delete-collection are handed to the Collection Mode PRD. The owner's steps are preserved under UJ1.2 with a scope-boundary note so they land in exactly one document; they generate no requirements here.

**Why:** The product README assigns editing surfaces, selection, and bulk operations to Collection Mode.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** D8 / F63 replaces the verbatim owner steps with UJ1.2-a/b/c acceptance cases; Collection Mode inherits those cases and still owns their controls.

### F4 — Import target is chosen in the app (2026-09-06)

**Decision:** The target collection is picked or created in the app before columns are mapped. Collection name (and, per F1, library name) is not a CSV mapping target in v1. One CSV feeds one collection. Import ends at "collection ready to capture"; starting the session is a separate step. The bootstrap's UJ2 / UJ2.1 / UJ2.2 shape becomes UJ2 (new collection) plus UJ2.1 (idempotent re-import into an existing collection), with UJ2.2 as the shared column-mapping journey.

**Why:** A CSV is normally one swatch book. A collection-name column forces every file to carry a constant column and implies a multi-collection file that is not the primary case. Import-today-scan-tomorrow requires the queue to survive between import and session.

### F5 — Queue navigation: jump by code plus manual reordering (2026-09-06)

**Decision:** The operator can find any pending row by code or name without leaving capture (UJ3.7), and can also reorder the queue manually, before or during a session, by dragging rows or by sorting on a metadata column. Reordering is original design: the research supports identifier-as-entry-point and gives no precedent for reordering. The reordering journey states the user-visible guarantees (captured rows are never re-scanned by a reorder; a reorder mid-session does not lose the current item's samples) and names its specifics as open questions.

**Why:** Physical order rarely matches CSV order for a whole run (a marker set sorted by hue). Jump-by-code alone means a 200-item hue-sorted set is navigated one search at a time.

### F6 — A per-scan failure holds the row (2026-09-06, round 1, R1-F1)

**Decision:** When a sample fails for a per-scan reason (ambient light leakage, out-of-range temperature, set disagreement), the queue holds on the current row. The next trigger press is the retry. Moving on is a deliberate queue action (Skip, Flag). After K_FAILED_ATTEMPTS consecutive failed attempts on one row (provisional, candidate 3, OQ) the row auto-defers with a distinct "moved on" cue and the queue advances. Skip after a failure advances exactly once. The same rule governs the sample-disagreement branch.

**Why:** Three lenses found UJ3.1 step 3 self-contradictory (defer-and-advance and retry-in-place). A heads-down operator's reflexive re-press after a warning tone must never land on the next row. Holding is the only rule under which the next reading cannot be mis-attributed.

### F7 — Calibration drift and no-reading are device-PRD halts; no per-scan timeout (2026-09-06, round 1, R1-F2)

**Decision:** The per-scan failure set owned by this PRD is exactly: ambient light leakage, out-of-range temperature, set disagreement, and operator flag. Calibration drift (the scan-delta error) and a device that returns no reading are halts under the device PRD §5, handled in UJ3.6. SCAN_TIMEOUT is removed; there is no per-scan timer.

**Why:** The locked device PRD routes scan-delta drift under its halt taxonomy (§3) and halts a silent device after its liveness timeout (§5). One timer, one owner; no new injection is needed.

**Clarified 2026-09-18 ([round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/19#issuecomment-5734782540)):** Device F29 / D15 supersedes only measurement drift’s halt routing: it joins Capture’s per-scan set and named E45, using the existing retry/deferral contract; no-reading still uses the Device liveness halt and no per-scan timer is added. R5.10 retains its prior drift guard exclusion, so this route change does not introduce mid-session recalibration.

**Clarified 2026-09-18 ([round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/19#issuecomment-5735769586)):** Device F31 supersedes the round-2 counter exclusion: a drift-refused reading is one failed attempt under R5.4 and E45 is ratified; R5.9/R5.10 now apply the ordinary guard rules to drift-only and mixed-cause deferrals. No per-scan timer or drift-specific bound is added.

### F8 — N_CONSEC_DRIFT is dropped from v1 (2026-09-06, round 1, R1-F14)

**Decision:** The Westgard 10:x drift rule is removed from the consecutive-failure guard, the constants list, and the open questions. Drift detection relies on the device PRD's SDK-signalled calibration-due state and scan-delta halt, plus the within-item sample spread.

**Why:** 10:x presumes repeated measurement of one control; a bulk queue measures a different colour on every row, so there is no baseline and a hue-sorted set would pause a healthy session. Five lenses agreed.

**Clarified 2026-09-18 ([round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/19#issuecomment-5734782540)):** The Westgard rule stays removed; Device F29 routes the SDK measurement-time drift error through per-scan recovery rather than a device halt. R5.10’s existing counter exclusion remains.

**Clarified 2026-09-18 ([round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/19#issuecomment-5735769586)):** Device F31 removes the drift guard carve-out, not the historical Westgard-rule rejection: drift refusals use K_FAILED_ATTEMPTS and their counted deferrals use N_CONSEC_HARD with the existing run/reset rules and enabled-guard recalibration remedy. No N_CONSEC_DRIFT or other separate drift bound returns.

### F9 — Flag row moves a captured row to Deferred with its reading kept as history (2026-09-06, round 1, R1-F5)

**Decision:** "Flag row" acts on the current pending row (no reading yet: deferred, cause "flagged: missing or damaged") or on the most recent captured row on the recents strip (Captured → Deferred; the flagged reading is demoted to version history; the row has no canonical value until re-scanned). The row-state diagram gains the Captured → Deferred edge. Flagged rows are resolved in the end-of-session review like any deferred row.

**Why:** Flag-row is a P0 feature that was undefined on the state model; one place resolves all problem rows, and a suspect value is never live in the collection.

**Clarified 2026-09-24 ([the Collection Mode PRD's F23](../collection-mode/prd-collection-mode-fences.md), owner decision D14):** A flagged row has no canonical value until it is re-scanned or until the operator restores a readable earlier reading of it, the flagged one included, through Collection Mode R5.5 — an out for a mistaken Flag (R5.6, F70 as clarified the same day). Peer review pending.

**Clarified 2026-09-25 ([the Collection Mode PRD's F30](../collection-mode/prd-collection-mode-fences.md), owner decision D16):** That restore is refused while a session on the collection is in flight, Collection Mode R8.3 refusing it with its E6 (R5.6, F71). Peer review pending.

### F10 — Accept average with the spread recorded (2026-09-06, round 1, R1-F8)

**Decision:** When the N samples of one item disagree beyond SAMPLE_TOLERANCE, the operator has three choices at the caution and in the review: re-take, defer, or "Accept average", which writes the canonical measurement set with the sample spread recorded on the reading so Collection Mode can show it (inherited obligation). SAMPLE_TOLERANCE stays one provisional constant, not a per-collection setting. N = 1 skips the agreement check.

**Why:** Textured paint, fabric, and metallic swatches disagree on every attempt; without this path a whole material class can never reach Captured.

### F11 — Swatch Code normalisation (2026-09-06, round 1, R1-F9)

**Decision:** Wherever a Swatch Code or a collection name is compared (uniqueness, re-import match, find, ad-hoc duplicate), the comparison trims leading and trailing whitespace, collapses internal whitespace runs to one space, and is case-insensitive. The display value is preserved as entered. The normative rule now lives in Inventory Import R2.3 (moved under F49); all consumers cite it.

**Why:** A re-export from Numbers or an Excel autocorrect must not double the queue on an idempotent re-import. The owner chose the forgiving rule over the research default (case-sensitive) because spreadsheet drift is the common case for this persona.

**Clarification, 2026-09-17:** The owner-authorized Inventory Import agent-build amendment specifies the comparison in [Import R2.3](../import/prd-inventory-import.md#2-target-mapping-and-the-matching-rule), with equality examples in its journeys. [Import F56/F57](../import/prd-inventory-import-fences.md#f56--full-default-folding-without-locale-tailoring-2026-09-17) record the owner’s full-folding decision and transfer comparison-data governance to ADR-0003; the single comparison rule continues to apply to Capture's collection names, find and duplicate checks. PR #16 also extends §12’s placeholder index for Import E43/E45 and generated names, including ⟨filled⟩, under [Import F63](../import/prd-inventory-import-fences.md#f63--preview-follows-shared-zero-count-copy-rules-2026-09-17); the shared zero-count rule is unchanged.

**Clarified 2026-09-25 ([the Collection Mode PRD's F80](../collection-mode/prd-collection-mode-fences.md)):** E1 now says capitals and extra spaces don't count as a difference, which is what this rule does; the rule is unchanged (F71). Peer review pending.

### F12 — The session is a named entity; device binding is released at quit (2026-09-06, round 1, R1-F4, R1-F11)

**Decision:** A capture session is an entity owned by a collection: the bound device identity, started and ended times, status (active, interrupted, ended, complete), elapsed capture time, and a persisted cursor (the current row's identity, updated on advance, jump, and insert). At most one active session per app and one interrupted session per collection; two collections may each hold an interrupted session. On resume, if the cursor row is still pending the session resumes there; otherwise at the next pending row in queue order. Quitting or crashing releases the device binding: "Resume capture" after a relaunch is a new session start against the persisted cursor, runs the full pre-flight gate including authorization, and binds whichever device is connected. An interrupted session can be ended from the collection. The device PRD §5 "current item" definition applies to the un-jumped case; this PRD records the cursor refinement as an inherited note for the device PRD.

**Why:** The inherited "first row with no durably written reading" definition breaks after a jump or reorder (fence F5), teleporting the operator on the common halt-resume path. The reference-white rationale for device binding is intra-session; across days it no longer holds, and releasing it at quit avoids immortal device-bound sessions.

**Amended 2026-09-06 (round-1 delta verification, fence F14):** "Resume capture after a relaunch is a new session start" stands, and is sharpened: the interrupted session is closed with status "interrupted — resumed by the next session" and the new session inherits its tallies and elapsed capture time. See F14.

### F13 — UJ4.1 (insert an unplanned item mid-session) stays in v1 (2026-09-06, round 1, R1-F24)

**Decision:** Mid-session insert with typed metadata remains a v1 journey. INSERT_POSITION stays an open question, with "append to the end and jump to it" recorded as the simpler alternative.

**Why:** Typing is the operator's choice, never demanded by the queue; the "Add item" control for a physically present item missing from the worklist is a shipped precedent. The cross-model product lens's concern (creeping UI on the capture surface) is recorded as input to the seam decision.

### F14 — Resume after a relaunch is a new session; the old one is closed as interrupted (2026-09-06, round-1 delta, NEW-J)

**Decision:** When the app relaunches after a quit or crash and the operator chooses "Resume capture", a new session starts against the remembered row: the full pre-flight gate runs, including authorization, and whichever device is connected is bound. The previous session is closed with status "interrupted — resumed by the next session" and never returns to active. The new session inherits the old session's tallies and elapsed capture time so the summary reads as one run. A day with two crashes produces three session records, linked. "At most one interrupted session per collection" therefore means at most one *unresumed* interrupted session.

**Why:** Reviewers found F12's "new session start" and "tallies carry forward" contradictory without a stated entity rule. The owner chose the chain of sessions over re-activating the old one; a per-session device identity stays simple and every session has exactly one instrument.

**Not a session interruption:** system sleep. Sleep mid-session is a device-PRD halt (device PRD §5: the disconnect halts, the authorization check is excluded for the in-flight session, "Resume scanning" is the way back). Only quit, crash, force-quit, and power loss make a session interrupted. This corrects the round-1 fix pass, not a new owner call.

**Clarified 2026-09-18 (agent-build amendment):** F53 makes inheritance a chain presentation rule, not a second copy of earlier capture time/outcomes in the successor’s own contribution; each linked session counts once. No session status or schema is added.

### F15 — The collection remembers the last current row; every new session opens there (2026-09-06, round-1 delta, NEW-K)

**Decision:** The remembered current row belongs to the collection, not only to an interrupted session. After a session ends early, is interrupted, or completes, the next session on that collection opens at the last remembered row, falling back to the next pending row in queue order if that row is no longer pending. Jumps and reorders made in an earlier session are honoured on day two. Selecting a row in the deferred-row review also updates the remembered row.

**Why:** UJ3 step 2 ("a fresh session opens at the first pending row") and UJ3.4 step 4 ("the next session opens at the row the operator was on") contradicted each other after the round-1 fix. A hue-sorted run that stopped at row 150 must not restart at the first skipped row.

**Clarified 2026-09-25 ([the Collection Mode PRD's F55](../collection-mode/prd-collection-mode-fences.md)):** Where the remembered row has been deleted — Collection Mode lets an interrupted session's remembered row be deleted — the next session opens at the first pending row in queue order (R3.7, F71). Peer review pending.

### F16 — Flag targets the row that just landed until the next trigger press (2026-09-06, round-1 delta, NEW-C)

**Decision:** After a row-success confirmation and before any trigger press on the new current row, "Flag row" demotes the row that just landed (Captured → Deferred, reading kept as history, per F9). Once the operator has pressed the trigger on the new row, Flag targets the current row (a pending row is deferred as "flagged: missing or damaged"; a row mid-set is deferred with its good samples kept). No timing constant; the boundary is the operator's own next action.

**Why:** The queue auto-advances on the row-success confirmation, so a reflexive Flag after "that one was wrong" would otherwise defer the next row as missing while the bad reading stayed live — the mis-attribution F6 exists to prevent.

### F17 — A quick re-scan or ad-hoc add never wakes an interrupted bulk session (2026-09-06, round-2 delta, R2-D1)

**Decision:** When a collection holds an unresumed interrupted bulk session, a re-scan or an ad-hoc capture runs as a one-row session of its own and ends itself; the interrupted session is untouched and still waits for a deliberate "Resume capture". This replaces round-2 attach rule (c) ("resuming comes first … the bulk session stays active"). The other two attach rules stand: blocked while another collection's session is active or paused; attaches to a paused bulk session on this collection for that one row. An interrupted session is not in flight, so a one-row session beside it does not break "one in-flight session per collection". A one-row session that is itself interrupted (crash mid-scan) is simply closed on relaunch: its row stays as it was, and there is no resume ceremony for it.

**Why:** Both cross-model lenses objected: a Cataloger doing a one-off scan was forced through the full bulk-session resume and left inside the live queue. The owner chose the simplest rule.

### F18 — The consecutive-failure guard counts only instrument-caused deferrals (2026-09-06, round-3 closing check)

**Decision (superseded by F48: one counter):** N_CONSEC_FLAGGED counts consecutive rows the instrument's own failed readings set aside (a row deferred after K_FAILED_ATTEMPTS, or by Skip after a failed attempt, or by a set that disagreed). Rows the operator deferred by choice — Flag as missing or damaged, Skip mid-set with no failure, Flag on a row that just landed — never count. The guard watches the instrument, not the operator's decisions. The constant's trigger clause reads "deferred by the instrument".

**Why:** Flagging five missing markers in a row must not pause the session and prompt recalibration; the guard exists to catch a systemic instrument problem.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The former §11 contributor script is now UJ3.9-2/3/4; the row map points there, with counter inputs/readback supplied by R11.6/R11.11 and session scope supplied by F58.

### F19 — Entering the deferred-row review mid-session discards the current item's partial set (2026-09-06, requirements fill, fork 1)

**Decision:** The one partial-set rule has no look-only exception: opening the review puts a different item under the instrument, so the samples taken so far on the current item are discarded and the row returns to "sample 0 of N". Closes OQ 18.

**Why:** The rule's value is that it has no exceptions; a look-only entry is a later refinement if dogfood asks for it.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** D5 / F60 ratifies the OQ 18 answer as F19 refined by F42 clarifications (3)–(5), F44 and R8.1a–k: look-through entry does not discard; live end-of-run/detour entry does, and one-row selection/settlement follows its matrix cell. This supersedes the historical “no look-only exception” wording.

### F20 — The review's surface and the session summary's form follow the seam decision (2026-09-06, requirements fill, forks 2 and 3)

**Decision:** Where the deferred-row review lives relative to the recents strip (same surface, adjacent, separate) and whether the end-of-session summary is a state or a dialog are settled together with the seam (OQ 8, ADR-0004), by the Demo Device prototype of each reading. Until then the summary is specified as a state on the collection surface so counts and items-per-hour stay readable, and the review rows stay gated on OQ 8. OQ 10 and OQ 17 are folded into OQ 8's closer.

**Why:** Both are the same surface question the seam decides; answering them first would pre-decide part of ADR-0004.

### F21 — Find matches code, name, and both alternates (2026-09-06, requirements fill, fork 4)

**Decision:** Find on the capture surface matches Swatch Code (from the start), Swatch Name (any part), and the alternate code and alternate name the same way, all under the one matching rule (F11); when a hit matched an alternate, the result says which field matched. Closes OQ 15.

**Why:** A swatch is known by more than one name; that is why the alternates exist.

### F22 — Capture owns the queue order; Collection Mode inherits the pre-session sort and drag controls (2026-09-06, requirements fill, fork 5)

**Decision:** This PRD defines what a reorder does to the queue (F5, §6). The sort and drag controls the operator uses on the collection view before a session are an inherited obligation for the Collection Mode PRD; R6.8 carries the marker. The capture surface's queue list remains this PRD's.

**Why:** Keeps ownership clean between the two PRDs.

### F23 — Guard mode: record-only in dogfood, enabled at v1; a dogfood build is not a release (2026-09-06, requirements fill, fork 6)

**Decision:** The consecutive-failure guard ships record-only during the dogfood phase (it counts and records, never pauses) so the constants can be tuned from real sessions, and ships enabled at v1 once OQ 3's data exists. A dogfood build does not count as a release for the Legend's rule that no provisional constant ships with its OQ unresolved. Closes the default half of OQ 6.

**Why:** The guard's numbers are clinical-analyser numbers until tuned; pausing dogfood sessions on untuned constants would poison the tuning data.

### F24 — Priority split: bulk critical path and version history P0; re-scan, ad-hoc capture, and reordering P1 (2026-09-06, requirements fill, fork 7)

**Decision:** Collections, import, the session, the scan loop, per-scan failure and the guard, queue navigation by find and skip, pause/end/interruption/resume, the deferred review, the Demo Device rows, and the version-history record shape (R8.13) are P0. The correction path (re-scan rows in §8), ad-hoc capture and one-row sessions (§9), and reordering (§6 reorder rows) are P1. Priority is build order within v1, not a cut line.

**Why:** Matches the vision's feature list; Data Foundation needs the record shape in the first build even though the re-scan journey that fills it comes second.

### F25 — The seam rows are P0 and the ADR-0004 prototype is first-build work (2026-09-06, requirements fill, fork 8)

**Decision:** R10.1–R10.7 stay P0, gated on OQ 8. A Demo Device prototype of each reading (A: modal takeover; B: capture as a state of the live collection) is part of the first build phase and is what closes OQ 8 and ADR-0004's gate. The research default (Reading B) is recorded as the default to confirm or overrule, not adopted.

**Why:** The first build needs the seam answered; deciding it without a prototype would forfeit the evidence the two research passes disagree on.

### F26 — A cue at the moment held samples are discarded; no confirm (2026-09-06, round 5, R5-F13)

**Decision:** When an action discards the samples taken so far on the current item (the operator's Pause, a jump, Add item, entering the review, a mid-session re-scan by find), a distinct two-sense cue fires at the moment of discard and the resulting state's copy says how many samples were dropped. No confirmation dialog: the heads-down loop stays free of prompts, and the operator always knows. R8.13's promise is bounded to readings that reached a saved set or a deferred row's record.

**Why:** Three lenses found the silent discard at odds with "corrections never destroy data" in spirit; a confirm would cost a keypress on every navigation.

### F27 — The agreement check is record-only through dogfood and prompts at v1 (2026-09-06, round 5, R5-F15)

**Decision:** Like the guard (F23), the sample-agreement check has an explicit mode: record-only (every set is accepted, its spread recorded, no prompt) through the dogfood phase, and enabled (the three-way choice of F10) at v1 once OQ 3's data has tuned SAMPLE_TOLERANCE. A dogfood build is not a release for the no-unresolved-constant rule.

**Why:** SAMPLE_TOLERANCE is a placeholder with no evidence behind it; prompting on it during dogfood would shape the data meant to tune it and break the heads-down path.

### F28 — The agreement check uses fixed D50/2°, recorded on the reading; the display default is D50/2° (2026-09-06, round 5, R5-F5)

**Decision:** The agreement check always computes ΔE2000 under D50/2° regardless of the collection's display illuminant and observer, and that basis is recorded on the reading with the spread. Display defaults stay display-only (F2). The collection's display defaults arrive pre-filled at D50/2°, as F2 named and the row had dropped.

**Why:** An acquisition gate must not key off a viewing preference; changing display defaults would otherwise change future capture outcomes and make tuning data incomparable.

**Clarified 2026-09-18 (agent-build amendment):** F52 keeps agreement at D50/2° while display derivations follow the collection reference under Data Foundation R3.1–R3.5. A sample’s comparison value comes from that sample, the mean’s comparison value from the mean; display edits never alter the verdict.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** D1 / F56 ratifies fixed-reference agreement separately from collection-reference spectral display derivation; R1.5 makes reference parameterisation explicit while the offered pair list stays OQ 21.

### F29 — A lost-unflushed-writes stand-in makes the power-loss promise assertable (2026-09-06, round 5, R5-F8)

**Decision:** This PRD adds an obligation on the simulated layer (implemented by Data Foundation's store): a test can induce the loss of everything not durably flushed at an arbitrary point, and assert that every row the operator was told landed is present afterwards; drive detachment is the same stand-in. The row-success confirmation's cost is floored by the durable-commit time on the user's volume, so ROW_CONFIRM_BUDGET is measured on real volume classes, not only on the Demo Device.

**Why:** A force-quit test passes on a build that flushes lazily; without a stand-in the promise in R4.13 is unverifiable in CI.

### F30 — Session completion is measured per collection over session chains (2026-09-06, round 5, R5-F14)

**Decision:** M3 becomes the share of collections fully adjudicated plus days-to-adjudication; a resumed chain counts once. Session endings are split into "ended deliberately" and "abandoned mid-queue after a failure", and the second is its own metric. M2 and M5 likewise count over chains, with a re-scan attributed to the session it occurred in against a cumulative captured-row denominator.

**Why:** The metric as written scored the two-sitting behaviour §7 is built for, and any crash chain, as failure.

**Clarified 2026-09-18 (agent-build amendment):** F53 disambiguates M2’s denominator: sum own capture intervals once per linked session, never cumulative resume displays. The metric’s population, target, exclusions and collection-level completion rule remain unchanged.

### F31 — The review offers "Leave all set aside" with one optional note (2026-09-06, round 5, R5-F39)

**Decision:** The deferred-row review offers a single action that marks every remaining set-aside row as deliberately left, recording one note for all; per-row "Leave it set aside" with its own note remains. Session completion after "Flag remaining as missing" is one keypress.

**Why:** A hundred rows flagged missing must not need a hundred decisions.

### F32 — The trigger lockout lasts until the in-flight reading returns or fails (2026-09-06, round 5, R5-F3)

**Decision:** A trigger press is rejected, with the rejection cue, until the in-flight measurement completes or fails; OQ 4 narrows to whether any additional dead time follows. A measurement already in flight when any queue action fires belongs to the row that was current at its accepted trigger; if that row no longer accepts samples when the reading arrives, the reading is discarded and recorded as an attempt in that row's history, never applied to another row. The simulated layer gains a per-measurement delay/hang injection so this is assertable, and its measurement record carries the row current at the accepted trigger and the row the reading was saved to.

**Why:** A fixed dead time shorter than the scan cycle would accept a second press mid-measurement; an in-flight reading with no owner is the mis-attribution F6 and F16 exist to prevent.

### F33 — The average is taken across the spectral curves (2026-09-06, round 5, R5-F4)

**Decision:** The mean of a set is the average of the samples' reflectance curves; colour values, including the ones the agreement check compares, are derived from that mean under the fixed reference (F28). The basis and a derivation version are recorded on the reading so the average can be recomputed. Individual readings are never discarded in favour of the average.

**Why:** Two builds would otherwise give different agreement verdicts and different canonical averages; the spectral mean matches raw-payload-as-canonical.

**Clarified 2026-09-18 (agent-build amendment):** F52 distinguishes the spectral mean from its derivations: the canonical value is the stored mean with metadata under Data Foundation F10/F25, not an archived raw payload. Derive each sample and the mean separately at D50/2° for sample-to-mean agreement; spectral display values instead follow the collection reference. R4.24’s non-spectral basis and OQ 3’s provisional statistic/tolerance remain unchanged.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** D1 / F56 ratifies the stored-mean/display split and quotes the superseded R4.12 sentence; spectral averaging still uses curves and no saved sample is replaced by its mean.

### F34 — Each collection carries a chosen scan mode, default M1 (2026-09-06, round-5 fix pass, fork 2)

**Decision:** A collection carries a chosen scan mode (M0, M1, or M2 as the instrument's firmware offers), default M1 on Spectro 2, set at creation beside samples-per-row and editable between sessions. The agreement check runs on that mode and the derived colour values shown by default come from it; every recorded mode is kept with the reading. Whether one measurement returns every supported mode, or the app must choose, stays OQ 1 (per SDK docs; confirm on hardware).

**Why:** The round-5 fix pass introduced "the collection's chosen scan mode" without a home; F2 covered only samples-per-row and display defaults.

### F35 — The seam prototype's scripted protocol runs with the owner only (2026-09-06, round-5 fix pass, fork 5)

**Decision:** PROTOTYPE_PARTICIPANTS = 1: the owner runs the scripted task on both readings of the seam. The tie-break and observables in R10.7 stand; the count is the owner's, not a placeholder.

**Why:** Fastest path to closing OQ 8; outside participants are hard to recruit for an unreleased tool.

### F36 — Without the spectral entitlement, capture proceeds on the colour-value mean (2026-09-07, round 6, R6-F2)

**Decision:** When the license lacks the spectral-data entitlement, capture still runs: the set's mean is taken across the instrument's colour values under the fixed D50/2° reference (F28), that basis is recorded on the reading, and the reading is marked non-spectral. With the entitlement present the spectral mean of F33 applies. A collection may hold both kinds; the mark says which.

**Why:** The locked device PRD lets a valid license without spectral data reach capture; a Cataloger with a basic license must still be able to digitize a collection.

### F37 — The guard counts consecutive rows the instrument failed on, not consecutive presses (2026-09-07, round 6, R6-F6)

**Decision (superseded by F48: one counter):** N_CONSEC_HARD counts consecutive rows that each ended in an instrument-caused deferral (auto-deferred after K_FAILED_ATTEMPTS, or skipped after a failed attempt); repeated failures on one swatch are that swatch's problem and auto-defer it without pausing the session. N_CONSEC_FLAGGED keeps its meaning (F18) and the two counters may merge if tuning shows them redundant (OQ 3). The N_CONSEC_HARD < K_FAILED_ATTEMPTS invariant is withdrawn.

**Why:** Counting presses meant two light-leaks on one awkward swatch paused a heads-down run before the row could auto-defer.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The former §11 contributor script is now UJ3.9-2/3/4; the row map points there, with counter inputs/readback supplied by R11.6/R11.11 and session scope supplied by F58.

### F38 — The seam tie-break is symmetric and repeated (2026-09-07, round 6, R6-F7)

**Decision:** The owner (F35) runs the same scripted task on each reading PROTOTYPE_RUNS times (candidate 3, OQ 8), alternating order; the reading with fewer mode slips across all runs wins, and a tie goes to fewer steps-to-the-just-captured-row. No single slip decides ADR-0004. The pre-commitment stands.

**Why:** The zero-tolerance rule applied only to Reading B and would have decided the document's costliest one-way door on one observation.

### F31 — clarification (2026-09-07, round 6, R6-F4)

**Recorded by the orchestrator as the plain consequence of F31, flagged for the owner:** a row the operator deliberately left set aside (singly or with "Leave them all set aside") is settled. Routing and completion treat settled rows as adjudicated: a collection whose set-aside rows are all settled is finished (E2's finished variant, "Every swatch here is scanned or set aside for good"), and starting capture on it does not reopen the review. A settled row can still be re-scanned from the collection or the set-aside list by choice.

### F6 — amendment (2026-09-07, round 7, R7-F5)

**Recorded by the orchestrator as the consequence of F37, flagged for the owner:** K_FAILED_ATTEMPTS counts failed attempts on one row across any accepted samples that fall between them ("consecutive" in F6's original wording is withdrawn); an accepted sample neither resets nor counts. The guard's counters (F37) count rows, so a row with interleaved failures contributes at most one to them.

### F39 — The set-aside review is offered while any set-aside row exists (2026-09-07, round 8, R8-F2)

**Decision:** "Review the set-aside swatches" is offered whenever the collection holds any set-aside row, settled or not, and is not offered when none is. The end-early summary (R7.5, E23) uses the same condition. "Unsettled" governs only completion and automatic entry: the queue running out or a session starting on a collection with only settled set-aside rows completes or shows the finished variant rather than opening the review (R8.1 routes 1 and 3, R8.6, R3.9).

**Why:** F31 as clarified promises that a row the operator left for good can still be re-scanned from the set-aside list. An offer gated on unsettled rows would leave no door into that list once every row was settled, stranding the promise in R3.9, R8.5, R8.15, and E33.

### F40 — N_CONSEC_HARD has a floor of 2 (2026-09-07, round 8, R8-F3)

**Decision:** Whatever OQ 3 tunes, N_CONSEC_HARD is never below 2. Stated once in R5.9 and in OQ 3; [§11](prd-capture-mode.md#11-demo-device-and-verifiability)'s preamble script cites the floor rather than claiming that no tuning can invalidate its interleaved-failures step.

**Why:** A guard that pauses on a single row's auto-deferral is not watching for a run of instrument failures; it would also make the auto-defer-without-pause path of R5.9 unreachable and falsify that step.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The contributor walk now lives in UJ3.9-2/3/4, not the former §11 preamble script; UJ3.9-3 explicitly cites R5.9/F40’s floor of 2 for its one-deferral/no-pause assertion. The original Decision’s script reference is historical.

### F41 — Cancelling a mid-session "Add a swatch" keeps the partial set (2026-09-07, round 8, R8-F5)

**Decision:** Any offer the operator cancels leaves the samples taken so far in place: cancelling the mid-session re-scan offer (R6.3, E28) and cancelling "Add a swatch" (R9.10, E32) both return the operator to the row they were on with its samples intact. Only an add the operator sees through, or a confirmed re-scan, discards them, with the discard cue and E42's line.

**Why:** Neither cancel puts a different item under the instrument, which is the one reason R7.1 gives for a discard. One rule is easier to hold than two that differ by which dialog was open.

### F42 — Opening the set-aside list from the collection is a browse; the leave actions are offered only on unsettled rows (2026-09-07, round 9, R9-F2)

**Decision:** The set-aside list shows every set-aside row, and where a row was settled it shows the decision and its note. "Leave it set aside" and "Leave them all set aside" are offered only on rows not yet settled. Choosing "Review the set-aside swatches" from the collection surface opens the list as a browse, not a session: no pre-flight gate runs and no session starts until the operator scans a row from it, which runs as a one-row session (R3.11) with the gate. A session that opens into the review on its own (R3.9) is unchanged.

**Why:** F39 keeps the door open on a finished collection so a row left for good can still be re-scanned from the list; that door must not offer decisions about rows already decided, and looking at the list must not cost a session.

### F43 — A state shown on the collection surface never hides that surface's entry points; E24 says set-aside rows stay reachable (2026-09-07, round 10, R10-F6)

**Decision:** The completion summary (E24) gains one sentence saying the rows left set aside are still there, still marked, and can be scanned again any time; it carries no review action of its own. The document states once that a state rendered on the collection surface never hides that surface's entry points, so the door fence F39 puts on the collection surface is there while E24 shows.

**Why:** The reversal is said everywhere else (E2, E23, E27) and E24 is where a Cataloger most plausibly reads "for good" as final; a second copy of the offer inside E24 would give the same door two homes.

### F44 — Leaving a review entered with rows still pending returns to the queue (2026-09-07, round 13, R13-F3)

**Decision:** A set-aside review entered while rows are still pending is a detour: leaving it returns to the queue at the remembered row and the session goes on. "Leaving the review before every row is captured or left ends the session early" (R8.6, UJ3.3) applies only to the end-of-queue review — one entered with the queue exhausted, or taken from the end-early summary's "now".

**Why:** Under the live-collection reading the review can be reached mid-run from the collection surface; ending the session because the operator glanced at the set-aside rows would cost the heads-down loop a resume for nothing.

### F45 — Requirement rows are at most two sentences, and concise over prose (2026-09-07, round 15, owner)

**Decision:** Every §7 requirement row is at most two sentences, and the whole table gets shorter, not longer. Each row states one rule plainly; a second sentence is allowed only where the observable a test reads back is not obvious from the rule. Rationale, precedent, fence citations, and restatements of other rows' rules leave the rows — fences to the Traceability paragraph, research to the briefs. A row is split into new rows only where it carries rules that genuinely differ and a builder needs each on its own; nuance that can be dropped is dropped, and the row count must not grow beyond what those splits strictly require. The set-aside seam (R8.1, R8.6, R8.15) becomes one compact state-by-exit table rather than prose. The §12 copy table and the §9 metrics are exempt. Applied as one compaction pass after the round-15 fix, then verified by a full round over every row with the before-and-after diff in hand.

**Why:** The PRD is read by agents building plans, not by humans. Long prose rows carrying several rules were restated in sibling rows and diverged every round; ambiguity is reduced by saying less, precisely, not by saying more. Compaction is not licence to expand the requirements.

### F46 — The PRD is restructured for agent readers: journeys and copy move to companion files; trims and row cuts apply; buildability gaps go to the engineering plan (2026-09-07, round 16, owner)

**Decision:** (1) The user journeys and four of the five diagrams move verbatim to `prd-capture-mode-journeys.md`, with only UJ3 kept inline as a short numbered list; the §12 copy table moves verbatim to `prd-capture-mode-copy.md`, its two contract paragraphs (Labels, Placeholders) staying in the PRD; the row-state diagram, the Surfaces table, and every requirement row stay. (2) Each Open Question's Details cell shrinks to decision, interim rule, closer, and rows; the inherited-obligations paragraph becomes a three-column table (target PRD, obligation, rows); the fence-to-row map moves to this file; the copied use-case tables and the battery note go. (3) The plan reviewer's row cut list applies: rows that duplicate another are removed (their IDs retired, never reused), pure hand-off rows move into the obligations table, R4.25 merges back into R4.21, restated definitions go, and R11.9 and R11.15 become a preamble script and a two-column table; every remaining rationale clause a lens named is cut. (4) The buildability gaps the plan reviewer raised — the five constants at "candidate TBD", the four P0 rows deferring to an open question without an interim rule, the phase-0 predecessors, the hardware spike's scope, the dogfood entry point, and §10's build order — are left for the engineering plan, recorded in the PRD as one short hand-off list, not answered here.

**Why:** The document is read by agents building plans. At 33k words with 54% outside the rows it was twice what a builder needs; the moves lose no rule, and the E-ID contract keeps copy and rows in sync.

**Clarified 2026-09-18 (agent-build amendment):** F51 replaces duplicated narrative and diagrams with linked acceptance/transition tables while preserving all UJ anchors and requirement IDs. F54 reconciles the queued storage dependency with the existing common-to-both-readings persistence promises; it chooses no navigation model or schema.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** D8 / F63 ratifies retirement of Background, diagrams, persona headings, inline UJ3 and narrative journeys in favour of build/transition/constants/dependency/acceptance tables; D4 / F59 ratifies the queued storage scope without deciding the navigation fork.

### F47 — The first build phases its offers; fence F24 stands (2026-09-07, round 18, priority pass)

**Decision:** A P0 row's state that offers an action whose rows are P1 — "Re-scan" (R8.7–R8.10, R8.12), "Add a swatch" (R9.1–R9.11), mid-session reorder (R6.8, R6.11) — is shown in the first build without that action; the offer arrives with the P1 rows. R11.15's surface lists and R7.19's entry points are asserted per phase. R10.7's reorder observable is recorded once reordering lands; R10.8's tie-break (mode slips, then steps to the just-captured row) is unaffected, so the seam prototype still closes OQ 8 in the first build. M5 is measured from the P1 build onward.

**Why:** Six lenses found the P0 set offering doors with nothing behind them; phasing the offers keeps the owner-confirmed P0/P1 split (F24) and costs one Legend sentence rather than twenty rows.

**Clarified 2026-09-18 (agent-build amendment):** R11.12 was added in rounds 21–22. F55 names state, action and body-variant phase marks separately: E18/E42 re-scan are body variants; their P1 actions are withheld with them; the stable state IDs remain available for P0 variants.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The review fixes extend the phase marks to the Collection surface’s add/re-scan entry points and enumerate the phase-dependent R11.15b offers; E32’s retained-sample sentence is observable only when nonzero and once its P1 state lands.

### F48 — One guard counter (2026-09-07, round 18, R18-F2)

**Decision:** The consecutive-failure guard has one counter, N_CONSEC_HARD (candidate 2, floor 2 — OQ 3), counting consecutive rows set aside by any of these routes (gloss amended round 22 to match R5.9): auto-deferred after K_FAILED_ATTEMPTS, "Skip" after a failed attempt, or a disagreeing set the operator set aside. N_CONSEC_FLAGGED is retired; F18, F37, and F40 read as one counter; OQ 3 tunes one number.

**Why:** The two counters had identical event sets — a disagreeing set is a failed attempt and its only set-aside route is a Skip after it — so the second could never fire first and no test could tell it from its absence. OQ 3 already said they might merge.

### F36 — clarification (2026-09-07, round 7, R7-F2)

**Recorded by the orchestrator as the consequence of F36, flagged for the owner:** the non-spectral capture path is handed to the device PRD as an inherited note — its "License missing spectral data" state becomes a capability notice with a forward action (capture continues, readings marked non-spectral, colour shown under D50/2°) and its §2 "core payload" wording is softened — and this PRD adds a capture-surface indicator while a session runs non-spectral, with the mark's surfacing in Collection Mode handed to that PRD.

### F38 — clarification (2026-09-07, round 7, R7-F20)

**Recorded by the orchestrator, flagged for the owner:** PROTOTYPE_RUNS = 3 is the owner's fixed number, like PROTOTYPE_PARTICIPANTS (F35), not a provisional constant closed by OQ 8 — the prototype cannot both consume and close it.

### F40 — clarification (2026-09-07, round 9, R9-T1)

**Owner decision, on the orchestrator's question (superseded by F48: one counter):** the floor of 2 is a property of the guard, not of one counter. One auto-deferred row counts toward both N_CONSEC_HARD and N_CONSEC_FLAGGED, so no guard counter is ever below 2, whatever OQ 3 tunes. R5.9, OQ 3, and [§11](prd-capture-mode.md#11-demo-device-and-verifiability)'s preamble script state it that way.

### F42 — clarification (2026-09-07, round 10, R10-F1, R10-F2)

**Owner decision, on the orchestrator's questions:** (1) A scan from the browse-opened set-aside list is a re-scan by choice and never moves the collection's remembered row (R3.11 holds); the review-selected update of R3.6 and R8.3 applies only to a row selected in a review entered inside a session. (2) Where the collection's bulk session is paused, a scan from the browse-opened list is a row inside that session (R9.6), mirroring R8.7; with no session open it is a one-row session. The browse itself has no partial set to discard.

### F42 — clarification (3) (2026-09-07, round 11, R11-F1)

**Recorded by the orchestrator as the plain consequence of F19, F42, and UJ3.3/UJ3.4, flagged for the owner:** browse versus in-session review is decided by whether a session is capturing on the collection, not by which surface the offer was taken from. With no session open, with an unresumed interrupted session (a one-row session beside it, F17), or with the bulk session paused (its partial set already let go at Pause, R7.3), the list opens as a browse: no gate, no session of its own, no change to the remembered row, nothing to discard. While the bulk session is capturing — whether the offer is taken from the collection surface under Reading B or from the end-early summary (E23, "now") — it opens the in-session review of UJ3.3: the partial set is discarded with the cue and the header line (F19), a selected row becomes the remembered row marked review-selected (R3.6, R8.3), and the session goes on to complete (R8.6) or end early (R7.5).

### F42 — clarification (4) (2026-09-07, round 12, R12-F1)

**Recorded by the orchestrator, flagged for the owner:** the discriminator in clarification (3) is a *live bulk session* on the collection — a bulk session that is active and neither paused nor interrupted, its open set-aside review included — and never the capture-time accounting of R3.1, which excludes time in the set-aside list from elapsed capture time for a different reason. A one-row session that is itself under way (an ad-hoc add, a re-scan, or a scan started from the look-through list) is not a live bulk session: with one under way the list is still a look-through, the remembered row does not move, and selecting another row ends or abandons that one-row session (R3.11) with its own partial set let go under R7.1. The term is defined once, in the Vocabulary, and R3.6, R3.11, R7.1, R8.1, R8.3 use it.

### F31 — clarification (2) (2026-09-07, round 13, R13-F1)

**Recorded by the orchestrator as the plain consequence of F31 and R7.11, flagged for the owner:** an unresumed interrupted bulk session on a collection that has nothing pending and no set-aside row unsettled is closed as complete whenever that becomes true — on relaunch, as R7.11 already says, or at the moment a look-through decision settles the last row — and its "Resume capture" offer is withdrawn, so the collection reads finished with no stale session beside it.

### F42 — clarification (5) (2026-09-07, round 13, R13-F2)

**Recorded by the orchestrator, flagged for the owner:** a bulk session held by the guard's pause (R5.11) or by a device halt is not a live bulk session, and the set-aside list opens to look through under both. A pause lifted for a single row (R9.6) is still a pause for this purpose: whether a live bulk session is on the collection is decided when the list opens and holds until it closes, so a scan started from the look-through list never turns the list into the in-session review part-way.

### F44 — clarification (2026-09-07, round 14, R14-F1, R14-F2)

**Recorded by the orchestrator as the plain consequence of F44's own words, flagged for the owner:** (1) the end-early summary's "now" is the end-of-run review whatever is still pending, because the operator has already asked to stop; F44's detour rule covers only a review the operator opened from the collection surface while the bulk session was still capturing. (2) A detour review moves nothing: it does not update the collection's remembered row or mark a row review-selected — those belong to the end-of-queue review (R3.6, R8.3, R3.8) — so leaving it returns the operator to the row they were on when they entered, as UJ3.3 promises.

### F44 — clarification (2) (2026-09-07, round 15, R15-F2)

**Recorded by the orchestrator as the plain consequence of F44 and F15, flagged for the owner:** the end-of-run review has three ways in — the queue exhausted, the end-early summary's "now", and a resume that opens into the review at a review-selected row (R3.8) with the queue already exhausted. A resume that opens into the review at a review-selected row while rows are still pending is the detour: the operator pressed "Resume capture" rather than asking to stop, so leaving that review returns them to the queue at the row they were on and the session goes on.

### F31 — clarification (3) (2026-09-07, round 15, R15-F5)

**Recorded by the orchestrator as the plain consequence of F19 and F31, flagged for the owner:** "Leave them all set aside" settles every set-aside row still outstanding, the one under the instrument included. Where that row holds a part-finished set — a review-selected row in the end-of-run or detour review, or the row of a one-row session started from the look-through list — those samples are let go under the one partial-set rule, with the discard cue and E42's set-aside line, and the one-row session ends. R7.1 owns that discard; R8.15 cites it.

### F49 — Inventory import becomes its own PRD; every PRD lives in a feature directory (2026-09-08, post-lock)

**Decision:** §2 (R2.1–R2.14), the thirteen copy states only §2 cites (E4–E14, E38, E40), journeys UJ 2, UJ 2.1 and UJ 2.2, metrics M7 and M8, open questions 12 and 13 (M8 and OQ 13 stay — clarification (1)), fences F4 and F11, and surface row R11.15h leave this PRD for `prd-inventory-import.md`, which takes the same three-file shape as this one (PRD, `-journeys.md`, `-copy.md`) plus its own `-fences.md` and `-oq-results.md`. Every PRD lives under a feature directory: `docs/product/capture-mode/`, `docs/product/import/`, `docs/product/device-management/`; `vision.md` and `README.md` stay at `docs/product/`. Retired here, never reused: R2.1–R2.14, R11.15h, E4–E14, E38, E40, M7 (listed in the Legend as F46's retired IDs are); the import PRD numbers its own rows from R1.1 and keeps the E numbers it inherits. Citations of a moved row from this PRD become links into the import PRD, and the Inherited-obligations table gains an "Inventory import" line. F4 and F11 are copied into the import fence file with provenance. No rule changes; every moved row keeps its 🤝 status with the note "moved under F49"; one verification round (staff, interface, test) over both documents, then both re-lock.

**Why:** Import is small and self-contained (14 rows, ~1,100 words, no copy state shared with capture), the owner wants every PRD in the same three-file shape, and per-feature directories keep each PRD's companions together as the set of PRDs grows.

**Clarification (1), 2026-09-08:** R2.7, the one matching rule for Swatch Codes and collection names, moves to the import PRD (owner's call over the recommendation to keep it in capture); capture's R1.2 and R9.2 cite the import PRD for it and the Inherited-obligations table names it. M8 (import to first captured row) stays in capture, citing the import PRD's commit row as its start point. OQ 13 stays in capture; the import PRD's IMPORT_BUDGET is closed by it. The split pass is recorded in the [review log's Round 25](../../agent-reviews/2026-09-06-prd-capture-mode-peer-reviews.md#round-25--f49-split-verification-2026-09-08).

### F50 — Mirror the Device Management amendment (2026-09-18)

**Decision:** [Device F12](../device-management/prd-device-management-fences.md#f12--carry-captures-device-obligations-2026-09-18), approved with the Device audit recommendations, carries this PRD's settled OQ 16 notes. R11.3 and the obligation table now name Device R6.27's existing P0 latency; the §5 obligation specifies process-interruption resume as a new session while halt recovery continues the current session, and records Device R5.18's P0 priority. OQ 16 is answered with results; no hardware gate or new Capture behavior is decided. Peer review of the amendment remains pending.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/19#issuecomment-5734032720)):** Device F16 defines Device E33 confirmation followed by Capture E23's halted-session summary (including held-reading text, without Keep scanning); F24 leaves OQ 16 open pending Device re-lock. Under D11 / Device F25, F50 was moved under Fences after F49 today and added to the map; historical decision text is retained as history, not a current closure claim.

**Clarified 2026-09-18 ([round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/19#issuecomment-5734782540)):** R7.14 now identifies the remembered row including jumps (R3.6/R6.2), matching Device R5.8; R7.5 and the obligation table record F28’s Quit exception (no summary or next-launch Resume). Device F29 mirrors the per-scan drift route under F7/F8’s dated clarifications; status explicitly says peer review pending, and the dropped-sample placeholder’s pre-action case refers only to E23’s ordinary variant. The earlier phase-predecessor correction “Data Foundation is locked; Collection Mode remains unwritten” is also recorded here.

**Clarified 2026-09-18 ([round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/19#issuecomment-5735769586)):** Device F31 ratifies E45 and aligns the drift failed-attempt and guard rules in R5.4/R5.9/R5.10 and UJ3.1, including the flowchart. R5.4/R5.9/R5.10 join this fence’s map; OQ 16 Feeds includes the amended rows pending Device re-lock, and the status/index name Device F16/F24/F28/F29/F31; no counter-policy question remains for OQ 3.

**Clarified 2026-09-18 ([final review](https://github.com/vinnyp/spectro-capture/pull/19#pullrequestreview-5252472266)):** peer review closed 2026-09-18 (PR #19); re-locked on merge. PR #19’s merge supplies Device’s re-lock under D10/F24, closing Capture OQ 16 as answered with its results headed “Answered on Device re-lock (PR #19)”; this supersedes the earlier pending-review and pending-re-lock statements in this fence. No hardware verification or implementation is claimed.

### F51 — Agent build contract and acceptance tables (2026-09-18)

**Authority:** The owner approved the eight Capture audit recommendations with “proceed” on 2026-09-18, following PR #19’s merge; peer review pending.

**Decision:** Replace repeated background, persona headings and narrative journeys/diagrams with ownership, a row-transition index and Given/When/Assert cases; repair the missing ID separator in R8.1a–k without changing its cells. Retain all current requirement/copy/metric IDs, priorities, statuses, retired IDs and UJ anchors; existing requirement rows remain the source of behavior, and historical fence text is preserved with dated clarifications.

**Carried by:** Build contract, Vocabulary, R8.1a–k structure, journeys, product index; F46 clarification; F55 consistency checks. No implementation is claimed.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The initial “proceed” authority approved the audit work; the individual WHAT choices are now ratified by D1–D10 in F56–F65, with structural retirement specifically D8 / F63. These decisions supersede any inference of separate authority from the earlier blanket line.

**Closed 2026-09-18 ([final review](https://github.com/vinnyp/spectro-capture/pull/20#pullrequestreview-5254286327)):** For F51–F69, peer review closed 2026-09-18 (PR #20); re-locked on merge. This single closure supersedes “peer review pending” in all nineteen Authority lines; those lines remain as history.

### F52 — Separate sample agreement, canonical mean and display derivation (2026-09-18)

**Authority:** Owner approval of audit recommendation 5 (“proceed”, 2026-09-18); peer review pending.

**Decision:** Use Data Foundation’s measurement tiers: an acquisition is a sample, a saved reading contains its N samples, and the current stored mean with conditions/device/basis/version is canonical; raw payloads are archived separately and display values are derived. For spectral agreement, compare each sample’s value to the set mean’s value, both derived at fixed D50/2° in the chosen scan mode; spectral display derivations follow collection reference preferences rather than forcing all visible values to D50/2°. Retain every saved sample and the mean before success; R4.24 still governs non-spectral capture and Data Foundation R3.5 forbids deriving a new reference from a non-spectral reading.

**Carried by:** Vocabulary; R4.12 with R1.5/R4.9/R4.24; UJ1-e/f and UJ3-b/i; Capture→DF/DF←Capture obligations; dated F28/F33 and DF F10 clarifications. This does not settle hardware modes/reference coverage, OQ 3’s candidate statistic/tolerance, or choose a derivation library.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The initial “proceed” authority is superseded for the individual WHAT choice by D1 / F56, which explicitly ratifies the agreement/display split and quotes the former R4.12 wording.

### F53 — Count each session contribution once in a resumed chain (2026-09-18)

**Authority:** Owner approval of audit recommendation 6 (“proceed”, 2026-09-18); peer review pending.

**Decision:** Resume inherits the chain’s cumulative display, not a second accounting contribution for its predecessors’ time or outcomes. Each session’s own capture intervals/outcomes retain their session attribution; chain summaries and M2 count each contribution once. Three sessions with own elapsed times 10, 5 and 7 minutes display cumulative 10, 15 and 22 minutes, and total 22, never 47; the same rule prevents duplicating inherited tallies. R3.1’s exclusions, R3.2’s status set and F30’s metric definitions remain in force; storage representation stays with ADR-0003.

**Carried by:** R7.18, M2, UJ3.5-g/h; R11.11 readback; Capture/DF obligation mirrors; dated F14/F30 and DF F49 clarifications.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The initial “proceed” authority is superseded for the individual WHAT choice by D2 / F57: R7.15/E24 use cumulative chain figures, and R11.11 distinguishes them from each session’s own figures.

**Clarified 2026-09-18 ([round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736942308)):** D11 / F66 limits cumulative summary accounting to elapsed time and the rate derived from it; captured/deferred/pending tallies are the collection’s state at the summary, never sums of per-session outcomes. The historical cumulative-tallies wording is superseded; own-session evidence remains separately readable.

### F54 — Separate storage obligations from the navigation choice (2026-09-18)

**Authority:** Owner approval of audit recommendation 7 (“proceed”, 2026-09-18); peer review pending.

**Decision:** Session records, queue order, remembered row and deferred-row records are persistence requirements common to both Capture navigation readings and belong in ADR-0003’s queued scope; they do not wait for A/B selection. ADR-0004 and OQ 8 still require both prototypes and the owner’s navigation/placement decision; no ADR becomes Accepted here. Remove Device re-lock as an outstanding predecessor because PR #19 closed it, and consolidate constants/interims/closure gates without inventing candidate values or closing hardware/dogfood questions.

**Carried by:** Legend constants/dependency tables; §10 preamble; ADR decision queue and product README; OQ 22 interim mirror; OQ 3’s explicit one-row-counter lifecycle gap. R10.1/R10.3/R10.4 common guarantees remain applicable while OQ 8 is open.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The initial “proceed” authority is superseded for individual WHAT choices by D4 / F59 (queued storage scope), D6 / F61 (latency interim) and D9 / F64 (file-count restatement); D3 / F58 replaces the previously open one-row guard gap with a session-scoped interim.

### F55 — State-specific oracles and phase/copy consistency (2026-09-18)

**Authority:** Owner approval of audit recommendations 3, 4 and 8 (“proceed”, 2026-09-18); peer review pending.

**Decision:** Replace the contributor walk’s global unchanged-count claim with operation-specific deltas and declared fixtures/settings; cover late readings, durable-save interruptions, mixed guard routes, resets and same-session queue→review continuity. The ad-hoc journey must distinguish a standalone one-row session from an insertion into an existing bulk session. Bring Surfaces/copy phase marks, drift cause enumeration, simulated spread controls, F47 provenance and OQ 18’s answer into line with the existing rows; a reorder changes positions, not queue length. Make the cross-PRD label check standing review work; do not close first-build test tasks merely because scenarios now specify them.

**Carried by:** R4.15/R8.2/R11.8, §11 preamble, UJ3.1/UJ3.5/UJ3.9/UJ4/UJ4.1; Surfaces, copy header, §12 standing check, OQ 18 results; F47 clarification/map; Device spread-control obligation mirror; post-lock list. Separate one-row guard lifetime remains open in OQ 3; no implicit reset/carry rule is introduced.

**Clarified 2026-09-18 ([owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147)):** The initial “proceed” authority is superseded for individual WHAT choices by D5 / F60, D7 / F62, D8 / F63 and D10 / F65; D3 / F58 resolves the separate-one-row guard gap. Direct review fixes declare/read counters and row evidence in R11.6/R11.11, observe cue channels in R11.7, make R8.15 confirmation dismissible, enumerate R11.15b, and add the E32 conditional line to R11.12; UJ3-a/k, UJ3.1-h/l, UJ3.3-d/e, UJ3.5-g/i, UJ3.6-e, UJ3.9-3/4, UJ4-g and UJ4.1-a carry the corresponding oracles without claiming implementation.

**Clarified 2026-09-18 ([round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736942308)):** Round-2 direct fixes add T6’s P0 repeated-gate test, a measuring-build fixture for UJ3-a’s M11 assertion, all-closed-cue channel assertions in UJ3-k, concrete single-session values in UJ3.4-c, E28/E41 in the queue/find surface lists, and restored row links; §12 and provenance cells name F56/F62/F65 as ratifiers.

**Clarified 2026-09-18 ([round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5738693056)):** Round-3 oracle fixes limit two-channel assertions to cues whose behavior rows promise two senses and require rejection on at least one non-visual channel (R4.3), superseding the earlier all-cues wording. UJ3.5-g reads 22 minutes at the summary and derives 10/15 as running sums; UJ3.5-g2 reads 4/0/2 from the collection surface/R11.11 and asserts only the missing zero-count set-aside sentence on E23; UJ1-e names the declared reference-pair set.

### F56 — Separate agreement reference from display derivation (2026-09-18)

**Authority:** D1 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** F52 is ratified: sample-to-mean agreement uses fixed D50/2° in the chosen scan mode; spectral display values follow the collection’s selected reference under R1.5 and Data Foundation R3.1–R3.5. This supersedes locked R4.12’s sentence “every colour value the operator sees — including the ones the agreement check compares — is worked out from that mean under R4.9's fixed reference”. R1.5 requires reference-parameterised derivation even while OQ 21 offers one pair; the test uses a declared capability fixture and does not claim live capability evidence.

**Carried by:** R1.5, R4.9, R4.12, R4.24, OQ 3 basis wording, UJ1-e, UJ3-b; Capture/DF obligation mirrors; dated F28/F33/F52 and DF F10 clarifications.

**Clarified 2026-09-18 ([round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736942308)):** D12 / F67 supplies the formerly unnamed capability fixture as an explicit offered illuminant/observer reference-pair set in Capture R11.6 and Device R6.9, mirrored in both simulated-layer obligations; UJ1-e cites those carriers and does not claim live capability.

### F57 — Show cumulative chain figures and expose own-session contributions (2026-09-18)

**Authority:** D2 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** F53 is ratified: each linked session contributes its own capture intervals and outcomes once, and its successor presents cumulative chain figures. R7.15/E24’s completion summary uses the cumulative elapsed capture time and corresponding M2 rate; R11.11 separately exposes own and cumulative figures, and R11.12 distinguishes a single-session summary (own equals chain) from a resumed-chain summary. Own times 10/5/7 minutes total 22, never 47; UJ3.5-g identifies the surface behind every number.

**Carried by:** R7.15, R7.18, E24, R11.11, M2, UJ3.5-g; Capture/DF obligations; dated F53 and DF F49 clarifications.

**Clarified 2026-09-18 ([round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736942308)):** D11 / F66 supersedes the historical tally/discriminator interpretation: R7.15/E24 and R7.5/E23 use collection-state tallies, while elapsed time/rate use the chain basis. The single-session/resumed-chain discriminator belongs to R11.11’s numeric readback, not R11.12’s copy variants; UJ3.5-g/g2 distinguishes both bases and the defer-then-capture case.

**Clarified 2026-09-18 ([round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5738693056)):** D14 / F69 specifies the rate numerator as only rows captured by this chain over its cumulative elapsed capture time; the collection’s displayed captured count is deliberately different when earlier ended sessions contributed captures. The current Carried-by list drops R11.12 because the accounting basis is read through R11.11, not a copy variant.

### F58 — Keep the guard counter within its session (2026-09-18)

**Authority:** D3 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** N_CONSEC_HARD’s counter is session-scoped: it starts at zero and ends with its session, so consecutive one-row look-through scans never accumulate. R5.9’s queue-and-review rule applies within one bulk session; OQ 3 retains only whether dogfood evidence should change this interim, not an unbuildable no-interim gap. The policy question in post-lock is closed; its implementation test remains open.

**Carried by:** R3.1, R5.9, R11.6, R11.11, Legend, OQ 3, UJ3.1-l/UJ3.9, post-lock; dated F54/F55 clarifications.

**Clarified 2026-09-18 ([round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736942308)):** D13 / F68 owns the phase claim moved out of the Decision: “including the P0 one-row deferred-acquisition path reachable through R8.1a/R8.3 (distinct from P1 ad-hoc/captured-correction entry points)”. R8.3 now carries the P0 gate/binding/exit mechanics, and R9.4/R9.5/R9.8 remain P1; session-scoped counting is unchanged. The round-2 readback fix adds durable guard-counter state to R3.1 for R11.11 after reopen, without inheriting it into a new session.

**Clarified 2026-09-18 ([round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5738693056)):** The current Carried-by/map now includes R3.1, which durably records the counter under the preceding clarification; the session-scoped policy is unchanged.

### F59 — Ratify session persistence in the queued storage scope (2026-09-18)

**Authority:** D4 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** F54 is ratified: sessions, queue order, remembered row and deferred-row records belong to ADR-0003’s queued scope under either navigation reading. The ADR queue and product README edits stand; ADR-0004 and OQ 8 still choose navigation/placement and remain open, and no schema or architecture ADR is accepted here.

**Carried by:** Legend build dependencies, §10 preamble, ADR queue 0003, product README authoring order; dated F46/F54 clarifications.

### F60 — Ratify the state-specific review-entry answer (2026-09-18)

**Authority:** D5 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** OQ 18 follows R8.1a–k rather than a blanket discard: a look-through does not discard on entry, and the matrix determines the other entry/selection/settlement cases. This ratifies the rewritten answer and reads F19 as refined by F42 (3)–(5) and F44, preserving F19’s original text as history.

**Carried by:** OQ preamble, OQ 18 results, R8.1a–k, UJ3.3-a; dated F19/F55 clarifications.

### F61 — Ratify the nonzero Demo pacing interim (2026-09-18)

**Authority:** D6 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** OQ 22 uses a nonzero plan-set dogfood default under Device R6.27/F7/F21 until Device OQ 10 measures the real cycle. This ratifies the interim already in the constants inventory; no measured value or hardware closure is claimed.

**Carried by:** OQ 22, Legend DEMO_SCAN_CYCLE, R11.3; dated F54 and Device F21 clarifications.

### F62 — Ratify queue-length, drift-cause and spread-control corrections (2026-09-18)

**Authority:** D7 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** F55’s three corrections stand: a reorder may move r but cannot change R (R4.15); review causes include measurement drift (R8.2); generated spread is settable below, equal to or above SAMPLE_TOLERANCE (R11.8). The Device mirror belongs on “Capture Mode, on the simulated layer” beside its R11.8 citation, not on the §6 exception/latency line.

**Carried by:** R4.15, R8.2, R11.8, UJ3-b/UJ3.3-b/UJ3.10-a, Capture/Device simulated-layer obligations, post-lock; dated F55 and Device F12 clarifications.

### F63 — Ratify the build-contract and acceptance-table structure (2026-09-18)

**Authority:** D8 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** Background, diagrams, persona headings, inline UJ3 and narrative journeys (including UJ1.2’s verbatim owner steps) are retired in favour of the build contract, transition index, constants/build-dependency tables and acceptance tables. Stable UJ headings remain; UJ1.2 cites F3 and Collection Mode inherits its cases. Requirement rows remain authoritative.

**Carried by:** Build contract, transition index including R4.10’s disagreeing-set route, Legend, journeys UJ1–UJ5 including UJ1.2; dated F3/F46/F51 clarifications.

### F64 — Retain the file-count decision and export provenance (2026-09-18)

**Authority:** D9 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** R1.9’s OQ 19 restatement is ratified under Data Foundation F2/F14: one user-owned SQLite file, with one open at a time under the owning DF contract. Preserve the Commit PR cell as “amended post-lock 2026-09-16 (the export PRD's obligations); amended 2026-09-18 (F51–F55)” so the Data Export provenance survives.

**Carried by:** R1.9, OQ 19/results; dated F54 clarification; [DF F2](../data-foundation/prd-data-foundation-fences.md#f2--one-file-one-open-at-a-time-2026-09-09-phase-3) and [DF F14](../data-foundation/prd-data-foundation-fences.md#f14--the-first-launch-asks-where-to-keep-the-file-2026-09-09-round-1).

### F65 — Keep the cross-PRD label check as standing review work (2026-09-18)

**Authority:** D10 in the [owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736642147); peer review pending.

**Decision:** §12’s label check is permanent amendment review work. Its alternation includes Take it again, Accept the average, Set it aside, Abandon the re-scan, Keep scanning, Go back and Flag remaining as missing, alongside the existing labels; contextual Resume labels and P1 state/action/body distinctions still apply.

**Carried by:** §12 standing check, UJ3.3-e, R8.15/E39, post-lock; dated F55 clarification.

### F66 — Use collection-state tallies with chain elapsed time (2026-09-18)

**Authority:** D11 in the [round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736942308); peer review pending.

**Decision:** Completion tallies are the collection’s captured/deferred/pending counts at the moment the chain completed, matching R10.3; they are never sums across sessions. E23’s end-early summary uses the same collection-state basis at End (its confirmation preview uses the state at the offer). Only elapsed capture time and the rate derived from it use the chain basis; a single-session chain equals its own figures. R11.11 records whether one session or a resumed chain supplied the time/rate, while R11.12 asserts only actual copy variants.

**Carried by:** R7.5/R7.15/R7.18/R11.11, E24 note, UJ3.4-c/UJ3.5-g/g2, Capture/DF obligation mirrors; dated F53/F57 and DF F49 clarifications.

**Clarified 2026-09-18 ([round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5738693056)):** D14 / F69 fixes the rate numerator: only rows captured by this chain, divided by its cumulative elapsed capture time; collection-state tallies never supply that numerator. R7.15, the summary Surfaces row, R11.11 and E24’s explanatory note carry the distinction, and R7.5’s end-early rate readback uses it too; UJ3.5-g3 includes prior captures. Current Carried-by/map omit R11.12; the older discriminator-removal reference remains historical.

### F67 — Declare the toolkit reference-pair set on the simulated layer (2026-09-18)

**Authority:** D12 in the [round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736942308); peer review pending.

**Decision:** The simulated layer exposes the toolkit’s offered illuminant/observer reference-pair set as declarable test state. Capture R11.6 and Device R6.9 carry it, with both simulated-layer obligation summaries mirroring the contract so UJ1-e can exercise a display-reference change. This fixture does not change OQ 21’s one-pair interim for live offerings or claim hardware capability evidence.

**Carried by:** R11.6, UJ1-e, Capture→Device and Device←Capture simulated-layer obligations, Device R6.9; dated F56 and Device F12 clarifications.

### F68 — Carry look-through one-row acquisition in P0 (2026-09-18)

**Authority:** D13 in the [round-2 owner decisions](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5736942308); peer review pending.

**Decision:** A one-row deferred-row acquisition entered from R8.1a/R8.3’s look-through is P0 under F24’s split. R8.3 carries its mechanics: the gate runs, the connected instrument binds, capture ends the session, and Skip or K_FAILED_ATTEMPTS exhaustion leaves the row set aside with evidence and ends the session. R9.4/R9.5/R9.8 stay P1 for ad-hoc entry points, and UJ3.1-l cites the P0 carriers rather than the review-only R8.4.

**Carried by:** R8.3/R3.5/R3.10/R3.11/R3.13, Legend priority wording, UJ3.1-l, journey phase preambles; dated F58 clarification.

**Clarified 2026-09-18 ([round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5738693056)):** The current Carried-by/map now includes R3.5/R3.10 for the P0 gate/binding path; R8.3 defines selectable rows as unsettled or settled and deliberately selected for another scan, and R9.4 points back to that P0 carrier without changing priority.

### F69 — Compute summary rate from this chain’s captures (2026-09-18)

**Authority:** D14 in the [round-3 owner decision](https://github.com/vinnyp/spectro-capture/pull/20#issuecomment-5738693056); peer review pending.

**Decision:** The completion summary’s rate is M2’s: rows this chain captured divided by its cumulative elapsed capture time. Displayed captured/deferred/pending tallies remain the collection’s state at completion under F66 and never supply the rate numerator; a single-session chain on a previously unmeasured collection gives the same result either way. E24’s headline deliberately retains the collection’s captured count alongside chain time, with that distinction explicit in its note; E23’s end-early summary and R11.11’s rate readback use the same chain basis.

**Carried by:** R7.5/R7.15/R11.11, M2, session-summary Surfaces row, E24 note, UJ3.5-g3, Capture/DF obligation mirrors; dated F57/F66 and DF F49 clarifications.

### F70 — Mirror Collection Mode's Flag entry point and the unreadable set-aside cause (2026-09-24)

**Authority:** owner decisions D10 and D11 in the Collection Mode PRD's post-fill adjudication of 2026-09-24, recorded as [the Collection Mode PRD's F10 and F11](../collection-mode/prd-collection-mode-fences.md); the editorial mirrors in (3) cite [its F19](../collection-mode/prd-collection-mode-fences.md) (its approved recommendation 8); peer review pending.

**Decision:** (1) Under the Collection Mode PRD's F10, R9.9's "Flag" from the collection is that PRD's R4.9 entry point on a captured item, refused there while a session on the collection is in flight; what it does to the row is R5.6's Flag — set aside with the cause flagged after capture, its reading to version history. This PRD owns what a Flag does; Collection Mode owns the entry point. (2) Under the Collection Mode PRD's F11, a captured row whose current reading is quarantined ([Data Foundation R5.5b](../data-foundation/prd-data-foundation.md#damage-classification)) is set aside with the cause unreadable and counted as set aside, and a later session takes it as it takes other set-aside rows (R8.18, R8.2, the Vocabulary and the Row transitions). Data Foundation's quarantine and its offer of a re-scan or a restore are unchanged. (3) Editorial, with no change of meaning: R1.1 cites Collection Mode's "New collection"; the Surfaces collection-surface row notes Duplicate collection name on Collection Mode's rename and the reorder states E33/E34 from its reorder controls; R11.15g lists the capture-owned entry points on the collection surface. Rows amended in (1)–(3) keep their alignment.

**Not decided (drafted for the owner):** R8.18's unsettled standing, its exclusion from N_CONSEC_HARD counting and from breaking a run, and a restore making the row captured again are least-surprising readings of the existing rules, not settled by D11; R8.18 is ✋ Needs Discussion until the owner rules on them.

**Carried by:** R1.1, R8.2, R8.18, R9.9, R11.15g, Vocabulary, Row transitions, Surfaces, Collection Mode obligation line, UJ3.3-h/i, UJ4-f.

**Clarified 2026-09-24 ([the Collection Mode PRD's F22](../collection-mode/prd-collection-mode-fences.md), owner decision D13, second post-fill adjudication):** The owner approved R8.18's drafted clauses as drafted, closing the "Not decided" paragraph above: a row set aside as unreadable is unsettled, so the collection is not finished until the row is re-scanned, restored or deliberately left; it neither counts toward nor breaks a run of N_CONSEC_HARD; and restoring a readable earlier reading makes it captured again. The owner also decided that such a row is left out of M4's per-session deferred rate and does not reopen M3 once M3 has recorded the collection. R8.18 states all of these and moves from ✋ Needs Discussion to 🤝 Aligned on that authority; M3 and M4 gain the exclusion and keep their alignment; UJ3.3-h asserts it. Peer review pending.

**Clarified 2026-09-24 ([the Collection Mode PRD's F23](../collection-mode/prd-collection-mode-fences.md), owner decision D14, second post-fill adjudication):** A row set aside by a Flag — R5.6's, or Collection Mode R4.9's — is captured again when Collection Mode R5.5's "Use this reading" restores a readable earlier reading of it, the flagged reading included; it no longer waits only for a re-scan. R5.6 says so and keeps its alignment, the Row transitions gain that route, UJ3.3-j asserts it, and F9 carries a dated line saying the same; [Data Foundation F51](../data-foundation/prd-data-foundation-fences.md) names the Flag in Data Foundation R2.9. What a Flag does to the row is otherwise unchanged. Peer review pending.

**Clarified 2026-09-25 ([the Collection Mode PRD's F30, F55, F56 and F84](../collection-mode/prd-collection-mode-fences.md)):** R8.18's set-aside count is the collection's tallies, never a session's own; its unreadable standing always follows Data Foundation's quarantine mark, and on a file open read-only its counts show whatever quarantine Data Foundation reports, nothing being written; its restore is refused while a session on the collection is in flight; R11.15g's pointer names Collection Mode's E3 Actions line and Surfaces row; and R1.1's "New collection" is one example of creating a collection. R1.1, R8.18 and R11.15g keep their alignment (F71). Peer review pending.

**Closed 2026-09-26 ([final review](https://github.com/vinnyp/spectro-capture/pull/21#pullrequestreview-5328170977)):** For F70–F76, peer review closed 2026-09-25 (PR #21); re-locked on merge.

### F71 — Mirror Collection Mode's round-1 decisions: restores in flight, the unreadable row's counts, the resume fallback, and pointers (2026-09-25)

**Authority:** [the Collection Mode PRD's F30, F55, F56, F80, F84 and F90](../collection-mode/prd-collection-mode-fences.md) — owner decision D16 in its round-1 adjudication of 2026-09-24 (F30), its approved recommendations 20 and 21 the same day (F55, F56), and its approved round-1 recommendations 23, 27 and 33 of 2026-09-25 (F80, F84, F90); peer review pending.

**Decision:** (1) Under the Collection Mode PRD's F30, a restore that would make a set-aside row captured — R5.6's of a flagged row, R8.18's of an unreadable one — is refused while a session on the collection is in flight, Collection Mode R8.3 refusing it with its E6; answering a correction question is no restore and stays available. (2) Under its F55, what R8.18 counts as set aside is the collection's tallies, never a session's own; its unreadable standing always follows Data Foundation's quarantine mark; and R3.7's fallback where an interrupted session's remembered row was deleted is the first pending row in queue order. (3) Under its F84, on a file open read-only R8.18's counts show whatever quarantine Data Foundation reports for it, persisted or not, and nothing is written. (4) Under its F56, R11.15g points at Collection Mode's E3 Actions line and Surfaces row, and the Legend's stale note that Collection Mode is unwritten is corrected. (5) Under its F80, E1 says capitals and extra spaces don't count as a difference, as the one matching rule has it. (6) Under its F90, OQ 13's closer adds that FIND_BUDGET closes at or below Collection Mode's BROWSE_RESPONSE_BUDGET. (7) Editorial and testability only, with no change of meaning: R1.1 names Collection Mode's "New collection" as one example beside an import creating its target collection; UJ3.3-h names M3's readback; UJ3.3-k asserts R8.18's guard clause. Rows amended in (1)–(7) keep their alignment.

**Not decided:** E30 carries the same phrase about spacing and capitals; the Collection Mode PRD's F80 names only E1, so E30 is unchanged and goes back to the owner.

**Carried by:** R1.1, R3.7, R5.6, R8.18, R11.15g, E1, OQ 13, Legend, Collection Mode obligation line, UJ3.3-h, UJ3.3-k; dated F9, F11, F15 and F70 clarifications.

**Clarified 2026-09-25 ([the Collection Mode PRD's F95](../collection-mode/prd-collection-mode-fences.md)):** E30 now says capitals and extra spaces don't count as a difference, as E1 does under (5); this closes the E30 item under **Not decided**, and E30 keeps its alignment. Peer review pending.

**Clarified 2026-09-25 ([the Collection Mode PRD's F96](../collection-mode/prd-collection-mode-fences.md)):** the set-aside causes R8.2 names get one copy home, the copy file's [Set-aside cause labels](prd-capture-mode-copy.md#set-aside-cause-labels) table, each label R8.2's words; Collection Mode's R4.2b and its copy file's Detail lines cite that table rather than restating the causes. R8.2 and its cause set are unchanged and keep their alignment. Peer review pending.

**Clarified 2026-09-25 ([the Collection Mode PRD's F22, F84 and F122](../collection-mode/prd-collection-mode-fences.md)):** R5.8 and R6.6 now quote the cause "flagged as missing or damaged", R8.2's words and the Set-aside cause labels table's, and keep their alignment; UJ3.3-k declares its row's quarantine before the session, since Data Foundation R7.2 seeds it and Data Foundation disables re-reading in flight; and UJ3.3-l asserts (3)'s read-only clause. No rule changes. Peer review pending.

**Clarified 2026-09-25 ([the Collection Mode PRD's F6, F20, F53 and F84](../collection-mode/prd-collection-mode-fences.md), F73):** UJ3.3-l's oracle for (3)'s "nothing is written" is the main file's bytes unchanged plus the same rows in every table read at SQLITE_READER_FLOOR, SQLite's own statistics tables aside, because a correct SQLite build may rewrite side files and statistics at open and close. No rule changes. Peer review pending.

### F72 — Mirror Collection Mode's refusal of bulk writes while any session is in flight (2026-09-25)

**Authority:** [the Collection Mode PRD's F100](../collection-mode/prd-collection-mode-fences.md) — owner decision D24 in its round-2 adjudication of 2026-09-25; peer review pending.

**Decision:** Under the Collection Mode PRD's F100, while a session is in flight on any collection, Collection Mode refuses its bulk writes — "Set a field", "Delete selected", "Delete collection" and "Use as scan order" — with its E6, so no bulk write holds the file's writer while this PRD's saves need it (R4.8, R4.13); its single edits stay available. The Collection Mode obligation line records it, and Traceability's range reads F1–F72. Nothing in this PRD's rows changes.

**Carried by:** Collection Mode obligation line, Traceability.

**Clarified 2026-09-25 ([the Collection Mode PRD's F136](../collection-mode/prd-collection-mode-fences.md), owner decision D29, F73):** the refusal also covers Collection Mode's undo of a bulk set or clear and E10's undo of a multi-item delete, on any collection, so none holds up a session's saves either; the obligation line says so. Peer review pending.

**Clarified 2026-09-25 ([the Collection Mode PRD's F137](../collection-mode/prd-collection-mode-fences.md), owner decision D30, F73):** the reverse ordering holds too: while a Collection Mode bulk write or delete runs, no session starts or resumes, R3.5 showing each disabled until the write lands. Peer review pending.

### F73 — Mirror Collection Mode's round-3 decisions: bulk undos refused in flight, sessions held while a bulk write runs, and a row-level read-only oracle (2026-09-25)

**Authority:** [the Collection Mode PRD's F136 and F137](../collection-mode/prd-collection-mode-fences.md) — owner decisions D29 and D30 in its round-3 adjudication of 2026-09-25 — with the testability fix its round-3 fix pass makes under its F6, F20, F53 and F84; peer review pending.

**Decision:** (1) Under the Collection Mode PRD's F136, Collection Mode's refusal of bulk writes while any session is in flight also covers its "Undo change" of a bulk set or clear and its E10 "Undo" of a multi-item delete, on any collection; the Collection Mode obligation line records it. (2) Under its F137, while a Collection Mode bulk write or delete runs — its R8.1f's and R8.1g's writes — no session starts or resumes: R3.5 shows each disabled until the write lands, citing Collection Mode's R8.1f, and T7 asserts it; Collection Mode's own writes held meanwhile are its R8.1f's, not an obligation here. (3) Testability only: UJ3.3-l asserts F71 (3)'s read-only clause through the main file's bytes and a row-level read, not the bytes of every file beside it. R3.5 keeps its alignment; Traceability's range reads F1–F73.

**Carried by:** R3.5, T7, UJ3.3-l, Collection Mode obligation line, Traceability; dated F71 and F72 clarifications.

**Clarified 2026-09-25 ([the Collection Mode PRD's F152](../collection-mode/prd-collection-mode-fences.md), owner decision D33):** (2) widens: while a Collection Mode bulk write or delete runs, no other write anywhere in the app starts, so R1.1 creates no collection, creating one shown disabled until the write lands, citing Collection Mode's R8.1f, and T7 asserts it beside the held session start and resume. R1.1 keeps its alignment. Peer review pending.

**Clarified 2026-09-25 ([the Collection Mode PRD's F155](../collection-mode/prd-collection-mode-fences.md), owner decision D36, F74):** (2)'s hold, as widened above, now lives in Data Foundation R1.11, the one-writer rule R1.1 and R3.5 cite in place of Collection Mode's R8.1f; it also holds while an import commit or a file move runs. Peer review pending.

### F74 — Mirror Collection Mode's round-4 decisions: one Data Foundation one-writer rule, and which delete's undo is refused in flight (2026-09-25)

**Authority:** [the Collection Mode PRD's F155, F156 and F161](../collection-mode/prd-collection-mode-fences.md) — owner decisions D36 and D37 in its round-4 adjudication of 2026-09-25 (F155, F156), and its approved round-4 recommendation 1 the same day (F161); peer review pending.

**Decision:** (1) Under the Collection Mode PRD's F155 and F156, the one-writer rule is Data Foundation R1.11's: while a Collection Mode bulk write or delete, an import commit or a file move runs, no capture starts or resumes and no other write to the file starts, each shown disabled. R1.1 and R3.5 cite it in place of Collection Mode's R8.1f, and every other writer here cites it too — R1.3's samples per row, R1.5's illuminant and observer ("editable at any time" now qualified), R1.10's scan mode, R7.13's ending an interrupted session from the collection, R8.5's "Leave it set aside" and R9.3's "Add a swatch" save; R8.15 settles under R8.5's terms and so needs no cite of its own. T7 asserts each while each of the three writes is held (Collection Mode R8.10a's held-write input). (2) Under its F161, the Collection Mode obligation line's undo refused in flight is that of "a selection or collection delete", whatever its item count, in place of "a multi-item delete"; F72's and F73's dated lines are history and stay. R1.1, R1.3, R1.5, R1.10, R3.5, R7.13, R8.5 and R9.3 keep their alignment and stay at two sentences (F45); Traceability's range reads F1–F74.

**Carried by:** R1.1, R1.3, R1.5, R1.10, R3.5, R7.13, R8.5, R9.3, T7, Collection Mode obligation line, Traceability; the dated F73 clarification.

### F75 — Mirror Collection Mode's round-5 decisions: R8.14 moves to P0, and the Collection Mode obligation line names every row that PRD's inbound lines cite (2026-09-25)

**Authority:** [the Collection Mode PRD's F186 and F188](../collection-mode/prd-collection-mode-fences.md) — its approved round-5 recommendations 9 and 11, round-5 adjudication 2026-09-25; peer review pending.

**Decision:** (1) Under the Collection Mode PRD's F186, R8.14 moves from P1 to P0, since Collection Mode builds the simulated, spread and non-spectral marks at P0 under its F1; R8.14 keeps its alignment. (2) Under its F188, the Collection Mode obligation line names every row Collection Mode's inbound lines cite — R1.2 beside R1.8, R4.8 beside R4.13, and the shared collection surface's R6.7, R7.8, R7.15, R7.19, R8.7, R8.16 and R10.3 — with their obligations; and, as F188 accepts, this document, whose format has no inbound-obligations table, carries what Collection Mode imposes on it by its rows' cites and the dated fences F70–F75, no table added. Traceability's range reads F1–F75.

**Carried by:** R8.14, Collection Mode obligation line, Traceability.

### F76 — Mirror Collection Mode's round-6 decision: the collection-side Flag entry is P0 (2026-09-25)

**Authority:** [the Collection Mode PRD's F189](../collection-mode/prd-collection-mode-fences.md) — owner decision D47, its round-6 (pre-lock) adjudication 2026-09-25; peer review pending.

**Decision:** (1) Under the Collection Mode PRD's F189, that PRD's R4.9 — the collection-side "Flag" entry point on a captured item — moves to P0; R9.9 names the entry point as P0 there, the rest of R9.9 staying P1, and keeps its alignment; the Collection Mode obligation line says the entry point is P0. What a Flag does stays R5.6's, P0 already, and R8.3 and R8.16, which the flagged item's re-scan and review use, are P0 already. (2) Editorial, no owner decision: the Collection Mode obligation line's "this document's states never hiding its entry points" reads "…the surface's entry points", as F43 states it. Traceability's range reads F1–F76.

**Carried by:** R9.9, Collection Mode obligation line, Traceability.

### F77 — Mirror the Nix Toolkit import: a Toolkit import sets the scan mode (2026-09-26)

**Authority:** [the Inventory Import PRD's F76 and F70](../import/prd-inventory-import-fences.md) — owner decisions N8 and N2 in [the Nix Toolkit import review log's Round 0](../../agent-reviews/2026-09-26-nix-toolkit-import-peer-reviews.md#round-0--owner-adjudication-2026-09-26), 2026-09-26; peer review pending.

**Decision:** (1) R1.10: a collection a Nix Toolkit import creates takes the file's measurement mode as its chosen scan mode rather than arriving at M1, and one holding no reading that such an import targets adopts it (the import PRD's R6.4); every other R1.10 rule stands. (2) The Inventory import obligation line records that a Toolkit export's records arrive captured with their readings rather than pending, and names R1.10. Traceability's range reads F1–F77.

**Carried by:** R1.10, Inventory import obligation line, Traceability.

**Clarified 2026-09-26 ([round 1 of the Nix Toolkit import review](../../agent-reviews/2026-09-26-nix-toolkit-import-peer-reviews.md#round-1--nine-lenses-2026-09-26); the Inventory Import PRD's F76 and F84–F91):** R1.10's adoption is written by the import's commit, the one Data Foundation R1.11 write that may carry it, and a Toolkit-created collection's mode is fixed in that creation. M8 leaves out an import whose items arrive captured. §12's placeholder list gains the Toolkit tokens the import copy uses. Carried by R1.10, M8 and §12's Placeholders paragraph as well. Peer review pending.

**Clarified 2026-09-26 ([round 2](../../agent-reviews/2026-09-26-nix-toolkit-import-peer-reviews.md#round-2--delta-verification-2026-09-26); editorial):** M8 leaves out a Nix Toolkit export's import, however many items it captures.

**Clarified 2026-09-26 ([round 4](../../agent-reviews/2026-09-26-nix-toolkit-import-peer-reviews.md#round-4--delta-verification-2026-09-26); editorial):** R1.10's Toolkit-set mode is labelled as set by the export, the Inventory import line names the creation form's label, and §12's placeholders gain ⟨record⟩.

**Clarified 2026-09-26 ([round 5](../../agent-reviews/2026-09-26-nix-toolkit-import-peer-reviews.md#round-5--delta-verification-2026-09-26); editorial):** The Inventory import line's cite for the creation form's label adds the import PRD's R6.3.

**Closed 2026-09-26 ([the Nix Toolkit import review's round 8](../../agent-reviews/2026-09-26-nix-toolkit-import-peer-reviews.md#round-8--confirmation-2026-09-26)):** For F77, peer review closed 2026-09-26 after eight rounds, every amendment row aligned by all nine lenses; re-locked on merge.

### F78 — Samples-per-row never changes mid-session (2026-12-29)

**Authority:** owner decision, 2026-12-29 ("yes i agree with your four recommendations"). Peer review closed 2026-12-29.

**Decision:** R1.3's count changes only between sessions, so one session never mixes set sizes. Closes OQ 9.

**Clarified 2026-12-29 ([the 2026-12-29 review](../../agent-reviews/2026-12-29-owner-decisions-peer-review.md)):** paused and halted sessions count as mid-session, an interrupted one does not, and the disabled control says why. The sentence it shows is Claude's.

**Carried by:** R1.3, OQ 9, Traceability.

### F79 — The on-screen trigger is labelled "Scan" (2026-12-29)

**Authority:** owner decision, 2026-12-29 ("yes to both", to: is "Scan" the right name for the button that takes a reading). Peer review closed 2026-12-29.

**Decision:** The on-screen trigger reads "Scan". It pairs with "Scan again", which the failure states already use.

**Carried by:** R4.1, §12's Labels paragraph, Traceability.

### F80 — A press while a row is saving is rejected (2026-12-29)

**Authority:** owner decision, 2026-12-29 ("yes", to the eight defaults put to them for cases the specs did not cover). Peer review closed 2026-12-29.

**Decision:** A trigger press while a completed set is being saved is rejected with the same cue as a press during a scan, and measures nothing.

**Carried by:** R4.3, UJ1-c3.

### F81 — The operator sees every sample, can re-take any of them, and accepts the set (2026-12-31)

**Authority:** owner decision, 2026-12-31, after using the first working build: "when the swatch is being scanned, I should be able to see a preview of each sample. i.e. if there are 3 samples, I should see all 3 of those samples and have the ability to re-take a sample if its incorrect." Asked what happens after the last sample, the owner chose "Wait for me to confirm" over saving and moving on with the finished samples left on screen. The question said what it costs: one more press per swatch, and an unconfirmed set is lost on quit. Peer review closed 2026-12-31 ([log](../../agent-reviews/2026-12-31-sample-preview-peer-review.md)).

**Decision:** (1) The capture surface shows each sample of the current set in its own colour. (2) "Re-take sample" takes any one sample of the set, not only the last. (3) A complete set is saved, and the queue advances, only when the operator chooses "Save and continue". Until then it is a partial set, so quit, sleep, a halt, "Pause" and ending the session drop it.

**Supersedes:** R4.19's "discards the last sample of the current set and nothing else", and saving on the last sample's arrival (R4.13, M1). The save itself still advances the queue with no further action (R4.14).

**Claude's, for the owner to change:** the label "Save and continue"; Return doing it; the single-sample case waiting too; and LOCKOUT_WINDOW also following a save.

**Not decided:** whether the instrument's own button, if the app can receive it (OQ 2), also accepts a set. Until then a press of it is rejected like any other trigger press.

**Carried by:** R4.3, R4.4, R4.10, R4.13, R4.15, R4.19, R4.23, R4.27, R4.28, R7.2, M1, M11, OQ 25, Row transitions, Surfaces, R11.15a, §12's Labels paragraph, UJ3-a, UJ3-c, UJ3-e, UJ3.2-a, UJ3.2-d–g.

### F82 — The finish message drops its last sentence when nothing is set aside (2026-12-31)

**Authority:** owner decision, 2026-12-31 ("drop that sentence from the finish message", to: should "Everything else is in your collection" go when nothing was set aside). Peer review closed 2026-12-31 ([log](../../agent-reviews/2026-12-31-sample-preview-peer-review.md)).

**Decision:** E24's "Everything else is in your collection" shows only with the set-aside sentence before it. With nothing set aside there is no "else", and the message ends at the rate.

**Carried by:** E24.

### F83 — What the review of F81 settled (2026-12-31)

**Authority:** editorial consequences of F81, found by two peer reviews ([log](../../agent-reviews/2026-12-31-sample-preview-peer-review.md)). Each follows a rule the owner had already set; the owner may change any of them.

**Decision:** (1) "Accept the average" is the acceptance of a disagreeing set, so no second action follows it. (2) "Skip" and "Flag" on a complete set not yet accepted keep its samples, as they already do mid-set. (3) Re-taking a sample is not a discard: no discard cue and no discard record. It also works on a disagreeing set. (4) Nothing changes an accepted set while its save is outstanding. (5) Copy no longer says a scanned swatch is saved before it is: Device E23–E26 and E30, Capture E23 and E42. E18 no longer says every reading is kept, because taking one again drops it.

**Left open:** whether a press of the trigger's key just after the last sample should be rejected, so a double press cannot save a set unseen. Both reviewers recommend it. The owner had been asked whether Return saved too soon and reported no problem after trying the build, so the behaviour stands. Which key re-takes which sample is settled with the seam prototypes' shortcuts.

**Carried by:** R4.3, R4.4, R4.10, R4.13, R4.19, R4.21, R4.27, R4.28, R5.5, R5.8, R7.5, R8.1d, R11.5, R11.15d, M1, M11, E18, E23, E42, UJ1-c3, UJ3-a, UJ3-c, UJ3-e, UJ3.2-d–l; Device R5.2, R5.10, R5.15, R5.16, E23–E26, E30, UJ5-a, UJ5-a-silence, UJ5-a-battery, UJ5-h; Collection Mode UJ9.5-d.

## Fence → row map

Which rows in [`prd-capture-mode.md`](prd-capture-mode.md) carry each fence. Where a row names a fence it is for provenance only and no row re-argues one; this map is the link. Letters `R8.1a`–`R8.1k` are the rows of the state-by-exit table in that document's [§8](prd-capture-mode.md#8-deferred-row-review-and-corrections), in the order they appear.

- **F1** no Library — R1.1. **F2** measurement-settings scope — R1.3, R1.5, R1.10, R4.6. **F3** rename and delete are Collection Mode's — R1.8. **F4** the import target is chosen in the app — copied to the import PRD (F49); the decision stays recorded here. It carries [the import PRD's R2.1](../import/prd-inventory-import.md#2-target-mapping-and-the-matching-rule). **F5** jump by code plus manual reordering — R6.7, R6.8, R6.11.
- **F6** a per-scan failure holds the row, as amended — R5.3, R5.4, R5.13, R8.4. **F7** no-reading is a device halt; drift now follows per-scan recovery under Device F29; no per-scan timeout — R5.1, R5.2. **F8** N_CONSEC_DRIFT dropped — R5.10. **F9** "Flag" moves a captured row to set aside — R5.6, R5.8, R9.9. **F10** accept the average with the spread recorded — R1.4, R4.10, R4.11, R8.10.
- **F11** Swatch Code normalisation — R1.2, R6.1, R9.2; copied to the import PRD (F49); the decision stays recorded here. R2.7 and R2.8 moved there as [the import PRD's R2.3](../import/prd-inventory-import.md#2-target-mapping-and-the-matching-rule) and [the import PRD's R2.4](../import/prd-inventory-import.md#2-target-mapping-and-the-matching-rule), which those three rows now cite. **F12** the session is a named entity, the binding released at quit — R3.1, R3.2, R3.3, R3.11, R3.13, R7.12. **F13** the mid-session insert stays in v1 — R9.10, R9.11. **F14** a resume is a new session and the old one is closed — R3.2, R3.4, R7.12, R7.18. **F15** the collection remembers the last current row — R3.1, R3.6, R3.7, R3.8, R7.5.
- **F16** "Flag" targets the row that just landed — R4.21, R5.6, R5.7, R5.8. **F17** a quick re-scan never wakes an interrupted session — R3.11, R3.13, R7.13, R9.7, R8.1b, R8.1e. **F18** the guard's one counter counts only instrument-caused deferrals, as amended by F48 — R5.9, R5.10, OQ 3, and [UJ3.9](prd-capture-mode-journeys.md#uj-39-capture-with-the-demo-device-contributor) cases 2/3/4. **F19** entering the review discards the part-finished set — R7.1, R8.1f, R8.1g, R8.1j. **F20** the review's surface and the summary's form follow the seam — R4.15, R7.15, R8.1.
- **F21** find matches code, name, and both alternates — R6.1. **F22** capture owns the queue order — R6.7, R6.8. **F23** the guard is record-only in dogfood — R5.12. **F24** the priority split — the Pri column throughout, and the [Legend](prd-capture-mode.md#legend). **F25** the seam rows are P0 and the prototype is first-build work — [§10](prd-capture-mode.md#10-the-seam-capture-to-collection)'s preamble, R10.6, R10.7.
- **F26** a cue at the moment samples are discarded, no confirm — R7.17, R8.13. **F27** the agreement check is record-only through dogfood — R4.23. **F28** the check runs at a fixed D50/2° — R1.5, R4.9, R4.24. **F29** the lost-unflushed-writes stand-in — R4.13, R11.10. **F30** completion measured per collection over chains — M2, M3, M5, M9.
- **F31** "Leave them all set aside", as clarified three times — R1.7, R3.9, R7.11, R7.16, R8.5, R8.15, R8.1f, R8.1g, R8.1h, R8.1i. **F32** the trigger lockout lasts until the reading returns — R4.3, R4.18, R11.5. **F33** the average is taken across the spectral curves — R4.12. **F34** each collection carries a chosen scan mode — R1.6, R1.10, R4.5. **F35** the prototype protocol runs with the owner only — R10.8.
- **F36** capture proceeds without the spectral entitlement, as clarified — R4.22, R4.24, R4.26, R8.14. **F37** that one counter counts rows, not presses, as amended by F48 — R5.9, R5.14, OQ 3, and [UJ3.9](prd-capture-mode-journeys.md#uj-39-capture-with-the-demo-device-contributor) cases 2/3/4. **F38** the seam tie-break is symmetric and repeated, as clarified — R10.8. **F39** the review is offered while any set-aside row exists — R8.16 (and [E2](prd-capture-mode-copy.md#error--state-copy)'s finished variant). **F40** that one counter has a floor of 2, as clarified and as amended by F48 — R5.9, OQ 3, and [UJ3.9](prd-capture-mode-journeys.md#uj-39-capture-with-the-demo-device-contributor) cases 2/3/4.
- **F41** cancelling an offer keeps the part-finished set — R6.3, R7.1, R9.10. **F42** look-through versus in-session review, as clarified five times — R3.6, R3.11, R8.1, R8.2, R8.5, R8.15, R8.1a–R8.1k. **F43** a collection-surface state never hides that surface's entry points — R7.19. **F44** leaving a detour returns to the queue, as clarified twice — R3.8, R8.1, R8.6, R8.1j, R8.1k. **F45** every requirement row is at most two sentences — every row in [§1](prd-capture-mode.md#1-collections) through [§11](prd-capture-mode.md#11-demo-device-and-verifiability). **F46** the restructure — the two companion files, the trims, and the retired IDs listed in the [Legend](prd-capture-mode.md#legend).
- **F47** the first build phases its offers — the [Legend](prd-capture-mode.md#legend)'s priority paragraph, R10.7, M5, R11.12, R11.15, and the [copy file](prd-capture-mode-copy.md#error--state-copy)'s header, its state-level ‹P1› marks (E30–E34), E29's handing-over mark, its action-level marks (E2, E18, E28, E29, E36, E37), and its body-variant marks (E18/E42 re-scan). **F48** one guard counter — R4.21, R5.9, R5.10, R5.11, R5.14, R8.4, and OQ 3.
- **F50** Device amendment mirror — R5.1/R5.2/R5.3/R5.4/R5.9/R5.10, E45, R7.5/R7.14, R11.3, R11.12, E23 halted variant, Device obligation rows, OQ 16/results (answered on Device re-lock, PR #19).
- **F51** build contract and tables — R8.1a–k; Build contract, Vocabulary, UJ1–UJ5 and product index. **F52** measurement tiers/references — R1.5, R4.9, R4.12, R4.24, UJ1-e/f, UJ3-b/i and DF obligations. **F53** chain accounting — R7.18, M2, R11.11, UJ3.5-g/h and DF obligations.
- **F54** persistence/dependency scope — R1.9, R3.1/R3.6/R3.8, R6.7, R7.18, R8.5/R8.13/R8.17, §10, Legend, OQ 3/22 and ADR-0003 queue. **F55** state/phase oracles — R4.15, R8.2, R8.15, R11.6/R11.7/R11.8/R11.11/R11.12/R11.15b, E18/E32/E39/E42, Surfaces, §11/§12, UJ3.1/UJ3.3/UJ3.5/UJ3.6/UJ3.9/UJ4/UJ4.1, OQ 18 and obligation mirrors.
- **F56** reference split — R1.5/R4.9/R4.12/R4.24, OQ 3, UJ1-e/UJ3-b. **F57**, refined by F66, chain time/rate — R7.15/R7.18/R11.11, E24, M2, UJ3.5-g/g2. **F58** guard lifetime — R3.1/R5.9/R11.6/R11.11, Legend, OQ 3, UJ3.1-l and post-lock.
- **F59** queued persistence — §10, Legend, ADR-0003 queue and product README. **F60** review entry — R8.1a–k, UJ3.3-a, OQ 18/results. **F61** Demo interim — R11.3, OQ 22 and Legend. **F62** row corrections — R4.15/R8.2/R11.8 and Device obligation mirror. **F63** structure — Build contract, transition index, Legend and UJ1–UJ5. **F64** file-count provenance — R1.9 and OQ 19/results. **F65** labels — §12, R8.15/E39 and UJ3.3-e.
- **F66** summary bases — R7.5/R7.15/R7.18/R11.11, E24, UJ3.4-c/UJ3.5-g/g2 and DF mirrors. **F67** reference fixture — R11.6, UJ1-e, Device R6.9 and simulated-layer mirrors. **F68** P0 one-row carrier — R8.3/R3.5/R3.10/R3.11/R3.13, Legend and UJ3.1-l.
- **F69** chain capture-rate numerator — R7.5/R7.15/R11.11, M2, session-summary Surfaces row, E24 note, UJ3.5-g3 and DF mirrors.
- **F70** Collection Mode seam mirror, as clarified twice — R1.1, R5.6, R8.2, R8.18, R9.9, R11.15g, M3, M4, Vocabulary, Row transitions, Surfaces, Collection Mode obligation line, UJ3.3-h/i/j, UJ4-f and the dated F9 clarification.
- **F71** Collection Mode round-1 mirror, as clarified four times — R1.1, R3.7, R5.6, R5.8, R6.6, R8.18, R11.15g, E1, E30, OQ 13, Legend, Collection Mode obligation line, the Set-aside cause labels table, UJ3.3-h, UJ3.3-k, UJ3.3-l and the dated F9, F11, F15 and F70 clarifications.
- **F72** Collection Mode bulk-write refusal mirror, as clarified twice — Collection Mode obligation line, Traceability.
- **F73** Collection Mode round-3 mirror, as clarified twice — R1.1, R3.5, T7, UJ3.3-l, Collection Mode obligation line, Traceability and the dated F71 and F72 clarifications.
- **F74** Collection Mode round-4 mirror — R1.1, R1.3, R1.5, R1.10, R3.5, R7.13, R8.5, R9.3, T7, Collection Mode obligation line, Traceability and the dated F73 clarification.
- **F75** Collection Mode round-5 mirror — R8.14, Collection Mode obligation line, Traceability.
- **F76** Collection Mode round-6 mirror — R9.9, Collection Mode obligation line, Traceability.
- **F77** Nix Toolkit import mirror — R1.10, M8, §12's Placeholders paragraph, Inventory import obligation line, Traceability.
- **F78** no mid-session sample-count change — R1.3, OQ 9, Traceability.
- **F79** the on-screen trigger's label — R4.1, §12's Labels paragraph, Traceability.
- **F80** a press while a row is saving — R4.3.
- **F81** sample preview, re-take any, accept the set — R4.3, R4.4, R4.10, R4.13, R4.15, R4.19, R4.23, R4.27, R4.28, R7.2, R11.15a, M1, M11, OQ 25, Row transitions, Surfaces, §12's Labels paragraph, Traceability.
- **F82** the finish message with nothing set aside — E24.
- **F83** the review of F81 — see its Carried by line.
- Retired under F46, never reused: R4.25, R7.4, R7.6, R7.10, R8.11, R10.2, R11.1, R11.2, R11.4, R11.9.

## Rejected findings

- **R1-F22** (agy product-manager, Blocker, round 1): "Immediate undo journey is missing; UJ3.2 mentioned but missing from the detailed text." Rejected: UJ3.2 exists with "Re-take sample" and "Restart item"; the reviewer's cited line numbers do not correspond to the document.
- **R1-F23** (agy product-manager, Major, round 1): "Cut mid-session drag reordering." Rejected as re-litigating fence F5 ("before or during a session"); the one-handed drag ergonomics concern is already a named open question.
- **R5-X1** (agy product-manager, Blocker, round 5): "The Open Questions table lacks an Owner column." Rejected: the house table's "Evidence source" column names the closer (owner, hardware, SDK, dogfood), as the locked device PRD does.
- **R5-X2** (agy staff engineer, Blocker, round 5): quotes the SDK audit as saying scan() while scanning throws IllegalStateException, that no physical button event is exposed, and that every measurement returns all modes simultaneously. None of those sentences is in the audit (it records a "busy" status and a result dictionary keyed by scan mode). The substance about the lockout is carried by R5-F3 / fence F32; OQ 1 and OQ 2 stay open pending hardware.
- **R5-X3** (agy architecture, Major, round 5): global collection-name uniqueness contradicts portable per-collection files. Rejected: rests on the per-collection-file reading that R5-F2 removes; under F1 one file holds the collections and uniqueness within it is well-defined.
- **R5-X4** (agy architecture, Minor, round 5): a column sort mutating every row's queue order synchronously is "architecturally ugly". Rejected as HOW; the WHAT (queue order is a per-row attribute changed only by explicit reorder) stands.
- **R1-F25** (agy test lens, round 1): the whole review cites journeys and text that do not exist in the document (UJ5.2, UJ5.4, a 15-second timeout, a manifest). Non-conforming; not counted as the lens having run on that route. The Claude test lens stands.
- **R9-X1** (agy product-manager, Blocker, round 9): "UJ3.4 step 3 says End session has no cancel button, but E23 adds a Keep scanning action." Rejected: the no-cancel rule (UJ3.4 step 3, R4.16) is about the capture surface — no control abandons a session or a row from the counting surface — while E23 is the confirmation that UJ3.4 step 4 has the operator give; declining a confirmation is not an abandon control. The finding's tense point is PM9-1, accepted as R9-F4.
- **R10-X1** (agy product-marketing, Major, round 10): "E27 and E39 omit the 'only on unsettled rows' condition from their action cells." Rejected: the condition governs whether the set-aside list offers the leave actions (R8.5, R8.15, fence F42), not an action inside the confirmation those offers open; reaching E27 or E39 presupposes the offer was made. All four Claude lenses that judged it called it a false positive.
- **R10-X2** (agy product-marketing, Major, round 10): "E24 must carry the review action F39 requires." Overruled by the owner as fence F43: E24 says the rows stay reachable and carries no review action; the door lives on the collection surface it renders on.
