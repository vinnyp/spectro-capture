use crate::{Error, Result};
use std::{
    fs::File,
    io::{Read, Seek, SeekFrom, Write},
    os::unix::{ffi::OsStrExt, fs::MetadataExt},
    path::{Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering},
};

/// Shared by all connections. Fields drop only after the last connection closes, in this
/// order: the writer's connection, then the long-lived handle, then the ownership lock.
pub(crate) struct FileIdentity {
    // A closed Writer leaves its connection here until the last reader closes.
    pub deferred_writer: std::sync::Mutex<Option<rusqlite::Connection>>,
    pub path: PathBuf,
    pub file: File,
    pub device: u64,
    pub inode: u64,
    moved: AtomicBool,
    // The caller supplies a per-user location shared by every build.
    ownership: File,
}
impl FileIdentity {
    pub fn new(path: &Path, file: File, ownership: File) -> Result<Self> {
        let m = file.metadata()?;
        let this = Self {
            deferred_writer: std::sync::Mutex::new(None),
            path: path.to_owned(),
            file,
            device: m.dev(),
            inode: m.ino(),
            moved: AtomicBool::new(false),
            ownership,
        };
        this.check()?;
        Ok(this)
    }
    pub fn check(&self) -> Result<()> {
        if self.moved.load(Ordering::Acquire) {
            return Err(Error::FileMoved);
        }
        let matches = match std::fs::metadata(&self.path) {
            Ok(m) => m.is_file() && m.dev() == self.device && m.ino() == self.inode,
            Err(e)
                if matches!(
                    e.kind(),
                    std::io::ErrorKind::NotFound | std::io::ErrorKind::NotADirectory
                ) =>
            {
                false
            }
            // Not being allowed to look is not evidence that the file moved.
            Err(e) => return Err(e.into()),
        };
        if !matches {
            self.moved.store(true, Ordering::Release);
            return Err(Error::FileMoved);
        }
        Ok(())
    }
    /// A log is matched to its file by name alone, so SQLite would replay one left by a
    /// replaced file onto its replacement. The ownership file remembers whose log it is,
    /// until ADR-0003 §5's full record exists. The device number changes between mounts.
    pub fn check_log_owner(&self) -> Result<()> {
        let mut record = String::new();
        let mut file = &self.ownership;
        file.seek(SeekFrom::Start(0))?;
        if file.read_to_string(&mut record).is_err() {
            return Ok(());
        }
        match record.trim_end().split_once(' ') {
            Some((inode, path))
                if path == self.recorded_path() && inode != self.inode.to_string() =>
            {
                Err(Error::LogFromAnotherFile)
            }
            _ => Ok(()),
        }
    }
    pub fn record_log_owner(&self) -> Result<()> {
        let mut file = &self.ownership;
        file.set_len(0)?;
        file.seek(SeekFrom::Start(0))?;
        writeln!(file, "{} {}", self.inode, self.recorded_path())?;
        Ok(file.sync_all()?)
    }
    fn recorded_path(&self) -> String {
        let bytes = self.path.as_os_str().as_bytes();
        bytes.iter().map(|b| format!("{b:02x}")).collect()
    }
}

pub(crate) fn sidecar(path: &Path, suffix: &str) -> PathBuf {
    let mut name = path.as_os_str().to_os_string();
    name.push(suffix);
    name.into()
}

const OWNERSHIP_GRACE: std::time::Duration = std::time::Duration::from_millis(500);

pub(crate) fn ownership(path: &Path, database: &Path) -> Result<File> {
    // The separate lock must never create the database itself on a missing open.
    if std::path::absolute(path)? == std::path::absolute(database)?
        || std::fs::metadata(path)
            .ok()
            .zip(std::fs::metadata(database).ok())
            .is_some_and(|(a, b)| a.dev() == b.dev() && a.ino() == b.ino())
    {
        return Err(Error::InvalidSet("ownership lock must be a separate file"));
    }
    let file = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(path)
        .map_err(Error::LockUnavailable)?;
    // A copy that is just quitting, or a process being started that briefly inherits the
    // handle, still holds the lock for a moment. That is not a second running copy.
    let deadline = std::time::Instant::now() + OWNERSHIP_GRACE;
    loop {
        match file.try_lock() {
            Ok(()) => return Ok(file),
            Err(std::fs::TryLockError::WouldBlock) => {
                if std::time::Instant::now() >= deadline {
                    return Err(Error::LockedByAnotherApp);
                }
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            Err(std::fs::TryLockError::Error(e)) => return Err(Error::LockUnavailable(e)),
        }
    }
}
