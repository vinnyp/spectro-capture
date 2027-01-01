#![forbid(unsafe_code)]

use spectro_device::{conformance, *};
use spectro_device_sim::*;
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[test]
fn demo_contract() {
    conformance::run(DEMO_SCAN_CYCLE, |sink, clock| {
        Arc::new(DemoDevice::new(sink, clock))
    });
}

#[derive(Default)]
struct Events(Mutex<Vec<DeviceEvent>>);
impl EventSink for Events {
    fn on_event(&self, event: DeviceEvent) {
        self.0.lock().unwrap().push(event);
    }
}
fn setup() -> (DemoDevice, Arc<ManualClock>, Arc<Events>) {
    let clock = Arc::new(ManualClock::default());
    let sink = Arc::new(Events::default());
    let device = DemoDevice::new(sink.clone(), clock.clone());
    device
        .connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
        .unwrap();
    clock.advance(Duration::ZERO);
    sink.0.lock().unwrap().clear();
    (device, clock, sink)
}
#[test]
fn busy_cancel_disconnect_and_stale_ids() {
    let (d, c, s) = setup();
    d.measure(ConnectionId(1), OperationId(2)).unwrap();
    assert_eq!(
        d.measure(ConnectionId(1), OperationId(3)),
        Err(DeviceError::Busy)
    );
    assert_eq!(
        d.cancel(ConnectionId(9), OperationId(2)),
        Err(DeviceError::StaleConnection)
    );
    d.cancel(ConnectionId(1), OperationId(2)).unwrap();
    c.advance(DEMO_SCAN_CYCLE);
    assert!(s.0.lock().unwrap().is_empty());
    d.measure(ConnectionId(1), OperationId(4)).unwrap();
    d.disconnect(ConnectionId(1), OperationId(5)).unwrap();
    c.advance(DEMO_SCAN_CYCLE);
    let events = s.0.lock().unwrap();
    assert_eq!(events.len(), 1);
    assert_eq!(events[0].kind, EventKind::Disconnected);
    assert_eq!(
        d.measure(ConnectionId(1), OperationId(6)),
        Err(DeviceError::StaleConnection)
    );
}
#[test]
fn defaults_and_display_names() {
    let (d, c, s) = setup();
    d.read_state(ConnectionId(1), OperationId(2)).unwrap();
    c.advance(Duration::ZERO);
    let events = s.0.lock().unwrap();
    let EventKind::State(state) = &events[0].kind else {
        panic!("expected state")
    };
    assert_eq!(
        state.identity.display_name().as_deref(),
        Some("Demo Device (DEMO-0001)")
    );
    assert_eq!(state.battery_percent, Some(100));
    assert_eq!(state.calibration, CalibrationSignal::NotDue);
    assert_eq!(state.modes, vec![ScanMode::M0, ScanMode::M1, ScanMode::M2]);
    assert_eq!(DEMO_PICKER_NAME, "Demo Device (simulated — no instrument)");
    assert_eq!(
        DEMO_HELPER_TEXT,
        "For trying the app and for contributors. Readings are generated, not measured."
    );
}
#[test]
fn discovery_has_no_serial_and_stop_suppresses_pending_entry() {
    let (d, c, s) = setup();
    d.discover(ConnectionId(7), OperationId(8)).unwrap();
    d.stop_discovery(ConnectionId(7), OperationId(8)).unwrap();
    c.advance(Duration::ZERO);
    assert!(s.0.lock().unwrap().is_empty());
    d.discover(ConnectionId(7), OperationId(9)).unwrap();
    c.advance(Duration::ZERO);
    let events = s.0.lock().unwrap();
    let EventKind::Discovered(entry) = &events[0].kind else {
        panic!("expected discovery")
    };
    assert_eq!(entry.provisional_name(), DEMO_PICKER_NAME);
}
#[cfg(feature = "test-controls")]
mod controls {
    use super::*;
    use spectro_device_sim::test_controls::*;
    #[test]
    #[should_panic(expected = "test device: state was not configured")]
    fn unconfigured_state_fails() {
        let c = Arc::new(ManualClock::default());
        let d = configured(Arc::new(Events::default()), c, TestConfig::default());
        d.connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
            .unwrap();
    }
    fn config(outcome: Outcome) -> TestConfig {
        TestConfig {
            state: Some(demo_state()),
            connect_error: Some(None),
            outcomes: Some(vec![outcome]),
            allow_disconnect: Some(true),
            ..TestConfig::default()
        }
    }
    #[test]
    fn every_error_has_an_injection() {
        for error in DeviceError::ALL {
            let c = Arc::new(ManualClock::default());
            let s = Arc::new(Events::default());
            let d = configured(s.clone(), c.clone(), config(Outcome::Error(*error)));
            d.connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
                .unwrap();
            c.advance(Duration::ZERO);
            s.0.lock().unwrap().clear();
            d.measure(ConnectionId(1), OperationId(2)).unwrap();
            c.advance(DEMO_SCAN_CYCLE);
            assert_eq!(s.0.lock().unwrap()[0].kind, EventKind::Failed(*error));
        }
    }
    #[test]
    fn silence_and_injected_disconnect() {
        let c = Arc::new(ManualClock::default());
        let s = Arc::new(Events::default());
        let d = configured(s.clone(), c.clone(), config(Outcome::Silence));
        d.connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
            .unwrap();
        c.advance(Duration::ZERO);
        s.0.lock().unwrap().clear();
        d.measure(ConnectionId(1), OperationId(2)).unwrap();
        c.advance(Duration::from_secs(1000));
        assert!(s.0.lock().unwrap().is_empty());
        d.inject_disconnect(ConnectionId(1)).unwrap();
        c.advance(Duration::ZERO);
        assert_eq!(s.0.lock().unwrap()[0].kind, EventKind::Disconnected);
    }
    #[test]
    fn held_connect_and_absent_spectrum() {
        let c = Arc::new(ManualClock::default());
        let s = Arc::new(Events::default());
        let mut cfg = config(Outcome::Result(Measurement {
            identity: demo_state().identity,
            modes: vec![ModeReading {
                condition: ScanMode::M0,
                spectrum: None,
                color: Some(InstrumentColor {
                    xyz: [1.0, 2.0, 3.0],
                    illuminant: "D50".into(),
                    observer: "2°".into(),
                }),
            }],
            raw_payload: None,
        }));
        cfg.state.as_mut().unwrap().modes = vec![ScanMode::M0];
        cfg.connect_error = Some(Some(DeviceError::DeviceHeld));
        let d = configured(s.clone(), c.clone(), cfg.clone());
        d.connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
            .unwrap();
        c.advance(Duration::ZERO);
        assert_eq!(
            s.0.lock().unwrap()[0].kind,
            EventKind::Failed(DeviceError::DeviceHeld)
        );
        cfg.connect_error = Some(None);
        let d = configured(s.clone(), c.clone(), cfg);
        d.connect(ConnectionId(2), OperationId(2), DeviceId("demo".into()))
            .unwrap();
        c.advance(Duration::ZERO);
        s.0.lock().unwrap().clear();
        d.measure(ConnectionId(2), OperationId(3)).unwrap();
        c.advance(DEMO_SCAN_CYCLE);
        let events = s.0.lock().unwrap();
        let EventKind::Measured(result) = &events[0].kind else {
            panic!("expected result")
        };
        assert!(result.modes[0].spectrum.is_none());
        assert!(result.modes[0].color.is_some());
    }
}

