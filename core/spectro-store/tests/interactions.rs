#![forbid(unsafe_code)]
use spectro_store::*;
mod common;
use common::*;

fn entry() -> Interaction {
    Interaction {
        session_id: None,
        elapsed_ms: 10,
        recorded_at: T.into(),
        version: "takeover".into(),
        step: Some(9),
        kind: "press".into(),
        action: Some("scan".into()),
        input: Some("key".into()),
        surface: Some("capture".into()),
        outcome: Some("rejected".into()),
        reason: Some("paused".into()),
        item_id: None,
        target_item_id: None,
        needed: None,
        waiting: true,
    }
}
fn connection(dir: &tempfile::TempDir) -> rusqlite::Connection {
    rusqlite::Connection::open(dir.path().join("test.spectro")).unwrap()
}
fn exists(c: &rusqlite::Connection) -> bool {
    c.query_row(
        "SELECT count(*) FROM sqlite_schema WHERE name='seam_interaction'",
        [],
        |r| r.get::<_, i64>(0),
    )
    .unwrap()
        == 1
}
#[test]
fn first_nonempty_write_creates_only_the_optional_table_and_keeps_the_version() {
    let (dir, mut w, _, _, _) = setup();
    let c = connection(&dir);
    assert!(!exists(&c));
    w.record_interactions(&[]).unwrap();
    assert!(!exists(&c));
    let before: i64 = c
        .query_row("PRAGMA user_version", [], |r| r.get(0))
        .unwrap();
    let mut first = entry();
    first.kind = "step_started".into();
    first.needed = Some(vec!["scan".into(), "resume".into()]);
    w.record_interactions(&[first, entry()]).unwrap();
    assert!(exists(&c));
    assert_eq!(before, DEVELOPMENT_VERSION as i64);
    assert_eq!(
        c.query_row("PRAGMA user_version", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        before
    );
    assert_eq!(
        c.query_row("SELECT count(*) FROM seam_interaction", [], |r| r
            .get::<_, i64>(0))
            .unwrap(),
        2
    );
    assert_eq!(
        c.query_row("SELECT needed FROM seam_interaction WHERE id=1", [], |r| {
            r.get::<_, String>(0)
        })
        .unwrap(),
        r#"["scan","resume"]"#
    );
    assert_eq!(
        c.query_row(
            "SELECT strict FROM pragma_table_list WHERE name='seam_interaction'",
            [],
            |r| r.get::<_, i64>(0)
        )
        .unwrap(),
        1
    );
}
#[test]
fn constraints_reject_invalid_values_and_rollback_the_whole_batch_including_creation() {
    let (dir, mut w, _, _, _) = setup();
    let c = connection(&dir);
    let mut bad = vec![];
    for field in ["version", "kind", "input", "outcome"] {
        let mut e = entry();
        match field {
            "version" => e.version = "unknown".into(),
            "kind" => e.kind = "unknown".into(),
            "input" => e.input = Some("unknown".into()),
            _ => e.outcome = Some("unknown".into()),
        }
        bad.push(e);
    }
    for step in [0, 19] {
        let mut e = entry();
        e.step = Some(step);
        bad.push(e);
    }
    let mut e = entry();
    e.elapsed_ms = -1;
    bad.push(e);
    let mut e = entry();
    e.recorded_at = "2026-12-31T00:00:00Z".into();
    bad.push(e);
    for e in bad {
        assert!(w.record_interactions(&[entry(), e]).is_err());
        assert!(!exists(&c));
    }
    w.record_interactions(&[entry()]).unwrap();
    for sql in [
        "UPDATE seam_interaction SET waiting=2",
        "UPDATE seam_interaction SET needed='{}'",
        "UPDATE seam_interaction SET needed='invalid'",
        "UPDATE seam_interaction SET elapsed_ms='text'",
    ] {
        assert!(c.execute(sql, []).is_err(), "{sql}");
    }
    let mut e = entry();
    e.kind = "wrong".into();
    assert!(w.record_interactions(&[entry(), e]).is_err());
    assert_eq!(
        c.query_row("SELECT count(*) FROM seam_interaction", [], |r| r
            .get::<_, i64>(0))
            .unwrap(),
        1
    );
}
#[cfg(feature = "test-controls")]
#[test]
fn every_write_step_rolls_back_creation_and_existing_entries() {
    for existing in [false, true] {
        for step in [
            SaveStep::Reading,
            SaveStep::Sample(0),
            SaveStep::Sample(1),
            SaveStep::BeforeCommit,
        ] {
            let (dir, mut w, _, _, _) = setup();
            if existing {
                w.record_interactions(&[entry()]).unwrap();
            }
            w.fail_next_save_at(step);
            assert!(
                w.record_interactions(&[entry(), entry()]).is_err(),
                "{step:?}"
            );
            let c = connection(&dir);
            assert_eq!(exists(&c), existing);
            if existing {
                assert_eq!(
                    c.query_row("SELECT count(*) FROM seam_interaction", [], |r| r
                        .get::<_, i64>(0))
                        .unwrap(),
                    1
                );
            }
        }
    }
}

#[test]
fn tally_reads_a_complete_run_written_by_the_store_without_changing_the_file() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("run.spectro");
    let mut w = Writer::create_with_lock(&path, &dir.path().join("owner")).unwrap();
    let mut e = entry();
    e.kind = "run_started".into();
    e.step = None;
    e.elapsed_ms = 0;
    let mut entries = vec![e.clone()];
    for step in 1..=18 {
        e.kind = "step_started".into();
        e.step = Some(step);
        e.elapsed_ms = step * 1000;
        e.needed = Some(vec!["scan".into(), "resume".into()]);
        entries.push(e.clone());
        e.kind = "press".into();
        e.elapsed_ms += 100;
        e.needed = None;
        entries.push(e.clone());
        e.kind = "step_ended".into();
        e.elapsed_ms += 400;
        entries.push(e.clone());
    }
    e.kind = "run_finished".into();
    e.step = None;
    e.elapsed_ms = 19000;
    entries.push(e);
    w.record_interactions(&entries).unwrap();
    w.close().unwrap();
    let before = std::fs::read(&path).unwrap();
    let script =
        std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../scripts/tally-seam-runs");
    let output = std::process::Command::new("python3")
        .arg(script)
        .arg("--json")
        .arg(&path)
        .output()
        .unwrap();
    assert!(
        output.status.code() == Some(1),
        "{}{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    let data: serde_json::Value = serde_json::from_slice(&output.stdout).unwrap();
    assert!(
        data["tie_break"]["reason"]
            .as_str()
            .unwrap()
            .starts_with("no result")
    );
    assert_eq!(data["runs"][0]["slips"], 18);
    assert_eq!(data["runs"][0]["lookups"]["12"]["steps"], 1);
    assert_eq!(data["runs"][0]["lookups"]["18"]["seconds"], 0.5);
    assert_eq!(data["runs"][0]["complete"], true);
    assert_eq!(before, std::fs::read(&path).unwrap());
}

#[test]
fn floor_reader_reads_the_optional_table() {
    let bin = match std::env::var_os("SQLITE_FLOOR_BIN") {
        Some(bin) => bin,
        None if std::env::var_os("CI").is_some() => panic!("CI must supply SQLITE_FLOOR_BIN"),
        None => return,
    };
    let version = std::process::Command::new(&bin)
        .arg("--version")
        .output()
        .unwrap();
    assert!(String::from_utf8_lossy(&version.stdout).starts_with("3.43.2 "));
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("floor.spectro");
    let mut writer = Writer::create_with_lock(&path, &dir.path().join("owner")).unwrap();
    let mut first = entry();
    first.needed = Some(vec!["scan".into()]);
    writer.record_interactions(&[first]).unwrap();
    writer.close().unwrap();
    let output = std::process::Command::new(bin).args(["-readonly", "-bail"]).arg(path).arg("PRAGMA integrity_check; SELECT version,step,kind,json_array_length(needed),waiting FROM seam_interaction;").output().unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(
        String::from_utf8(output.stdout).unwrap(),
        "ok\ntakeover|9|press|1|1\n"
    );
}

fn contents(c: &rusqlite::Connection) -> Vec<(String, Vec<Vec<String>>)> {
    let tables = c.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND name <> 'seam_interaction' ORDER BY name").unwrap().query_map([], |r| r.get::<_, String>(0)).unwrap().collect::<rusqlite::Result<Vec<_>>>().unwrap();
    tables
        .into_iter()
        .map(|table| {
            let mut statement = c
                .prepare(&format!("SELECT * FROM \"{table}\" ORDER BY rowid"))
                .unwrap();
            let columns = statement.column_count();
            let rows = statement
                .query_map([], |r| {
                    Ok((0..columns)
                        .map(|i| format!("{:?}", r.get_ref(i).unwrap()))
                        .collect())
                })
                .unwrap()
                .collect::<rusqlite::Result<Vec<Vec<String>>>>()
                .unwrap();
            (table, rows)
        })
        .collect()
}
#[test]
fn successful_and_failed_batches_leave_every_other_table_unchanged() {
    let (dir, mut writer, _, _, _) = setup();
    let connection = connection(&dir);
    let before = contents(&connection);
    writer.record_interactions(&[entry()]).unwrap();
    assert_eq!(before, contents(&connection));
    let mut bad = entry();
    bad.kind = "invalid".into();
    assert!(writer.record_interactions(&[entry(), bad]).is_err());
    assert_eq!(before, contents(&connection));
}

#[cfg(feature = "test-controls")]
#[test]
fn confirmed_interaction_commit_is_success_and_is_not_retried() {
    let (dir, mut writer, _, _, _) = setup();
    writer.fail_next_commit(CommitFault::AfterCommit);
    writer.record_interactions(&[entry(), entry()]).unwrap();
    assert_eq!(
        connection(&dir)
            .query_row("SELECT count(*) FROM seam_interaction", [], |r| r
                .get::<_, i64>(0))
            .unwrap(),
        2
    );
}

#[test]
fn recording_refuses_a_locked_writer_immediately_and_restores_its_timeout() {
    let (dir, mut writer, _, _, _) = setup();
    let c = connection(&dir);
    // A save after this must still wait for a briefly locked file.
    let settings = writer.settings().unwrap().integers;
    c.execute_batch("BEGIN IMMEDIATE").unwrap();
    let before = std::time::Instant::now();
    assert!(writer.record_interactions(&[entry()]).is_err());
    assert!(before.elapsed() < std::time::Duration::from_millis(200));
    assert_eq!(writer.settings().unwrap().integers, settings);
    c.execute_batch("ROLLBACK").unwrap();
    writer.record_interactions(&[entry()]).unwrap();
    assert_eq!(writer.settings().unwrap().integers, settings);
}
