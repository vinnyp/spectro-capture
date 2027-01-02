#![forbid(unsafe_code)]
use spectro_device::*;
use spectro_engine::{coordinator::*, preflight::ShellFacts};
use std::{
    sync::{Arc, mpsc},
    time::Duration,
};
const GUARD: Duration = Duration::from_secs(300);
struct Sink(mpsc::Sender<EngineEvent>);
impl EngineSink for Sink {
    fn on_event(&self, event: EngineEvent) {
        let _ = self.0.send(event);
    }
}
struct RecordingDevice {
    demo: spectro_device_sim::DemoDevice,
    cancels: mpsc::Sender<()>,
}
impl SpectroDevice for RecordingDevice {
    fn discover(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.demo.discover(c, o)
    }
    fn stop_discovery(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.demo.stop_discovery(c, o)
    }
    fn connect(&self, c: ConnectionId, o: OperationId, d: DeviceId) -> Result<(), DeviceError> {
        self.demo.connect(c, o, d)
    }
    fn disconnect(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.demo.disconnect(c, o)
    }
    fn read_state(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.demo.read_state(c, o)
    }
    fn measure(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.demo.measure(c, o)
    }
    fn cancel(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.demo.cancel(c, o)?;
        let _ = self.cancels.send(());
        Ok(())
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
    fn schedule(&self, delay: Duration, action: Scheduled) {
        self.manual.schedule(delay, action);
        let _ = self.scheduled.send(delay);
    }
}
struct Harness {
    engine: Engine,
    events: mpsc::Receiver<EngineEvent>,
    clock: Arc<TestClock>,
    scheduled: mpsc::Receiver<Duration>,
    #[cfg_attr(not(feature = "test-controls"), expect(dead_code))]
    cancels: mpsc::Receiver<()>,
    _dir: tempfile::TempDir,
}
impl Harness {
    fn new(pending: bool) -> Self {
        Self::setup(if pending { 2 } else { 1 }, true)
    }
    fn setup(total: usize, aside: bool) -> Self {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("review.sqlite");
        let lock = dir.path().join("owner");
        let mut writer = spectro_store::Writer::create_with_lock(&path, &lock).unwrap();
        let rows = (0..total)
            .map(|n| spectro_catalog::NewItem {
                code: format!("SYN-{n}"),
                name: None,
                alternate_code: None,
                alternate_name: None,
            })
            .collect::<Vec<_>>();
        writer
            .create_collection("Synthetic", &rows, "1970-01-01T00:00:00.000Z")
            .unwrap();
        let session = writer
            .start_session(
                1,
                &spectro_store::device_snapshot(&spectro_device_sim::demo_state().identity),
                "1970-01-01T00:00:00.000Z",
            )
            .unwrap();
        if aside {
            writer
                .set_aside(
                    session.id,
                    1,
                    spectro_catalog::SetAsideCause::FlaggedDamaged,
                    &[],
                    0,
                    "1970-01-01T00:00:00.000Z",
                )
                .unwrap();
        }
        writer
            .end_session(session.id, 0, 0, "1970-01-01T00:00:00.000Z")
            .unwrap();
        writer.close().unwrap();
        let (tx, events) = mpsc::channel();
        let (scheduled_tx, scheduled) = mpsc::channel();
        let clock = Arc::new(TestClock {
            manual: ManualClock::default(),
            scheduled: scheduled_tx,
        });
        let (cancel_tx, cancels) = mpsc::channel();
        let device_clock = clock.clone();
        let engine = Engine::new(clock.clone(), Arc::new(Sink(tx)), move |events| {
            Arc::new(RecordingDevice {
                demo: spectro_device_sim::DemoDevice::new(events, device_clock),
                cancels: cancel_tx,
            })
        });
        engine
            .open_file(
                path.to_string_lossy().into_owned(),
                lock.to_string_lossy().into_owned(),
            )
            .unwrap();
        let h = Self {
            engine,
            events,
            clock,
            scheduled,
            cancels,
            _dir: dir,
        };
        assert!(matches!(h.next(), EngineEvent::FileReady { .. }));
        h.engine
            .connect(DeviceId("demo".into()), Initiator::User)
            .unwrap();
        assert!(matches!(h.next(), EngineEvent::Connecting { .. }));
        h.wait(Duration::ZERO);
        h.clock.manual.advance(Duration::ZERO);
        assert!(matches!(h.next(), EngineEvent::Connected { .. }));
        h
    }
    fn next(&self) -> EngineEvent {
        loop {
            let e = self.events.recv_timeout(GUARD).unwrap();
            if !matches!(
                e,
                EngineEvent::CommandAnswered { .. }
                    | EngineEvent::CaptureStateChanged { .. }
                    | EngineEvent::ReviewListChanged { .. }
                    | EngineEvent::SessionSummary { .. }
            ) {
                return e;
            }
        }
    }
    fn wait(&self, delay: Duration) {
        while self.scheduled.recv_timeout(GUARD).unwrap() != delay {}
    }
    fn start(&self) {
        self.engine.start_capture(1, ShellFacts::default()).unwrap();
        assert!(matches!(self.next(), EngineEvent::PreflightReport { .. }));
        let event = self.next();
        assert!(
            matches!(event, EngineEvent::CaptureStarted { .. }),
            "{event:?}"
        );
        assert!(matches!(self.next(), EngineEvent::SessionStarted { .. }));
    }
}
#[test]
fn a_set_aside_only_collection_starts_a_review() {
    let h = Harness::new(false);
    h.engine.start_capture(1, ShellFacts::default()).unwrap();
    let mut started = false;
    let mut state = false;
    let mut list = false;
    while !state || !list {
        match h.events.recv_timeout(GUARD).unwrap() {
            EngineEvent::CaptureStarted { .. } => started = true,
            EngineEvent::CaptureStateChanged {
                place: Place::Review,
                current_row: None,
                paused: false,
            } => {
                assert!(started);
                state = true;
            }
            EngineEvent::ReviewListChanged { rows } if !rows.is_empty() => {
                assert!(started);
                list = true;
            }
            _ => {}
        }
    }
}
#[test]
fn saving_the_last_pending_row_does_not_complete_with_an_undecided_row() {
    let h = Harness::new(true);
    h.start();
    for _ in 0..3 {
        h.engine.trigger(2, number()).unwrap();
        assert!(matches!(h.next(), EngineEvent::TriggerAccepted { .. }));
        h.wait(spectro_device_sim::DEMO_SCAN_CYCLE);
        h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
        assert!(matches!(h.next(), EngineEvent::Measurement { .. }));
        assert!(matches!(
            h.next(),
            EngineEvent::SampleAccepted { row: 2, .. }
        ));
    }
    h.engine.save_row(2, number()).unwrap();
    assert_eq!(h.next(), EngineEvent::SavingRow { row: 2 });
    assert!(matches!(
        h.next(),
        EngineEvent::RowSaved {
            row: 2,
            next_row: None,
            ..
        }
    ));
    h.engine.trigger(2, number()).unwrap();
    let event = h.next();
    assert!(
        matches!(
            event,
            EngineEvent::TriggerRejected {
                reason: Rejection::SetWaiting
            }
        ),
        "{event:?}"
    );
}

#[test]
fn paused_trigger_is_answered_once_and_never_measures() {
    let h = Harness::new(true);
    h.start();
    h.engine.command(11, CaptureCommand::Pause).unwrap();
    assert_eq!(h.answer(11), None);
    h.engine
        .command(12, CaptureCommand::Trigger { row: 2 })
        .unwrap();
    assert_eq!(h.answer(12), Some(Rejection::Paused));
    h.engine.command(13, CaptureCommand::Resume).unwrap();
    assert_eq!(h.answer(13), None);
    h.engine
        .command(14, CaptureCommand::Trigger { row: 2 })
        .unwrap();
    assert_eq!(h.answer(14), None);
    h.wait(spectro_device_sim::DEMO_SCAN_CYCLE);
    h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
    let event = loop {
        let e = h.next();
        if matches!(e, EngineEvent::Measurement { .. }) {
            break e;
        }
    };
    let EngineEvent::Measurement { value, .. } = event else {
        unreachable!()
    };
    assert_eq!(
        value,
        spectro_device_sim::synthetic_result(&spectro_device_sim::demo_state(), 0)
    );
}
impl Harness {
    fn answer(&self, number: u64) -> Option<Rejection> {
        loop {
            if let EngineEvent::CommandAnswered {
                number: got,
                rejection,
            } = self.events.recv_timeout(GUARD).unwrap()
            {
                assert_eq!(got, number);
                return rejection;
            }
        }
    }
}
#[test]
fn review_leave_last_undecided_completes_only_after_the_write() {
    let h = Harness::new(false);
    h.start();
    h.engine
        .command(20, CaptureCommand::LeaveSetAside { row: 1 })
        .unwrap();
    assert_eq!(h.answer(20), None);
    loop {
        let e = h.next();
        if let EngineEvent::CaptureComplete {
            captured,
            chain_captured,
            ..
        } = e
        {
            assert_eq!((captured, chain_captured), (0, 0));
            break;
        }
        assert!(
            !matches!(e, EngineEvent::SaveRefused { .. } | EngineEvent::Fatal),
            "{e:?}"
        );
    }
}

fn number() -> u64 {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1000);
    NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}