#[test]
fn cancel_only_the_named_operation_and_reconnect_rejects_old_work() {
    let clock = Arc::new(ManualClock::default());
    let sink = Arc::new(Events::default());
    let device = DemoDevice::new(sink.clone(), clock.clone());
    assert_eq!(
        device.read_state(ConnectionId(1), OperationId(1)),
        Err(DeviceError::StaleConnection)
    );
    device
        .connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
        .unwrap();
    device.cancel(ConnectionId(1), OperationId(99)).unwrap();
    clock.advance(Duration::ZERO);
    assert!(matches!(
        sink.0.lock().unwrap().remove(0).kind,
        EventKind::Connected(_)
    ));
    device.measure(ConnectionId(1), OperationId(2)).unwrap();
    device.disconnect(ConnectionId(1), OperationId(3)).unwrap();
    device
        .connect(ConnectionId(2), OperationId(4), DeviceId("demo".into()))
        .unwrap();
    clock.advance(Duration::ZERO);
    sink.0.lock().unwrap().clear();
    assert_eq!(
        device.cancel(ConnectionId(1), OperationId(2)),
        Err(DeviceError::StaleConnection)
    );
    assert_eq!(
        device.disconnect(ConnectionId(1), OperationId(3)),
        Err(DeviceError::StaleConnection)
    );
    device.measure(ConnectionId(2), OperationId(5)).unwrap();
    clock.advance(DEMO_SCAN_CYCLE);
    let events = sink.0.lock().unwrap();
    assert_eq!(events.len(), 1);
    assert_eq!(events[0].connection_id, ConnectionId(2));
    assert_eq!(events[0].operation_id, Some(OperationId(5)));
}

