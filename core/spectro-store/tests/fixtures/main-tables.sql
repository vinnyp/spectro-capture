-- The file's tables (ADR-0003 §2, §3). Development format: see the plan's KTD7.
-- Uses only what SQLite 3.43.2 can read: STRICT tables, indexes and triggers.
--
-- Conventions
--   * AUTOINCREMENT keeps an ID from ever being reused.
--   * Times are UTC text: 2026-12-29T18:04:05.123Z.
--   * Unknown is NULL, never an empty string or a placeholder.
--   * Spectra are JSON arrays of numbers, one per band from start_nm to end_nm.
--   * An item's canonical value is its reading with is_current = 1 and quarantined = 0.
--   * collection.scan_mode, illuminant and observer are the settings colors are shown under.
--     While a recalculation runs, the requested ones are on derivation_run; the switch copies
--     them here. Each item's color is therefore:
--
--       SELECT i.code, d.* FROM item i JOIN collection c ON c.id = i.collection_id
--       LEFT JOIN reading r ON r.item_id = i.id AND r.is_current = 1 AND r.quarantined = 0
--       LEFT JOIN derived_set d ON d.reading_id = r.id AND d.state = 'live'
--           AND d.scan_mode = c.scan_mode
--
--   * Never write with OR REPLACE: it deletes rows without running the triggers below unless
--     recursive_triggers is on, and an item's history goes with it even then.

CREATE TABLE comparison_data (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    unicode_version TEXT NOT NULL
) STRICT;

-- Collections and items ------------------------------------------------------

CREATE TABLE collection (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    name_key TEXT NOT NULL UNIQUE CHECK (name_key <> ''),
    samples_per_row INTEGER NOT NULL DEFAULT 3 CHECK (samples_per_row BETWEEN 1 AND 5),
    scan_mode TEXT NOT NULL DEFAULT 'M1' CHECK (scan_mode IN ('M0', 'M1', 'M2')),
    scan_mode_set_by TEXT NOT NULL DEFAULT 'user' CHECK (scan_mode_set_by IN ('user', 'import')),
    illuminant TEXT NOT NULL DEFAULT 'D50',
    observer TEXT NOT NULL DEFAULT '2',
    -- The row the next session opens at. NULL means the first pending row.
    remembered_item_id INTEGER REFERENCES item (id) ON DELETE SET NULL,
    remembered_in_review INTEGER NOT NULL DEFAULT 0 CHECK (remembered_in_review IN (0, 1)),
    created_at TEXT NOT NULL CHECK (created_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z')
) STRICT;

CREATE INDEX collection_remembered_item ON collection (remembered_item_id);

CREATE TABLE item (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    collection_id INTEGER NOT NULL REFERENCES collection (id) ON DELETE CASCADE,
    -- Queue order. Ties, which an insert may leave for a moment, are broken by id.
    position INTEGER NOT NULL,
    code TEXT NOT NULL,
    code_key TEXT NOT NULL CHECK (code_key <> ''),
    name TEXT CHECK (name <> ''),
    alternate_code TEXT CHECK (alternate_code <> ''),
    alternate_name TEXT CHECK (alternate_name <> ''),
    state TEXT NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'captured', 'set_aside')),
    -- A set-aside row the user chose to leave that way.
    settled INTEGER NOT NULL DEFAULT 0 CHECK (settled IN (0, 1)),
    CHECK (settled = 0 OR state = 'set_aside'),
    UNIQUE (collection_id, code_key)
) STRICT;

CREATE INDEX item_queue ON item (collection_id, position, id);

CREATE TRIGGER collection_remembers_own_item
BEFORE UPDATE OF remembered_item_id ON collection
WHEN NEW.remembered_item_id IS NOT NULL
    AND NOT EXISTS (
        SELECT 1 FROM item WHERE id = NEW.remembered_item_id AND collection_id = NEW.id
    )
BEGIN
    SELECT RAISE(ABORT, 'remembered item belongs to another collection');
END;

-- Not a CHECK: that would block the deletion that clears the row.
CREATE TRIGGER collection_forgets_review_mark
AFTER UPDATE OF remembered_item_id ON collection
WHEN NEW.remembered_item_id IS NULL AND NEW.remembered_in_review = 1
BEGIN
    UPDATE collection SET remembered_in_review = 0 WHERE id = NEW.id;
END;

