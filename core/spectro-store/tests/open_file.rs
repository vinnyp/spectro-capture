#![forbid(unsafe_code)]
use spectro_store::{Error, Writer};

#[test]
fn missing_and_foreign_files_are_untouched() {
    let d = tempfile::tempdir().unwrap();
    let p = d.path().join("data");
    let lock = d.path().join("owner");
    assert!(matches!(Writer::open(&p, &lock), Err(Error::Missing)));
    assert!(!p.exists());
    for bytes in [b"".as_slice(), b"hello", b"SQLite format 3\0"] {
        std::fs::write(&p, bytes).unwrap();
        assert!(Writer::open(&p, &lock).is_err());
        assert_eq!(std::fs::read(&p).unwrap(), bytes);
        assert!(!d.path().join("data-wal").exists());
        assert!(!d.path().join("data-shm").exists());
    }
}

#[test]
fn ownership_and_identity_are_enforced() {
    let d = tempfile::tempdir().unwrap();
    let p = d.path().join("data");
    let lock = d.path().join("owner");
    let mut w = Writer::create_with_lock(&p, &lock).unwrap();
    assert!(matches!(
        Writer::open(&p, &lock),
        Err(Error::LockedByAnotherApp)
    ));
    let moved = d.path().join("moved");
    std::fs::rename(&p, &moved).unwrap();
    assert!(matches!(
        w.create_collection("A", &[], "2026-12-29T18:04:05.123Z"),
        Err(Error::FileMoved)
    ));
    std::fs::rename(&moved, &p).unwrap();
    assert!(matches!(
        w.create_collection("A", &[], "2026-12-29T18:04:05.123Z"),
        Err(Error::FileMoved)
    ));
    assert!(w.reader().is_err());
    drop(w);
    Writer::open(&p, &lock).unwrap();
}

#[test]
fn versions_and_missing_schema_objects_are_refused_without_mutation() {
    for sql in [
        "PRAGMA user_version=7",
        "DROP INDEX item_queue",
        "DROP TRIGGER reading_is_immutable",
    ] {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("data");
        let lock = d.path().join("owner");
        drop(Writer::create_with_lock(&p, &lock).unwrap());
        let c = rusqlite::Connection::open(&p).unwrap();
        c.execute_batch(sql).unwrap();
        drop(c);
        let bytes = std::fs::read(&p).unwrap();
        let result = Writer::open(&p, &lock);
        if sql.starts_with("PRAGMA") {
            assert!(matches!(result, Err(Error::NewerFormat)));
        } else {
            assert!(matches!(result, Err(Error::Damaged)));
        }
        assert_eq!(std::fs::read(&p).unwrap(), bytes);
        assert!(!d.path().join("data-wal").exists());
        assert!(!d.path().join("data-shm").exists());
    }
}

mod common;
use common::*;
use spectro_catalog::SessionStatus;
use spectro_store::CreateFailure;
#[cfg(feature = "test-controls")]
use spectro_store::LOCK_RETRY_WINDOW;
use std::time::{Duration, Instant};

#[test]
fn clean_close_removes_sidecars_and_reopen_preserves_session_progress() {
    let (d, mut w, c, items, s) = setup();
    w.save_set(&reading(items[0], s), 456).unwrap();
    // Guard count is durable too; only the test fixture writes it externally.
    let p = d.path().join("test.spectro");
    let sql = rusqlite::Connection::open(&p).unwrap();
    sql.execute("UPDATE session SET guard_count=4 WHERE id=?1", [s])
        .unwrap();
    drop(sql);
    w.close().unwrap();
    assert!(!d.path().join("test.spectro-wal").exists());
    assert!(!d.path().join("test.spectro-shm").exists());
    let w = Writer::open(&p, &d.path().join("owner")).unwrap();
    let r = w.reader().unwrap();
    let session = r.session(s).unwrap();
    assert_eq!(session.status, SessionStatus::Interrupted);
    assert_eq!((session.elapsed_ms, session.guard_count), (456, 4));
    assert_eq!(r.collection(c).unwrap().remembered_item_id, Some(items[1]));
}

