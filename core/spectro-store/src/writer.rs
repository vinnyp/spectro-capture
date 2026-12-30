use crate::{APPLICATION_ID, CommitOutcome, DEVELOPMENT_VERSION, Error, Reader, Result, SCHEMA};
use rusqlite::{Connection, OpenFlags, OptionalExtension, Transaction, params};
use spectro_catalog::*;
use std::{
    collections::{BTreeMap, BTreeSet},
    path::{Path, PathBuf},
};

const SETTINGS: &[(&str, i64)] = &[
    ("synchronous", 2),
    ("fullfsync", 1),
    ("checkpoint_fullfsync", 1),
    ("secure_delete", 1),
    ("temp_store", 2),
    ("foreign_keys", 1),
    ("recursive_triggers", 1),
    ("trusted_schema", 0),
    ("wal_autocheckpoint", 0),
];
#[derive(Debug)]
pub struct Settings {
    pub journal_mode: String,
    pub integers: BTreeMap<&'static str, i64>,
    pub application_id: i32,
    pub user_version: i32,
}
fn settings(connection: &Connection) -> Result<Settings> {
    let mut integers = BTreeMap::new();
    for &(name, _) in SETTINGS {
        integers.insert(
            name,
            connection.pragma_query_value(None, name, |r| r.get(0))?,
        );
    }
    Ok(Settings {
        integers,
        journal_mode: connection.pragma_query_value(None, "journal_mode", |r| r.get(0))?,
        application_id: connection.pragma_query_value(None, "application_id", |r| r.get(0))?,
        user_version: connection.pragma_query_value(None, "user_version", |r| r.get(0))?,
    })
}
fn verify(connection: &Connection) -> Result<()> {
    let got = settings(connection)?;
    if got.journal_mode != "wal" {
        return Err(Error::SettingMismatch("journal_mode"));
    }
    for &(name, value) in SETTINGS {
        if got.integers[name] != value {
            return Err(Error::SettingMismatch(name));
        }
    }
    Ok(())
}
fn configure(connection: &Connection) -> Result<()> {
    if rusqlite::version_number() < 3_055_000 {
        return Err(Error::SQLiteTooOld);
    }
    connection.pragma_update(None, "journal_mode", "WAL")?;
    for &(name, value) in SETTINGS {
        connection.pragma_update(None, name, value)?;
    }
    verify(connection)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SaveStep {
    Reading,
    Value(usize),
    Sample(usize),
    SampleValue(usize, usize),
    DerivedSet(usize),
    Attempt,
    ItemState,
    Elapsed,
    RememberedRow,
    Completion,
    BeforeCommit,
}
#[cfg(feature = "test-controls")]
impl SaveStep {
    pub fn for_reading(reading: &Reading) -> Vec<Self> {
        let mut steps = vec![Self::Reading];
        steps.extend((0..reading.values.len()).map(Self::Value));
        for (i, sample) in reading.samples.iter().enumerate() {
            steps.push(Self::Sample(i));
            steps.extend((0..sample.values.len()).map(|j| Self::SampleValue(i, j)));
        }
        steps.extend((0..reading.derived.len()).map(Self::DerivedSet));
        steps.extend([
            Self::Attempt,
            Self::ItemState,
            Self::Elapsed,
            Self::RememberedRow,
            Self::Completion,
            Self::BeforeCommit,
        ]);
        steps
    }
}
#[cfg(feature = "test-controls")]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CommitFault {
    BeforeCommit,
    AfterCommit,
}
/// Move this owner to the writer thread. Opening existing files and path/ownership
/// validation belong to U8, which must validate before constructing a writer.
pub struct Writer {
    connection: Connection,
    path: PathBuf,
    #[cfg(feature = "test-controls")]
    fail_at: Option<SaveStep>,
    #[cfg(feature = "test-controls")]
    commit_fault: Option<CommitFault>,
}
impl Writer {
    /// Exclusively reserve a new path; remove this creation's files on any failure.
    pub fn create(path: &Path) -> Result<Self> {
        Self::create_inner(path, false)
    }
    #[cfg(feature = "test-controls")]
    pub fn create_refusing_schema(path: &Path) -> Result<Self> {
        Self::create_inner(path, true)
    }
    fn create_inner(path: &Path, _refuse_schema: bool) -> Result<Self> {
        let sidecars = ["-wal", "-shm"].map(|suffix| {
            let mut name = path.as_os_str().to_os_string();
            name.push(suffix);
            PathBuf::from(name)
        });
        if sidecars.iter().any(|p| p.exists()) {
            return Err(Error::FileExists);
        }
        let reservation = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(path)
            .map_err(|e| {
                if e.kind() == std::io::ErrorKind::AlreadyExists {
                    Error::FileExists
                } else {
                    Error::Io(e)
                }
            })?;
        drop(reservation);
        let result = (|| {
            let mut connection =
                Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_WRITE)?;
            configure(&connection)?;
            let tx = connection.transaction()?;
            tx.pragma_update(None, "application_id", APPLICATION_ID)?;
            tx.pragma_update(None, "user_version", DEVELOPMENT_VERSION)?;
            if tx.pragma_query_value(None, "application_id", |r| r.get::<_, i32>(0))?
                != APPLICATION_ID
            {
                return Err(Error::SettingMismatch("application_id"));
            }
            if tx.pragma_query_value(None, "user_version", |r| r.get::<_, i32>(0))?
                != DEVELOPMENT_VERSION
            {
                return Err(Error::SettingMismatch("user_version"));
            }
            tx.execute_batch(SCHEMA)?;
            tx.execute(
                "INSERT INTO comparison_data(id,unicode_version) VALUES(1,?1)",
                [UNICODE_VERSION],
            )?;
            #[cfg(feature = "test-controls")]
            if _refuse_schema {
                return Err(Error::InvalidSet("injected schema failure"));
            }
            commit(tx, path, "comparison_data", 1)?;
            Ok(Self {
                connection,
                path: path.to_owned(),
                #[cfg(feature = "test-controls")]
                fail_at: None,
                #[cfg(feature = "test-controls")]
                commit_fault: None,
            })
        })();
        if result.is_err() {
            // These paths were absent before the exclusive reservation, and SQLite is closed.
            for p in sidecars.iter().chain(std::iter::once(&path.to_owned())) {
                match std::fs::remove_file(p) {
                    Ok(()) => {}
                    Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                    Err(e) => return Err(Error::Io(e)),
                }
            }
        }
        match result {
            Err(Error::Commit { source, .. }) => Err(Error::Commit {
                outcome: CommitOutcome::NotSaved,
                source,
            }),
            other => other,
        }
    }
    pub fn reader(&self) -> Result<Reader> {
        Reader::connect(&self.path)
    }
    pub fn settings(&self) -> Result<Settings> {
        settings(&self.connection)
    }
    #[cfg(feature = "test-controls")]
    pub fn fail_next_save_at(&mut self, step: SaveStep) {
        self.fail_at = Some(step);
    }

    #[cfg(feature = "test-controls")]
    pub fn fail_next_commit(&mut self, fault: CommitFault) {
        self.commit_fault = Some(fault);
    }

    pub fn create_collection(&mut self, name: &str, rows: &[NewItem], at: &str) -> Result<i64> {
        verify(&self.connection)?;
        let key = comparison_key(name);
        if key.is_empty() {
            return Err(Error::EmptyKey);
        }
        let mut codes = BTreeSet::new();
        for row in rows {
            let code = comparison_key(&row.code);
            if code.is_empty() {
                return Err(Error::EmptyKey);
            }
            if !codes.insert(code) {
                return Err(Error::DuplicateCode);
            }
        }
        let tx = self.connection.transaction()?;
        if tx
            .query_row("SELECT 1 FROM collection WHERE name_key=?1", [&key], |r| {
                r.get::<_, i64>(0)
            })
            .optional()?
            .is_some()
        {
            return Err(Error::DuplicateCollectionName);
        }
        tx.execute(
            "INSERT INTO collection(name,name_key,created_at) VALUES(?1,?2,?3)",
            params![name, key, at],
        )?;
        let id = tx.last_insert_rowid();
        for (position, row) in rows.iter().enumerate() {
            tx.execute("INSERT INTO item(collection_id,position,code,code_key,name,alternate_code,alternate_name) VALUES(?1,?2,?3,?4,?5,?6,?7)",
                params![id,position as i64,row.code,comparison_key(&row.code),row.name,row.alternate_code,row.alternate_name])?;
        }
        commit(tx, &self.path, "collection", id)?;
        Ok(id)
    }
    pub fn start_session(
        &mut self,
        collection_id: i64,
        device: &DeviceSnapshot,
        at: &str,
    ) -> Result<Session> {
        verify(&self.connection)?;
        let tx = self.connection.transaction()?;
        if let Some((id, owner)) = tx
            .query_row(
                "SELECT id,collection_id FROM session WHERE status='active'",
                [],
                |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?)),
            )
            .optional()?
        {
            if owner != collection_id {
                return Err(Error::ActiveSessionElsewhere);
            }
            drop(tx);
            return self.reader()?.session(id);
        }
        if !matches!(device.kind.as_str(), "live" | "simulated")
            || device.model.is_none()
            || device.serial.is_none()
        {
            return Err(Error::InvalidSet("session device"));
        }
        let previous:Option<i64>=tx.query_row("SELECT id FROM session WHERE collection_id=?1 AND status='interrupted' AND kind='bulk' AND resumed=0",[collection_id],|r|r.get(0)).optional()?;
        if let Some(id) = previous {
            tx.execute("UPDATE session SET resumed=1 WHERE id=?1", [id])?;
        }
        let (samples, mode): (i64, String) = tx.query_row(
            "SELECT samples_per_row,scan_mode FROM collection WHERE id=?1",
            [collection_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        tx.execute("INSERT INTO session(collection_id,status,previous_session_id,samples_per_row,scan_mode,device_kind,device_model,device_serial,device_firmware,started_at) VALUES(?1,'active',?2,?3,?4,?5,?6,?7,?8,?9)",
            params![collection_id,previous,samples,mode,device.kind,device.model,device.serial,device.firmware,at])?;
        let id = tx.last_insert_rowid();
        commit(tx, &self.path, "session", id)?;
        self.reader()?.session(id)
    }
    /// U8 calls this for an active session discovered after an interruption.
    pub fn interrupt_session(&mut self, id: i64, elapsed_ms: i64, guard_count: i64) -> Result<()> {
        verify(&self.connection)?;
        let tx = self.connection.transaction()?;
        if tx.execute("UPDATE session SET status='interrupted',elapsed_ms=?2,guard_count=?3 WHERE id=?1 AND status='active'",params![id,elapsed_ms,guard_count])?!=1 {return Err(Error::NotFound);}
        match tx.commit() {
            Ok(()) => Ok(()),
            Err(source) => {
                let outcome = match self.reader().and_then(|r| r.session(id)) {
                    Ok(s)
                        if s.status == SessionStatus::Interrupted
                            && s.elapsed_ms == elapsed_ms
                            && s.guard_count == guard_count =>
                    {
                        CommitOutcome::Saved
                    }
                    Ok(s) if s.status == SessionStatus::Active => CommitOutcome::NotSaved,
                    _ => CommitOutcome::Unknown,
                };
                Err(Error::Commit { outcome, source })
            }
        }
    }
    pub fn save_set(&mut self, input: &Reading, elapsed_ms: i64) -> Result<i64> {
        #[cfg(feature = "test-controls")]
        let fail_at = self.fail_at.take();
        #[cfg(not(feature = "test-controls"))]
        let fail_at = None;
        verify(&self.connection)?;
        if input.samples.iter().any(|s| s.raw_payload.is_some()) {
            return Err(Error::RawPayloadUnsupported);
        }
        validate(input)?;
        let tx = self.connection.transaction()?;
        if tx
            .query_row(
                "SELECT 1 FROM reading WHERE item_id=?1 AND is_current=1",
                [input.item_id],
                |r| r.get::<_, i64>(0),
            )
            .optional()?
            .is_some()
        {
            return Err(Error::CurrentReadingExists);
        }
        let (collection_id,count,mode,old_elapsed):(i64,i64,String,i64)=tx.query_row("SELECT s.collection_id,s.samples_per_row,s.scan_mode,s.elapsed_ms FROM session s JOIN item i ON i.collection_id=s.collection_id WHERE s.id=?1 AND i.id=?2 AND s.status='active'",params![input.session_id,input.item_id],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?)))?;
        if input.samples.len() as i64 != count
            || !input.values.iter().any(|v| v.scan_mode == mode)
            || elapsed_ms < old_elapsed
        {
            return Err(Error::InvalidSet("session settings or elapsed time"));
        }
        let session_device = tx.query_row("SELECT device_kind,device_model,device_serial,device_firmware FROM session WHERE id=?1",[input.session_id],|r|Ok(DeviceSnapshot {kind:r.get(0)?,model:r.get(1)?,serial:r.get(2)?,firmware:r.get(3)?}))?;
        if session_device != input.device {
            return Err(Error::InvalidSet("session device differs"));
        }
        let sequence: i64 = tx.query_row(
            "SELECT coalesce(max(sequence),0)+1 FROM reading WHERE item_id=?1",
            [input.item_id],
            |r| r.get(0),
        )?;
        let spread = input.spread.as_ref();
        tx.execute("INSERT INTO reading(item_id,session_id,sequence,is_current,reason,measured_at,recorded_at,device_kind,device_model,device_serial,device_firmware,averaging_basis,averaging_version,spread,spread_statistic,spread_scan_mode,spread_illuminant,spread_observer,agreement) VALUES(?1,?2,?3,1,'initial',?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17)",
            params![input.item_id,input.session_id,sequence,input.measured_at,input.recorded_at,input.device.kind,input.device.model,input.device.serial,input.device.firmware,input.averaging_basis,input.averaging_version,spread.map(|s|s.value),spread.map(|s|&s.statistic),spread.map(|s|&s.scan_mode),spread.map(|s|&s.illuminant),spread.map(|s|&s.observer),spread.map(|s|&s.agreement)])?;
        let id = tx.last_insert_rowid();
        fault(fail_at, SaveStep::Reading)?;
        for (i, v) in input.values.iter().enumerate() {
            write_value(&tx, id, v, false)?;
            fault(fail_at, SaveStep::Value(i))?;
        }
        for (ordinal, sample) in input.samples.iter().enumerate() {
            tx.execute(
                "INSERT INTO sample(reading_id,ordinal,measured_at) VALUES(?1,?2,?3)",
                params![id, (ordinal + 1) as i64, sample.measured_at],
            )?;
            let sample_id = tx.last_insert_rowid();
            fault(fail_at, SaveStep::Sample(ordinal))?;
            for (j, v) in sample.values.iter().enumerate() {
                write_value(&tx, sample_id, v, true)?;
                fault(fail_at, SaveStep::SampleValue(ordinal, j))?;
            }
        }
        for (i, d) in input.derived.iter().enumerate() {
            write_derived(&tx, id, d)?;
            fault(fail_at, SaveStep::DerivedSet(i))?;
        }
        tx.execute("INSERT INTO attempt(session_id,item_id,outcome,reading_id,occurred_at) VALUES(?1,?2,'captured',?3,?4)",params![input.session_id,input.item_id,id,input.recorded_at])?;
        fault(fail_at, SaveStep::Attempt)?;
        tx.execute(
            "UPDATE item SET state='captured',settled=0 WHERE id=?1",
            [input.item_id],
        )?;
        fault(fail_at, SaveStep::ItemState)?;
        tx.execute(
            "UPDATE session SET elapsed_ms=?2 WHERE id=?1",
            params![input.session_id, elapsed_ms],
        )?;
        fault(fail_at, SaveStep::Elapsed)?;
        let position: i64 = tx.query_row(
            "SELECT position FROM item WHERE id=?1",
            [input.item_id],
            |r| r.get(0),
        )?;
        let next:Option<i64>=tx.query_row("SELECT id FROM item WHERE collection_id=?1 AND state='pending' ORDER BY CASE WHEN (position,id)>(?2,?3) THEN 0 ELSE 1 END,position,id LIMIT 1",params![collection_id,position,input.item_id],|r|r.get(0)).optional()?;
        tx.execute(
            "UPDATE collection SET remembered_item_id=?2,remembered_in_review=0 WHERE id=?1",
            params![collection_id, next],
        )?;
        fault(fail_at, SaveStep::RememberedRow)?;
        // A row set aside without a decision still needs one before the run is over.
        let undecided: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM item WHERE collection_id=?1 AND state='set_aside' AND settled=0)",
            [collection_id],
            |r| r.get(0),
        )?;
        if next.is_none() && !undecided {
            tx.execute(
                "UPDATE session SET status='complete',ended_at=?2 WHERE id=?1",
                params![input.session_id, input.recorded_at],
            )?;
        }
        fault(fail_at, SaveStep::Completion)?;
        fault(fail_at, SaveStep::BeforeCommit)?;
        #[cfg(feature = "test-controls")]
        if let Some(fault) = self.commit_fault.take() {
            if fault == CommitFault::AfterCommit {
                if let Err(source) = tx.commit() {
                    return Err(commit_error(&self.path, "reading", id, source));
                }
            } else {
                drop(tx);
            }
            let source = rusqlite::Error::SqliteFailure(
                rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_IOERR_FSYNC),
                None,
            );
            return Err(commit_error(&self.path, "reading", id, source));
        }
        commit(tx, &self.path, "reading", id)?;
        Ok(id)
    }
}
fn commit(tx: Transaction<'_>, path: &Path, table: &str, id: i64) -> Result<()> {
    // A failed COMMIT can already be durable. Query through an independent reader,
    // after the transaction has closed, before choosing a reported outcome.
    match tx.commit() {
        Ok(()) => Ok(()),
        Err(source) => Err(commit_error(path, table, id, source)),
    }
}
fn commit_error(path: &Path, table: &str, id: i64, source: rusqlite::Error) -> Error {
    let outcome = match Reader::connect(path).and_then(|r| r.exists(table, id)) {
        Ok(true) => CommitOutcome::Saved,
        Ok(false) => CommitOutcome::NotSaved,
        Err(_) => CommitOutcome::Unknown,
    };
    Error::Commit { outcome, source }
}

