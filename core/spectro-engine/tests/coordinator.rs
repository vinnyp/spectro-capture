#![forbid(unsafe_code)]
use spectro_device::*;
use spectro_engine::coordinator::*;
use std::sync::{
    Arc, Condvar, Mutex,
    atomic::{AtomicBool, Ordering},
    mpsc,
};
use std::time::Duration;

const GUARD: Duration = Duration::from_secs(3);
struct Events(mpsc::Sender<EngineEvent>);
impl EngineSink for Events {
    fn on_event(&self, event: EngineEvent) {
        let _ = self.0.send(event);
    }
}
#[derive(Default)]
struct Fake {
    sink: Mutex<Option<Arc<dyn EventSink>>>,
    calls: Mutex<Vec<(ConnectionId, OperationId, &'static str)>>,
    entered: Condvar,
    threads: Mutex<Vec<std::thread::ThreadId>>,
    targets: Mutex<Vec<DeviceId>>,
    cancel_error: Mutex<Option<DeviceError>>,
    disconnect_error: Mutex<Option<DeviceError>>,
    panic_measure: AtomicBool,
    blocked: Mutex<bool>,
    block_disconnect: AtomicBool,
    release: Condvar,
}
impl Fake {
    fn call(&self, c: ConnectionId, o: OperationId, name: &'static str) -> Result<(), DeviceError> {
        // Decide before announcing the call: a test that sees it and then turns blocking on
        // means the next call, and on a slow machine this one would block instead.
        let blocks = *self.blocked.lock().unwrap()
            && (name != "disconnect" || self.block_disconnect.load(Ordering::Acquire));
        let mut calls = self.calls.lock().unwrap();
        self.threads
            .lock()
            .unwrap()
            .push(std::thread::current().id());
        calls.push((c, o, name));
        drop(calls);
        self.entered.notify_all();
        let mut blocked = self.blocked.lock().unwrap();
        while blocks && *blocked {
            blocked = self.release.wait(blocked).unwrap();
        }
        Ok(())
    }
    fn wait_call(&self, name: &str) -> (ConnectionId, OperationId) {
        let mut calls = self.calls.lock().unwrap();
        loop {
            if let Some((c, o, _)) = calls.iter().rev().find(|(_, _, n)| *n == name) {
                return (*c, *o);
            }
            let (next, timeout) = self.entered.wait_timeout(calls, GUARD).unwrap();
            calls = next;
            assert!(!timeout.timed_out(), "device call did not arrive: {name}");
        }
    }
    fn wait_connects(&self, count: usize) {
        let mut calls = self.calls.lock().unwrap();
        while calls.iter().filter(|(_, _, n)| *n == "connect").count() < count {
            let (next, timeout) = self.entered.wait_timeout(calls, GUARD).unwrap();
            calls = next;
            assert!(!timeout.timed_out(), "fresh connect worker did not run");
        }
    }
    fn emit(&self, c: ConnectionId, o: Option<OperationId>, kind: EventKind) {
        self.sink
            .lock()
            .unwrap()
            .as_ref()
            .unwrap()
            .on_event(DeviceEvent {
                connection_id: c,
                operation_id: o,
                kind,
            });
    }
    fn unblock(&self) {
        *self.blocked.lock().unwrap() = false;
        self.release.notify_all();
    }
}
impl SpectroDevice for Fake {
    fn discover(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.call(c, o, "discover")
    }
    fn stop_discovery(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.call(c, o, "stop")
    }
    fn connect(
        &self,
        c: ConnectionId,
        o: OperationId,
        device: DeviceId,
    ) -> Result<(), DeviceError> {
        self.targets.lock().unwrap().push(device);
        self.call(c, o, "connect")
    }
    fn disconnect(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.call(c, o, "disconnect")?;
        self.disconnect_error.lock().unwrap().map_or(Ok(()), Err)
    }
    fn read_state(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.call(c, o, "state")
    }
    fn measure(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        assert!(
            !self.panic_measure.load(Ordering::Acquire),
            "test device panicked"
        );
        self.call(c, o, "measure")
    }
    fn cancel(&self, c: ConnectionId, o: OperationId) -> Result<(), DeviceError> {
        self.call(c, o, "cancel")?;
        match *self.cancel_error.lock().unwrap() {
            Some(error) => Err(error),
            None => Ok(()),
        }
    }
}
struct Harness {
    engine: Engine,
    fake: Arc<Fake>,
    clock: Arc<ManualClock>,
    events: mpsc::Receiver<EngineEvent>,
    _directory: tempfile::TempDir,
}
impl Harness {
    fn new() -> Self {
        let fake = Arc::new(Fake::default());
        let clock = Arc::new(ManualClock::default());
        let (tx, events) = mpsc::channel();
        let f = fake.clone();
        let engine = Engine::new(clock.clone(), Arc::new(Events(tx)), move |sink| {
            *f.sink.lock().unwrap() = Some(sink);
            f
        });
        let directory = tempfile::tempdir().unwrap();
        engine
            .create_file(
                directory
                    .path()
                    .join("test.sqlite")
                    .to_string_lossy()
                    .into_owned(),
                directory
                    .path()
                    .join("owner")
                    .to_string_lossy()
                    .into_owned(),
            )
            .unwrap();
        assert!(matches!(
            events.recv_timeout(GUARD).unwrap(),
            EngineEvent::FileReady { .. }
        ));
        engine
            .create_collection(
                "test".into(),
                (0..24)
                    .map(|i| spectro_catalog::NewItem {
                        code: format!("S{i}"),
                        name: None,
                        alternate_code: None,
                        alternate_name: None,
                    })
                    .collect(),
            )
            .unwrap();
        assert!(matches!(
            events.recv_timeout(GUARD).unwrap(),
            EngineEvent::CollectionCreated { id: 1 }
        ));
        Self {
            engine,
            fake,
            clock,
            events,
            _directory: directory,
        }
    }
    fn next(&self) -> EngineEvent {
        loop {
            let event = self
                .events
                .recv_timeout(GUARD)
                .expect("coordinator/event delivery hung");
            match event {
                EngineEvent::CommandAnswered { .. }
                | EngineEvent::CaptureStateChanged { .. }
                | EngineEvent::ReviewListChanged { .. }
                | EngineEvent::SessionSummary { .. }
                | EngineEvent::PreflightReport { .. }
                | EngineEvent::CaptureStarted { .. }
                | EngineEvent::SampleAccepted { .. }
                | EngineEvent::SamplesDiscarded { .. }
                | EngineEvent::SavingRow { .. } => continue,
                EngineEvent::CaptureRefused { .. } => continue,
                other => return other,
            }
        }
    }
    fn connect(&self) -> ConnectionId {
        self.engine
            .connect(DeviceId("a".into()), Initiator::User)
            .unwrap();
        let EngineEvent::Connecting { connection, .. } = self.next() else {
            panic!("connecting")
        };
        let mut calls = self.fake.calls.lock().unwrap();
        let o = loop {
            if let Some((_, o, _)) = calls
                .iter()
                .find(|(c, _, name)| *c == connection && *name == "connect")
            {
                break *o;
            }
            let (next, timeout) = self.fake.entered.wait_timeout(calls, GUARD).unwrap();
            calls = next;
            assert!(!timeout.timed_out(), "requested connection did not run");
        };
        drop(calls);
        let c = connection;
        self.fake.emit(
            c,
            Some(o),
            EventKind::Connected(spectro_device_sim::demo_state()),
        );
        assert!(matches!(self.next(), EngineEvent::Connected { .. }));
        connection
    }
    fn start(&self) -> Result<(), EngineError> {
        self.engine.start_capture(
            1,
            spectro_engine::preflight::ShellFacts {
                free_bytes: Some(2_000_000_000),
                output_muted: Some(false),
            },
        )
    }
    fn scan(&self) -> (ConnectionId, OperationId) {
        let c = self.connect();
        self.start().unwrap();
        assert!(matches!(self.next(), EngineEvent::SessionStarted { .. }));
        self.engine.trigger(1, number()).unwrap();
        let EngineEvent::TriggerAccepted { operation, .. } = self.next() else {
            panic!("accepted")
        };
        assert_eq!(self.fake.wait_call("measure"), (c, operation));
        (c, operation)
    }
}
impl Drop for Harness {
    fn drop(&mut self) {
        let _ = self.engine.shutdown();
        self.fake.unblock();
    }
}
#[test]
fn silent_measurement_rejects_trigger_without_queueing() {
    let h = Harness::new();
    h.scan();
    for _ in 0..5 {
        h.engine.trigger(1, number()).unwrap();
        assert_eq!(
            h.next(),
            EngineEvent::TriggerRejected {
                reason: Rejection::ScanInFlight
            }
        );
    }
    assert_eq!(
        h.fake
            .calls
            .lock()
            .unwrap()
            .iter()
            .filter(|(_, _, n)| *n == "measure")
            .count(),
        1
    );
}
#[test]
fn user_connect_takes_over_background_at_deadline() {
    let h = Harness::new();
    h.engine
        .connect(DeviceId("background".into()), Initiator::Background)
        .unwrap();
    let EngineEvent::Connecting {
        connection: old, ..
    } = h.next()
    else {
        panic!()
    };
    h.fake.wait_call("connect");
    *h.fake.blocked.lock().unwrap() = true;
    h.engine
        .connect(DeviceId("user".into()), Initiator::User)
        .unwrap();
    assert!(matches!(h.next(), EngineEvent::ConnectSuperseded { .. }));
    h.clock
        .advance(CONNECT_TAKEOVER_DEADLINE - Duration::from_nanos(1));
    h.engine.trigger(1, number()).unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerRejected { .. }));
    h.clock.advance(Duration::from_nanos(1));
    let EngineEvent::Connecting {
        connection: new, ..
    } = h.next()
    else {
        panic!()
    };
    assert_ne!(old, new);
    h.fake.wait_connects(2);
    assert_eq!(
        h.fake.targets.lock().unwrap().last(),
        Some(&DeviceId("user".into()))
    );
}
#[test]
fn disconnect_halts_silent_session_and_drops_operation() {
    let h = Harness::new();
    h.scan();
    h.engine.disconnect().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Disconnected
        }
    );
    assert!(matches!(h.next(), EngineEvent::Disconnected));
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SessionHalted
        }
    );
}
#[test]
fn liveness_halts_exactly_at_limit() {
    let h = Harness::new();
    h.scan();
    h.clock.advance(LIVENESS_TIMEOUT - Duration::from_nanos(1));
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::ScanInFlight
        }
    );
    h.clock.advance(Duration::from_nanos(1));
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::DeviceNotResponding
        }
    );
}
#[test]
fn old_result_changes_nothing() {
    let h = Harness::new();
    let (c, o) = h.scan();
    h.engine.end_session(number()).unwrap();
    assert_eq!(h.next(), EngineEvent::SessionEnded);
    h.fake.emit(
        c,
        Some(o),
        EventKind::Measured(Measurement {
            identity: spectro_device_sim::demo_state().identity,
            modes: vec![ModeReading {
                condition: ScanMode::M0,
                spectrum: Some(Spectrum::new(400.0, 10.0, vec![0.2, 0.3, 0.4]).unwrap()),
                color: None,
            }],
            raw_payload: None,
        }),
    );
    assert_eq!(
        h.next(),
        EngineEvent::StaleResult {
            connection: c,
            operation: Some(o)
        }
    );
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::NoSession
        }
    );
}

