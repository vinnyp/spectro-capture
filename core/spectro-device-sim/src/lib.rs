//! Generated spectra only. No instrument data or vendor SDK is used here.
#![forbid(unsafe_code)]

use spectro_device::*;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// Consecutive samples of one plainly synthetic color.
pub const DEMO_SCANS_PER_COLOR: u64 = 3;
/// Provisional dogfood pacing; replace only when the hardware timing question closes.
pub const DEMO_SCAN_CYCLE: Duration = Duration::from_millis(1500);
pub const DEMO_PICKER_NAME: &str = "Demo Device (simulated — no instrument)";
pub const DEMO_HELPER_TEXT: &str =
    "For trying the app and for contributors. Readings are generated, not measured.";

pub fn demo_state() -> DeviceState {
    DeviceState {
        identity: DeviceIdentity {
            kind: DeviceKind::Simulated,
            model: "Demo Device".into(),
            serial: Some("DEMO-0001".into()),
            firmware: Some("synthetic-1".into()),
        },
        battery_percent: Some(100),
        calibration: CalibrationSignal::NotDue,
        modes: vec![ScanMode::M0, ScanMode::M1, ScanMode::M2],
    }
}
fn discovery() -> Vec<DiscoveryEntry> {
    vec![DiscoveryEntry {
        id: DeviceId("demo".into()),
        device_type: "Demo Device".into(),
        name: DEMO_PICKER_NAME.into(),
        signal_strength: None,
        transport: Transport::Simulated,
    }]
}

/// Fixed repeating, smooth synthetic curves. The narrow green peak deliberately exceeds sRGB.
/// These are analytic fixtures, not measured reflectances or a claim of colorimetric accuracy.
pub fn synthetic_result(state: &DeviceState, index: u64) -> Measurement {
    let reflectances = (0..31)
        .map(|i| {
            let wavelength = 400.0 + f64::from(i) * 10.0;
            let peak =
                |center: f64, width: f64| (-0.5 * ((wavelength - center) / width).powi(2)).exp();
            let base = match (index / DEMO_SCANS_PER_COLOR) % 8 {
                0 => 0.45,
                1 => 0.12 + 0.65 * peak(440., 40.),
                2 => 0.24 + 0.40 * peak(490., 40.),
                3 => 0.18 + 0.45 * peak(540., 45.),
                4 => 0.16 + 0.65 / (1. + (-(wavelength - 530.) / 20.).exp()),
                5 => 0.10 + 0.70 / (1. + (-(wavelength - 610.) / 20.).exp()),
                6 => 0.12 + 0.55 * (peak(420., 35.) + peak(680., 45.)),
                _ => 0.01 + 0.98 * peak(530., 18.),
            };
            base + (index % DEMO_SCANS_PER_COLOR) as f64 * 0.0002 - 0.0002
        })
        .collect::<Vec<_>>();
    Measurement {
        identity: state.identity.clone(),
        modes: state
            .modes
            .iter()
            .map(|mode| ModeReading {
                condition: *mode,
                spectrum: Some(Spectrum::new(400.0, 10.0, reflectances.clone()).unwrap()),
                color: None,
            })
            .collect(),
        raw_payload: None,
    }
}