#[test]
fn cancelled_connect_and_state_read_emit_nothing() {
    let c = Arc::new(ManualClock::default());
    let s = Arc::new(Events::default());
    let d = DemoDevice::new(s.clone(), c.clone());
    d.connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
        .unwrap();
    assert_eq!(
        d.read_state(ConnectionId(1), OperationId(2)),
        Err(DeviceError::NotConnected)
    );
    d.cancel(ConnectionId(1), OperationId(1)).unwrap();
    c.advance(Duration::ZERO);
    assert!(s.0.lock().unwrap().is_empty());
    d.connect(ConnectionId(2), OperationId(3), DeviceId("demo".into()))
        .unwrap();
    c.advance(Duration::ZERO);
    s.0.lock().unwrap().clear();
    d.read_state(ConnectionId(2), OperationId(4)).unwrap();
    d.cancel(ConnectionId(2), OperationId(4)).unwrap();
    c.advance(Duration::ZERO);
    assert!(s.0.lock().unwrap().is_empty());
}

#[test]
fn spectra_are_validated_and_demo_sequence_repeats() {
    for invalid in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert_eq!(
            Spectrum::new(400.0, 10.0, vec![invalid]),
            Err(DeviceError::MalformedFrame)
        );
        assert_eq!(
            Spectrum::new(invalid, 10.0, vec![0.5]),
            Err(DeviceError::MalformedFrame)
        );
        assert_eq!(
            Spectrum::new(400.0, invalid, vec![0.5]),
            Err(DeviceError::MalformedFrame)
        );
    }
    assert_eq!(
        Spectrum::new(400.0, 0.0, vec![0.5]),
        Err(DeviceError::MalformedFrame)
    );
    assert_eq!(
        Spectrum::new(400.0, 10.0, vec![]),
        Err(DeviceError::MalformedFrame)
    );
    let (d, c, s) = setup();
    let mut results = Vec::new();
    for op in 2..=26 {
        d.measure(ConnectionId(1), OperationId(op)).unwrap();
        c.advance(DEMO_SCAN_CYCLE);
        let EventKind::Measured(result) = s.0.lock().unwrap().remove(0).kind else {
            panic!("expected measurement")
        };
        for mode in &result.modes {
            let spectrum = mode.spectrum.as_ref().unwrap();
            assert_eq!(spectrum.start_nm(), 400.0);
            assert_eq!(spectrum.step_nm(), 10.0);
            assert_eq!(spectrum.reflectances().len(), 31);
        }
        results.push(result);
    }
    assert_ne!(results[0], results[1]);
    assert_ne!(results[1], results[2]);
    assert_eq!(results[0], results[24]);
    assert!(
        results
            .iter()
            .all(|r| r.identity.kind == DeviceKind::Simulated)
    );
}

#[test]
fn sink_can_reenter_device_without_a_lock() {
    struct Reentrant {
        device: Mutex<Option<Arc<dyn SpectroDevice>>>,
        completed: Mutex<bool>,
    }
    impl EventSink for Reentrant {
        fn on_event(&self, event: DeviceEvent) {
            if matches!(event.kind, EventKind::Measured(_)) {
                self.device
                    .lock()
                    .unwrap()
                    .as_ref()
                    .unwrap()
                    .disconnect(event.connection_id, OperationId(99))
                    .unwrap();
                *self.completed.lock().unwrap() = true;
            }
        }
    }
    let c = Arc::new(ManualClock::default());
    let s = Arc::new(Reentrant {
        device: Mutex::new(None),
        completed: Mutex::new(false),
    });
    let d = Arc::new(DemoDevice::new(s.clone(), c.clone()));
    *s.device.lock().unwrap() = Some(d.clone());
    d.connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
        .unwrap();
    c.advance(Duration::ZERO);
    d.measure(ConnectionId(1), OperationId(2)).unwrap();
    c.advance(DEMO_SCAN_CYCLE);
    assert!(*s.completed.lock().unwrap());
    // Break the test-only ownership cycle.
    *s.device.lock().unwrap() = None;
}