#[test]
fn blocked_measure_call_still_rejects_disconnects_and_shuts_down_twice() {
    let h = Harness::new();
    h.connect();
    h.start().unwrap();
    h.next();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine.trigger(1, number()).unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerAccepted { .. }));
    h.fake.wait_call("measure");
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::ScanInFlight
        }
    );
    h.engine.disconnect().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Disconnected
        }
    );
    h.next();
    h.engine.shutdown().unwrap();
    assert_eq!(h.next(), EngineEvent::Shutdown);
    h.engine.shutdown().unwrap();
    assert_eq!(h.engine.trigger(1, number()), Err(EngineError::Shutdown));
}
#[test]
fn blocked_connect_takes_over_and_second_user_selects_latest_target() {
    let h = Harness::new();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine
        .connect(DeviceId("background".into()), Initiator::Background)
        .unwrap();
    h.next();
    h.fake.wait_call("connect");
    h.engine
        .connect(DeviceId("first".into()), Initiator::User)
        .unwrap();
    h.next();
    h.engine
        .connect(DeviceId("second".into()), Initiator::User)
        .unwrap();
    assert!(matches!(h.next(), EngineEvent::ConnectSuperseded { .. }));
    h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
    assert!(matches!(h.next(), EngineEvent::Connecting { .. }));
    h.fake.wait_connects(2);
    assert_eq!(
        h.fake.targets.lock().unwrap().last(),
        Some(&DeviceId("second".into()))
    );
    h.engine.shutdown().unwrap();
    assert_eq!(h.next(), EngineEvent::Shutdown);
    h.engine.shutdown().unwrap();
}
#[test]
fn repeated_hanging_calls_are_bounded() {
    let h = Harness::new();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    h.next();
    h.fake.wait_call("connect");
    for _ in 1..MAX_DEVICE_CALL_THREADS {
        h.engine
            .connect(DeviceId("a".into()), Initiator::User)
            .unwrap();
        assert!(matches!(h.next(), EngineEvent::ConnectSuperseded { .. }));
        h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
        assert!(matches!(h.next(), EngineEvent::Connecting { .. }));
    }
    h.engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    h.next();
    h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
    assert_eq!(
        h.next(),
        EngineEvent::ConnectionFailed {
            error: ConnectionFailure::DeviceCallLimit
        }
    );
}
#[test]
fn session_binding_survives_halt_and_end_releases_it_ids_increase() {
    let h = Harness::new();
    let (c, o) = h.scan();
    h.engine.disconnect().unwrap();
    h.next();
    h.next();
    h.engine
        .connect(DeviceId("different".into()), Initiator::User)
        .unwrap();
    let EngineEvent::Connecting {
        connection: probe,
        operation: probe_op,
    } = h.next()
    else {
        panic!()
    };
    let mut wrong = spectro_device_sim::demo_state();
    wrong.identity.serial = Some("OTHER".into());
    h.fake
        .emit(probe, Some(probe_op), EventKind::Connected(wrong));
    assert_eq!(
        h.next(),
        EngineEvent::ConnectionFailed {
            error: ConnectionFailure::SessionDeviceMismatch
        }
    );
    h.engine.end_session(number()).unwrap();
    h.next();
    h.engine
        .connect(DeviceId("different".into()), Initiator::User)
        .unwrap();
    let EngineEvent::Connecting {
        connection,
        operation,
    } = h.next()
    else {
        panic!()
    };
    assert!(connection.0 > o.0);
    assert!(operation.0 > connection.0);
    h.fake.emit(c, None, EventKind::Disconnected);
    assert!(matches!(h.next(), EngineEvent::StaleResult { .. }));
}
#[test]
fn ordered_events_are_not_dropped_and_stale_deadlines_do_not_halt_new_scan() {
    let h = Harness::new();
    let (c, o) = h.scan();
    h.engine.end_session(number()).unwrap();
    assert_eq!(h.next(), EngineEvent::SessionEnded);
    h.start().unwrap();
    h.next();
    h.engine.trigger(1, number()).unwrap();
    let EngineEvent::TriggerAccepted { operation: new, .. } = h.next() else {
        panic!()
    };
    assert!(new.0 > o.0);
    h.fake
        .emit(c, Some(o), EventKind::Failed(DeviceError::LowBattery));
    assert!(matches!(h.next(), EngineEvent::StaleResult { .. }));
    for _ in 0..100 {
        h.engine.trigger(1, number()).unwrap();
    }
    for _ in 0..100 {
        assert_eq!(
            h.next(),
            EngineEvent::TriggerRejected {
                reason: Rejection::ScanInFlight
            }
        );
    }
}