#[cfg(feature = "test-controls")]
#[test]
fn sql_writer_lock_waits_only_for_the_configured_window_and_changes_nothing() {
    assert_eq!(LOCK_RETRY_WINDOW, Duration::from_secs(2));
    let (d, mut w, _, items, s) = setup();
    w.set_lock_retry_window(Duration::from_millis(70)).unwrap();
    let external = rusqlite::Connection::open(d.path().join("test.spectro")).unwrap();
    external.execute_batch("BEGIN IMMEDIATE").unwrap();
    let start = Instant::now();
    assert!(matches!(
        w.save_set(&reading(items[0], s), 1),
        Err(Error::Busy)
    ));
    assert!(start.elapsed() >= Duration::from_millis(55));
    assert!(start.elapsed() < Duration::from_millis(500));
    external.execute_batch("ROLLBACK").unwrap();
    assert_eq!(w.reader().unwrap().session(s).unwrap().elapsed_ms, 0);
    w.save_set(&reading(items[0], s), 1).unwrap();
}

#[test]
fn idle_yields_to_a_reader_then_truncates_and_syncs() {
    let (d, mut w, _, items, s) = setup();
    w.idle().unwrap();
    let p = d.path().join("test.spectro");
    let external =
        rusqlite::Connection::open_with_flags(&p, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
            .unwrap();
    external
        .execute_batch("BEGIN; SELECT * FROM collection")
        .unwrap();
    w.save_set(&reading(items[0], s), 1).unwrap();
    let log = d.path().join("test.spectro-wal");
    let start = Instant::now();
    w.idle().unwrap();
    assert!(start.elapsed() < Duration::from_millis(500));
    assert!(std::fs::metadata(&log).unwrap().len() > 0);
    external.execute_batch("ROLLBACK").unwrap();
    w.idle().unwrap();
    assert_eq!(std::fs::metadata(&log).unwrap().len(), 0);
}

#[test]
fn chosen_location_failures_do_not_leave_partial_files() {
    let d = tempfile::tempdir().unwrap();
    let lock = d.path().join("owner");
    let path = d.path().join("gone/data");
    assert!(matches!(
        Writer::create_with_lock(&path, &lock),
        Err(Error::Create(CreateFailure::PlaceGone))
    ));
    assert!(!path.exists());
    let p = d.path().join("existing");
    std::fs::write(&p, b"foreign").unwrap();
    assert!(matches!(
        Writer::create_with_lock(&p, &lock),
        Err(Error::Create(CreateFailure::NameTaken))
    ));
    assert_eq!(std::fs::read(p).unwrap(), b"foreign");
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let dir = d.path().join("readonly");
        std::fs::create_dir(&dir).unwrap();
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o500)).unwrap();
        let result = Writer::create_with_lock(&dir.join("data"), &lock);
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700)).unwrap();
        assert!(matches!(
            result,
            Err(Error::Create(CreateFailure::NoPermission))
        ));
        assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 0);
    }
}

#[test]
fn foreign_sqlite_unknown_versions_and_truncated_pages_stay_exactly_unchanged() {
    for kind in [
        "foreign",
        "version",
        "truncated",
        "bad_page",
        "table_sql",
        "index_sql",
        "trigger_sql",
        "two_current",
    ] {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("data");
        let lock = d.path().join("owner");
        if kind == "foreign" {
            let foreign = rusqlite::Connection::open(&p).unwrap();
            foreign
                .execute_batch("CREATE TABLE foreign_table(id INTEGER)")
                .unwrap();
            drop(foreign);
        } else {
            drop(Writer::create_with_lock(&p, &lock).unwrap());
            if matches!(
                kind,
                "version" | "table_sql" | "index_sql" | "trigger_sql" | "two_current"
            ) {
                let c = rusqlite::Connection::open(&p).unwrap();
                match kind {
                    "version" => { c.pragma_update(None, "user_version", -2).unwrap(); },
                    "index_sql" => c.execute_batch("DROP INDEX item_queue; CREATE INDEX item_queue ON item(code)").unwrap(),
                    "trigger_sql" => c.execute_batch("DROP TRIGGER reading_is_immutable; CREATE TRIGGER reading_is_immutable BEFORE UPDATE ON reading BEGIN SELECT 1; END").unwrap(),
                    "table_sql" => c.execute_batch("ALTER TABLE comparison_data ADD COLUMN foreign_field TEXT").unwrap(),
                    "two_current" => c.execute_batch("DROP INDEX reading_one_current; INSERT INTO collection(name,name_key,created_at) VALUES('a','a','2026-12-29T18:04:05.123Z'); INSERT INTO item(collection_id,position,code,code_key) VALUES(1,0,'a','a'); INSERT INTO reading(item_id,sequence,is_current,reason,measured_at,recorded_at,device_kind) VALUES(1,1,1,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','imported'),(1,2,1,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','imported')").unwrap(),
                    _ => unreachable!(),
                }
            } else {
                let mut bytes = std::fs::read(&p).unwrap();
                if kind == "truncated" {
                    bytes.truncate(105);
                } else {
                    bytes[100] = 0xff;
                }
                std::fs::write(&p, bytes).unwrap();
            }
        }
        let before = std::fs::read(&p).unwrap();
        let result = Writer::open(&p, &lock);
        assert!(result.is_err(), "{kind}");
        assert_eq!(std::fs::read(&p).unwrap(), before, "{kind}");
        assert!(!d.path().join("data-wal").exists(), "{kind}");
        assert!(!d.path().join("data-shm").exists(), "{kind}");
    }
}

