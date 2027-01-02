#![forbid(unsafe_code)]
use spectro_device::*;
use spectro_engine::preflight::*;
#[test]
fn all_checks_run_and_unknown_is_never_pass() {
    let mut state = spectro_device_sim::demo_state();
    let facts = ShellFacts {
        free_bytes: Some(STORAGE_BLOCK_BYTES - 1),
        output_muted: Some(true),
    };
    let report = evaluate(&state, facts);
    assert_eq!(report.authorization, Check::NotApplicableSimulated);
    assert_eq!(report.storage, Check::Block);
    assert_eq!(report.battery, Check::Pass);
    assert_eq!(report.calibration, Check::Pass);
    assert!(report.muted_audio);
    assert!(!report.can_start());
    state.battery_percent = None;
    state.calibration = CalibrationSignal::Unknown;
    state.identity.kind = DeviceKind::Live;
    let report = evaluate(&state, ShellFacts::default());
    assert_eq!(report.battery, Check::Unknown);
    assert_eq!(report.calibration, Check::Unknown);
    assert_eq!(report.authorization, Check::Unknown);
    assert_eq!(report.storage, Check::Unknown);
    assert!(!report.muted_audio);
    assert!(!report.can_start());
}
#[test]
fn preflight_boundaries_are_inclusive_and_audio_is_advisory() {
    let mut state = spectro_device_sim::demo_state();
    for (battery, bytes, expected) in [
        (4, STORAGE_BLOCK_BYTES - 1, Check::Block),
        (5, STORAGE_BLOCK_BYTES, Check::Warn),
        (20, STORAGE_WARN_BYTES, Check::Pass),
    ] {
        state.battery_percent = Some(battery);
        let report = evaluate(
            &state,
            ShellFacts {
                free_bytes: Some(bytes),
                output_muted: Some(true),
            },
        );
        assert_eq!(report.battery, expected);
        assert_eq!(report.storage, expected);
        assert_eq!(report.can_start(), expected != Check::Block);
    }
    state.calibration = CalibrationSignal::Due;
    assert!(
        !evaluate(
            &state,
            ShellFacts {
                free_bytes: Some(STORAGE_WARN_BYTES),
                output_muted: None
            }
        )
        .can_start()
    );
}