#[derive(Default)]
struct Runtime {
    connection: Option<ConnectionId>,
    connected: bool,
    measuring: Option<OperationId>,
    next_ticket: u64,
    pending: HashMap<(ConnectionId, OperationId), u64>,
    discovery: Option<(ConnectionId, OperationId)>,
    index: u64,
}
impl Runtime {
    fn ticket(
        &mut self,
        connection: ConnectionId,
        operation: OperationId,
    ) -> Result<u64, DeviceError> {
        if self.pending.contains_key(&(connection, operation)) {
            return Err(DeviceError::Busy);
        }
        self.next_ticket += 1;
        self.pending
            .insert((connection, operation), self.next_ticket);
        Ok(self.next_ticket)
    }
    /// A disconnect drops the search's pending delivery, so its slot must be freed as well;
    /// otherwise every later search is refused as busy.
    fn end_discovery(&mut self, connection: ConnectionId) {
        if self.discovery.is_some_and(|(id, _)| id == connection) {
            self.discovery = None;
        }
    }
    fn check(&self, connection: ConnectionId) -> Result<(), DeviceError> {
        if self.connection != Some(connection) {
            Err(DeviceError::StaleConnection)
        } else if !self.connected {
            Err(DeviceError::NotConnected)
        } else {
            Ok(())
        }
    }
}
pub struct DemoDevice {
    runtime: Arc<Mutex<Runtime>>,
    sink: Arc<dyn EventSink>,
    clock: Arc<dyn Clock>,
    #[cfg(feature = "test-controls")]
    config: Option<Mutex<test_controls::TestConfig>>,
}
impl DemoDevice {
    /// Shipped behavior stays usable even when a test host also enables test-controls.
    pub fn new(sink: Arc<dyn EventSink>, clock: Arc<dyn Clock>) -> Self {
        Self {
            runtime: Arc::new(Mutex::new(Runtime::default())),
            sink,
            clock,
            #[cfg(feature = "test-controls")]
            config: None,
        }
    }
    fn state(&self) -> DeviceState {
        #[cfg(feature = "test-controls")]
        if let Some(config) = &self.config {
            return config
                .lock()
                .unwrap()
                .state
                .clone()
                .expect("test device: state was not configured");
        }
        demo_state()
    }
    fn entries(&self) -> Vec<DiscoveryEntry> {
        #[cfg(feature = "test-controls")]
        if let Some(config) = &self.config {
            return config
                .lock()
                .unwrap()
                .discovery
                .clone()
                .expect("test device: discovery was not configured");
        }
        discovery()
    }
    fn connect_error(&self) -> Option<DeviceError> {
        #[cfg(feature = "test-controls")]
        if let Some(config) = &self.config {
            return config
                .lock()
                .unwrap()
                .connect_error
                .expect("test device: connect outcome was not configured");
        }
        None
    }
    fn cycle(&self) -> Duration {
        #[cfg(feature = "test-controls")]
        if let Some(config) = &self.config {
            return config.lock().unwrap().scan_cycle.unwrap_or(DEMO_SCAN_CYCLE);
        }
        DEMO_SCAN_CYCLE
    }
    fn measurement(&self, index: u64) -> Option<EventKind> {
        #[cfg(feature = "test-controls")]
        if let Some(config) = &self.config {
            let mut config = config.lock().unwrap();
            let expected_state = config
                .state
                .clone()
                .expect("test device: state was not configured");
            let outcomes = config
                .outcomes
                .as_mut()
                .expect("test device: measurement outcomes were not configured");
            assert!(
                !outcomes.is_empty(),
                "test device: configured measurement outcomes exhausted"
            );
            return match outcomes.remove(0) {
                test_controls::Outcome::Result(mut result) => {
                    assert_eq!(
                        result
                            .modes
                            .iter()
                            .map(|mode| mode.condition)
                            .collect::<Vec<_>>(),
                        expected_state.modes,
                        "test device: result must contain exactly the declared scan modes"
                    );
                    assert!(
                        result
                            .modes
                            .iter()
                            .all(|mode| mode.spectrum.is_some() || mode.color.is_some()),
                        "test device: a non-spectral result needs instrument color values"
                    );
                    result.identity = expected_state.identity;
                    Some(EventKind::Measured(result))
                }
                test_controls::Outcome::Error(error) => Some(EventKind::Failed(error)),
                test_controls::Outcome::Silence => None,
            };
        }
        Some(EventKind::Measured(synthetic_result(&self.state(), index)))
    }
    fn enqueue(
        &self,
        connection: ConnectionId,
        operation: OperationId,
        ticket: u64,
        delay: Duration,
        kind: EventKind,
    ) {
        let runtime = self.runtime.clone();
        let sink = self.sink.clone();
        self.clock.schedule(
            delay,
            Box::new(move || {
                let deliver = {
                    let mut state = runtime.lock().unwrap();
                    if state.pending.get(&(connection, operation)) != Some(&ticket) {
                        false
                    } else {
                        // Claiming delivery is the linearization point. Cancellation after this
                        // point cannot retract a callback already being delivered to the sink.
                        state.pending.remove(&(connection, operation));
                        if state.measuring == Some(operation) {
                            state.measuring = None;
                        }
                        if matches!(kind, EventKind::Connected(_)) {
                            state.connected = true;
                        }
                        if matches!(kind, EventKind::Failed(_))
                            && !state.connected
                            && state.connection == Some(connection)
                        {
                            state.connection = None;
                        }
                        true
                    }
                };
                if deliver {
                    sink.on_event(DeviceEvent {
                        connection_id: connection,
                        operation_id: Some(operation),
                        kind,
                    });
                }
            }),
        );
    }
}
impl SpectroDevice for DemoDevice {
    fn discover(
        &self,
        connection: ConnectionId,
        operation: OperationId,
    ) -> Result<(), DeviceError> {
        let entries = self.entries();
        let ticket = {
            let mut state = self.runtime.lock().unwrap();
            if state.discovery.is_some() {
                return Err(DeviceError::Busy);
            }
            let ticket = state.ticket(connection, operation)?;
            state.discovery = Some((connection, operation));
            ticket
        };
        // Discovery is a stream: all transport entries share the one operation ticket.
        let runtime = self.runtime.clone();
        let sink = self.sink.clone();
        self.clock.schedule(
            Duration::ZERO,
            Box::new(move || {
                for entry in entries {
                    let active = runtime
                        .lock()
                        .unwrap()
                        .pending
                        .get(&(connection, operation))
                        == Some(&ticket);
                    if active {
                        sink.on_event(DeviceEvent {
                            connection_id: connection,
                            operation_id: Some(operation),
                            kind: EventKind::Discovered(entry),
                        });
                    }
                }
            }),
        );
        Ok(())
    }
    fn stop_discovery(
        &self,
        connection: ConnectionId,
        operation: OperationId,
    ) -> Result<(), DeviceError> {
        let mut state = self.runtime.lock().unwrap();
        if state.discovery != Some((connection, operation)) {
            return Err(DeviceError::StaleConnection);
        }
        state.pending.remove(&(connection, operation));
        state.discovery = None;
        Ok(())
    }
    fn connect(
        &self,
        connection: ConnectionId,
        operation: OperationId,
        device: DeviceId,
    ) -> Result<(), DeviceError> {
        let device_state = self.state();
        let error = self.connect_error();
        let ticket = {
            let mut state = self.runtime.lock().unwrap();
            if state.connection.is_some() {
                return Err(DeviceError::Busy);
            }
            if device.0 != "demo" {
                #[cfg(feature = "test-controls")]
                let found = self.entries().iter().any(|entry| entry.id == device);
                #[cfg(not(feature = "test-controls"))]
                let found = false;
                if !found {
                    return Err(DeviceError::DeviceNotFound);
                }
            }
            let ticket = state.ticket(connection, operation)?;
            state.connection = Some(connection);
            ticket
        };
        self.enqueue(
            connection,
            operation,
            ticket,
            Duration::ZERO,
            error.map_or(EventKind::Connected(device_state), EventKind::Failed),
        );
        Ok(())
    }
    fn disconnect(
        &self,
        connection: ConnectionId,
        operation: OperationId,
    ) -> Result<(), DeviceError> {
        {
            let mut state = self.runtime.lock().unwrap();
            if state.connection != Some(connection) {
                return Err(DeviceError::StaleConnection);
            }
            state.connection = None;
            state.connected = false;
            state.measuring = None;
            state.pending.retain(|(id, _), _| *id != connection);
            state.end_discovery(connection);
        }
        let sink = self.sink.clone();
        self.clock.schedule(
            Duration::ZERO,
            Box::new(move || {
                sink.on_event(DeviceEvent {
                    connection_id: connection,
                    operation_id: Some(operation),
                    kind: EventKind::Disconnected,
                })
            }),
        );
        Ok(())
    }
    fn read_state(
        &self,
        connection: ConnectionId,
        operation: OperationId,
    ) -> Result<(), DeviceError> {
        let ticket = {
            let mut state = self.runtime.lock().unwrap();
            state.check(connection)?;
            state.ticket(connection, operation)?
        };
        self.enqueue(
            connection,
            operation,
            ticket,
            Duration::ZERO,
            EventKind::State(self.state()),
        );
        Ok(())
    }
    fn measure(&self, connection: ConnectionId, operation: OperationId) -> Result<(), DeviceError> {
        let (ticket, index) = {
            let mut state = self.runtime.lock().unwrap();
            state.check(connection)?;
            if state.measuring.is_some() {
                return Err(DeviceError::Busy);
            }
            let ticket = state.ticket(connection, operation)?;
            state.measuring = Some(operation);
            let index = state.index;
            state.index += 1;
            (ticket, index)
        };
        if let Some(kind) = self.measurement(index) {
            self.enqueue(connection, operation, ticket, self.cycle(), kind);
        }
        Ok(())
    }
    fn cancel(&self, connection: ConnectionId, operation: OperationId) -> Result<(), DeviceError> {
        let mut state = self.runtime.lock().unwrap();
        if state.connection != Some(connection) && state.discovery != Some((connection, operation))
        {
            return Err(DeviceError::StaleConnection);
        }
        let removed = state.pending.remove(&(connection, operation)).is_some();
        if !removed {
            return Ok(());
        }
        if state.measuring == Some(operation) {
            state.measuring = None;
        }
        if !state.connected && state.connection == Some(connection) {
            state.connection = None;
        }
        if state.discovery == Some((connection, operation)) {
            state.discovery = None;
        }
        Ok(())
    }
}

