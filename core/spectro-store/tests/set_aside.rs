#![forbid(unsafe_code)]
use spectro_catalog::*;
use spectro_store::*;
mod common;
use common::*;

fn sql(dir: &tempfile::TempDir) -> rusqlite::Connection {
    rusqlite::Connection::open(dir.path().join("test.spectro")).unwrap()
}

#[test]
fn set_aside_keeps_attempt_samples_and_lists_settled_rows_in_queue_order() {
    let (dir, mut w, c, items, s) = setup();
    let samples = reading(items[0], s).samples;
    let result = w
        .set_aside(
            s,
            items[0],
            SetAsideCause::SkippedMidSet,
            &samples[..2],
            10,
            T,
        )
        .unwrap();
    assert_eq!(result.status, SessionStatus::Active);
    assert_eq!(result.remembered_item_id, Some(items[1]));
    let conn = sql(&dir);
    let (outcome, cause, reading_id): (String, String, Option<i64>) = conn
        .query_row("SELECT outcome,cause,reading_id FROM attempt", [], |r| {
            Ok((r.get(0)?, r.get(1)?, r.get(2)?))
        })
        .unwrap();
    assert_eq!(
        (outcome.as_str(), cause.as_str(), reading_id),
        ("set_aside", "skipped_mid_set", None)
    );
    for (n, sample) in samples[..2].iter().enumerate() {
        let (at, spectrum, x, y, z): (String,String,f64,f64,f64) = conn.query_row("SELECT s.measured_at,v.spectrum,v.xyz_x,v.xyz_y,v.xyz_z FROM sample s JOIN sample_value v ON v.sample_id=s.id WHERE s.ordinal=?1 AND s.attempt_id=(SELECT id FROM attempt)", [(n+1) as i64], |r| Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?,r.get(4)?))).unwrap();
        assert_eq!(at, sample.measured_at);
        let values: Vec<f64> = serde_json::from_str(&spectrum).unwrap();
        assert_eq!(
            values.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
            sample.values[0]
                .spectrum
                .as_ref()
                .unwrap()
                .values
                .iter()
                .map(|v| v.to_bits())
                .collect::<Vec<_>>()
        );
        assert_eq!([x, y, z], sample.values[0].xyz.unwrap());
    }
    w.set_aside(s, items[1], SetAsideCause::FlaggedDamaged, &[], 11, T)
        .unwrap();
    w.leave_set_aside(s, items[0], 12, T).unwrap();
    let rows = w.reader().unwrap().set_aside_list(c).unwrap();
    assert_eq!(
        rows,
        vec![
            SetAsideRow {
                item_id: items[0],
                code: "A".into(),
                name: None,
                settled: true,
                latest_cause: SetAsideCause::SkippedMidSet,
                attempts: 1,
                samples_kept: 2
            },
            SetAsideRow {
                item_id: items[1],
                code: "B".into(),
                name: None,
                settled: false,
                latest_cause: SetAsideCause::FlaggedDamaged,
                attempts: 1,
                samples_kept: 0
            },
        ]
    );
    assert_eq!(
        w.reader().unwrap().collection(c).unwrap().items[0].state,
        ItemState::SetAside
    );
    conn.execute("INSERT INTO attempt(session_id,item_id,outcome,cause,occurred_at) VALUES(?1,?2,'set_aside','future_cause',?3)", rusqlite::params![s,items[1],T]).unwrap();
    assert!(w.reader().unwrap().set_aside_list(c).is_err());
}