impl Harness {
    fn act(&self, command: CaptureCommand) {
        let n = number();
        self.engine.command(n, command).unwrap();
        assert_eq!(self.answer(n), None);
    }
    fn barrier(&self) -> Vec<EngineEvent> {
        self.engine.load_collection(1).unwrap();
        let mut events = vec![];
        loop {
            let event = self.events.recv_timeout(GUARD).unwrap();
            assert!(
                !matches!(
                    event,
                    EngineEvent::CommandAnswered { .. }
                        | EngineEvent::SaveRefused { .. }
                        | EngineEvent::Fatal
                ),
                "{event:?}"
            );
            let done = matches!(event, EngineEvent::CollectionLoaded { .. });
            events.push(event);
            if done {
                return events;
            }
        }
    }
    fn sample(&self, row: i64) {
        self.act(CaptureCommand::Trigger { row });
        self.wait(spectro_device_sim::DEMO_SCAN_CYCLE);
        self.clock
            .manual
            .advance(spectro_device_sim::DEMO_SCAN_CYCLE);
        assert!(matches!(self.next(), EngineEvent::Measurement { .. }));
        assert!(matches!(self.next(), EngineEvent::SampleAccepted { row: got, .. } if got == row));
    }
    fn save(&self, row: i64) {
        for _ in 0..3 {
            self.sample(row);
        }
        self.act(CaptureCommand::Save { row });
        assert!(matches!(self.next(), EngineEvent::RowSaved { row: got, .. } if got == row));
    }
    fn sql(&self, query: &str) -> String {
        let out = std::process::Command::new("/usr/bin/sqlite3")
            .arg(self._dir.path().join("review.sqlite"))
            .arg("PRAGMA query_only=ON;")
            .arg(query)
            .output()
            .unwrap();
        assert!(
            out.status.success(),
            "{}",
            String::from_utf8_lossy(&out.stderr)
        );
        String::from_utf8(out.stdout).unwrap().trim().to_owned()
    }
    fn choose(&self, row: i64) {
        self.act(CaptureCommand::ChooseReview { row });
        self.barrier();
    }
}
#[test]
fn skip_keeps_samples_and_empty_skip_wraps_without_setting_aside() {
    let h = Harness::setup(3, false);
    h.start();
    h.sample(1);
    h.act(CaptureCommand::Skip { row: 1 });
    h.barrier();
    assert_eq!(h.sql("SELECT state FROM item WHERE id=1"), "set_aside");
    assert_eq!(
        h.sql("SELECT cause FROM attempt WHERE item_id=1"),
        "skipped_mid_set"
    );
    assert_eq!(
        h.sql("SELECT count(*) FROM sample WHERE attempt_id IS NOT NULL"),
        "1"
    );
    h.act(CaptureCommand::Skip { row: 2 });
    h.barrier();
    assert_eq!(h.sql("SELECT state FROM item WHERE id=2"), "pending");
    h.save(3);
    h.barrier();
    assert_eq!(h.sql("SELECT remembered_item_id FROM collection"), "2");
    h.sample(2);
}
#[test]
fn skip_the_only_pending_row_returns_to_it() {
    let h = Harness::setup(1, false);
    h.start();
    h.act(CaptureCommand::Skip { row: 1 });
    h.barrier();
    assert_eq!(h.sql("SELECT remembered_item_id FROM collection"), "1");
    h.sample(1);
}
#[test]
fn flag_saved_survives_pause_and_resume_and_demotes_only_that_reading() {
    let h = Harness::setup(3, false);
    h.start();
    h.save(1);
    h.act(CaptureCommand::Pause);
    h.act(CaptureCommand::Resume);
    h.act(CaptureCommand::Flag);
    h.barrier();
    assert_eq!(h.sql("SELECT state FROM item WHERE id=1"), "set_aside");
    assert_eq!(h.sql("SELECT is_current FROM reading WHERE item_id=1"), "0");
    assert_eq!(
        h.sql("SELECT cause FROM attempt WHERE cause IS NOT NULL"),
        "flagged_after_capture"
    );
    assert_eq!(h.sql("SELECT remembered_item_id FROM collection"), "2");
    h.sample(2);
    h.act(CaptureCommand::Flag);
    h.barrier();
    assert_eq!(
        h.sql("SELECT cause FROM attempt WHERE item_id=2"),
        "flagged_damaged"
    );
}
#[test]
fn flag_after_skip_and_after_set_aside_reports_a_noop_for_the_moved_row() {
    let h = Harness::setup(3, false);
    h.start();
    h.act(CaptureCommand::Skip { row: 1 });
    h.barrier();
    for (row, reason) in [
        (1, FlagUnchanged::StillWaiting),
        (2, FlagUnchanged::AlreadySetAside),
    ] {
        if row == 2 {
            h.sample(2);
            h.act(CaptureCommand::Skip { row: 2 });
            h.barrier();
        }
        let before = h.sql("SELECT count(*) FROM attempt");
        let n = number();
        h.engine.command(n, CaptureCommand::Flag).unwrap();
        assert_eq!(h.next(), EngineEvent::FlagUnchanged { row, reason });
        assert_eq!(h.answer(n), None);
        h.barrier();
        assert_eq!(h.sql("SELECT count(*) FROM attempt"), before);
    }
}
#[test]
fn stale_trigger_after_row_saved_never_requests_the_next_measurement() {
    let h = Harness::setup(3, false);
    h.start();
    h.save(1);
    let n = number();
    h.engine.trigger(1, n).unwrap();
    assert_eq!(h.answer(n), Some(Rejection::StaleRow));
    assert!(matches!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::StaleRow
        }
    ));
    h.act(CaptureCommand::Trigger { row: 2 });
    h.wait(spectro_device_sim::DEMO_SCAN_CYCLE);
    h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
    let EngineEvent::Measurement { value, .. } = h.next() else {
        panic!()
    };
    assert_eq!(
        value,
        spectro_device_sim::synthetic_result(&spectro_device_sim::demo_state(), 3)
    );
}
#[test]
fn pause_drops_one_sample_once_cancels_inflight_and_excludes_paused_time() {
    let h = Harness::setup(2, false);
    h.start();
    h.sample(1);
    h.act(CaptureCommand::Trigger { row: 1 });
    // Take this scan's timer out of the queue, or the next scan's wait would find it.
    h.wait(spectro_device_sim::DEMO_SCAN_CYCLE);
    let n = number();
    h.engine.command(n, CaptureCommand::Pause).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 1,
            count: 1,
            reason: DiscardReason::Paused
        }
    );
    assert_eq!(h.answer(n), None);
    h.clock.manual.advance(Duration::from_secs(600));
    h.act(CaptureCommand::Resume);
    h.save(1);
    h.barrier();
    assert_eq!(
        h.sql("SELECT elapsed_ms FROM session ORDER BY id DESC LIMIT 1"),
        "6000"
    );
    assert_eq!(h.sql("SELECT count(*) FROM sample"), "3");
}
#[test]
fn reviewing_a_row_is_fresh_and_skip_keeps_new_attempt_samples_undecided() {
    let h = Harness::setup(2, false);
    h.start();
    h.sample(1);
    h.act(CaptureCommand::Skip { row: 1 });
    h.barrier();
    h.save(2);
    h.barrier();
    h.choose(1);
    h.sample(1);
    h.act(CaptureCommand::Skip { row: 1 });
    h.barrier();
    assert_eq!(
        h.sql("SELECT state||':'||settled FROM item WHERE id=1"),
        "set_aside:0"
    );
    assert_eq!(
        h.sql("SELECT count(*) FROM sample WHERE attempt_id IS NOT NULL"),
        "2"
    );
    assert_eq!(h.sql("SELECT count(*) FROM attempt WHERE item_id=1"), "2");
    assert_eq!(
        h.sql("SELECT status FROM session ORDER BY id DESC LIMIT 1"),
        "active"
    );
    let n = number();
    h.engine.trigger(1, n).unwrap();
    assert_eq!(h.answer(n), Some(Rejection::SetWaiting));
}
#[test]
fn leaving_another_review_row_preserves_the_current_samples() {
    let h = Harness::setup(3, false);
    h.start();
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.act(CaptureCommand::Trigger { row: 2 });
    h.wait(spectro_device_sim::DEMO_SCAN_CYCLE);
    h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
    assert!(matches!(h.next(), EngineEvent::Measurement { .. }));
    assert!(matches!(h.next(), EngineEvent::SampleAccepted { .. }));
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.save(3);
    h.barrier();
    h.choose(1);
    h.sample(1);
    h.act(CaptureCommand::LeaveSetAside { row: 2 });
    h.barrier();
    h.sample(1);
    h.sample(1);
    h.act(CaptureCommand::Save { row: 1 });
    assert!(matches!(
        h.next(),
        EngineEvent::RowSaved {
            row: 1,
            next_row: None,
            ..
        }
    ));
    assert!(matches!(h.next(), EngineEvent::CaptureComplete { .. }));
}
#[test]
fn review_now_discards_then_leaving_review_ends_early_and_keeps_pending_rows() {
    let h = Harness::new(true);
    h.start();
    h.sample(2);
    let n = number();
    h.engine.command(n, CaptureCommand::ReviewNow).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 2,
            count: 1,
            reason: DiscardReason::Review
        }
    );
    assert_eq!(h.answer(n), None);
    h.barrier();
    h.act(CaptureCommand::LeaveReview);
    assert_eq!(h.next(), EngineEvent::SessionEnded);
    assert_eq!(h.sql("SELECT state FROM item WHERE id=2"), "pending");
    assert_eq!(
        h.sql("SELECT status FROM session ORDER BY id DESC LIMIT 1"),
        "ended"
    );
}
#[test]
fn leave_all_discards_only_the_selected_undecided_rows_unsaved_set() {
    let h = Harness::new(false);
    h.start();
    h.choose(1);
    h.sample(1);
    let n = number();
    h.engine
        .command(n, CaptureCommand::LeaveAllSetAside)
        .unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 1,
            count: 1,
            reason: DiscardReason::Settled
        }
    );
    assert_eq!(h.answer(n), None);
    assert!(matches!(h.next(), EngineEvent::CaptureComplete { .. }));
    assert_eq!(h.sql("SELECT settled FROM item WHERE id=1"), "1");
    assert_eq!(h.sql("SELECT count(*) FROM sample"), "0");
}