#[test]
fn provisional_display_is_used_until_serial_is_known() {
    let entry = DiscoveryEntry {
        id: DeviceId("ble-1".into()),
        device_type: "Spectro 2".into(),
        name: "Nearby instrument".into(),
        signal_strength: Some(-40),
        transport: Transport::Bluetooth,
    };
    let mut identity = DeviceIdentity {
        kind: DeviceKind::Live,
        model: "Spectro 2".into(),
        serial: None,
        firmware: None,
    };
    assert_eq!(identity.display_name(), None);
    assert_eq!(
        entry.display_name(Some(&identity)),
        "Nearby instrument — Bluetooth"
    );
    identity.serial = Some("SYNTHETIC-42".into());
    assert_eq!(
        entry.display_name(Some(&identity)),
        "Spectro 2 (SYNTHETIC-42)"
    );
}

#[cfg(feature = "test-controls")]
#[test]
fn configured_state_transports_latency_and_seeded_results() {
    use spectro_device_sim::test_controls::*;
    let mut state = demo_state();
    state.identity.model = "Synthetic test model".into();
    state.identity.serial = Some("SYNTHETIC-123".into());
    state.identity.firmware = None;
    state.battery_percent = Some(17);
    state.calibration = CalibrationSignal::Unknown;
    state.modes = vec![ScanMode::M1];
    let expected = TestConfig::seeded_results(&state, 42, 2);
    let again = TestConfig::seeded_results(&state, 42, 2);
    let c = Arc::new(ManualClock::default());
    let s = Arc::new(Events::default());
    let cfg = TestConfig {
        state: Some(state.clone()),
        discovery: Some(
            vec![Transport::Bluetooth, Transport::Usb]
                .into_iter()
                .map(|transport| DiscoveryEntry {
                    id: DeviceId("demo".into()),
                    device_type: "Synthetic test model".into(),
                    name: "Synthetic test".into(),
                    signal_strength: Some(-32),
                    transport,
                })
                .collect(),
        ),
        connect_error: Some(None),
        outcomes: Some(again),
        scan_cycle: Some(Duration::from_secs(2)),
        allow_disconnect: Some(true),
    };
    let d = configured(s.clone(), c.clone(), cfg);
    d.discover(ConnectionId(1), OperationId(1)).unwrap();
    c.advance(Duration::ZERO);
    assert_eq!(s.0.lock().unwrap().len(), 2);
    s.0.lock().unwrap().clear();
    d.stop_discovery(ConnectionId(1), OperationId(1)).unwrap();
    d.connect(ConnectionId(1), OperationId(2), DeviceId("demo".into()))
        .unwrap();
    c.advance(Duration::ZERO);
    assert_eq!(
        s.0.lock().unwrap().remove(0).kind,
        EventKind::Connected(state)
    );
    for (index, expected) in expected.into_iter().enumerate() {
        d.measure(ConnectionId(1), OperationId(3 + index as u64))
            .unwrap();
        c.advance(DEMO_SCAN_CYCLE);
        assert!(s.0.lock().unwrap().is_empty());
        c.advance(Duration::from_millis(500));
        let Outcome::Result(expected) = expected else {
            panic!("expected seeded result")
        };
        assert_eq!(
            s.0.lock().unwrap().remove(0).kind,
            EventKind::Measured(expected)
        );
    }
    d.inject_disconnect(ConnectionId(1)).unwrap();
    c.advance(Duration::ZERO);
    assert_eq!(s.0.lock().unwrap().remove(0).operation_id, None);
}

#[cfg(feature = "test-controls")]
#[test]
#[should_panic(expected = "test device: measurement outcomes were not configured")]
fn unconfigured_result_fails_instead_of_fabricating_a_reading() {
    use spectro_device_sim::test_controls::*;
    let c = Arc::new(ManualClock::default());
    let d = configured(
        Arc::new(Events::default()),
        c.clone(),
        TestConfig {
            state: Some(demo_state()),
            connect_error: Some(None),
            ..TestConfig::default()
        },
    );
    d.connect(ConnectionId(1), OperationId(1), DeviceId("demo".into()))
        .unwrap();
    c.advance(Duration::ZERO);
    d.measure(ConnectionId(1), OperationId(2)).unwrap();
}

#[test]
fn disconnect_during_a_search_does_not_block_the_next_search() {
    let (device, _clock, _events) = setup();
    device.discover(ConnectionId(1), OperationId(2)).unwrap();
    device.disconnect(ConnectionId(1), OperationId(3)).unwrap();
    assert_eq!(device.discover(ConnectionId(2), OperationId(4)), Ok(()));
}