#[test]
fn coordinator_panic_is_reported_and_commands_fail_closed() {
    struct BrokenClock;
    impl Clock for BrokenClock {
        fn schedule(&self, _: Duration, _: Scheduled) {
            panic!("test clock failed");
        }
    }
    let (tx, rx) = mpsc::channel();
    let fake = Arc::new(Fake::default());
    let f = fake.clone();
    let engine = Engine::new(Arc::new(BrokenClock), Arc::new(Events(tx)), move |sink| {
        *f.sink.lock().unwrap() = Some(sink);
        f
    });
    engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    rx.recv_timeout(GUARD).unwrap();
    let (c, o) = fake.wait_call("connect");
    fake.emit(
        c,
        Some(o),
        EventKind::Connected(spectro_device_sim::demo_state()),
    );
    rx.recv_timeout(GUARD).unwrap();
    let directory = tempfile::tempdir().unwrap();
    engine
        .create_file(
            directory
                .path()
                .join("test.sqlite")
                .to_string_lossy()
                .into_owned(),
            directory
                .path()
                .join("owner")
                .to_string_lossy()
                .into_owned(),
        )
        .unwrap();
    assert!(matches!(
        rx.recv_timeout(GUARD).unwrap(),
        EngineEvent::FileReady { .. }
    ));
    engine
        .create_collection(
            "test".into(),
            vec![spectro_catalog::NewItem {
                code: "A".into(),
                name: None,
                alternate_code: None,
                alternate_name: None,
            }],
        )
        .unwrap();
    assert!(matches!(
        rx.recv_timeout(GUARD).unwrap(),
        EngineEvent::CollectionCreated { .. }
    ));
    engine
        .start_capture(
            1,
            spectro_engine::preflight::ShellFacts {
                free_bytes: Some(2_000_000_000),
                output_muted: None,
            },
        )
        .unwrap();
    assert!(matches!(
        rx.recv_timeout(GUARD).unwrap(),
        EngineEvent::PreflightReport { .. }
    ));
    assert!(matches!(
        rx.recv_timeout(GUARD).unwrap(),
        EngineEvent::CaptureStarted { .. }
    ));
    rx.recv_timeout(GUARD).unwrap();
    engine.trigger(1, number()).unwrap();
    let event = loop {
        let e = rx.recv_timeout(GUARD).unwrap();
        if !matches!(
            e,
            EngineEvent::CaptureStateChanged { .. } | EngineEvent::ReviewListChanged { .. }
        ) {
            break e;
        }
    };
    assert_eq!(event, EngineEvent::Fatal);
    assert_eq!(engine.trigger(1, number()), Err(EngineError::Fatal));
    assert_eq!(engine.shutdown(), Err(EngineError::Fatal));
}