fn commands() -> [CaptureCommand; 13] {
    [
        CaptureCommand::Trigger { row: 1 },
        CaptureCommand::Save { row: 1 },
        CaptureCommand::Retake { row: 1, index: 1 },
        CaptureCommand::Pause,
        CaptureCommand::Resume,
        CaptureCommand::Skip { row: 1 },
        CaptureCommand::Flag,
        CaptureCommand::ChooseReview { row: 1 },
        CaptureCommand::LeaveSetAside { row: 1 },
        CaptureCommand::LeaveAllSetAside,
        CaptureCommand::ReviewNow,
        CaptureCommand::LeaveReview,
        CaptureCommand::End,
    ]
}
#[test]
fn every_command_is_answered_once_with_the_states_rejection_precedence() {
    use Rejection::*;
    let cases = [
        (
            "no session",
            [Some(NoSession); 12]
                .into_iter()
                .chain([None])
                .collect::<Vec<_>>(),
        ),
        (
            "halted",
            [Some(SessionHalted); 12]
                .into_iter()
                .chain([None])
                .collect(),
        ),
        ("quitting", vec![Some(Quitting); 13]),
        (
            "complete",
            [Some(Complete); 12].into_iter().chain([None]).collect(),
        ),
        (
            "paused",
            vec![
                Some(Paused),
                Some(Paused),
                Some(Paused),
                Some(AlreadyPaused),
                None,
                Some(Paused),
                Some(Paused),
                Some(Paused),
                Some(Paused),
                Some(Paused),
                Some(NoSuchRow),
                Some(NotInReview),
                None,
            ],
        ),
        (
            "scanning",
            vec![
                Some(ScanInFlight),
                Some(ScanInFlight),
                Some(ScanInFlight),
                None,
                Some(ScanInFlight),
                Some(ScanInFlight),
                Some(ScanInFlight),
                Some(ScanInFlight),
                Some(NotInReview),
                Some(NotInReview),
                Some(NoSuchRow),
                Some(NotInReview),
                None,
            ],
        ),
        (
            "waiting",
            vec![
                None,
                Some(NothingToSave),
                Some(NoSuchSample),
                None,
                Some(NotPaused),
                None,
                None,
                Some(NotInReview),
                Some(NotInReview),
                Some(NotInReview),
                Some(NoSuchRow),
                Some(NotInReview),
                None,
            ],
        ),
        (
            "full set",
            vec![
                Some(SetWaiting),
                None,
                None,
                None,
                Some(NotPaused),
                None,
                None,
                Some(NotInReview),
                Some(NotInReview),
                Some(NotInReview),
                Some(NoSuchRow),
                Some(NotInReview),
                None,
            ],
        ),
        (
            "review list",
            vec![
                Some(SetWaiting),
                Some(NothingToSave),
                Some(NoSuchSample),
                None,
                Some(NotPaused),
                Some(StaleRow),
                Some(SetWaiting),
                None,
                None,
                None,
                Some(NotInReview),
                None,
                None,
            ],
        ),
        (
            "review row",
            vec![
                None,
                Some(NothingToSave),
                Some(NoSuchSample),
                None,
                Some(NotPaused),
                None,
                None,
                None,
                None,
                None,
                Some(NotInReview),
                None,
                None,
            ],
        ),
    ];
    // Each state waits mostly on the disk, so they run side by side.
    std::thread::scope(|scope| {
        for (state, expectations) in cases {
            scope.spawn(move || {
                for (command, expected) in commands().into_iter().zip(expectations) {
                    let h = Harness::setup(
                        if state == "complete" { 1 } else { 2 },
                        state.starts_with("review"),
                    );
                    if state != "no session" {
                        h.start();
                    }
                    match state {
                        "halted" => {
                            h.engine.disconnect().unwrap();
                            assert!(matches!(h.next(), EngineEvent::Halted { .. }));
                            assert_eq!(h.next(), EngineEvent::Disconnected);
                        }
                        "quitting" => {
                            h.engine.prepare_to_quit().unwrap();
                            assert_eq!(h.next(), EngineEvent::ReadyToQuit);
                        }
                        "complete" => {
                            h.save(1);
                            assert!(matches!(h.next(), EngineEvent::CaptureComplete { .. }));
                        }
                        "paused" => h.act(CaptureCommand::Pause),
                        "scanning" => h.act(CaptureCommand::Trigger { row: 1 }),
                        "full set" => {
                            for _ in 0..3 {
                                h.sample(1);
                            }
                        }
                        "review list" | "review row" => {
                            h.act(CaptureCommand::ReviewNow);
                            h.barrier();
                            if state == "review row" {
                                h.choose(1);
                            }
                        }
                        _ => {}
                    }
                    let n = number();
                    h.engine.command(n, command).unwrap();
                    assert_eq!(h.answer(n), expected, "{state}: {command:?}");
                    // A second command forms a coordinator barrier: a duplicate answer to the first
                    // number would be observed here, including after end, save and quit.
                    let barrier = number();
                    h.engine
                        .command(barrier, CaptureCommand::Trigger { row: -1 })
                        .unwrap();
                    h.answer(barrier);
                }
            });
        }
    });
}
#[cfg(feature = "test-controls")]
struct Hold {
    release: Option<mpsc::Sender<()>>,
}
#[cfg(feature = "test-controls")]
impl Hold {
    fn install(h: &Harness) -> Self {
        let (entered_tx, entered) = mpsc::channel();
        let (release, release_rx) = mpsc::channel();
        h.engine
            .store_hook(Box::new(move |_| {
                entered_tx.send(()).unwrap();
                release_rx.recv_timeout(GUARD).unwrap();
            }))
            .unwrap();
        entered.recv_timeout(GUARD).unwrap();
        Self {
            release: Some(release),
        }
    }
}
#[cfg(feature = "test-controls")]
impl Drop for Hold {
    fn drop(&mut self) {
        if let Some(release) = self.release.take() {
            let _ = release.send(());
        }
    }
}
#[cfg(feature = "test-controls")]
#[test]
fn every_command_is_answered_once_while_starting_and_saving() {
    std::thread::scope(|scope| {
        for state in ["starting", "saving", "skipping"] {
            scope.spawn(move || {
                for command in commands() {
                    let h = Harness::setup(2, false);
                    if state != "starting" {
                        h.start();
                        if state == "saving" {
                            for _ in 0..3 {
                                h.sample(1);
                            }
                        }
                    }
                    let hold = Hold::install(&h);
                    if state == "starting" {
                        h.engine.start_capture(1, ShellFacts::default()).unwrap();
                        assert!(matches!(h.next(), EngineEvent::PreflightReport { .. }));
                    } else if state == "saving" {
                        h.act(CaptureCommand::Save { row: 1 });
                    } else {
                        h.act(CaptureCommand::Skip { row: 1 });
                    }
                    let n = number();
                    h.engine.command(n, command).unwrap();
                    assert_eq!(
                        h.answer(n),
                        Some(if state == "starting" {
                            Rejection::Starting
                        } else {
                            Rejection::Saving
                        }),
                        "{state}: {command:?}"
                    );
                    let n = number();
                    h.engine.command(n, command).unwrap();
                    h.answer(n);
                    drop(hold);
                }
            });
        }
    });
}
#[cfg(feature = "test-controls")]
#[test]
fn a_refused_skip_halts_and_changes_nothing_in_the_file() {
    let h = Harness::setup(2, false);
    h.start();
    h.engine
        .fail_next_save(spectro_store::Error::VolumeFull)
        .unwrap();
    h.act(CaptureCommand::Skip { row: 1 });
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
    assert_eq!(
        h.sql("SELECT group_concat(state) FROM item"),
        "pending,pending"
    );
    assert_eq!(h.sql("SELECT count(*) FROM attempt"), "0");
    let n = number();
    h.engine
        .command(n, CaptureCommand::Skip { row: 1 })
        .unwrap();
    assert_eq!(h.answer(n), Some(Rejection::SessionHalted));
}

