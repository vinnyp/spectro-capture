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
    targets: Mutex<Vec<DeviceId>>,
    cancel_error: Mutex<Option<DeviceError>>,
    panic_measure: AtomicBool,
    blocked: Mutex<bool>,
    release: Condvar,
}
impl Fake {
    fn call(&self, c: ConnectionId, o: OperationId, name: &'static str) -> Result<(), DeviceError> {
        self.calls.lock().unwrap().push((c, o, name));
        self.entered.notify_all();
        let mut blocked = self.blocked.lock().unwrap();
        while *blocked {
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
        self.call(c, o, "disconnect")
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
        Self {
            engine,
            fake,
            clock,
            events,
        }
    }
    fn next(&self) -> EngineEvent {
        self.events
            .recv_timeout(GUARD)
            .expect("coordinator/event delivery hung")
    }
    fn connect(&self) -> ConnectionId {
        self.engine
            .connect(DeviceId("a".into()), Initiator::User)
            .unwrap();
        let EngineEvent::Connecting { connection, .. } = self.next() else {
            panic!("connecting")
        };
        let (c, o) = self.fake.wait_call("connect");
        assert_eq!(c, connection);
        self.fake.emit(
            c,
            Some(o),
            EventKind::Connected(spectro_device_sim::demo_state()),
        );
        assert!(matches!(self.next(), EngineEvent::Connected { .. }));
        connection
    }
    fn scan(&self) -> (ConnectionId, OperationId) {
        let c = self.connect();
        self.engine.start_session().unwrap();
        assert!(matches!(self.next(), EngineEvent::SessionStarted { .. }));
        self.engine.trigger().unwrap();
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
        h.engine.trigger().unwrap();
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
    h.engine.trigger().unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerRejected { .. }));
    h.clock.advance(Duration::from_nanos(1));
    let EngineEvent::Connecting {
        connection: new, ..
    } = h.next()
    else {
        panic!()
    };
    assert_ne!(old, new);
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
    h.engine.trigger().unwrap();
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
    h.engine.trigger().unwrap();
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
    h.engine.end_session().unwrap();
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
    h.engine.trigger().unwrap();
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
    h.engine.start_session().unwrap();
    h.next();
    *h.fake.blocked.lock().unwrap() = true;
    h.engine.trigger().unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerAccepted { .. }));
    h.fake.wait_call("measure");
    h.engine.trigger().unwrap();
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
    assert_eq!(h.engine.trigger(), Err(EngineError::Shutdown));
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
    assert_eq!(
        h.next(),
        EngineEvent::CommandRejected {
            reason: Rejection::SessionDeviceMismatch
        }
    );
    h.engine.end_session().unwrap();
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
    h.engine.end_session().unwrap();
    assert_eq!(h.next(), EngineEvent::SessionEnded);
    h.engine.start_session().unwrap();
    h.next();
    h.engine.trigger().unwrap();
    let EngineEvent::TriggerAccepted { operation: new, .. } = h.next() else {
        panic!()
    };
    assert!(new.0 > o.0);
    h.fake
        .emit(c, Some(o), EventKind::Failed(DeviceError::LowBattery));
    assert!(matches!(h.next(), EngineEvent::StaleResult { .. }));
    for _ in 0..100 {
        h.engine.trigger().unwrap();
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
    engine.start_session().unwrap();
    rx.recv_timeout(GUARD).unwrap();
    engine.trigger().unwrap();
    assert_eq!(rx.recv_timeout(GUARD).unwrap(), EngineEvent::Fatal);
    assert_eq!(engine.trigger(), Err(EngineError::Fatal));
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
    h.engine.trigger().unwrap();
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
            error: ConnectionFailure::Device(DeviceError::ConnectionFailed)
        }
    );
    h.engine.trigger().unwrap();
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
    h.engine.start_session().unwrap();
    h.next();
    h.fake.panic_measure.store(true, Ordering::Release);
    h.engine.trigger().unwrap();
    assert!(matches!(h.next(), EngineEvent::TriggerAccepted { .. }));
    assert_eq!(h.next(), EngineEvent::Fatal);
    assert_eq!(h.engine.trigger(), Err(EngineError::Fatal));
}