use spectro_catalog as cat;
use spectro_engine::coordinator::*;
use std::{
    path::{Path, PathBuf},
    sync::{Arc, mpsc},
    time::Duration,
};
/// Only bounds a hang. Must outlast the 2 s a save keeps retrying a locked file.
const GUARD: Duration = Duration::from_secs(20);
struct Events(mpsc::Sender<EngineEvent>);
impl EngineSink for Events {
    fn on_event(&self, e: EngineEvent) {
        let _ = self.0.send(e);
    }
}
struct TestClock {
    manual: ManualClock,
    scheduled: mpsc::Sender<Duration>,
}
impl Clock for TestClock {
    fn now(&self) -> Duration {
        self.manual.now()
    }
    fn utc_now(&self) -> String {
        self.manual.utc_now()
    }
    fn schedule(&self, d: Duration, f: Scheduled) {
        self.manual.schedule(d, f);
        let _ = self.scheduled.send(d);
    }
}
struct Harness {
    current: std::cell::Cell<i64>,
    engine: Engine,
    clock: Arc<TestClock>,
    scheduled: mpsc::Receiver<Duration>,
    events: mpsc::Receiver<EngineEvent>,
    directory: Arc<tempfile::TempDir>,
    path: PathBuf,
    lock: PathBuf,
}
impl Harness {
    fn new(rows: usize) -> Self {
        let dir = Arc::new(tempfile::tempdir().unwrap());
        let h = Self::at(dir, false);
        h.engine
            .create_collection(
                "Synthetic".into(),
                (0..rows)
                    .map(|i| cat::NewItem {
                        code: format!("SYN-{i:03}"),
                        name: None,
                        alternate_code: None,
                        alternate_name: None,
                    })
                    .collect(),
            )
            .unwrap();
        assert_eq!(h.next(), EngineEvent::CollectionCreated { id: 1 });
        h
    }
    fn at(directory: Arc<tempfile::TempDir>, open: bool) -> Self {
        Self::at_with_mixed_set(directory, open, false)
    }
    fn at_with_mixed_set(directory: Arc<tempfile::TempDir>, open: bool, mixed: bool) -> Self {
        let path = directory.path().join("capture.sqlite");
        let lock = directory.path().join("owner");
        let (tx, events) = mpsc::channel();
        let (scheduled_tx, scheduled) = mpsc::channel();
        let clock = Arc::new(TestClock {
            manual: ManualClock::default(),
            scheduled: scheduled_tx,
        });
        let device_clock = clock.clone();
        let engine = Engine::new(clock.clone(), Arc::new(Events(tx)), move |sink| {
            let sink: Arc<dyn EventSink> = if mixed {
                Arc::new(MixedSetSink {
                    sink,
                    count: std::sync::atomic::AtomicUsize::new(0),
                })
            } else {
                sink
            };
            Arc::new(spectro_device_sim::DemoDevice::new(sink, device_clock))
        });
        if open {
            engine
                .open_file(
                    path.to_string_lossy().into_owned(),
                    lock.to_string_lossy().into_owned(),
                )
                .unwrap();
        } else {
            engine
                .create_file(
                    path.to_string_lossy().into_owned(),
                    lock.to_string_lossy().into_owned(),
                )
                .unwrap();
        }
        let h = Self {
            current: std::cell::Cell::new(1),
            engine,
            clock,
            scheduled,
            events,
            directory,
            path,
            lock,
        };
        let opened = h.next();
        assert!(
            matches!(opened, EngineEvent::FileReady { .. }),
            "{opened:?}"
        );
        h
    }
    fn raw_existing(&self) -> EngineEvent {
        loop {
            let event = self.events.recv_timeout(GUARD).unwrap();
            if !matches!(
                event,
                EngineEvent::CommandAnswered { .. }
                    | EngineEvent::CaptureStateChanged { .. }
                    | EngineEvent::ReviewListChanged { .. }
                    | EngineEvent::SessionSummary { .. }
            ) {
                return event;
            }
        }
    }
    fn next(&self) -> EngineEvent {
        loop {
            let event = self
                .events
                .recv_timeout(GUARD)
                .expect("engine did not answer");
            if let EngineEvent::RowSaved {
                next_row: Some(row),
                ..
            } = &event
            {
                self.current.set(*row);
            }
            if !matches!(
                event,
                EngineEvent::CommandRejected { .. }
                    | EngineEvent::CommandAnswered { .. }
                    | EngineEvent::CaptureStateChanged { .. }
                    | EngineEvent::ReviewListChanged { .. }
                    | EngineEvent::SessionSummary { .. }
            ) {
                return event;
            }
        }
    }
    fn wait_schedule(&self, want: Duration) {
        loop {
            if self.scheduled.recv_timeout(GUARD).unwrap() == want {
                break;
            }
        }
    }
    fn connect(&self) {
        self.engine
            .connect(DeviceId("demo".into()), Initiator::User)
            .unwrap();
        assert!(matches!(self.next(), EngineEvent::Connecting { .. }));
        self.wait_schedule(Duration::ZERO);
        self.clock.manual.advance(Duration::ZERO);
        assert!(matches!(self.next(), EngineEvent::Connected { .. }));
    }
    fn start(&self) -> (i64, i64) {
        self.start_with(3)
    }
    fn start_with(&self, needed: u8) -> (i64, i64) {
        self.engine
            .start_capture(
                1,
                ShellFacts {
                    free_bytes: Some(STORAGE_WARN_BYTES),
                    output_muted: Some(false),
                },
            )
            .unwrap();
        let EngineEvent::PreflightReport { report } = self.next() else {
            panic!()
        };
        assert!(report.can_start());
        assert_eq!(report.authorization, Check::NotApplicableSimulated);
        let EngineEvent::CaptureStarted {
            session,
            collection: 1,
            resumed: _,
            current_row,
            samples_needed,
        } = self.next()
        else {
            panic!()
        };
        assert_eq!(samples_needed, needed);
        assert!(matches!(self.next(), EngineEvent::SessionStarted { .. }));
        self.current.set(current_row.unwrap());
        (session, current_row.unwrap())
    }
    fn press(&self) -> (ConnectionId, OperationId) {
        self.engine.trigger(self.current.get(), number()).unwrap();
        let EngineEvent::TriggerAccepted {
            connection,
            operation,
        } = self.next()
        else {
            panic!()
        };
        self.wait_schedule(spectro_device_sim::DEMO_SCAN_CYCLE);
        (connection, operation)
    }
    fn arrive(&self, row: i64, accepted: u8) {
        self.clock
            .manual
            .advance(spectro_device_sim::DEMO_SCAN_CYCLE);
        assert!(matches!(self.next(), EngineEvent::Measurement { .. }));
        let EngineEvent::SampleAccepted {
            row: got,
            index,
            accepted: count,
            needed,
            color,
        } = self.next()
        else {
            panic!()
        };
        assert_eq!((got, index, count, needed), (row, accepted, accepted, 3));
        assert!(color.l.is_finite());
    }
    fn sample(&self, row: i64, n: u8) {
        self.press();
        self.arrive(row, n);
    }
    fn save_row(&self, row: i64) -> RowColor {
        for n in 1..=3 {
            self.sample(row, n);
        }
        self.confirm(row);
        let EngineEvent::RowSaved {
            row: saved,
            color,
            spread,
            next_row: _,
        } = self.next()
        else {
            panic!()
        };
        assert_eq!(saved, row);
        assert!(spread.unwrap() > 0.);
        // This connection is created only after the confirmation has arrived.
        assert_eq!(
            sql(
                &self.path,
                &format!(
                    "SELECT count(*) FROM sample s JOIN reading r ON r.id=s.reading_id WHERE r.item_id={row}"
                )
            ),
            "3"
        );
        color
    }
    fn confirm(&self, row: i64) {
        self.engine.save_row(row, number()).unwrap();
        assert_eq!(self.next(), EngineEvent::SavingRow { row });
    }
    fn quit(&self) {
        self.engine.prepare_to_quit().unwrap();
        let mut event = self.next();
        if matches!(event, EngineEvent::SamplesDiscarded { .. }) {
            event = self.next();
        }
        assert_eq!(event, EngineEvent::ReadyToQuit);
        self.engine.prepare_to_quit().unwrap();
        self.engine.trigger(self.current.get(), number()).unwrap();
        assert_eq!(
            self.next(),
            EngineEvent::TriggerRejected {
                reason: Rejection::Quitting
            }
        );
    }
    #[cfg(feature = "test-controls")]
    fn hook(&self, f: impl FnOnce(&mut spectro_store::Writer) + Send + 'static) {
        let (tx, rx) = mpsc::channel();
        self.engine
            .store_hook(Box::new(move |w| {
                f(w);
                tx.send(()).unwrap();
            }))
            .unwrap();
        rx.recv_timeout(GUARD).unwrap();
    }
}
fn sql(path: &Path, query: &str) -> String {
    assert!(path.is_file());
    let out = std::process::Command::new("/usr/bin/sqlite3")
        .arg(path)
        .arg("PRAGMA query_only=ON;")
        .arg(query)
        .output()
        .unwrap();
    assert!(
        out.status.success(),
        "{path:?} {query}: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    String::from_utf8(out.stdout).unwrap().trim().to_owned()
}
use spectro_engine::capture::RowColor;
#[test]
fn exact_scan_order_commits_before_confirmation_and_completes() {
    let h = Harness::new(1);
    h.connect();
    let (session, row) = h.start();
    for n in 1..=3 {
        let (c, o) = h.press();
        for _ in 0..5 {
            h.engine.trigger(h.current.get(), number()).unwrap();
            assert_eq!(
                h.next(),
                EngineEvent::TriggerRejected {
                    reason: Rejection::ScanInFlight
                }
            );
        }
        h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
        let EngineEvent::Measurement {
            connection,
            operation,
            value,
        } = h.next()
        else {
            panic!()
        };
        assert_eq!((connection, operation), (c, o));
        assert_eq!(
            value,
            spectro_device_sim::synthetic_result(
                &spectro_device_sim::demo_state(),
                u64::from(n - 1)
            )
        );
        assert_eq!(
            h.next(),
            EngineEvent::SampleAccepted {
                row,
                index: n,
                color: sample_color(u64::from(n - 1)),
                accepted: n,
                needed: 3
            }
        );
    }
    h.confirm(row);
    let EngineEvent::RowSaved {
        row: saved,
        color,
        spread,
        next_row,
    } = h.next()
    else {
        panic!()
    };
    assert_eq!(saved, row);
    assert!(spread.unwrap() > 0.);
    assert!(next_row.is_none());
    assert!(color.l > 0.);
    assert_eq!(sql(&h.path, "SELECT count(*) FROM sample"), "3");
    assert_eq!(sql(&h.path, "SELECT count(*) FROM sample_value"), "9");
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading_value"), "3");
    assert_eq!(
        sql(
            &h.path,
            &format!("SELECT status FROM session WHERE id={session}")
        ),
        "complete"
    );
    assert_completion(&h);
    h.engine.trigger(h.current.get(), number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::Complete
        }
    );
    h.engine.end_session(number()).unwrap();
    assert_eq!(h.next(), EngineEvent::SessionEnded);
    h.engine
        .start_capture(
            1,
            ShellFacts {
                free_bytes: Some(STORAGE_WARN_BYTES),
                output_muted: None,
            },
        )
        .unwrap();
    assert!(matches!(h.next(), EngineEvent::PreflightReport { .. }));
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::NothingToCapture
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM session"), "1");
    h.quit();
}
#[test]
fn full_twenty_four_rows_quit_resume_and_independent_color_calculation() {
    let h = Harness::new(24);
    h.connect();
    let (first, row) = h.start();
    assert_eq!(row, 1);
    for row in 1..=8 {
        let color = h.save_row(row);
        verify_color(&h, row, (row - 1) as u64 * 3, &color);
    }
    h.sample(9, 1);
    h.sample(9, 2);
    h.quit();
    let directory = h.directory.clone();
    drop(h);
    let h = Harness::at(directory, true);
    h.connect();
    let (second, row) = h.start();
    assert_eq!(row, 9);
    assert_ne!(first, second);
    assert_eq!(
        sql(
            &h.path,
            &format!("SELECT previous_session_id FROM session WHERE id={second}")
        ),
        first.to_string()
    );
    for row in 9..=24 {
        let color = h.save_row(row);
        // A new Demo instance repeats from its first synthetic color.
        let index = (row - 9) as u64 * 3;
        verify_color(&h, row, index, &color);
    }
    assert_completion(&h);
    assert_eq!(
        sql(
            &h.path,
            "SELECT count(*)||'|'||count(DISTINCT item_id) FROM reading"
        ),
        "24|24"
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM sample"), "72");
    h.quit();
}
#[test]
fn drop_after_save_reopens_once_at_next_row() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.save_row(1);
    let directory = h.directory.clone();
    let lock = h.lock.clone();
    h.engine.shutdown().unwrap();
    assert_eq!(h.next(), EngineEvent::Shutdown);
    drop(h);
    // The writer owns its close asynchronously; the separate lock is the completion barrier.
    let limit = std::time::Instant::now() + GUARD;
    loop {
        if std::fs::File::open(&lock).unwrap().try_lock().is_ok() {
            break;
        }
        assert!(std::time::Instant::now() < limit);
        std::thread::yield_now();
    }
    let h = Harness::at(directory, true);
    h.connect();
    let (_, row) = h.start();
    assert_eq!(row, 2);
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "1");
    h.quit();
}
#[test]
fn start_refusals_leave_no_session_and_no_rows_changed() {
    let h = Harness::new(0);
    h.engine.start_capture(1, ShellFacts::default()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::NotConnected
        }
    );
    h.connect();
    h.engine
        .start_capture(
            1,
            ShellFacts {
                free_bytes: Some(0),
                output_muted: Some(true),
            },
        )
        .unwrap();
    let EngineEvent::PreflightReport { report } = h.next() else {
        panic!()
    };
    assert_eq!(report.storage, Check::Block);
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::PreflightBlocked
        }
    );
    h.engine
        .start_capture(
            1,
            ShellFacts {
                free_bytes: Some(STORAGE_WARN_BYTES),
                output_muted: None,
            },
        )
        .unwrap();
    assert!(matches!(h.next(), EngineEvent::PreflightReport { .. }));
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::NothingToCapture
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM session"), "0");
}
#[test]
fn two_starts_do_not_create_two_sessions() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.engine.start_capture(1, ShellFacts::default()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::AlreadyStarted
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM session"), "1");
    h.quit();
}
#[test]
fn sleep_discards_partial_set_and_stales_inflight_result() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.sample(1, 1);
    let (c, o) = h.press();
    h.engine.system_will_sleep().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 1,
            count: 1,
            reason: DiscardReason::Sleep
        }
    );
    h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
    // Whether cancellation wins or the callback was claimed, neither can add a sample.
    h.engine.trigger(h.current.get(), number()).unwrap();
    let mut event = h.next();
    if matches!(event,EngineEvent::StaleResult{connection,operation:Some(operation)} if connection==c && operation==o)
    {
        event = h.next();
    }
    assert!(matches!(event, EngineEvent::TriggerAccepted { .. }));
    h.wait_schedule(spectro_device_sim::DEMO_SCAN_CYCLE);
    h.arrive(1, 1);
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
    h.quit();
}
#[test]
fn moved_file_refuses_last_sample_and_keeps_prior_reading() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.save_row(1);
    h.sample(2, 1);
    h.sample(2, 2);
    let moved = h.directory.path().join("moved.sqlite");
    std::fs::rename(&h.path, &moved).unwrap();
    h.engine.trigger(h.current.get(), number()).unwrap();
    // The writer may notice the move while tidying up after row 1, or only at this save.
    let (mut answered, mut halted) = (false, false);
    while !answered || !halted {
        match h.next() {
            EngineEvent::TriggerAccepted { .. } => {
                answered = true;
                h.wait_schedule(spectro_device_sim::DEMO_SCAN_CYCLE);
                h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
            }
            EngineEvent::SaveRefused {
                row: 2,
                cause: SaveCause::FileMoved,
                outcome: SaveOutcome::NotSaved,
            }
            | EngineEvent::Measurement { .. }
            | EngineEvent::SavingRow { row: 2 }
            | EngineEvent::SamplesDiscarded { row: 2, .. }
            | EngineEvent::StaleResult { .. } => {}
            EngineEvent::SampleAccepted { row: 2, .. } => h.engine.save_row(2, number()).unwrap(),
            EngineEvent::TriggerRejected {
                reason: Rejection::SessionHalted,
            } => answered = true,
            EngineEvent::Halted {
                cause: HaltCause::Save | HaltCause::FileMoved,
            } => halted = true,
            other => panic!("unexpected {other:?}"),
        }
    }
    assert!(!h.path.exists());
    h.engine.prepare_to_quit().unwrap();
    loop {
        match h.next() {
            EngineEvent::ReadyToQuit => break,
            EngineEvent::StaleResult { .. } => {}
            other => panic!("unexpected {other:?}"),
        }
    }
    assert_eq!(sql(&moved, "SELECT count(*) FROM reading"), "1");
}
#[cfg(feature = "test-controls")]
#[test]
fn every_save_failure_halts_without_advance_or_confirmation() {
    use spectro_store::Error;
    for (error, cause) in [
        (Error::Busy, SaveCause::Locked),
        (Error::VolumeFull, SaveCause::NoRoom),
        (Error::NoPermission, SaveCause::NoPermission),
        (Error::IoFailure, SaveCause::Io),
        (Error::FileMoved, SaveCause::FileMoved),
        (Error::InvalidSet("injected"), SaveCause::Other),
    ] {
        let h = Harness::new(2);
        h.connect();
        h.start();
        h.engine.fail_next_save(error).unwrap();
        for n in 1..=3 {
            h.sample(1, n);
        }
        h.confirm(1);
        assert_eq!(
            h.next(),
            EngineEvent::SaveRefused {
                row: 1,
                cause,
                outcome: SaveOutcome::NotSaved
            }
        );
        assert_eq!(
            h.next(),
            EngineEvent::Halted {
                cause: HaltCause::Save
            }
        );
        h.engine.trigger(h.current.get(), number()).unwrap();
        assert_eq!(
            h.next(),
            EngineEvent::TriggerRejected {
                reason: Rejection::SessionHalted
            }
        );
        assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
        assert_eq!(sql(&h.path, "SELECT state FROM item WHERE id=1"), "pending");
        assert_eq!(
            sql(&h.path, "SELECT remembered_item_id IS NULL FROM collection"),
            "1"
        );
        h.quit();
        assert_eq!(sql(&h.path, "SELECT status FROM session"), "ended");
    }
}
#[cfg(feature = "test-controls")]
struct SaveHold {
    release: Option<mpsc::Sender<()>>,
    entered: mpsc::Receiver<()>,
}
#[cfg(feature = "test-controls")]
impl SaveHold {
    fn install(h: &Harness) -> Self {
        let (entered_tx, entered) = mpsc::channel();
        let (release, release_rx) = mpsc::channel();
        h.hook(move |_| {
            let mut once = false;
            spectro_store::set_step_observer(Some(Box::new(move |step| {
                if step == spectro_store::SaveStep::BeforeCommit && !once {
                    once = true;
                    entered_tx.send(()).unwrap();
                    release_rx
                        .recv_timeout(GUARD)
                        .expect("held save was not released");
                }
            })));
        });
        Self {
            release: Some(release),
            entered,
        }
    }
    fn wait(&self) {
        self.entered.recv_timeout(GUARD).unwrap();
    }
    fn release(&mut self) {
        if let Some(tx) = self.release.take() {
            let _ = tx.send(());
        }
    }
}
#[cfg(feature = "test-controls")]
impl Drop for SaveHold {
    fn drop(&mut self) {
        self.release();
    }
}
#[cfg(feature = "test-controls")]
#[test]
fn held_save_rejects_presses_ignores_sleep_and_quit_waits_by_message() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    let mut hold = SaveHold::install(&h);
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.confirm(1);
    hold.wait();
    for _ in 0..5 {
        h.engine.trigger(h.current.get(), number()).unwrap();
        assert_eq!(
            h.next(),
            EngineEvent::TriggerRejected {
                reason: Rejection::Saving
            }
        );
    }
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
    h.engine.system_will_sleep().unwrap();
    h.engine.trigger(h.current.get(), number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::Saving
        }
    );
    h.engine.prepare_to_quit().unwrap();
    h.engine.trigger(h.current.get(), number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::Quitting
        }
    );
    assert!(h.events.try_recv().is_err());
    hold.release();
    assert!(matches!(
        h.next(),
        EngineEvent::RowSaved {
            row: 1,
            next_row: Some(2),
            ..
        }
    ));
    assert_eq!(h.next(), EngineEvent::ReadyToQuit);
    assert_eq!(sql(&h.path, "SELECT status FROM session"), "interrupted");
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "1");
}
#[cfg(feature = "test-controls")]
#[test]
fn a_save_that_finishes_after_a_disconnect_is_still_confirmed() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    let mut hold = SaveHold::install(&h);
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.confirm(1);
    hold.wait();
    h.engine.disconnect().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Disconnected
        }
    );
    assert_eq!(h.next(), EngineEvent::Disconnected);
    h.engine.prepare_to_quit().unwrap();
    h.engine.trigger(h.current.get(), number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::Quitting
        }
    );
    hold.release();
    let mut event = h.next();
    if matches!(event, EngineEvent::StaleResult { .. }) {
        event = h.next();
    }
    assert!(matches!(
        event,
        EngineEvent::RowSaved {
            row: 1,
            next_row: Some(2),
            ..
        }
    ));
    assert_eq!(h.next(), EngineEvent::ReadyToQuit);
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "1");
    assert_eq!(
        sql(&h.path, "SELECT remembered_item_id FROM collection"),
        "2"
    );
    assert_eq!(sql(&h.path, "SELECT status FROM session"), "ended");
}
#[cfg(feature = "test-controls")]
#[test]
fn uncertain_commit_stays_halted_until_close_and_reopen() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.hook(|w| w.fail_next_commit(spectro_store::CommitFault::AfterCommit));
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.confirm(1);
    assert_eq!(
        h.next(),
        EngineEvent::SaveRefused {
            row: 1,
            cause: SaveCause::Io,
            outcome: SaveOutcome::Unknown
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Save
        }
    );
    h.engine.trigger(h.current.get(), number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SessionHalted
        }
    );
    h.quit();
    let directory = h.directory.clone();
    drop(h);
    let h = Harness::at(directory, true);
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "1");
    assert_eq!(
        sql(&h.path, "SELECT remembered_item_id FROM collection"),
        "2"
    );
}
#[cfg(feature = "test-controls")]
#[test]
fn successful_commit_into_moved_file_is_named_and_never_confirmed() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    let path = h.path.clone();
    let moved = h.directory.path().join("moved");
    h.hook(move |_| {
        spectro_store::set_step_observer(Some(Box::new(move |step| {
            if step == spectro_store::SaveStep::AfterCommit {
                std::fs::rename(&path, &moved).unwrap();
            }
        })));
    });
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.confirm(1);
    assert_eq!(
        h.next(),
        EngineEvent::SaveRefused {
            row: 1,
            cause: SaveCause::FileMoved,
            outcome: SaveOutcome::InTheMovedFile
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Save
        }
    );
    h.quit();
    assert!(!h.path.exists());
}