#[test]
fn review_save_returns_to_the_list_and_keeps_flagged_readings_as_history() {
    let h = Harness::setup(3, false);
    h.start();
    h.save(1);
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.act(CaptureCommand::Trigger { row: 2 });
    h.wait(spectro_device_sim::DEMO_SCAN_CYCLE);
    h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
    assert!(matches!(h.next(), EngineEvent::Measurement { .. }));
    assert!(matches!(h.next(), EngineEvent::SampleAccepted { .. }));
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.save(3);
    h.barrier();
    h.choose(1);
    h.save(1);
    let state = h.barrier();
    assert!(state.iter().any(|e| matches!(
        e,
        EngineEvent::CaptureStateChanged {
            place: Place::Review,
            current_row: None,
            paused: false
        }
    )));
    assert_eq!(h.sql("SELECT group_concat(sequence||':'||reason||':'||is_current) FROM reading WHERE item_id=1 ORDER BY sequence"), "1:initial:0,2:initial:1");
    assert_eq!(
        h.sql("SELECT status FROM session ORDER BY id DESC LIMIT 1"),
        "active"
    );
    let n = number();
    h.engine.trigger(2, n).unwrap();
    assert_eq!(h.answer(n), Some(Rejection::SetWaiting));
}

#[test]
fn sleep_disconnect_and_quit_drop_samples_in_review_and_never_rediscard_while_paused() {
    for paused in [false, true] {
        for exit in ["sleep", "disconnect", "quit"] {
            let h = Harness::new(false);
            h.start();
            h.choose(1);
            h.sample(1);
            if paused {
                let n = number();
                h.engine.command(n, CaptureCommand::Pause).unwrap();
                assert_eq!(
                    h.next(),
                    EngineEvent::SamplesDiscarded {
                        row: 1,
                        count: 1,
                        reason: DiscardReason::Paused
                    }
                );
                assert_eq!(h.answer(n), None);
            }
            match exit {
                "sleep" => h.engine.system_will_sleep().unwrap(),
                "disconnect" => h.engine.disconnect().unwrap(),
                _ => h.engine.prepare_to_quit().unwrap(),
            }
            if !paused {
                assert_eq!(
                    h.next(),
                    EngineEvent::SamplesDiscarded {
                        row: 1,
                        count: 1,
                        reason: match exit {
                            "sleep" => DiscardReason::Sleep,
                            "disconnect" => DiscardReason::Halted,
                            _ => DiscardReason::Ended,
                        }
                    }
                );
            }
            if exit == "disconnect" {
                assert_eq!(
                    h.next(),
                    EngineEvent::Halted {
                        cause: HaltCause::Disconnected
                    }
                );
                assert_eq!(h.next(), EngineEvent::Disconnected);
            }
            if exit != "quit" {
                h.engine.prepare_to_quit().unwrap();
            }
            assert_eq!(h.next(), EngineEvent::ReadyToQuit);
            assert_eq!(h.sql("SELECT count(*) FROM sample"), "0");
            assert_eq!(
                h.sql("SELECT status FROM session ORDER BY id DESC LIMIT 1"),
                if exit == "disconnect" {
                    "ended"
                } else {
                    "interrupted"
                }
            );
            // Reopen through the store's normal recovery path; no old sample is offered again.
            let path = h._dir.path().join("review.sqlite");
            let lock = h._dir.path().join("owner");
            let writer = spectro_store::Writer::open(&path, &lock).unwrap();
            assert_eq!(
                writer.reader().unwrap().set_aside_list(1).unwrap()[0].samples_kept,
                0
            );
            let session = writer.reader().unwrap().open_session(1).unwrap();
            assert_eq!(session.is_some(), exit != "disconnect");
        }
    }
}