#[test]
fn failed_cancellation_waits_for_takeover_deadline() {
    let h = Harness::new();
    *h.fake.cancel_error.lock().unwrap() = Some(DeviceError::UnrecognizedDeviceError);
    h.engine
        .connect(DeviceId("background".into()), Initiator::Background)
        .unwrap();
    h.next();
    h.fake.wait_call("connect");
    h.engine
        .connect(DeviceId("user".into()), Initiator::User)
        .unwrap();
    h.next();
    assert!(matches!(h.next(), EngineEvent::StaleResult { .. }));
    h.engine.trigger(1, number()).unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerRejected { .. }));
    h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
    assert!(matches!(h.next(), EngineEvent::Connecting { .. }));
}
#[test]
fn reconnect_cannot_substitute_a_different_identity_for_bound_session() {
    let h = Harness::new();
    h.scan();
    h.engine.disconnect().unwrap();
    h.next();
    h.next();
    h.engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    let EngineEvent::Connecting {
        connection,
        operation,
    } = h.next()
    else {
        panic!()
    };
    let mut state = spectro_device_sim::demo_state();
    state.identity.serial = Some("SYNTHETIC-DIFFERENT".into());
    h.fake
        .emit(connection, Some(operation), EventKind::Connected(state));
    assert_eq!(
        h.next(),
        EngineEvent::ConnectionFailed {
            error: ConnectionFailure::SessionDeviceMismatch
        }
    );
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SessionHalted
        }
    );
}
#[test]
fn unsolicited_disconnect_halts_and_old_disconnect_is_stale() {
    let h = Harness::new();
    let (c, _) = h.scan();
    h.fake
        .emit(ConnectionId(c.0 + 100), None, EventKind::Disconnected);
    assert!(matches!(h.next(), EngineEvent::StaleResult { .. }));
    h.fake.emit(c, None, EventKind::Disconnected);
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::Disconnected
        }
    );
    assert_eq!(h.next(), EngineEvent::Disconnected);
}

#[test]
fn rust_device_call_panic_is_fatal_rather_than_a_silent_worker_exit() {
    let h = Harness::new();
    h.connect();
    h.start().unwrap();
    h.next();
    h.fake.panic_measure.store(true, Ordering::Release);
    h.engine.trigger(1, number()).unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerAccepted { .. }));
    assert_eq!(h.next(), EngineEvent::Fatal);
    assert_eq!(h.engine.trigger(1, number()), Err(EngineError::Fatal));
}

#[test]
fn liveness_cancels_the_silent_operation_without_waiting() {
    let h = Harness::new();
    let (c, o) = h.scan();
    *h.fake.blocked.lock().unwrap() = true;
    h.clock.advance(LIVENESS_TIMEOUT);
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::DeviceNotResponding
        }
    );
    assert_eq!(h.fake.wait_call("cancel"), (c, o));
    h.engine.shutdown().unwrap();
    assert_eq!(h.next(), EngineEvent::Shutdown);
}

#[test]
fn shutdown_releases_the_connected_device_without_waiting() {
    let h = Harness::new();
    let c = h.connect();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine.shutdown().unwrap();
    assert_eq!(h.next(), EngineEvent::Shutdown);
    assert_eq!(h.fake.wait_call("disconnect").0, c);
}

