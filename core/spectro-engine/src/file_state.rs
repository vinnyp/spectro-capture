//! Synchronous file owner for the writer thread. It starts no threads itself.
use spectro_store::{Result, Writer};
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FileState {
    Closed,
    Open(PathBuf),
    Moved(PathBuf),
}

#[derive(Default)]
pub struct FileOwner {
    writer: Option<Writer>,
    path: Option<PathBuf>,
}
impl FileOwner {
    pub fn create(&mut self, path: &Path, lock: &Path) -> Result<()> {
        let _ = self.close();
        let writer = Writer::create_with_lock(path, lock)?;
        self.writer = Some(writer);
        self.path = Some(path.to_owned());
        Ok(())
    }
    pub fn open(&mut self, path: &Path, lock: &Path) -> Result<()> {
        // What the old file could not finish stays safe in its log; it is not this file's problem.
        let _ = self.close();
        let writer = Writer::open(path, lock)?;
        self.writer = Some(writer);
        self.path = Some(path.to_owned());
        Ok(())
    }
    pub fn writer(&mut self) -> Option<&mut Writer> {
        self.writer.as_mut()
    }
    pub fn state(&self) -> FileState {
        match (&self.writer, &self.path) {
            (Some(w), Some(p)) if w.path_is_current().is_ok() => FileState::Open(p.clone()),
            (Some(_), Some(p)) => FileState::Moved(p.clone()),
            _ => FileState::Closed,
        }
    }
    pub fn idle(&self) -> Result<()> {
        if let Some(w) = &self.writer {
            w.idle()?;
        }
        Ok(())
    }
    pub fn close(&mut self) -> Result<()> {
        if let Some(w) = self.writer.take() {
            self.path = None;
            // A moved file can always be closed; no checkpoint may touch it.
            if w.path_is_current().is_ok() {
                w.close()?;
            }
        }
        Ok(())
    }
}
