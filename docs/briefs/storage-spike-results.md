# Spike results: SQLite storage on macOS (ADR-0003 evidence)

_2026-12-29. Throwaway code, run outside the repo on synthetic data. This is evidence, not a decision. Every row was observed unless it says otherwise._

**Machine:** M5 Max, 128 GB, macOS 27.3.1. It is much faster than the M1 MacBook Air (8 GB) the budgets are defined on, so a pass here does not show a pass there.
**Versions:** rusqlite 0.44.0 with bundled SQLite 3.55.0; the macOS system library, 3.54.0; upstream 3.43.2, built from source checked against its published SHA3.
**Settings:** WAL, `synchronous=FULL`, `fullfsync=ON`, `checkpoint_fullfsync=ON`, 4 KB pages. Clearing, rename and full-volume runs add `secure_delete=ON`, `temp_store=MEMORY` and `wal_autocheckpoint=0`.

## Results

| Question | Result |
|---|---|
| Does a save reach the disk? | Bundled SQLite issues `F_FULLFSYNC` for the commit, and for a checkpoint's log and main-file syncs. The system library issues the weaker `F_BARRIERFSYNC` at the same settings. A commit costs about 4 ms at the median (p95 4–8 ms) |
| Does deleted text leave the file? | Yes, after a `PASSIVE` checkpoint that copies every frame, then a `TRUNCATE`. This covered overflow, index and freelist pages. `PASSIVE` alone leaves text in the log. With `secure_delete` off or `FAST`, text stayed in the main file |
| Which readers delay that? | One that began before the delete blocks the copy. One that began after it, but before the copy, blocks only the truncation |
| How long does clearing hold a save? | On one writer connection, about 17 ms at 10,000 items and 58 ms at 100,000 (sum of the medians) |
| Search over 100,000 items × 20 columns × 200 characters (407 MB) | In memory: 2–20 ms on one thread, after a cold load of 1.3–6.4 s. SQL scan: 15–540 ms warm. FTS5 trigram: 100–320 ms for one or two characters |
| Deleting 1,000 items and clearing their text | About 1–2 s with no index. 30–162 s with FTS5 set to remove deleted text; without that setting the text stayed |
| Can two readings both be current? | A partial unique index refuses it, and so does a pointer from the item. Both work on 3.43.2. `INSERT OR REPLACE` silently deletes the old current reading under the index |
| Renaming the file while it is open | **Commits report success but go to the old name's `-wal`.** The renamed file lacks them, even after a clean close. A checkpoint on the still-open connection moves them into the renamed file. `SQLITE_FCNTL_HAS_MOVED` detects the rename |
| Another program opens the renamed file while the app still has it open | The app's later save was lost, and `integrity_check` passed |
| A different database placed at the old name after a crash | It absorbed the orphan log, lost its own rows, showed the old file's rows, and passed `integrity_check` |
| Full volume: writes | A write fails with `SQLITE_FULL` and changes nothing. A one-row delete can succeed when the log has reusable space |
| Full volume: checkpoints | An in-place copy succeeds, truncation fails with `SQLITE_IOERR_TRUNCATE`, and a copy that must grow the file fails partway with `SQLITE_FULL`. `F_PREALLOCATE` fails in microseconds, so it is a cheap retry test |
| Full volume: first open | Fails with `SQLITE_CANTOPEN` or `SQLITE_IOERR_SHMOPEN`, depending on whether `-shm` exists. The file opens intact once there is space |

## Corrections to earlier notes

- The [post-lock list](../product/post-lock.md) puts a durable delete at about 0.6 ms. That matches a barrier flush. A full flush costs about 4 ms.
- SQLite does not sync the log after truncating it. The app has to.

## Found by the follow-up database review

The reviewer ran these on the same machine, against 3.55.0 and 3.43.2.

- With `secure_delete=ON`, 3.43.2 left deleted text in 4 of 4 fuzz runs. 3.55.0 left none in 17.
- Rebuilding a table inside an upgrade with foreign keys on deleted every sample, and `foreign_key_check` and `integrity_check` passed.
- After a rename, a crash and a write by another tool, reuniting the log by file ID made the database malformed.
- Checkpointing into a renamed file that another app had written lost 36 of the app's later saves, and `integrity_check` passed.
- 200,000 numbers stored as JSON text read back exactly on both versions.

## Failed or uncertain runs

- With saves arriving continuously from a second connection, truncation came back busy in 9 of 10 tries.
- Three-byte marker searches left 7–11 matches in the search-scale delete runs. The 7 in the run with no index were coincidental bytes in b-tree cells. The extra matches in the FTS runs were not examined.
- Repeated timings varied by up to about two times.

## Not tested

Power loss; macOS 15.0 itself (that it ships SQLite 3.43.2 rests on [one secondary source](https://macosdb.com/macos/release/15.0-24A335/)); Finder's own rename; moves between volumes; external and network volumes; refused syncs; volumes with cloned blocks; a crash during clearing; an M1 Mac. Killing a process is not a power loss, so nothing here proves power-loss safety.
