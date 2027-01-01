# Capture Mode PRD — acceptance scenarios

Companion to [the PRD](prd-capture-mode.md). Requirements own behavior; these cases provide fixtures, actions, observable results and source rows. Existing UJ headings remain stable link targets; R IDs are Capture unless qualified, E IDs refer to [Capture copy](prd-capture-mode-copy.md#error--state-copy). Device E IDs are always qualified. Scenarios do not add rules or settle OQs. "Capture a row" means N accepted samples followed by "Save and continue" or, in a disagreeing set, "Accept the average" (R4.27).

Use Device's simulated seam plus Capture R11.5–R11.16 and the Data Foundation readback/fault controls. Declare every exercised seam input under Device R6.25; only noninstant default latency is exempt. A comparison against SAMPLE_TOLERANCE declares below/equal/above fixtures, chosen mode and reference, not values copied from the implementation under test. A display-reference variation uses a pair available in the declared illuminant/observer reference-pair set (Capture R11.6 / Device R6.9); it never asserts a live pair unsupported by OQ 21.

## User Journeys

P0 is bulk capture and bulk deferred-row review. P1 is captured-value correction, ad-hoc capture and reordering; withhold those actions/variants in P0 as F47 requires. A one-row deferred-row acquisition from look-through is P0 under R8.1a/R8.3. The guard counter belongs to the test’s session; separate one-row sessions each start at zero and never accumulate (F58, OQ 3 interim).

### The session, end to end

Transition index only; session status is active/interrupted/ended/complete (R3.2), while operator pause, guard pause and device halt are operating states within the active session. The table does not choose a stored representation.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| T1 | No active session; remembered row pending (or first session); passing readiness | Start capture session | Gate runs; one active session binds connected instrument; remembered/fallback pending row at sample 0 | R3.1–R3.10 |
| T2 | Another collection active, operator-paused, guard-paused or device-halted | Start capture on this collection | E3 names holder; no second active session; interrupted session on another collection does not block | R3.2/R3.5 |
| T3 | This collection already in flight | Start capture again | Return to the existing session; no second record | R3.5 |
| T4 | Same live bulk session; pending rows remain / no pending rows | Open review | Detour / end-of-run according to R8.1; entry mode holds until list closes | R8.1/R8.6 |
| T5 | Bulk session / one-row session cut short | Relaunch | Bulk offers Resume capture or closes complete if finished; one-row closes ended without Resume | R3.13/R7.8/R7.11 |
| T6 | P0; pending rows; first bulk start has fully passing readiness with no advisory; device state can change via R11.6 | Start bulk (passing gate hidden), end it with rows pending; change readiness to blocking and start bulk again | Both starts execute every check; second presents the block, starts no session, requests no measurement and leaves the queue unchanged from before that second start | R3.10/R7.5/R11.6; Device §4 |
| T7 | A Collection Mode "Delete collection" of a ROWS_CEILING collection running, held until released ([Collection Mode R8.10a](../collection-mode/prd-collection-mode.md#8-operating-envelope-and-quality-attributes)), and in turn an import commit and a file move held the same way; another collection with pending rows and an unsettled set-aside row, and a third holding an unresumed interrupted bulk session | While each write is held: start capture on the second; fire the resume offer, and its "End that session", on the third; try Collection Mode's "New collection"; change the second's samples per row, illuminant and observer, and scan mode; save an "Add a swatch" item into it (in R9's phase); and choose "Leave it set aside" on the second's unsettled row from its set-aside list; then again once the write is released and lands | While it runs, all show disabled and nothing starts, resumes, changes, is created, is settled or ends; once it lands, all are offered (F73, F74) | R1.1/R1.3/R1.5/R1.10/R3.5/R7.13/R8.5/R9.3 |

### Cluster 1 — Set up a place to capture into

### UJ 1. Create a collection

UJ1.1 was folded into UJ1 under F1. Hardware capabilities and the complete selectable pair list remain OQ 1/OQ 21; fixtures do not close them.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ1-a | Clean file | Create named collection with default settings | Empty queue; N=3, scan mode M1 on Spectro 2, display D50/2°; no library | R1.1/R1.3/R1.5/R1.10 |
| UJ1-b | Existing collection name | Create names differing only under Import R2.3 equivalence; also try empty name | Duplicate gives E1 and one collection remains; empty name cannot create collection | R1.2 |
| UJ1-c | Creation form | Try N=1,3,5 and out-of-range values | Accept only 1–5; N=1 skips agreement check and E18; defaults editable between sessions | R1.3/R1.4 |
| UJ1-c2 | A collection with N=3 and a session active / paused / halted / interrupted | Try to change N to 5; in the interrupted case, then Resume capture | Disabled with its reason in the first three, the stored count still 3; the interrupted case accepts 5 and the resumed session takes 5 | R1.3 |
| UJ1-c3 | A completed set whose save is held | Press the trigger's key; activate the on-screen trigger, which reads "Save and continue" while the save is held | Each is rejected with R4.3's cue, no measurement is asked for and no second save starts; the row advances once when the save lands | R4.1/R4.3/R4.4 |
| UJ1-d | Empty collection / finished collection with settled rows / no pending but unsettled rows | Open collection; request capture where offered | E2 empty / finished variants; review offer iff any set-aside row; unsettled-only start gates then opens review | R1.1/R1.7/R3.9/R8.16 |
| UJ1-e | Saved samples and spread; spectral / non-spectral fixtures | Configure two supported reference pairs in the declared reference-pair set (R11.6 / Device R6.9), then change display reference between them | No re-scan, no measurement or agreement-verdict mutation; spectral derivation follows selected reference; non-spectral stays at original reference with required mark | R1.5/R4.9/R4.12/R4.24/R11.6; Device R6.9; DF R3.3/R3.5; F67 |
| UJ1-f | Supported scan modes configured; saved reading includes all modes | Change chosen mode between sessions | All returned modes remain stored; chosen mode selects working values and later agreement checks; no re-scan or prior-reading mutation | R1.6/R1.10/R4.5/R11.8 |

### UJ 1.2 Manage collections — rename, delete

Under [fence F3](prd-capture-mode-fences.md#f3--rename-and-delete-belong-to-collection-mode-2026-09-06), Collection Mode owns these controls and inherits UJ1.2-a/b/c (the acceptance form ratified by F63); these cases create no Capture-owned UI requirements.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ1.2-a | Two collections; no conflicting session | Rename one to a unique name, then to the other’s equivalent name | Unique rename persists; duplicate gives E1 and preserves original name | R1.2/R1.8; Collection Mode obligation |
| UJ1.2-b | Collection with current readings/history; active or interrupted session variants | Request deletion | Session must end first; warning names captured/history counts, offers export first; deletion never default | R1.8; DF R6.2 |
| UJ1.2-c | No session blocking deletion; confirmation open | Cancel / export first / confirm deletion | Cancel preserves collection; export does not delete; confirmed deletion follows phase-specific DF contract | R1.8; DF R6.2/R6.2a–c |

### Cluster 2 — Import an inventory

UJ2/UJ2.1/UJ2.2 moved under F49 to [Import acceptance scenarios](../import/prd-inventory-import-journeys.md); use that contract for CSV entry, session blocking and E40 return routes.

### Cluster 3 — The bulk session (the thesis)

### UJ 3. Run a bulk capture session

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3-a | Measuring build (R11.16); pending A/B; N=3; guard and agreement record-only; nonzero latency | Accept three triggers on A and "Save and continue", then the same on B | One measurement per accepted trigger; R11.7 records at least two distinct channels for every sample and row confirmation; each durable set precedes row confirmation and one advance; captured +2, pending −2, deferred unchanged; R11.16 records exactly N accepted trigger interactions, one accepted "Save and continue", recorded as that even when the trigger's key performs it, and zero other accepted interactions on each clean row (M11) | R4.1–R4.8/R4.12–R4.15/R4.23/R11.3/R11.7/R11.16; M11 |
| UJ3-b | N=3; enabled agreement; independently declared sample-to-mean distances | Complete sets below/equal to/above SAMPLE_TOLERANCE | Below/equal agrees; above shows E18 and holds; fixed D50/2° independent of display reference; saved samples retained individually | R4.9/R4.12/R11.8 |
| UJ3-c | Above-tolerance set; agreement record-only / enabled | Complete set; in enabled run take each E18 queue action separately | Record-only records spread without a disagreement prompt and waits for "Save and continue", the failed-attempt count unchanged; enabled, "Save and continue" is absent while E18 is up; Take it again repeats and counts failed sets; Accept the average saves with its spread and no second action; Set it aside retains samples and advances once | R4.10/R4.11/R4.23/R5.4 |
| UJ3-d | Measurement held open by seam; extra dead-time configured | Press repeatedly during measurement and configured post-result lockout | No queued/second measurements; in-flight presses have distinct rejection cue; accepted-trigger count equals requested-measurement count | R4.2/R4.3/R11.5 |
| UJ3-e | N=3; complete set ready; store save held/fails | Finish last sample; "Save and continue"; retry successful save later | No reading or sample of the set is written before "Save and continue"; no row-success or queue advance until durable save; completed set held through failure; successful retry yields one captured row and one advance | R4.12/R4.13/R7.2; Device R5.9/R5.10 |
| UJ3-f | Measurement started on A; action leaves A unable to take samples | Hold return; exercise Flag, Skip, Pause, jump and P1 Add separately; deliver late result | Result never attaches to another row; discarded late sample logged against A’s attempt; saved-row attribution is checked against accepted-trigger row | R4.18/R11.5/R11.6; M6 |
| UJ3-g | Saved confirmed rows and one partial current set; store-loss injection | Lose unflushed writes or detach volume, then reopen | Every confirmed row present once; partial set not restored as confirmed; appropriate halt/unavailable state; no success for failed save | R4.13/R7.7/R11.10/R11.11 |
| UJ3-h | Each surface focused in turn; shortcut map available | Deliver capture shortcuts, including trigger | Capture shortcuts inert off capture surface; none bound to bare Space/single letter; capture surface offers no Cancel/Abandon; End separate from advance controls | R4.4/R4.16/R10.4/R11.13/R11.15 |
| UJ3-i | Spectral absent / present Demo configurations | Start session and scan | Absent shows persistent E43 Demo variant and still captures with non-spectral basis/version; present omits E43; simulated indicator E35 always present and provenance retained | R4.22/R4.24/R4.26/R11.3; Device R6.4–R6.6 |
| UJ3-j | ROWS_TARGET/ROWS_CEILING and SESSION_LENGTH fixtures with declared budgets | Find/list at ceiling; import at target; hold session over outlasting queue | Meet FIND_BUDGET/IMPORT_BUDGET and last-row TRIGGER_ACK_WINDOW; tallies, elapsed time and order remain correct | R3.12; M8; Import R3.1 |
| UJ3-k | Virtual pacing clock plus independent real clock; observable cues/announcements | Run configured paced captures and induced failures | Record both clocks and cue kind/pre-emption; assert timing budgets and configured distinct cues; cues promised through two senses by R4.7/R4.10/R4.13/R5.3/R5.13/R5.14/R7.17 fire on at least two distinct channels; rejection fires on at least one non-visual channel (R4.3); every capture-state announcement is recorded as not requiring focus (R11.14), without judging OQ14’s policy; haptic exposure remains hardware-gated | R4.7/R4.8/R4.13/R4.17/R11.7/R11.14; M1/M10 |

### UJ 3.1 A scan fails mid-queue

K and N are declared fixture values, not new release choices. “Sample counter” and “failed-attempt counter” are different observations. F58 makes the guard session-scoped; the bulk cases preserve one session, and UJ3.1-l checks separate one-row sessions.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.1-a | Partial good samples; light-leak/temperature/drift injected separately | Trigger failed sample, then retry | E15/E16/E45 respectively; two-sense caution pre-empts success; same row and good samples retained; failed-attempt +1, no advance | R5.1/R5.3/R5.4; Device F31 |
| UJ3.1-b | K_FAILED_ATTEMPTS=3; guard record-only | Refuse twice, accept a sample, refuse again on same row | Third failure auto-defers once (E17); accepted sample did not reset count; deferred +1, pending −1; samples/causes retained | R5.4/R5.13 |
| UJ3.1-c | K=3, N_CONSEC_HARD=2, guard enabled; enough pending rows | Auto-defer two successive rows using three drift refusals each; repeat with two drift+one light refusal each | Each refusal counts once; each deferral counts one guard row; E19 pause only after second row; held row/samples intact; no separate drift bound | R5.4/R5.9–R5.14; Device F31 |
| UJ3.1-d | Same failures, guard record-only | Repeat UJ3.1-c | Same counts and deferrals, no guard pause | R5.12 |
| UJ3.1-e | Guard enabled; one held row; failed sample / partial samples without failure | Skip in each variant | Both defer and advance once, samples retained; only Skip after a failed attempt counts toward guard | R5.5/R5.9/R5.10 |
| UJ3.1-f | At least seven pending rows; guard enabled | Flag five as missing before samples, then auto-defer two other rows | Five set-aside rows, no guard count/pause; subsequent two counted deferrals pause exactly then | R5.8/R5.10 |
| UJ3.1-g | Just captured A, no trigger on next row yet; separate fixtures after auto-deferral or unattempted Skip | Flag during each flag window | Captured A demoted with prior reading in history; otherwise E20 already-set-aside/still-pending and no new row changed | R5.6/R5.7 |
| UJ3.1-h | Guard paused at declared N_CONSEC_HARD with partial samples and a declared row failure count; enough rows for a fresh run | Press trigger; force-resume; induce N_CONSEC_HARD counted deferrals without capturing a row | Trigger requests no measurement; R11.11 reads guard zero after force-resume and unchanged samples/row failure count; no pause before the Nth subsequent deferral, pause exactly there | R5.11/R11.6/R11.11 |
| UJ3.1-i | Guard enabled N=2; agreement enabled; same bulk session | One auto-deferral then a Skip after failure; repeat with disagreement set aside as second route | Mixed routes count together and pause once at second row | R5.9/R5.14; F48 |
| UJ3.1-j | Guard count=1 in enabled bulk session | Capture a row, including by Accept the average; then one counted deferral | Captured row resets count; later one deferral does not pause | R5.14/R4.11 |
| UJ3.1-k | Enabled same bulk session; final pending row auto-defers, guard count=1; review opens | In review Skip a different row after failure | Queue→review boundary does not reset count; second counted row pauses | R5.9/R8.4 |
| UJ3.1-l | No session open; enabled guard; N_CONSEC_HARD=2; two eligible set-aside rows | Start a one-row scan from look-through, Skip after a failed attempt / exhaust K in separate runs, then repeat on the other row and reopen the file | Gate runs and connected instrument binds; Skip/K-exhaustion leaves the row set aside with evidence and ends the one-row session; each session reads guard zero initially and recorded one on deferral, with no pause or carry-over; ended-session counters remain readable after reopen | R8.3/R3.11/R3.13/R5.9/R8.1a/R11.11; F58/F68 |

### UJ 3.2 Undo or redo the current item

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.2-a | Pending A with two accepted samples, no scan in flight | Re-take sample / Restart item separately | Re-taking the second keeps the first, counter 1; Restart counter 0; A stays pending/current; no failure or guard count increment | R4.19–R4.21 |
| UJ3.2-b | Measurement held in flight | Re-take sample / Restart item | Reject with existing rejection cue; no sample discarded or failure counted | R4.21 |
| UJ3.2-c | Just-captured A / F16 window after deferral / after unattempted Skip | Invoke either action | E36 / E44 already-set-aside / E44 still-pending respectively; no next-row mutation or spurious attempt | R4.21/R5.7 |
| UJ3.2-d | N=3; three distinct accepted samples, set waiting | Re-take the second; trigger once; Save and continue | Places 1 and 3 keep their samples throughout; the new sample fills place 2; the saved reading holds exactly those three, in place order, their mean, and the latest sample's measurement time; the discarded sample is in no saved record | R4.12/R4.19/R4.27 |
| UJ3.2-e | N=3; last sample just accepted | Wait; deliver a trigger press from neither the key nor the on-screen trigger (R11.5); Save and continue | No write and no advance while waiting; the press is rejected and measures nothing; then one save, one confirmation, one advance | R4.3/R4.13/R4.27 |
| UJ3.2-f | Set waiting | Quit / crash / sleep stand-in (R11.10) / device halt / Pause / confirmed End session separately | Samples dropped, row pending at sample 0, nothing saved; the discard cue and count wherever R7.17 applies | R4.27/R7.1/R7.7/R7.16/R7.17 |
| UJ3.2-g | N=1 and N=3; three distinct samples, one outside sRGB | Accept samples one at a time | N places from the start; each accepted sample shows its own colour and marks; the rest are empty; once saved the row's colour is the mean's, not any one sample's | R4.28 |
| UJ3.2-h | Agreement check enabled; N=3 disagreeing set, E18 up | Re-take one sample; scan once; run with an agreeing and with a disagreeing replacement | Agreeing offers "Save and continue"; disagreeing shows E18 again and adds one failed attempt | R4.10/R4.19/R5.4 |
| UJ3.2-i | N=3; complete set waiting | Skip / Flag / jump to another row separately | Skip and Flag set the row aside with all three samples kept and advance once; the jump drops them with the discard cue and E42 | R4.27/R5.5/R5.8/R6.2 |
| UJ3.2-j | N=3; test clock | Press within, then after, LOCKOUT_WINDOW of a save landing | Within: rejected, nothing measured; after: one measurement on the new row | R4.3 |
| UJ3.2-k | N=3; two samples accepted, then both re-taken, the second first | Trigger twice | The new samples fill place 1, then place 2 | R4.19 |
| UJ3.2-l | An accepted set whose save is held | Re-take sample / Restart item | Rejected with the rejection cue; the saved reading holds the accepted samples unchanged | R4.21/R4.27 |

### UJ 3.3 Resolve the deferred-error queue at session end

Captured-row correction is P1; deferred-row acquisition is P0, including a one-row session started from look-through (R8.1a/R8.3). R8.1d forbids scanning while held by guard/device. The matrix remains the single transition authority, with scenarios testing its cells rather than supplying exceptions. UJ3.3-h and UJ3.3-i assert R8.18, and UJ3.3-j R5.6's restore route, as F70 and its 2026-09-24 clarifications record (Collection Mode F22 and F23); UJ3.3-k asserts R8.18's guard clause, as F71 records (Collection Mode F55), with the quarantine declared before the session, since DF R7.2 seeds it and DF disables re-reading in flight; UJ3.3-l asserts its read-only clause (Collection Mode F84), as F71's 2026-09-25 clarification records.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.3-a | For each R8.1a–k entry fixture; partial set where specified | Open list, select a row where allowed, then leave | Assert every owning matrix cell: gate/session behavior, discard or retention, remembered/review-selected state, return target and session outcome; repeat with collection vs capture entry where available | R8.1a–k/R3.6–R3.9/R7.1/R7.16 |
| UJ3.3-b | Settled and unsettled rows with retained samples/causes/notes, including drift | Open list and select eligible row | All rows listed with cause/attempt/sample counts and settlement note; prior values hidden during acquisition; full fresh N samples; earlier samples remain history | R8.2/R8.3/R11.15c |
| UJ3.3-c | Review row with sample refusal; separate disagreeing set; guard/check enabled | Retry, Skip, exhaust K, or use E18 review action in separate runs | Failure holds; counted exits follow R5.9; unsettled deferrals retain prior causes plus new cause; settled rows offer no Leave it set aside | R8.4/R8.5/R5.9 |
| UJ3.3-d | Fresh live bulk review; guard enabled at zero; unsettled row with non-disagreeing failed attempt; enough further review rows | Leave it set aside with optional note (E27), then induce N_CONSEC_HARD counted deferrals without capturing a row | R11.11 reads guard zero after Leave, samples/note and failed attempt retained; no pause before the Nth subsequent deferral, pause exactly there | R8.4/R8.5/R5.9/R11.6/R11.11 |
| UJ3.3-e | Mixed settled/unsettled rows; one partial current row | Choose Go back, then reopen E39 and confirm Leave them all set aside | Go back retains state; confirm settles only outstanding rows, common note; discards partial set only if current row is among them with cue/E42; no touching already-settled decisions | R8.15/R7.16/R7.17 |
| UJ3.3-f | No pending rows; final unsettled row; live bulk / interrupted bulk / ended session variants | Capture or deliberately settle last outstanding row | Live completes; interrupted closes complete without gate/Resume; ended session stays ended; appropriate summary still leaves collection entry points reachable | R8.6/R7.11/R7.19/R8.1 |
| UJ3.3-g | End-of-run vs detour review; unresolved rows remain | Leave list | End-of-run ends early with unresolved rows retained; detour returns to held queue row at sample 0 and continues session | R8.6/R8.1f–k |
| UJ3.3-h | Collection with no pending row, every row captured except one captured row whose current reading is declared quarantined (DF R7.2); no session | Open the collection; read R11.11 and the tallies; start capture and take a fresh full set on that row | R11.11 reads the row set aside, unsettled, cause unreadable, its quarantined reading kept; the tallies count it deferred, while no session's own tallies count it deferred, so M4 leaves it out, and M3's adjudication of the collection — every row captured or deliberately left, as R11.11 reads it, reached when its last row was captured — is not reopened; the review offer is present; the start runs the gate and opens the set-aside list listing it with cause unreadable; the saved set makes it captured with reason initial and no correction question | R8.18/R8.2/R3.9/R8.16/R11.11/M3/M4; DF R2.3a/R5.5b |
| UJ3.3-i | The same declared row, with a readable earlier reading; no session | Restore that earlier reading through DF E4's Use a previous reading | R11.11 reads the row captured, the quarantined reading kept; the tallies count it captured | R8.18; DF R2.3f/R7.3k |
| UJ3.3-j | P1 (Collection Mode R5.5); a row set aside by a Flag after capture (R5.6, or Collection Mode R4.9), its one reading in history, no current value; no session | Restore that reading through Collection Mode R5.5's Use this reading | R11.11 reads the row captured, its new current reading of reason restore carrying the flagged reading's measurement time, the flagged reading kept in history; the tallies count it captured | R5.6/R11.11; Collection Mode R5.5; DF R2.3f/R2.9 |
| UJ3.3-k | Queue rows A and B pending and row D captured, D's current reading declared quarantined before any session (DF R7.2), so D is set aside as unreadable (R11.6); then a bulk session in flight, the guard enabled at zero with N_CONSEC_HARD at its candidate 2 | Exhaust K_FAILED_ATTEMPTS on A; then on B | R11.11 reads the guard counter 0 at the start though the tallies count D set aside, 1 after A, and the guard pauses the session exactly after B, as with no D | R8.18/R5.9/R11.6/R11.11 |
| UJ3.3-l | The collection of UJ3.3-h, that row's current reading declared quarantined and the file declared open read-only (DF R7.2); no session | Open the collection; read R11.11 and the tallies; read the main file's bytes before and after, and, with the app closed, the file at SQLITE_READER_FLOOR | R11.11 reads the row set aside, unsettled, cause unreadable, and the tallies count it deferred, as Data Foundation reports the quarantine; the main file's bytes are unchanged, and every table holds the same rows as before, SQLite's own statistics tables aside (F73) | R8.18/R11.11; DF R5.3/R7.2 |

### UJ 3.4 Pause and end a session early

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.4-a | Partial current set; active session | Pause; press trigger; Resume | Distinct discard cue, E22 with counts/current row/dropped samples; trigger does nothing; same session resumes at sample 0 | R7.3/R7.16/R7.17 |
| UJ3.4-b | Active session; partial set, optional deferred rows; next location row/review variants | Open End session offer; Keep scanning / confirm separately | Offer preserves samples on cancel; confirmed End discards partial set and retains row states; E23 conditional lines and next-location variant match; review action iff deferred rows exist | R7.1/R7.5/R8.16/R11.12 |
| UJ3.4-c | Single-session chain from an initially unmeasured collection; completes with/without deliberately-set-aside rows | Read E24 then Done | E24 shows collection-state captured/deferred/pending counts equal to this session’s own, R3.1 elapsed time excluding pauses/halts/review, and captured count divided by that time in hours; set-aside line iff count nonzero; Done dismisses summary only; collection entry points remain | R7.15/R7.19/R11.12/R11.15f–g |

### UJ 3.5 Resume an interrupted session

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.5-a | Bulk active or operator-paused; confirmed A; partial B | Quit/crash/force-quit/power-loss, then relaunch | Confirmed A persists once; B partial samples gone; E25 correct tallies/location; instrument binding released | R3.3/R3.4/R7.7/R7.8 |
| UJ3.5-b | Interrupted bulk; remembered row pending/nonpending; review-selected variants | Resume capture | New linked session after full pre-flight; connected instrument bound and change reported; target follows R3.7/R3.8; failed gate starts nothing | R3.7–R3.10/R7.12/R7.18 |
| UJ3.5-c | Interrupted bulk with no pending rows; unsettled / all settled | Relaunch and resume where offered | Unsettled gives E25 list variant then gated review; all settled closes complete, no gate or Resume, summary on collection | R7.11/R7.13 |
| UJ3.5-d | Saved collection unavailable / remembered-open collection missing from app preferences | Relaunch | Unavailable file gets E26 Find the file; otherwise manually opening file restores session state solely from file | R1.9/R7.8/R7.9 |
| UJ3.5-e | Interrupted bulk; collection surface | End that session | Ends without opening capture; rows retained under ordinary ending contract | R7.13/R7.5 |
| UJ3.5-f | P1 one-row session interrupted with pending / captured-before-re-scan row | Relaunch | One-row session ended, no Resume; existing canonical retained for interrupted correction; bulk interruption unaffected | R3.13/R8.8/R9.7 |
| UJ3.5-g | Six-row queue; three linked sessions with own capture times 10,5,7 minutes and distinct newly captured rows 2,1,3; no flag/demotion/rework | Resume twice, complete the final row and read chain summary/records | R11.11 reads own times 10/5/7 min and captured outcomes 2/1/3, with chain time 22 min at the summary and 10/15 min as running sums of own times, not additional readback fields; final E24 shows collection counts captured 6/deferred 0/pending 0, 22 min and rate 6 ÷ (22/60) per hour, with R11.11 identifying resumed-chain time/rate; 7 or 47 min fails | R3.1/R7.15/R7.18/R11.11; M2; F57/F66 |
| UJ3.5-g2 | UJ3.5-g’s six-row chain; additionally defer row X in session 1, then capture X first among session 3’s three captures | Complete session 3 and read E24, collection surface and R11.11; separately end early immediately after X is captured | Completion tallies equal collection state: captured 6/deferred 0/pending 0, never historical deferred 1; E24 omits the set-aside line; in the branch ended just after capturing X, the collection surface and R11.11 show captured 4/deferred 0/pending 2, and E23 has no set-aside sentence; chain time/rate and own-session evidence remain distinguishable | R7.5/R7.15/R7.18/R10.3/R11.11/R11.12/R11.15g; F66 |
| UJ3.5-g3 | Collection already has 4 captured rows from an earlier ended session; new chain captures the 3 remaining pending rows across two linked sessions with own capture counts 1/2 and own times 5/10 min | Complete the chain; compare E24 headline, rate and R11.11; in a separate branch End after this chain’s first 2 captures at 10 min | E24 headline captured 7 with elapsed 15 min; rate 3 ÷ (15/60) = 12/hour, never 28/hour from collection count; R11.11 confirms chain basis; end-early branch has collection captured 6 but rate readback 2 ÷ (10/60) = 12/hour, never 36/hour | R7.5/R7.15/R11.11; M2; F69 |
| UJ3.5-h | Active recording with configured clock | Advance time during capture, operator pause, guard pause, halt, review and between interrupted sessions | Elapsed time includes only capturing intervals; every sample/attempt/discard/decision retains session and event time | R3.1/R8.17/R11.11 |
| UJ3.5-i | P0 declared history: saved sets, deferred samples, discarded partial samples, failed correction, accepted-average spread, flag demotion, review decisions/notes, linked sessions and queue/review-selected state | Read back after reopening the file | Every saved/deferred sample, attempt/cause/outcome, decision/note/settlement, spread and flagged history remains; discarded partial samples absent from saved history; chain/order/remembered mark match fixture; P1 interactions need not exist to verify record shape | R8.13/R8.17/R11.6/R11.11 |

### UJ 3.6 Device fails mid-session

Device owns detection, causes, reconnect bounds and shipping halt copy. These cases test Capture at that boundary; live device-path changes require the hardware gate. Sleep is simulated only by disconnect plus changed readiness, not by claiming a simulated OS sleep.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.6-a | Active bulk, partial set; each Device halt cause or sleep stand-in | Induce halt, press trigger, recover deliberately | No measurement while halted; partial set discarded with cue; row/counters/recents visible; recovery same bound session and current/fallback row at sample 0 | R3.4/R4.2/R7.1/R7.14/R11.10; Device §5 |
| UJ3.6-b | Completed set held by failed save | Try saving again successfully; Resume scanning | Held set commits once and confirmation advances once; resume reevaluates current row after save | R7.2/R4.13; Device R5.8–R5.10 |
| UJ3.6-c | Halt with/without held unsaved reading | Device E33 End/Quit, cancel then confirm in separate runs | Cancel retains halt/set; End discards unsaved set and gives E23 halted-ended (no Keep scanning); Quit closes/exits with no summary or next-launch Resume | R7.5; Device R5.11/R5.18/F28 |
| UJ3.6-d | Open halt record; confirmed rows plus unsaved data | Crash/force-quit/power-loss; relaunch | Halt closes unresolved—app terminated; bulk interrupted; confirmed rows safe; Resume starts new session through full gate | R3.4/R7.7/R7.12; Device R5.17/R5.19 |
| UJ3.6-e | Separate fixtures for device-reported no reading, battery below operational threshold, disconnect and failed save | Deliver each Device halt event (no invented scan timeout) | Device halt, not per-scan retry; no increment to row failure/guard counters merely for the halt; failed-save completed set retained for Try saving again | R5.2/R7.2/R11.6/R11.11; Device §5 |

### UJ 3.7 Jump to a different row

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.7-a | Pending/set-aside/captured rows with codes/names/alternates | Find by code prefix, name substring, either alternate, and nonmatch | Order pending then set-aside then captured; Import equivalence; alternate-only match E41 correct variant; nonmatch E37; typing creates no rows | R6.1/R6.3 |
| UJ3.7-b | Partial A and pending B | Select B; later resume collection | Discard A samples with cue/E42 naming A; A pending; B current/remembered sample 0; queue order unchanged; resume respects B | R6.2/R3.6/R7.17 |
| UJ3.7-c | Partial A; captured B; P1 | Select B then cancel E28; repeat and confirm | Cancel preserves A samples; confirm discards them before re-scan; B existing value hidden | R6.3/R7.1/R8.7 |
| UJ3.7-d | Pending A/B/C; pass anchor A | Skip/jump unattempted rows; separately defer/move anchor during pass | Skips stay pending, wrap revisits; moving/removing anchor cannot loop forever; all-unattempted-skipped wrap gives E21 | R6.4–R6.6 |
| UJ3.7-e | E21 wrap exhausted | Flag remaining as missing / End session separately | Flag produces deferred rows with missing cause and opens review; End preserves pending rows | R6.6 |

### UJ 3.8 Re-scan an already-captured row

All captured-row re-scan cases are P1. A deferred-row acquisition in a live bulk review remains the P0 path in UJ3.3; do not phase it out as though it were correction of a captured value.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.8-a | Captured row; P1; active/paused/no session/interrupted contexts | Accept identifier-based E28 offer | Correct session context; old value hidden; full N samples; paused bulk reused for one row; interrupted bulk not resumed | R8.7/R9.4/R9.6/R9.7 |
| UJ3.8-b | Captured A; replacement set succeeds | Commit re-scan | New canonical mean, all prior readings retained; confirmation names retained prior; capture-time reason correction-unconfirmed with no mid-loop question | R8.9; DF R2.3/R2.4/R2.8 |
| UJ3.8-c | Captured A with disagreeing or failing replacement | Exhaust K / Skip / Abandon the re-scan in E18 variant | A remains captured with old canonical; attempts retained, no deferral; no Set it aside action | R8.8/R8.10 |
| UJ3.8-d | Bulk A held while B re-scanned; active/paused variants | Finish re-scan | Return to A at sample 0; paused remains paused; B queue position unchanged | R8.12 |
| UJ3.8-e | QC & Comparison implemented; known canonical | Choose Check it / Correct it in E29 | QC never supersedes canonical; correction follows re-scan path; until QC lands, DF E11/E26 owns reason review | QC obligation; DF R2.4/R2.7/R2.8 |

### UJ 3.9 Capture with the Demo Device (Contributor)

Run 1–8 in order, resetting fixtures as declared; run 9 per phase. All use the configured noninstant DEMO_SCAN_CYCLE. The two settings are independent: the agreement check is explicitly enabled for disagreement paths even while the guard is record-only. No scenario treats mutable tallies as globally unchanged.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.9-1 | No hardware/license; Demo selected; K=3; guard record-only; agreement enabled | Run UJ3.1-a/b for light/temperature/drift | State-specific caution/retry and auto-deferral; expected pending→deferred delta, good samples retained; no guard pause | R11.3/R4.23/R5.12/R11.6 |
| UJ3.9-2 | Fresh bulk; guard enabled N=2; agreement enabled | Run UJ3.1-c/i/j/k | Pause/reset/mixed-route/queue→review cases match expected row counts | R5.9–R5.14/R8.4 |
| UJ3.9-3 | Fresh bulk; guard enabled N_CONSEC_HARD=2; K_FAILED_ATTEMPTS=3; N=3 samples | Fail/accept/fail/accept/fail on one row before its set can complete | Only one auto-deferral; no session pause because R5.9/F40 fixes the threshold floor at 2; failed count not reset by accepted samples | R5.4/R5.9/R5.13 |
| UJ3.9-4 | Fresh bulk; review reached within that same session; guard and agreement enabled; fresh counter for each independent route run | Run N_CONSEC_HARD deferrals by each counted route; separate runs of N_CONSEC_HARD unattempted Skips, leaves without attempt, and leaves after non-disagreeing failures | Counted routes each pause at threshold; each excluded-route run never increments counter or pauses; E18 review actions obey settled state | R5.9/R5.10/R8.4/R8.5 |
| UJ3.9-5 | Queue fixture with anchor removed from pending during pass | Run UJ3.7-d/e | Pass ends instead of circling; no duplicate queue membership; expected flag/skip deltas | R6.5/R6.6 |
| UJ3.9-6 | Declared failed-save/disconnect states; one ready-to-capture row | Recover then capture once | Retained set saves once; captured +1/pending −1; recovered row ownership correct | UJ3.6-a/b; R11.5/R11.6 |
| UJ3.9-7 | Bulk with confirmed rows and partial current row | Quit and relaunch; then Resume capture | Confirmed state/counts preserved across interruption; new linked session, cumulative accounting counted once; partial samples discarded | UJ3.5-a/b/g |
| UJ3.9-8 | Open device halt with confirmed rows | Force-quit, relaunch | Old halt unresolved, bulk interrupted; no duplicate rows or saved readings | UJ3.6-d |
| UJ3.9-9 | Both build phases; named state/variant fixtures | Enumerate R11.12 variants and R11.15a–g surfaces; invoke their actions | Conditional copy/actions present only for matching state and phase; E18/E42 re-scan bodies absent in P0; zero-count clauses omitted without suppressing nonzero counts | R11.12/R11.15; §12; F47 |

### UJ 3.10 Reorder the queue

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ3.10-a | P1; pending and nonpending rows; held partial set | Open queue list; drag/sort pending rows | Opening/reorder preserves partial samples; interim repositions pending rows only; captured/set-aside positions and all row states unchanged; queue length unchanged | R6.7/R6.8/R6.10–R6.12/R4.15 |
| UJ3.10-b | P1; A,A2,A10 and tied metadata values; manual order | Sort twice; cancel/confirm E34 separately | Natural numeric order, stable ties; second sort toggles direction; cancel retains manual order; confirmation replaces it | R6.9 |
| UJ3.10-c | P1 captured / set-aside row | Attempt drag | E33 scanned / set-aside variants offer proper recovery; no reorder | R6.10 |
| UJ3.10-d | Saved manual queue order | Relaunch/resume; browse sorted differently; re-import with new rows | Persisted order used for queue/wrap; browse sort never mutates it; import appends new rows | R6.7/R6.11; Import R3.2/R3.3 |

### Cluster 4 — Ad-hoc capture

### UJ 4. Capture a single new item into a collection

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ4-a | P1; no session; metadata form | Enter empty / equivalent duplicate / unique Swatch Code | E31 refuses blank; E30 offers re-scan or different code without duplicate insertion; unique save creates one pending row | R9.1–R9.3 |
| UJ4-b | Saved new metadata, no scan | Leave form then start later bulk | Row remains pending and joins bulk queue; no phantom saved reading | R9.3 |
| UJ4-c | New pending row; no session / interrupted bulk | Scan through passing gate | One-row session binds device, then ends on capture/defer/abandon; remembered bulk row unchanged; interrupted bulk not resumed | R3.11/R3.13/R9.4/R9.7 |
| UJ4-d | Same collection bulk operator-paused; P1 | Capture ad-hoc row | Use existing session/device, lift pause for this row without new start gate; afterwards held queue row returns still paused; tallies include new row | R9.6 |
| UJ4-e | Other collection active, paused or halted | Attempt scan | E3; no second active session | R3.5/R9.5 |
| UJ4-f | One-row ad-hoc run with failures | Exhaust K / Skip; separately complete row then try flag-after-landing | Failure/Skip defers with retained evidence and closes one-row session; no F16 window after one-row capture, correction via collection — a re-scan, or Collection Mode R4.9's Flag, which sets the row aside with cause flagged after capture and its reading in history as R5.6 does | R9.8/R9.9/R3.13; Collection Mode R4.9 |
| UJ4-g | P1; two pending ad-hoc rows; first readiness fully passing with no advisory; R11.6 device input becomes blocking before second start | Complete first one-row session; attempt second after the readiness change | First gate checks run with presentation suppressed; second reruns checks and presents block; no second session starts, no measurement requested, queue unchanged from immediately before second start | R3.10/R9.4/R11.6; Device §4 |

### UJ 4.1 Insert an unplanned item mid-session

The standalone path in UJ4-c starts a one-row session; this mid-session path uses the already-active bulk session. Insertion failure/deferral beyond the ordinary §5 rules must not imply a new session. INSERT_POSITION remains provisional (OQ 11).

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ4.1-a | P1; bulk A with positive partial-sample count / zero samples in separate runs | Add a swatch; cancel / submit duplicate or blank / save unique B separately | Cancel E32 retains A samples, no new row; retained-sample sentence present iff count positive, absent at zero; invalid data creates nothing; unique save discards any A partial set with cue only when samples are dropped, inserts B at configured position and makes B current sample 0 | R9.1/R9.2/R9.10/R9.11/R11.12 |
| UJ4.1-b | New B inserted after held A; bulk session active | Capture B successfully | No second session or new start gate; B captured, R +1 relative to before insert; return A sample 0, continue queue order | R3.11/R9.10/R9.11 |

### Cluster 5 — The seam (made visible, not decided)

### UJ 5. Session ends and the collection is reviewed (the seam)

Prototype constraints only: A = full-window modal takeover; B = capture state of live collection. Neither is the shipping selection until OQ 8 and ADR-0004 close. Implementation planning still defines the fixed script and artifact; no prototype results are invented here.

| Case | Given | When | Assert | Rows |
| :--- | :--- | :--- | :--- | :--- |
| UJ5-a | Prototype A / B; same fixture, owner script and configured pacing | Capture, pause, reach last captured row, end; reorder once P1 lands | Same saved data/row states/vocabulary/counts under both; measure time/steps at pause/end, mode slips and review/recents placement; no winner inferred from research | R10.1/R10.3/R10.7/R10.8 |
| UJ5-b | A modal takeover / B collection-state prototype | Enter capture then move focus where available | A takeover provides mode indication; B at least two redundant indicators; off-focus shortcuts inert; navigation never ends session | R10.4/R10.5/R11.13/R11.15 |
| UJ5-c | Both prototypes; one owner, three runs each | Alternate which reading goes first using identical script | Record participant/run counts, raw slips and steps; fewer total slips wins, then fewer steps to just-captured row per precommitted rule; owner records product call for ADR-0004 | R10.6–R10.8; OQ8 |