#[test]
fn reusing_a_command_number_neither_answers_twice_nor_performs_another_action() {
    let h = Harness::setup(2, false);
    h.start();
    let n = number();
    h.engine.command(n, CaptureCommand::Pause).unwrap();
    assert_eq!(h.answer(n), None);
    h.engine.command(n, CaptureCommand::Resume).unwrap();
    let next = number();
    h.engine.trigger(1, next).unwrap();
    assert_eq!(h.answer(next), Some(Rejection::Paused));
}

#[test]
fn skipping_a_settled_review_row_makes_it_undecided_even_without_samples() {
    let h = Harness::new(true);
    h.start();
    h.act(CaptureCommand::ReviewNow);
    h.barrier();
    h.act(CaptureCommand::LeaveSetAside { row: 1 });
    h.barrier();
    h.choose(1);
    h.act(CaptureCommand::Skip { row: 1 });
    h.barrier();
    assert_eq!(h.sql("SELECT settled FROM item WHERE id=1"), "0");
}
#[cfg(feature = "test-controls")]
#[test]
fn disconnect_while_settling_another_row_reports_the_current_discard_once() {
    let h = Harness::setup(3, false);
    h.start();
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.sample(2);
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.save(3);
    h.barrier();
    h.choose(1);
    h.sample(1);
    let hold = Hold::install(&h);
    h.act(CaptureCommand::LeaveSetAside { row: 2 });
    h.engine.disconnect().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 1,
            count: 1,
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
    drop(hold);
    h.barrier();
}