fn pure_capture(
    samples: u8,
) -> (
    tempfile::TempDir,
    spectro_store::Writer,
    spectro_engine::capture::Capture,
) {
    let dir = tempfile::tempdir().unwrap();
    let mut w = spectro_store::Writer::create_with_lock(
        &dir.path().join("pure.sqlite"),
        &dir.path().join("owner"),
    )
    .unwrap();
    let id = w
        .create_collection(
            "pure",
            &[cat::NewItem {
                code: "A".into(),
                name: None,
                alternate_code: None,
                alternate_name: None,
            }],
            "1970-01-01T00:00:00.000Z",
        )
        .unwrap();
    let mut collection = w.reader().unwrap().collection(id).unwrap();
    let mut session = w
        .start_session(
            id,
            &spectro_store::device_snapshot(&spectro_device_sim::demo_state().identity),
            "1970-01-01T00:00:00.000Z",
        )
        .unwrap();
    collection.samples_per_row = samples;
    session.samples_per_row = samples;
    (
        dir,
        w,
        spectro_engine::capture::Capture::new(collection, session, Duration::ZERO).unwrap(),
    )
}
#[test]
fn non_spectral_fixed_reference_is_saved_without_inventing_spectra() {
    let (_dir, mut w, mut capture) = pure_capture(3);
    for i in 0..3 {
        let m = Measurement {
            identity: spectro_device_sim::demo_state().identity,
            modes: vec![ModeReading {
                condition: ScanMode::M1,
                spectrum: None,
                color: Some(InstrumentColor {
                    xyz: [30. + f64::from(i), 40., 20.],
                    illuminant: "D50".into(),
                    observer: "2".into(),
                }),
            }],
            raw_payload: None,
        };
        capture
            .sample(1, m, format!("1970-01-01T00:00:0{i}.000Z"))
            .unwrap();
    }
    let reading = capture.reading("1970-01-01T00:00:03.000Z".into()).unwrap();
    assert_eq!(reading.averaging_basis.as_deref(), Some("colors"));
    assert_eq!(reading.values[0].xyz, Some([31., 40., 20.]));
    assert!(reading.values[0].spectrum.is_none());
    assert_eq!(reading.samples.len(), 3);
    assert!(reading.spread.as_ref().unwrap().value > 0.);
    assert_eq!(reading.measured_at, "1970-01-01T00:00:02.000Z");
    let id = w.save_set(&reading, 3000).unwrap().reading_id;
    assert_eq!(w.reader().unwrap().reading(id).unwrap(), reading);
}
#[test]
fn all_modes_are_averaged_independently_and_elapsed_stops_at_halt() {
    let (_dir, _w, mut capture) = pure_capture(3);
    for n in 0..3 {
        let mut m = spectro_device_sim::synthetic_result(&spectro_device_sim::demo_state(), n);
        m.modes[1].spectrum =
            spectro_device_sim::synthetic_result(&spectro_device_sim::demo_state(), n + 3).modes[1]
                .spectrum
                .clone();
        capture
            .sample(1, m, format!("1970-01-01T00:00:0{n}.000Z"))
            .unwrap();
    }
    let reading = capture.reading("1970-01-01T00:00:04.000Z".into()).unwrap();
    assert_eq!(reading.values.len(), 3);
    assert_eq!(reading.derived.len(), 3);
    assert_ne!(reading.values[0].spectrum, reading.values[1].spectrum);
    assert_eq!(reading.values[0].spectrum, reading.values[2].spectrum);
    assert_eq!(reading.device.kind, "simulated");
    assert_eq!(reading.averaging_basis.as_deref(), Some("spectra"));
    assert_eq!(reading.averaging_version, Some(1));
    assert_eq!(reading.spread.as_ref().unwrap().agreement, "recorded_only");
    assert_eq!(capture.elapsed_ms(Duration::from_secs(4)), 4000);
    capture.halt(Duration::from_secs(4));
    assert_eq!(capture.elapsed_ms(Duration::from_secs(90)), 4000);
    assert_eq!(capture.accepted(), 0);
}
#[test]
fn single_sample_has_no_spread_and_bad_frames_never_invent_values() {
    let (_dir, _w, mut capture) = pure_capture(1);
    let mut m = spectro_device_sim::synthetic_result(&spectro_device_sim::demo_state(), 0);
    capture
        .sample(1, m.clone(), "1970-01-01T00:00:00.000Z".into())
        .unwrap();
    assert!(
        capture
            .reading("1970-01-01T00:00:00.000Z".into())
            .unwrap()
            .spread
            .is_none()
    );
    capture.discard();
    m.modes[0].spectrum = None;
    m.modes[0].color = None;
    assert!(
        capture
            .sample(1, m, "1970-01-01T00:00:00.000Z".into())
            .is_err()
    );
    assert_eq!(capture.accepted(), 0);
}
#[test]
fn failed_open_leaves_start_refused_by_name_and_creates_nothing() {
    let h = Harness::new(2);
    h.connect();
    let missing = h.directory.path().join("absent.sqlite");
    h.engine
        .open_file(
            missing.to_string_lossy().into_owned(),
            h.lock.to_string_lossy().into_owned(),
        )
        .unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::FileRefused {
            path: missing.to_string_lossy().into_owned(),
            reason: FileReason::Missing
        }
    );
    h.engine
        .start_capture(
            1,
            ShellFacts {
                free_bytes: Some(STORAGE_WARN_BYTES),
                output_muted: None,
            },
        )
        .unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::NoFile
        }
    );
    assert!(!missing.exists());
    h.quit();
}
#[cfg(feature = "test-controls")]
#[test]
fn two_starts_while_writer_is_held_leave_one_active_session() {
    let h = Harness::new(2);
    h.connect();
    let (entered_tx, entered) = mpsc::channel();
    let (release_tx, release) = mpsc::channel();
    h.engine
        .store_hook(Box::new(move |_| {
            entered_tx.send(()).unwrap();
            release.recv_timeout(GUARD).unwrap();
        }))
        .unwrap();
    entered.recv_timeout(GUARD).unwrap();
    let facts = ShellFacts {
        free_bytes: Some(STORAGE_WARN_BYTES),
        output_muted: None,
    };
    h.engine.start_capture(1, facts).unwrap();
    assert!(matches!(h.next(), EngineEvent::PreflightReport { .. }));
    h.engine.start_capture(1, facts).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::AlreadyStarted
        }
    );
    release_tx.send(()).unwrap();
    assert!(matches!(h.next(), EngineEvent::CaptureStarted { .. }));
    assert!(matches!(h.next(), EngineEvent::SessionStarted { .. }));
    assert_eq!(sql(&h.path, "SELECT count(*) FROM session"), "1");
    h.quit();
}
#[cfg(feature = "test-controls")]
#[test]
fn a_save_that_fails_after_a_disconnect_is_named_and_cancels_the_quit() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.hook(|w| w.fail_next_commit(spectro_store::CommitFault::BeforeCommit));
    let mut hold = SaveHold::install(&h);
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.confirm(1);
    hold.wait();
    h.engine.disconnect().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Disconnected
        }
    );
    assert_eq!(h.next(), EngineEvent::Disconnected);
    h.engine.prepare_to_quit().unwrap();
    hold.release();
    let mut event = h.next();
    if matches!(event, EngineEvent::StaleResult { .. }) {
        event = h.next();
    }
    assert!(matches!(
        event,
        EngineEvent::SaveRefused {
            row: 1,
            outcome: SaveOutcome::Unknown,
            ..
        }
    ));
    // Already halted, so no second halt; the app stays open until asked again.
    assert_eq!(h.next(), EngineEvent::QuitCancelled);
    assert!(h.events.try_recv().is_err());
    h.engine.prepare_to_quit().unwrap();
    assert_eq!(h.next(), EngineEvent::ReadyToQuit);
    // Nothing more is written after an unknown outcome; the next open marks it interrupted.
    assert_eq!(sql(&h.path, "SELECT status FROM session"), "active");
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
}
#[test]
fn summaries_loaded_rows_and_interrupted_resume_offer_match_the_file() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.save_row(1);
    h.sample(2, 1);
    h.quit();
    let directory = h.directory.clone();
    drop(h);
    let h = Harness::at(directory, true);
    h.engine.list_collections().unwrap();
    let EngineEvent::FileReady { collections, .. } = h.next() else {
        panic!()
    };
    assert_eq!(collections.len(), 1);
    assert_eq!(collections[0].total, 2);
    assert_eq!(collections[0].captured, 1);
    assert!(collections[0].resume_available);
    h.engine.load_collection(1).unwrap();
    let EngineEvent::CollectionLoaded {
        collection,
        rows,
        resume_available,
    } = h.next()
    else {
        panic!()
    };
    assert_eq!(collection.remembered_item_id, Some(2));
    assert!(resume_available);
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[0].item.state, cat::ItemState::Captured);
    assert!(rows[0].color.is_some());
    assert_eq!(rows[1].item.state, cat::ItemState::Pending);
    assert!(rows[1].color.is_none());
    h.quit();
}
#[test]
fn quit_finishes_even_when_the_session_write_cannot_reach_the_file() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    std::fs::rename(&h.path, h.directory.path().join("moved")).unwrap();
    h.engine.prepare_to_quit().unwrap();
    loop {
        match h.next() {
            EngineEvent::SamplesDiscarded { .. } | EngineEvent::Halted { .. } => {}
            EngineEvent::ReadyToQuit => break,
            other => panic!("unexpected {other:?}"),
        }
    }
    assert!(!h.path.exists());
}

