use crate::{Error, Result};
use std::{
    fs::File,
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering},
};

/// Shared by all connections. Fields drop only after the last connection closes.
pub(crate) struct FileIdentity {
    // A closed Writer leaves its connection here until the last reader closes.
    pub deferred_writer: std::sync::Mutex<Option<rusqlite::Connection>>,
    pub path: PathBuf,
    pub file: File,
    pub device: u64,
    pub inode: u64,
    moved: AtomicBool,
    // The caller supplies a per-user location shared by every build.
    _ownership: File,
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
            _ownership: ownership,
        };
        this.check()?;
        Ok(this)
    }
    pub fn check(&self) -> Result<()> {
        let matches = std::fs::metadata(&self.path)
            .is_ok_and(|m| m.is_file() && m.dev() == self.device && m.ino() == self.inode);
        if self.moved.load(Ordering::Acquire) || !matches {
            self.moved.store(true, Ordering::Release);
            return Err(Error::FileMoved);
        }
        Ok(())
    }
}

pub(crate) fn sidecar(path: &Path, suffix: &str) -> PathBuf {
    let mut name = path.as_os_str().to_os_string();
    name.push(suffix);
    name.into()
}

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
    match file.try_lock() {
        Ok(()) => Ok(file),
        Err(std::fs::TryLockError::WouldBlock) => Err(Error::LockedByAnotherApp),
        Err(std::fs::TryLockError::Error(e)) => Err(Error::LockUnavailable(e)),
    }
}

impl Drop for FileIdentity {
    fn drop(&mut self) {
        // The path can move after Writer::close while readers still exist. Never
        // let SQLite checkpoint on the final close in that case.
        if self.check().is_err()
            && let Some(c) = self.deferred_writer.get_mut().unwrap().as_ref()
        {
            let _ = c.set_db_config(
                rusqlite::config::DbConfig::SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE,
                true,
            );
        }
        // Field order closes deferred_writer before the long-lived main handle
        // and ownership lock. No connection can outlive that handle.
    }
}