fn fault(at: Option<SaveStep>, step: SaveStep) -> Result<()> {
    #[cfg(feature = "test-controls")]
    if at == Some(step) {
        return Err(Error::Injected(step));
    }
    let _ = (at, step);
    Ok(())
}
fn modes(values: &[ModeValue]) -> Result<BTreeSet<&str>> {
    let mut set = BTreeSet::new();
    for v in values {
        if !matches!(v.scan_mode.as_str(), "M0" | "M1" | "M2") || !set.insert(v.scan_mode.as_str())
        {
            return Err(Error::InvalidSet("scan modes"));
        }
        if v.spectrum.is_none() && v.xyz.is_none() {
            return Err(Error::InvalidSet("missing measured value"));
        }
        if v.xyz.is_some_and(|a| a.iter().any(|v| !v.is_finite())) {
            return Err(Error::InvalidSet("nonfinite XYZ"));
        }
        if let Some(s) = &v.spectrum
            && (s.values.is_empty()
                || !s.start_nm.is_finite()
                || !s.end_nm.is_finite()
                || !s.step_nm.is_finite()
                || s.step_nm <= 0.
                || s.values.iter().any(|v| !v.is_finite()))
        {
            return Err(Error::InvalidSet("spectrum"));
        }
    }
    if set.is_empty() {
        return Err(Error::InvalidSet("no modes"));
    }
    Ok(set)
}
fn validate(r: &Reading) -> Result<()> {
    if !(1..=5).contains(&r.samples.len()) {
        return Err(Error::InvalidSet("sample count"));
    }
    if r.session_id.is_none()
        || r.averaging_basis.is_none()
        || r.averaging_version.is_none()
        || !matches!(r.device.kind.as_str(), "live" | "simulated")
    {
        return Err(Error::InvalidSet("capture reading metadata"));
    }
    let mean_modes = modes(&r.values)?;
    for s in &r.samples {
        if modes(&s.values)? != mean_modes {
            return Err(Error::InvalidSet("sample modes differ from mean"));
        }
    }
    if (r.samples.len() == 1) != r.spread.is_none() {
        return Err(Error::InvalidSet("spread sample count"));
    }
    if let Some(s) = &r.spread
        && (!s.value.is_finite() || s.value < 0.)
    {
        return Err(Error::InvalidSet("spread"));
    }
    let mut derived_modes = BTreeSet::new();
    for d in &r.derived {
        if !derived_modes.insert(d.scan_mode.as_str()) {
            return Err(Error::InvalidSet("duplicate derived mode"));
        }
        if let Some(c) = &d.color
            && [c.xyz, c.lab, c.lch, c.luv, c.srgb, c.hsl]
                .iter()
                .flatten()
                .any(|v| !v.is_finite())
        {
            return Err(Error::InvalidSet("nonfinite derived value"));
        }
    }
    if !mean_modes.is_subset(&derived_modes) {
        return Err(Error::InvalidSet("missing derived mode"));
    }
    Ok(())
}
fn write_value(tx: &Transaction<'_>, id: i64, v: &ModeValue, sample: bool) -> Result<()> {
    let s = v.spectrum.as_ref();
    let json = s.map(|s| serde_json::to_string(&s.values)).transpose()?;
    let sql = if sample {
        "INSERT INTO sample_value(sample_id,scan_mode,start_nm,end_nm,step_nm,spectrum,xyz_x,xyz_y,xyz_z,illuminant,observer) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)"
    } else {
        "INSERT INTO reading_value(reading_id,scan_mode,start_nm,end_nm,step_nm,spectrum,xyz_x,xyz_y,xyz_z,illuminant,observer) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)"
    };
    tx.execute(
        sql,
        params![
            id,
            v.scan_mode,
            s.map(|s| s.start_nm),
            s.map(|s| s.end_nm),
            s.map(|s| s.step_nm),
            json,
            v.xyz.map(|a| a[0]),
            v.xyz.map(|a| a[1]),
            v.xyz.map(|a| a[2]),
            v.illuminant,
            v.observer
        ],
    )?;
    Ok(())
}
fn write_derived(tx: &Transaction<'_>, id: i64, d: &DerivedSet) -> Result<()> {
    let c = d.color.as_ref();
    tx.execute("INSERT INTO derived_set(reading_id,scan_mode,state,absent_reason,illuminant,observer,derivation_version,xyz_x,xyz_y,xyz_z,lab_l,lab_a,lab_b,lch_l,lch_c,lch_h,luv_l,luv_u,luv_v,srgb_r,srgb_g,srgb_b,hsl_h,hsl_s,hsl_l,gamut_clipped) VALUES(?1,?2,'live',?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19,?20,?21,?22,?23,?24,?25)",
        params![id,d.scan_mode,d.absent_reason,d.illuminant,d.observer,d.version,c.map(|c|c.xyz[0]),c.map(|c|c.xyz[1]),c.map(|c|c.xyz[2]),c.map(|c|c.lab[0]),c.map(|c|c.lab[1]),c.map(|c|c.lab[2]),c.map(|c|c.lch[0]),c.map(|c|c.lch[1]),c.map(|c|c.lch[2]),c.map(|c|c.luv[0]),c.map(|c|c.luv[1]),c.map(|c|c.luv[2]),c.map(|c|c.srgb[0]),c.map(|c|c.srgb[1]),c.map(|c|c.srgb[2]),c.map(|c|c.hsl[0]),c.map(|c|c.hsl[1]),c.map(|c|c.hsl[2]),c.map(|c|c.gamut_clipped)])?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn unreadable_reconciliation_is_unknown_and_does_not_create_a_file() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("missing.sqlite");
        let source = rusqlite::Error::SqliteFailure(
            rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_IOERR_FSYNC),
            None,
        );
        assert!(matches!(
            commit_error(&path, "reading", 1, source),
            Error::Commit {
                outcome: CommitOutcome::Unknown,
                ..
            }
        ));
        assert!(!path.exists());
    }
    #[test]
    fn wrong_writer_settings_are_named_and_refused() {
        let dir = tempfile::tempdir().unwrap();
        let w = Writer::create(&dir.path().join("settings.sqlite")).unwrap();
        for &(name, value) in SETTINGS {
            let wrong = if value == 0 { 1 } else { 0 };
            w.connection.pragma_update(None, name, wrong).unwrap();
            assert!(
                matches!(verify(&w.connection),Err(Error::SettingMismatch(n)) if n==name),
                "{name}"
            );
            w.connection.pragma_update(None, name, value).unwrap();
        }
    }
}

#[cfg(test)]
mod configuration_regression {
    use super::*;
    #[test]
    fn configure_overrides_disabled_durability_and_integrity_settings() {
        let dir = tempfile::tempdir().unwrap();
        let c = Connection::open(dir.path().join("defaults.sqlite")).unwrap();
        for name in ["foreign_keys", "recursive_triggers", "fullfsync"] {
            c.pragma_update(None, name, 0).unwrap();
        }
        configure(&c).unwrap();
        for name in ["foreign_keys", "recursive_triggers", "fullfsync"] {
            assert_eq!(
                c.pragma_query_value(None, name, |r| r.get::<_, i64>(0))
                    .unwrap(),
                1,
                "{name}"
            );
        }
    }
}
