use crate::path_check::FileIdentity;
use crate::{Error, Result};
use rusqlite::{Connection, OpenFlags, OptionalExtension, Row};
use spectro_catalog::*;
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq)]
pub struct CollectionSnapshot {
    pub collection: Collection,
    pub canonical_colors: Vec<(i64, Option<DerivedSet>)>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CollectionSummary {
    pub id: i64,
    pub name: String,
    pub total: i64,
    pub captured: i64,
    pub resume_available: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CaptureSummary {
    pub captured: i64,
    pub elapsed_ms: i64,
    pub chain_captured: i64,
}

/// Independent read-only connection. Multi-query reads share a short snapshot.
pub struct Reader {
    connection: Connection,
    identity: Arc<FileIdentity>,
}
impl Reader {
    pub(crate) fn connect(identity: Arc<FileIdentity>) -> Result<Self> {
        identity.check()?;
        let connection =
            Connection::open_with_flags(&identity.path, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
        connection.set_db_config(
            rusqlite::config::DbConfig::SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE,
            true,
        )?;
        connection.busy_timeout(crate::LOCK_RETRY_WINDOW)?;
        connection.pragma_update(None, "trusted_schema", 0)?;
        identity.check()?;
        Ok(Self {
            connection,
            identity,
        })
    }
    pub(crate) fn progress_stamp(&self, session: i64) -> Result<Vec<rusqlite::types::Value>> {
        self.identity.check()?;
        crate::writer::progress_stamp(&self.connection, session)
    }
    pub(crate) fn exists(&self, table: &str, id: i64) -> Result<bool> {
        self.identity.check()?;
        let sql = match table {
            "comparison_data" => "SELECT 1 FROM comparison_data WHERE id=?1",
            "collection" => "SELECT 1 FROM collection WHERE id=?1",
            "session" => "SELECT 1 FROM session WHERE id=?1",
            "reading" => "SELECT 1 FROM reading WHERE id=?1",
            _ => return Err(Error::InvalidSet("unknown commit target")),
        };
        Ok(self
            .connection
            .query_row(sql, [id], |r| r.get::<_, i64>(0))
            .optional()?
            .is_some())
    }
    pub fn set_aside_list(&self, collection: i64) -> Result<Vec<SetAsideRow>> {
        self.identity.check()?;
        let mut stmt = self.connection.prepare("SELECT i.id,i.code,i.name,i.settled,
            (SELECT cause FROM attempt WHERE item_id=i.id AND outcome='set_aside' ORDER BY id DESC LIMIT 1),
            (SELECT count(*) FROM attempt WHERE item_id=i.id),
            (SELECT count(*) FROM sample s WHERE s.attempt_id IN (SELECT id FROM attempt WHERE item_id=i.id) OR s.reading_id IN (SELECT id FROM reading WHERE item_id=i.id))
            FROM item i WHERE i.collection_id=?1 AND i.state='set_aside' ORDER BY i.position,i.id")?;
        let rows = stmt
            .query_map([collection], |r| {
                let text: String = r.get(4)?;
                let latest_cause = text.parse().map_err(|e: UnknownSetAsideCause| {
                    rusqlite::Error::FromSqlConversionFailure(
                        4,
                        rusqlite::types::Type::Text,
                        Box::new(e),
                    )
                })?;
                Ok(SetAsideRow {
                    item_id: r.get(0)?,
                    code: r.get(1)?,
                    name: r.get(2)?,
                    settled: r.get(3)?,
                    latest_cause,
                    attempts: r.get(5)?,
                    samples_kept: r.get(6)?,
                })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        self.identity.check()?;
        Ok(rows)
    }
    pub fn collections(&self) -> Result<Vec<CollectionSummary>> {
        self.identity.check()?;
        let mut stmt = self.connection.prepare("SELECT c.id,c.name,(SELECT count(*) FROM item WHERE collection_id=c.id),(SELECT count(*) FROM item WHERE collection_id=c.id AND state='captured'),EXISTS(SELECT 1 FROM session WHERE collection_id=c.id AND kind='bulk' AND status='interrupted' AND resumed=0) FROM collection c ORDER BY c.id")?;
        Ok(stmt
            .query_map([], |r| {
                Ok(CollectionSummary {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    total: r.get(2)?,
                    captured: r.get(3)?,
                    resume_available: r.get(4)?,
                })
            })?
            .collect::<std::result::Result<_, _>>()?)
    }
    pub fn collection(&self, id: i64) -> Result<Collection> {
        self.identity.check()?;
        let tx = self.connection.unchecked_transaction()?;
        let c = read_collection(&tx, id)?;
        tx.commit()?;
        Ok(c)
    }
    /// Rows and the schema header's canonical-color join in one read snapshot.
    pub fn collection_with_colors(&self, id: i64) -> Result<CollectionSnapshot> {
        self.identity.check()?;
        let tx = self.connection.unchecked_transaction()?;
        let collection = read_collection(&tx, id)?;
        let canonical_colors = read_canonical_colors(&tx, id)?;
        tx.commit()?;
        Ok(CollectionSnapshot {
            collection,
            canonical_colors,
        })
    }
    /// Completion figures from one snapshot, including every resumed predecessor.
    pub fn capture_summary(&self, session: i64) -> Result<CaptureSummary> {
        self.identity.check()?;
        let summary = self.connection.query_row(
            "WITH RECURSIVE chain(id,previous_session_id,elapsed_ms) AS (
                SELECT id,previous_session_id,elapsed_ms FROM session WHERE id=?1
                UNION
                SELECT s.id,s.previous_session_id,s.elapsed_ms FROM session s
                JOIN chain c ON s.id=c.previous_session_id
            )
            SELECT
                (SELECT count(*) FROM item WHERE collection_id=s.collection_id AND state='captured'),
                (SELECT sum(elapsed_ms) FROM chain),
                (SELECT count(DISTINCT item_id) FROM reading WHERE session_id IN (SELECT id FROM chain))
            FROM session s WHERE s.id=?1",
            [session],
            |r| Ok(CaptureSummary { captured: r.get(0)?, elapsed_ms: r.get(1)?, chain_captured: r.get(2)? }),
        )?;
        self.identity.check()?;
        Ok(summary)
    }
    pub fn session(&self, id: i64) -> Result<Session> {
        self.identity.check()?;
        read_session(&self.connection, id)
    }
    pub fn open_session(&self, collection: i64) -> Result<Option<Session>> {
        self.identity.check()?;
        let tx = self.connection.unchecked_transaction()?;
        let id:Option<i64>=tx.query_row("SELECT id FROM session WHERE collection_id=?1 AND (status='active' OR (status='interrupted' AND resumed=0 AND kind='bulk')) ORDER BY CASE status WHEN 'active' THEN 0 ELSE 1 END LIMIT 1",[collection],|r|r.get(0)).optional()?;
        let s = id.map(|id| read_session(&tx, id)).transpose()?;
        tx.commit()?;
        Ok(s)
    }
    pub fn canonical_colors(&self, collection: i64) -> Result<Vec<(i64, Option<DerivedSet>)>> {
        self.identity.check()?;
        read_canonical_colors(&self.connection, collection)
    }

    pub fn reading(&self, id: i64) -> Result<Reading> {
        self.identity.check()?;
        let tx = self.connection.unchecked_transaction()?;
        let reading = read_reading(&tx, id)?;
        tx.commit()?;
        Ok(reading)
    }
    pub fn reading_record(&self, id: i64) -> Result<StoredReading> {
        self.identity.check()?;
        let tx = self.connection.unchecked_transaction()?;
        let measurement = read_reading(&tx, id)?;
        let record=tx.query_row("SELECT sequence,is_current,predecessor_id,reason,never_true,quarantined FROM reading WHERE id=?1",[id],|r|Ok(StoredReading {id,sequence:r.get(0)?,is_current:r.get(1)?,predecessor_id:r.get(2)?,reason:r.get(3)?,never_true:r.get(4)?,quarantined:r.get(5)?,measurement}))?;
        tx.commit()?;
        Ok(record)
    }
    #[cfg(feature = "test-controls")]
    pub fn content_snapshot(&self) -> Result<Vec<(String, Vec<Vec<String>>)>> {
        self.identity.check()?;
        let tx = self.connection.unchecked_transaction()?;
        let names = {
            let mut s =
                tx.prepare("SELECT name FROM sqlite_schema WHERE type='table' ORDER BY name")?;
            s.query_map([], |r| r.get::<_, String>(0))?
                .collect::<std::result::Result<Vec<_>, _>>()?
        };
        let mut all = vec![];
        for name in names {
            let mut stmt = tx.prepare(&format!(
                "SELECT * FROM \"{}\" ORDER BY rowid",
                name.replace('"', "\"\"")
            ))?;
            let columns = stmt.column_count();
            let rows = stmt
                .query_map([], |r| {
                    (0..columns)
                        .map(|i| {
                            r.get::<_, rusqlite::types::Value>(i)
                                .map(|v| format!("{v:?}"))
                        })
                        .collect::<std::result::Result<Vec<_>, _>>()
                })?
                .collect::<std::result::Result<Vec<_>, _>>()?;
            all.push((name, rows));
        }
        tx.commit()?;
        Ok(all)
    }
}
pub(crate) fn read_session(c: &Connection, id: i64) -> Result<Session> {
    Ok(c.query_row("SELECT id,collection_id,previous_session_id,status,samples_per_row,scan_mode,device_kind,device_model,device_serial,device_firmware,started_at,ended_at,elapsed_ms,guard_count FROM session WHERE id=?1",[id],|r|Ok(Session {
        id:r.get(0)?,collection_id:r.get(1)?,previous_session_id:r.get(2)?,status:match r.get::<_,String>(3)?.as_str(){"active"=>SessionStatus::Active,"interrupted"=>SessionStatus::Interrupted,"ended"=>SessionStatus::Ended,_=>SessionStatus::Complete},
        samples_per_row:r.get(4)?,scan_mode:r.get(5)?,device:DeviceSnapshot {kind:r.get(6)?,model:r.get(7)?,serial:r.get(8)?,firmware:r.get(9)?},started_at:r.get(10)?,ended_at:r.get(11)?,elapsed_ms:r.get(12)?,guard_count:r.get(13)?,
    }))?)
}
fn read_values(c: &Connection, id: i64, sample: bool) -> Result<Vec<ModeValue>> {
    let sql = if sample {
        "SELECT scan_mode,start_nm,end_nm,step_nm,spectrum,xyz_x,xyz_y,xyz_z,illuminant,observer FROM sample_value WHERE sample_id=?1 ORDER BY scan_mode"
    } else {
        "SELECT scan_mode,start_nm,end_nm,step_nm,spectrum,xyz_x,xyz_y,xyz_z,illuminant,observer FROM reading_value WHERE reading_id=?1 ORDER BY scan_mode"
    };
    let mut stmt = c.prepare(sql)?;
    let values = stmt
        .query_map([id], |r| {
            let spectrum = if let Some(json) = r.get::<_, Option<String>>(4)? {
                Some(Spectrum {
                    start_nm: r.get(1)?,
                    end_nm: r.get(2)?,
                    step_nm: r.get(3)?,
                    values: serde_json::from_str(&json).map_err(|e| {
                        rusqlite::Error::FromSqlConversionFailure(
                            4,
                            rusqlite::types::Type::Text,
                            Box::new(e),
                        )
                    })?,
                })
            } else {
                None
            };
            Ok(ModeValue {
                scan_mode: r.get(0)?,
                spectrum,
                xyz: if let Some(x) = r.get(5)? {
                    Some([x, r.get(6)?, r.get(7)?])
                } else {
                    None
                },
                illuminant: r.get(8)?,
                observer: r.get(9)?,
            })
        })?
        .collect::<std::result::Result<_, _>>()?;
    Ok(values)
}
fn derived(r: &Row<'_>, o: usize) -> rusqlite::Result<DerivedSet> {
    let triple =
        |i| Ok::<_, rusqlite::Error>([r.get(o + i)?, r.get(o + i + 1)?, r.get(o + i + 2)?]);
    let color = if r.get::<_, Option<f64>>(o + 5)?.is_some() {
        Some(DerivedColor {
            xyz: triple(5)?,
            lab: triple(8)?,
            lch: triple(11)?,
            luv: triple(14)?,
            srgb: triple(17)?,
            hsl: triple(20)?,
            gamut_clipped: r.get(o + 23)?,
        })
    } else {
        None
    };
    Ok(DerivedSet {
        scan_mode: r.get(o)?,
        illuminant: r.get(o + 1)?,
        observer: r.get(o + 2)?,
        version: r.get(o + 3)?,
        absent_reason: r.get(o + 4)?,
        color,
    })
}

fn read_collection(conn: &Connection, id: i64) -> Result<Collection> {
    let mut c=conn.query_row("SELECT id,name,samples_per_row,scan_mode,illuminant,observer,remembered_item_id,remembered_in_review,created_at FROM collection WHERE id=?1",[id],|r|Ok(Collection {
            id:r.get(0)?,name:r.get(1)?,samples_per_row:r.get(2)?,scan_mode:r.get(3)?,illuminant:r.get(4)?,observer:r.get(5)?,remembered_item_id:r.get(6)?,remembered_in_review:r.get(7)?,created_at:r.get(8)?,items:vec![],
        }))?;
    {
        let mut stmt=conn.prepare("SELECT id,collection_id,position,code,name,alternate_code,alternate_name,state,settled FROM item WHERE collection_id=?1 ORDER BY position,id")?;
        c.items = stmt
            .query_map([id], |r| {
                Ok(Item {
                    id: r.get(0)?,
                    collection_id: r.get(1)?,
                    position: r.get(2)?,
                    code: r.get(3)?,
                    name: r.get(4)?,
                    alternate_code: r.get(5)?,
                    alternate_name: r.get(6)?,
                    state: match r.get::<_, String>(7)?.as_str() {
                        "pending" => ItemState::Pending,
                        "captured" => ItemState::Captured,
                        _ => ItemState::SetAside,
                    },
                    settled: r.get(8)?,
                })
            })?
            .collect::<std::result::Result<_, _>>()?;
    }
    Ok(c)
}

fn read_canonical_colors(
    conn: &Connection,
    collection: i64,
) -> Result<Vec<(i64, Option<DerivedSet>)>> {
    let mut stmt=conn.prepare("SELECT i.id,d.scan_mode,d.illuminant,d.observer,d.derivation_version,d.absent_reason,d.xyz_x,d.xyz_y,d.xyz_z,d.lab_l,d.lab_a,d.lab_b,d.lch_l,d.lch_c,d.lch_h,d.luv_l,d.luv_u,d.luv_v,d.srgb_r,d.srgb_g,d.srgb_b,d.hsl_h,d.hsl_s,d.hsl_l,d.gamut_clipped FROM item i JOIN collection c ON c.id=i.collection_id LEFT JOIN reading r ON r.item_id=i.id AND r.is_current=1 AND r.quarantined=0 LEFT JOIN derived_set d ON d.reading_id=r.id AND d.state='live' AND d.scan_mode=c.scan_mode WHERE i.collection_id=?1 ORDER BY i.position,i.id")?;
    Ok(stmt
        .query_map([collection], |r| {
            Ok((
                r.get(0)?,
                if r.get::<_, Option<String>>(1)?.is_some() {
                    Some(derived(r, 1)?)
                } else {
                    None
                },
            ))
        })?
        .collect::<std::result::Result<_, _>>()?)
}

fn read_reading(conn: &Connection, id: i64) -> Result<Reading> {
    let mut reading=conn.query_row("SELECT item_id,session_id,measured_at,recorded_at,device_kind,device_model,device_serial,device_firmware,averaging_basis,averaging_version,spread,spread_statistic,spread_scan_mode,spread_illuminant,spread_observer,agreement FROM reading WHERE id=?1",[id],|r|Ok(Reading {
            item_id:r.get(0)?,session_id:r.get(1)?,measured_at:r.get(2)?,recorded_at:r.get(3)?,
            device:DeviceSnapshot {kind:r.get(4)?,model:r.get(5)?,serial:r.get(6)?,firmware:r.get(7)?},
            averaging_basis:r.get(8)?,averaging_version:r.get(9)?,
            spread:if let Some(value)=r.get(10)? {Some(Spread {value,statistic:r.get(11)?,scan_mode:r.get(12)?,illuminant:r.get(13)?,observer:r.get(14)?,agreement:r.get(15)?})}else{None},
            values:vec![],samples:vec![],derived:vec![],
        }))?;
    reading.values = read_values(conn, id, false)?;
    {
        let mut stmt =
            conn.prepare("SELECT id,measured_at FROM sample WHERE reading_id=?1 ORDER BY ordinal")?;
        let samples = stmt
            .query_map([id], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        for (sample_id, measured_at) in samples {
            reading.samples.push(Sample {
                measured_at,
                values: read_values(conn, sample_id, true)?,
                raw_payload: None,
            });
        }
    }
    {
        let mut stmt=conn.prepare("SELECT scan_mode,illuminant,observer,derivation_version,absent_reason,xyz_x,xyz_y,xyz_z,lab_l,lab_a,lab_b,lch_l,lch_c,lch_h,luv_l,luv_u,luv_v,srgb_r,srgb_g,srgb_b,hsl_h,hsl_s,hsl_l,gamut_clipped FROM derived_set WHERE reading_id=?1 AND state='live' ORDER BY scan_mode")?;
        reading.derived = stmt
            .query_map([id], |r| derived(r, 0))?
            .collect::<std::result::Result<_, _>>()?;
    }
    Ok(reading)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Writer;
    #[test]
    fn readers_cannot_write_and_imported_unknowns_are_preserved() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("reader.sqlite");
        let mut writer = Writer::create_with_lock(&path, &dir.path().join("owner")).unwrap();
        let at = "2026-12-29T18:04:05.123Z";
        let c = writer
            .create_collection(
                "Synthetic",
                &[NewItem {
                    code: "X".into(),
                    name: None,
                    alternate_code: None,
                    alternate_name: None,
                }],
                at,
            )
            .unwrap();
        let reader = writer.reader().unwrap();
        assert!(
            reader
                .connection
                .execute("DELETE FROM collection", [])
                .is_err()
        );
        drop(writer);
        // Direct SQL seeds a future imported reading; U7's writer only saves scanned sets.
        let seed = Connection::open(&path).unwrap();
        seed.execute("INSERT INTO reading(item_id,sequence,is_current,reason,measured_at,recorded_at,device_kind) SELECT id,1,1,'initial',?1,?1,'imported' FROM item WHERE collection_id=?2",rusqlite::params![at,c]).unwrap();
        let id = seed.last_insert_rowid();
        drop(seed);
        let r = reader.reading(id).unwrap();
        assert!(r.samples.is_empty());
        assert!(r.session_id.is_none());
        assert!(r.averaging_basis.is_none());
        assert!(r.averaging_version.is_none());
        assert_eq!(
            r.device,
            DeviceSnapshot {
                kind: "imported".into(),
                model: None,
                serial: None,
                firmware: None
            }
        );
    }
}