#[cfg(feature = "test-controls")]
pub mod test_controls {
    use super::*;
    #[derive(Clone, Debug)]
    pub enum Outcome {
        Result(Measurement),
        Error(DeviceError),
        Silence,
    }
    /// No plausible defaults: each exercised input must have been supplied by the test.
    #[derive(Clone, Default)]
    pub struct TestConfig {
        pub state: Option<DeviceState>,
        pub discovery: Option<Vec<DiscoveryEntry>>,
        pub connect_error: Option<Option<DeviceError>>,
        pub outcomes: Option<Vec<Outcome>>,
        pub scan_cycle: Option<Duration>,
        pub allow_disconnect: Option<bool>,
    }
    impl TestConfig {
        /// Seeded analytic results, independent of hardware and reproducible across runs.
        pub fn seeded_results(state: &DeviceState, seed: u64, count: usize) -> Vec<Outcome> {
            let mut value = seed;
            (0..count)
                .map(|_| {
                    value = value.wrapping_mul(6364136223846793005).wrapping_add(1);
                    Outcome::Result(synthetic_result(state, value))
                })
                .collect()
        }
    }
    pub fn configured(
        sink: Arc<dyn EventSink>,
        clock: Arc<dyn Clock>,
        config: TestConfig,
    ) -> DemoDevice {
        if let Some(state) = &config.state {
            assert_eq!(
                state.identity.kind,
                DeviceKind::Simulated,
                "test device: persisted identity must remain simulated"
            );
        }
        if let Some(cycle) = config.scan_cycle {
            assert!(!cycle.is_zero(), "test device: scan cycle must be nonzero");
        }
        let mut device = DemoDevice::new(sink, clock);
        device.config = Some(Mutex::new(config));
        device
    }
    impl DemoDevice {
        pub fn inject_disconnect(&self, connection: ConnectionId) -> Result<(), DeviceError> {
            let config = self
                .config
                .as_ref()
                .expect("test device: disconnect control requires an explicitly configured device");
            assert!(
                config
                    .lock()
                    .unwrap()
                    .allow_disconnect
                    .expect("test device: disconnect was not configured"),
                "test device: disconnect was explicitly disabled"
            );
            {
                let mut state = self.runtime.lock().unwrap();
                state.check(connection)?;
                state.connection = None;
                state.connected = false;
                state.measuring = None;
                state.pending.retain(|(id, _), _| *id != connection);
                state.end_discovery(connection);
            }
            let sink = self.sink.clone();
            self.clock.schedule(
                Duration::ZERO,
                Box::new(move || {
                    sink.on_event(DeviceEvent {
                        connection_id: connection,
                        operation_id: None,
                        kind: EventKind::Disconnected,
                    })
                }),
            );
            Ok(())
        }
    }
}
