#![forbid(unsafe_code)]
use spectro_catalog::*;
use spectro_store::*;
mod common;
use common::*;
#[test]
fn ae4_complete_set_roundtrip_then_last_row_completes_atomically() {
    let (_dir, mut w, c, items, s) = setup();
    let a = reading(items[0], s);
    let id = w.save_set(&a, 1500).unwrap().reading_id;
    let reader = w.reader().unwrap();
    assert_eq!(reader.reading(id).unwrap(), a);
    let record = reader.reading_record(id).unwrap();
    assert_eq!(record.measurement, a);
    assert_eq!(record.sequence, 1);
    assert_eq!(record.reason, "initial");
    assert!(record.is_current);
    assert!(!record.quarantined);
    assert!(!record.never_true);
    assert!(record.predecessor_id.is_none());
    let snapshot = reader.collection_with_colors(c).unwrap();
    assert_eq!(snapshot.canonical_colors[0].1, a.derived.first().cloned());
    let collection = snapshot.collection;
    assert_eq!(collection.items[0].state, ItemState::Captured);
    assert_eq!(collection.remembered_item_id, Some(items[1]));
    assert_eq!(
        reader.canonical_colors(c).unwrap()[0].1,
        a.derived.first().cloned()
    );
    assert_eq!(reader.open_session(c).unwrap().unwrap().elapsed_ms, 1500);
    w.save_set(&reading(items[1], s), 3000).unwrap();
    assert!(reader.open_session(c).unwrap().is_none());
    assert_eq!(reader.session(s).unwrap().status, SessionStatus::Complete);
    assert_eq!(reader.session(s).unwrap().ended_at.as_deref(), Some(T));
}
#[test]
fn duplicates_and_existing_current_and_payload_are_named_refusals() {
    let (_dir, mut w, c, items, s) = setup();
    assert!(matches!(
        w.create_collection(" TEST ", &rows(), T),
        Err(Error::DuplicateCollectionName)
    ));
    let mut duplicate = rows();
    duplicate[1].code = " a ".into();
    assert!(matches!(
        w.create_collection("Other", &duplicate, T),
        Err(Error::DuplicateCode)
    ));
    let mut a = reading(items[0], s);
    a.samples[0].raw_payload = Some(vec![1]);
    assert!(matches!(
        w.save_set(&a, 1),
        Err(Error::RawPayloadUnsupported)
    ));
    a.samples[0].raw_payload = None;
    w.save_set(&a, 1).unwrap();
    assert!(matches!(
        w.save_set(&a, 2),
        Err(Error::CurrentReadingExists)
    ));
    assert_eq!(w.reader().unwrap().collection(c).unwrap().items.len(), 2);
}
#[test]
fn resume_links_a_new_session_without_inheriting_elapsed_or_guard() {
    let (_dir, mut w, c, _items, s) = setup();
    w.interrupt_session(s, 123, 4).unwrap();
    let resumed = w.start_session(c, &device(), T).unwrap();
    assert_ne!(resumed.id, s);
    assert_eq!(resumed.previous_session_id, Some(s));
    assert_eq!(resumed.elapsed_ms, 0);
    assert_eq!(resumed.guard_count, 0);
    assert_eq!(w.start_session(c, &device(), T).unwrap().id, resumed.id);
    let c2 = w.create_collection("Other", &rows(), T).unwrap();
    assert!(matches!(
        w.start_session(c2, &device(), T),
        Err(Error::ActiveSessionElsewhere)
    ));
}
#[test]
fn spectra_roundtrip_bit_for_bit_for_hard_and_seeded_finite_values() {
    let (_dir, mut w, _c, items, s) = setup();
    let mut a = reading(items[0], s);
    let mut bits = 0x130fd1eece55_u64;
    let mut values = vec![
        f64::from_bits(1),
        f64::MIN_POSITIVE,
        f64::MAX,
        0.1 + 0.2,
        -0.,
        f64::from_bits(0x8000000000000001),
    ];
    for _ in 0..5000 {
        bits ^= bits << 13;
        bits ^= bits >> 7;
        bits ^= bits << 17;
        let f = f64::from_bits(bits);
        if f.is_finite() {
            values.push(f);
        }
    }
    let spectrum = Spectrum {
        start_nm: 400.,
        end_nm: 400. + (values.len() - 1) as f64,
        step_nm: 1.,
        values: values.clone(),
    };
    a.values[0].spectrum = Some(spectrum.clone());
    for sample in &mut a.samples {
        sample.values[0].spectrum = Some(spectrum.clone());
    }
    let id = w.save_set(&a, 1).unwrap().reading_id;
    let got = w.reader().unwrap().reading(id).unwrap();
    for got_values in std::iter::once(&got.values).chain(got.samples.iter().map(|s| &s.values)) {
        assert_eq!(
            got_values[0]
                .spectrum
                .as_ref()
                .unwrap()
                .values
                .iter()
                .map(|v| v.to_bits())
                .collect::<Vec<_>>(),
            values.iter().map(|v| v.to_bits()).collect::<Vec<_>>()
        );
    }
}
#[cfg(feature = "test-controls")]
#[test]
fn every_write_step_rolls_back_content_and_counts() {
    for row_index in 0..2 {
        let (_dir, mut w, _c, items, s) = setup();
        if row_index == 1 {
            w.save_set(&reading(items[0], s), 50).unwrap();
        }
        let before = w.reader().unwrap().content_snapshot().unwrap();
        let mut input = reading(items[row_index], s);
        for mode in ["M0", "M2"] {
            let mut v = value();
            v.scan_mode = mode.into();
            input.values.push(v.clone());
            for sample in &mut input.samples {
                sample.values.push(v.clone());
            }
            let mut d = input.derived[0].clone();
            d.scan_mode = mode.into();
            input.derived.push(d);
        }
        for step in SaveStep::for_reading(&input) {
            w.fail_next_save_at(step);
            assert!(
                matches!(w.save_set(&input, 100), Err(Error::Injected(_))),
                "{step:?}"
            );
            assert_eq!(
                w.reader().unwrap().content_snapshot().unwrap(),
                before,
                "row {row_index}, {step:?}"
            );
        }
        w.save_set(&input, 100).unwrap();
    }
}
#[test]
fn creating_existing_file_preserves_its_bytes() {
    let d = tempfile::tempdir().unwrap();
    let p = d.path().join("exists");
    std::fs::write(&p, b"foreign file").unwrap();
    assert!(matches!(
        Writer::create_with_lock(&p, &d.path().join("owner")),
        Err(Error::Create(CreateFailure::NameTaken))
    ));
    assert_eq!(std::fs::read(p).unwrap(), b"foreign file");
}
#[test]
fn settings_read_back_on_writer() {
    let (_dir, w, _, _, _) = setup();
    let settings = w.settings().unwrap();
    for (name, value) in [
        ("synchronous", 2),
        ("fullfsync", 1),
        ("checkpoint_fullfsync", 1),
        ("secure_delete", 1),
        ("temp_store", 2),
        ("foreign_keys", 1),
        ("recursive_triggers", 1),
        ("trusted_schema", 0),
        ("wal_autocheckpoint", 0),
    ] {
        assert_eq!(settings.integers[name], value, "{name}");
    }
    assert_eq!(
        settings.integers["busy_timeout"],
        LOCK_RETRY_WINDOW.as_millis() as i64
    );
    assert_eq!(settings.journal_mode, "wal");
    assert_eq!(settings.application_id, APPLICATION_ID);
    assert_eq!(settings.user_version, DEVELOPMENT_VERSION);
    assert!(settings.user_version < 0);
}
#[test]
fn floor_reader_reads_closed_file_and_canonical_join() {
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
        .expect("floor binary missing");
    assert!(version.status.success());
    assert!(String::from_utf8_lossy(&version.stdout).starts_with("3.43.2 "));
    let (dir, mut w, c, items, s) = setup();
    w.save_set(&reading(items[0], s), 1).unwrap();
    drop(w);
    let query = format!(
        "PRAGMA integrity_check; PRAGMA foreign_key_check; SELECT i.code,d.lab_l,d.gamut_clipped FROM item i JOIN collection c ON c.id=i.collection_id LEFT JOIN reading r ON r.item_id=i.id AND r.is_current=1 AND r.quarantined=0 LEFT JOIN derived_set d ON d.reading_id=r.id AND d.state='live' AND d.scan_mode=c.scan_mode WHERE c.id={c} ORDER BY i.position,i.id; SELECT json_array_length(spectrum) FROM reading_value;"
    );
    let result = std::process::Command::new(&bin)
        .arg("-readonly")
        .arg("-bail")
        .arg(dir.path().join("test.spectro"))
        .arg(query)
        .output()
        .unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    assert_eq!(
        String::from_utf8(result.stdout).unwrap(),
        "ok\nA|0.2|1\nB||\n3\n"
    );
}
#[cfg(feature = "test-controls")]
#[test]
fn commit_errors_reconcile_before_reporting_an_outcome() {
    for (fault, expected) in [
        (CommitFault::BeforeCommit, CommitOutcome::Unknown),
        (CommitFault::AfterCommit, CommitOutcome::Saved),
    ] {
        let (_dir, mut w, _, items, s) = setup();
        w.fail_next_commit(fault);
        let result = w.save_set(&reading(items[0], s), 17);
        assert!(matches!(result,Err(Error::Commit{outcome,..}) if outcome==expected));
        let state = w.reader().unwrap().collection(1).unwrap().items[0].state;
        assert_eq!(
            state,
            if expected == CommitOutcome::Saved {
                ItemState::Captured
            } else {
                ItemState::Pending
            }
        );
    }
}
#[cfg(feature = "test-controls")]
#[test]
fn schema_failure_leaves_no_file_or_sidecars_and_can_be_retried() {
    let d = tempfile::tempdir().unwrap();
    let path = d.path().join("new.sqlite");
    assert!(Writer::create_refusing_schema(&path, &d.path().join("owner")).is_err());
    assert_eq!(std::fs::read_dir(d.path()).unwrap().count(), 1); // persistent ownership file
    Writer::create_with_lock(&path, &d.path().join("owner")).unwrap();
}
#[test]
fn an_undecided_set_aside_row_keeps_the_session_open() {
    for (settled, expected) in [(0, SessionStatus::Active), (1, SessionStatus::Complete)] {
        let (dir, mut w, _, items, s) = setup();
        // Slice 1 has no set-aside action yet, so the row is put there directly.
        rusqlite::Connection::open(dir.path().join("test.spectro"))
            .unwrap()
            .execute(
                "UPDATE item SET state='set_aside',settled=?1 WHERE id=?2",
                [settled, items[1]],
            )
            .unwrap();
        w.save_set(&reading(items[0], s), 1).unwrap();
        let session = w.reader().unwrap().session(s).unwrap();
        assert_eq!(session.status, expected, "settled {settled}");
    }
}

