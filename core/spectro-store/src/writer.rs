use crate::path_check::{FileIdentity, ownership, sidecar};
use crate::{APPLICATION_ID, CommitOutcome, DEVELOPMENT_VERSION, Error, Reader, Result, SCHEMA};
use rusqlite::{Connection, OpenFlags, OptionalExtension, Transaction, params};
use spectro_catalog::*;
use std::sync::Arc;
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
    integers.insert(
        "busy_timeout",
        connection.pragma_query_value(None, "busy_timeout", |r| r.get(0))?,
    );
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
    connection.busy_timeout(crate::LOCK_RETRY_WINDOW)?;
    connection.set_db_config(
        rusqlite::config::DbConfig::SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE,
        true,
    )?;
    connection.pragma_update(None, "journal_mode", "WAL")?;
    for &(name, value) in SETTINGS {
        connection.pragma_update(None, name, value)?;
    }
    verify(connection)?;
    if connection.pragma_query_value(None, "busy_timeout", |r| r.get::<_, i64>(0))?
        != crate::LOCK_RETRY_WINDOW.as_millis() as i64
    {
        return Err(Error::SettingMismatch("busy_timeout"));
    }
    Ok(())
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
    AfterCommit,
    CreateBuilt,
    CreatePublished,
    CheckpointStart,
    CheckpointCopied,
    CheckpointTruncated,
    CheckpointSynced,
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
/// Synchronous connection owner, moved to U9's writer thread.
pub struct Writer {
    connection: WriterConnection,
    path: PathBuf,
    identity: Arc<FileIdentity>,
    lock_retry_window: std::cell::Cell<std::time::Duration>,
    #[cfg(feature = "test-controls")]
    fail_at: Option<SaveStep>,
    #[cfg(feature = "test-controls")]
    commit_fault: Option<CommitFault>,
}
impl Writer {
    /// Exclusively reserve a new path; remove this creation's files on any failure.
    pub fn create_with_lock(path: &Path, lock: &Path) -> Result<Self> {
        let owner = ownership(lock, path).map_err(crate::open::create_error)?;
        Self::create_inner(path, false, owner).map_err(crate::open::create_error)
    }
    pub fn open(path: &Path, lock: &Path) -> Result<Self> {
        Self::open_owned(path, ownership(lock, path)?)
    }
    fn open_owned(path: &Path, owner: std::fs::File) -> Result<Self> {
        // SQLite keeps the log beside a link's target, so every check must look there.
        let path = &path.canonicalize()?;
        let m = std::fs::metadata(path)?;
        if !m.is_file() {
            return Err(Error::NotOurs);
        }
        let file = std::fs::OpenOptions::new()
            .read(true)
            .write(true)
            .open(path)?;
        let identity = Arc::new(FileIdentity::new(path, file, owner)?);
        crate::open::validate(&identity)?;
        identity.record_log_owner()?;
        identity.check()?;
        let connection = Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_WRITE)?;
        identity.check()?;
        configure(&connection)?;
        crate::open::check_schema(&connection)?;
        let mut writer = Self {
            connection: WriterConnection::new(connection, identity.clone()),
            path: path.to_owned(),
            identity,
            lock_retry_window: std::cell::Cell::new(crate::LOCK_RETRY_WINDOW),
            #[cfg(feature = "test-controls")]
            fail_at: None,
            #[cfg(feature = "test-controls")]
            commit_fault: None,
        };
        let active = writer
            .connection
            .query_row(
                "SELECT id,elapsed_ms,guard_count FROM session WHERE status='active'",
                [],
                |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, i64>(1)?,
                        r.get::<_, i64>(2)?,
                    ))
                },
            )
            .optional()?;
        if let Some((id, elapsed, guard)) = active {
            writer
                .interrupt_session(id, elapsed, guard)
                .map_err(|e| match e {
                    Error::Commit { source, .. } => source.into(),
                    other => other,
                })?;
        }
        Ok(writer)
    }
    pub fn path_is_current(&self) -> Result<()> {
        self.identity.check()
    }
    pub fn close(self) -> Result<()> {
        self.idle()?;
        Ok(())
    }
    #[cfg(feature = "test-controls")]
    pub fn set_lock_retry_window(&self, window: std::time::Duration) -> Result<()> {
        self.connection.busy_timeout(window)?;
        self.lock_retry_window.set(window);
        Ok(())
    }
    /// Call only when no write waits. Give way immediately to a pinned reader.
    pub fn idle(&self) -> Result<()> {
        self.identity.check()?;
        observe(SaveStep::CheckpointStart);
        self.connection.busy_timeout(std::time::Duration::ZERO)?;
        let result = (|| {
            let (busy, log, copied): (i64, i64, i64) =
                self.connection
                    .query_row("PRAGMA wal_checkpoint(PASSIVE)", [], |r| {
                        Ok((r.get(0)?, r.get(1)?, r.get(2)?))
                    })?;
            observe(SaveStep::CheckpointCopied);
            if busy != 0 || log != copied {
                return Ok(());
            }
            self.identity.check()?;
            let busy: i64 =
                self.connection
                    .query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |r| r.get(0))?;
            observe(SaveStep::CheckpointTruncated);
            if busy == 0 {
                match std::fs::OpenOptions::new()
                    .write(true)
                    .open(sidecar(&self.path, "-wal"))
                {
                    Ok(wal) => wal.sync_all()?,
                    Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                    Err(e) => return Err(e.into()),
                }
            }
            observe(SaveStep::CheckpointSynced);
            self.identity.check()
        })();
        self.connection.busy_timeout(self.lock_retry_window.get())?;
        result
    }
    #[cfg(feature = "test-controls")]
    pub fn create_refusing_schema(path: &Path, lock: &Path) -> Result<Self> {
        Self::create_inner(path, true, ownership(lock, path)?)
    }
    /// Build the file out of sight and publish it whole, so a crash never leaves a
    /// half-made file holding the name the user chose.
    fn create_inner(path: &Path, refuse_schema: bool, owner: std::fs::File) -> Result<Self> {
        let parent = match path.parent() {
            Some(p) if !p.as_os_str().is_empty() => p,
            _ => Path::new("."),
        };
        let parent = parent.canonicalize()?;
        let path = parent.join(path.file_name().ok_or(Error::Missing)?);
        // A log already there would be replayed onto the new file.
        for suffix in ["", "-wal", "-shm", "-journal"] {
            if std::fs::symlink_metadata(sidecar(&path, suffix)).is_ok() {
                return Err(Error::FileExists);
            }
        }
        let workspace = tempfile::Builder::new()
            .prefix(".spectrocapture-new-")
            .tempdir_in(&parent)?;
        let built = workspace.path().join("file");
        build(&built, refuse_schema)?;
        std::fs::File::open(&built)?.sync_all()?;
        observe(SaveStep::CreateBuilt);
        publish(&built, &path)?;
        // The new name must survive power loss too. Not every volume can do this.
        let _ = std::fs::File::open(&parent).and_then(|d| d.sync_all());
        observe(SaveStep::CreatePublished);
        Self::open_owned(&path, owner)
    }
    #[cfg(feature = "test-controls")]
    pub fn fail_reader_connections(refuse: bool) {
        crate::reader::REFUSE_CONNECTIONS.with(|flag| flag.set(refuse));
    }
    pub fn reader(&self) -> Result<Reader> {
        Reader::connect(self.identity.clone())
    }
    pub fn settings(&self) -> Result<Settings> {
        self.identity.check()?;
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
        self.identity.check()?;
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
        let tx = self
            .connection
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        self.identity.check()?;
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
        commit(tx, &self.identity, "collection", id)?;
        Ok(id)
    }
    pub fn start_session(
        &mut self,
        collection_id: i64,
        device: &DeviceSnapshot,
        at: &str,
    ) -> Result<Session> {
        self.identity.check()?;
        verify(&self.connection)?;
        let tx = self
            .connection
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        self.identity.check()?;
        let active: Option<i64> = tx
            .query_row("SELECT id FROM session WHERE status='active'", [], |r| {
                r.get(0)
            })
            .optional()?;
        if let Some(id) = active {
            let session = crate::reader::read_session(&tx, id)?;
            if session.collection_id != collection_id {
                return Err(Error::ActiveSessionElsewhere);
            }
            if session.device != *device {
                return Err(Error::SessionDeviceDiffers);
            }
            return Ok(session);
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
        let session = crate::reader::read_session(&tx, id)?;
        commit(tx, &self.identity, "session", id)?;
        Ok(session)
    }
    /// U8 calls this for an active session discovered after an interruption.
    pub fn interrupt_session(&mut self, id: i64, elapsed_ms: i64, guard_count: i64) -> Result<()> {
        self.identity.check()?;
        verify(&self.connection)?;
        let tx = self
            .connection
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        self.identity.check()?;
        if tx.execute("UPDATE session SET status='interrupted',elapsed_ms=?2,guard_count=?3 WHERE id=?1 AND status='active'",params![id,elapsed_ms,guard_count])?!=1 {return Err(Error::NotFound);}
        match tx.commit() {
            Ok(()) => self.identity.check().map_err(|_| Error::CommittedFileMoved),
            Err(source) => {
                let outcome = match self.reader().and_then(|r| r.session(id)) {
                    Ok(s)
                        if s.status == SessionStatus::Interrupted
                            && s.elapsed_ms == elapsed_ms
                            && s.guard_count == guard_count =>
                    {
                        CommitOutcome::Saved
                    }
                    _ => unseen(&source),
                };
                if self.identity.check().is_err() {
                    return Err(Error::FileMovedDuringCommit);
                }
                Err(Error::Commit { outcome, source })
            }
        }
    }
    pub fn end_session(
        &mut self,
        id: i64,
        elapsed_ms: i64,
        guard_count: i64,
        at: &str,
    ) -> Result<()> {
        self.end_session_with_summary(id, elapsed_ms, guard_count, at)
            .map(|_| ())
    }
    pub fn end_session_with_summary(
        &mut self,
        id: i64,
        elapsed_ms: i64,
        guard_count: i64,
        at: &str,
    ) -> Result<crate::CaptureSummary> {
        self.identity.check()?;
        verify(&self.connection)?;
        let tx = self
            .connection
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        self.identity.check()?;
        if tx.execute("UPDATE session SET status='ended',elapsed_ms=?2,guard_count=?3,ended_at=?4 WHERE id=?1 AND status='active'",params![id,elapsed_ms,guard_count,at])? != 1 { return Err(Error::NotFound); }
        let summary = capture_summary(&tx, id)?;
        match tx.commit() {
            Ok(()) => self.identity.check().map_err(|_| Error::CommittedFileMoved),
            Err(source) => {
                let outcome = match self.reader().and_then(|r| r.session(id)) {
                    Ok(s)
                        if s.status == SessionStatus::Ended
                            && s.elapsed_ms == elapsed_ms
                            && s.guard_count == guard_count
                            && s.ended_at.as_deref() == Some(at) =>
                    {
                        CommitOutcome::Saved
                    }
                    _ => unseen(&source),
                };
                if self.identity.check().is_err() {
                    return Err(Error::FileMovedDuringCommit);
                }
                Err(Error::Commit { outcome, source })
            }
        }?;
        Ok(summary)
    }
    fn take_faults(&mut self) -> (Option<SaveStep>, Option<bool>) {
        #[cfg(feature = "test-controls")]
        {
            (
                self.fail_at.take(),
                self.commit_fault
                    .take()
                    .map(|f| f == CommitFault::AfterCommit),
            )
        }
        #[cfg(not(feature = "test-controls"))]
        {
            (None, None)
        }
    }
    fn queue_write(
        &mut self,
        session_id: i64,
        elapsed_ms: i64,
        at: &str,
        write: impl FnOnce(&Transaction<'_>, &Session, Option<SaveStep>) -> Result<Remember>,
    ) -> Result<(WriteProgress, Option<crate::CaptureSummary>)> {
        let (fail_at, commit_fault) = self.take_faults();
        self.identity.check()?;
        verify(&self.connection)?;
        let tx = self
            .connection
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        self.identity.check()?;
        let session = active_session(&tx, session_id, elapsed_ms)?;
        let before = progress_stamp(&tx, session_id)?;
        let target = write(&tx, &session, fail_at)?;
        let progress = finish_progress(&tx, &session, elapsed_ms, at, target, fail_at)?;
        let summary = if progress.status == SessionStatus::Complete {
            Some(capture_summary(&tx, session_id)?)
        } else {
            None
        };
        let after = progress_stamp(&tx, session_id)?;
        fault(fail_at, SaveStep::BeforeCommit)?;
        commit_checked(
            tx,
            &self.identity,
            CommitProbe::Progress {
                session: session_id,
                before,
                after,
            },
            commit_fault,
        )?;
        Ok((progress, summary))
    }
    pub fn set_aside(
        &mut self,
        session: i64,
        item: i64,
        cause: SetAsideCause,
        samples: &[Sample],
        elapsed_ms: i64,
        at: &str,
    ) -> Result<WriteProgress> {
        self.set_aside_with_summary(session, item, cause, samples, elapsed_ms, at)
            .map(|(progress, _)| progress)
    }
    pub fn set_aside_with_summary(
        &mut self,
        session: i64,
        item: i64,
        cause: SetAsideCause,
        samples: &[Sample],
        elapsed_ms: i64,
        at: &str,
    ) -> Result<(WriteProgress, Option<crate::CaptureSummary>)> {
        self.queue_write(session, elapsed_ms, at, |tx, session, fail_at| {
            let (state, settled) = item_state(tx, session, item)?;
            let selected: bool = tx.query_row("SELECT remembered_in_review AND remembered_item_id=?2 FROM collection WHERE id=?1", params![session.collection_id,item], |r| r.get::<_,Option<bool>>(0))?.unwrap_or(false);
            if !(state == "pending" && !settled || state == "set_aside" && selected) { return Err(Error::WrongItemState); }
            if cause == SetAsideCause::FlaggedAfterCapture {
                return Err(Error::InvalidSet("after-capture flag requires a reading"));
            }
            if samples.len() > usize::from(session.samples_per_row) {
                return Err(Error::InvalidSet("sample count"));
            }
            for sample in samples {
                if sample.raw_payload.is_some() { return Err(Error::RawPayloadUnsupported); }
                if !modes(&sample.values)?.contains(session.scan_mode.as_str()) {
                    return Err(Error::InvalidSet("session scan mode"));
                }
            }
            tx.execute("INSERT INTO attempt(session_id,item_id,outcome,cause,occurred_at) VALUES(?1,?2,'set_aside',?3,?4)", params![session.id,item,cause.as_str(),at])?;
            let attempt = tx.last_insert_rowid();
            fault(fail_at, SaveStep::Attempt)?;
            for (ordinal, sample) in samples.iter().enumerate() {
                tx.execute("INSERT INTO sample(attempt_id,ordinal,measured_at) VALUES(?1,?2,?3)", params![attempt,(ordinal+1) as i64,sample.measured_at])?;
                let id = tx.last_insert_rowid();
                fault(fail_at, SaveStep::Sample(ordinal))?;
                for (j, value) in sample.values.iter().enumerate() {
                    write_value(tx,id,value,true)?;
                    fault(fail_at, SaveStep::SampleValue(ordinal,j))?;
                }
            }
            tx.execute("UPDATE item SET state='set_aside',settled=0 WHERE id=?1", [item])?;
            fault(fail_at, SaveStep::ItemState)?;
            Ok(if state == "set_aside" { Remember::Review(None) } else { Remember::Next(item) })
        })
    }
    pub fn flag_after_capture(
        &mut self,
        session: i64,
        item: i64,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<WriteProgress> {
        self.flag_after_capture_with_summary(session, item, elapsed_ms, at)
            .map(|(progress, _)| progress)
    }
    pub fn flag_after_capture_with_summary(
        &mut self,
        session: i64,
        item: i64,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<(WriteProgress, Option<crate::CaptureSummary>)> {
        self.queue_write(session, elapsed_ms, at, |tx, session, fail_at| {
            require_item(tx, session, item, "captured", false)?;
            if tx.execute("UPDATE reading SET is_current=0 WHERE item_id=?1 AND is_current=1", [item])? != 1 {
                return Err(Error::WrongItemState);
            }
            fault(fail_at, SaveStep::Reading)?;
            tx.execute("INSERT INTO attempt(session_id,item_id,outcome,cause,occurred_at) VALUES(?1,?2,'set_aside','flagged_after_capture',?3)", params![session.id,item,at])?;
            fault(fail_at, SaveStep::Attempt)?;
            tx.execute("UPDATE item SET state='set_aside',settled=0 WHERE id=?1", [item])?;
            fault(fail_at, SaveStep::ItemState)?;
            Ok(Remember::Keep)
        })
    }
    pub fn skip_pending(
        &mut self,
        session: i64,
        item: i64,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<WriteProgress> {
        self.skip_pending_with_summary(session, item, elapsed_ms, at)
            .map(|(progress, _)| progress)
    }
    pub fn skip_pending_with_summary(
        &mut self,
        session: i64,
        item: i64,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<(WriteProgress, Option<crate::CaptureSummary>)> {
        self.queue_write(session, elapsed_ms, at, |tx, session, _| {
            require_item(tx, session, item, "pending", false)?;
            Ok(Remember::Next(item))
        })
    }
    pub fn choose_review(
        &mut self,
        session: i64,
        item: Option<i64>,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<WriteProgress> {
        self.choose_review_with_summary(session, item, elapsed_ms, at)
            .map(|(progress, _)| progress)
    }
    pub fn choose_review_with_summary(
        &mut self,
        session: i64,
        item: Option<i64>,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<(WriteProgress, Option<crate::CaptureSummary>)> {
        self.queue_write(session, elapsed_ms, at, |tx, session, _| {
            if let Some(item) = item
                && item_state(tx, session, item)?.0 != "set_aside"
            {
                return Err(Error::WrongItemState);
            }
            Ok(Remember::Review(item))
        })
    }
    pub fn leave_set_aside(
        &mut self,
        session: i64,
        item: i64,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<WriteProgress> {
        self.leave_set_aside_with_summary(session, item, elapsed_ms, at)
            .map(|(progress, _)| progress)
    }
    pub fn leave_set_aside_with_summary(
        &mut self,
        session: i64,
        item: i64,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<(WriteProgress, Option<crate::CaptureSummary>)> {
        self.queue_write(session, elapsed_ms, at, |tx, session, fail_at| {
            require_item(tx, session, item, "set_aside", false)?;
            tx.execute("UPDATE item SET settled=1 WHERE id=?1", [item])?;
            fault(fail_at, SaveStep::ItemState)?;
            let selected = tx.query_row("SELECT remembered_in_review AND remembered_item_id=?2 FROM collection WHERE id=?1", params![session.collection_id,item], |r| r.get::<_,Option<bool>>(0))?.unwrap_or(false);
            Ok(if selected { Remember::Review(None) } else { Remember::Keep })
        })
    }
    pub fn leave_all_set_aside(
        &mut self,
        session: i64,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<WriteProgress> {
        self.leave_all_set_aside_with_summary(session, elapsed_ms, at)
            .map(|(progress, _)| progress)
    }
    pub fn leave_all_set_aside_with_summary(
        &mut self,
        session: i64,
        elapsed_ms: i64,
        at: &str,
    ) -> Result<(WriteProgress, Option<crate::CaptureSummary>)> {
        self.queue_write(session, elapsed_ms, at, |tx, session, fail_at| {
            let selected: bool = tx.query_row("SELECT EXISTS(SELECT 1 FROM collection c JOIN item i ON i.id=c.remembered_item_id WHERE c.id=?1 AND c.remembered_in_review=1 AND i.state='set_aside' AND i.settled=0)", [session.collection_id], |r| r.get(0))?;
            if tx.execute("UPDATE item SET settled=1 WHERE collection_id=?1 AND state='set_aside' AND settled=0", [session.collection_id])? == 0 {
                return Err(Error::WrongItemState);
            }
            fault(fail_at, SaveStep::ItemState)?;
            Ok(if selected { Remember::Review(None) } else { Remember::Keep })
        })
    }
    pub fn save_set(&mut self, input: &Reading, elapsed_ms: i64) -> Result<SavedSet> {
        self.save_set_with_summary(input, elapsed_ms)
            .map(|(saved, _)| saved)
    }
    pub fn save_set_with_summary(
        &mut self,
        input: &Reading,
        elapsed_ms: i64,
    ) -> Result<(SavedSet, Option<crate::CaptureSummary>)> {
        let (fail_at, commit_fault) = self.take_faults();
        self.identity.check()?;
        verify(&self.connection)?;
        if input.samples.iter().any(|s| s.raw_payload.is_some()) {
            return Err(Error::RawPayloadUnsupported);
        }
        validate(input)?;
        let tx = self
            .connection
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        self.identity.check()?;
        let session = active_session(
            &tx,
            input.session_id.ok_or(Error::SessionNotActive)?,
            elapsed_ms,
        )?;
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
        let state = item_state(&tx, &session, input.item_id)?;
        if state.0 == "captured" {
            return Err(Error::WrongItemState);
        }
        let count = i64::from(session.samples_per_row);
        let mode = &session.scan_mode;
        if input.samples.len() as i64 != count || !input.values.iter().any(|v| v.scan_mode == *mode)
        {
            return Err(Error::InvalidSet("session settings or elapsed time"));
        }
        if session.device != input.device {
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
        // Only a review scans a row that was set aside. The stored mark can outlive its review.
        let target = if state.0 == "set_aside" {
            Remember::Review(None)
        } else {
            Remember::Next(input.item_id)
        };
        let progress = finish_progress(
            &tx,
            &session,
            elapsed_ms,
            &input.recorded_at,
            target,
            fail_at,
        )?;
        let summary = if progress.status == SessionStatus::Complete {
            Some(capture_summary(&tx, session.id)?)
        } else {
            None
        };
        fault(fail_at, SaveStep::BeforeCommit)?;
        commit_checked(tx, &self.identity, CommitProbe::Reading(id), commit_fault)?;
        Ok((
            SavedSet {
                reading_id: id,
                progress,
            },
            summary,
        ))
    }
}
fn build(path: &Path, _refuse_schema: bool) -> Result<()> {
    let mut connection = Connection::open(path)?;
    configure(&connection)?;
    let tx = connection.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
    tx.pragma_update(None, "application_id", APPLICATION_ID)?;
    tx.pragma_update(None, "user_version", DEVELOPMENT_VERSION)?;
    tx.execute_batch(SCHEMA)?;
    tx.execute(
        "INSERT INTO comparison_data(id,unicode_version) VALUES(1,?1)",
        [UNICODE_VERSION],
    )?;
    #[cfg(feature = "test-controls")]
    if _refuse_schema {
        return Err(Error::InvalidSet("injected schema failure"));
    }
    tx.commit()?;
    let busy: i64 = connection.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |r| r.get(0))?;
    if busy != 0 {
        return Err(Error::Busy);
    }
    connection.close().map_err(|(_, e)| e.into())
}
/// Never replaces a file that appeared in the meantime.
fn publish(built: &Path, path: &Path) -> Result<()> {
    let taken = |e: std::io::Error| match e.kind() {
        std::io::ErrorKind::AlreadyExists => Error::FileExists,
        _ => e.into(),
    };
    match tempfile::TempPath::try_from_path(built)?.persist_noclobber(path) {
        Ok(()) => Ok(()),
        // exFAT and some network volumes cannot rename without replacing. Hold the
        // name with an empty file of our own, then replace exactly that.
        Err(e) if e.error.kind() == std::io::ErrorKind::Unsupported => {
            std::fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(path)
                .map_err(taken)?;
            std::fs::rename(&e.path, path).map_err(|error| {
                let _ = std::fs::remove_file(path);
                error.into()
            })
        }
        Err(e) => Err(taken(e.error)),
    }
}
fn commit(tx: Transaction<'_>, identity: &Arc<FileIdentity>, table: &str, id: i64) -> Result<()> {
    // A failed COMMIT can already be durable. Query through an independent reader,
    // after the transaction has closed, before choosing a reported outcome.
    match tx.commit() {
        Ok(()) => {
            observe(SaveStep::AfterCommit);
            identity.check().map_err(|_| Error::CommittedFileMoved)
        }
        Err(source) => Err(commit_error(identity, table, id, source)),
    }
}
/// A failed sync can leave a complete commit in the log that no live reader sees, and
/// recovery after a crash would bring it back. Only a commit refused at the lock wrote nothing.
fn unseen(source: &rusqlite::Error) -> CommitOutcome {
    match source.sqlite_error_code() {
        Some(rusqlite::ErrorCode::DatabaseBusy) => CommitOutcome::NotSaved,
        _ => CommitOutcome::Unknown,
    }
}
fn commit_error(
    identity: &Arc<FileIdentity>,
    table: &str,
    id: i64,
    source: rusqlite::Error,
) -> Error {
    // Refuse reconciliation at a replacement path; no reader may create it.
    if identity.check().is_err() {
        return Error::FileMovedDuringCommit;
    }
    let outcome = match Reader::connect(identity.clone()).and_then(|r| r.exists(table, id)) {
        Ok(true) => CommitOutcome::Saved,
        _ => unseen(&source),
    };
    if identity.check().is_err() {
        return Error::FileMovedDuringCommit;
    }
    Error::Commit { outcome, source }
}

fn fault(at: Option<SaveStep>, step: SaveStep) -> Result<()> {
    observe(step);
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
        let w = Writer::create_with_lock(&path, &dir.path().join("owner")).unwrap();
        std::fs::rename(&path, dir.path().join("moved")).unwrap();
        let source = rusqlite::Error::SqliteFailure(
            rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_IOERR_FSYNC),
            None,
        );
        assert!(matches!(
            commit_error(&w.identity, "reading", 1, source),
            Error::FileMovedDuringCommit
        ));
        assert!(!path.exists());
    }
    #[test]
    fn a_commit_no_reader_sees_is_only_called_unsaved_when_nothing_was_written() {
        let dir = tempfile::tempdir().unwrap();
        let w =
            Writer::create_with_lock(&dir.path().join("data"), &dir.path().join("owner")).unwrap();
        for (code, expected) in [
            (rusqlite::ffi::SQLITE_BUSY, CommitOutcome::NotSaved),
            (rusqlite::ffi::SQLITE_FULL, CommitOutcome::Unknown),
            (rusqlite::ffi::SQLITE_IOERR_FSYNC, CommitOutcome::Unknown),
        ] {
            let source = rusqlite::Error::SqliteFailure(rusqlite::ffi::Error::new(code), None);
            assert!(matches!(
                commit_error(&w.identity, "reading", 1, source),
                Error::Commit { outcome, .. } if outcome == expected
            ));
        }
    }
    #[test]
    fn wrong_writer_settings_are_named_and_refused() {
        let dir = tempfile::tempdir().unwrap();
        let w = Writer::create_with_lock(
            &dir.path().join("settings.sqlite"),
            &dir.path().join("owner"),
        )
        .unwrap();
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

impl Drop for Writer {
    fn drop(&mut self) {
        // Never checkpoint a moved file. NO_CKPT_ON_CLOSE also protects it when the
        // last reader closes later. A normal close re-enables SQLite's cleanup.
        if self.identity.check().is_ok() && self.idle().is_ok() {
            let _ = self.connection.set_db_config(
                rusqlite::config::DbConfig::SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE,
                false,
            );
        }
    }
}

fn observe(_step: SaveStep) {
    #[cfg(feature = "test-controls")]
    test_observer::observe(_step);
}
#[cfg(feature = "test-controls")]
mod test_observer {
    use super::SaveStep;
    use std::cell::RefCell;
    type Hook = Box<dyn FnMut(SaveStep)>;
    thread_local! { static HOOK: RefCell<Option<Hook>> = RefCell::new(None); }
    pub fn observe(step: SaveStep) {
        HOOK.with(|h| {
            if let Some(f) = h.borrow_mut().as_mut() {
                f(step);
            }
        });
    }
    pub fn set(hook: Option<Hook>) {
        HOOK.with(|h| *h.borrow_mut() = hook);
    }
}
#[cfg(feature = "test-controls")]
pub fn set_step_observer(hook: Option<Box<dyn FnMut(SaveStep)>>) {
    test_observer::set(hook);
}

// Keep the sole writer connection alive until every reader has closed, so the
// last close can clean the sidecars through a writable SQLite connection.
struct WriterConnection {
    inner: Option<Connection>,
    identity: Arc<FileIdentity>,
}
impl WriterConnection {
    fn new(connection: Connection, identity: Arc<FileIdentity>) -> Self {
        Self {
            inner: Some(connection),
            identity,
        }
    }
}
impl std::ops::Deref for WriterConnection {
    type Target = Connection;
    fn deref(&self) -> &Connection {
        self.inner.as_ref().unwrap()
    }
}
impl std::ops::DerefMut for WriterConnection {
    fn deref_mut(&mut self) -> &mut Connection {
        self.inner.as_mut().unwrap()
    }
}
impl Drop for WriterConnection {
    fn drop(&mut self) {
        *self.identity.deferred_writer.lock().unwrap() = self.inner.take();
    }
}

#[derive(Clone, Copy)]
enum Remember {
    Next(i64),
    Review(Option<i64>),
    Keep,
}
fn active_session(tx: &Transaction<'_>, id: i64, elapsed_ms: i64) -> Result<Session> {
    let session = crate::reader::read_session(tx, id).map_err(|e| match e {
        Error::Sql(rusqlite::Error::QueryReturnedNoRows) => Error::SessionNotActive,
        other => other,
    })?;
    if session.status != SessionStatus::Active {
        return Err(Error::SessionNotActive);
    }
    if elapsed_ms < session.elapsed_ms {
        return Err(Error::InvalidSet("elapsed time went backwards"));
    }
    Ok(session)
}
fn item_state(tx: &Transaction<'_>, session: &Session, item: i64) -> Result<(String, bool)> {
    tx.query_row(
        "SELECT state,settled FROM item WHERE id=?1 AND collection_id=?2",
        params![item, session.collection_id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )
    .optional()?
    .ok_or(Error::WrongItemState)
}
fn require_item(
    tx: &Transaction<'_>,
    session: &Session,
    item: i64,
    state: &str,
    settled: bool,
) -> Result<()> {
    let found = item_state(tx, session, item)?;
    if found.0 != state || found.1 != settled {
        return Err(Error::WrongItemState);
    }
    Ok(())
}
fn next_row(tx: &Transaction<'_>, collection: i64, after: i64) -> Result<Option<i64>> {
    let position: i64 = tx.query_row("SELECT position FROM item WHERE id=?1", [after], |r| {
        r.get(0)
    })?;
    Ok(tx.query_row("SELECT id FROM item WHERE collection_id=?1 AND state='pending' ORDER BY CASE WHEN (position,id)>(?2,?3) THEN 0 ELSE 1 END,position,id LIMIT 1",params![collection,position,after],|r|r.get(0)).optional()?)
}
fn finish_progress(
    tx: &Transaction<'_>,
    session: &Session,
    elapsed_ms: i64,
    at: &str,
    target: Remember,
    fail_at: Option<SaveStep>,
) -> Result<WriteProgress> {
    tx.execute(
        "UPDATE session SET elapsed_ms=?2 WHERE id=?1",
        params![session.id, elapsed_ms],
    )?;
    fault(fail_at, SaveStep::Elapsed)?;
    let (pending,undecided):(bool,bool)=tx.query_row("SELECT EXISTS(SELECT 1 FROM item WHERE collection_id=?1 AND state='pending'),EXISTS(SELECT 1 FROM item WHERE collection_id=?1 AND state='set_aside' AND settled=0)",[session.collection_id],|r|Ok((r.get(0)?,r.get(1)?)))?;
    let (mut remembered, mut review) = match target {
        Remember::Next(after) => {
            let next = next_row(tx, session.collection_id, after)?;
            (next, next.is_none() && undecided)
        }
        Remember::Review(item) => (item, item.is_some() || undecided),
        Remember::Keep => {
            let (item, review): (Option<i64>, bool) = tx.query_row(
                "SELECT remembered_item_id,remembered_in_review FROM collection WHERE id=?1",
                [session.collection_id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )?;
            let (valid, aside) = item.map(|id|tx.query_row("SELECT state='pending' OR state='set_aside',state='set_aside' FROM item WHERE id=?1",[id],|r|Ok((r.get::<_,bool>(0)?,r.get::<_,bool>(1)?)))).transpose()?.unwrap_or((false,false));
            (
                item.filter(|_| valid),
                review && aside || undecided && (review || !pending),
            )
        }
    };
    let complete = !pending && !undecided;
    if complete {
        remembered = None;
        review = false;
    }
    tx.execute(
        "UPDATE collection SET remembered_item_id=?2 WHERE id=?1",
        params![session.collection_id, remembered],
    )?;
    // Clearing the row fires the old file's forget-review trigger; set the mark afterwards.
    tx.execute(
        "UPDATE collection SET remembered_in_review=?2 WHERE id=?1",
        params![session.collection_id, review],
    )?;
    fault(fail_at, SaveStep::RememberedRow)?;
    if complete {
        tx.execute(
            "UPDATE session SET status='complete',ended_at=?2 WHERE id=?1",
            params![session.id, at],
        )?;
    }
    fault(fail_at, SaveStep::Completion)?;
    Ok(WriteProgress {
        status: if complete {
            SessionStatus::Complete
        } else {
            SessionStatus::Active
        },
        remembered_item_id: remembered,
    })
}

pub(crate) fn progress_stamp(c: &Connection, session: i64) -> Result<Vec<rusqlite::types::Value>> {
    Ok(c.query_row(
        "SELECT s.status,s.elapsed_ms,s.ended_at,c.remembered_item_id,c.remembered_in_review,
        (SELECT count(*) FROM item WHERE collection_id=c.id AND state='pending'),
        (SELECT count(*) FROM item WHERE collection_id=c.id AND state='set_aside' AND settled=0)
        FROM session s JOIN collection c ON c.id=s.collection_id WHERE s.id=?1",
        [session],
        |r| {
            (0..7)
                .map(|i| r.get(i))
                .collect::<rusqlite::Result<Vec<_>>>()
        },
    )?)
}
enum CommitProbe {
    Reading(i64),
    Progress {
        session: i64,
        before: Vec<rusqlite::types::Value>,
        after: Vec<rusqlite::types::Value>,
    },
}
impl CommitProbe {
    fn saved(&self, identity: &Arc<FileIdentity>) -> Result<bool> {
        let reader = Reader::connect(identity.clone())?;
        match self {
            Self::Reading(id) => reader.exists("reading", *id),
            Self::Progress {
                session,
                before,
                after,
            } => Ok(before != after && reader.progress_stamp(*session)? == *after),
        }
    }
}
fn checked_commit_error(
    identity: &Arc<FileIdentity>,
    probe: &CommitProbe,
    source: rusqlite::Error,
) -> Error {
    if identity.check().is_err() {
        return Error::FileMovedDuringCommit;
    }
    let outcome = if probe.saved(identity).unwrap_or(false) {
        CommitOutcome::Saved
    } else {
        unseen(&source)
    };
    if identity.check().is_err() {
        return Error::FileMovedDuringCommit;
    }
    Error::Commit { outcome, source }
}
fn commit_checked(
    tx: Transaction<'_>,
    identity: &Arc<FileIdentity>,
    probe: CommitProbe,
    injected: Option<bool>,
) -> Result<()> {
    if let Some(after) = injected {
        if after {
            tx.commit()
                .map_err(|source| checked_commit_error(identity, &probe, source))?;
        } else {
            drop(tx);
        }
        let source = rusqlite::Error::SqliteFailure(
            rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_IOERR_FSYNC),
            None,
        );
        return Err(checked_commit_error(identity, &probe, source));
    }
    tx.commit()
        .map_err(|source| checked_commit_error(identity, &probe, source))?;
    observe(SaveStep::AfterCommit);
    identity.check().map_err(|_| Error::CommittedFileMoved)
}

pub(crate) fn capture_summary(
    connection: &Connection,
    session: i64,
) -> Result<crate::CaptureSummary> {
    Ok(connection.query_row("WITH RECURSIVE chain(id,previous_session_id,elapsed_ms) AS (
        SELECT id,previous_session_id,elapsed_ms FROM session WHERE id=?1 UNION
        SELECT s.id,s.previous_session_id,s.elapsed_ms FROM session s JOIN chain c ON s.id=c.previous_session_id)
        SELECT (SELECT count(*) FROM item WHERE collection_id=s.collection_id AND state='captured'),
        (SELECT sum(elapsed_ms) FROM chain),
        (SELECT count(DISTINCT item_id) FROM reading WHERE session_id IN (SELECT id FROM chain))
        FROM session s WHERE s.id=?1", [session], |r| Ok(crate::CaptureSummary {
            captured: r.get(0)?, elapsed_ms: r.get(1)?, chain_captured: r.get(2)?,
        }))?)
}