#[test]
fn deletion_and_replacement_poison_the_writer_and_existing_readers() {
    for replace in [false, true] {
        let (d, mut w, _, items, s) = setup();
        w.save_set(&reading(items[0], s), 1).unwrap();
        w.idle().unwrap();
        let p = d.path().join("test.spectro");
        let r = w.reader().unwrap();
        let moved = d.path().join("moved");
        std::fs::rename(&p, &moved).unwrap();
        if replace {
            std::fs::write(&p, b"replacement").unwrap();
        }
        assert!(matches!(
            w.save_set(&reading(items[1], s), 2),
            Err(Error::FileMoved)
        ));
        assert!(matches!(r.collection(1), Err(Error::FileMoved)));
        assert!(w.reader().is_err());
        drop(r);
        drop(w);
        if replace {
            assert_eq!(std::fs::read(&p).unwrap(), b"replacement");
        } else {
            assert!(!p.exists());
        }
        let c = rusqlite::Connection::open_with_flags(
            &moved,
            rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY,
        )
        .unwrap();
        assert_eq!(
            c.query_row("SELECT count(*) FROM reading", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            1
        );
    }
}

#[cfg(feature = "test-controls")]
#[test]
fn rename_during_save_and_after_commit_never_report_normal_success() {
    use spectro_store::{SaveStep, set_step_observer};
    for step in [SaveStep::BeforeCommit, SaveStep::AfterCommit] {
        let (d, mut w, _, items, s) = setup();
        w.save_set(&reading(items[0], s), 1).unwrap();
        w.idle().unwrap();
        let p = d.path().join("test.spectro");
        let moved = d.path().join("moved");
        let from = p.clone();
        let to = moved.clone();
        set_step_observer(Some(Box::new(move |at| {
            if at == step {
                std::fs::rename(&from, &to).unwrap();
            }
        })));
        let result = w.save_set(&reading(items[1], s), 2);
        set_step_observer(None);
        assert!(matches!(result, Err(Error::CommittedFileMoved)));
        assert!(matches!(
            w.create_collection("later", &[], T),
            Err(Error::FileMoved)
        ));
        assert!(w.reader().is_err());
        drop(w);
        assert!(!p.exists());
        // Bring the preserved log alongside the renamed file, never open the
        // renamed main alone while SQLite still owns the old-name WAL.
        for suffix in ["-wal", "-shm"] {
            let old = d.path().join(format!("test.spectro{suffix}"));
            if old.exists() {
                std::fs::rename(old, d.path().join(format!("moved{suffix}"))).unwrap();
            }
        }
        let c = rusqlite::Connection::open_with_flags(
            &moved,
            rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY,
        )
        .unwrap();
        assert_eq!(
            c.query_row("SELECT count(*) FROM reading", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            2
        );
    }
}

#[cfg(feature = "test-controls")]
#[test]
fn wal_only_version_change_is_refused_without_touching_original_sidecars() {
    let d = tempfile::tempdir().unwrap();
    let p = d.path().join("data");
    let lock = d.path().join("owner");
    drop(Writer::create_with_lock(&p, &lock).unwrap());
    let external = rusqlite::Connection::open(&p).unwrap();
    external
        .pragma_update(None, "wal_autocheckpoint", 0)
        .unwrap();
    external.pragma_update(None, "user_version", 123).unwrap();
    let paths = [&p, &d.path().join("data-wal"), &d.path().join("data-shm")];
    let before: Vec<_> = paths.iter().map(|p| std::fs::read(p).unwrap()).collect();
    assert!(matches!(Writer::open(&p, &lock), Err(Error::NewerFormat)));
    for (p, bytes) in paths.iter().zip(before) {
        assert_eq!(std::fs::read(p).unwrap(), bytes);
    }
}

#[test]
fn unlink_never_recreates_the_path_or_allows_a_new_reader() {
    let (d, mut w, _, items, s) = setup();
    let p = d.path().join("test.spectro");
    std::fs::remove_file(&p).unwrap();
    assert!(matches!(
        w.save_set(&reading(items[0], s), 1),
        Err(Error::FileMoved)
    ));
    assert!(matches!(w.reader(), Err(Error::FileMoved)));
    drop(w);
    assert!(!p.exists());
}

#[test]
fn last_reader_closes_before_shared_handle_and_ownership_are_released() {
    let (d, w, _, _, _) = setup();
    let p = d.path().join("test.spectro");
    let lock = d.path().join("owner");
    let reader = w.reader().unwrap();
    w.close().unwrap();
    assert!(matches!(
        Writer::open(&p, &lock),
        Err(Error::LockedByAnotherApp)
    ));
    reader.collection(1).unwrap();
    drop(reader);
    assert!(!d.path().join("test.spectro-wal").exists());
    assert!(!d.path().join("test.spectro-shm").exists());
    Writer::open(&p, &lock).unwrap();
}

#[test]
fn sql_failures_have_named_causes_even_when_commit_outcome_is_uncertain() {
    use spectro_store::{CommitOutcome, WriteFailure};
    for (code, expected) in [
        (rusqlite::ffi::SQLITE_BUSY, WriteFailure::Locked),
        (rusqlite::ffi::SQLITE_FULL, WriteFailure::NoRoom),
        (rusqlite::ffi::SQLITE_READONLY, WriteFailure::NoPermission),
        (rusqlite::ffi::SQLITE_IOERR_FSYNC, WriteFailure::Io),
    ] {
        let sql = || rusqlite::Error::SqliteFailure(rusqlite::ffi::Error::new(code), None);
        assert_eq!(Error::from(sql()).write_failure(), Some(expected));
        assert_eq!(
            Error::Commit {
                outcome: CommitOutcome::Unknown,
                source: sql()
            }
            .write_failure(),
            Some(expected)
        );
    }
}

#[test]
fn a_lock_path_equal_to_the_data_path_cannot_create_a_missing_file() {
    let d = tempfile::tempdir().unwrap();
    let p = d.path().join("missing");
    assert!(Writer::open(&p, &p).is_err());
    assert!(!p.exists());
}

#[test]
fn non_regular_and_unreadable_files_are_named_without_sidecars() {
    use std::os::unix::fs::PermissionsExt;
    let d = tempfile::tempdir().unwrap();
    let lock = d.path().join("owner");
    assert!(matches!(Writer::open(d.path(), &lock), Err(Error::NotOurs)));
    let p = d.path().join("data");
    drop(Writer::create_with_lock(&p, &lock).unwrap());
    let before = std::fs::read(&p).unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o000)).unwrap();
    let result = Writer::open(&p, &lock);
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600)).unwrap();
    assert!(matches!(result, Err(Error::NoPermission)));
    assert_eq!(std::fs::read(&p).unwrap(), before);
    assert!(!d.path().join("data-wal").exists());
    assert!(!d.path().join("data-shm").exists());
}

