use super::*;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Interaction {
    pub session_id: Option<i64>,
    pub elapsed_ms: i64,
    pub recorded_at: String,
    pub version: String,
    pub step: Option<i64>,
    pub kind: String,
    pub action: Option<String>,
    pub input: Option<String>,
    pub surface: Option<String>,
    pub outcome: Option<String>,
    pub reason: Option<String>,
    pub item_id: Option<i64>,
    pub target_item_id: Option<i64>,
    pub needed: Option<Vec<String>>,
    pub waiting: bool,
}
const TABLE: &str = "CREATE TABLE IF NOT EXISTS seam_interaction (
    id INTEGER PRIMARY KEY,
    session_id INTEGER,
    elapsed_ms INTEGER NOT NULL CHECK (elapsed_ms >= 0),
    recorded_at TEXT NOT NULL CHECK (recorded_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z'),
    version TEXT NOT NULL CHECK (version IN ('takeover','liveCollection')),
    step INTEGER CHECK (step BETWEEN 1 AND 18),
    kind TEXT NOT NULL CHECK (kind IN ('run_started','run_finished','run_abandoned','step_started','step_ended','press','move')),
    action TEXT,
    input TEXT CHECK (input IN ('key','pointer','other')),
    surface TEXT,
    outcome TEXT CHECK (outcome IN ('accepted','rejected','ignored')),
    reason TEXT,
    item_id INTEGER,
    target_item_id INTEGER,
    needed TEXT CHECK (CASE WHEN json_valid(needed) THEN json_type(needed)='array' ELSE needed IS NULL END),
    waiting INTEGER NOT NULL CHECK (waiting IN (0,1))
) STRICT";
impl Writer {
    pub fn record_interactions(&mut self, entries: &[Interaction]) -> Result<()> {
        if entries.is_empty() {
            return Ok(());
        }
        let (fail_at, commit_fault) = self.take_faults();
        self.identity.check()?;
        verify(&self.connection)?;
        self.connection.busy_timeout(std::time::Duration::ZERO)?;
        let result = (|| {
            let tx = self
                .connection
                .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
            self.identity.check()?;
            tx.execute_batch(TABLE)?;
            fault(fail_at, SaveStep::Reading)?;
            for (index, e) in entries.iter().enumerate() {
                let needed = e.needed.as_ref().map(serde_json::to_string).transpose()?;
                tx.execute("INSERT INTO seam_interaction (session_id,elapsed_ms,recorded_at,version,step,kind,action,input,surface,outcome,reason,item_id,target_item_id,needed,waiting) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15)",
                params![e.session_id,e.elapsed_ms,e.recorded_at,e.version,e.step,e.kind,e.action,e.input,e.surface,e.outcome,e.reason,e.item_id,e.target_item_id,needed,e.waiting])?;
                fault(fail_at, SaveStep::Sample(index))?;
            }
            fault(fail_at, SaveStep::BeforeCommit)?;
            let id = tx.last_insert_rowid();
            if let Some(after) = commit_fault {
                if after {
                    tx.commit()?;
                } else {
                    drop(tx);
                }
                let source = rusqlite::Error::SqliteFailure(
                    rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_IOERR_FSYNC),
                    None,
                );
                return Err(commit_error(&self.identity, "seam_interaction", id, source));
            }
            commit(tx, &self.identity, "seam_interaction", id)
        })();
        self.connection.busy_timeout(self.lock_retry_window.get())?;
        match result {
            Err(Error::Commit {
                outcome: CommitOutcome::Saved,
                ..
            }) => Ok(()),
            other => other,
        }
    }
}