#[test]
fn completion_summary_follows_two_sessions_and_excludes_other_chains() {
    let (_dir, mut w, c, items, first) = setup();
    w.save_set(&reading(items[0], first), 1500).unwrap();
    w.end_session(first, 2100, 0, T).unwrap();
    let second = w.start_session(c, &device(), T).unwrap();
    w.interrupt_session(second.id, 700, 0).unwrap();
    let third = w.start_session(c, &device(), T).unwrap();
    assert_eq!(third.previous_session_id, Some(second.id));
    w.save_set(&reading(items[1], third.id), 2300).unwrap();
    assert_eq!(
        w.reader().unwrap().capture_summary(third.id).unwrap(),
        CaptureSummary {
            captured: 2,
            elapsed_ms: 3000,
            chain_captured: 1,
        }
    );
    assert!(w.reader().unwrap().capture_summary(i64::MAX).is_err());
}

#[test]
fn completion_summary_counts_both_sessions_in_a_resumed_chain() {
    let (_dir, mut w, c, items, first) = setup();
    w.save_set(&reading(items[0], first), 1500).unwrap();
    w.interrupt_session(first, 2100, 0).unwrap();
    let second = w.start_session(c, &device(), T).unwrap();
    w.save_set(&reading(items[1], second.id), 2300).unwrap();
    assert_eq!(
        w.reader().unwrap().capture_summary(second.id).unwrap(),
        CaptureSummary {
            captured: 2,
            elapsed_ms: 4400,
            chain_captured: 2,
        }
    );
}