#[test]
fn reconnect_waits_for_disconnect_call_to_return() {
    let h = Harness::new();
    h.fake.block_disconnect.store(true, Ordering::Release);
    h.connect();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine.disconnect().unwrap();
    assert_eq!(h.next(), EngineEvent::Disconnected);
    h.fake.wait_call("disconnect");
    h.engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::NoSession
        }
    );
    assert_eq!(
        h.fake
            .calls
            .lock()
            .unwrap()
            .iter()
            .filter(|(_, _, n)| *n == "connect")
            .count(),
        1
    );
    h.fake.unblock();
    assert!(matches!(h.next(), EngineEvent::Connecting { .. }));
    h.fake.wait_connects(2);
    assert_eq!(
        h.fake
            .calls
            .lock()
            .unwrap()
            .iter()
            .map(|(_, _, n)| *n)
            .collect::<Vec<_>>(),
        ["connect", "disconnect", "connect"]
    );
}

#[test]
fn bound_session_reconnects_over_another_handle_and_firmware() {
    let h = Harness::new();
    h.scan();
    h.engine.disconnect().unwrap();
    h.next();
    h.next();
    h.engine
        .connect(DeviceId("usb-handle".into()), Initiator::User)
        .unwrap();
    let EngineEvent::Connecting {
        connection,
        operation,
    } = h.next()
    else {
        panic!("identity must be checked after connecting")
    };
    let mut state = spectro_device_sim::demo_state();
    state.identity.firmware = Some("updated".into());
    h.fake
        .emit(connection, Some(operation), EventKind::Connected(state));
    assert!(matches!(h.next(), EngineEvent::Connected { .. }));
}

#[test]
fn wrong_identity_is_released_before_retry() {
    let h = Harness::new();
    h.scan();
    h.engine.disconnect().unwrap();
    h.next();
    h.next();
    h.fake.wait_call("disconnect");
    h.engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    let EngineEvent::Connecting {
        connection,
        operation,
    } = h.next()
    else {
        panic!()
    };
    let mut state = spectro_device_sim::demo_state();
    state.identity.serial = None;
    h.fake
        .emit(connection, Some(operation), EventKind::Connected(state));
    assert!(matches!(h.next(), EngineEvent::ConnectionFailed { .. }));
    // Waiting for a second disconnect proves the rejected probe was released.
    let mut calls = h.fake.calls.lock().unwrap();
    while calls.iter().filter(|(_, _, n)| *n == "disconnect").count() < 2 {
        let (next, timeout) = h.fake.entered.wait_timeout(calls, GUARD).unwrap();
        calls = next;
        assert!(!timeout.timed_out(), "wrong device was retained");
    }
    drop(calls);
    h.engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    let EngineEvent::Connecting {
        connection,
        operation,
    } = h.next()
    else {
        panic!()
    };
    h.fake.emit(
        connection,
        Some(operation),
        EventKind::Connected(spectro_device_sim::demo_state()),
    );
    assert!(matches!(h.next(), EngineEvent::Connected { .. }));
}

#[test]
fn demo_disconnect_immediate_reconnect_always_connects() {
    let clock = Arc::new(ManualClock::default());
    let (tx, events) = mpsc::channel();
    let device_clock = clock.clone();
    let engine = Engine::new(clock.clone(), Arc::new(Events(tx)), move |sink| {
        Arc::new(spectro_device_sim::DemoDevice::new(sink, device_clock))
    });
    for _ in 0..100 {
        engine
            .connect(DeviceId("demo".into()), Initiator::User)
            .unwrap();
        assert!(matches!(
            events.recv_timeout(GUARD).unwrap(),
            EngineEvent::Connecting { .. }
        ));
        // Pump scheduled device delivery; the wall-clock bound only guards a broken test.
        let limit = std::time::Instant::now() + GUARD;
        loop {
            clock.advance(Duration::ZERO);
            if let Ok(event) = events.try_recv() {
                match event {
                    EngineEvent::Connected { .. } => break,
                    EngineEvent::StaleResult { .. } => {}
                    other => panic!("unexpected reconnect result: {other:?}"),
                }
            }
            assert!(std::time::Instant::now() < limit);
            std::thread::yield_now();
        }
        engine.disconnect().unwrap();
        assert_eq!(
            events.recv_timeout(GUARD).unwrap(),
            EngineEvent::Disconnected
        );
    }
}

#[test]
fn shutdown_cleanup_runs_after_an_outstanding_call_returns() {
    let h = Harness::new();
    let c = h.connect();
    h.start().unwrap();
    h.next();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine.trigger(1, number()).unwrap();
    h.next();
    h.fake.wait_call("measure");
    h.engine.shutdown().unwrap();
    assert_eq!(h.next(), EngineEvent::Shutdown);
    h.fake.unblock();
    assert_eq!(h.fake.wait_call("disconnect").0, c);
}

#[test]
fn disconnect_drops_pending_takeover_but_releases_old_device() {
    let h = Harness::new();
    *h.fake.cancel_error.lock().unwrap() = Some(DeviceError::Busy);
    h.engine
        .connect(DeviceId("old".into()), Initiator::Background)
        .unwrap();
    h.next();
    h.fake.wait_call("connect");
    h.engine
        .connect(DeviceId("new".into()), Initiator::User)
        .unwrap();
    h.next();
    assert!(matches!(h.next(), EngineEvent::StaleResult { .. }));
    h.engine.disconnect().unwrap();
    assert_eq!(h.next(), EngineEvent::Disconnected);
    h.fake.wait_call("disconnect");
    h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::NoSession
        }
    );
    assert_eq!(h.fake.targets.lock().unwrap().len(), 1);
}

