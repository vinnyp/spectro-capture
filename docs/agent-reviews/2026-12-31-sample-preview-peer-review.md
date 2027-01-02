# Peer review: sample preview and "Save and continue" (Capture F81, F82)

Two lenses, product manager and staff engineer, one round, 2026-12-31. F81 and F82 are owner decisions and were not re-argued. The fixes landed under Capture F83. They were not reviewed a second time.

| # | Finding | Severity | Disposition |
| :--- | :--- | :--- | :--- |
| 1 | Device halt copy said everything scanned was saved, false for a set not yet accepted (product) | Major | Fixed in Device E23–E26 and E30 |
| 2 | Device rows discarded only "incomplete" sets (both) | Major | Fixed in Device R5.2, R5.10, R5.15, R5.16 and four journeys |
| 3 | An average accepted through E18 was not "accepted" under R4.27 (both) | Major | Fixed in R4.27, R4.13 and M1 |
| 4 | "Skip" and "Flag" on a complete waiting set were undefined (both) | Major | Fixed in R5.5 and R5.8: the samples are kept, as mid-set |
| 5 | Re-take on a disagreeing set could not be built from E18 (both) | Major | Fixed in R4.10, R4.19 and E18 |
| 6 | Re-take during a held save was undefined (product) | Major | Fixed in R4.21 |
| 7 | UJ1-c3 named a label the control no longer shows; UJ3.2-e had no way to deliver its press (engineer) | Major | Fixed; R11.5 gains the test input |
| 8 | Missing cases: disagreeing re-take, Skip and Flag, dead time, order of empty places, held save (both) | Major | UJ3.2-h to UJ3.2-l added |
| 9 | A double press on the last sample can save the set unseen (both) | Major | Left to the owner, with the reviewers' recommendation; see F83 |
| 10 | Leftover "incomplete" and "part-finished" wording (both) | Major, Minor | Fixed in R7.5, R8.1d, M11, E23 and E42 |
| 11 | E18 said every reading is kept (engineer) | Minor | Fixed |
| 12 | Collection Mode UJ9.5-d timed its edits to a moment with no save (engineer) | Minor | Fixed |
| 13 | Sample places were specified for the capture surface only (both) | Minor | Fixed in R4.28 and R11.15d |
| 14 | The finish message said "1 swatches" (engineer) | Minor | Recorded here as fixed, but it was not; fixed in PR 34 |
| 15 | Every rejected press was announced as "Wait for this scan to finish" (engineer) | Minor | Fixed in the app |
| 16 | Sleep drops samples with no cue and nothing on screen; "Re-take" is disabled, not rejected, during a scan (engineer) | Minor | Goes in the seam-prototype plan with the discard cue |
| 17 | No metric shows how long a complete set waits or how often samples are re-taken (product) | Minor | Not adopted; revisit with dogfood data |
