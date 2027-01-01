#![forbid(unsafe_code)]
#![cfg(feature = "test-controls")]
mod common;
use common::*;
use spectro_catalog::*;
use spectro_store::*;
use std::{
    io::{BufRead, BufReader, Read, Write},
    path::Path,
    process::{Child, Command, Stdio},
    sync::mpsc,
    time::Duration,
};

// Every child blocks on stdin at the named step after flushing readiness. There
// are no timing sleeps: SIGKILL lands while that exact transaction is suspended.
fn ready() {
    // Keep the barrier independent of Child.stdin: kill/wait may close stdin
    // before signalling. The socket remains held until SIGKILL is reaped.
    let root = std::env::var_os("SPECTRO_CRASH_ROOT").unwrap();
    let mut barrier =
        std::os::unix::net::UnixStream::connect(Path::new(&root).join("barrier")).unwrap();
    println!("READY");
    std::io::stdout().flush().unwrap();
    let mut byte = [0];
    barrier.read_exact(&mut byte).unwrap();
    panic!("parent must kill the blocked child");
}
fn full_reading(item: i64, session: i64) -> Reading {
    let mut input = reading(item, session);
    for mode in ["M0", "M2"] {
        let mut v = value();
        v.scan_mode = mode.into();
        input.values.push(v.clone());
        for sample in &mut input.samples {
            sample.values.push(v.clone());
        }
        let mut d = input.derived[0].clone();
        d.scan_mode = mode.into();
        input.derived.push(d);
    }
    input.values.sort_by(|a, b| a.scan_mode.cmp(&b.scan_mode));
    for sample in &mut input.samples {
        sample.values.sort_by(|a, b| a.scan_mode.cmp(&b.scan_mode));
    }
    input.derived.sort_by(|a, b| a.scan_mode.cmp(&b.scan_mode));
    input
}
fn seed(path: &Path, lock: &Path) -> (Writer, Reading) {
    let mut w = Writer::create_with_lock(path, lock).unwrap();
    let c = w.create_collection("Synthetic", &rows(), T).unwrap();
    let item = w.reader().unwrap().collection(c).unwrap().items[0].id;
    let session = w.start_session(c, &device(), T).unwrap();
    (w, full_reading(item, session.id))
}
#[test]
fn crash_child() {
    let Some(root) = std::env::var_os("SPECTRO_CRASH_ROOT") else {
        return;
    };
    let root = Path::new(&root);
    let path = root.join("data");
    let lock = root.join("owner");
    let target = std::env::var("SPECTRO_CRASH_STEP").unwrap();
    if target == "probe" {
        assert!(matches!(
            Writer::open(&path, &lock),
            Err(Error::LockedByAnotherApp)
        ));
        return;
    }
    if target.starts_with("Create") {
        set_step_observer(Some(Box::new(move |step| {
            if format!("{step:?}") == target {
                ready();
            }
        })));
        let _ = Writer::create_with_lock(&path, &lock);
        panic!("target step was not reached");
    }
    let (mut writer, input) = seed(&path, &lock);
    if target == "owner" {
        ready();
    }
    set_step_observer(Some(Box::new(move |step| {
        if format!("{step:?}") == target {
            ready();
        }
    })));
    writer.save_set(&input, 123).unwrap();
    writer.idle().unwrap();
    panic!("target step was not reached");
}
struct Running(Child, Option<std::os::unix::net::UnixStream>);
impl Drop for Running {
    fn drop(&mut self) {
        if self.0.try_wait().unwrap().is_none() {
            self.0.kill().unwrap();
        }
        use std::os::unix::process::ExitStatusExt;
        let status = self.0.wait().unwrap();
        assert_eq!(
            status.signal(),
            Some(9),
            "child must die from SIGKILL at the barrier"
        );
    }
}
fn child(root: &Path, step: &str) -> Running {
    let listener = std::os::unix::net::UnixListener::bind(root.join("barrier")).unwrap();
    let mut c = Command::new(std::env::current_exe().unwrap());
    c.args(["--exact", "crash_child", "--nocapture"])
        .env("SPECTRO_CRASH_ROOT", root)
        .env("SPECTRO_CRASH_STEP", step)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit());
    let mut child = Running(c.spawn().unwrap(), None);
    let stdout = child.0.stdout.take().unwrap();
    let (tx, rx) = mpsc::channel();
    let monitor = std::thread::spawn(move || {
        for line in BufReader::new(stdout).lines() {
            if line.unwrap() == "READY" {
                let _ = tx.send(());
                return;
            }
        }
    });
    rx.recv_timeout(Duration::from_secs(5))
        .expect("child did not reach target");
    monitor.join().unwrap();
    child.1 = Some(listener.accept().unwrap().0);
    child
}
fn verify(root: &Path, committed: bool) {
    let path = root.join("data");
    let w = Writer::open(&path, &root.join("owner")).unwrap();
    let r = w.reader().unwrap();
    let c = r.collection(1).unwrap();
    let session = r.session(1).unwrap();
    assert_eq!(session.status, SessionStatus::Interrupted);
    assert_eq!(session.elapsed_ms, if committed { 123 } else { 0 });
    assert_eq!(session.guard_count, 0);
    assert_eq!(
        c.items[0].state,
        if committed {
            ItemState::Captured
        } else {
            ItemState::Pending
        }
    );
    assert_eq!(
        c.remembered_item_id,
        if committed { Some(c.items[1].id) } else { None }
    );
    if committed {
        assert_eq!(r.reading(1).unwrap(), full_reading(c.items[0].id, 1));
    }
    let sql =
        rusqlite::Connection::open_with_flags(&path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
            .unwrap();
    assert_eq!(
        sql.query_row("PRAGMA integrity_check", [], |r| r.get::<_, String>(0))
            .unwrap(),
        "ok"
    );
    assert_eq!(
        sql.query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| r
            .get::<_, i64>(
            0
        ))
        .unwrap(),
        0
    );
    for (table, count) in [
        ("reading", 1),
        ("reading_value", 3),
        ("attempt", 1),
        ("derived_set", 3),
        ("sample_value", 9),
    ] {
        assert_eq!(
            sql.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r
                .get::<_, i64>(0))
                .unwrap(),
            if committed { count } else { 0 },
            "{table}"
        );
    }
    assert_eq!(
        sql.query_row("SELECT count(*) FROM sample", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        if committed { 3 } else { 0 }
    );
}
#[test]
fn sigkill_at_every_save_and_idle_step_is_atomic() {
    let input = full_reading(1, 1);
    let mut steps = SaveStep::for_reading(&input);
    steps.extend([
        SaveStep::AfterCommit,
        SaveStep::CheckpointStart,
        SaveStep::CheckpointCopied,
        SaveStep::CheckpointTruncated,
        SaveStep::CheckpointSynced,
    ]);
    for step in steps {
        let d = tempfile::tempdir().unwrap();
        let c = child(d.path(), &format!("{step:?}"));
        drop(c); // SIGKILL, then wait: no child is left running.
        verify(
            d.path(),
            matches!(
                step,
                SaveStep::AfterCommit
                    | SaveStep::CheckpointStart
                    | SaveStep::CheckpointCopied
                    | SaveStep::CheckpointTruncated
                    | SaveStep::CheckpointSynced
            ),
        );
    }
}
#[test]
fn second_process_is_refused_until_owner_dies() {
    let d = tempfile::tempdir().unwrap();
    let first = child(d.path(), "owner");
    let status = Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "crash_child", "--nocapture"])
        .env("SPECTRO_CRASH_ROOT", d.path())
        .env("SPECTRO_CRASH_STEP", "probe")
        .status()
        .unwrap();
    assert!(status.success());
    drop(first);
    verify(d.path(), false);
}

#[test]
fn a_kill_during_creation_leaves_no_file_or_a_whole_one() {
    for (step, published) in [
        (SaveStep::CreateBuilt, false),
        (SaveStep::CreatePublished, true),
    ] {
        let d = tempfile::tempdir().unwrap();
        let (path, lock) = (d.path().join("data"), d.path().join("owner"));
        drop(child(d.path(), &format!("{step:?}")));
        assert_eq!(path.exists(), published, "{step:?}");
        let mut w = if published {
            Writer::open(&path, &lock).unwrap()
        } else {
            Writer::create_with_lock(&path, &lock).unwrap()
        };
        w.create_collection("Synthetic", &rows(), T).unwrap();
    }
}
