//! Single-owner decision loop. All foreign calls, including event delivery, run elsewhere.
mod storage;
pub use crate::capture::Place;
use crate::{
    capture::{Capture, RowColor, State},
    preflight::{Report, ShellFacts},
    store_worker::{self, Answer, Job},
};
use spectro_catalog as catalog;
use spectro_device::*;
pub use spectro_store::{CollectionSummary, Interaction};
use std::cell::Cell;
use std::sync::{
    Arc,
    atomic::{AtomicU8, AtomicUsize, Ordering},
    mpsc,
};
use std::time::Duration;
use std::{collections::BTreeMap, path::PathBuf};
use storage::Pending;
pub use storage::*;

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
    Paused,
    StaleRow,
    NotInReview,
    NoSuchRow,
    AlreadyPaused,
    NotPaused,
    ScanInFlight,
    SetWaiting,
    NothingToSave,
    NoSuchSample,
    Saving,
    Complete,
    Quitting,
    Starting,
    NeedsReopen,
    EndNotSaved,
    NoSession,
    SessionHalted,
    NotConnected,
    SerialUnknown,
    SessionAlreadyStarted,
    ConnectionInProgress,
    ExplicitSwitchRequired,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CaptureCommand {
    Trigger { row: i64 },
    Save { row: i64 },
    Retake { row: i64, index: u8 },
    Pause,
    Resume,
    Skip { row: i64 },
    Flag,
    ChooseReview { row: i64 },
    LeaveSetAside { row: i64 },
    LeaveAllSetAside,
    ReviewNow,
    LeaveReview,
    End,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FlagUnchanged {
    StillWaiting,
    AlreadySetAside,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HaltCause {
    Disconnected,
    Save,
    FileMoved,
    FileChanged,
    InvalidMeasurement,
    DeviceNotResponding,
    Device(DeviceError),
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InteractionReason {
    NoFile,
    ScanInFlight,
    SetWaiting,
    Saving,
    Starting,
    Quitting,
    NeedsReopen,
    Store,
}
#[derive(Clone, Debug, PartialEq)]
pub enum EngineEvent {
    InteractionsAnswered {
        number: u64,
        refusal: Option<InteractionReason>,
    },
    CommandAnswered {
        number: u64,
        rejection: Option<Rejection>,
    },
    CaptureStateChanged {
        place: Place,
        current_row: Option<i64>,
        paused: bool,
    },
    ReviewListChanged {
        rows: Vec<catalog::SetAsideRow>,
    },
    FlagUnchanged {
        row: i64,
        reason: FlagUnchanged,
    },
    SessionSummary {
        collection: i64,
        captured: i64,
        elapsed_ms: i64,
        chain_captured: i64,
    },
    FileReady {
        path: String,
        collections: Vec<CollectionSummary>,
    },
    FileRefused {
        path: String,
        reason: FileReason,
    },
    CreateRefused {
        reason: FileReason,
    },
    CollectionCreated {
        id: i64,
    },
    CollectionRefused {
        reason: CollectionReason,
    },
    CollectionLoaded {
        collection: catalog::Collection,
        rows: Vec<LoadedRow>,
        resume_available: bool,
    },
    PreflightReport {
        report: Report,
    },
    CaptureStarted {
        session: i64,
        collection: i64,
        resumed: bool,
        current_row: Option<i64>,
        samples_needed: u8,
    },
    CaptureRefused {
        reason: CaptureReason,
    },
    SampleAccepted {
        row: i64,
        index: u8,
        color: RowColor,
        accepted: u8,
        needed: u8,
    },
    SampleRetaken {
        row: i64,
        index: u8,
        accepted: u8,
        needed: u8,
    },
    SamplesDiscarded {
        row: i64,
        count: u8,
        reason: DiscardReason,
    },
    SavingRow {
        row: i64,
    },
    RowSaved {
        row: i64,
        color: RowColor,
        spread: Option<f64>,
        next_row: Option<i64>,
    },
    SaveRefused {
        row: i64,
        cause: SaveCause,
        outcome: SaveOutcome,
    },
    CaptureComplete {
        collection: i64,
        captured: i64,
        elapsed_ms: i64,
        chain_captured: i64,
    },
    ReadyToQuit,
    /// The save that quitting waited for failed. The app stays open to say so.
    QuitCancelled,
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
    Start(i64, ShellFacts),
    File(bool, String, String),
    ListCollections,
    LoadCollection(i64),
    CreateCollection(String, Vec<catalog::NewItem>),
    Store(u64, Box<spectro_store::Result<Answer>>),
    StoreMoved,
    Sleep,
    Quit,
    #[cfg(feature = "test-controls")]
    FailSave(spectro_store::Error),
    #[cfg(feature = "test-controls")]
    StoreHook(Box<dyn FnOnce(&mut spectro_store::Writer) + Send>),
    Capture(u64, CaptureCommand),
    RecordInteractions(u64, Vec<Interaction>),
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
    pub fn demo(clock: Arc<dyn Clock>, sink: Arc<dyn EngineSink>) -> Self {
        let device_clock = clock.clone();
        Self::new(clock, sink, move |events| {
            Arc::new(spectro_device_sim::DemoDevice::new(events, device_clock))
        })
    }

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
    pub fn start_capture(&self, collection: i64, facts: ShellFacts) -> Result<(), EngineError> {
        self.send(Message::Start(collection, facts))
    }
    pub fn create_file(&self, path: String, lock: String) -> Result<(), EngineError> {
        self.send(Message::File(true, path, lock))
    }
    pub fn open_file(&self, path: String, lock: String) -> Result<(), EngineError> {
        self.send(Message::File(false, path, lock))
    }
    pub fn list_collections(&self) -> Result<(), EngineError> {
        self.send(Message::ListCollections)
    }
    pub fn load_collection(&self, id: i64) -> Result<(), EngineError> {
        self.send(Message::LoadCollection(id))
    }
    pub fn create_collection(
        &self,
        name: String,
        rows: Vec<catalog::NewItem>,
    ) -> Result<(), EngineError> {
        self.send(Message::CreateCollection(name, rows))
    }
    pub fn system_will_sleep(&self) -> Result<(), EngineError> {
        self.send(Message::Sleep)
    }
    pub fn prepare_to_quit(&self) -> Result<(), EngineError> {
        self.send(Message::Quit)
    }
    #[cfg(feature = "test-controls")]
    pub fn fail_next_save(&self, error: spectro_store::Error) -> Result<(), EngineError> {
        self.send(Message::FailSave(error))
    }
    #[cfg(feature = "test-controls")]
    pub fn store_hook(
        &self,
        hook: Box<dyn FnOnce(&mut spectro_store::Writer) + Send>,
    ) -> Result<(), EngineError> {
        self.send(Message::StoreHook(hook))
    }
    pub fn record_interactions(
        &self,
        number: u64,
        entries: Vec<Interaction>,
    ) -> Result<(), EngineError> {
        self.send(Message::RecordInteractions(number, entries))
    }
    pub fn command(&self, number: u64, command: CaptureCommand) -> Result<(), EngineError> {
        self.send(Message::Capture(number, command))
    }
    pub fn end_session(&self, number: u64) -> Result<(), EngineError> {
        self.command(number, CaptureCommand::End)
    }
    pub fn save_row(&self, row: i64, number: u64) -> Result<(), EngineError> {
        self.command(number, CaptureCommand::Save { row })
    }
    pub fn retake_sample(&self, row: i64, index: u8, number: u64) -> Result<(), EngineError> {
        self.command(number, CaptureCommand::Retake { row, index })
    }
    pub fn trigger(&self, row: i64, number: u64) -> Result<(), EngineError> {
        self.command(number, CaptureCommand::Trigger { row })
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
struct DeviceJob(ConnectionId, OperationId, Call);
struct Worker {
    tx: mpsc::Sender<DeviceJob>,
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
        let (tx, rx) = mpsc::channel::<DeviceJob>();
        live.fetch_add(1, Ordering::AcqRel);
        let guard = Live(live);
        std::thread::Builder::new()
            .name(format!("spectro-device-call-{generation}"))
            .spawn(move || {
                let _guard = guard;
                for DeviceJob(c, o, call) in rx {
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
            .send(DeviceJob(c, o, call))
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
    answer_number: Cell<Option<u64>>,
    answered: std::collections::BTreeSet<u64>,
    store: store_worker::Worker,
    jobs: BTreeMap<u64, Pending>,
    file: Option<String>,
    file_creating: Option<u64>,
    capture: Option<Capture>,
    starting: Option<u64>,
    saving: Option<u64>,
    scan_row: Option<i64>,
    quitting: bool,
    quit_closing: bool,
    quit_ready: bool,
    uncertain: bool,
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
        let reply = tx.clone();
        let moved = tx.clone();
        let fatal = tx.clone();
        let store = store_worker::Worker::new(
            move |ticket, answer| {
                let _ = reply.send(Message::Store(ticket, Box::new(answer)));
            },
            move || {
                let _ = moved.send(Message::StoreMoved);
            },
            move || {
                let _ = fatal.send(Message::DeviceCallPanicked);
            },
        );
        Self {
            answer_number: Cell::new(None),
            answered: std::collections::BTreeSet::new(),
            store,
            jobs: BTreeMap::new(),
            file: None,
            file_creating: None,
            capture: None,
            starting: None,
            saving: None,
            scan_row: None,
            quitting: false,
            quit_closing: false,
            quit_ready: false,
            uncertain: false,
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
        if let EngineEvent::TriggerRejected { reason } | EngineEvent::CommandRejected { reason } =
            &event
            && let Some(number) = self.answer_number.take()
        {
            let _ = self.events.send(EngineEvent::CommandAnswered {
                number,
                rejection: Some(*reason),
            });
        }
        let _ = self.events.send(event);
    }
    fn reject(&self, reason: Rejection) {
        self.emit(EngineEvent::CommandRejected { reason });
    }
    fn halt(&mut self, cause: HaltCause) {
        self.scan = None;
        let saving_samples = self
            .saving
            .and_then(|ticket| self.jobs.get(&ticket))
            .is_some_and(|pending| {
                matches!(
                    pending,
                    Pending::Save { .. }
                        | Pending::QueueWrite(crate::store_worker::CaptureWrite::SetAside(..))
                )
            });
        if let Some(session) = &mut self.session
            && !session.halted
        {
            session.halted = true;
            self.scan_row = None;
            if let Some(c) = &mut self.capture {
                // A set being saved is not lost; its answer is still to come.
                let (row, count) = (
                    c.current.unwrap_or(0),
                    if !saving_samples { c.accepted() } else { 0 },
                );
                c.halt(self.clock.now());
                if count > 0 {
                    self.emit(EngineEvent::SamplesDiscarded {
                        row,
                        count,
                        reason: DiscardReason::Halted,
                    });
                }
            }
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
                    let row = self.scan_row.take().expect("scan has bound row");
                    self.emit(EngineEvent::Measurement {
                        connection: event.connection_id,
                        operation,
                        value: value.clone(),
                    });
                    self.accept_sample(row, value);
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
            EventKind::State(state) => {
                self.connection.as_mut().unwrap().state = Some(state);
            }
            EventKind::Discovered(_) => {}
        }
    }
    fn trigger(&mut self, row: i64) {
        let rejected = self.capture_rejection().or_else(|| {
            self.capture
                .as_ref()
                .filter(|c| c.state == State::Review || c.current.is_none())
                .map(|_| Rejection::SetWaiting)
        });
        if let Some(reason) = rejected {
            self.emit(EngineEvent::TriggerRejected { reason });
            return;
        }
        if self.capture.as_ref().unwrap().current != Some(row) {
            self.emit(EngineEvent::TriggerRejected {
                reason: Rejection::StaleRow,
            });
            return;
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
            return;
        };
        let o = OperationId(self.id());
        self.scan = Some(o);
        let capture = self.capture.as_mut().expect("session has capture");
        self.scan_row = capture.current;
        capture.last_move = crate::capture::QueueMove::Nothing;
        capture.state = State::Scanning;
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
    fn end(&mut self) {
        let ending = self.jobs.values().any(|j| matches!(j, Pending::End));
        let refusal = if self.quitting {
            Some(Rejection::Quitting)
        } else if self.uncertain {
            Some(Rejection::NeedsReopen)
        } else if self.saving.is_some() || ending {
            Some(Rejection::Saving)
        } else if self.starting.is_some() {
            Some(Rejection::Starting)
        } else {
            None
        };
        if let Some(reason) = refusal {
            self.reject(reason);
            return;
        }
        self.cancel_scan();
        self.discard_samples(DiscardReason::Ended);
        if let Some(c) = self.capture.as_mut() {
            if c.state == State::Complete {
                self.capture = None;
                self.session = None;
                self.emit(EngineEvent::SessionEnded);
            } else {
                let id = c.session.id;
                let elapsed = c.elapsed_ms(self.clock.now());
                let guard = c.guard_count;
                c.halt(self.clock.now());
                self.session.as_mut().unwrap().halted = true;
                self.submit(
                    Job::EndSession {
                        id,
                        elapsed,
                        guard,
                        at: self.clock.utc_now(),
                    },
                    Pending::End,
                );
            }
        } else {
            self.emit(EngineEvent::SessionEnded);
        }
    }
    fn capture_command(&mut self, number: u64, command: CaptureCommand) {
        if !self.answered.insert(number) {
            return;
        }
        self.answer_number.set(Some(number));
        match command {
            CaptureCommand::Trigger { row } => self.trigger(row),
            CaptureCommand::Save { row } => self.save_row(row),
            CaptureCommand::Retake { row, index } => self.retake_sample(row, index),
            CaptureCommand::End => self.end(),
            other => self.review_command(other),
        }
        if let Some(number) = self.answer_number.take() {
            self.emit(EngineEvent::CommandAnswered {
                number,
                rejection: None,
            });
            self.capture_snapshot();
        }
    }
    fn capture_snapshot(&self) {
        if let Some(c) = &self.capture {
            self.emit(EngineEvent::CaptureStateChanged {
                place: c.place,
                current_row: c.current,
                paused: c.paused,
            });
        }
    }
    fn run(mut self, rx: mpsc::Receiver<Message>) -> bool {
        while let Ok(message) = rx.recv() {
            match message {
                Message::Connect(d, i) => {
                    if !self.quitting {
                        self.connect(d, i);
                    }
                }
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
                Message::Start(id, facts) => self.start_capture(id, facts),
                Message::File(create, path, lock) => {
                    if self.capturing()
                        || self.saving.is_some()
                        || self.quitting
                        || !self.jobs.is_empty()
                    {
                        let reason = FileReason::Busy;
                        self.emit(if create {
                            EngineEvent::CreateRefused { reason }
                        } else {
                            EngineEvent::FileRefused { path, reason }
                        });
                        continue;
                    }
                    let job = if create {
                        Job::Create {
                            path: PathBuf::from(&path),
                            lock: PathBuf::from(lock),
                        }
                    } else {
                        Job::Open {
                            path: PathBuf::from(&path),
                            lock: PathBuf::from(lock),
                        }
                    };
                    let pending = if create {
                        Pending::Create(path)
                    } else {
                        Pending::Open(path)
                    };
                    self.file = None;
                    let ticket = self.submit(job, pending);
                    if create {
                        self.file_creating = Some(ticket);
                    }
                }
                Message::ListCollections => {
                    if !self.quitting {
                        self.submit(Job::ListCollections, Pending::List);
                    }
                }
                Message::LoadCollection(id) => {
                    if !self.quitting {
                        self.submit(Job::LoadCollection(id), Pending::Load);
                    }
                }
                Message::CreateCollection(name, rows) => {
                    if self.uncertain {
                        self.emit(EngineEvent::CollectionRefused {
                            reason: CollectionReason::NeedsReopen,
                        });
                    } else if !self.quitting {
                        self.submit(
                            Job::CreateCollection {
                                name,
                                rows,
                                at: self.clock.utc_now(),
                            },
                            Pending::Collection,
                        );
                    }
                }
                Message::Store(ticket, answer) => self.store_answer(ticket, *answer),
                Message::StoreMoved => {
                    if self.saving.is_none() {
                        self.halt(HaltCause::FileMoved);
                    }
                }
                Message::Sleep => self.sleep(),
                Message::Quit => {
                    if !self.quitting {
                        self.quitting = true;
                        if self.saving.is_none() {
                            self.cancel_scan();
                        }
                    }
                    self.quit_progress();
                }
                #[cfg(feature = "test-controls")]
                Message::FailSave(error) => {
                    self.submit(Job::FailSave(error), Pending::Hook);
                }
                #[cfg(feature = "test-controls")]
                Message::StoreHook(hook) => {
                    self.submit(Job::Hook(hook), Pending::Hook);
                }
                Message::RecordInteractions(number, entries) => {
                    self.record_interactions(number, entries)
                }
                Message::Capture(number, command) => self.capture_command(number, command),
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

#[cfg(test)]
mod capture_binding_tests {
    use super::*;
    struct Silent;
    impl EventSink for Silent {
        fn on_event(&self, _: DeviceEvent) {}
    }
    #[test]
    fn measurement_keeps_press_binding_if_current_row_changes_before_arrival() {
        let dir = tempfile::tempdir().unwrap();
        let mut writer = spectro_store::Writer::create_with_lock(
            &dir.path().join("binding.sqlite"),
            &dir.path().join("owner"),
        )
        .unwrap();
        let state = spectro_device_sim::demo_state();
        let at = "1970-01-01T00:00:00.000Z";
        let cid = writer
            .create_collection(
                "synthetic",
                &(0..2)
                    .map(|i| catalog::NewItem {
                        code: format!("S{i}"),
                        name: None,
                        alternate_code: None,
                        alternate_name: None,
                    })
                    .collect::<Vec<_>>(),
                at,
            )
            .unwrap();
        let collection = writer.reader().unwrap().collection(cid).unwrap();
        let session = writer
            .start_session(cid, &spectro_store::device_snapshot(&state.identity), at)
            .unwrap();
        let clock = Arc::new(ManualClock::default());
        let (tx, _) = mpsc::channel();
        let (events, out) = mpsc::channel();
        let device = Arc::new(spectro_device_sim::DemoDevice::new(
            Arc::new(Silent),
            clock.clone(),
        ));
        let mut coordinator = Loop::new(device, clock.clone(), tx, events);
        coordinator.connection = Some(Connection {
            id: ConnectionId(1),
            operation: OperationId(2),
            state: Some(state.clone()),
        });
        coordinator.session = Some(Session {
            identity: state.identity.clone(),
            halted: false,
        });
        coordinator.capture = Some(Capture::new(collection, session, clock.now()).unwrap());
        // Exercise the operation's immutable binding independently of current queue selection.
        coordinator.scan = Some(OperationId(3));
        coordinator.scan_row = Some(1);
        coordinator.capture.as_mut().unwrap().current = Some(2);
        coordinator.event(DeviceEvent {
            connection_id: ConnectionId(1),
            operation_id: Some(OperationId(3)),
            kind: EventKind::Measured(spectro_device_sim::synthetic_result(&state, 0)),
        });
        assert!(matches!(
            out.recv().unwrap(),
            EngineEvent::Measurement { .. }
        ));
        assert_eq!(
            out.recv().unwrap(),
            EngineEvent::CaptureRefused {
                reason: CaptureReason::InvalidMeasurement
            }
        );
        assert_eq!(coordinator.capture.as_ref().unwrap().accepted(), 0);
    }
}

#[cfg(test)]
mod interactions_tests;