fn verify_color(h: &Harness, row: i64, index: u64, color: &RowColor) {
    let curves = (0..3)
        .map(|n| {
            spectro_device_sim::synthetic_result(&spectro_device_sim::demo_state(), index + n).modes
                [0]
            .spectrum
            .as_ref()
            .unwrap()
            .reflectances()
            .to_vec()
        })
        .collect::<Vec<_>>();
    let mean = (0..31)
        .map(|i| curves.iter().map(|s| s[i]).sum::<f64>() / 3.)
        .collect::<Vec<_>>();
    let expected = spectro_color::derive_spectrum(400., 10., &mean).unwrap();
    assert!((color.l - expected.lab[0]).abs() < 1e-10);
    assert!((color.c - expected.lch[1]).abs() < 1e-10);
    assert!((color.a - expected.lab[1]).abs() < 1e-10);
    assert!((color.b - expected.lab[2]).abs() < 1e-10);
    assert!((color.h - expected.lch[2]).abs() < 1e-10);
    for (actual, expected) in color.xyz.iter().zip(expected.xyz) {
        assert!((actual - expected).abs() < 1e-10);
    }
    let spread = curves
        .iter()
        .map(|curve| {
            spectro_color::delta_e_2000(
                spectro_color::derive_spectrum(400., 10., curve)
                    .unwrap()
                    .lab,
                expected.lab,
            )
            .unwrap()
        })
        .fold(0., f64::max);
    let stored_spread = sql(
        &h.path,
        &format!("SELECT spread FROM reading WHERE item_id={row}"),
    )
    .parse::<f64>()
    .unwrap();
    assert!((spread - stored_spread).abs() < 1e-10);
    assert_eq!(color.outside_srgb, expected.gamut_clipped);
    let stored = sql(
        &h.path,
        &format!(
            "SELECT spectrum FROM reading_value v JOIN reading r ON r.id=v.reading_id WHERE r.item_id={row} AND v.scan_mode='M0'"
        ),
    );
    let stored = stored
        .trim_matches(['[', ']'])
        .split(',')
        .map(|s| s.parse::<f64>().unwrap())
        .collect::<Vec<_>>();
    assert_eq!(stored.len(), 31);
    for (a, b) in stored.iter().zip(mean) {
        assert!((a - b).abs() < 1e-15);
    }
}
#[cfg(feature = "test-controls")]
#[test]
fn writer_panic_is_fatal() {
    let h = Harness::new(1);
    h.engine
        .store_hook(Box::new(|_| panic!("injected worker panic")))
        .unwrap();
    assert_eq!(h.next(), EngineEvent::Fatal);
}
#[cfg(feature = "test-controls")]
#[test]
fn unknown_commit_blocks_writes_already_queued_behind_the_save() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.hook(|w| w.fail_next_commit(spectro_store::CommitFault::AfterCommit));
    let mut hold = SaveHold::install(&h);
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.confirm(1);
    hold.wait();
    h.engine
        .create_collection("Must not be written".into(), vec![])
        .unwrap();
    h.engine.trigger(h.current.get(), number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::Saving
        }
    );
    hold.release();
    assert_eq!(
        h.next(),
        EngineEvent::SaveRefused {
            row: 1,
            cause: SaveCause::Io,
            outcome: SaveOutcome::Unknown
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Save
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::CollectionRefused {
            reason: CollectionReason::NeedsReopen
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM collection"), "1");
    h.quit();
}

#[test]
fn another_collection_starts_after_one_is_finished() {
    let h = Harness::new(1);
    h.engine
        .create_collection(
            "Second".into(),
            vec![cat::NewItem {
                code: "NEXT".into(),
                name: None,
                alternate_code: None,
                alternate_name: None,
            }],
        )
        .unwrap();
    assert_eq!(h.next(), EngineEvent::CollectionCreated { id: 2 });
    h.connect();
    h.start();
    h.save_row(1);
    assert_completion(&h);
    h.engine.start_capture(2, ShellFacts::default()).unwrap();
    assert!(matches!(h.next(), EngineEvent::PreflightReport { .. }));
    assert!(matches!(
        h.next(),
        EngineEvent::CaptureStarted {
            collection: 2,
            resumed: false,
            ..
        }
    ));
}

#[test]
fn nothing_is_called_discarded_when_nothing_was_scanned() {
    let h = Harness::new(1);
    h.connect();
    h.start();
    h.engine.system_will_sleep().unwrap();
    h.engine.disconnect().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Disconnected
        }
    );
}

