use super::*;
use spectro_store::Interaction;
fn entry() -> Interaction {
    Interaction {
        session_id: None,
        elapsed_ms: 0,
        recorded_at: "2027-01-01T00:00:00.000Z".into(),
        version: "takeover".into(),
        step: None,
        kind: "run_started".into(),
        action: None,
        input: None,
        surface: None,
        outcome: None,
        reason: None,
        item_id: None,
        target_item_id: None,
        needed: None,
        waiting: false,
    }
}
struct Sink(mpsc::Sender<EngineEvent>);
impl EngineSink for Sink {
    fn on_event(&self, e: EngineEvent) {
        self.0.send(e).unwrap();
    }
}
fn next(rx: &mpsc::Receiver<EngineEvent>) -> EngineEvent {
    rx.recv_timeout(Duration::from_secs(10)).unwrap()
}
#[test]
fn recording_without_a_session_answers_once_and_a_bad_batch_does_not_halt() {
    let dir = tempfile::tempdir().unwrap();
    let (tx, rx) = mpsc::channel();
    let engine = Engine::demo(Arc::new(ManualClock::default()), Arc::new(Sink(tx)));
    engine.record_interactions(1, vec![entry()]).unwrap();
    assert_eq!(
        next(&rx),
        EngineEvent::InteractionsAnswered {
            number: 1,
            refusal: Some(InteractionReason::NoFile)
        }
    );
    engine
        .create_file(
            dir.path().join("test.spectro").to_str().unwrap().into(),
            dir.path().join("owner").to_str().unwrap().into(),
        )
        .unwrap();
    assert!(matches!(next(&rx), EngineEvent::FileReady { .. }));
    let mut bad = entry();
    bad.version = "invalid".into();
    engine.record_interactions(2, vec![entry(), bad]).unwrap();
    engine.record_interactions(2, vec![entry()]).unwrap();
    engine.record_interactions(3, vec![entry()]).unwrap();
    engine.record_interactions(4, vec![]).unwrap();
    assert_eq!(
        next(&rx),
        EngineEvent::InteractionsAnswered {
            number: 2,
            refusal: Some(InteractionReason::Store)
        }
    );
    for number in [3, 4] {
        assert_eq!(
            next(&rx),
            EngineEvent::InteractionsAnswered {
                number,
                refusal: None
            }
        );
    }
    engine.prepare_to_quit().unwrap();
    assert_eq!(next(&rx), EngineEvent::ReadyToQuit);
    engine.shutdown().unwrap();
    assert_eq!(next(&rx), EngineEvent::Shutdown);
}
#[test]
fn scan_complete_set_and_save_refuse_recording_without_halting_capture() {
    let dir = tempfile::tempdir().unwrap();
    let mut w = spectro_store::Writer::create_with_lock(
        &dir.path().join("a.spectro"),
        &dir.path().join("owner"),
    )
    .unwrap();
    let state = spectro_device_sim::demo_state();
    let at = "2027-01-01T00:00:00.000Z";
    let cid = w
        .create_collection(
            "Synthetic",
            &[catalog::NewItem {
                code: "SC-001".into(),
                name: None,
                alternate_code: None,
                alternate_name: None,
            }],
            at,
        )
        .unwrap();
    let collection = w.reader().unwrap().collection(cid).unwrap();
    let session = w
        .start_session(cid, &spectro_store::device_snapshot(&state.identity), at)
        .unwrap();
    let clock = Arc::new(ManualClock::default());
    let (tx, _) = mpsc::channel();
    let (events, out) = mpsc::channel();
    let device = Arc::new(spectro_device_sim::DemoDevice::new(
        Arc::new(DeviceSink(tx.clone())),
        clock.clone(),
    ));
    let mut l = Loop::new(device, clock.clone(), tx, events);
    l.file = Some("a.spectro".into());
    l.session = Some(Session {
        identity: state.identity.clone(),
        halted: false,
    });
    l.capture = Some(Capture::new(collection, session, clock.now()).unwrap());
    l.record_interactions(10, vec![entry()]);
    assert_eq!(
        next(&out),
        EngineEvent::InteractionsAnswered {
            number: 10,
            refusal: Some(InteractionReason::SetWaiting)
        }
    );
    l.scan = Some(OperationId(1));
    l.record_interactions(1, vec![entry()]);
    assert_eq!(
        next(&out),
        EngineEvent::InteractionsAnswered {
            number: 1,
            refusal: Some(InteractionReason::ScanInFlight)
        }
    );
    l.scan = None;
    l.saving = Some(2);
    l.record_interactions(2, vec![entry()]);
    assert_eq!(
        next(&out),
        EngineEvent::InteractionsAnswered {
            number: 2,
            refusal: Some(InteractionReason::Saving)
        }
    );
    l.saving = None;
    let capture = l.capture.as_mut().unwrap();
    for _ in 0..3 {
        capture
            .sample(
                1,
                spectro_device_sim::synthetic_result(&state, 0),
                at.into(),
            )
            .unwrap();
    }
    l.record_interactions(3, vec![entry()]);
    assert_eq!(
        next(&out),
        EngineEvent::InteractionsAnswered {
            number: 3,
            refusal: Some(InteractionReason::SetWaiting)
        }
    );
    assert_eq!(l.capture.as_ref().unwrap().accepted(), 3);
    assert!(!l.session.as_ref().unwrap().halted);
    assert!(l.jobs.is_empty());
}