CREATE TRIGGER item_stays_in_collection
BEFORE UPDATE OF id, collection_id ON item
WHEN NEW.id IS NOT OLD.id OR NEW.collection_id IS NOT OLD.collection_id
BEGIN
    SELECT RAISE(ABORT, 'an item keeps its ID and collection');
END;

-- Capture sessions -------------------------------------------------------------

CREATE TABLE session (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    collection_id INTEGER NOT NULL REFERENCES collection (id) ON DELETE CASCADE,
    kind TEXT NOT NULL DEFAULT 'bulk' CHECK (kind IN ('bulk', 'one_row')),
    status TEXT NOT NULL CHECK (status IN ('active', 'interrupted', 'ended', 'complete')),
    -- The interrupted session this one resumed.
    previous_session_id INTEGER UNIQUE REFERENCES session (id) DEFERRABLE INITIALLY DEFERRED,
    -- Set on an interrupted session once another resumes it.
    resumed INTEGER NOT NULL DEFAULT 0 CHECK (resumed IN (0, 1)),
    samples_per_row INTEGER NOT NULL CHECK (samples_per_row BETWEEN 1 AND 5),
    scan_mode TEXT NOT NULL CHECK (scan_mode IN ('M0', 'M1', 'M2')),
    device_kind TEXT NOT NULL CHECK (device_kind IN ('live', 'simulated')),
    device_model TEXT NOT NULL,
    device_serial TEXT NOT NULL,
    device_firmware TEXT,
    started_at TEXT NOT NULL CHECK (started_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z'),
    ended_at TEXT CHECK (ended_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z'),
    -- Actual capturing only, this session alone.
    elapsed_ms INTEGER NOT NULL DEFAULT 0 CHECK (elapsed_ms >= 0),
    guard_count INTEGER NOT NULL DEFAULT 0 CHECK (guard_count >= 0),
    CHECK (resumed = 0 OR status = 'interrupted'),
    CHECK (status <> 'active' OR ended_at IS NULL),
    CHECK (status NOT IN ('ended', 'complete') OR ended_at IS NOT NULL)
) STRICT;

CREATE INDEX session_collection ON session (collection_id);
CREATE UNIQUE INDEX session_one_active ON session (status) WHERE status = 'active';
CREATE UNIQUE INDEX session_one_to_resume ON session (collection_id)
    WHERE status = 'interrupted' AND kind = 'bulk' AND resumed = 0;

CREATE TRIGGER session_resumes_own_collection
BEFORE INSERT ON session
WHEN NEW.previous_session_id IS NOT NULL
    AND NOT EXISTS (
        SELECT 1 FROM session
        WHERE id = NEW.previous_session_id AND collection_id = NEW.collection_id
    )
BEGIN
    SELECT RAISE(ABORT, 'the earlier session belongs to another collection');
END;

CREATE TRIGGER session_links_are_fixed
BEFORE UPDATE OF id, collection_id, previous_session_id ON session
BEGIN
    SELECT RAISE(ABORT, 'a session keeps its collection and its earlier session');
END;

-- Readings ---------------------------------------------------------------------

CREATE TABLE reading (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    item_id INTEGER NOT NULL REFERENCES item (id) ON DELETE CASCADE,
    session_id INTEGER REFERENCES session (id) DEFERRABLE INITIALLY DEFERRED,
    sequence INTEGER NOT NULL CHECK (sequence >= 1),
    is_current INTEGER NOT NULL CHECK (is_current IN (0, 1)),
    -- The reading that was current when this one landed.
    predecessor_id INTEGER REFERENCES reading (id) DEFERRABLE INITIALLY DEFERRED,
    reason TEXT NOT NULL CHECK (
        reason IN ('initial', 're-measurement', 'correction', 'correction-unconfirmed', 'restore')
    ),
    never_true INTEGER NOT NULL DEFAULT 0 CHECK (never_true IN (0, 1)),
    quarantined INTEGER NOT NULL DEFAULT 0 CHECK (quarantined IN (0, 1)),
    measured_at TEXT NOT NULL CHECK (measured_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z'),
    recorded_at TEXT NOT NULL CHECK (recorded_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z'),
    device_kind TEXT NOT NULL CHECK (device_kind IN ('live', 'simulated', 'imported')),
    device_model TEXT,
    device_serial TEXT,
    device_firmware TEXT,
    -- NULL for an imported reading: it has no samples to average.
    averaging_basis TEXT CHECK (averaging_basis IN ('spectra', 'colors')),
    averaging_version INTEGER,
    -- Largest color difference of any sample from the mean. NULL with one sample.
    spread REAL CHECK (spread >= 0),
    spread_statistic TEXT,
    spread_scan_mode TEXT CHECK (spread_scan_mode IN ('M0', 'M1', 'M2')),
    spread_illuminant TEXT,
    spread_observer TEXT,
    agreement TEXT CHECK (agreement IN ('agrees', 'disagrees', 'recorded_only')),
    UNIQUE (item_id, sequence),
    CHECK ((averaging_basis IS NULL) = (averaging_version IS NULL)),
    CHECK (device_kind = 'imported' OR averaging_basis IS NOT NULL),
    CHECK (device_kind = 'imported' OR (device_model IS NOT NULL AND device_serial IS NOT NULL)),
    CHECK (device_kind <> 'imported' OR (averaging_basis IS NULL AND spread IS NULL)),
    CHECK (
        (spread IS NULL) = (spread_statistic IS NULL)
        AND (spread IS NULL) = (spread_scan_mode IS NULL)
        AND (spread IS NULL) = (spread_illuminant IS NULL)
        AND (spread IS NULL) = (spread_observer IS NULL)
        AND (spread IS NULL) = (agreement IS NULL)
    )
) STRICT;

CREATE UNIQUE INDEX reading_one_current ON reading (item_id) WHERE is_current = 1;
CREATE INDEX reading_predecessor ON reading (predecessor_id);
CREATE INDEX reading_session ON reading (session_id);

-- One row per scan mode: the mean of a scanned set, or an imported reading's own values.
CREATE TABLE reading_value (
    reading_id INTEGER NOT NULL REFERENCES reading (id) ON DELETE CASCADE,
    scan_mode TEXT NOT NULL CHECK (scan_mode IN ('M0', 'M1', 'M2')),
    start_nm REAL,
    end_nm REAL,
    step_nm REAL CHECK (step_nm > 0),
    spectrum TEXT,
    -- Only when the instrument gives colors instead of curves.
    xyz_x REAL,
    xyz_y REAL,
    xyz_z REAL,
    -- The reference those colors, or an imported file's own colors, were worked out under.
    illuminant TEXT,
    observer TEXT,
    PRIMARY KEY (reading_id, scan_mode),
    CHECK (
        (spectrum IS NULL) = (start_nm IS NULL)
        AND (spectrum IS NULL) = (end_nm IS NULL)
        AND (spectrum IS NULL) = (step_nm IS NULL)
    ),
    CHECK ((xyz_x IS NULL) = (xyz_y IS NULL) AND (xyz_x IS NULL) = (xyz_z IS NULL)),
    CHECK (spectrum IS NOT NULL OR xyz_x IS NOT NULL),
    CHECK (
        spectrum IS NULL
        OR (
            json_valid(spectrum)
            AND json_type(spectrum) = 'array'
            AND json_array_length(spectrum) = CAST(round((end_nm - start_nm) / step_nm) AS INTEGER) + 1
            -- Numbers only: no text, null, true, false or nested list.
            AND spectrum NOT GLOB '*[^][0-9eE+., -]*'
            AND substr(spectrum, 2) NOT GLOB '*[[]*'
        )
    )
) STRICT;

-- What became of each try at a row. Only 'refused' and 'disagreed' count as failed attempts.
-- 'set_aside' is a row skipped or flagged partway; 'discarded' is a late or cut-short scan.
CREATE TABLE attempt (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id INTEGER NOT NULL REFERENCES session (id) DEFERRABLE INITIALLY DEFERRED,
    item_id INTEGER NOT NULL REFERENCES item (id) ON DELETE CASCADE,
    outcome TEXT NOT NULL CHECK (
        outcome IN ('captured', 'refused', 'disagreed', 'set_aside', 'discarded')
    ),
    cause TEXT,
    reading_id INTEGER UNIQUE REFERENCES reading (id) DEFERRABLE INITIALLY DEFERRED,
    occurred_at TEXT NOT NULL CHECK (occurred_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z'),
    CHECK (outcome <> 'captured' OR reading_id IS NOT NULL),
    CHECK ((outcome IN ('captured', 'disagreed')) = (cause IS NULL))
) STRICT;

CREATE INDEX attempt_session ON attempt (session_id);
CREATE INDEX attempt_item ON attempt (item_id);

-- One measurement as the instrument gave it: part of a reading, or kept from a failed attempt.
CREATE TABLE sample (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    reading_id INTEGER REFERENCES reading (id) ON DELETE CASCADE,
    attempt_id INTEGER REFERENCES attempt (id) ON DELETE CASCADE,
    ordinal INTEGER NOT NULL CHECK (ordinal BETWEEN 1 AND 5),
    measured_at TEXT NOT NULL CHECK (measured_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z'),
    CHECK ((reading_id IS NULL) <> (attempt_id IS NULL)),
    UNIQUE (reading_id, ordinal),
    UNIQUE (attempt_id, ordinal)
) STRICT;

CREATE TABLE sample_value (
    sample_id INTEGER NOT NULL REFERENCES sample (id) ON DELETE CASCADE,
    scan_mode TEXT NOT NULL CHECK (scan_mode IN ('M0', 'M1', 'M2')),
    start_nm REAL,
    end_nm REAL,
    step_nm REAL CHECK (step_nm > 0),
    spectrum TEXT,
    xyz_x REAL,
    xyz_y REAL,
    xyz_z REAL,
    illuminant TEXT,
    observer TEXT,
    PRIMARY KEY (sample_id, scan_mode),
    CHECK (
        (spectrum IS NULL) = (start_nm IS NULL)
        AND (spectrum IS NULL) = (end_nm IS NULL)
        AND (spectrum IS NULL) = (step_nm IS NULL)
    ),
    CHECK ((xyz_x IS NULL) = (xyz_y IS NULL) AND (xyz_x IS NULL) = (xyz_z IS NULL)),
    CHECK (spectrum IS NOT NULL OR xyz_x IS NOT NULL),
    CHECK (
        spectrum IS NULL
        OR (
            json_valid(spectrum)
            AND json_type(spectrum) = 'array'
            AND json_array_length(spectrum) = CAST(round((end_nm - start_nm) / step_nm) AS INTEGER) + 1
            -- Numbers only: no text, null, true, false or nested list.
            AND spectrum NOT GLOB '*[^][0-9eE+., -]*'
            AND substr(spectrum, 2) NOT GLOB '*[[]*'
        )
    )
) STRICT;

-- Derived colors -----------------------------------------------------------------

CREATE TABLE derivation_run (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    collection_id INTEGER NOT NULL REFERENCES collection (id) ON DELETE CASCADE,
    scan_mode TEXT NOT NULL CHECK (scan_mode IN ('M0', 'M1', 'M2')),
    illuminant TEXT NOT NULL,
    observer TEXT NOT NULL,
    derivation_version INTEGER NOT NULL,
    state TEXT NOT NULL CHECK (state IN ('running', 'switched', 'abandoned')),
    requested_at TEXT NOT NULL CHECK (requested_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z')
) STRICT;

CREATE INDEX derivation_run_collection ON derivation_run (collection_id);
CREATE UNIQUE INDEX derivation_run_one_running ON derivation_run (collection_id)
    WHERE state = 'running';

CREATE TABLE derived_set (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    reading_id INTEGER NOT NULL REFERENCES reading (id) ON DELETE CASCADE,
    scan_mode TEXT NOT NULL CHECK (scan_mode IN ('M0', 'M1', 'M2')),
    -- NULL when worked out as the reading was saved, outside any recalculation.
    run_id INTEGER REFERENCES derivation_run (id) DEFERRABLE INITIALLY DEFERRED,
    state TEXT NOT NULL CHECK (state IN ('pending', 'live', 'superseded', 'unreadable')),
    -- Why there are no values, such as a scan mode the reading was not taken in.
    absent_reason TEXT CHECK (absent_reason IN ('no_measurement', 'no_reference')),
    illuminant TEXT,
    observer TEXT,
    derivation_version INTEGER NOT NULL,
    xyz_x REAL, xyz_y REAL, xyz_z REAL,
    lab_l REAL, lab_a REAL, lab_b REAL,
    lch_l REAL, lch_c REAL, lch_h REAL,
    luv_l REAL, luv_u REAL, luv_v REAL,
    -- Not clamped. hsl comes from the clipped color.
    srgb_r REAL, srgb_g REAL, srgb_b REAL,
    hsl_h REAL, hsl_s REAL, hsl_l REAL,
    -- 1 when this color falls outside sRGB. Says nothing about any display.
    gamut_clipped INTEGER CHECK (gamut_clipped IN (0, 1)),
    CHECK (
        (absent_reason IS NULL) = (
            illuminant IS NOT NULL AND observer IS NOT NULL
            AND xyz_x IS NOT NULL AND xyz_y IS NOT NULL AND xyz_z IS NOT NULL
            AND lab_l IS NOT NULL AND lab_a IS NOT NULL AND lab_b IS NOT NULL
            AND lch_l IS NOT NULL AND lch_c IS NOT NULL AND lch_h IS NOT NULL
            AND luv_l IS NOT NULL AND luv_u IS NOT NULL AND luv_v IS NOT NULL
            AND srgb_r IS NOT NULL AND srgb_g IS NOT NULL AND srgb_b IS NOT NULL
            AND hsl_h IS NOT NULL AND hsl_s IS NOT NULL AND hsl_l IS NOT NULL
            AND gamut_clipped IS NOT NULL
        )
        OR state = 'unreadable'
    ),
    CHECK (
        absent_reason IS NULL
        OR state = 'unreadable'
        OR coalesce(
            xyz_x, xyz_y, xyz_z, lab_l, lab_a, lab_b, lch_l, lch_c, lch_h, luv_l, luv_u, luv_v,
            srgb_r, srgb_g, srgb_b, hsl_h, hsl_s, hsl_l, gamut_clipped
        ) IS NULL
    ),
    CHECK (state <> 'pending' OR run_id IS NOT NULL)
) STRICT;

CREATE INDEX derived_set_reading ON derived_set (reading_id);
CREATE INDEX derived_set_run ON derived_set (run_id);
CREATE UNIQUE INDEX derived_set_one_live ON derived_set (reading_id, scan_mode)
    WHERE state = 'live';
CREATE UNIQUE INDEX derived_set_one_pending ON derived_set (reading_id, scan_mode, run_id)
    WHERE state = 'pending';

-- A measurement is written once ------------------------------------------------------
-- Deleting an item removes its readings: by the time the cascade reaches a reading, its item
-- is already gone. Deleting a reading by itself is refused.

CREATE TRIGGER reading_is_immutable
BEFORE UPDATE OF id, item_id, session_id, sequence, predecessor_id, measured_at, recorded_at,
    device_kind, device_model, device_serial, device_firmware, averaging_basis, averaging_version,
    spread, spread_statistic, spread_scan_mode, spread_illuminant, spread_observer, agreement
ON reading
BEGIN
    SELECT RAISE(ABORT, 'a saved reading cannot be changed');
END;

-- UPDATE OF id does not see a change made through the name rowid.
CREATE TRIGGER reading_keeps_its_id
BEFORE UPDATE ON reading
WHEN NEW.id IS NOT OLD.id
BEGIN
    SELECT RAISE(ABORT, 'a saved reading cannot be changed');
END;

CREATE TRIGGER reading_marks_move_forward
BEFORE UPDATE OF is_current, never_true, quarantined ON reading
WHEN NEW.is_current > OLD.is_current
    OR NEW.never_true < OLD.never_true
    OR NEW.quarantined < OLD.quarantined
BEGIN
    SELECT RAISE(ABORT, 'a reading mark cannot be reversed');
END;

CREATE TRIGGER reading_reason_is_answered_once
BEFORE UPDATE OF reason ON reading
WHEN NOT (
    OLD.reason = 'correction-unconfirmed' AND NEW.reason IN ('correction', 're-measurement')
)
BEGIN
    SELECT RAISE(ABORT, 'only an unanswered correction can be answered');
END;

CREATE TRIGGER reading_predecessor_is_same_item
BEFORE INSERT ON reading
WHEN NEW.predecessor_id IS NOT NULL
    AND NOT EXISTS (
        SELECT 1 FROM reading WHERE id = NEW.predecessor_id AND item_id = NEW.item_id
    )
BEGIN
    SELECT RAISE(ABORT, 'the earlier reading belongs to another item');
END;

CREATE TRIGGER reading_session_is_same_collection
BEFORE INSERT ON reading
WHEN NEW.session_id IS NOT NULL
    AND NOT EXISTS (
        SELECT 1 FROM session JOIN item ON item.collection_id = session.collection_id
        WHERE session.id = NEW.session_id AND item.id = NEW.item_id
    )
BEGIN
    SELECT RAISE(ABORT, 'the session belongs to another collection');
END;

CREATE TRIGGER reading_is_never_deleted
BEFORE DELETE ON reading
WHEN EXISTS (SELECT 1 FROM item WHERE id = OLD.item_id)
BEGIN
    SELECT RAISE(ABORT, 'a saved reading cannot be deleted');
END;

CREATE TRIGGER reading_value_is_immutable
BEFORE UPDATE ON reading_value
BEGIN
    SELECT RAISE(ABORT, 'a saved reading cannot be changed');
END;

CREATE TRIGGER reading_value_is_never_deleted
BEFORE DELETE ON reading_value
WHEN EXISTS (SELECT 1 FROM reading WHERE id = OLD.reading_id)
BEGIN
    SELECT RAISE(ABORT, 'a saved reading cannot be deleted');
END;

CREATE TRIGGER attempt_links_match
BEFORE INSERT ON attempt
WHEN NOT EXISTS (
        SELECT 1 FROM session JOIN item ON item.collection_id = session.collection_id
        WHERE session.id = NEW.session_id AND item.id = NEW.item_id
    )
    OR (
        NEW.reading_id IS NOT NULL
        AND NOT EXISTS (
            SELECT 1 FROM reading WHERE id = NEW.reading_id AND item_id = NEW.item_id
        )
    )
BEGIN
    SELECT RAISE(ABORT, 'the attempt mixes items or collections');
END;

CREATE TRIGGER attempt_is_immutable
BEFORE UPDATE ON attempt
BEGIN
    SELECT RAISE(ABORT, 'a recorded attempt cannot be changed');
END;

CREATE TRIGGER attempt_is_never_deleted
BEFORE DELETE ON attempt
WHEN EXISTS (SELECT 1 FROM item WHERE id = OLD.item_id)
BEGIN
    SELECT RAISE(ABORT, 'an attempt is kept with its item');
END;

CREATE TRIGGER sample_is_immutable
BEFORE UPDATE ON sample
BEGIN
    SELECT RAISE(ABORT, 'a saved sample cannot be changed');
END;

CREATE TRIGGER sample_is_never_deleted
BEFORE DELETE ON sample
WHEN EXISTS (SELECT 1 FROM reading WHERE id = OLD.reading_id)
    OR EXISTS (SELECT 1 FROM attempt WHERE id = OLD.attempt_id)
BEGIN
    SELECT RAISE(ABORT, 'a saved sample cannot be deleted');
END;

CREATE TRIGGER sample_value_is_immutable
BEFORE UPDATE ON sample_value
BEGIN
    SELECT RAISE(ABORT, 'a saved sample cannot be changed');
END;

CREATE TRIGGER sample_value_is_never_deleted
BEFORE DELETE ON sample_value
WHEN EXISTS (SELECT 1 FROM sample WHERE id = OLD.sample_id)
BEGIN
    SELECT RAISE(ABORT, 'a saved sample cannot be deleted');
END;

-- A derived set's values are fixed too. Only its state moves on.
CREATE TRIGGER derived_set_values_are_fixed
BEFORE UPDATE OF id, reading_id, scan_mode, run_id, absent_reason, illuminant, observer,
    derivation_version, xyz_x, xyz_y, xyz_z, lab_l, lab_a, lab_b, lch_l, lch_c, lch_h,
    luv_l, luv_u, luv_v, srgb_r, srgb_g, srgb_b, hsl_h, hsl_s, hsl_l, gamut_clipped
ON derived_set
BEGIN
    SELECT RAISE(ABORT, 'a derived color set cannot be changed');
END;

CREATE TRIGGER derived_set_state_moves_forward
BEFORE UPDATE OF state ON derived_set
WHEN NEW.state <> OLD.state
    AND (NEW.state = 'pending' OR (NEW.state = 'live' AND OLD.state <> 'pending'))
BEGIN
    SELECT RAISE(ABORT, 'a derived color set cannot go back');
END;

CREATE TRIGGER derived_set_is_kept
BEFORE DELETE ON derived_set
WHEN OLD.state <> 'pending' AND EXISTS (SELECT 1 FROM reading WHERE id = OLD.reading_id)
BEGIN
    SELECT RAISE(ABORT, 'a derived color set is kept with its reading');
END;
