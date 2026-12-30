//! Nonblocking device contract. IDs are supplied by the connection authority.
#![forbid(unsafe_code)]

use std::sync::Mutex;
use std::time::Duration;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct ConnectionId(pub u64);
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct OperationId(pub u64);
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceId(pub String);
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeviceKind {
    Live,
    Simulated,
    Imported,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Transport {
    Bluetooth,
    Usb,
    Simulated,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DiscoveryEntry {
    pub id: DeviceId,
    pub device_type: String,
    pub name: String,
    pub signal_strength: Option<i16>,
    pub transport: Transport,
}
impl DiscoveryEntry {
    pub fn display_name(&self, identity: Option<&DeviceIdentity>) -> String {
        identity
            .and_then(DeviceIdentity::display_name)
            .unwrap_or_else(|| self.provisional_name())
    }
    pub fn provisional_name(&self) -> String {
        // The always-present Demo picker entry has prescribed copy (Device R6.1).
        if self.transport == Transport::Simulated {
            return self.name.clone();
        }
        let transport = match self.transport {
            Transport::Bluetooth => "Bluetooth",
            Transport::Usb => "USB",
            Transport::Simulated => "Simulated",
        };
        format!("{} — {transport}", self.name)
    }
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceIdentity {
    pub kind: DeviceKind,
    pub model: String,
    pub serial: Option<String>,
    pub firmware: Option<String>,
}
impl DeviceIdentity {
    /// Transport handles and firmware can change without changing the instrument.
    pub fn same_device(&self, other: &Self) -> bool {
        self.serial.is_some()
            && self.serial == other.serial
            && self.kind == other.kind
            && self.model == other.model
    }

    /// Before serial acquisition the caller must use the discovery entry's provisional name.
    pub fn display_name(&self) -> Option<String> {
        let model = if self.kind == DeviceKind::Simulated {
            "Demo Device"
        } else {
            &self.model
        };
        self.serial
            .as_ref()
            .map(|serial| format!("{model} ({serial})"))
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CalibrationSignal {
    Due,
    NotDue,
    Unknown,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScanMode {
    M0,
    M1,
    M2,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceState {
    pub identity: DeviceIdentity,
    pub battery_percent: Option<u8>,
    pub calibration: CalibrationSignal,
    pub modes: Vec<ScanMode>,
}
#[derive(Clone, Debug, PartialEq)]
pub struct Spectrum {
    start_nm: f64,
    step_nm: f64,
    reflectances: Vec<f64>,
}
impl Spectrum {
    pub fn new(start_nm: f64, step_nm: f64, reflectances: Vec<f64>) -> Result<Self, DeviceError> {
        if !start_nm.is_finite()
            || start_nm <= 0.0
            || !step_nm.is_finite()
            || step_nm <= 0.0
            || reflectances.is_empty()
            || reflectances.iter().any(|v| !v.is_finite())
        {
            return Err(DeviceError::MalformedFrame);
        }
        Ok(Self {
            start_nm,
            step_nm,
            reflectances,
        })
    }
    pub fn start_nm(&self) -> f64 {
        self.start_nm
    }
    pub fn step_nm(&self) -> f64 {
        self.step_nm
    }
    pub fn reflectances(&self) -> &[f64] {
        &self.reflectances
    }
}
#[derive(Clone, Debug, PartialEq)]
pub struct InstrumentColor {
    pub xyz: [f64; 3],
    pub illuminant: String,
    pub observer: String,
}
#[derive(Clone, Debug, PartialEq)]
pub struct ModeReading {
    pub condition: ScanMode,
    pub spectrum: Option<Spectrum>,
    /// Instrument-supplied values when curves are unavailable; never fabricated from absent data.
    pub color: Option<InstrumentColor>,
}
#[derive(Clone, Debug, PartialEq)]
pub struct Measurement {
    pub identity: DeviceIdentity,
    pub modes: Vec<ModeReading>,
    pub raw_payload: Option<Vec<u8>>,
}

// Keep the vocabulary closed: adapters translate unknown vendor cases to UnrecognizedDeviceError.
macro_rules! errors {
    ($($name:ident => $label:literal),+ $(,)?) => {
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum DeviceError { $($name),+ }
        impl DeviceError {
            pub const ALL: &'static [Self] = &[$(Self::$name),+];
            pub fn name(self) -> &'static str {
                match self { $(Self::$name => $label),+ }
            }
        }
    }
}
errors!(
    Busy => "device busy",
    StaleConnection => "stale connection",
    NotConnected => "device not connected",
    DeviceNotFound => "device not found",
    ConnectionFailed => "connection failed",
    DeviceHeld => "device held by another app",
    AmbientLightLeakage => "ambient light leakage",
    TemperatureOutOfRange => "out-of-range temperature",
    CalibrationDrift => "measurement-time calibration drift",
    LowBattery => "low battery",
    MalformedFrame => "malformed frame",
    UnrecognizedDeviceError => "unrecognized device error",
);
impl std::fmt::Display for DeviceError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(self.name())
    }
}
impl std::error::Error for DeviceError {}

#[derive(Clone, Debug, PartialEq)]
pub enum EventKind {
    Discovered(DiscoveryEntry),
    Connected(DeviceState),
    Disconnected,
    State(DeviceState),
    Measured(Measurement),
    Failed(DeviceError),
}
#[derive(Clone, Debug, PartialEq)]
pub struct DeviceEvent {
    pub connection_id: ConnectionId,
    pub operation_id: Option<OperationId>,
    pub kind: EventKind,
}
pub trait EventSink: Send + Sync {
    fn on_event(&self, event: DeviceEvent);
}

/// Errors mean the request was not started. Accepted requests report asynchronously.
/// Cancellation emits nothing. Disconnect emits Disconnected and suppresses pending successes.
/// Callers must allocate fresh IDs: a previous connection's IDs are never reused.
/// Cancellation removes pending delivery; an already claimed callback may finish with its
/// original IDs. Consumers still reject stale IDs at their own event boundary.
pub trait SpectroDevice: Send + Sync {
    fn discover(&self, connection: ConnectionId, operation: OperationId)
    -> Result<(), DeviceError>;
    fn stop_discovery(
        &self,
        connection: ConnectionId,
        operation: OperationId,
    ) -> Result<(), DeviceError>;
    fn connect(
        &self,
        connection: ConnectionId,
        operation: OperationId,
        device: DeviceId,
    ) -> Result<(), DeviceError>;
    fn disconnect(
        &self,
        connection: ConnectionId,
        operation: OperationId,
    ) -> Result<(), DeviceError>;
    fn read_state(
        &self,
        connection: ConnectionId,
        operation: OperationId,
    ) -> Result<(), DeviceError>;
    fn measure(&self, connection: ConnectionId, operation: OperationId) -> Result<(), DeviceError>;
    fn cancel(&self, connection: ConnectionId, operation: OperationId) -> Result<(), DeviceError>;
}

pub type Scheduled = Box<dyn FnOnce() + Send>;
/// Schedulers enqueue even zero-delay work; they must never invoke it inline.
pub trait Clock: Send + Sync {
    fn now(&self) -> Duration {
        static EPOCH: std::sync::OnceLock<std::time::Instant> = std::sync::OnceLock::new();
        EPOCH.get_or_init(std::time::Instant::now).elapsed()
    }
    fn utc_now(&self) -> String {
        utc_timestamp(
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .expect("system clock predates Unix epoch"),
        )
    }
    fn schedule(&self, delay: Duration, task: Scheduled);
}

/// A single timer worker for the app. Dropping the clock stops it without waiting on callbacks.
pub struct RealClock {
    sender: std::sync::mpsc::Sender<(std::time::Instant, Scheduled)>,
}
impl Default for RealClock {
    fn default() -> Self {
        let (sender, receiver) = std::sync::mpsc::channel::<(std::time::Instant, Scheduled)>();
        std::thread::Builder::new()
            .name("demo-device-clock".into())
            .spawn(move || {
                let mut pending: Vec<(std::time::Instant, Scheduled)> = Vec::new();
                loop {
                    pending.sort_by_key(|entry| entry.0);
                    let received = if let Some(first) = pending.first() {
                        receiver.recv_timeout(
                            first.0.saturating_duration_since(std::time::Instant::now()),
                        )
                    } else {
                        match receiver.recv() {
                            Ok(task) => {
                                pending.push(task);
                                continue;
                            }
                            Err(_) => break,
                        }
                    };
                    match received {
                        Ok(task) => pending.push(task),
                        Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {
                            let (_, task) = pending.remove(0);
                            task();
                        }
                        Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => break,
                    }
                }
            })
            .expect("could not start device clock");
        Self { sender }
    }
}
impl Clock for RealClock {
    fn schedule(&self, delay: Duration, task: Scheduled) {
        self.sender
            .send((std::time::Instant::now() + delay, task))
            .unwrap_or_else(|_| panic!("device clock worker stopped"));
    }
}

// Gregorian civil date from Unix days; no platform calendar or timezone state.
fn utc_timestamp(since_epoch: Duration) -> String {
    let seconds = since_epoch.as_secs();
    let z = i128::from(seconds / 86_400) + 719_468;
    let era = z / 146_097;
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let year = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = mp + if mp < 10 { 3 } else { -9 };
    let year = year + i128::from(month <= 2);
    let time = seconds % 86_400;
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}.{:03}Z",
        time / 3600,
        time / 60 % 60,
        time % 60,
        since_epoch.subsec_millis()
    )
}

#[derive(Default)]
struct Timeline {
    now: Duration,
    tasks: Vec<(Duration, u64, Scheduled)>,
    next: u64,
}
/// Deterministic scheduler; advances execute callbacks outside its lock, including newly queued work.
#[derive(Default)]
pub struct ManualClock(Mutex<Timeline>);
impl Clock for ManualClock {
    fn now(&self) -> Duration {
        self.0.lock().unwrap().now
    }
    fn utc_now(&self) -> String {
        utc_timestamp(self.now())
    }
    fn schedule(&self, delay: Duration, task: Scheduled) {
        let mut timeline = self.0.lock().unwrap();
        let deadline = timeline.now + delay;
        let next = timeline.next;
        timeline.next += 1;
        timeline.tasks.push((deadline, next, task));
    }
}
impl ManualClock {
    pub fn advance(&self, by: Duration) {
        let target = self.0.lock().unwrap().now + by;
        loop {
            let task = {
                let mut timeline = self.0.lock().unwrap();
                timeline.tasks.sort_by_key(|entry| (entry.0, entry.1));
                if timeline
                    .tasks
                    .first()
                    .is_some_and(|entry| entry.0 <= target)
                {
                    let (deadline, _, task) = timeline.tasks.remove(0);
                    timeline.now = deadline;
                    Some(task)
                } else {
                    timeline.now = target;
                    None
                }
            };
            match task {
                Some(task) => task(),
                None => break,
            }
        }
    }
}

/// Reusable hardware-free seam checks. Live runners can adapt the clock-driving closure.
#[cfg(feature = "conformance")]
pub mod conformance {
    use super::*;
    use std::sync::Arc;
    pub const SUITE_ID: &str = "spectro-device/slice-1/v1";

    #[derive(Default)]
    struct Events(Mutex<Vec<DeviceEvent>>);
    impl EventSink for Events {
        fn on_event(&self, event: DeviceEvent) {
            self.0.lock().unwrap().push(event);
        }
    }
    pub fn run(
        cycle: Duration,
        factory: impl FnOnce(Arc<dyn EventSink>, Arc<ManualClock>) -> Arc<dyn SpectroDevice>,
    ) {
        let clock = Arc::new(ManualClock::default());
        run_with_advance(
            cycle,
            |sink| factory(sink, clock.clone()),
            |by| clock.advance(by),
        );
    }
    /// Factories supply a ready-to-discover subject. Advance must drain events up to the deadline.
    pub fn run_with_advance(
        cycle: Duration,
        factory: impl FnOnce(Arc<dyn EventSink>) -> Arc<dyn SpectroDevice>,
        advance: impl Fn(Duration),
    ) {
        let events = Arc::new(Events::default());
        let device = factory(events.clone());
        let connection = ConnectionId(1);
        device.discover(connection, OperationId(1)).unwrap();
        assert!(
            events.0.lock().unwrap().is_empty(),
            "discovery must not call the sink inline"
        );
        advance(Duration::ZERO);
        let entry = {
            let mut discovered = events.0.lock().unwrap();
            let first = discovered
                .first()
                .expect("expected at least one discovery entry")
                .clone();
            for event in discovered.drain(..) {
                assert_eq!(event.connection_id, connection);
                assert_eq!(event.operation_id, Some(OperationId(1)));
                assert!(matches!(event.kind, EventKind::Discovered(_)));
            }
            let EventKind::Discovered(entry) = first.kind else {
                panic!("expected discovery")
            };
            entry
        };
        device.stop_discovery(connection, OperationId(1)).unwrap();
        assert!(
            device.read_state(connection, OperationId(2)).is_err(),
            "identity must not be available before connect"
        );
        device
            .connect(connection, OperationId(2), entry.id)
            .unwrap();
        advance(Duration::ZERO);
        let state = match events.0.lock().unwrap().remove(0).kind {
            EventKind::Connected(state) => state,
            _ => panic!("expected connected"),
        };
        assert!(state.identity.serial.is_some());
        device.measure(connection, OperationId(3)).unwrap();
        assert_eq!(
            device.measure(connection, OperationId(4)),
            Err(DeviceError::Busy)
        );
        assert!(
            events.0.lock().unwrap().is_empty(),
            "measurement must not complete instantly"
        );
        advance(
            cycle
                .checked_sub(Duration::from_nanos(1))
                .expect("scan cycle must be nonzero"),
        );
        assert!(events.0.lock().unwrap().is_empty());
        advance(Duration::from_nanos(1));
        let event = {
            let mut received = events.0.lock().unwrap();
            assert_eq!(received.len(), 1);
            received.remove(0)
        };
        assert_eq!(event.connection_id, connection);
        assert_eq!(event.operation_id, Some(OperationId(3)));
        let EventKind::Measured(result) = event.kind else {
            panic!("expected measurement")
        };
        assert_eq!(result.identity, state.identity);
        assert_eq!(result.modes.len(), state.modes.len());
        for declared in &state.modes {
            assert_eq!(
                result
                    .modes
                    .iter()
                    .filter(|mode| mode.condition == *declared)
                    .count(),
                1
            );
        }
        for mode in result.modes {
            if let Some(spectrum) = mode.spectrum {
                assert!(spectrum.reflectances().iter().all(|v| v.is_finite()));
            } else {
                assert!(
                    mode.color.is_some(),
                    "non-spectral readings retain instrument values"
                );
            }
        }
        advance(cycle);
        assert!(
            events.0.lock().unwrap().is_empty(),
            "one accepted request delivers only once"
        );
        device.measure(connection, OperationId(5)).unwrap();
        device.cancel(connection, OperationId(5)).unwrap();
        advance(cycle);
        assert!(
            events.0.lock().unwrap().is_empty(),
            "cancelled operation delivered a result"
        );
        device.measure(connection, OperationId(6)).unwrap();
        device.disconnect(connection, OperationId(7)).unwrap();
        advance(cycle);
        let received = events.0.lock().unwrap();
        assert_eq!(received.len(), 1);
        assert_eq!(
            received[0],
            DeviceEvent {
                connection_id: connection,
                operation_id: Some(OperationId(7)),
                kind: EventKind::Disconnected
            }
        );
        assert_eq!(
            device.measure(connection, OperationId(8)),
            Err(DeviceError::StaleConnection)
        );
    }
}