#[test]
fn short_files_are_told_apart_and_a_failed_lock_never_blames_the_data_file() {
    let d = tempfile::tempdir().unwrap();
    let p = d.path().join("data");
    let lock = d.path().join("owner");
    for (bytes, foreign) in [
        (b"notes".as_slice(), true),
        (b"SQLite format 3\0", false),
        (b"", false),
    ] {
        std::fs::write(&p, bytes).unwrap();
        let error = Writer::open(&p, &lock).err().unwrap();
        assert_eq!(matches!(error, Error::NotOurs), foreign, "{error:?}");
        assert_eq!(matches!(error, Error::Damaged), !foreign, "{error:?}");
    }
    std::fs::remove_file(&p).unwrap();
    drop(Writer::create_with_lock(&p, &lock).unwrap());
    let no_place = d.path().join("gone/owner");
    assert!(matches!(
        Writer::open(&p, &no_place),
        Err(Error::LockUnavailable(_))
    ));
    assert!(matches!(
        Writer::create_with_lock(&d.path().join("new"), &no_place),
        Err(Error::LockUnavailable(_))
    ));
    assert!(!d.path().join("new").exists());
}

#[test]
fn names_with_uri_characters_open_the_right_file() {
    let d = tempfile::tempdir().unwrap();
    let lock = d.path().join("owner");
    let p = d.path().join("My caf\u{e9} 100% #1?mode=memory&x");
    drop(Writer::create_with_lock(&p, &lock).unwrap());
    let before = std::fs::read(&p).unwrap();
    rusqlite::Connection::open(&p)
        .unwrap()
        .pragma_update(None, "user_version", 9)
        .unwrap();
    assert!(matches!(Writer::open(&p, &lock), Err(Error::NewerFormat)));
    std::fs::write(&p, before).unwrap();
    Writer::open(&p, &lock).unwrap();
}