#[test]
fn takeover_deadline_serializes_cleanup_before_connect_on_successor() {
    let h = Harness::new();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine
        .connect(DeviceId("old".into()), Initiator::Background)
        .unwrap();
    h.next();
    h.fake.wait_call("connect");
    h.engine
        .connect(DeviceId("new".into()), Initiator::User)
        .unwrap();
    h.next();
    h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
    assert!(matches!(h.next(), EngineEvent::Connecting { .. }));
    h.fake.wait_connects(2);
    let calls = h.fake.calls.lock().unwrap();
    assert_eq!(
        calls.iter().map(|(_, _, n)| *n).collect::<Vec<_>>(),
        ["connect", "disconnect", "connect"]
    );
    drop(calls);
    let threads = h.fake.threads.lock().unwrap();
    assert_eq!(threads[1], threads[2]);
    assert_ne!(threads[0], threads[1]);
}

#[test]
fn identity_comparison_excludes_firmware_but_requires_kind_model_and_known_serial() {
    let original = spectro_device_sim::demo_state().identity;
    let mut other = original.clone();
    other.firmware = None;
    assert!(original.same_device(&other));
    other.kind = DeviceKind::Live;
    assert!(!original.same_device(&other));
    other = original.clone();
    other.model.push('2');
    assert!(!original.same_device(&other));
    other = original.clone();
    other.serial = Some("other".into());
    assert!(!original.same_device(&other));
    other.serial = None;
    assert!(!original.same_device(&other));
    assert!(!other.same_device(&other));
}

#[test]
fn measurement_identity_allows_firmware_change_but_never_unknown_serial() {
    for known in [true, false] {
        let h = Harness::new();
        let (c, o) = h.scan();
        let mut state = spectro_device_sim::demo_state();
        state.identity.firmware = Some("updated".into());
        if !known {
            state.identity.serial = None;
        }
        h.fake.emit(
            c,
            Some(o),
            EventKind::Measured(spectro_device_sim::synthetic_result(&state, 0)),
        );
        if known {
            assert!(matches!(h.next(), EngineEvent::Measurement { .. }));
        } else {
            assert_eq!(
                h.next(),
                EngineEvent::Halted {
                    cause: HaltCause::Device(DeviceError::UnrecognizedDeviceError)
                }
            );
        }
    }
}

fn measured(h: &Harness, c: ConnectionId, o: OperationId) {
    h.fake.emit(
        c,
        Some(o),
        EventKind::Measured(spectro_device_sim::synthetic_result(
            &spectro_device_sim::demo_state(),
            0,
        )),
    );
}
#[test]
fn ended_sessions_result_cannot_consume_later_scan() {
    let h = Harness::new();
    let (c, old) = h.scan();
    h.engine.end_session(number()).unwrap();
    assert_eq!(h.next(), EngineEvent::SessionEnded);
    assert_eq!(h.fake.wait_call("cancel"), (c, old));
    h.start().unwrap();
    h.next();
    h.engine.trigger(1, number()).unwrap();
    let EngineEvent::TriggerAccepted { operation, .. } = h.next() else {
        panic!()
    };
    measured(&h, c, old);
    assert_eq!(
        h.next(),
        EngineEvent::StaleResult {
            connection: c,
            operation: Some(old)
        }
    );
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::ScanInFlight
        }
    );
    measured(&h, c, operation);
    assert!(matches!(h.next(), EngineEvent::Measurement { operation: o, .. } if o == operation));
}
#[test]
fn late_measurements_after_halt_and_disconnect_are_stale() {
    for disconnect in [false, true] {
        let h = Harness::new();
        let (c, o) = h.scan();
        if disconnect {
            h.engine.disconnect().unwrap();
        } else {
            h.clock.advance(LIVENESS_TIMEOUT);
        }
        assert!(matches!(h.next(), EngineEvent::Halted { .. }));
        if disconnect {
            assert_eq!(h.next(), EngineEvent::Disconnected);
        }
        measured(&h, c, o);
        assert_eq!(
            h.next(),
            EngineEvent::StaleResult {
                connection: c,
                operation: Some(o)
            }
        );
        h.engine.trigger(1, number()).unwrap();
        assert_eq!(
            h.next(),
            EngineEvent::TriggerRejected {
                reason: Rejection::SessionHalted
            }
        );
    }
}
#[test]
fn earlier_scan_deadline_does_not_halt_later_scan() {
    let h = Harness::new();
    let (c, old) = h.scan();
    h.clock.advance(Duration::from_secs(1));
    measured(&h, c, old);
    h.next();
    h.engine.trigger(1, number()).unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerAccepted { .. }));
    h.clock.advance(LIVENESS_TIMEOUT - Duration::from_secs(1));
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::ScanInFlight
        }
    );
    h.clock.advance(Duration::from_secs(1));
    assert_eq!(
        h.next(),
        EngineEvent::Halted {
            cause: HaltCause::DeviceNotResponding
        }
    );
}
#[test]
fn user_disconnect_escapes_hung_measurement_at_deadline() {
    let h = Harness::new();
    h.connect();
    h.start().unwrap();
    h.next();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine.trigger(1, number()).unwrap();
    h.next();
    h.fake.wait_call("measure");
    h.engine.disconnect().unwrap();
    h.next();
    assert_eq!(h.next(), EngineEvent::Disconnected);
    h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
    h.fake.wait_call("disconnect");
}
#[test]
fn unknown_serial_rejects_session_start() {
    let h = Harness::new();
    h.engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    h.next();
    let (c, o) = h.fake.wait_call("connect");
    let mut state = spectro_device_sim::demo_state();
    state.identity.serial = None;
    h.fake.emit(c, Some(o), EventKind::Connected(state));
    h.next();
    h.start().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CommandRejected {
            reason: Rejection::SerialUnknown
        }
    );
}
#[test]
fn stale_connected_releases_foreign_connection() {
    let h = Harness::new();
    let c = h.connect();
    let old = ConnectionId(c.0 + 100);
    h.fake.emit(
        old,
        Some(OperationId(999)),
        EventKind::Connected(spectro_device_sim::demo_state()),
    );
    assert!(matches!(h.next(), EngineEvent::StaleResult { .. }));
    assert_eq!(h.fake.wait_call("disconnect").0, old);
    h.start().unwrap();
    assert!(matches!(h.next(), EngineEvent::SessionStarted { .. }));
}
#[test]
fn panicking_listener_gets_one_guarded_fatal_attempt() {
    struct Sink(mpsc::Sender<EngineEvent>);
    impl EngineSink for Sink {
        fn on_event(&self, e: EngineEvent) {
            if e == EngineEvent::Fatal {
                self.0.send(e).unwrap();
            } else {
                panic!("listener failed")
            }
        }
    }
    let (tx, rx) = mpsc::channel();
    let engine = Engine::new(Arc::new(ManualClock::default()), Arc::new(Sink(tx)), |_| {
        Arc::new(Fake::default())
    });
    engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    assert_eq!(rx.recv_timeout(GUARD).unwrap(), EngineEvent::Fatal);
}
#[test]
fn named_command_rejections_and_connect_error() {
    let h = Harness::new();
    h.connect();
    h.engine
        .connect(DeviceId("b".into()), Initiator::User)
        .unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CommandRejected {
            reason: Rejection::ExplicitSwitchRequired
        }
    );
    h.start().unwrap();
    h.next();
    h.start().unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CommandRejected {
            reason: Rejection::SessionAlreadyStarted
        }
    );
    let h = Harness::new();
    h.engine
        .connect(DeviceId("a".into()), Initiator::Background)
        .unwrap();
    let EngineEvent::Connecting {
        connection,
        operation,
    } = h.next()
    else {
        panic!()
    };
    h.engine
        .connect(DeviceId("b".into()), Initiator::Background)
        .unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::CommandRejected {
            reason: Rejection::ConnectionInProgress
        }
    );
    h.fake.emit(
        connection,
        Some(operation),
        EventKind::Failed(DeviceError::DeviceHeld),
    );
    assert_eq!(
        h.next(),
        EngineEvent::ConnectionFailed {
            error: ConnectionFailure::Device(DeviceError::DeviceHeld)
        }
    );
}