#[test]
fn a_moved_file_is_named_when_a_start_or_a_load_is_refused() {
    let h = Harness::new(1);
    h.connect();
    std::fs::rename(&h.path, h.directory.path().join("elsewhere")).unwrap();
    h.engine.load_collection(1).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CollectionRefused {
            reason: CollectionReason::FileMoved
        }
    );
    h.engine.start_capture(1, ShellFacts::default()).unwrap();
    assert!(matches!(h.next(), EngineEvent::PreflightReport { .. }));
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::FileMoved
        }
    );
    assert!(!h.path.exists());
}

#[test]
fn unplugging_after_the_last_row_is_not_a_halt() {
    let h = Harness::new(1);
    h.connect();
    h.start();
    h.save_row(1);
    assert_completion(&h);
    h.engine.disconnect().unwrap();
    assert_eq!(h.next(), EngineEvent::Disconnected);
}

#[cfg(feature = "test-controls")]
#[test]
fn quitting_stays_open_when_the_save_it_waited_for_fails() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.engine
        .fail_next_save(spectro_store::Error::VolumeFull)
        .unwrap();
    let (entered_tx, entered) = mpsc::channel();
    let (release, release_rx) = mpsc::channel::<()>();
    for n in 1..=2 {
        h.sample(1, n);
    }
    h.engine
        .store_hook(Box::new(move |_| {
            entered_tx.send(()).unwrap();
            let _ = release_rx.recv_timeout(GUARD);
        }))
        .unwrap();
    entered.recv_timeout(GUARD).unwrap();
    h.sample(1, 3);
    h.confirm(1);
    h.engine.prepare_to_quit().unwrap();
    release.send(()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SaveRefused {
            row: 1,
            cause: SaveCause::NoRoom,
            outcome: SaveOutcome::NotSaved
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Save
        }
    );
    assert_eq!(h.next(), EngineEvent::QuitCancelled);
    h.engine.prepare_to_quit().unwrap();
    assert_eq!(h.next(), EngineEvent::ReadyToQuit);
    assert_eq!(sql(&h.path, "SELECT status FROM session"), "ended");
}