#[test]
fn flagged_reading_is_unchanged_history_and_rescan_is_initial_with_next_sequence() {
    let (dir, mut w, c, items, s) = setup();
    let input = reading(items[0], s);
    let saved = w.save_set(&input, 10).unwrap();
    let r = w.reader().unwrap();
    let mut original = r.reading_record(saved.reading_id).unwrap();
    let remembered = r.collection(c).unwrap().remembered_item_id;
    let result = w.flag_after_capture(s, items[0], 11, T).unwrap();
    assert_eq!(result.remembered_item_id, remembered);
    let flagged: (String, Option<i64>) = sql(&dir)
        .query_row(
            "SELECT cause,reading_id FROM attempt WHERE outcome='set_aside'",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!(flagged, ("flagged_after_capture".into(), None));
    original.is_current = false;
    assert_eq!(r.reading_record(saved.reading_id).unwrap(), original);
    assert_eq!(
        r.set_aside_list(c).unwrap()[0].latest_cause,
        SetAsideCause::FlaggedAfterCapture
    );
    assert_eq!(r.set_aside_list(c).unwrap()[0].attempts, 2);
    assert_eq!(r.set_aside_list(c).unwrap()[0].samples_kept, 3);
    assert!(r.canonical_colors(c).unwrap()[0].1.is_none());
    w.choose_review(s, Some(items[0]), 12, T).unwrap();
    let next = w.save_set(&input, 13).unwrap();
    let record = r.reading_record(next.reading_id).unwrap();
    assert_eq!(record.sequence, 2);
    assert_eq!(record.reason, "initial");
    assert!(record.is_current);
    assert!(record.predecessor_id.is_none());
    assert_eq!(record.measurement, input);
    assert_eq!(r.reading_record(saved.reading_id).unwrap(), original);
    assert_eq!(r.collection(c).unwrap().items[0].state, ItemState::Captured);
}

#[test]
fn review_save_returns_to_unselected_list_and_last_decision_completes() {
    let (_dir, mut w, c, items, s) = setup();
    for &item in &items {
        w.set_aside(
            s,
            item,
            SetAsideCause::SkippedMidSet,
            &reading(item, s).samples[..1],
            1,
            T,
        )
        .unwrap();
    }
    w.choose_review(s, Some(items[0]), 2, T).unwrap();
    let saved = w.save_set(&reading(items[0], s), 3).unwrap();
    let result = saved.progress;
    assert_eq!(result.status, SessionStatus::Active);
    // The place in the queue stays; only the review mark goes once the swatch is captured.
    assert_eq!(result.remembered_item_id, Some(items[0]));
    let collection = w.reader().unwrap().collection(c).unwrap();
    assert!(!collection.remembered_in_review);
    assert_eq!(
        opening_target(&collection.items, collection.remembered_item_id),
        QueueTarget::SetAside
    );
    let record = w
        .reader()
        .unwrap()
        .reading_record(saved.reading_id)
        .unwrap();
    assert_eq!(record.reason, "initial");
    assert_eq!(record.sequence, 1);
    let result = w.leave_set_aside(s, items[1], 4, T).unwrap();
    assert_eq!(result.status, SessionStatus::Complete);
    assert_eq!(result.remembered_item_id, None);
    let r = w.reader().unwrap();
    assert_eq!(r.session(s).unwrap().ended_at.as_deref(), Some(T));
    assert!(!r.collection(c).unwrap().remembered_in_review);
}

#[test]
fn last_pending_save_does_not_complete_while_set_aside_is_undecided() {
    let (_dir, mut w, c, items, s) = setup();
    w.set_aside(s, items[0], SetAsideCause::FlaggedDamaged, &[], 1, T)
        .unwrap();
    let result = w.save_set(&reading(items[1], s), 2).unwrap().progress;
    assert_eq!(result.status, SessionStatus::Active);
    assert_eq!(result.remembered_item_id, None);
    // Nothing was selected in the review, so nothing is marked.
    assert!(
        !w.reader()
            .unwrap()
            .collection(c)
            .unwrap()
            .remembered_in_review
    );
    assert_eq!(
        w.leave_set_aside(s, items[0], 3, T).unwrap().status,
        SessionStatus::Complete
    );
}

#[test]
fn leaving_all_only_settles_undecided_rows_and_preserves_pending_target() {
    let (dir, mut w, c, items, s) = setup();
    let more = w.create_collection("Unused", &rows(), T).unwrap();
    let conn = sql(&dir);
    conn.execute("INSERT INTO item(collection_id,position,code,code_key,state) VALUES(?1,2,'C','c','pending')",[c]).unwrap();
    w.set_aside(s, items[0], SetAsideCause::FlaggedDamaged, &[], 1, T)
        .unwrap();
    w.set_aside(s, items[1], SetAsideCause::FlaggedDamaged, &[], 2, T)
        .unwrap();
    w.leave_set_aside(s, items[0], 3, T).unwrap();
    let before = dump(&conn);
    let result = w.leave_all_set_aside(s, 3, T).unwrap();
    assert_eq!(result.status, SessionStatus::Active);
    assert!(result.remembered_item_id.is_some());
    let after = dump(&conn);
    for ((table, old), (other, new)) in before.iter().zip(&after) {
        assert_eq!(table, other);
        let mut expected = old.clone();
        if table == "item" {
            let row = expected
                .iter_mut()
                .find(|row| row[0] == format!("Integer({})", items[1]))
                .unwrap();
            assert_eq!(row[9], "Integer(0)");
            row[9] = "Integer(1)".into();
        }
        assert_eq!(&expected, new, "{table}");
    }
    let r = w.reader().unwrap();
    assert!(r.set_aside_list(c).unwrap().iter().all(|row| row.settled));
    assert!(
        r.collection(more)
            .unwrap()
            .items
            .iter()
            .all(|row| row.state == ItemState::Pending)
    );
    let changes: i64 = conn
        .query_row(
            "SELECT count(*) FROM item WHERE state='set_aside' AND settled=1",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(changes, 2);
}

#[test]
fn skip_wraps_and_only_pending_row_returns_itself_without_attempts() {
    let (dir, mut w, _c, items, s) = setup();
    assert_eq!(
        w.skip_pending(s, items[0], 1, T)
            .unwrap()
            .remembered_item_id,
        Some(items[1])
    );
    assert_eq!(
        w.skip_pending(s, items[1], 2, T)
            .unwrap()
            .remembered_item_id,
        Some(items[0])
    );
    w.save_set(&reading(items[0], s), 3).unwrap();
    assert_eq!(
        w.skip_pending(s, items[1], 4, T)
            .unwrap()
            .remembered_item_id,
        Some(items[1])
    );
    assert_eq!(
        sql(&dir)
            .query_row("SELECT count(*) FROM attempt", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        1
    );
}

fn dump(conn: &rusqlite::Connection) -> Vec<(String, Vec<Vec<String>>)> {
    let mut stmt = conn
        .prepare("SELECT name FROM sqlite_schema WHERE type='table' ORDER BY name")
        .unwrap();
    let names = stmt
        .query_map([], |r| r.get::<_, String>(0))
        .unwrap()
        .collect::<rusqlite::Result<Vec<_>>>()
        .unwrap();
    names
        .into_iter()
        .map(|name| {
            let mut stmt = conn
                .prepare(&format!(
                    "SELECT * FROM \"{}\" ORDER BY rowid",
                    name.replace('"', "\"\"")
                ))
                .unwrap();
            let columns = stmt.column_count();
            let rows = stmt
                .query_map([], |r| {
                    (0..columns)
                        .map(|i| {
                            r.get::<_, rusqlite::types::Value>(i)
                                .map(|v| format!("{v:?}"))
                        })
                        .collect::<rusqlite::Result<Vec<_>>>()
                })
                .unwrap()
                .collect::<rusqlite::Result<Vec<_>>>()
                .unwrap();
            (name, rows)
        })
        .collect()
}

#[derive(Clone, Copy, Debug)]
enum Action {
    Aside,
    Flag,
    Skip,
    Review,
    ReviewNone,
    Leave,
    LeaveAll,
    Save,
}
fn prepare(action: Action, w: &mut Writer, items: &[i64], s: i64) {
    match action {
        Action::Flag => {
            w.save_set(&reading(items[0], s), 1).unwrap();
        }
        Action::Review | Action::ReviewNone | Action::Leave | Action::LeaveAll | Action::Save => {
            w.set_aside(
                s,
                items[0],
                SetAsideCause::SkippedMidSet,
                &reading(items[0], s).samples[..2],
                1,
                T,
            )
            .unwrap();
            if matches!(action, Action::ReviewNone | Action::Save) {
                w.choose_review(s, Some(items[0]), 1, T).unwrap();
            }
        }
        _ => {}
    }
}
fn apply(
    action: Action,
    w: &mut Writer,
    items: &[i64],
    s: i64,
    elapsed: i64,
) -> spectro_store::Result<WriteProgress> {
    match action {
        Action::Aside => w.set_aside(
            s,
            items[0],
            SetAsideCause::SkippedMidSet,
            &reading(items[0], s).samples[..2],
            elapsed,
            T,
        ),
        Action::Flag => w.flag_after_capture(s, items[0], elapsed, T),
        Action::Skip => w.skip_pending(s, items[0], elapsed, T),
        Action::Review => w.choose_review(s, Some(items[0]), elapsed, T),
        Action::ReviewNone => w.choose_review(s, None, elapsed, T),
        Action::Leave => w.leave_set_aside(s, items[0], elapsed, T),
        Action::LeaveAll => w.leave_all_set_aside(s, elapsed, T),
        Action::Save => w
            .save_set(&reading(items[0], s), elapsed)
            .map(|r| r.progress),
    }
}
const ACTIONS: [Action; 8] = [
    Action::Aside,
    Action::Flag,
    Action::Skip,
    Action::Review,
    Action::ReviewNone,
    Action::Leave,
    Action::LeaveAll,
    Action::Save,
];

#[test]
fn wrong_states_and_inactive_or_foreign_sessions_refuse_without_changes() {
    let (dir, mut w, c, items, s) = setup();
    let conn = sql(&dir);
    let before = dump(&conn);
    assert!(matches!(
        w.flag_after_capture(s, items[0], 1, T),
        Err(Error::WrongItemState)
    ));
    assert!(matches!(
        w.leave_set_aside(s, items[0], 1, T),
        Err(Error::WrongItemState)
    ));
    assert!(matches!(
        w.choose_review(s, Some(items[0]), 1, T),
        Err(Error::WrongItemState)
    ));
    assert!(matches!(
        w.leave_all_set_aside(s, 1, T),
        Err(Error::WrongItemState)
    ));
    assert_eq!(dump(&conn), before);
    w.set_aside(s, items[0], SetAsideCause::FlaggedDamaged, &[], 5, T)
        .unwrap();
    let before = dump(&conn);
    assert!(matches!(
        w.set_aside(s, items[0], SetAsideCause::FlaggedDamaged, &[], 6, T),
        Err(Error::WrongItemState)
    ));
    assert!(matches!(
        w.skip_pending(s, items[0], 6, T),
        Err(Error::WrongItemState)
    ));
    assert_eq!(dump(&conn), before);
    w.leave_set_aside(s, items[0], 6, T).unwrap();
    let before = dump(&conn);
    assert!(matches!(
        w.leave_set_aside(s, items[0], 7, T),
        Err(Error::WrongItemState)
    ));
    assert_eq!(dump(&conn), before);
    let other = w.create_collection("Other", &rows(), T).unwrap();
    let foreign = w.reader().unwrap().collection(other).unwrap().items[0].id;
    let before = dump(&conn);
    for action in ACTIONS
        .into_iter()
        .filter(|a| !matches!(a, Action::ReviewNone))
    {
        assert!(
            apply(action, &mut w, &[foreign], s, 7).is_err(),
            "{action:?}"
        );
        // Collection-wide operations address the session's collection; no unsettled rows remain.
        assert_eq!(dump(&conn), before, "{action:?}");
    }
    assert_eq!(
        w.reader().unwrap().collection(c).unwrap().items[1].state,
        ItemState::Pending
    );
    w.end_session(s, 7, 0, T).unwrap();
    let before = dump(&conn);
    for action in ACTIONS {
        assert!(
            matches!(
                apply(action, &mut w, &items, s, 8),
                Err(Error::SessionNotActive)
            ),
            "{action:?}"
        );
        assert_eq!(dump(&conn), before, "{action:?}");
    }
}

#[test]
fn every_write_rejects_backwards_elapsed_and_sample_validation_is_atomic() {
    for action in ACTIONS {
        let (dir, mut w, _c, items, s) = setup();
        prepare(action, &mut w, &items, s);
        // Advance elapsed without changing row state.
        w.choose_review(s, None, 10, T).unwrap();
        let before = dump(&sql(&dir));
        assert!(apply(action, &mut w, &items, s, 9).is_err(), "{action:?}");
        assert_eq!(dump(&sql(&dir)), before, "{action:?}");
    }
    let (dir, mut w, _c, items, s) = setup();
    let mut samples = reading(items[0], s).samples;
    samples.push(samples[0].clone());
    let before = dump(&sql(&dir));
    assert!(
        w.set_aside(s, items[0], SetAsideCause::FlaggedDamaged, &samples, 1, T)
            .is_err()
    );
    samples.truncate(1);
    samples[0].raw_payload = Some(vec![1]);
    assert!(matches!(
        w.set_aside(s, items[0], SetAsideCause::FlaggedDamaged, &samples, 1, T),
        Err(Error::RawPayloadUnsupported)
    ));
    samples[0].raw_payload = None;
    samples[0].values[0].xyz = Some([f64::NAN, 0., 0.]);
    assert!(
        w.set_aside(s, items[0], SetAsideCause::FlaggedDamaged, &samples, 1, T)
            .is_err()
    );
    assert_eq!(dump(&sql(&dir)), before);
}

#[cfg(feature = "test-controls")]
#[test]
fn every_step_of_every_write_rolls_back_a_full_table_dump() {
    for action in ACTIONS {
        let (dir, mut w, _c, items, s) = setup();
        prepare(action, &mut w, &items, s);
        let before = dump(&sql(&dir));
        let mut steps = vec![
            SaveStep::Elapsed,
            SaveStep::RememberedRow,
            SaveStep::Completion,
            SaveStep::BeforeCommit,
        ];
        match action {
            Action::Aside => {
                steps.extend([SaveStep::Attempt, SaveStep::ItemState]);
                for n in 0..2 {
                    steps.extend([SaveStep::Sample(n), SaveStep::SampleValue(n, 0)]);
                }
            }
            Action::Flag => {
                steps.extend([SaveStep::Reading, SaveStep::Attempt, SaveStep::ItemState])
            }
            Action::Leave | Action::LeaveAll => steps.push(SaveStep::ItemState),
            Action::Save => steps = SaveStep::for_reading(&reading(items[0], s)),
            _ => {}
        }
        for step in steps {
            w.fail_next_save_at(step);
            assert!(
                matches!(apply(action,&mut w,&items,s,20),Err(Error::Injected(actual)) if actual==step),
                "{action:?} {step:?}"
            );
            assert_eq!(dump(&sql(&dir)), before, "{action:?} {step:?}");
        }
    }
}

#[cfg(feature = "test-controls")]
#[test]
fn both_commit_faults_report_durable_outcomes_for_every_write() {
    for action in ACTIONS {
        for (fault, expected) in [
            (CommitFault::BeforeCommit, CommitOutcome::Unknown),
            (CommitFault::AfterCommit, CommitOutcome::Saved),
        ] {
            let (dir, mut w, _c, items, s) = setup();
            prepare(action, &mut w, &items, s);
            let before = dump(&sql(&dir));
            w.fail_next_commit(fault);
            assert!(
                matches!(apply(action,&mut w,&items,s,20),Err(Error::Commit{outcome,..}) if outcome==expected),
                "{action:?} {fault:?}"
            );
            if expected == CommitOutcome::Unknown {
                assert_eq!(dump(&sql(&dir)), before);
            } else {
                assert_ne!(dump(&sql(&dir)), before);
            }
        }
    }
}

#[test]
fn unchanged_main_tables_accept_every_new_write() {
    for action in ACTIONS {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("test.spectro");
        let conn = rusqlite::Connection::open(&path).unwrap();
        // This frozen fixture is the schema from the base commit, not the build's schema.
        conn.execute_batch(include_str!("fixtures/main-tables.sql"))
            .unwrap();
        conn.pragma_update(None, "application_id", APPLICATION_ID)
            .unwrap();
        conn.pragma_update(None, "user_version", -1).unwrap();
        conn.execute(
            "INSERT INTO comparison_data VALUES(1,?1)",
            [UNICODE_VERSION],
        )
        .unwrap();
        drop(conn);
        let mut w = Writer::open(&path, &dir.path().join("owner")).unwrap();
        let c = w.create_collection("Test", &rows(), T).unwrap();
        let items = w
            .reader()
            .unwrap()
            .collection(c)
            .unwrap()
            .items
            .iter()
            .map(|i| i.id)
            .collect::<Vec<_>>();
        let s = w.start_session(c, &device(), T).unwrap().id;
        prepare(action, &mut w, &items, s);
        apply(action, &mut w, &items, s, 20).unwrap();
        assert_eq!(w.settings().unwrap().user_version, -1);
    }
}

#[test]
fn floor_reader_reads_set_aside_evidence_and_flagged_history() {
    let bin = match std::env::var_os("SQLITE_FLOOR_BIN") {
        Some(bin) => bin,
        None if std::env::var_os("CI").is_some() => panic!("CI must supply SQLITE_FLOOR_BIN"),
        None => {
            eprintln!("SQLITE_FLOOR_BIN absent: floor-reader check not run");
            return;
        }
    };
    let version = std::process::Command::new(&bin)
        .arg("--version")
        .output()
        .unwrap();
    assert!(version.status.success());
    assert!(String::from_utf8_lossy(&version.stdout).starts_with("3.43.2 "));
    let (dir, mut w, _c, items, s) = setup();
    w.set_aside(
        s,
        items[0],
        SetAsideCause::SkippedMidSet,
        &reading(items[0], s).samples[..2],
        1,
        T,
    )
    .unwrap();
    w.save_set(&reading(items[1], s), 2).unwrap();
    w.flag_after_capture(s, items[1], 3, T).unwrap();
    drop(w);
    let result=std::process::Command::new(bin).arg("-readonly").arg("-bail").arg(dir.path().join("test.spectro")).arg("PRAGMA integrity_check; PRAGMA foreign_key_check; SELECT state,settled FROM item ORDER BY position,id; SELECT cause FROM attempt WHERE outcome='set_aside' ORDER BY id; SELECT is_current FROM reading; SELECT count(*) FROM sample; SELECT count(*) FROM sample_value;").output().unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    assert_eq!(
        String::from_utf8(result.stdout).unwrap(),
        "ok\nset_aside|0\nset_aside|0\nskipped_mid_set\nflagged_after_capture\n0\n5\n5\n"
    );
}

#[test]
fn save_refuses_captured_state_without_a_current_reading() {
    let (dir, mut w, _c, items, s) = setup();
    let conn = sql(&dir);
    conn.execute("UPDATE item SET state='captured' WHERE id=?1", [items[0]])
        .unwrap();
    let before = dump(&conn);
    assert!(matches!(
        w.save_set(&reading(items[0], s), 1),
        Err(Error::WrongItemState)
    ));
    assert_eq!(dump(&conn), before);
}

#[test]
fn only_set_aside_rows_reopen_into_review_and_last_review_save_completes() {
    let (_dir, mut w, c, items, s) = setup();
    for &item in &items {
        w.set_aside(s, item, SetAsideCause::FlaggedDamaged, &[], 1, T)
            .unwrap();
    }
    w.interrupt_session(s, 2, 0).unwrap();
    let resumed = w.start_session(c, &device(), T).unwrap();
    let collection = w.reader().unwrap().collection(c).unwrap();
    assert_eq!(
        opening_target(&collection.items, collection.remembered_item_id),
        QueueTarget::SetAside
    );
    w.choose_review(resumed.id, Some(items[0]), 1, T).unwrap();
    let c1 = w.reader().unwrap().collection(c).unwrap();
    assert_eq!(c1.remembered_item_id, Some(items[0]));
    assert!(c1.remembered_in_review);
    w.choose_review(resumed.id, None, 1, T).unwrap();
    let c1 = w.reader().unwrap().collection(c).unwrap();
    assert_eq!(c1.remembered_item_id, Some(items[0]));
    assert!(c1.remembered_in_review);
    w.leave_set_aside(resumed.id, items[1], 2, T).unwrap();
    w.choose_review(resumed.id, Some(items[0]), 3, T).unwrap();
    let saved = w.save_set(&reading(items[0], resumed.id), 4).unwrap();
    assert_eq!(saved.progress.status, SessionStatus::Complete);
    assert_eq!(saved.progress.remembered_item_id, None);
    assert!(
        !w.reader()
            .unwrap()
            .collection(c)
            .unwrap()
            .remembered_in_review
    );
}

#[cfg(feature = "test-controls")]
#[test]
fn final_decision_faults_preserve_active_session_and_undecided_rows() {
    for action in [Action::Leave, Action::LeaveAll, Action::Save] {
        let (dir, mut w, _c, items, s) = setup();
        w.set_aside(s, items[0], SetAsideCause::FlaggedDamaged, &[], 1, T)
            .unwrap();
        w.save_set(&reading(items[1], s), 2).unwrap();
        w.choose_review(s, Some(items[0]), 3, T).unwrap();
        let before = dump(&sql(&dir));
        let mut steps = vec![
            SaveStep::ItemState,
            SaveStep::Elapsed,
            SaveStep::RememberedRow,
            SaveStep::Completion,
            SaveStep::BeforeCommit,
        ];
        if matches!(action, Action::Save) {
            steps = SaveStep::for_reading(&reading(items[0], s));
        }
        for step in steps {
            w.fail_next_save_at(step);
            assert!(
                matches!(apply(action, &mut w, &items, s, 4), Err(Error::Injected(_))),
                "{action:?} {step:?}"
            );
            assert_eq!(dump(&sql(&dir)), before, "{action:?} {step:?}");
        }
        assert_eq!(
            apply(action, &mut w, &items, s, 4).unwrap().status,
            SessionStatus::Complete
        );
    }
}

#[cfg(feature = "test-controls")]
#[test]
fn commit_reconciliation_does_not_mistake_existing_rows_for_a_saved_write() {
    for action in ACTIONS.into_iter().filter(|a| !matches!(a, Action::Skip)) {
        for (fault, expected) in [
            (CommitFault::BeforeCommit, CommitOutcome::Unknown),
            (CommitFault::AfterCommit, CommitOutcome::Saved),
        ] {
            let (dir, mut w, _c, items, s) = setup();
            prepare(action, &mut w, &items, s);
            // Opening the review changes nothing but the time.
            let elapsed = w.reader().unwrap().session(s).unwrap().elapsed_ms
                + i64::from(matches!(action, Action::ReviewNone));
            let before = dump(&sql(&dir));
            w.fail_next_commit(fault);
            assert!(
                matches!(apply(action,&mut w,&items,s,elapsed),Err(Error::Commit{outcome,..}) if outcome==expected),
                "{action:?} {fault:?}"
            );
            if expected == CommitOutcome::Unknown {
                assert_eq!(dump(&sql(&dir)), before);
            } else {
                assert_ne!(dump(&sql(&dir)), before);
            }
        }
    }
}

#[test]
fn saving_a_waiting_row_after_leaving_the_review_returns_to_the_queue() {
    let (_dir, mut w, c, items, s) = setup();
    let other = w
        .create_collection(
            "Three",
            &[
                rows(),
                vec![NewItem {
                    code: "C".into(),
                    ..rows()[0].clone()
                }],
            ]
            .concat(),
            T,
        )
        .unwrap();
    w.end_session(s, 0, 0, T).unwrap();
    assert_ne!(c, other);
    let s = w.start_session(other, &device(), T).unwrap().id;
    let items3: Vec<i64> = w
        .reader()
        .unwrap()
        .collection(other)
        .unwrap()
        .items
        .iter()
        .map(|i| i.id)
        .collect();
    assert!(!items3.contains(&items[0]));
    w.set_aside(
        s,
        items3[0],
        SetAsideCause::SkippedMidSet,
        &reading(items3[0], s).samples[..1],
        1,
        T,
    )
    .unwrap();
    w.choose_review(s, None, 2, T).unwrap();
    w.interrupt_session(s, 2, 0).unwrap();
    let s = w.start_session(other, &device(), T).unwrap().id;
    let progress = w.save_set(&reading(items3[1], s), 1).unwrap().progress;
    assert_eq!(progress.remembered_item_id, Some(items3[2]));
    assert!(
        !w.reader()
            .unwrap()
            .collection(other)
            .unwrap()
            .remembered_in_review
    );
}

#[test]
fn a_settled_row_can_be_chosen_and_scanned_again() {
    let (_dir, mut w, c, items, s) = setup();
    for &item in &items {
        w.set_aside(s, item, SetAsideCause::FlaggedDamaged, &[], 1, T)
            .unwrap();
    }
    w.leave_set_aside(s, items[0], 2, T).unwrap();
    let chosen = w.choose_review(s, Some(items[0]), 3, T).unwrap();
    assert_eq!(chosen.remembered_item_id, Some(items[0]));
    let progress = w.save_set(&reading(items[0], s), 4).unwrap().progress;
    assert_eq!(progress.status, SessionStatus::Active);
    let collection = w.reader().unwrap().collection(c).unwrap();
    assert_eq!(collection.items[0].state, ItemState::Captured);
    assert!(!collection.remembered_in_review);
}

#[test]
fn completion_progress_contains_its_transaction_summary() {
    let (_dir, mut w, _collection, items, session) = setup();
    w.save_set(&reading(items[0], session), 20).unwrap();
    let saved = w.save_set(&reading(items[1], session), 42).unwrap();
    let summary = saved.progress.summary.unwrap();
    assert_eq!(summary.captured, 2);
    assert_eq!(summary.elapsed_ms, 42);
    assert_eq!(summary.chain_captured, 2);
}
