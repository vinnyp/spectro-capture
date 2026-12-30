//! SQLite file creation, transactional writes and independent read-only queries.
#![forbid(unsafe_code)]
mod reader;
mod writer;
pub use reader::{CollectionSnapshot, Reader};
#[cfg(feature = "test-controls")]
pub use writer::{CommitFault, SaveStep};
pub use writer::{Settings, Writer};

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
    Io(std::io::Error),
    Json(serde_json::Error),
    FileExists,
    SQLiteTooOld,
    SettingMismatch(&'static str),
    DuplicateCollectionName,
    DuplicateCode,
    EmptyKey,
    CurrentReadingExists,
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
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for Error {}
impl From<rusqlite::Error> for Error {
    fn from(e: rusqlite::Error) -> Self {
        Self::Sql(e)
    }
}
impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Self::Io(e)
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