#[test]
fn ending_is_reported_only_once_the_file_says_so() {
    use std::io::{BufRead, Write};
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.save_row(1);
    let mut other = std::process::Command::new("/usr/bin/sqlite3")
        .arg("-bail")
        .arg(&h.path)
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    let mut input = other.stdin.take().unwrap();
    writeln!(input, ".timeout 5000\nBEGIN IMMEDIATE;\nSELECT 'locked';").unwrap();
    let mut line = String::new();
    std::io::BufReader::new(other.stdout.take().unwrap())
        .read_line(&mut line)
        .unwrap();
    assert_eq!(line.trim(), "locked");
    h.engine.end_session(number()).unwrap();
    assert_eq!(
        h.raw_existing(),
        EngineEvent::CommandRejected {
            reason: Rejection::EndNotSaved
        }
    );
    assert_eq!(sql(&h.path, "SELECT status FROM session"), "active");
    drop(input);
    other.wait().unwrap();
    h.engine.end_session(number()).unwrap();
    assert_eq!(h.next(), EngineEvent::SessionEnded);
    assert_eq!(sql(&h.path, "SELECT status FROM session"), "ended");
}

#[test]
fn a_collection_changed_by_another_tool_stops_the_session_without_a_crash() {
    let h = Harness::new(3);
    h.connect();
    h.start();
    h.sample(1, 1);
    let changed = std::process::Command::new("/usr/bin/sqlite3")
        .arg("-cmd")
        .arg(".timeout 5000")
        .arg(&h.path)
        .arg("UPDATE item SET state='captured' WHERE id=2")
        .status()
        .unwrap();
    assert!(changed.success());
    h.sample(1, 2);
    h.sample(1, 3);
    h.confirm(1);
    assert!(matches!(h.next(), EngineEvent::RowSaved { row: 1, .. }));
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::FileChanged
        }
    );
}