#[test]
fn an_engine_that_never_records_preserves_a_file_with_the_optional_table_byte_for_byte() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("preserved.spectro");
    let lock = dir.path().join("owner");
    let mut writer = spectro_store::Writer::create_with_lock(&path, &lock).unwrap();
    writer.record_interactions(&[entry()]).unwrap();
    writer.close().unwrap();
    let before = std::fs::read(&path).unwrap();
    let (tx, rx) = mpsc::channel();
    let engine = Engine::demo(Arc::new(ManualClock::default()), Arc::new(Sink(tx)));
    engine
        .open_file(path.to_str().unwrap().into(), lock.to_str().unwrap().into())
        .unwrap();
    assert!(matches!(next(&rx), EngineEvent::FileReady { .. }));
    engine.prepare_to_quit().unwrap();
    assert_eq!(next(&rx), EngineEvent::ReadyToQuit);
    engine.shutdown().unwrap();
    assert_eq!(next(&rx), EngineEvent::Shutdown);
    assert_eq!(before, std::fs::read(path).unwrap());
}

#[test]
fn recording_failure_answers_once_without_changing_a_live_session() {
    let dir = tempfile::tempdir().unwrap();
    let mut w = spectro_store::Writer::create_with_lock(
        &dir.path().join("a.spectro"),
        &dir.path().join("owner"),
    )
    .unwrap();
    let state = spectro_device_sim::demo_state();
    let at = "2027-01-01T00:00:00.000Z";
    let cid = w
        .create_collection(
            "Synthetic",
            &[catalog::NewItem {
                code: "SC-001".into(),
                name: None,
                alternate_code: None,
                alternate_name: None,
            }],
            at,
        )
        .unwrap();
    let collection = w.reader().unwrap().collection(cid).unwrap();
    let session = w
        .start_session(cid, &spectro_store::device_snapshot(&state.identity), at)
        .unwrap();
    let clock = Arc::new(ManualClock::default());
    let (tx, _) = mpsc::channel();
    let (events, out) = mpsc::channel();
    let device = Arc::new(spectro_device_sim::DemoDevice::new(
        Arc::new(DeviceSink(tx.clone())),
        clock.clone(),
    ));
    let mut l = Loop::new(device, clock.clone(), tx, events);
    l.file = Some("a.spectro".into());
    l.session = Some(Session {
        identity: state.identity,
        halted: false,
    });
    l.capture = Some(Capture::new(collection, session, clock.now()).unwrap());
    l.jobs.insert(20, Pending::Interactions(7));
    // A press made while the record is being written still counts: refusing it would be a false slip.
    assert_eq!(l.capture_rejection(), None);
    l.store_answer(20, Err(spectro_store::Error::VolumeFull));
    l.store_answer(20, Ok(Answer::Done));
    assert_eq!(
        next(&out),
        EngineEvent::InteractionsAnswered {
            number: 7,
            refusal: Some(InteractionReason::Store)
        }
    );
    assert!(!l.session.as_ref().unwrap().halted);
    assert_eq!(l.capture.as_ref().unwrap().state, State::Waiting);
    assert_eq!(l.capture.as_ref().unwrap().current, Some(1));
    assert!(out.try_recv().is_err());
}

#[cfg(feature = "test-controls")]
#[test]
fn an_uncertain_interaction_commit_does_not_quarantine_capture_writes() {
    let dir = tempfile::tempdir().unwrap();
    let (tx, rx) = mpsc::channel();
    let engine = Engine::demo(Arc::new(ManualClock::default()), Arc::new(Sink(tx)));
    engine
        .create_file(
            dir.path().join("test.spectro").to_str().unwrap().into(),
            dir.path().join("owner").to_str().unwrap().into(),
        )
        .unwrap();
    assert!(matches!(next(&rx), EngineEvent::FileReady { .. }));
    engine
        .store_hook(Box::new(|w| {
            w.fail_next_commit(spectro_store::CommitFault::BeforeCommit)
        }))
        .unwrap();
    engine.record_interactions(1, vec![entry()]).unwrap();
    assert_eq!(
        next(&rx),
        EngineEvent::InteractionsAnswered {
            number: 1,
            refusal: Some(InteractionReason::Store)
        }
    );
    engine
        .create_collection(
            "After failure".into(),
            vec![catalog::NewItem {
                code: "SC-001".into(),
                name: None,
                alternate_code: None,
                alternate_name: None,
            }],
        )
        .unwrap();
    assert!(matches!(next(&rx), EngineEvent::CollectionCreated { .. }));
    engine.prepare_to_quit().unwrap();
    assert_eq!(next(&rx), EngineEvent::ReadyToQuit);
    engine.shutdown().unwrap();
    assert_eq!(next(&rx), EngineEvent::Shutdown);
}