#[test]
fn a_link_to_the_file_gets_every_check_the_file_does() {
    let d = tempfile::tempdir().unwrap();
    let (real, away) = (d.path().join("real"), d.path().join("away"));
    std::fs::create_dir(&real).unwrap();
    std::fs::create_dir(&away).unwrap();
    let p = real.join("data");
    let link = away.join("link");
    let lock = d.path().join("owner");
    std::os::unix::fs::symlink(&p, &link).unwrap();
    assert!(matches!(Writer::open(&link, &lock), Err(Error::Missing)));
    assert!(!p.exists());
    drop(Writer::create_with_lock(&p, &lock).unwrap());
    Writer::open(&link, &lock).unwrap().close().unwrap();
    // A version change that exists only in the log beside the real file.
    let external = rusqlite::Connection::open(&p).unwrap();
    external
        .pragma_update(None, "wal_autocheckpoint", 0)
        .unwrap();
    external.pragma_update(None, "user_version", 7).unwrap();
    let before = std::fs::read(&p).unwrap();
    assert!(matches!(
        Writer::open(&link, &lock),
        Err(Error::NewerFormat)
    ));
    assert_eq!(std::fs::read(&p).unwrap(), before);
    assert_eq!(std::fs::read_dir(&away).unwrap().count(), 1);
}

#[test]
fn a_log_left_by_a_replaced_file_never_overwrites_its_replacement() {
    let (d, mut w, _, items, s) = setup();
    let p = d.path().join("test.spectro");
    let wal = d.path().join("test.spectro-wal");
    let lock = d.path().join("owner");
    w.idle().unwrap();
    let backup = d.path().join("backup");
    std::fs::copy(&p, &backup).unwrap();
    w.save_set(&reading(items[0], s), 1).unwrap();
    // What a crash leaves: the log as it stood, beside a file put back from a backup.
    let log = std::fs::read(&wal).unwrap();
    assert!(!log.is_empty());
    let own = std::fs::read(&p).unwrap();
    w.close().unwrap();
    std::fs::write(&p, own).unwrap();
    std::fs::write(&wal, &log).unwrap();
    let kept = d.path().join("kept");
    std::fs::rename(&p, &kept).unwrap();
    std::fs::rename(&backup, &p).unwrap();
    let before = std::fs::read(&p).unwrap();
    assert!(matches!(
        Writer::open(&p, &lock),
        Err(Error::LogFromAnotherFile)
    ));
    assert_eq!(std::fs::read(&p).unwrap(), before);
    assert_eq!(std::fs::read(&wal).unwrap(), log);
    // The file the log does belong to still opens, with the reading the log holds.
    std::fs::rename(&p, &backup).unwrap();
    std::fs::rename(&kept, &p).unwrap();
    let w = Writer::open(&p, &lock).unwrap();
    assert_eq!(w.reader().unwrap().reading(1).unwrap().item_id, items[0]);
}

#[test]
fn being_kept_from_looking_is_not_reported_as_a_move() {
    use std::os::unix::fs::PermissionsExt;
    let d = tempfile::tempdir().unwrap();
    let dir = d.path().join("place");
    std::fs::create_dir(&dir).unwrap();
    let mut w = Writer::create_with_lock(&dir.join("data"), &d.path().join("owner")).unwrap();
    std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o000)).unwrap();
    let refused = w.create_collection("A", &rows(), T);
    std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700)).unwrap();
    assert!(matches!(refused, Err(Error::NoPermission)));
    w.create_collection("A", &rows(), T).unwrap();
}

