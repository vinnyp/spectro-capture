use crate::path_check::{FileIdentity, sidecar};
use crate::{APPLICATION_ID, DEVELOPMENT_VERSION, Error, Result, SCHEMA};
use rusqlite::{Connection, OpenFlags};
use std::{
    fs::File,
    io::{Read, Seek, SeekFrom, Write},
    os::unix::ffi::OsStrExt,
    path::Path,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CreateFailure {
    NoRoom,
    NoPermission,
    PlaceGone,
    NameTaken,
    Other,
}

pub(crate) fn create_error(error: Error) -> Error {
    let kind = match error.write_failure() {
        Some(crate::WriteFailure::NoRoom) => return Error::Create(CreateFailure::NoRoom),
        Some(crate::WriteFailure::NoPermission) => {
            return Error::Create(CreateFailure::NoPermission);
        }
        _ => match error {
            Error::FileExists => CreateFailure::NameTaken,
            Error::Missing => CreateFailure::PlaceGone,
            Error::NoPermission => CreateFailure::NoPermission,
            Error::VolumeFull => CreateFailure::NoRoom,
            Error::LockedByAnotherApp | Error::LockUnavailable(_) => return error,
            _ => CreateFailure::Other,
        },
    };
    Error::Create(kind)
}

pub(crate) fn validate(identity: &FileIdentity) -> Result<()> {
    identity.check()?;
    let mut handle = &identity.file;
    handle.seek(SeekFrom::Start(0))?;
    let mut header = [0u8; 100];
    let mut read = 0;
    while read < header.len() {
        match handle.read(&mut header[read..]) {
            Ok(0) => break,
            Ok(n) => read += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Err(e) => return Err(e.into()),
        }
    }
    let magic = b"SQLite format 3\0";
    let compared = read.min(magic.len());
    if header[..compared] != magic[..compared] {
        return Err(Error::NotOurs);
    }
    if read < header.len() {
        return Err(Error::Damaged);
    }
    let integer = |offset| i32::from_be_bytes(header[offset..offset + 4].try_into().unwrap());
    if integer(68) != APPLICATION_ID {
        return Err(Error::NotOurs);
    }
    if integer(60) != DEVELOPMENT_VERSION {
        return Err(Error::NewerFormat);
    }
    // Development files are never upgraded. A version bump committed only in the
    // log must be refused too, and merely opening the original could change it.
    // Another tool may have left a rollback journal, which needs replaying as well.
    let mut leftovers = Vec::new();
    for suffix in ["-wal", "-journal"] {
        match std::fs::metadata(sidecar(&identity.path, suffix)) {
            Ok(m) if m.len() > 0 => leftovers.push(suffix),
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(e.into()),
            _ => {}
        }
    }
    if leftovers.is_empty() {
        // Check in place. `immutable` takes no locks and creates nothing beside
        // the file, so a large file is never copied.
        let c = Connection::open_with_flags(
            immutable_uri(&identity.path),
            OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_URI,
        )?;
        check_file(&c)?;
        drop(c);
        return identity.check();
    }
    identity.check_log_owner()?;
    // A crash left this. SQLite sees only a private copy until checks pass.
    let temp = tempfile::tempdir()?;
    let path = temp.path().join("check");
    handle.seek(SeekFrom::Start(0))?;
    let mut copy = File::create(&path)?;
    std::io::copy(&mut handle, &mut copy)?;
    copy.flush()?;
    drop(copy);
    for suffix in leftovers {
        let mut from = File::open(sidecar(&identity.path, suffix))?;
        std::io::copy(&mut from, &mut File::create(sidecar(&path, suffix))?)?;
    }
    let c = Connection::open_with_flags(&path, OpenFlags::SQLITE_OPEN_READ_WRITE)?;
    check_file(&c)?;
    identity.check()
}

fn immutable_uri(path: &Path) -> String {
    let mut uri = String::from("file:");
    for &byte in path.as_os_str().as_bytes() {
        if byte.is_ascii_alphanumeric() || b"/-_.~".contains(&byte) {
            uri.push(byte as char);
        } else {
            uri.push_str(&format!("%{byte:02X}"));
        }
    }
    uri + "?immutable=1"
}

fn check_file(c: &Connection) -> Result<()> {
    c.pragma_update(None, "trusted_schema", 0)?;
    if c.pragma_query_value(None, "application_id", |r| r.get::<_, i32>(0))? != APPLICATION_ID {
        return Err(Error::NotOurs);
    }
    if c.pragma_query_value(None, "user_version", |r| r.get::<_, i32>(0))? != DEVELOPMENT_VERSION {
        return Err(Error::NewerFormat);
    }
    check_schema(c)?;
    check_content(c)?;
    // Comparison keys made under other Unicode rules cannot be mixed with this build's.
    let unicode: String = c.query_row("SELECT unicode_version FROM comparison_data", [], |r| {
        r.get(0)
    })?;
    if unicode != spectro_catalog::UNICODE_VERSION {
        return Err(Error::NewerFormat);
    }
    Ok(())
}

/// Every table, index and trigger is present with the text this build creates.
pub(crate) fn check_schema(c: &Connection) -> Result<()> {
    let expected = Connection::open_in_memory()?;
    expected.execute_batch(SCHEMA)?;
    let objects = |c: &Connection| -> rusqlite::Result<Vec<(String, String, Option<String>)>> {
        c.prepare("SELECT type,name,sql FROM sqlite_schema")?
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
            .collect()
    };
    let (found, expected) = (objects(c)?, objects(&expected)?);
    // Another tool may add an index, a view or ANALYZE's statistics without harm.
    // A trigger of its own could change what a save writes.
    if expected.iter().any(|o| !found.contains(o))
        || found
            .iter()
            .any(|o| o.0 == "trigger" && !expected.contains(o))
    {
        return Err(Error::Damaged);
    }
    Ok(())
}

fn check_content(c: &Connection) -> Result<()> {
    let mut s = c.prepare("PRAGMA quick_check")?;
    let checks = s
        .query_map([], |r| r.get::<_, String>(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    if checks != ["ok"] {
        return Err(Error::Damaged);
    }
    let duplicate: bool = c.query_row("SELECT EXISTS(SELECT item_id FROM reading WHERE is_current=1 GROUP BY item_id HAVING count(*)>1)", [], |r| r.get(0))?;
    let foreign: bool = c.query_row(
        "SELECT EXISTS(SELECT 1 FROM pragma_foreign_key_check)",
        [],
        |r| r.get(0),
    )?;
    if duplicate || foreign {
        return Err(Error::Damaged);
    }
    Ok(())
}