#[test]
fn review_list_events_include_kept_samples_attempts_and_deliberate_decisions() {
    let h = Harness::setup(2, false);
    h.start();
    h.sample(1);
    h.act(CaptureCommand::Skip { row: 1 });
    let rows = loop {
        let event = h.events.recv_timeout(GUARD).unwrap();
        if let EngineEvent::ReviewListChanged { rows } = event
            && !rows.is_empty()
        {
            break rows;
        }
    };
    assert_eq!(rows.len(), 1);
    assert_eq!(
        (
            rows[0].item_id,
            rows[0].samples_kept,
            rows[0].attempts,
            rows[0].settled
        ),
        (1, 1, 1, false)
    );
    assert_eq!(
        rows[0].latest_cause,
        spectro_catalog::SetAsideCause::SkippedMidSet
    );
    h.act(CaptureCommand::ReviewNow);
    h.barrier();
    h.act(CaptureCommand::LeaveSetAside { row: 1 });
    let rows = loop {
        let event = h.events.recv_timeout(GUARD).unwrap();
        if let EngineEvent::ReviewListChanged { rows } = event
            && rows[0].settled
        {
            break rows;
        }
    };
    assert_eq!((rows[0].samples_kept, rows[0].attempts), (1, 1));
}
#[test]
fn ending_early_reports_the_same_transactional_figures_as_completion() {
    let h = Harness::setup(3, false);
    h.start();
    h.save(1);
    h.sample(2);
    h.act(CaptureCommand::End);
    let event = h.events.recv_timeout(GUARD).unwrap();
    let event = if matches!(event, EngineEvent::CaptureStateChanged { .. }) {
        h.events.recv_timeout(GUARD).unwrap()
    } else {
        event
    };
    assert_eq!(
        event,
        EngineEvent::SessionSummary {
            collection: 1,
            captured: 1,
            elapsed_ms: 6000,
            chain_captured: 1
        }
    );
    assert_eq!(h.next(), EngineEvent::SessionEnded);
    assert_eq!(h.sql("SELECT state FROM item WHERE id=2"), "pending");
    assert_eq!(
        h.sql("SELECT elapsed_ms FROM session ORDER BY id DESC LIMIT 1"),
        "6000"
    );
}
#[test]
fn a_disconnect_reopened_without_ending_offers_to_resume_the_review() {
    let h = Harness::new(false);
    h.start();
    h.choose(1);
    h.sample(1);
    h.engine.disconnect().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 1,
            count: 1,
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
    h.engine.shutdown().unwrap();
    assert_eq!(h.next(), EngineEvent::Shutdown);
    let path = h._dir.path().join("review.sqlite");
    let lock = h._dir.path().join("owner");
    let writer = spectro_store::Writer::open(&path, &lock).unwrap();
    let reader = writer.reader().unwrap();
    let session = reader.open_session(1).unwrap().unwrap();
    assert_eq!(session.status, spectro_catalog::SessionStatus::Interrupted);
    assert_eq!(reader.set_aside_list(1).unwrap()[0].samples_kept, 0);
}
#[cfg(feature = "test-controls")]
#[test]
fn an_uncertain_skip_quarantines_the_file_until_reopen() {
    let h = Harness::setup(2, false);
    h.start();
    h.engine
        .fail_next_save(spectro_store::Error::FileMovedDuringCommit)
        .unwrap();
    h.act(CaptureCommand::Skip { row: 1 });
    assert_eq!(
        h.next(),
        EngineEvent::SaveRefused {
            row: 1,
            cause: SaveCause::FileMoved,
            outcome: SaveOutcome::Unknown
        }
    );
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Save
        }
    );
    h.engine
        .create_collection(
            "Blocked".into(),
            vec![spectro_catalog::NewItem {
                code: "SYN-X".into(),
                name: None,
                alternate_code: None,
                alternate_name: None,
            }],
        )
        .unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CollectionRefused {
            reason: CollectionReason::NeedsReopen
        }
    );
    assert_eq!(h.sql("SELECT count(*) FROM collection"), "1");
    let n = number();
    h.engine.end_session(n).unwrap();
    assert_eq!(h.answer(n), Some(Rejection::NeedsReopen));
}

