# ADR-0003: Storage — the file, its history, and how deleted text leaves it

**Status:** Accepted (2026-12-29)
**Date:** 2026-12-29
**Depends on:** [ADR-0001](0001-rust-core-swiftui-shell.md), [ADR-0005](0005-module-layout-and-runtime.md) (one writer thread, the coordinator), [ADR-0006](0006-minimum-macos-version.md) (macOS 15.0)
**Evidence:** [storage spike](../briefs/storage-spike-results.md); [Data Foundation PRD](../product/data-foundation/prd-data-foundation.md) and its decisions F1–F73; the ADR-0003 inputs in the [decision queue](README.md#decision-queue) and [post-lock list](../product/post-lock.md)

## Context

The app keeps everything in one SQLite file that belongs to the user. This format is hard to change later, because it will exist inside files the project cannot reach. The PRDs set the behavior. Four demands shape the design most:

- A saved reading survives a power loss, and history is never overwritten (Data Foundation R1.10, R2.3).
- Deleted or replaced text leaves the file's bytes, not only its query results (R6.2a).
- Anyone can read the file with a plain `sqlite3` tool, without this app (R1.2, R7.1).
- A save never waits on a read (Data Foundation F60–F63).

## Decision

### 1. SQLite itself

- **The app ships its own SQLite,** bundled through `rusqlite` and pinned. It never uses the macOS system library, which did not issue a full flush in the spike. The version is never older than 3.55.0: 3.43.2 left some deleted text behind in the review's fuzz test even with `secure_delete` on. That fuzz test runs in CI.
- **Settings on the writer connection:** WAL, `synchronous=FULL`, `fullfsync=ON`, `checkpoint_fullfsync=ON`, `secure_delete=ON`, `temp_store=MEMORY`, `foreign_keys=ON`, `recursive_triggers=ON`, `trusted_schema=OFF`, automatic checkpoints off. They are read back at every open, and the file does not open for writing if one is wrong.
- **Lowest reader version (`SQLITE_READER_FLOOR`): 3.43.2,** the version reported for macOS 15.0. The owner ratified this value with this ADR. The schema uses only features that version reads: `STRICT` tables, ordinary and partial indexes, and triggers. It uses no generated columns, full-text tables or app-defined functions.
- **`ANALYZE` and `PRAGMA optimize` are banned** by a CI check, because the statistics they store can keep deleted text.
- **Connections:** one writer, two readers for browsing, and a separate reader for each export or Save a copy.
- No production file-access layer is needed, so `spectro-store-vfs` stays test-only.

### 2. What the file holds

| Group | Tables | Notes |
|---|---|---|
| Identity | SQLite's `application_id` and `user_version` | `user_version` is the file format version (R5.6), readable before anything else is interpreted |
| Collections | `collection`, `item`, `column_def`, `imported_value` | `column_def` covers built-in and imported columns, with visibility, position and the current name. One comparison key per collection is unique for codes; collection names are unique across the file |
| Readings | `reading`, `reading_value`, `sample`, `sample_value`, `payload` | `reading` holds the device snapshot, averaging basis, times, sequence, reason, predecessor and marks. The `_value` tables hold one row per scan mode, because an instrument can return several (Capture R4.5) |
| Derived colors | `derived_set`, `derivation_run` | See below and §6 |
| Capture | `session`, `attempt`, `decision` | Session chain, queue order, remembered row, set-aside records. Builds made for measuring add an `interaction` table |
| Devices | `known_device`, `halt` | Deleting a known device never touches a reading. These writes follow R1.11 like any other |
| Upkeep | `pending_wipe`, `comparison_data` | See §4 and §6 |

- **IDs are never reused,** and an item keeps its ID when its Swatch Code changes. Times are UTC text in one fixed format.
- **Spectra are JSON text arrays** beside their start, end and interval. SQLite reads them with its built-in `json_each`. Numbers read back as the same 64-bit value, and spectra are compared as numbers.
- **Vendor payloads** have an `encoding` column. v1 stores them uncompressed, and a later version can compress them without changing what old rows mean.
- **Each derived set has its own ID,** with its reading, scan mode, reference, derivation version, run and state: pending, live, superseded or unreadable. A partial unique index allows one live set per reading and scan mode, so old and damaged sets stay beside their replacements. A second one allows one pending set per reading, scan mode and run. The gamut flag follows Data Foundation R3.4. Nothing that depends on the attached display is stored.
- **Unknown is NULL,** never an empty string or placeholder.
- QC comparison records get their own table when that PRD is written.

The full table definitions are reviewed before any release writes a user's file.

### 3. Readings and history

- **A measurement is written once.** Triggers refuse a change to measured columns in `reading`, `reading_value`, `sample`, `sample_value` and `payload`, and refuse deleting a single reading. Deleting an item still removes everything under it.
- **At most one current reading per item,** enforced by a partial unique index. Replacing it takes one transaction: clear the old mark, then insert the new reading.
- **The canonical value is the current reading that is not quarantined.** The format notes say so, so an outside reader does not take a damaged value as good.
- Every form of `OR REPLACE` and `REPLACE INTO` is banned by a CI check, because it can silently delete the row it replaces. SQLite skips delete triggers for it unless `recursive_triggers` is on, so the writer turns that on too.
- Each reading stores its predecessor. Sequence is unique within an item and breaks ties between equal record times.
- The Toolkit duplicate rule (Import R6.8f) is checked in code, because restores and salvaged readings are exempt from it.
- **At open,** the app checks that every index and trigger is present. SQLite's integrity check does not.
- **Salvage** replays readings by sequence, then record time, then ID. It renumbers repeated sequences, applies R5.5d to two current readings, drops nothing readable, and lists every change it made.

### 4. How deleted text leaves the file

Every write that removes or replaces text sets `pending_wipe` in the same transaction. Clearing then runs on the writer thread, without waiting on any reader:

1. Copy the log into the file with a `PASSIVE` checkpoint until every frame is copied.
2. Empty the log with a `TRUNCATE` checkpoint and no busy wait.
3. Sync the emptied log with `F_FULLFSYNC`, because SQLite does not.
4. Unset `pending_wipe`.

- **If a reader blocks a step,** clearing gives way and saves continue. It is tried again when one of the app's reads ends, at each write start, and by the coordinator's timer.
- **If the volume is full,** `SQLITE_FULL`, a failed write, sync or truncation from a checkpoint all count as "not cleared yet". Reported free space is not trusted. When the file has to grow, a retry first tries `F_PREALLOCATE`, called through a crate with a safe interface. After a partial copy, the main file is synced so text already overwritten stays overwritten.
- **At open,** a set `pending_wipe` makes clearing run straight away. It records that a wipe is due, never what was removed.
- **A sync error at commit is not reported as "nothing changed".** The commit may already be in the log, so the app re-reads the file before saying what happened.
- The app makes its own copies with SQLite's backup API, never by cloning, so a copy shares no blocks with the original.
- **File handles.** While any connection is open, every other read or sync of the main file goes through one long-lived handle, because opening the file again and closing it would release SQLite's locks. That handle is checked against the path's file ID when opened, is never duplicated, and closes after the last connection. Size, time and ID come from `stat`. The app never opens the `-shm` file itself. Opening the log to sync it is safe, and never creates it.

### 5. When the file is renamed or moved

**From inside the app.** The coordinator stops new work, empties the log and closes the file. It goes on only if the log is then gone, which another app's read can prevent. On the same volume it renames the file. To another volume it makes a backup-API copy under a temporary name, verifies it, renames it into place, and only then removes the original. A wipe still pending travels with the copy and runs when it opens.

**From outside the app, while it is open.** SQLite keeps writing to the old name's log, so later saves are missing from the renamed file. The review also lost saves by checkpointing after another program had written to the renamed file, and every built-in check passed. The rule is therefore: **recover only when it is certain, and otherwise keep everything and stop.**

1. **Keep the log short.** When no write is waiting, the writer empties it, not only after a deletion. It touches `pending_wipe` only if a wipe was due.
2. **Check the path** before each write, again after it and before the save is reported, and when macOS reports a change. If the path no longer leads to the opened file, writing stops and the app ends its own reads.
3. **Continue under the new name** only if no log exists there, the file is unchanged since the last checkpoint, and every frame can be copied into it. Then the app closes, removes the old log files and reopens at the new path.
4. **Otherwise,** or if the file was deleted or cannot be reached, the app writes everything it can see to a new file at a place the user picks, using the backup API on the connection still open. The renamed file and the old log are left alone. If another program changed the renamed file, that copy may mix the two versions, so the app checks every row it can and labels the copy unverified.

**At open.** The app's preferences record each file's path, volume, file ID and log ID, and the file's size, modified time and header as of the last checkpoint. Before each checkpoint they also record durably that one has started, because a crash during a checkpoint changes the file. These values locate the file and say nothing about its contents. The first row that fits applies:

| What the app finds | What it does |
|---|---|
| No log under the current or the recorded name | Opens normally, even if another tool changed the file |
| No record of this file, or both IDs new | Opens normally. This covers a new Mac and a pair restored from backup |
| Same path and file ID, with its log beside it, and the recorded values match or a started checkpoint explains the difference. The log's ID may be new | Opens normally. This covers an ordinary crash |
| Same file ID under a new name, its log under the old one, and every recorded value matching | Replays the log on a copy, checks it, then reunites the two |
| Anything else, such as a new file ID beside the old log, or a file overwritten in place | Changes neither. Names the problem and offers a recovered copy |

In the last case the app reads only from copies: one of the file without the log, and one with it. Even opening the original read-only would show the log's rows as if they belonged to it. A log kept this way still holds the user's text, so the app says where it is and offers to delete it once the user has a copy they accept. If the preferences are missing, a log stranded under another name cannot be found automatically.

### 6. Colors, comparison rules and upgrades

**Recalculation (Data Foundation F72)**
- A run belongs to one collection. A change to one collection never cancels another's run. New color math starts one run per collection.
- The requested setting is stored when the user makes it. New sets are written as *pending* in small batches, which are ordinary writes and do not block capture.
- The switch is one transaction, held as an R1.11 write, and waits until no session is in flight. Until then, capture uses the newly requested scan mode and settings at once, while colors on screen keep the old ones. It first checks that every eligible reading has a pending set.
- Any reading that arrives during a run, whether scanned, imported or restored, gets both the old and new sets. Repairing one damaged set is separate and takes effect at once.
- A newer request for the same collection deletes that run's pending sets and starts again. After a crash the run resumes.
- During a color-math update, collections switch one at a time, so All items can briefly show two derivation versions. Each value carries its own version.

**Comparison keys.** Keys follow Import R2.3, using Unicode tables pinned in the app. `comparison_data` records which version the file uses. When the app has newer tables, it first works out whether any codes, column names or collection names would become equal. If none would, it recomputes all keys in one transaction, dropping the unique indexes first and recreating them before commit. If some would, the file stays on its current tables until the user resolves them. The app keeps every table version it has released for this reason. An app that does not know a file's table version opens it read-only. The same tables ship on every macOS version, so results do not depend on the system.

**Format upgrades.** The app takes and verifies a snapshot with the backup API, then runs forward-only steps in one transaction on a dedicated connection. Foreign keys are turned off *before* that transaction starts: in the review, rebuilding a table with them on deleted every sample while all of SQLite's checks passed. Before commit, row counts and content hashes are compared for every table, foreign keys are checked, and every index and trigger is confirmed present. Any unexplained difference rolls it back.

**Ownership.** A second running copy is refused through an operating-system lock on a separate file, in one location that every build of the app shares. macOS releases it if the app dies.

### 7. Search

Search scans text held in memory. No full-text index is stored: removing 1,000 deleted items' text from one took 30–162 s in the spike, and the trigram index was still over budget for one- and two-character searches. An index could be added later without changing users' data.

- **One collection (P0):** its search text loads before the first rows appear, within Collection Mode R8.1d's 1 s. At the 10,000-item ceiling this is about 40 MB, so it is expected to fit, but it has not been measured on an M1.
- **All items (P1):** the list appears first and search text loads behind it, with a short message until search is ready (owner decision, 2026-12-29; Collection Mode F225). At 100,000 items that took 1.3–6.4 s cold on an M5 Max, and holds about 400 MB of memory while in use.

## Consequences

**Positive.** Saves are fully flushed. Two current readings and rewritten measurements are refused by the file itself. The file reads with ordinary tools.

**Negative.** Each save costs about 4 ms. Bundling SQLite makes the project responsible for updating it. JSON spectra take more space than binary ones. Emptying the log often adds syncs. The rename handling is custom code around a case SQLite does not support, and sometimes it will stop and ask the user rather than recover by itself.

**Needs product copy.** Three states have no wording yet: a file that cannot open because the volume is full, a rename the app cannot safely follow, and a stranded log found at open. The post-lock list tracks them.

**Left to others.** Whether the app notices outside edits (Data Foundation OQ 14), what else a read-only file allows (OQ 18) and moving or re-reading during capture (OQ 19) stay open; none changes the format. Recording where a reading came from separately from its device kind waits for CxF import, and would be a new column. ADR-0007 must keep §5 possible, because a sandbox may block access to log files beside the user's file.

**To prove in the first store PRs, before any build is given to a user**
- §4, with a crash injected at every step, each kind of sync, growth and truncation refused, and the review's fuzz test.
- Every row of §5's table, Finder's own rename, a crash straight after it, a crash during a checkpoint, and another program writing to the renamed file.
- A table-rebuilding upgrade that keeps every row.
- Simulated power loss at any moment, keeping every reading the user was told was saved (R7.4).
- That macOS 15.0 ships SQLite 3.43.2.

**To measure at the ceilings:** search loading, the quick open check, the recalculation switch, a save waiting behind clearing, and file size. These inform Data Foundation OQ 5 and OQ 13. No M1 MacBook Air is available to the project, so they run on GitHub's hosted M1 runners (3 cores, 7 GB). Those are virtual machines, so a clear pass is good evidence and a near miss needs a real M1. The test file is generated from a fixed seed with no clock input, and two runs must produce the same content, compared by hash of the rows rather than of the file.

**What would reopen this.** A §4 or §5 proof fails; an M1 cannot load a 10,000-item collection within 1 s; or a required feature needs a newer SQLite than readers have.
