//! Single-owner decision loop. All foreign calls, including event delivery, run elsewhere.
use spectro_device::*;
use std::sync::{
    Arc,
    atomic::{AtomicU8, AtomicUsize, Ordering},
    mpsc,
};
use std::time::Duration;

/// Provisional until the hardware spike closes the timing questions.
pub const CONNECT_TAKEOVER_DEADLINE: Duration = Duration::from_secs(2);
pub const LIVENESS_TIMEOUT: Duration = Duration::from_secs(10);
/// Includes the active worker. Abandoned calls cannot grow this engine's thread count forever.
pub const MAX_DEVICE_CALL_THREADS: usize = 4;
const RUNNING: u8 = 0;
const SHUTTING: u8 = 1;
const STOPPED: u8 = 2;
const FATAL: u8 = 3;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Initiator {
    User,
    Background,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rejection {
    ScanInFlight,
    NoSession,
    SessionHalted,
    NotConnected,
    SerialUnknown,
    SessionAlreadyStarted,
    ConnectionInProgress,
    ExplicitSwitchRequired,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HaltCause {
    Disconnected,
    DeviceNotResponding,
    Device(DeviceError),
}
#[derive(Clone, Debug, PartialEq)]
pub enum EngineEvent {
    Connecting {
        connection: ConnectionId,
        operation: OperationId,
    },
    ConnectSuperseded {
        connection: ConnectionId,
    },
    Connected {
        connection: ConnectionId,
        state: DeviceState,
    },
    ConnectionFailed {
        error: ConnectionFailure,
    },
    ReleaseFailed {
        error: DeviceError,
    },
    Disconnected,
    SessionStarted {
        identity: DeviceIdentity,
    },
    SessionEnded,
    TriggerAccepted {
        connection: ConnectionId,
        operation: OperationId,
    },
    TriggerRejected {
        reason: Rejection,
    },
    CommandRejected {
        reason: Rejection,
    },
    Measurement {
        connection: ConnectionId,
        operation: OperationId,
        value: Measurement,
    },
    Halted {
        cause: HaltCause,
    },
    StaleResult {
        connection: ConnectionId,
        operation: Option<OperationId>,
    },
    Fatal,
    Shutdown,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConnectionFailure {
    Device(DeviceError),
    DeviceCallLimit,
    SessionDeviceMismatch,
}
pub trait EngineSink: Send + Sync {
    fn on_event(&self, event: EngineEvent);
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EngineError {
    Shutdown,
    Fatal,
}
impl std::fmt::Display for EngineError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::Shutdown => "engine shut down",
            Self::Fatal => "fatal coordinator error",
        })
    }
}
impl std::error::Error for EngineError {}
enum Message {
    Connect(DeviceId, Initiator),
    Disconnect,
    Start,
    End,
    Trigger,
    Shutdown,
    Device(DeviceEvent),
    Takeover(ConnectionId),
    ReleaseDeadline(ConnectionId, OperationId),
    Liveness(ConnectionId, OperationId),
    CallFinished(
        u64,
        ConnectionId,
        OperationId,
        CallKind,
        Result<(), DeviceError>,
    ),
    ListenerFailed,
    DeviceCallPanicked,
}
struct DeviceSink(mpsc::Sender<Message>);
impl EventSink for DeviceSink {
    fn on_event(&self, event: DeviceEvent) {
        let _ = self.0.send(Message::Device(event));
    }
}
/// Sending a command only enqueues it. Its decision is delivered in event order.
/// Shutdown never joins a foreign call; it is safe even if that call never returns.
pub struct Engine {
    tx: mpsc::Sender<Message>,
    status: Arc<AtomicU8>,
}
impl Engine {
    pub fn new(
        clock: Arc<dyn Clock>,
        sink: Arc<dyn EngineSink>,
        factory: impl FnOnce(Arc<dyn EventSink>) -> Arc<dyn SpectroDevice>,
    ) -> Self {
        let (tx, rx) = mpsc::channel();
        let (events, out) = mpsc::channel();
        let status = Arc::new(AtomicU8::new(RUNNING));
        let device = factory(Arc::new(DeviceSink(tx.clone())));
        let failure = tx.clone();
        std::thread::Builder::new()
            .name("spectro-events".into())
            .spawn(move || {
                while let Ok(event) = out.recv() {
                    let stop = matches!(event, EngineEvent::Shutdown | EngineEvent::Fatal);
                    if std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                        sink.on_event(event)
                    }))
                    .is_err()
                    {
                        let _ = failure.send(Message::ListenerFailed);
                        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                            sink.on_event(EngineEvent::Fatal)
                        }));
                        break;
                    }
                    if stop {
                        break;
                    }
                }
            })
            .expect("could not start event delivery");
        let state = status.clone();
        let command = tx.clone();
        let fatal = events.clone();
        std::thread::Builder::new()
            .name("spectro-coordinator".into())
            .spawn(move || {
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    Loop::new(device, clock, command, events).run(rx)
                }));
                if !matches!(result, Ok(true)) {
                    state.store(FATAL, Ordering::Release);
                    let _ = fatal.send(EngineEvent::Fatal);
                } else {
                    state.store(STOPPED, Ordering::Release);
                }
            })
            .expect("could not start coordinator");
        Self { tx, status }
    }
    fn send(&self, m: Message) -> Result<(), EngineError> {
        match self.status.load(Ordering::Acquire) {
            RUNNING => self.tx.send(m).map_err(|_| EngineError::Fatal),
            FATAL => Err(EngineError::Fatal),
            _ => Err(EngineError::Shutdown),
        }
    }
    pub fn connect(&self, device: DeviceId, initiator: Initiator) -> Result<(), EngineError> {
        self.send(Message::Connect(device, initiator))
    }
    pub fn disconnect(&self) -> Result<(), EngineError> {
        self.send(Message::Disconnect)
    }
    pub fn start_session(&self) -> Result<(), EngineError> {
        self.send(Message::Start)
    }
    pub fn end_session(&self) -> Result<(), EngineError> {
        self.send(Message::End)
    }
    pub fn trigger(&self) -> Result<(), EngineError> {
        self.send(Message::Trigger)
    }
    pub fn shutdown(&self) -> Result<(), EngineError> {
        match self
            .status
            .compare_exchange(RUNNING, SHUTTING, Ordering::AcqRel, Ordering::Acquire)
        {
            Ok(_) => self
                .tx
                .send(Message::Shutdown)
                .map_err(|_| EngineError::Fatal),
            Err(FATAL) => Err(EngineError::Fatal),
            Err(_) => Ok(()),
        }
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        let _ = self.shutdown();
    }
}
#[derive(Clone, Copy, PartialEq, Eq)]
enum CallKind {
    Connect,
    Disconnect,
    Cancel,
    Measure,
}
enum Call {
    Connect(DeviceId),
    Disconnect,
    Cancel,
    Measure,
}
struct Job(ConnectionId, OperationId, Call);
struct Worker {
    tx: mpsc::Sender<Job>,
    generation: u64,
    pending: usize,
}
struct Live(Arc<AtomicUsize>);
impl Drop for Live {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::AcqRel);
    }
}
impl Worker {
    fn new(
        device: Arc<dyn SpectroDevice>,
        reply: mpsc::Sender<Message>,
        live: Arc<AtomicUsize>,
        generation: u64,
    ) -> Self {
        let (tx, rx) = mpsc::channel::<Job>();
        live.fetch_add(1, Ordering::AcqRel);
        let guard = Live(live);
        std::thread::Builder::new()
            .name(format!("spectro-device-call-{generation}"))
            .spawn(move || {
                let _guard = guard;
                for Job(c, o, call) in rx {
                    let kind = match &call {
                        Call::Connect(_) => CallKind::Connect,
                        Call::Disconnect => CallKind::Disconnect,
                        Call::Cancel => CallKind::Cancel,
                        Call::Measure => CallKind::Measure,
                    };
                    let result =
                        std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| match call {
                            Call::Connect(d) => device.connect(c, o, d),
                            Call::Disconnect => device.disconnect(c, o),
                            Call::Cancel => device.cancel(c, o),
                            Call::Measure => device.measure(c, o),
                        }));
                    let result = match result {
                        Ok(result) => result,
                        Err(_) => {
                            let _ = reply.send(Message::DeviceCallPanicked);
                            break;
                        }
                    };
                    // Drain already queued cleanup even after shutdown drops the reply receiver.
                    let _ = reply.send(Message::CallFinished(generation, c, o, kind, result));
                }
            })
            .expect("could not start device call worker");
        Self {
            tx,
            generation,
            pending: 0,
        }
    }
    fn call(&mut self, c: ConnectionId, o: OperationId, call: Call) {
        self.pending += 1;
        self.tx
            .send(Job(c, o, call))
            .expect("device call worker stopped");
    }
}
struct Connection {
    id: ConnectionId,
    operation: OperationId,
    state: Option<DeviceState>,
}
struct Session {
    identity: DeviceIdentity,
    halted: bool,
}
struct PendingConnect {
    token: ConnectionId,
    device: DeviceId,
    old: Option<ConnectionId>,
    disconnect: bool,
    failed_cancel: bool,
}
struct Loop {
    device: Arc<dyn SpectroDevice>,
    clock: Arc<dyn Clock>,
    tx: mpsc::Sender<Message>,
    events: mpsc::Sender<EngineEvent>,
    worker: Option<Worker>,
    live: Arc<AtomicUsize>,
    generation: u64,
    next: u64,
    connection: Option<Connection>,
    session: Option<Session>,
    scan: Option<OperationId>,
    takeover: Option<PendingConnect>,
    releasing: Option<(ConnectionId, OperationId)>,
}
impl Loop {
    fn new(
        device: Arc<dyn SpectroDevice>,
        clock: Arc<dyn Clock>,
        tx: mpsc::Sender<Message>,
        events: mpsc::Sender<EngineEvent>,
    ) -> Self {
        Self {
            device,
            clock,
            tx,
            events,
            worker: None,
            live: Arc::new(AtomicUsize::new(0)),
            generation: 0,
            next: 0,
            connection: None,
            session: None,
            scan: None,
            takeover: None,
            releasing: None,
        }
    }
    fn id(&mut self) -> u64 {
        self.next = self.next.checked_add(1).expect("coordinator IDs exhausted");
        self.next
    }
    fn emit(&self, event: EngineEvent) {
        let _ = self.events.send(event);
    }
    fn reject(&self, reason: Rejection) {
        self.emit(EngineEvent::CommandRejected { reason });
    }
    fn halt(&mut self, cause: HaltCause) {
        self.scan = None;
        if let Some(session) = &mut self.session
            && !session.halted
        {
            session.halted = true;
            self.emit(EngineEvent::Halted { cause });
        }
    }
    fn worker(&mut self, fresh: bool) -> bool {
        if fresh {
            // Check first: a live connection still needs its worker when no other can start.
            if self.live.load(Ordering::Acquire) >= MAX_DEVICE_CALL_THREADS {
                return false;
            }
            self.worker = None;
        }
        if self.worker.is_none() {
            if self.live.load(Ordering::Acquire) >= MAX_DEVICE_CALL_THREADS {
                return false;
            }
            self.generation += 1;
            self.worker = Some(Worker::new(
                self.device.clone(),
                self.tx.clone(),
                self.live.clone(),
                self.generation,
            ));
        }
        true
    }
    fn begin_connect(&mut self, device: DeviceId) {
        if !self.worker(false) {
            self.emit(EngineEvent::ConnectionFailed {
                error: ConnectionFailure::DeviceCallLimit,
            });
            return;
        }
        let c = ConnectionId(self.id());
        let o = OperationId(self.id());
        self.connection = Some(Connection {
            id: c,
            operation: o,
            state: None,
        });
        self.worker
            .as_mut()
            .unwrap()
            .call(c, o, Call::Connect(device));
        self.emit(EngineEvent::Connecting {
            connection: c,
            operation: o,
        });
    }
    fn schedule_connect(&mut self, device: DeviceId, old: Option<ConnectionId>, disconnect: bool) {
        let token = ConnectionId(self.id());
        self.takeover = Some(PendingConnect {
            token,
            device,
            old,
            disconnect,
            failed_cancel: false,
        });
        let tx = self.tx.clone();
        self.clock.schedule(
            CONNECT_TAKEOVER_DEADLINE,
            Box::new(move || {
                let _ = tx.send(Message::Takeover(token));
            }),
        );
    }
    fn finish_connect(&mut self, deadline: bool) {
        let Some(pending) = &self.takeover else {
            return;
        };
        let busy = self.worker.as_ref().is_some_and(|w| w.pending > 0);
        if !deadline && (busy || pending.failed_cancel) {
            return;
        }
        let pending = self.takeover.take().unwrap();
        // Only the deadline may abandon a stuck call. Cleanup and connect share its successor.
        if !self.worker(deadline && busy) {
            self.emit(EngineEvent::ConnectionFailed {
                error: ConnectionFailure::DeviceCallLimit,
            });
            return;
        }
        if (pending.disconnect || deadline)
            && let Some(c) = pending.old
        {
            self.release_connection(c);
        }
        self.begin_connect(pending.device);
    }
    fn release_connection(&mut self, c: ConnectionId) {
        let o = OperationId(self.id());
        self.releasing = Some((c, o));
        let tx = self.tx.clone();
        self.clock.schedule(
            CONNECT_TAKEOVER_DEADLINE,
            Box::new(move || {
                let _ = tx.send(Message::ReleaseDeadline(c, o));
            }),
        );
        if let Some(w) = &mut self.worker {
            w.call(c, o, Call::Disconnect);
        }
    }
    fn connect(&mut self, device: DeviceId, initiator: Initiator) {
        if let Some(pending) = &mut self.takeover {
            if initiator == Initiator::Background {
                self.reject(Rejection::ConnectionInProgress);
                return;
            }
            pending.device = device;
            let token = pending.old.unwrap_or(pending.token);
            self.emit(EngineEvent::ConnectSuperseded { connection: token });
            return;
        }
        if let Some(connection) = &self.connection {
            if connection.state.is_some() {
                self.reject(Rejection::ExplicitSwitchRequired);
                return;
            }
            if initiator == Initiator::Background {
                self.reject(Rejection::ConnectionInProgress);
                return;
            }
            let c = connection.id;
            let o = connection.operation;
            self.connection = None;
            self.schedule_connect(device, Some(c), true);
            self.worker.as_mut().unwrap().call(c, o, Call::Cancel);
            self.emit(EngineEvent::ConnectSuperseded { connection: c });
        } else if self.worker.as_ref().is_some_and(|w| w.pending > 0) {
            self.schedule_connect(device, self.releasing.map(|(c, _)| c), false);
        } else {
            self.begin_connect(device);
        }
    }
    fn event(&mut self, event: DeviceEvent) {
        let valid = self.connection.as_ref().is_some_and(|c| {
            c.id == event.connection_id
                && match &event.kind {
                    EventKind::Disconnected => {
                        event.operation_id.is_none() || event.operation_id == Some(c.operation)
                    }
                    EventKind::Connected(_) => {
                        c.state.is_none() && event.operation_id == Some(c.operation)
                    }
                    EventKind::Measured(_) => {
                        self.scan.is_some() && event.operation_id == self.scan
                    }
                    EventKind::Failed(_) => {
                        event.operation_id == self.scan && self.scan.is_some()
                            || c.state.is_none() && event.operation_id == Some(c.operation)
                    }
                    EventKind::State(_) => event.operation_id == Some(c.operation),
                    EventKind::Discovered(_) => false,
                }
        });
        if !valid {
            if matches!(&event.kind, EventKind::Connected(_))
                && self
                    .connection
                    .as_ref()
                    .is_none_or(|c| c.id != event.connection_id)
            {
                self.release_connection(event.connection_id);
            }
            self.emit(EngineEvent::StaleResult {
                connection: event.connection_id,
                operation: event.operation_id,
            });
            return;
        }
        match event.kind {
            EventKind::Connected(state) => {
                if self
                    .session
                    .as_ref()
                    .is_some_and(|s| !s.identity.same_device(&state.identity))
                {
                    self.connection = None;
                    self.release_connection(event.connection_id);
                    self.emit(EngineEvent::ConnectionFailed {
                        error: ConnectionFailure::SessionDeviceMismatch,
                    });
                    return;
                }
                self.connection.as_mut().unwrap().state = Some(state.clone());
                self.emit(EngineEvent::Connected {
                    connection: event.connection_id,
                    state,
                });
            }
            EventKind::Disconnected => {
                self.halt(HaltCause::Disconnected);
                self.connection = None;
                self.emit(EngineEvent::Disconnected);
            }
            EventKind::Measured(value) => {
                let operation = self.scan.take().unwrap();
                if self
                    .session
                    .as_ref()
                    .is_some_and(|s| s.identity.same_device(&value.identity) && !s.halted)
                {
                    self.emit(EngineEvent::Measurement {
                        connection: event.connection_id,
                        operation,
                        value,
                    });
                } else {
                    self.halt(HaltCause::Device(DeviceError::UnrecognizedDeviceError));
                }
            }
            EventKind::Failed(error) => {
                if self.scan.is_some() {
                    self.halt(HaltCause::Device(error));
                } else {
                    self.connection = None;
                    self.emit(EngineEvent::ConnectionFailed {
                        error: ConnectionFailure::Device(error),
                    });
                }
            }
            EventKind::State(_) | EventKind::Discovered(_) => {}
        }
    }
    fn run(mut self, rx: mpsc::Receiver<Message>) -> bool {
        while let Ok(message) = rx.recv() {
            match message {
                Message::Connect(d, i) => self.connect(d, i),
                Message::Disconnect => {
                    if let Some(pending) = self.takeover.take()
                        && pending.disconnect
                        && let Some(c) = pending.old
                    {
                        self.release_connection(c);
                    }
                    self.halt(HaltCause::Disconnected);
                    if let Some(c) = self.connection.take() {
                        self.release_connection(c.id);
                    }
                    self.emit(EngineEvent::Disconnected);
                }
                Message::Start => {
                    if self.session.is_some() {
                        self.reject(Rejection::SessionAlreadyStarted);
                    } else if let Some(c) = &self.connection {
                        if let Some(state) = &c.state {
                            if state.identity.serial.is_none() {
                                self.reject(Rejection::SerialUnknown);
                                continue;
                            }
                            let identity = state.identity.clone();
                            self.session = Some(Session {
                                identity: identity.clone(),
                                halted: false,
                            });
                            self.emit(EngineEvent::SessionStarted { identity });
                        } else {
                            self.reject(Rejection::NotConnected);
                        }
                    } else {
                        self.reject(Rejection::NotConnected);
                    }
                }
                Message::End => {
                    if let (Some(c), Some(o)) = (&self.connection, self.scan.take())
                        && let Some(w) = &mut self.worker
                    {
                        w.call(c.id, o, Call::Cancel);
                    }
                    self.session = None;
                    self.emit(EngineEvent::SessionEnded);
                }
                Message::Trigger => {
                    let rejected = match &self.session {
                        None => Some(Rejection::NoSession),
                        Some(s) if s.halted => Some(Rejection::SessionHalted),
                        _ if self.scan.is_some() => Some(Rejection::ScanInFlight),
                        _ => None,
                    };
                    if let Some(reason) = rejected {
                        self.emit(EngineEvent::TriggerRejected { reason });
                        continue;
                    }
                    let Some(c) = self
                        .connection
                        .as_ref()
                        .filter(|c| c.state.is_some())
                        .map(|c| c.id)
                    else {
                        self.emit(EngineEvent::TriggerRejected {
                            reason: Rejection::NotConnected,
                        });
                        continue;
                    };
                    let o = OperationId(self.id());
                    self.scan = Some(o);
                    let tx = self.tx.clone();
                    self.clock.schedule(
                        LIVENESS_TIMEOUT,
                        Box::new(move || {
                            let _ = tx.send(Message::Liveness(c, o));
                        }),
                    );
                    self.worker.as_mut().unwrap().call(c, o, Call::Measure);
                    self.emit(EngineEvent::TriggerAccepted {
                        connection: c,
                        operation: o,
                    });
                }
                Message::Device(e) => self.event(e),
                Message::Liveness(c, o) => {
                    if self.connection.as_ref().is_some_and(|s| s.id == c) && self.scan == Some(o) {
                        self.halt(HaltCause::DeviceNotResponding);
                        self.worker.as_mut().unwrap().call(c, o, Call::Cancel);
                    }
                }
                Message::Takeover(c) => {
                    if self.takeover.as_ref().is_some_and(|p| p.token == c) {
                        self.finish_connect(true);
                    }
                }
                Message::ReleaseDeadline(c, o) => {
                    // A pending connect owns cleanup and its own deadline.
                    if self.takeover.is_none()
                        && self.releasing == Some((c, o))
                        && self.worker.as_ref().is_some_and(|w| w.pending > 0)
                        && self.worker(true)
                    {
                        self.worker.as_mut().unwrap().call(c, o, Call::Disconnect);
                    }
                }
                Message::CallFinished(g, c, o, kind, result) => {
                    if let Some(w) = &mut self.worker
                        && w.generation == g
                    {
                        w.pending -= 1;
                    }
                    if kind == CallKind::Disconnect {
                        if self.releasing == Some((c, o)) {
                            self.releasing = None;
                        }
                        if let Err(error) = result
                            && !matches!(
                                error,
                                DeviceError::StaleConnection | DeviceError::NotConnected
                            )
                        {
                            self.emit(EngineEvent::ReleaseFailed { error });
                        }
                    } else if let Err(error) = result {
                        self.event(DeviceEvent {
                            connection_id: c,
                            operation_id: Some(o),
                            kind: EventKind::Failed(error),
                        });
                    }
                    if kind == CallKind::Cancel
                        && result.is_err()
                        && let Some(pending) = &mut self.takeover
                        && pending.old == Some(c)
                    {
                        pending.failed_cancel = true;
                    }
                    self.finish_connect(false);
                }
                Message::Shutdown => {
                    if let Some(c) = self.connection.take() {
                        self.release_connection(c.id);
                    } else if let Some(pending) = self.takeover.take()
                        && pending.disconnect
                        && let Some(c) = pending.old
                    {
                        self.release_connection(c);
                    }
                    self.emit(EngineEvent::Shutdown);
                    return true;
                }
                Message::ListenerFailed | Message::DeviceCallPanicked => return false,
            }
        }
        false
    }
}