#[cfg(feature = "test-controls")]
#[test]
fn a_device_lost_while_the_start_is_pending_halts_the_new_session() {
    let h = Harness::new(1);
    h.connect();
    let (entered_tx, entered) = mpsc::channel();
    let (release, release_rx) = mpsc::channel::<()>();
    h.engine
        .store_hook(Box::new(move |_| {
            entered_tx.send(()).unwrap();
            let _ = release_rx.recv_timeout(GUARD);
        }))
        .unwrap();
    entered.recv_timeout(GUARD).unwrap();
    h.engine.start_capture(1, ShellFacts::default()).unwrap();
    assert!(matches!(h.next(), EngineEvent::PreflightReport { .. }));
    h.engine.disconnect().unwrap();
    assert_eq!(h.next(), EngineEvent::Disconnected);
    release.send(()).unwrap();
    let mut seen = vec![h.next(), h.next(), h.next()];
    seen.retain(|e| !matches!(e, EngineEvent::StaleResult { .. }));
    if seen.len() < 3 {
        seen.push(h.next());
    }
    assert!(matches!(seen[0], EngineEvent::CaptureStarted { .. }));
    assert_eq!(
        seen[2],
        EngineEvent::Halted {
            cause: HaltCause::Disconnected
        }
    );
}

#[test]
fn a_session_already_under_way_keeps_its_elapsed_time() {
    let (_dir, _w, capture) = pure_capture(1);
    let mut session = capture.session.clone();
    session.elapsed_ms = 60_000;
    let again =
        spectro_engine::capture::Capture::new(capture.collection, session, Duration::ZERO).unwrap();
    assert_eq!(again.elapsed_ms(Duration::from_secs(4)), 64_000);
}

fn assert_completion(h: &Harness) {
    let EngineEvent::CaptureComplete {
        collection,
        captured,
        elapsed_ms,
        chain_captured,
    } = h.next()
    else {
        panic!("expected completion")
    };
    assert_eq!(collection, 1);
    assert_eq!(
        captured.to_string(),
        sql(
            &h.path,
            "SELECT count(*) FROM item WHERE collection_id=1 AND state='captured'"
        )
    );
    assert_eq!(chain_captured, captured);
    assert_eq!(
        elapsed_ms.to_string(),
        sql(
            &h.path,
            "SELECT sum(elapsed_ms) FROM session WHERE collection_id=1"
        )
    );
}

#[test]
fn review_waits_and_retake_preserves_places_mean_and_latest_time() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.engine.trigger(h.current.get(), number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SetWaiting
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
    assert_eq!(sql(&h.path, "SELECT state FROM item WHERE id=1"), "pending");
    h.engine.retake_sample(1, 2, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SampleRetaken {
            row: 1,
            index: 2,
            accepted: 2,
            needed: 3
        }
    );
    h.press();
    h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
    let EngineEvent::Measurement { value, .. } = h.next() else {
        panic!()
    };
    // The refused trigger did not ask the Demo Device for a measurement.
    assert_eq!(
        value,
        spectro_device_sim::synthetic_result(&spectro_device_sim::demo_state(), 3)
    );
    assert!(matches!(
        h.next(),
        EngineEvent::SampleAccepted {
            row: 1,
            index: 2,
            accepted: 3,
            needed: 3,
            ..
        }
    ));
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(h.next(), EngineEvent::SavingRow { row: 1 });
    assert!(matches!(
        h.next(),
        EngineEvent::RowSaved {
            row: 1,
            next_row: Some(2),
            ..
        }
    ));
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "1");
    h.quit();

    let (_dir, mut writer, mut capture) = pure_capture(3);
    let state = spectro_device_sim::demo_state();
    let at = |i| format!("1970-01-01T00:00:0{i}.000Z");
    for i in 0..3 {
        capture
            .sample(1, spectro_device_sim::synthetic_result(&state, i), at(i))
            .unwrap();
    }
    assert!(capture.retake(2));
    assert!(capture.retake(1));
    assert_eq!(capture.accepted(), 1);
    assert!(!capture.retake(1));
    let (index, _) = capture
        .sample(1, spectro_device_sim::synthetic_result(&state, 3), at(4))
        .unwrap();
    assert_eq!(index, 1);
    let (index, _) = capture
        .sample(1, spectro_device_sim::synthetic_result(&state, 4), at(3))
        .unwrap();
    assert_eq!(index, 2);
    let reading = capture.reading(at(5)).unwrap();
    assert_eq!(reading.measured_at, at(4));
    let curves = [3, 4, 2].map(|i| spectro_device_sim::synthetic_result(&state, i));
    for (sample, expected) in reading.samples.iter().zip(&curves) {
        assert_eq!(
            sample.values[0].spectrum.as_ref().unwrap().values,
            expected.modes[0].spectrum.as_ref().unwrap().reflectances()
        );
    }
    let slices = curves
        .iter()
        .map(|m| m.modes[0].spectrum.as_ref().unwrap().reflectances())
        .collect::<Vec<_>>();
    let mean = spectro_color::mean_spectra(400., 10., &slices).unwrap();
    assert_eq!(
        reading.values[0].spectrum.as_ref().unwrap().values,
        mean.values
    );
    let id = writer.save_set(&reading, 5000).unwrap().reading_id;
    assert_eq!(writer.reader().unwrap().reading(id).unwrap(), reading);
}

#[test]
fn single_sample_preview_is_its_saved_color_and_invalid_color_is_not_added() {
    let (_dir, _w, mut capture) = pure_capture(1);
    let state = spectro_device_sim::demo_state();
    let (_, color) = capture
        .sample(
            1,
            spectro_device_sim::synthetic_result(&state, 0),
            "1970-01-01T00:00:00.000Z".into(),
        )
        .unwrap();
    let reading = capture.reading("1970-01-01T00:00:01.000Z".into()).unwrap();
    assert_eq!(
        color,
        RowColor::from(reading.derived[0].color.as_ref().unwrap())
    );
    capture.discard();
    let mut value = spectro_device_sim::synthetic_result(&state, 0);
    value.modes[1].spectrum = None;
    value.modes[1].color = Some(InstrumentColor {
        xyz: [f64::NAN, 0., 0.],
        illuminant: "D50".into(),
        observer: "2".into(),
    });
    assert!(
        capture
            .sample(1, value, "1970-01-01T00:00:00.000Z".into())
            .is_err()
    );
    assert_eq!(capture.accepted(), 0);
}

#[test]
fn review_discarded_on_sleep_disconnect_end_and_quit() {
    for action in 0..4 {
        let h = Harness::new(2);
        h.connect();
        h.start();
        for n in 1..=3 {
            h.sample(1, n);
        }
        match action {
            0 => h.engine.system_will_sleep().unwrap(),
            1 => h.engine.disconnect().unwrap(),
            2 => h.engine.end_session(number()).unwrap(),
            _ => h.engine.prepare_to_quit().unwrap(),
        }
        let reason = match action {
            0 => DiscardReason::Sleep,
            1 => DiscardReason::Halted,
            _ => DiscardReason::Ended,
        };
        assert_eq!(
            h.next(),
            EngineEvent::SamplesDiscarded {
                row: 1,
                count: 3,
                reason
            }
        );
        match action {
            0 => {
                h.sample(1, 1);
                h.quit();
            }
            1 => {
                assert_eq!(
                    h.next(),
                    EngineEvent::Halted {
                        cause: HaltCause::Disconnected
                    }
                );
                assert_eq!(h.next(), EngineEvent::Disconnected);
                h.quit();
            }
            2 => {
                assert_eq!(h.next(), EngineEvent::SessionEnded);
                h.quit();
            }
            _ => assert_eq!(h.next(), EngineEvent::ReadyToQuit),
        }
        assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
        assert_eq!(sql(&h.path, "SELECT state FROM item WHERE id=1"), "pending");
    }
}

