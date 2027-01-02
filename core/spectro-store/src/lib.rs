//! SQLite file creation, transactional writes and independent read-only queries.
#![forbid(unsafe_code)]
mod open;
mod path_check;
mod reader;
mod writer;
pub use open::CreateFailure;
pub use reader::{CaptureSummary, CollectionSnapshot, CollectionSummary, Reader};
pub use writer::interactions::Interaction;
#[cfg(feature = "test-controls")]
pub use writer::{CommitFault, SaveStep, set_step_observer};
pub use writer::{Settings, Writer};
/// Data Foundation F73 candidate; production writes never use SQLite's 5 s default.
pub const LOCK_RETRY_WINDOW: std::time::Duration = std::time::Duration::from_secs(2);

pub const APPLICATION_ID: i32 = 0x53504350;
/// Development files can never be mistaken for a released format.
pub const DEVELOPMENT_VERSION: i32 = -1;
pub const SQLITE_READER_FLOOR: &str = "3.43.2";
pub const SCHEMA: &str = include_str!("schema/tables.sql");

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CommitOutcome {
    Saved,
    NotSaved,
    Unknown,
}
#[derive(Debug)]
pub enum Error {
    Sql(rusqlite::Error),
    Missing,
    NotOurs,
    NewerFormat,
    Damaged,
    NoPermission,
    VolumeFull,
    LockedByAnotherApp,
    /// The ownership lock itself could not be made; says nothing about the data file.
    LockUnavailable(std::io::Error),
    /// A log was left by a different file at this path. Replaying it would overwrite this one.
    LogFromAnotherFile,
    SessionDeviceDiffers,
    Busy,
    IoFailure,
    FileMoved,
    /// COMMIT succeeded, but the path changed: do not claim a normal save or a lost save.
    CommittedFileMoved,
    /// Path changed while COMMIT failed or was being reconciled: durability is unknown.
    FileMovedDuringCommit,
    Create(CreateFailure),
    Io(std::io::Error),
    Json(serde_json::Error),
    FileExists,
    SQLiteTooOld,
    SettingMismatch(&'static str),
    DuplicateCollectionName,
    DuplicateCode,
    EmptyKey,
    CurrentReadingExists,
    WrongItemState,
    SessionNotActive,
    RawPayloadUnsupported,
    ActiveSessionElsewhere,
    InvalidSet(&'static str),
    NotFound,
    Commit {
        outcome: CommitOutcome,
        source: rusqlite::Error,
    },
    #[cfg(feature = "test-controls")]
    Injected(SaveStep),
}
/// Cause is separate from whether a failed COMMIT may already be durable.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WriteFailure {
    Locked,
    NoRoom,
    NoPermission,
    Io,
}
impl Error {
    pub fn write_failure(&self) -> Option<WriteFailure> {
        match self {
            Self::Busy => Some(WriteFailure::Locked),
            Self::VolumeFull => Some(WriteFailure::NoRoom),
            Self::NoPermission => Some(WriteFailure::NoPermission),
            Self::IoFailure | Self::Io(_) => Some(WriteFailure::Io),
            Self::Commit { source, .. } | Self::Sql(source) => match source.sqlite_error_code() {
                Some(rusqlite::ErrorCode::DatabaseBusy | rusqlite::ErrorCode::DatabaseLocked) => {
                    Some(WriteFailure::Locked)
                }
                Some(rusqlite::ErrorCode::DiskFull) => Some(WriteFailure::NoRoom),
                Some(rusqlite::ErrorCode::ReadOnly | rusqlite::ErrorCode::PermissionDenied) => {
                    Some(WriteFailure::NoPermission)
                }
                Some(rusqlite::ErrorCode::SystemIoFailure) => Some(WriteFailure::Io),
                _ => None,
            },
            _ => None,
        }
    }
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for Error {}
impl From<rusqlite::Error> for Error {
    fn from(e: rusqlite::Error) -> Self {
        match e.sqlite_error_code() {
            Some(rusqlite::ErrorCode::DatabaseBusy | rusqlite::ErrorCode::DatabaseLocked) => {
                Self::Busy
            }
            Some(rusqlite::ErrorCode::DiskFull) => Self::VolumeFull,
            Some(rusqlite::ErrorCode::ReadOnly | rusqlite::ErrorCode::PermissionDenied) => {
                Self::NoPermission
            }
            Some(rusqlite::ErrorCode::SystemIoFailure) => Self::IoFailure,
            Some(rusqlite::ErrorCode::DatabaseCorrupt | rusqlite::ErrorCode::NotADatabase) => {
                Self::Damaged
            }
            _ => Self::Sql(e),
        }
    }
}
impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        match e.kind() {
            std::io::ErrorKind::NotFound => Self::Missing,
            std::io::ErrorKind::PermissionDenied => Self::NoPermission,
            std::io::ErrorKind::StorageFull => Self::VolumeFull,
            _ => Self::Io(e),
        }
    }
}
impl From<serde_json::Error> for Error {
    fn from(e: serde_json::Error) -> Self {
        Self::Json(e)
    }
}
pub type Result<T> = std::result::Result<T, Error>;

/// Copy the seam's identity into a durable device snapshot, keeping unknowns absent.
pub fn device_snapshot(
    identity: &spectro_device::DeviceIdentity,
) -> spectro_catalog::DeviceSnapshot {
    spectro_catalog::DeviceSnapshot {
        kind: match identity.kind {
            spectro_device::DeviceKind::Live => "live",
            spectro_device::DeviceKind::Simulated => "simulated",
            spectro_device::DeviceKind::Imported => "imported",
        }
        .into(),
        model: Some(identity.model.clone()),
        serial: identity.serial.clone(),
        firmware: identity.firmware.clone(),
    }
}

const _: () = assert!(libsqlite3_sys::SQLITE_VERSION_NUMBER >= 3_055_000);