#[test]
fn release_errors_are_named_except_already_released() {
    for error in [
        DeviceError::Busy,
        DeviceError::StaleConnection,
        DeviceError::NotConnected,
    ] {
        let h = Harness::new();
        h.connect();
        *h.fake.disconnect_error.lock().unwrap() = Some(error);
        h.engine.disconnect().unwrap();
        assert_eq!(h.next(), EngineEvent::Disconnected);
        h.fake.wait_call("disconnect");
        if error == DeviceError::Busy {
            assert_eq!(
                h.next(),
                EngineEvent::ReleaseFailed {
                    error: DeviceError::Busy
                }
            );
        }
        h.engine.trigger(1, number()).unwrap();
        assert_eq!(
            h.next(),
            EngineEvent::TriggerRejected {
                reason: Rejection::NoSession
            }
        );
    }
}

#[test]
fn old_takeover_timer_cannot_start_new_pending_connect_early() {
    let h = Harness::new();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine
        .connect(DeviceId("old".into()), Initiator::Background)
        .unwrap();
    h.next();
    h.fake.wait_call("connect");
    h.engine
        .connect(DeviceId("first".into()), Initiator::User)
        .unwrap();
    h.next();
    h.clock.advance(Duration::from_secs(1));
    h.engine.disconnect().unwrap();
    assert_eq!(h.next(), EngineEvent::Disconnected);
    h.engine
        .connect(DeviceId("latest".into()), Initiator::User)
        .unwrap();
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::NoSession
        }
    );
    h.clock.advance(Duration::from_secs(1));
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::NoSession
        }
    );
    h.clock.advance(Duration::from_secs(1));
    assert!(matches!(h.next(), EngineEvent::Connecting { .. }));
    h.fake.wait_connects(2);
    assert_eq!(
        h.fake.targets.lock().unwrap().last(),
        Some(&DeviceId("latest".into()))
    );
}

#[test]
fn completed_release_is_not_retried_during_later_hung_scan() {
    let h = Harness::new();
    let old = h.connect();
    *h.fake.disconnect_error.lock().unwrap() = Some(DeviceError::Busy);
    h.engine.disconnect().unwrap();
    assert_eq!(h.next(), EngineEvent::Disconnected);
    assert_eq!(
        h.next(),
        EngineEvent::ReleaseFailed {
            error: DeviceError::Busy
        }
    );
    let current = h.connect();
    h.start().unwrap();
    h.next();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine.trigger(1, number()).unwrap();
    h.next();
    h.fake.wait_call("measure");
    h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
    h.engine.shutdown().unwrap();
    assert_eq!(h.next(), EngineEvent::Shutdown);
    h.fake.unblock();
    let mut calls = h.fake.calls.lock().unwrap();
    while !calls
        .iter()
        .any(|(c, _, name)| *c == current && *name == "disconnect")
    {
        let (next, timeout) = h.fake.entered.wait_timeout(calls, GUARD).unwrap();
        calls = next;
        assert!(!timeout.timed_out(), "shutdown cleanup did not drain");
    }
    assert_eq!(
        calls
            .iter()
            .filter(|(c, _, name)| *c == old && *name == "disconnect")
            .count(),
        1
    );
}

