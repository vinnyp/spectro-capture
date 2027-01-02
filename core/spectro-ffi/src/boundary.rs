//! Explicit value translation keeps UniFFI out of the device seam and engine.
mod capture;
mod interactions;
use capture::*;
pub use interactions::*;
use spectro_device as d;
use spectro_engine::coordinator as e;
use std::sync::Arc;

#[derive(Clone, Copy, Debug, uniffi::Enum)]
pub enum DeviceKind {
    Live,
    Simulated,
    Imported,
}
#[derive(Clone, Copy, Debug, uniffi::Enum)]
pub enum Transport {
    Bluetooth,
    Usb,
    Simulated,
}
#[derive(Clone, Copy, Debug, uniffi::Enum)]
pub enum CalibrationSignal {
    Due,
    NotDue,
    Unknown,
}
#[derive(Clone, Copy, Debug, uniffi::Enum)]
pub enum ScanMode {
    M0,
    M1,
    M2,
}
macro_rules! mapping {
    ($ty:ident, $($variant:ident),+) => {
        impl From<$ty> for d::$ty {fn from(v:$ty)->Self {match v { $($ty::$variant=>Self::$variant),+ }}}
        impl From<d::$ty> for $ty {fn from(v:d::$ty)->Self {match v { $(d::$ty::$variant=>Self::$variant),+ }}}
    };
}
mapping!(DeviceKind, Live, Simulated, Imported);
mapping!(Transport, Bluetooth, Usb, Simulated);
mapping!(CalibrationSignal, Due, NotDue, Unknown);
mapping!(ScanMode, M0, M1, M2);
// Preserve the seam's named unrecognized-device error across the foreign boundary.
#[allow(clippy::enum_variant_names)]
#[derive(Clone, Copy, Debug, uniffi::Error)]
pub enum DeviceError {
    Busy,
    StaleConnection,
    NotConnected,
    DeviceNotFound,
    ConnectionFailed,
    DeviceHeld,
    AmbientLightLeakage,
    TemperatureOutOfRange,
    CalibrationDrift,
    LowBattery,
    MalformedFrame,
    UnrecognizedDeviceError,
}
mapping!(
    DeviceError,
    Busy,
    StaleConnection,
    NotConnected,
    DeviceNotFound,
    ConnectionFailed,
    DeviceHeld,
    AmbientLightLeakage,
    TemperatureOutOfRange,
    CalibrationDrift,
    LowBattery,
    MalformedFrame,
    UnrecognizedDeviceError
);
impl std::fmt::Display for DeviceError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(d::DeviceError::from(*self).name())
    }
}
impl std::error::Error for DeviceError {}
impl From<uniffi::UnexpectedUniFFICallbackError> for DeviceError {
    fn from(_: uniffi::UnexpectedUniFFICallbackError) -> Self {
        Self::UnrecognizedDeviceError
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct DeviceIdentity {
    pub kind: DeviceKind,
    pub model: String,
    pub serial: Option<String>,
    pub firmware: Option<String>,
}
impl From<DeviceIdentity> for d::DeviceIdentity {
    fn from(v: DeviceIdentity) -> Self {
        Self {
            kind: v.kind.into(),
            model: v.model,
            serial: v.serial,
            firmware: v.firmware,
        }
    }
}
impl From<d::DeviceIdentity> for DeviceIdentity {
    fn from(v: d::DeviceIdentity) -> Self {
        Self {
            kind: v.kind.into(),
            model: v.model,
            serial: v.serial,
            firmware: v.firmware,
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct DiscoveryEntry {
    pub id: String,
    pub device_type: String,
    pub name: String,
    pub signal_strength: Option<i16>,
    pub transport: Transport,
}
impl From<DiscoveryEntry> for d::DiscoveryEntry {
    fn from(v: DiscoveryEntry) -> Self {
        Self {
            id: d::DeviceId(v.id),
            device_type: v.device_type,
            name: v.name,
            signal_strength: v.signal_strength,
            transport: v.transport.into(),
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct DeviceState {
    pub identity: DeviceIdentity,
    pub battery_percent: Option<u8>,
    pub calibration: CalibrationSignal,
    pub modes: Vec<ScanMode>,
}
impl From<DeviceState> for d::DeviceState {
    fn from(v: DeviceState) -> Self {
        Self {
            identity: v.identity.into(),
            battery_percent: v.battery_percent,
            calibration: v.calibration.into(),
            modes: v.modes.into_iter().map(Into::into).collect(),
        }
    }
}
impl From<d::DeviceState> for DeviceState {
    fn from(v: d::DeviceState) -> Self {
        Self {
            identity: v.identity.into(),
            battery_percent: v.battery_percent,
            calibration: v.calibration.into(),
            modes: v.modes.into_iter().map(Into::into).collect(),
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct Spectrum {
    pub start_nm: f64,
    pub step_nm: f64,
    pub reflectances: Vec<f64>,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct InstrumentColor {
    pub xyz: Vec<f64>,
    pub illuminant: String,
    pub observer: String,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct ModeReading {
    pub condition: ScanMode,
    pub spectrum: Option<Spectrum>,
    pub color: Option<InstrumentColor>,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct Measurement {
    pub identity: DeviceIdentity,
    pub modes: Vec<ModeReading>,
    pub raw_payload: Option<Vec<u8>>,
}
impl TryFrom<Measurement> for d::Measurement {
    type Error = d::DeviceError;
    fn try_from(v: Measurement) -> Result<Self, Self::Error> {
        let modes = v
            .modes
            .into_iter()
            .map(|m| {
                Ok(d::ModeReading {
                    condition: m.condition.into(),
                    spectrum: m
                        .spectrum
                        .map(|s| d::Spectrum::new(s.start_nm, s.step_nm, s.reflectances))
                        .transpose()?,
                    color: m
                        .color
                        .map(|c| {
                            Ok::<_, d::DeviceError>(d::InstrumentColor {
                                xyz: c
                                    .xyz
                                    .try_into()
                                    .map_err(|_| d::DeviceError::MalformedFrame)?,
                                illuminant: c.illuminant,
                                observer: c.observer,
                            })
                        })
                        .transpose()?,
                })
            })
            .collect::<Result<Vec<_>, Self::Error>>()?;
        Ok(Self {
            identity: v.identity.into(),
            modes,
            raw_payload: v.raw_payload,
        })
    }
}
impl From<d::Measurement> for Measurement {
    fn from(v: d::Measurement) -> Self {
        Self {
            identity: v.identity.into(),
            raw_payload: v.raw_payload,
            modes: v
                .modes
                .into_iter()
                .map(|m| ModeReading {
                    condition: m.condition.into(),
                    spectrum: m.spectrum.map(|s| Spectrum {
                        start_nm: s.start_nm(),
                        step_nm: s.step_nm(),
                        reflectances: s.reflectances().to_vec(),
                    }),
                    color: m.color.map(|c| InstrumentColor {
                        xyz: c.xyz.to_vec(),
                        illuminant: c.illuminant,
                        observer: c.observer,
                    }),
                })
                .collect(),
        }
    }
}
#[derive(Clone, Debug, uniffi::Enum)]
pub enum DeviceEventKind {
    Discovered { entry: DiscoveryEntry },
    Connected { state: DeviceState },
    Disconnected,
    State { state: DeviceState },
    Measured { measurement: Measurement },
    Failed { error: DeviceError },
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct DeviceEvent {
    pub connection: u64,
    pub operation: Option<u64>,
    pub kind: DeviceEventKind,
}
#[derive(uniffi::Object)]
pub struct DeviceEventSink {
    sink: Arc<dyn d::EventSink>,
}
#[uniffi::export]
impl DeviceEventSink {
    pub fn on_event(&self, event: DeviceEvent) {
        let kind = match event.kind {
            DeviceEventKind::Discovered { entry } => d::EventKind::Discovered(entry.into()),
            DeviceEventKind::Connected { state } => d::EventKind::Connected(state.into()),
            DeviceEventKind::Disconnected => d::EventKind::Disconnected,
            DeviceEventKind::State { state } => d::EventKind::State(state.into()),
            DeviceEventKind::Measured { measurement } => match measurement.try_into() {
                Ok(m) => d::EventKind::Measured(m),
                Err(e) => d::EventKind::Failed(e),
            },
            DeviceEventKind::Failed { error } => d::EventKind::Failed(error.into()),
        };
        self.sink.on_event(d::DeviceEvent {
            connection_id: d::ConnectionId(event.connection),
            operation_id: event.operation.map(d::OperationId),
            kind,
        });
    }
}
#[uniffi::export(with_foreign)]
pub trait ForeignDevice: Send + Sync {
    fn discover(
        &self,
        connection: u64,
        operation: u64,
        sink: Arc<DeviceEventSink>,
    ) -> Result<(), DeviceError>;
    fn stop_discovery(&self, connection: u64, operation: u64) -> Result<(), DeviceError>;
    fn connect(
        &self,
        connection: u64,
        operation: u64,
        device: String,
        sink: Arc<DeviceEventSink>,
    ) -> Result<(), DeviceError>;
    fn disconnect(&self, connection: u64, operation: u64) -> Result<(), DeviceError>;
    fn read_state(&self, connection: u64, operation: u64) -> Result<(), DeviceError>;
    fn measure(&self, connection: u64, operation: u64) -> Result<(), DeviceError>;
    fn cancel(&self, connection: u64, operation: u64) -> Result<(), DeviceError>;
}
struct Adapter {
    device: Arc<dyn ForeignDevice>,
    sink: Arc<DeviceEventSink>,
}
impl Adapter {
    fn invoke(&self, f: impl FnOnce() -> Result<(), DeviceError>) -> Result<(), d::DeviceError> {
        std::panic::catch_unwind(std::panic::AssertUnwindSafe(f))
            .unwrap_or(Err(DeviceError::UnrecognizedDeviceError))
            .map_err(Into::into)
    }
}
impl d::SpectroDevice for Adapter {
    fn discover(&self, c: d::ConnectionId, o: d::OperationId) -> Result<(), d::DeviceError> {
        self.invoke(|| self.device.discover(c.0, o.0, self.sink.clone()))
    }
    fn stop_discovery(&self, c: d::ConnectionId, o: d::OperationId) -> Result<(), d::DeviceError> {
        self.invoke(|| self.device.stop_discovery(c.0, o.0))
    }
    fn connect(
        &self,
        c: d::ConnectionId,
        o: d::OperationId,
        device: d::DeviceId,
    ) -> Result<(), d::DeviceError> {
        self.invoke(|| self.device.connect(c.0, o.0, device.0, self.sink.clone()))
    }
    fn disconnect(&self, c: d::ConnectionId, o: d::OperationId) -> Result<(), d::DeviceError> {
        self.invoke(|| self.device.disconnect(c.0, o.0))
    }
    fn read_state(&self, c: d::ConnectionId, o: d::OperationId) -> Result<(), d::DeviceError> {
        self.invoke(|| self.device.read_state(c.0, o.0))
    }
    fn measure(&self, c: d::ConnectionId, o: d::OperationId) -> Result<(), d::DeviceError> {
        self.invoke(|| self.device.measure(c.0, o.0))
    }
    fn cancel(&self, c: d::ConnectionId, o: d::OperationId) -> Result<(), d::DeviceError> {
        self.invoke(|| self.device.cancel(c.0, o.0))
    }
}
#[derive(Clone, Copy, Debug, uniffi::Enum)]
pub enum Initiator {
    User,
    Background,
}
#[derive(Clone, Copy, Debug, uniffi::Enum)]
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
impl From<e::Rejection> for Rejection {
    fn from(v: e::Rejection) -> Self {
        match v {
            e::Rejection::Paused => Self::Paused,
            e::Rejection::StaleRow => Self::StaleRow,
            e::Rejection::NotInReview => Self::NotInReview,
            e::Rejection::NoSuchRow => Self::NoSuchRow,
            e::Rejection::AlreadyPaused => Self::AlreadyPaused,
            e::Rejection::NotPaused => Self::NotPaused,
            e::Rejection::ScanInFlight => Self::ScanInFlight,
            e::Rejection::SetWaiting => Self::SetWaiting,
            e::Rejection::NothingToSave => Self::NothingToSave,
            e::Rejection::NoSuchSample => Self::NoSuchSample,
            e::Rejection::Saving => Self::Saving,
            e::Rejection::Complete => Self::Complete,
            e::Rejection::Quitting => Self::Quitting,
            e::Rejection::Starting => Self::Starting,
            e::Rejection::NeedsReopen => Self::NeedsReopen,
            e::Rejection::EndNotSaved => Self::EndNotSaved,
            e::Rejection::NoSession => Self::NoSession,
            e::Rejection::SessionHalted => Self::SessionHalted,
            e::Rejection::NotConnected => Self::NotConnected,
            e::Rejection::SerialUnknown => Self::SerialUnknown,
            e::Rejection::SessionAlreadyStarted => Self::SessionAlreadyStarted,
            e::Rejection::ConnectionInProgress => Self::ConnectionInProgress,
            e::Rejection::ExplicitSwitchRequired => Self::ExplicitSwitchRequired,
        }
    }
}
#[derive(Clone, Copy, Debug, uniffi::Enum)]
pub enum HaltCause {
    Disconnected,
    Save,
    FileMoved,
    FileChanged,
    InvalidMeasurement,
    DeviceNotResponding,
    Device { error: DeviceError },
}
#[derive(Clone, Copy, Debug, uniffi::Enum)]
pub enum ConnectionFailure {
    SessionDeviceMismatch,
    Device { error: DeviceError },
    DeviceCallLimit,
}
#[derive(Clone, Debug, uniffi::Enum)]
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
        place: CapturePlace,
        current_row: Option<i64>,
        paused: bool,
    },
    ReviewListChanged {
        rows: Vec<SetAsideRow>,
    },
    FlagUnchanged {
        row: i64,
        reason: FlagUnchangedReason,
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
        collection: Collection,
        rows: Vec<LoadedRow>,
        resume_available: bool,
    },
    PreflightReport {
        report: PreflightReport,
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
    QuitCancelled,

    Connecting {
        connection: u64,
        operation: u64,
    },
    ConnectSuperseded {
        connection: u64,
    },
    Connected {
        connection: u64,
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
        connection: u64,
        operation: u64,
    },
    TriggerRejected {
        reason: Rejection,
    },
    CommandRejected {
        reason: Rejection,
    },
    Measurement {
        connection: u64,
        operation: u64,
        value: Measurement,
    },
    Halted {
        cause: HaltCause,
    },
    StaleResult {
        connection: u64,
        operation: Option<u64>,
    },
    Fatal,
    Shutdown,
}
impl From<e::EngineEvent> for EngineEvent {
    fn from(v: e::EngineEvent) -> Self {
        match v {
            e::EngineEvent::InteractionsAnswered { number, refusal } => {
                Self::InteractionsAnswered {
                    number,
                    refusal: refusal.map(Into::into),
                }
            }
            e::EngineEvent::FileReady { path, collections } => Self::FileReady {
                path,
                collections: collections.into_iter().map(Into::into).collect(),
            },
            e::EngineEvent::FileRefused { path, reason } => Self::FileRefused {
                path,
                reason: reason.into(),
            },
            e::EngineEvent::CreateRefused { reason } => Self::CreateRefused {
                reason: reason.into(),
            },
            e::EngineEvent::CollectionCreated { id } => Self::CollectionCreated { id },
            e::EngineEvent::CollectionRefused { reason } => Self::CollectionRefused {
                reason: reason.into(),
            },
            e::EngineEvent::CollectionLoaded {
                collection,
                rows,
                resume_available,
            } => Self::CollectionLoaded {
                collection: collection.into(),
                rows: rows.into_iter().map(Into::into).collect(),
                resume_available,
            },
            e::EngineEvent::PreflightReport { report } => Self::PreflightReport {
                report: report.into(),
            },
            e::EngineEvent::CaptureStarted {
                session,
                collection,
                resumed,
                current_row,
                samples_needed,
            } => Self::CaptureStarted {
                session,
                collection,
                resumed,
                current_row,
                samples_needed,
            },
            e::EngineEvent::CaptureRefused { reason } => Self::CaptureRefused {
                reason: reason.into(),
            },
            e::EngineEvent::SampleAccepted {
                row,
                index,
                color,
                accepted,
                needed,
            } => Self::SampleAccepted {
                row,
                index,
                color: color.into(),
                accepted,
                needed,
            },
            e::EngineEvent::SampleRetaken {
                row,
                index,
                accepted,
                needed,
            } => Self::SampleRetaken {
                row,
                index,
                accepted,
                needed,
            },
            e::EngineEvent::SamplesDiscarded { row, count, reason } => Self::SamplesDiscarded {
                row,
                count,
                reason: reason.into(),
            },
            e::EngineEvent::SavingRow { row } => Self::SavingRow { row },
            e::EngineEvent::RowSaved {
                row,
                color,
                spread,
                next_row,
            } => Self::RowSaved {
                row,
                color: color.into(),
                spread,
                next_row,
            },
            e::EngineEvent::SaveRefused {
                row,
                cause,
                outcome,
            } => Self::SaveRefused {
                row,
                cause: cause.into(),
                outcome: outcome.into(),
            },
            e::EngineEvent::CaptureComplete {
                collection,
                captured,
                elapsed_ms,
                chain_captured,
            } => Self::CaptureComplete {
                collection,
                captured,
                elapsed_ms,
                chain_captured,
            },
            e::EngineEvent::ReadyToQuit => Self::ReadyToQuit,
            e::EngineEvent::QuitCancelled => Self::QuitCancelled,
            e::EngineEvent::Connecting {
                connection,
                operation,
            } => Self::Connecting {
                connection: connection.0,
                operation: operation.0,
            },
            e::EngineEvent::ConnectSuperseded { connection } => Self::ConnectSuperseded {
                connection: connection.0,
            },
            e::EngineEvent::Connected { connection, state } => Self::Connected {
                connection: connection.0,
                state: state.into(),
            },
            e::EngineEvent::ConnectionFailed { error } => Self::ConnectionFailed {
                error: match error {
                    e::ConnectionFailure::Device(e) => {
                        ConnectionFailure::Device { error: e.into() }
                    }
                    e::ConnectionFailure::SessionDeviceMismatch => {
                        ConnectionFailure::SessionDeviceMismatch
                    }
                    e::ConnectionFailure::DeviceCallLimit => ConnectionFailure::DeviceCallLimit,
                },
            },
            e::EngineEvent::ReleaseFailed { error } => Self::ReleaseFailed {
                error: error.into(),
            },
            e::EngineEvent::Disconnected => Self::Disconnected,
            e::EngineEvent::SessionStarted { identity } => Self::SessionStarted {
                identity: identity.into(),
            },
            e::EngineEvent::SessionEnded => Self::SessionEnded,
            e::EngineEvent::TriggerAccepted {
                connection,
                operation,
            } => Self::TriggerAccepted {
                connection: connection.0,
                operation: operation.0,
            },
            e::EngineEvent::TriggerRejected { reason } => Self::TriggerRejected {
                reason: reason.into(),
            },
            e::EngineEvent::CommandRejected { reason } => Self::CommandRejected {
                reason: reason.into(),
            },
            e::EngineEvent::Measurement {
                connection,
                operation,
                value,
            } => Self::Measurement {
                connection: connection.0,
                operation: operation.0,
                value: value.into(),
            },
            e::EngineEvent::Halted { cause } => Self::Halted {
                cause: match cause {
                    e::HaltCause::Disconnected => HaltCause::Disconnected,
                    e::HaltCause::Save => HaltCause::Save,
                    e::HaltCause::FileMoved => HaltCause::FileMoved,
                    e::HaltCause::FileChanged => HaltCause::FileChanged,
                    e::HaltCause::InvalidMeasurement => HaltCause::InvalidMeasurement,
                    e::HaltCause::DeviceNotResponding => HaltCause::DeviceNotResponding,
                    e::HaltCause::Device(e) => HaltCause::Device { error: e.into() },
                },
            },
            e::EngineEvent::StaleResult {
                connection,
                operation,
            } => Self::StaleResult {
                connection: connection.0,
                operation: operation.map(|o| o.0),
            },
            e::EngineEvent::Fatal => Self::Fatal,
            e::EngineEvent::Shutdown => Self::Shutdown,
            e::EngineEvent::CommandAnswered { number, rejection } => Self::CommandAnswered {
                number,
                rejection: rejection.map(Into::into),
            },
            e::EngineEvent::CaptureStateChanged {
                place,
                current_row,
                paused,
            } => Self::CaptureStateChanged {
                place: place.into(),
                current_row,
                paused,
            },
            e::EngineEvent::ReviewListChanged { rows } => Self::ReviewListChanged {
                rows: rows.into_iter().map(Into::into).collect(),
            },
            e::EngineEvent::FlagUnchanged { row, reason } => Self::FlagUnchanged {
                row,
                reason: reason.into(),
            },
            e::EngineEvent::SessionSummary {
                collection,
                captured,
                elapsed_ms,
                chain_captured,
            } => Self::SessionSummary {
                collection,
                captured,
                elapsed_ms,
                chain_captured,
            },
        }
    }
}
#[uniffi::export(with_foreign)]
pub trait EngineListener: Send + Sync {
    fn on_event(&self, event: EngineEvent);
}
struct Listener(Arc<dyn EngineListener>);
impl e::EngineSink for Listener {
    fn on_event(&self, event: e::EngineEvent) {
        self.0.on_event(event.into());
    }
}
#[derive(Debug, uniffi::Error)]
pub enum EngineError {
    Shutdown,
    Fatal,
}
impl From<e::EngineError> for EngineError {
    fn from(v: e::EngineError) -> Self {
        match v {
            e::EngineError::Shutdown => Self::Shutdown,
            e::EngineError::Fatal => Self::Fatal,
        }
    }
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
#[derive(uniffi::Object)]
pub struct CaptureEngine {
    engine: e::Engine,
}
impl CaptureEngine {
    fn create(
        device: Arc<dyn ForeignDevice>,
        listener: Arc<dyn EngineListener>,
        clock: Arc<dyn d::Clock>,
    ) -> Self {
        Self {
            engine: e::Engine::new(clock, Arc::new(Listener(listener)), move |sink| {
                Arc::new(Adapter {
                    device,
                    sink: Arc::new(DeviceEventSink { sink }),
                })
            }),
        }
    }
}
#[uniffi::export]
impl CaptureEngine {
    #[uniffi::constructor]
    pub fn new(device: Arc<dyn ForeignDevice>, listener: Arc<dyn EngineListener>) -> Self {
        Self::create(device, listener, Arc::new(d::RealClock::default()))
    }
    pub fn connect(&self, device: String, initiator: Initiator) -> Result<(), EngineError> {
        self.engine
            .connect(
                d::DeviceId(device),
                match initiator {
                    Initiator::User => e::Initiator::User,
                    Initiator::Background => e::Initiator::Background,
                },
            )
            .map_err(Into::into)
    }
    pub fn disconnect(&self) -> Result<(), EngineError> {
        self.engine.disconnect().map_err(Into::into)
    }
    pub fn start_capture(&self, collection: i64, facts: ShellFacts) -> Result<(), EngineError> {
        self.engine
            .start_capture(collection, facts.into())
            .map_err(Into::into)
    }
    pub fn create_file(&self, path: String, lock: String) -> Result<(), EngineError> {
        self.engine.create_file(path, lock).map_err(Into::into)
    }
    pub fn open_file(&self, path: String, lock: String) -> Result<(), EngineError> {
        self.engine.open_file(path, lock).map_err(Into::into)
    }
    pub fn list_collections(&self) -> Result<(), EngineError> {
        self.engine.list_collections().map_err(Into::into)
    }
    pub fn load_collection(&self, id: i64) -> Result<(), EngineError> {
        self.engine.load_collection(id).map_err(Into::into)
    }
    pub fn create_collection(&self, name: String, rows: Vec<NewItem>) -> Result<(), EngineError> {
        self.engine
            .create_collection(name, rows.into_iter().map(Into::into).collect())
            .map_err(Into::into)
    }
    pub fn system_will_sleep(&self) -> Result<(), EngineError> {
        self.engine.system_will_sleep().map_err(Into::into)
    }
    pub fn prepare_to_quit(&self) -> Result<(), EngineError> {
        self.engine.prepare_to_quit().map_err(Into::into)
    }
    #[uniffi::constructor]
    pub fn demo(listener: Arc<dyn EngineListener>) -> Self {
        Self {
            engine: e::Engine::demo(
                Arc::new(d::RealClock::default()),
                Arc::new(Listener(listener)),
            ),
        }
    }
    /// Use the same monotonically increasing number source as `command`.
    /// Keep entries until `InteractionsAnswered` confirms the write.
    pub fn record_interactions(
        &self,
        number: u64,
        entries: Vec<Interaction>,
    ) -> Result<(), EngineError> {
        self.engine
            .record_interactions(number, entries.into_iter().map(Into::into).collect())
            .map_err(Into::into)
    }
    pub fn command(&self, number: u64, command: CaptureCommand) -> Result<(), EngineError> {
        self.engine
            .command(number, command.into())
            .map_err(Into::into)
    }
    pub fn shutdown(&self) -> Result<(), EngineError> {
        self.engine.shutdown().map_err(Into::into)
    }
}
#[cfg(feature = "test-controls")]
mod controls {
    use super::*;
    use std::time::Duration;
    #[uniffi::export(with_foreign)]
    pub trait ClockTask: Send + Sync {
        fn run(&self);
    }
    #[derive(Default)]
    struct ObservedClock {
        manual: d::ManualClock,
        scheduled: std::sync::atomic::AtomicU64,
    }
    impl d::Clock for ObservedClock {
        fn now(&self) -> Duration {
            d::Clock::now(&self.manual)
        }
        fn utc_now(&self) -> String {
            d::Clock::utc_now(&self.manual)
        }
        fn schedule(&self, delay: Duration, task: d::Scheduled) {
            d::Clock::schedule(&self.manual, delay, task);
            self.scheduled
                .fetch_add(1, std::sync::atomic::Ordering::Release);
        }
    }
    #[derive(Default, uniffi::Object)]
    pub struct TestClock {
        clock: Arc<ObservedClock>,
    }
    #[uniffi::export]
    impl TestClock {
        #[uniffi::constructor]
        pub fn new() -> Self {
            Self::default()
        }
        pub fn advance(&self, nanoseconds: u64) {
            self.clock.manual.advance(Duration::from_nanos(nanoseconds));
        }
        pub fn scheduled_tasks(&self) -> u64 {
            self.clock
                .scheduled
                .load(std::sync::atomic::Ordering::Acquire)
        }
        pub fn schedule(&self, nanoseconds: u64, task: Arc<dyn ClockTask>) {
            d::Clock::schedule(
                self.clock.as_ref(),
                Duration::from_nanos(nanoseconds),
                Box::new(move || task.run()),
            );
        }
    }
    #[uniffi::export]
    impl CaptureEngine {
        #[uniffi::constructor]
        pub fn demo_with_test_clock(
            listener: Arc<dyn EngineListener>,
            clock: Arc<TestClock>,
        ) -> Self {
            Self {
                engine: e::Engine::demo(clock.clock.clone(), Arc::new(Listener(listener))),
            }
        }
        #[uniffi::constructor]
        pub fn with_test_clock(
            device: Arc<dyn ForeignDevice>,
            listener: Arc<dyn EngineListener>,
            clock: Arc<TestClock>,
        ) -> Self {
            Self::create(device, listener, clock.clock.clone())
        }
    }
    #[uniffi::export]
    pub fn run_device_conformance(
        device: Arc<dyn ForeignDevice>,
        clock: Arc<TestClock>,
        cycle_nanoseconds: u64,
    ) -> bool {
        std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            d::conformance::run_with_advance(
                Duration::from_nanos(cycle_nanoseconds),
                move |sink| {
                    Arc::new(Adapter {
                        device,
                        sink: Arc::new(DeviceEventSink { sink }),
                    })
                },
                |by| clock.clock.manual.advance(by),
            )
        }))
        .is_ok()
    }
}

#[cfg(test)]
mod capture_boundary_tests {
    use super::*;
    #[test]
    fn forwards_numbered_answers_and_discard_counts() {
        let answer: EngineEvent = e::EngineEvent::CommandAnswered {
            number: 92,
            rejection: Some(e::Rejection::Paused),
        }
        .into();
        assert!(matches!(
            answer,
            EngineEvent::CommandAnswered {
                number: 92,
                rejection: Some(Rejection::Paused)
            }
        ));
        let discard: EngineEvent = e::EngineEvent::SamplesDiscarded {
            row: 7,
            count: 2,
            reason: e::DiscardReason::Paused,
        }
        .into();
        assert!(matches!(
            discard,
            EngineEvent::SamplesDiscarded {
                row: 7,
                count: 2,
                reason: DiscardReason::Paused
            }
        ));
    }
}
