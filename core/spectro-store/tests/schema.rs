#![forbid(unsafe_code)]
//! Synthetic schema contracts ported from the reviewed floor-reader probes.
use rusqlite::Connection;
use spectro_store::SCHEMA;
fn fixture() -> (tempfile::TempDir, Connection) {
    let dir = tempfile::tempdir().unwrap();
    let c = Connection::open(dir.path().join("schema.sqlite")).unwrap();
    c.execute_batch(
        "PRAGMA foreign_keys=ON; PRAGMA trusted_schema=OFF; PRAGMA recursive_triggers=ON;",
    )
    .unwrap();
    c.execute_batch(SCHEMA).unwrap();
    c.execute_batch(SETUP).unwrap();
    (dir, c)
}
const SETUP: &str = r###"PRAGMA foreign_keys=ON; PRAGMA trusted_schema=OFF; PRAGMA recursive_triggers=ON;

INSERT INTO collection(name,name_key,created_at) VALUES('T','t','2026-12-29T18:04:05.123Z'),('U','u','2026-12-29T18:04:05.123Z');
INSERT INTO item(collection_id,position,code,code_key) VALUES(1,1,'A','a'),(1,2,'B','b'),(2,1,'C','c');
INSERT INTO session(collection_id,status,samples_per_row,scan_mode,device_kind,device_model,device_serial,started_at) VALUES(1,'active',3,'M1','simulated','Demo','DEMO-0001','2026-12-29T18:04:05.123Z');
BEGIN;
INSERT INTO reading(item_id,session_id,sequence,is_current,reason,measured_at,recorded_at,device_kind,device_model,device_serial,averaging_basis,averaging_version) VALUES(1,1,1,1,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','simulated','Demo','DEMO-0001','spectra',1);
INSERT INTO reading_value(reading_id,scan_mode,start_nm,end_nm,step_nm,spectrum) VALUES(1,'M1',400,420,10,'[0.1,0.2,0.3]');
INSERT INTO sample(reading_id,ordinal,measured_at) VALUES(1,1,'2026-12-29T18:04:05.123Z');
INSERT INTO sample_value(sample_id,scan_mode,start_nm,end_nm,step_nm,spectrum) VALUES(1,'M1',400,420,10,'[0.1,0.2,0.3]');
INSERT INTO derived_set(reading_id,scan_mode,state,illuminant,observer,derivation_version,xyz_x,xyz_y,xyz_z,lab_l,lab_a,lab_b,lch_l,lch_c,lch_h,luv_l,luv_u,luv_v,srgb_r,srgb_g,srgb_b,hsl_h,hsl_s,hsl_l,gamut_clipped) VALUES(1,'M1','live','D50','2',1,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0);
INSERT INTO attempt(session_id,item_id,outcome,reading_id,occurred_at) VALUES(1,1,'captured',1,'2026-12-29T18:04:05.123Z');
UPDATE item SET state='captured' WHERE id=1; UPDATE collection SET remembered_item_id=2 WHERE id=1;
COMMIT;
INSERT INTO reading(item_id,sequence,is_current,reason,measured_at,recorded_at,device_kind) VALUES(3,1,1,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','imported');
"###;
#[test]
fn legal_re_scan_then_answer() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"BEGIN;UPDATE reading SET is_current=0 WHERE id=1;INSERT INTO reading(item_id,session_id,sequence,is_current,predecessor_id,reason,measured_at,recorded_at,device_kind,device_model,device_serial,averaging_basis,averaging_version) VALUES(1,1,2,1,1,'correction-unconfirmed','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','simulated','Demo','DEMO-0001','spectra',1);COMMIT;UPDATE reading SET reason='correction' WHERE id=3;UPDATE reading SET never_true=1 WHERE id=1;"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_import_behind_current() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"INSERT INTO reading(item_id,session_id,sequence,is_current,predecessor_id,reason,measured_at,recorded_at,device_kind,device_model,device_serial,averaging_basis,averaging_version) VALUES(1,NULL,2,0,NULL,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','imported',NULL,NULL,NULL,NULL);"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_flag_then_restore() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"UPDATE reading SET is_current=0 WHERE id=1;UPDATE item SET state='set_aside',settled=1 WHERE id=1;INSERT INTO reading(item_id,session_id,sequence,is_current,predecessor_id,reason,measured_at,recorded_at,device_kind,device_model,device_serial,averaging_basis,averaging_version) VALUES(1,NULL,2,1,1,'restore','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','simulated','Demo','DEMO-0001','spectra',1);"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_quarantine_then_rescan() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"UPDATE reading SET quarantined=1,is_current=0 WHERE id=1;INSERT INTO reading(item_id,session_id,sequence,is_current,predecessor_id,reason,measured_at,recorded_at,device_kind,device_model,device_serial,averaging_basis,averaging_version) VALUES(1,NULL,2,1,NULL,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','simulated','Demo','DEMO-0001','spectra',1);"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_recalculation_switch() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"INSERT INTO derivation_run(collection_id,scan_mode,illuminant,observer,derivation_version,state,requested_at) VALUES(1,'M0','D50','2',1,'running','2026-12-29T18:04:05.123Z');INSERT INTO derived_set(reading_id,scan_mode,state,run_id,illuminant,observer,derivation_version,xyz_x,xyz_y,xyz_z,lab_l,lab_a,lab_b,lch_l,lch_c,lch_h,luv_l,luv_u,luv_v,srgb_r,srgb_g,srgb_b,hsl_h,hsl_s,hsl_l,gamut_clipped) VALUES(1,'M1','pending',1,'D50','2',1,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0);BEGIN;UPDATE derived_set SET state='superseded' WHERE state='live';UPDATE derived_set SET state='live' WHERE state='pending';UPDATE derivation_run SET state='switched';COMMIT;"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_abandon_run() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"INSERT INTO derivation_run(collection_id,scan_mode,illuminant,observer,derivation_version,state,requested_at) VALUES(1,'M0','D50','2',1,'running','2026-12-29T18:04:05.123Z');INSERT INTO derived_set(reading_id,scan_mode,state,run_id,illuminant,observer,derivation_version,xyz_x,xyz_y,xyz_z,lab_l,lab_a,lab_b,lch_l,lch_c,lch_h,luv_l,luv_u,luv_v,srgb_r,srgb_g,srgb_b,hsl_h,hsl_s,hsl_l,gamut_clipped) VALUES(1,'M1','pending',1,'D50','2',1,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0);DELETE FROM derived_set WHERE state='pending';UPDATE derivation_run SET state='abandoned';"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_skipped_row_keeps_samples() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"INSERT INTO attempt(session_id,item_id,outcome,cause,reading_id,occurred_at) VALUES(1,1,'set_aside','skip',NULL,'2026-12-29T18:04:05.123Z');INSERT INTO sample(attempt_id,ordinal,measured_at) VALUES(2,1,'2026-12-29T18:04:05.123Z');"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_late_scan() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"INSERT INTO attempt(session_id,item_id,outcome,cause,reading_id,occurred_at) VALUES(1,1,'discarded','late',NULL,'2026-12-29T18:04:05.123Z');"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_refused_scan() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"INSERT INTO attempt(session_id,item_id,outcome,cause,reading_id,occurred_at) VALUES(1,1,'refused','low battery',NULL,'2026-12-29T18:04:05.123Z');"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_resume_same_collection() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"UPDATE session SET status='interrupted',resumed=1; INSERT INTO session(collection_id,status,previous_session_id,samples_per_row,scan_mode,device_kind,device_model,device_serial,started_at) VALUES(1,'active',1,3,'M1','simulated','D','S','2026-12-29T18:04:05.123Z');"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_resumed_chain_then_delete_collection() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"UPDATE session SET status='interrupted',resumed=1; INSERT INTO session(collection_id,status,previous_session_id,samples_per_row,scan_mode,device_kind,device_model,device_serial,started_at) VALUES(1,'active',1,3,'M1','simulated','D','S','2026-12-29T18:04:05.123Z');DELETE FROM collection WHERE id=1;"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_damaged_set_kept_partly() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"INSERT INTO derived_set(reading_id,scan_mode,state,illuminant,observer,derivation_version,xyz_x) VALUES(1,'M0','unreadable','D50','2',1,1);"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_exponents_and_negatives() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"INSERT INTO reading_value(reading_id,scan_mode,start_nm,end_nm,step_nm,spectrum) VALUES(1,'M0',400,420,10,'[-1e-05, 1.2,0.0]');"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_review_mark_clears() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"UPDATE collection SET remembered_in_review=1 WHERE id=1;DELETE FROM item WHERE id=2;SELECT CASE WHEN remembered_in_review=0 THEN 1 ELSE json('bad') END FROM collection WHERE id=1;"###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_baseline() {
    let (_dir, c) = fixture();
    c.execute_batch(r###""###).unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_delete_item() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"DELETE FROM item WHERE id=1;"###)
        .unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_delete_remembered_item() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"DELETE FROM item WHERE id=2;"###)
        .unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn legal_delete_collection() {
    let (_dir, c) = fixture();
    c.execute_batch(r###"DELETE FROM collection WHERE id=1;"###)
        .unwrap();
    let violations: i64 = c
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(violations, 0);
}
#[test]
fn refused_change_spectrum() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(r###"UPDATE reading_value SET spectrum='[1,2,3]';"###)
            .is_err()
    );
}
#[test]
fn refused_change_serial() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(r###"UPDATE reading SET device_serial='x' WHERE id=1;"###)
            .is_err()
    );
}
#[test]
fn refused_delete_reading() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(r###"DELETE FROM reading WHERE id=1;"###)
            .is_err()
    );
}
#[test]
fn refused_delete_sample() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"DELETE FROM sample;"###).is_err());
}
#[test]
fn refused_delete_value() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"DELETE FROM sample_value;"###).is_err());
}
#[test]
fn refused_change_color() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(r###"UPDATE derived_set SET lab_l=1;"###)
            .is_err()
    );
}
#[test]
fn refused_second_current() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading(item_id,sequence,is_current,reason,measured_at,recorded_at,device_kind) VALUES(1,2,1,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','imported');"###).is_err());
}
#[test]
fn refused_dup_code() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(
            r###"INSERT INTO item(collection_id,position,code,code_key) VALUES(1,3,'a','a');"###
        )
        .is_err()
    );
}
#[test]
fn refused_short_spectrum() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading_value(reading_id,scan_mode,start_nm,end_nm,step_nm,spectrum) VALUES(1,'M0',400,700,10,'[0.1]');"###).is_err());
}
#[test]
fn refused_bad_json() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading_value(reading_id,scan_mode,start_nm,end_nm,step_nm,spectrum) VALUES(1,'M0',400,700,10,'zz');"###).is_err());
}
#[test]
fn refused_foreign_remembered() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(r###"UPDATE collection SET remembered_item_id=3 WHERE id=1;"###)
            .is_err()
    );
}
#[test]
fn refused_second_session() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO session(collection_id,status,samples_per_row,scan_mode,device_kind,device_model,device_serial,started_at) VALUES(2,'active',3,'M1','simulated','D','S','2026-12-29T18:04:05.123Z');"###).is_err());
}
#[test]
fn refused_delete_live_set() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"DELETE FROM derived_set;"###).is_err());
}
#[test]
fn refused_re_answer_reason() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(r###"UPDATE reading SET reason='correction' WHERE id=1;"###)
            .is_err()
    );
}
#[test]
fn refused_partial_set() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO derived_set(reading_id,scan_mode,state,illuminant,observer,derivation_version,xyz_x) VALUES(1,'M0','live','D50','2',1,1);"###).is_err());
}
#[test]
fn refused_empty_sample() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(
            r###"INSERT INTO sample(ordinal,measured_at) VALUES(1,'2026-12-29T18:04:05.123Z');"###
        )
        .is_err()
    );
}
#[test]
fn refused_json_text_elements() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading_value(reading_id,scan_mode,start_nm,end_nm,step_nm,spectrum) VALUES(1,'M0',400,410,10,'["a",null]');"###).is_err());
}
#[test]
fn refused_attempt_delete() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"DELETE FROM attempt;"###).is_err());
}
#[test]
fn refused_attempt_other_item() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO attempt(session_id,item_id,outcome,cause,reading_id,occurred_at) VALUES(1,2,'captured',NULL,1,'2026-12-29T18:04:05.123Z');"###).is_err());
}
#[test]
fn refused_attempt_other_collection() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO attempt(session_id,item_id,outcome,cause,reading_id,occurred_at) VALUES(1,3,'refused','x',NULL,'2026-12-29T18:04:05.123Z');"###).is_err());
}
#[test]
fn refused_reading_other_session() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading(item_id,session_id,sequence,is_current,predecessor_id,reason,measured_at,recorded_at,device_kind,device_model,device_serial,averaging_basis,averaging_version) VALUES(3,1,2,0,NULL,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','simulated','Demo','DEMO-0001','spectra',1);"###).is_err());
}
#[test]
fn refused_resume_other_collection() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"UPDATE session SET status='interrupted'; INSERT INTO session(collection_id,status,previous_session_id,samples_per_row,scan_mode,device_kind,device_model,device_serial,started_at) VALUES(2,'active',1,3,'M1','simulated','D','S','2026-12-29T18:04:05.123Z');"###).is_err());
}
#[test]
fn refused_pending_without_run() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO derived_set(reading_id,scan_mode,state,run_id,illuminant,observer,derivation_version,xyz_x,xyz_y,xyz_z,lab_l,lab_a,lab_b,lch_l,lch_c,lch_h,luv_l,luv_u,luv_v,srgb_r,srgb_g,srgb_b,hsl_h,hsl_s,hsl_l,gamut_clipped) VALUES(1,'M0','pending',NULL,'D50','2',1,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0.6,0);"###).is_err());
}
#[test]
fn refused_text_in_spectrum() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading_value(reading_id,scan_mode,start_nm,end_nm,step_nm,spectrum) VALUES(1,'M0',400,410,10,'["a",null]');"###).is_err());
}
#[test]
fn refused_nested_list() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading_value(reading_id,scan_mode,start_nm,end_nm,step_nm,spectrum) VALUES(1,'M0',400,410,10,'[1,[2]]');"###).is_err());
}
#[test]
fn refused_promote_old() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading(item_id,session_id,sequence,is_current,predecessor_id,reason,measured_at,recorded_at,device_kind,device_model,device_serial,averaging_basis,averaging_version) VALUES(1,NULL,2,0,NULL,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','imported',NULL,NULL,NULL,NULL);UPDATE reading SET is_current=0 WHERE id=1;UPDATE reading SET is_current=1 WHERE id=3;"###).is_err());
}
#[test]
fn refused_clear_quarantine() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"UPDATE reading SET quarantined=1 WHERE id=1;UPDATE reading SET quarantined=0 WHERE id=1;"###).is_err());
}
#[test]
fn refused_live_to_pending() {
    let (_dir, c) = fixture();
    assert!(
        c.execute_batch(r###"UPDATE derived_set SET state='pending';"###)
            .is_err()
    );
}
#[test]
fn refused_rowid_change() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO reading(item_id,session_id,sequence,is_current,predecessor_id,reason,measured_at,recorded_at,device_kind,device_model,device_serial,averaging_basis,averaging_version) VALUES(1,NULL,2,0,NULL,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','imported',NULL,NULL,NULL,NULL);UPDATE reading SET rowid=99 WHERE id=3;"###).is_err());
}
#[test]
fn refused_replace_reading() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(concat!("INSERT OR ", "REPLACE ", r###"INTO reading(id,item_id,sequence,is_current,reason,measured_at,recorded_at,device_kind) VALUES(1,1,1,1,'initial','2026-12-29T18:04:05.123Z','2026-12-29T18:04:05.123Z','imported');"###)).is_err());
}
#[test]
fn refused_letters_in_time() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO collection(name,name_key,created_at) VALUES('x','x','abcd-ef-ghTij:kl:mn.opqZ');"###).is_err());
}
#[test]
fn refused_empty_name() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"UPDATE item SET name='';"###).is_err());
}
#[test]
fn refused_no_cause() {
    let (_dir, c) = fixture();
    assert!(c.execute_batch(r###"INSERT INTO attempt(session_id,item_id,outcome,cause,reading_id,occurred_at) VALUES(1,1,'refused',NULL,NULL,'2026-12-29T18:04:05.123Z');"###).is_err());
}

#[test]
fn cascade_deletes_only_the_deleted_items_measurements() {
    let (_dir, c) = fixture();
    let counts = |c: &Connection| -> Vec<i64> {
        [
            "reading",
            "reading_value",
            "sample",
            "sample_value",
            "derived_set",
            "attempt",
        ]
        .iter()
        .map(|t| {
            c.query_row(&format!("SELECT count(*) FROM {t}"), [], |r| r.get(0))
                .unwrap()
        })
        .collect()
    };
    assert_eq!(counts(&c), [2, 1, 1, 1, 1, 1]);
    c.execute_batch("DELETE FROM item WHERE id=1;").unwrap();
    assert_eq!(counts(&c), [1, 0, 0, 0, 0, 0]);
    assert_eq!(
        c.query_row("SELECT device_kind FROM reading", [], |r| r
            .get::<_, String>(0))
            .unwrap(),
        "imported"
    );
}

#[test]
fn canonical_join_excludes_quarantine_and_selects_the_collections_mode() {
    let (_dir, c) = fixture();
    let join = "SELECT i.code,d.lab_l FROM item i JOIN collection c ON c.id=i.collection_id LEFT JOIN reading r ON r.item_id=i.id AND r.is_current=1 AND r.quarantined=0 LEFT JOIN derived_set d ON d.reading_id=r.id AND d.state='live' AND d.scan_mode=c.scan_mode ORDER BY i.id";
    let read = |c: &Connection| -> Vec<(String, Option<f64>)> {
        c.prepare(join)
            .unwrap()
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    assert_eq!(
        read(&c),
        vec![
            ("A".into(), Some(0.5)),
            ("B".into(), None),
            ("C".into(), None)
        ]
    );
    c.execute_batch("UPDATE collection SET scan_mode='M0' WHERE id=1;")
        .unwrap();
    assert_eq!(read(&c)[0].1, None);
    c.execute_batch("UPDATE collection SET scan_mode='M1' WHERE id=1; UPDATE reading SET quarantined=1 WHERE id=1;").unwrap();
    assert_eq!(read(&c)[0].1, None);
}