#[test]
fn release_deadline_leaves_pending_connect_to_its_own_deadline() {
    let h = Harness::new();
    h.connect();
    h.start().unwrap();
    h.next();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine.trigger(1, number()).unwrap();
    h.next();
    h.fake.wait_call("measure");
    h.engine.disconnect().unwrap();
    h.next();
    assert_eq!(h.next(), EngineEvent::Disconnected);
    h.clock.advance(Duration::from_secs(1));
    h.engine
        .connect(DeviceId("requested".into()), Initiator::User)
        .unwrap();
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SessionHalted
        }
    );
    h.clock.advance(Duration::from_secs(1));
    h.engine.trigger(1, number()).unwrap();
    assert_eq!(
        h.next(),
        EngineEvent::TriggerRejected {
            reason: Rejection::SessionHalted
        }
    );
    h.clock.advance(Duration::from_secs(1));
    assert!(matches!(h.next(), EngineEvent::Connecting { .. }));
    h.fake.wait_connects(2);
    assert_eq!(
        h.fake.targets.lock().unwrap().last(),
        Some(&DeviceId("requested".into()))
    );
}

#[test]
fn release_deadline_at_the_thread_limit_keeps_the_live_connection_usable() {
    let h = Harness::new();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine
        .connect(DeviceId("a".into()), Initiator::User)
        .unwrap();
    let EngineEvent::Connecting {
        connection: abandoned,
        operation: abandoned_op,
    } = h.next()
    else {
        panic!()
    };
    h.fake.wait_call("connect");
    let mut current = (abandoned, abandoned_op);
    for count in 2..=MAX_DEVICE_CALL_THREADS {
        h.engine
            .connect(DeviceId("a".into()), Initiator::User)
            .unwrap();
        assert!(matches!(h.next(), EngineEvent::ConnectSuperseded { .. }));
        h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
        let EngineEvent::Connecting {
            connection,
            operation,
        } = h.next()
        else {
            panic!()
        };
        current = (connection, operation);
        h.fake.wait_connects(count);
    }
    // The device can report success even though its connect call has not returned.
    let connected = || EventKind::Connected(spectro_device_sim::demo_state());
    h.fake.emit(current.0, Some(current.1), connected());
    assert!(matches!(h.next(), EngineEvent::Connected { .. }));
    h.fake.emit(abandoned, Some(abandoned_op), connected());
    assert!(matches!(h.next(), EngineEvent::StaleResult { .. }));
    h.clock.advance(CONNECT_TAKEOVER_DEADLINE);
    h.start().unwrap();
    assert!(matches!(h.next(), EngineEvent::SessionStarted { .. }));
    h.engine.trigger(1, number()).unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerAccepted { .. }));
}

#[test]
fn scan_result_after_sleep_is_stale_and_next_set_restarts() {
    let h = Harness::new();
    let (c, o) = h.scan();
    measured(&h, c, o);
    assert!(matches!(h.next(), EngineEvent::Measurement { .. }));
    h.engine.trigger(1, number()).unwrap();
    let EngineEvent::TriggerAccepted { operation, .. } = h.next() else {
        panic!()
    };
    h.engine.system_will_sleep().unwrap();
    measured(&h, c, operation);
    assert_eq!(
        h.next(),
        EngineEvent::StaleResult {
            connection: c,
            operation: Some(operation)
        }
    );
    h.engine.trigger(1, number()).unwrap();
    let EngineEvent::TriggerAccepted { operation, .. } = h.next() else {
        panic!()
    };
    measured(&h, c, operation);
    assert!(matches!(h.next(), EngineEvent::Measurement { .. }));
    assert!(matches!(
        h.events.recv_timeout(GUARD).unwrap(),
        EngineEvent::SampleAccepted {
            row: 1,
            index: 1,
            accepted: 1,
            needed: 3,
            ..
        }
    ));
}

#[test]
fn quit_cancels_scan_and_late_uncancellable_result_cannot_write() {
    let h = Harness::new();
    let (c, o) = h.scan();
    h.engine.prepare_to_quit().unwrap();
    assert_eq!(h.next(), EngineEvent::ReadyToQuit);
    assert_eq!(h.fake.wait_call("cancel"), (c, o));
    measured(&h, c, o);
    assert_eq!(
        h.next(),
        EngineEvent::StaleResult {
            connection: c,
            operation: Some(o)
        }
    );
    let writer = spectro_store::Writer::open(
        &h._directory.path().join("test.sqlite"),
        &h._directory.path().join("owner"),
    )
    .unwrap();
    let reader = writer.reader().unwrap();
    let collection = reader.collection(1).unwrap();
    assert!(
        collection
            .items
            .iter()
            .all(|i| i.state == spectro_catalog::ItemState::Pending)
    );
    assert!(reader.reading(1).is_err());
    assert_eq!(
        reader.open_session(1).unwrap().unwrap().status,
        spectro_catalog::SessionStatus::Interrupted
    );
}

fn number() -> u64 {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1000);
    NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}