#[test]
fn leaving_all_other_rows_preserves_a_settled_review_rows_partial_set() {
    let h = Harness::setup(3, false);
    h.start();
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.sample(2);
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.act(CaptureCommand::ReviewNow);
    h.barrier();
    h.act(CaptureCommand::LeaveSetAside { row: 1 });
    h.barrier();
    h.choose(1);
    h.sample(1);
    h.act(CaptureCommand::LeaveAllSetAside);
    h.barrier();
    assert_eq!(h.sql("SELECT remembered_item_id FROM collection"), "1");
    assert_eq!(
        h.sql("SELECT state||':'||settled FROM item WHERE id=2"),
        "set_aside:1"
    );
    h.sample(1);
    h.sample(1);
    h.act(CaptureCommand::Save { row: 1 });
    assert!(matches!(h.next(), EngineEvent::RowSaved { row: 1, .. }));
}

#[test]
fn a_paused_session_can_go_straight_to_the_review_and_scan_there() {
    let h = Harness::setup(3, false);
    h.start();
    h.sample(1);
    h.act(CaptureCommand::Skip { row: 1 });
    h.barrier();
    h.act(CaptureCommand::Pause);
    h.clock.manual.advance(Duration::from_secs(600));
    h.act(CaptureCommand::ReviewNow);
    assert!(h.barrier().contains(&EngineEvent::CaptureStateChanged {
        place: Place::Review,
        current_row: None,
        paused: false
    }));
    h.choose(1);
    h.save(1);
    h.barrier();
    assert_eq!(h.sql("SELECT state FROM item WHERE id=1"), "captured");
    assert_eq!(
        h.sql("SELECT elapsed_ms<600000 FROM session ORDER BY id DESC LIMIT 1"),
        "1"
    );
}

#[test]
fn review_list_time_is_never_stored_as_capture_time() {
    for entry in ["opening", "exhausted", "now", "paused"] {
        let h = Harness::new(entry != "opening");
        h.start();
        match entry {
            "exhausted" => {
                h.save(2);
                h.barrier();
            }
            "now" | "paused" => {
                h.act(CaptureCommand::ReviewNow);
                h.barrier();
            }
            _ => {}
        }
        if entry == "paused" {
            h.act(CaptureCommand::Pause);
            h.clock.manual.advance(Duration::from_secs(30));
            h.act(CaptureCommand::Resume);
        }
        h.clock.manual.advance(Duration::from_secs(60));
        h.choose(1);
        h.save(1);
        h.barrier();
        let expected = if entry == "exhausted" { "9000" } else { "4500" };
        assert_eq!(
            h.sql("SELECT elapsed_ms FROM session ORDER BY id DESC LIMIT 1"),
            expected,
            "{entry}"
        );
        if entry != "opening" && entry != "exhausted" {
            h.clock.manual.advance(Duration::from_secs(60));
            h.act(CaptureCommand::End);
            h.barrier();
            assert_eq!(
                h.sql("SELECT elapsed_ms FROM session ORDER BY id DESC LIMIT 1"),
                expected,
                "{entry} after save"
            );
        }
    }
}

#[test]
fn unselected_review_preserves_the_queue_row_across_every_exit() {
    for exit in ["leave", "quit", "crash"] {
        let h = Harness::setup(5, false);
        h.start();
        h.act(CaptureCommand::Skip { row: 1 });
        h.barrier();
        h.sample(2);
        h.act(CaptureCommand::Skip { row: 2 });
        h.barrier();
        h.save(3);
        h.barrier();
        h.act(CaptureCommand::ReviewNow);
        assert!(h.barrier().contains(&EngineEvent::CaptureStateChanged {
            place: Place::Review,
            current_row: None,
            paused: false
        }));
        assert_eq!(h.sql("SELECT remembered_item_id FROM collection"), "4");
        match exit {
            "leave" => {
                h.act(CaptureCommand::LeaveReview);
                h.barrier();
            }
            "quit" => {
                h.engine.prepare_to_quit().unwrap();
                assert_eq!(h.next(), EngineEvent::ReadyToQuit);
            }
            _ => {
                h.engine.shutdown().unwrap();
                assert_eq!(h.next(), EngineEvent::Shutdown);
            }
        }
        if exit == "leave" {
            h.engine.prepare_to_quit().unwrap();
            assert_eq!(h.next(), EngineEvent::ReadyToQuit);
        }
        let path = h._dir.path().join("review.sqlite");
        let writer = spectro_store::Writer::open(&path, &h._dir.path().join("owner")).unwrap();
        let collection = writer.reader().unwrap().collection(1).unwrap();
        assert_eq!(
            spectro_catalog::opening_target(&collection.items, collection.remembered_item_id),
            spectro_catalog::QueueTarget::Row(4)
        );
    }
}

#[test]
fn review_selection_resumes_until_decided_or_review_ends() {
    for exit in ["crash", "leave", "settle", "save", "skip"] {
        let h = Harness::setup(2, false);
        h.start();
        h.act(CaptureCommand::Flag);
        h.barrier();
        h.sample(2);
        h.act(CaptureCommand::Flag);
        h.barrier();
        h.choose(1);
        match exit {
            "leave" => {
                h.act(CaptureCommand::LeaveReview);
                h.barrier();
            }
            "settle" => {
                h.act(CaptureCommand::LeaveSetAside { row: 1 });
                h.barrier();
            }
            "save" => {
                h.save(1);
                h.barrier();
            }
            "skip" => {
                h.act(CaptureCommand::Skip { row: 1 });
                h.barrier();
            }
            _ => {}
        }
        assert_eq!(
            h.sql("SELECT remembered_item_id FROM collection"),
            "1",
            "{exit}"
        );
        assert_eq!(
            h.sql("SELECT remembered_in_review FROM collection"),
            if exit == "crash" { "1" } else { "0" },
            "{exit}"
        );
        if exit == "crash" {
            h.engine.shutdown().unwrap();
            assert_eq!(h.next(), EngineEvent::Shutdown);
            let mut writer = spectro_store::Writer::open(
                &h._dir.path().join("review.sqlite"),
                &h._dir.path().join("owner"),
            )
            .unwrap();
            let reader = writer.reader().unwrap();
            let collection = reader.collection(1).unwrap();
            let session = writer
                .start_session(
                    1,
                    &spectro_store::device_snapshot(&spectro_device_sim::demo_state().identity),
                    "1970-01-01T00:00:00.000Z",
                )
                .unwrap();
            let capture =
                spectro_engine::capture::Capture::new(collection, session, Duration::ZERO).unwrap();
            assert_eq!((capture.place, capture.current), (Place::Review, Some(1)));
        }
    }
}