#[test]
fn harmless_additions_open_but_a_foreign_trigger_does_not() {
    // Another tool may run this; our own code may not, and a scan enforces that.
    let statistics = ["ANA", "LYZE"].concat();
    for (sql, opens) in [
        (statistics.as_str(), true),
        ("CREATE INDEX mine ON item(name)", true),
        ("CREATE VIEW mine AS SELECT code FROM item", true),
        (
            "CREATE TRIGGER mine AFTER INSERT ON item BEGIN SELECT 1; END",
            false,
        ),
    ] {
        let (d, w, _, _, _) = setup();
        w.close().unwrap();
        let p = d.path().join("test.spectro");
        rusqlite::Connection::open(&p)
            .unwrap()
            .execute_batch(sql)
            .unwrap();
        let result = Writer::open(&p, &d.path().join("owner"));
        assert_eq!(result.is_ok(), opens, "{sql}");
    }
}

#[test]
fn keys_made_under_other_unicode_rules_are_refused() {
    let (d, w, _, _, _) = setup();
    w.close().unwrap();
    let p = d.path().join("test.spectro");
    rusqlite::Connection::open(&p)
        .unwrap()
        .execute("UPDATE comparison_data SET unicode_version='1.0'", [])
        .unwrap();
    assert!(matches!(
        Writer::open(&p, &d.path().join("owner")),
        Err(Error::NewerFormat)
    ));
}

#[test]
fn a_session_is_never_handed_to_a_different_device() {
    let (_d, mut w, c, _, s) = setup();
    assert_eq!(w.start_session(c, &device(), T).unwrap().id, s);
    let mut other = device();
    other.serial = Some("DEMO-0002".into());
    assert!(matches!(
        w.start_session(c, &other, T),
        Err(Error::SessionDeviceDiffers)
    ));
}

#[test]
fn a_file_moved_after_close_keeps_its_log_when_the_last_reader_goes() {
    let (d, mut w, _, items, s) = setup();
    let p = d.path().join("test.spectro");
    let wal = d.path().join("test.spectro-wal");
    let r = w.reader().unwrap();
    let blocker = rusqlite::Connection::open(&p).unwrap();
    blocker
        .execute_batch("BEGIN; SELECT * FROM collection")
        .unwrap();
    w.save_set(&reading(items[0], s), 1).unwrap();
    w.close().unwrap();
    blocker.execute_batch("ROLLBACK").unwrap();
    // Another app that still has the file open must not be the one that empties the log.
    blocker
        .set_db_config(
            rusqlite::config::DbConfig::SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE,
            true,
        )
        .unwrap();
    drop(blocker);
    let log = std::fs::read(&wal).unwrap();
    assert!(!log.is_empty());
    std::fs::rename(&p, d.path().join("moved")).unwrap();
    drop(r);
    assert_eq!(std::fs::read(&wal).unwrap(), log);
    assert!(!p.exists());
}

#[cfg(feature = "test-controls")]
#[test]
fn creating_never_replaces_a_file_that_appears_meanwhile() {
    use spectro_store::{SaveStep, set_step_observer};
    let d = tempfile::tempdir().unwrap();
    let place = d.path().join("place");
    std::fs::create_dir(&place).unwrap();
    let p = place.join("data");
    let other = p.clone();
    set_step_observer(Some(Box::new(move |at| {
        if at == SaveStep::CreateBuilt {
            std::fs::write(&other, b"someone else's").unwrap();
        }
    })));
    let result = Writer::create_with_lock(&p, &d.path().join("owner"));
    set_step_observer(None);
    assert!(matches!(
        result,
        Err(Error::Create(CreateFailure::NameTaken))
    ));
    assert_eq!(std::fs::read(&p).unwrap(), b"someone else's");
    assert_eq!(std::fs::read_dir(&place).unwrap().count(), 1);
}

#[test]
fn reopening_while_the_last_copy_is_still_closing_waits_for_it() {
    let (d, w, _, _, _) = setup();
    let (release, wait) = std::sync::mpsc::channel::<()>();
    let closing = std::thread::spawn(move || {
        wait.recv().unwrap();
        std::thread::sleep(std::time::Duration::from_millis(50));
        w.close().unwrap();
    });
    release.send(()).unwrap();
    Writer::open(&d.path().join("test.spectro"), &d.path().join("owner")).unwrap();
    closing.join().unwrap();
}
