# Peer-review gate — seam prototypes (2027-01-02)

**Mode:** build. **Base:** `dad897b`. **Reviewed through:** `b99dcde`. **persona-version:** cache/1.4.0.

**Result:** passed at `b99dcde`. No open blocker or major finding. Code written after that commit, including the removal of the losing layout, needs its own round before merge.

**Reviewers and why each ran**

- `peer-code-reviewer`, twice: once on the Rust core, once on the Swift app. Always required.
- `peer-test-reviewer`: always required.
- `peer-database-reviewer`: the branch adds a table and changes how a session's place is stored.
- `peer-experiment-reviewer` (agent-quality-lab): the branch decides ADR-0004 from counted runs, and the table component from timings.
- Security, privacy, release and architecture did not run: no device code, no network, no personal data, nothing released, and the module layout is unchanged.

**Design round:** none. The measurement rules were written in the plan and had a document review, but no separate design note went through this gate first. That is a deviation for a measurement-shaped change; the experiment reviewer covered the same ground in round 1 and found a blocker there.

**Runtime:** every lens ran on Claude, in its own isolated clone. No different-model pass was made. The same passes wrote fixes and tests, so later rounds treated those tests as unproven. Reviewers broke the code by hand to check tests; those results are observations, not results from the mutation tool.

## Rounds

| Round | Commit | Core | App | Tests | Database | Measurement |
|---|---|---|---|---|---|---|
| 1 | `90d754b` | 2 major | 2 major | 6 major | 1 major | 1 blocker, 2 major |
| 2 | `06c3f24` | pass | 1 major | 2 major | pass | 1 major |
| 3 | `68e5362` | — | 2 major | — | — | 1 major |
| 4 | `b99dcde` | — | pass | pass | — | pass |

Round 5 covered only GitHub's timing job, after its macOS 15 run failed on a real timed-out miss. The measurement reviewer read `1f1b02d` and found no blocker or major. Its two minor findings, that an expired run or a crash at the end could pass, are fixed in `3e2384d`. The job's check then accepted the real macOS 15 result and refused every altered case tried. The same reviewer then read `3e2384d` and the results page (`2a014ae`): no blocker or major, and every figure matched its source. Its corrections to the page's wording are applied.

Round 6 covered one test-only commit, `12b5d96`. On GitHub, `one_sample_still_waits_for_explicit_save` failed once because its outside `sqlite3` command met a locked file and did not wait. The command now waits up to five seconds, as the nearby tests do. The test reviewer had no findings: the store's checkpoint after a write holds that lock briefly and normally, and the test proves what it did before. The cause is inferred; 300 local runs did not reproduce the failure.

`core/spectro-store/src` and `core/spectro-engine/src` did not change after round 2.

## Blocker and major findings

| # | Finding | Raised by | Checked | Disposition |
|---|---|---|---|---|
| 1 | Time in the set-aside list was stored as capture time | core | Real, in code | Fixed `06c3f24` |
| 2 | Opening the review early erased the remembered swatch | core | Real, in code | Fixed `06c3f24` |
| 3 | In the takeover, returning to scanning while paused lost keyboard focus, so a correct key press scored as a slip in that version only | app, measurement (blocker) | Real | Fixed `a28c234` |
| 4 | Abandoning during a save or a start left the owner's file refused | app | Real | Fixed `a28c234`, reworked in rows 11 and 12 |
| 5 | The tally named a winner from incomplete, unequal or repeated runs | measurement, database | Real | Fixed `a28c234` |
| 6 | Long freezes outside the timed repeats were discarded | measurement | Real | Fixed `a28c234` |
| 7 | Six behaviors could break with every test passing | tests | Real | Fixed `a28c234`, `06c3f24` |
| 8 | No test proved the lock wait is restored after recording | tests | Real; the code was right | Fixed `50a896e` |
| 9 | Clicks and scrolls were tested by calling the handler, not by sending events | tests | Real | Fixed `7681ea5` |
| 10 | A table input that timed out could read as met | measurement | Real | Fixed `d2d316b` |
| 11 | A run whose session could not be ended had no way back | app | Real | Fixed `68e5362` in part, then `b99dcde` |
| 12 | `end` was sent thousands of times when the run's folder was moved | app | Real, in the engine | Fixed `b99dcde` |
| 13 | A hung table's main-thread row could read as met | measurement | Real | Fixed `0ba5e5c` |

## Left open on purpose

- "Flag" in the set-aside review acts on the swatch saved last, not the one just chosen. That is the locked wording; the owner decides.
- Discarded sets are not recorded (Capture R8.17). Added to slice 3 in the first-slice plan.
- A continuous trackpad scroll and a scroller drag are not tested for counting once. The owner's practice run is checked for it.
- If a save takes over five seconds after Abandon and then succeeds, going back can be refused until the app restarts.
- Missing small tests: failure alerts return after a run; a failed end is forgotten by the next run; `end` refused as starting; one final record after a late start; four details of the hung-table report; the summary's minimum sample count.
- A long frame commit can be undercounted in the main-thread figure. The results page says when not to accept it.
- The tally copies a file and its log in two steps, so close the app first. Its table name differs from ADR-0003's and is settled in slice 3.

All but the first two are in code that is temporary or removed when a layout is chosen.