#[test]
fn flag_after_choosing_another_review_row_still_targets_the_last_saved_row() {
    let h = Harness::setup(3, false);
    h.start();
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.sample(2);
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.save(3);
    h.barrier();
    h.choose(1);
    h.save(1);
    h.barrier();
    h.choose(2);
    h.act(CaptureCommand::Flag);
    h.barrier();
    assert_eq!(
        h.sql("SELECT state||':'||settled FROM item WHERE id=1"),
        "set_aside:0"
    );
    assert_eq!(
        h.sql("SELECT state||':'||settled FROM item WHERE id=2"),
        "set_aside:0"
    );
    assert_eq!(h.sql("SELECT count(*) FROM attempt WHERE item_id=2"), "1");
}

#[test]
fn flagged_capture_is_absent_from_both_summary_counts() {
    let h = Harness::setup(2, false);
    h.start();
    h.save(1);
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.act(CaptureCommand::End);
    let events = h.barrier();
    assert!(events.iter().any(|event| matches!(
        event,
        EngineEvent::SessionSummary {
            captured: 0,
            chain_captured: 0,
            ..
        }
    )));
}

#[cfg(feature = "test-controls")]
#[test]
fn a_failed_leave_discards_the_current_rows_samples_and_cancels_its_scan() {
    for all in [false, true] {
        let h = Harness::setup(3, false);
        h.start();
        h.act(CaptureCommand::Flag);
        h.barrier();
        h.sample(2);
        h.act(CaptureCommand::Flag);
        h.barrier();
        h.act(CaptureCommand::ReviewNow);
        h.barrier();
        h.act(CaptureCommand::LeaveSetAside { row: 1 });
        h.barrier();
        h.choose(1);
        h.sample(1);
        h.act(CaptureCommand::Trigger { row: 1 });
        h.wait(spectro_device_sim::DEMO_SCAN_CYCLE);
        h.engine
            .fail_next_save(spectro_store::Error::VolumeFull)
            .unwrap();
        let hold = Hold::install(&h);
        h.act(if all {
            CaptureCommand::LeaveAllSetAside
        } else {
            CaptureCommand::LeaveSetAside { row: 2 }
        });
        drop(hold);
        let mut events = vec![];
        loop {
            let event = h.events.recv_timeout(GUARD).unwrap();
            let done = matches!(event, EngineEvent::Halted { .. });
            events.push(event);
            if done {
                break;
            }
        }
        assert!(
            events.contains(&EngineEvent::SamplesDiscarded {
                row: 1,
                count: 1,
                reason: DiscardReason::Halted
            }),
            "{events:?}"
        );
        h.cancels
            .recv_timeout(GUARD)
            .expect("failed leave must cancel the device scan");
        h.clock.manual.advance(spectro_device_sim::DEMO_SCAN_CYCLE);
        assert!(
            !h.barrier()
                .iter()
                .any(|e| matches!(e, EngineEvent::SampleAccepted { .. }))
        );
    }
}

#[cfg(feature = "test-controls")]
#[test]
fn sleep_during_another_rows_leave_discards_the_current_set() {
    let h = Harness::setup(3, false);
    h.start();
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.sample(2);
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.act(CaptureCommand::ReviewNow);
    h.barrier();
    h.choose(1);
    h.sample(1);
    let hold = Hold::install(&h);
    h.act(CaptureCommand::LeaveSetAside { row: 2 });
    h.engine.system_will_sleep().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::SamplesDiscarded {
            row: 1,
            count: 1,
            reason: DiscardReason::Sleep
        }
    );
    drop(hold);
    h.barrier();
    h.sample(1);
    h.sample(1);
    h.sample(1);
}

#[test]
fn flag_in_an_unselected_review_never_exposes_the_remembered_queue_row() {
    let h = Harness::setup(3, false);
    h.start();
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.save(2);
    h.barrier();
    h.act(CaptureCommand::ReviewNow);
    h.barrier();
    h.act(CaptureCommand::Flag);
    let events = h.barrier();
    assert!(events.contains(&EngineEvent::CaptureStateChanged {
        place: Place::Review,
        current_row: None,
        paused: false
    }));
    assert!(
        !events.iter().any(|e| matches!(
            e,
            EngineEvent::CaptureStateChanged {
                current_row: Some(_),
                ..
            }
        )),
        "{events:?}"
    );
    assert_eq!(h.sql("SELECT remembered_item_id FROM collection"), "3");
}

#[test]
fn deciding_another_review_row_keeps_the_row_last_selected_even_after_its_save() {
    let h = Harness::setup(3, false);
    h.start();
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.sample(2);
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.sample(3);
    h.act(CaptureCommand::Flag);
    h.barrier();
    h.choose(1);
    h.save(1);
    h.barrier();
    h.act(CaptureCommand::LeaveSetAside { row: 2 });
    h.barrier();
    assert_eq!(h.sql("SELECT remembered_item_id FROM collection"), "1");
    assert_eq!(h.sql("SELECT remembered_in_review FROM collection"), "0");
}

#[cfg(feature = "test-controls")]
#[test]
fn sleep_during_set_aside_keeps_the_samples_being_written() {
    let h = Harness::setup(3, false);
    h.start();
    h.sample(1);
    let hold = Hold::install(&h);
    h.act(CaptureCommand::Skip { row: 1 });
    h.engine.system_will_sleep().unwrap();
    // An answered command fences sleep while the writer is still held.
    let n = number();
    h.engine
        .command(n, CaptureCommand::Trigger { row: 1 })
        .unwrap();
    let mut events = vec![];
    loop {
        let event = h.events.recv_timeout(GUARD).unwrap();
        let done = matches!(event, EngineEvent::CommandAnswered { number, .. } if number == n);
        events.push(event);
        if done {
            break;
        }
    }
    assert!(
        !events
            .iter()
            .any(|e| matches!(e, EngineEvent::SamplesDiscarded { .. })),
        "{events:?}"
    );
    drop(hold);
    let events = h.barrier();
    assert!(
        !events
            .iter()
            .any(|e| matches!(e, EngineEvent::SamplesDiscarded { .. })),
        "{events:?}"
    );
    assert_eq!(h.sql("SELECT state FROM item WHERE id=1"), "set_aside");
    assert_eq!(h.sql("SELECT count(*) FROM sample"), "1");
}
