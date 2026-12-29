# Peer review: the 2026-12-29 owner decisions

Reviewed before the first build PR, as the post-lock list requires: Data Foundation F71–F73, Device F34, Capture F78 and F79, Collection Mode F224 and F225. Two lenses ran, product manager and staff engineer. The decisions were settled and not re-argued; the review asked whether the rows, copy and journeys carry them.

## Round 1

| # | Finding | Severity | Disposition |
| :--- | :--- | :--- | :--- |
| 1 | UJ9.5-b still held search to its budget at the first frame, against F225 (both lenses) | Blocker | Fixed; UJ9.5-b2 added |
| 2 | R8.2 left the search-loading state undefined, untestable and with no failure path (both) | Major | Fixed in R8.2 and R8.10a. No upper bound on loading time is set; it waits for a measurement on the slowest supported Mac |
| 3 | F73 left writes other than a scan's save without a state (both) | Major | Fixed in R1.10 |
| 4 | E36's actions had no rule (both) | Major | Fixed in R7.3j |
| 5 | Collection Mode R8.8 and Import E44 omitted the locked file (both; E44 product lens) | Major | Fixed |
| 6 | F34 left the retry window, a second refusal, and End or Quit while locked undefined (engineer) | Major | Fixed in Device R5.10, R5.11 and R5.18 |
| 7 | R3.3 omitted the run's scope, the wait for an open session, mid-run readings, close and crash, and R5.5f's repair (both) | Major | Fixed to match ADR-0003 §6 |
| 8 | Exports had no form for the updating mark (both) | Major | Fixed as a notice before writing, Export R1.1u and E1h, under F36 |
| 9 | F78 did not say what the control does during a session (both) | Major | Fixed in Capture R1.3 |
| 10 | E36 vouched for changes the other app may have made; Device E34 said "collection" (both) | Minor | Fixed |
| 11 | The lock could not be injected (product) | Minor | Fixed in Device R6.13 |
| 12 | Delete-undo leftovers that read as live v1 text (both) | Minor | Seven fixed or reworded; the rest moved to their own post-lock item |
| 13 | Stale OQ 17 and OQ 10 text, missing status lines (both) | Minor, Nit | Fixed |
| 14 | The plan lacked LOCK_RETRY_WINDOW and wording for a refused save in slice 1 (engineer) | Minor | Fixed in the plan |

## Round 2

Both lenses checked the round 1 fixes: no Blockers. All findings were accepted and fixed.

| # | Finding | Severity |
| :--- | :--- | :--- |
| 15 | A lock could still block End or Quit outside a halt, and Device R5.11 disagreed with Capture R3.4 and Device R5.1 (both) | Major |
| 16 | A refused import was both E36 and E44 (both) | Major |
| 17 | No outcome when the save fails while Quit waits for it (engineer) | Major |
| 18 | The export notice told a user with an open session to wait for an update that could not finish (both) | Major |
| 19 | The post-lock item was not updated as the log claimed (both) | Major |
| 20 | E37 could send a user with an existing collection file to start an empty second one (both) | Minor |
| 21 | Resume capture was not disabled with no device chosen; the switch was missing from R1.11; the lockout during a save had no end; F76 had no test; search-loading text had no copy entry; wording in E34, E36 and E44 (both) | Minor |

## Round 3

The engineering lens confirmed every fix: no Blockers or Majors, all fences aligned. It corrected the post-lock list of undo leftovers. Peer review closed 2026-12-29.

## The owner's eight defaults

The owner approved eight defaults on 2026-12-29 for cases the specs did not cover. They landed as Capture F80, Data Foundation F75–F78 and Device F35. The other two changed no row: a Mac going to sleep mid-swatch is already Capture R3.4 with Device R5.15, and a moved or missing file already has Capture E26 and Device E28.

## For the owner

Details the review needed that the owner has not seen before. Each stands unless the owner changes it:

1. Ending a session or quitting while another app holds the file goes ahead; if the end could not be recorded, the next launch offers to resume.
2. An export taken while colors are updating goes ahead with the earlier values and says so first.
3. While All items search loads, the list stays unfiltered by what was typed.
4. The samples-per-row control is disabled during a session, with "End the session to change this."
5. If the first file's location already holds a file of that name, the app offers to open it.
6. The wording of Data Foundation E37, Device E35 and Export E1h.