#[test]
fn save_and_retake_refusals_leave_samples_and_counters_alone() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::NothingToSave
        }
    );
    h.sample(1, 1);
    for (row, index) in [(2, 1), (1, 0), (1, 4), (1, 2)] {
        h.engine.retake_sample(row, index, number()).unwrap();
        assert_eq!(
            h.next(),
            EngineEvent::TriggerRejected {
                reason: Rejection::NoSuchSample
            }
        );
    }
    h.press();
    h.engine.retake_sample(1, 1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::ScanInFlight
        }
    );
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::ScanInFlight
        }
    );
    h.arrive(1, 2);
    h.sample(1, 3);
    h.engine.save_row(2, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::NothingToSave
        }
    );
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(h.next(), EngineEvent::SavingRow { row: 1 });
    assert!(matches!(h.next(), EngineEvent::RowSaved { row: 1, .. }));
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::NothingToSave
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "1");
    h.quit();
}

fn sample_color(index: u64) -> RowColor {
    let result = spectro_device_sim::synthetic_result(&spectro_device_sim::demo_state(), index);
    let spectrum = result.modes[0].spectrum.as_ref().unwrap();
    let c = spectro_color::mean_spectra(
        spectrum.start_nm(),
        spectrum.step_nm(),
        &[spectrum.reflectances()],
    )
    .unwrap()
    .color;
    RowColor {
        l: c.lab[0],
        a: c.lab[1],
        b: c.lab[2],
        c: c.lch[1],
        h: c.lch[2],
        xyz: c.xyz,
        outside_srgb: c.gamut_clipped,
    }
}

#[test]
fn one_sample_still_waits_for_explicit_save() {
    let h = Harness::new(1);
    assert!(
        std::process::Command::new("/usr/bin/sqlite3")
            .arg("-cmd")
            .arg(".timeout 5000")
            .arg(&h.path)
            .arg("UPDATE collection SET samples_per_row=1")
            .status()
            .unwrap()
            .success()
    );
    h.connect();
    h.start_with(1);
    h.press();
    h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
    assert!(matches!(h.next(), EngineEvent::Measurement { .. }));
    let EngineEvent::SampleAccepted {
        row: 1,
        index: 1,
        color,
        accepted: 1,
        needed: 1,
    } = h.next()
    else {
        panic!()
    };
    h.engine.trigger(h.current.get(), number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SetWaiting
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
    h.confirm(1);
    let EngineEvent::RowSaved {
        color: saved,
        spread: None,
        next_row: None,
        ..
    } = h.next()
    else {
        panic!()
    };
    assert_eq!(color, saved);
    assert_completion(&h);
    h.quit();
}

#[cfg(feature = "test-controls")]
#[test]
fn retake_and_duplicate_save_during_save_are_rejected_without_changing_set() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    for n in 1..=3 {
        h.sample(1, n);
    }
    let mut hold = SaveHold::install(&h);
    h.confirm(1);
    hold.wait();
    h.engine.retake_sample(1, 2, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::Saving
        }
    );
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::Saving
        }
    );
    hold.release();
    let EngineEvent::RowSaved {
        row: 1,
        color,
        next_row: Some(2),
        ..
    } = h.next()
    else {
        panic!()
    };
    verify_color(&h, 1, 0, &color);
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "1");
    assert_eq!(sql(&h.path, "SELECT count(*) FROM sample"), "3");
    assert_eq!(sql(&h.path, "SELECT guard_count FROM session"), "0");
    h.quit();
}

struct MixedSetSink {
    sink: Arc<dyn EventSink>,
    count: std::sync::atomic::AtomicUsize,
}
impl EventSink for MixedSetSink {
    fn on_event(&self, mut event: DeviceEvent) {
        if let EventKind::Measured(value) = &mut event.kind
            && self
                .count
                .fetch_add(1, std::sync::atomic::Ordering::Relaxed)
                == 1
        {
            for mode in &mut value.modes {
                mode.spectrum = None;
                mode.color = Some(InstrumentColor {
                    xyz: [20., 30., 10.],
                    illuminant: "D50".into(),
                    observer: "2".into(),
                });
            }
        }
        self.sink.on_event(event);
    }
}

#[test]
fn halted_session_rejects_save_and_retake_without_writing() {
    let h = Harness::new(2);
    h.connect();
    h.start();
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.engine.disconnect().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 1,
            count: 3,
            reason: DiscardReason::Halted
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Disconnected
        }
    );
    assert_eq!(h.next(), EngineEvent::Disconnected);
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SessionHalted
        }
    );
    h.engine.retake_sample(1, 2, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SessionHalted
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
    assert_eq!(sql(&h.path, "SELECT count(*) FROM sample"), "0");
    assert_eq!(sql(&h.path, "SELECT state FROM item WHERE id=1"), "pending");
    h.quit();
}

#[test]
fn reading_failure_on_save_refuses_halts_and_writes_nothing() {
    let h = Harness::at_with_mixed_set(Arc::new(tempfile::tempdir().unwrap()), false, true);
    h.engine
        .create_collection(
            "Synthetic mixed set".into(),
            vec![cat::NewItem {
                code: "MIXED".into(),
                name: None,
                alternate_code: None,
                alternate_name: None,
            }],
        )
        .unwrap();
    assert_eq!(h.next(), EngineEvent::CollectionCreated { id: 1 });
    h.connect();
    h.start();
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CaptureRefused {
            reason: CaptureReason::NonSpectralUnsupported
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 1,
            count: 3,
            reason: DiscardReason::Halted
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::InvalidMeasurement
        }
    );
    h.engine.save_row(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SessionHalted
        }
    );
    assert_eq!(sql(&h.path, "SELECT count(*) FROM reading"), "0");
    assert_eq!(sql(&h.path, "SELECT count(*) FROM sample"), "0");
    assert_eq!(sql(&h.path, "SELECT state FROM item WHERE id=1"), "pending");
    h.quit();
}

fn number() -> u64 {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1000);
    NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}

#[cfg(feature = "test-controls")]
#[test]
fn a_committed_save_does_not_need_a_new_reader_for_its_completion_figures() {
    let h = Harness::new(1);
    h.connect();
    h.start();
    for n in 1..=3 {
        h.sample(1, n);
    }
    h.hook(move |_| {
        spectro_store::set_step_observer(Some(Box::new(move |step| {
            if step == spectro_store::SaveStep::AfterCommit {
                spectro_store::Writer::fail_reader_connections(true);
            }
        })));
    });
    h.confirm(1);
    let saved = h.next();
    let completed = if matches!(saved, EngineEvent::RowSaved { .. }) {
        Some(h.next())
    } else {
        None
    };
    h.hook(|w| {
        assert!(matches!(
            w.reader(),
            Err(spectro_store::Error::NoPermission)
        ));
        spectro_store::Writer::fail_reader_connections(false);
        spectro_store::set_step_observer(None);
    });
    assert!(
        matches!(saved, EngineEvent::RowSaved { row: 1, .. }),
        "{saved:?}"
    );
    assert!(
        matches!(
            completed,
            Some(EngineEvent::CaptureComplete {
                captured: 1,
                chain_captured: 1,
                ..
            })
        ),
        "{completed:?}"
    );
    assert_eq!(sql(&h.path, "SELECT status FROM session"), "complete");
    h.quit();
}
