use super::*;
use crate::{
    capture::{Capture, RowColor, State},
    store_worker::{Answer, Job},
};
use spectro_catalog as c;
use spectro_store as s;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FileReason {
    Missing,
    NotOurs,
    NewerFormat,
    Damaged,
    NoPermission,
    NoRoom,
    SecondCopyRunning,
    LockUnavailable,
    LogFromAnotherFile,
    NameTaken,
    PlaceGone,
    /// A session is capturing, or the file is still answering an earlier request.
    Busy,
    Other,
}
impl From<&s::Error> for FileReason {
    fn from(e: &s::Error) -> Self {
        match e {
            s::Error::Missing => Self::Missing,
            s::Error::NotOurs => Self::NotOurs,
            s::Error::NewerFormat => Self::NewerFormat,
            s::Error::Damaged => Self::Damaged,
            s::Error::NoPermission => Self::NoPermission,
            s::Error::VolumeFull => Self::NoRoom,
            s::Error::LockedByAnotherApp => Self::SecondCopyRunning,
            s::Error::LockUnavailable(_) => Self::LockUnavailable,
            s::Error::LogFromAnotherFile => Self::LogFromAnotherFile,
            s::Error::FileExists => Self::NameTaken,
            s::Error::Create(c) => match c {
                s::CreateFailure::NameTaken => Self::NameTaken,
                s::CreateFailure::PlaceGone => Self::PlaceGone,
                s::CreateFailure::NoPermission => Self::NoPermission,
                s::CreateFailure::NoRoom => Self::NoRoom,
                _ => Self::Other,
            },
            _ => Self::Other,
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CollectionReason {
    NeedsReopen,
    NoFile,
    DuplicateName,
    DuplicateCode,
    Invalid,
    NotFound,
    Busy,
    FileMoved,
    Other,
}
impl From<&s::Error> for CollectionReason {
    fn from(v: &s::Error) -> Self {
        match v {
            s::Error::Missing => Self::NoFile,
            s::Error::DuplicateCollectionName => Self::DuplicateName,
            s::Error::DuplicateCode => Self::DuplicateCode,
            s::Error::InvalidSet("reopen required") => Self::NeedsReopen,
            s::Error::EmptyKey | s::Error::InvalidSet(_) => Self::Invalid,
            s::Error::NotFound => Self::NotFound,
            s::Error::Busy => Self::Busy,
            s::Error::FileMoved => Self::FileMoved,
            _ => Self::Other,
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CaptureReason {
    NeedsReopen,
    NoFile,
    NotConnected,
    SerialUnknown,
    AlreadyStarted,
    PreflightBlocked,
    NothingToCapture,
    SessionDeviceDiffers,
    ActiveSessionElsewhere,
    Quitting,
    FileMoved,
    Locked,
    NoRoom,
    NoPermission,
    Store,
    NonSpectralUnsupported,
    RawPayloadUnsupported,
    InvalidMeasurement,
}
impl From<crate::capture::CaptureError> for CaptureReason {
    fn from(e: crate::capture::CaptureError) -> Self {
        match e {
            crate::capture::CaptureError::NonSpectralUnsupported => Self::NonSpectralUnsupported,
            crate::capture::CaptureError::RawPayloadUnsupported => Self::RawPayloadUnsupported,
            _ => Self::InvalidMeasurement,
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SaveCause {
    Locked,
    NoRoom,
    NoPermission,
    Io,
    FileMoved,
    Other,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SaveOutcome {
    NotSaved,
    Unknown,
    InTheMovedFile,
}
fn failure(e: &s::Error) -> (SaveCause, SaveOutcome) {
    let cause = match e {
        s::Error::FileMoved | s::Error::CommittedFileMoved | s::Error::FileMovedDuringCommit => {
            SaveCause::FileMoved
        }
        _ => match e.write_failure() {
            Some(s::WriteFailure::Locked) => SaveCause::Locked,
            Some(s::WriteFailure::NoRoom) => SaveCause::NoRoom,
            Some(s::WriteFailure::NoPermission) => SaveCause::NoPermission,
            Some(s::WriteFailure::Io) => SaveCause::Io,
            None => SaveCause::Other,
        },
    };
    let outcome = match e {
        s::Error::CommittedFileMoved => SaveOutcome::InTheMovedFile,
        s::Error::FileMovedDuringCommit
        | s::Error::Commit {
            outcome: s::CommitOutcome::Unknown | s::CommitOutcome::Saved,
            ..
        } => SaveOutcome::Unknown,
        _ => SaveOutcome::NotSaved,
    };
    (cause, outcome)
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DiscardReason {
    Sleep,
    Halted,
    Ended,
    Paused,
    Review,
    Settled,
}
#[derive(Clone, Debug, PartialEq)]
pub struct LoadedRow {
    pub item: c::Item,
    pub color: Option<RowColor>,
}
pub(super) enum Pending {
    Create(String),
    Open(String),
    Interactions(u64),
    List,
    Load,
    Collection,
    Start(DeviceIdentity),
    Save {
        row: i64,
        color: RowColor,
        spread: Option<f64>,
    },
    QueueWrite(crate::store_worker::CaptureWrite),
    ReviewList(i64),
    End,
    QuitWrite,
    QuitClose,
    #[cfg(feature = "test-controls")]
    Hook,
}
impl Loop {
    pub(super) fn submit(&mut self, job: Job, pending: Pending) -> u64 {
        let ticket = self.id();
        self.store.send(ticket, job);
        self.jobs.insert(ticket, pending);
        ticket
    }
    fn capture_state(&self) -> Option<State> {
        if self.starting.is_some() {
            Some(State::Starting)
        } else {
            self.capture.as_ref().map(|c| c.state)
        }
    }
    pub(super) fn capturing(&self) -> bool {
        self.capture_state()
            .is_some_and(|state| !matches!(state, State::Halted | State::Complete))
    }
    fn refuse_start(&self, reason: CaptureReason) {
        self.emit(EngineEvent::CaptureRefused { reason });
        match reason {
            CaptureReason::SerialUnknown => self.reject(Rejection::SerialUnknown),
            CaptureReason::NotConnected => self.reject(Rejection::NotConnected),
            CaptureReason::AlreadyStarted => self.reject(Rejection::SessionAlreadyStarted),
            _ => {}
        }
    }
    pub(super) fn start_capture(&mut self, id: i64, facts: crate::preflight::ShellFacts) {
        let refusal = if self.quitting {
            Some(CaptureReason::Quitting)
        } else if self.session.is_some() || self.starting.is_some() {
            Some(CaptureReason::AlreadyStarted)
        } else if self
            .connection
            .as_ref()
            .and_then(|c| c.state.as_ref())
            .is_none()
        {
            Some(CaptureReason::NotConnected)
        } else if self
            .connection
            .as_ref()
            .unwrap()
            .state
            .as_ref()
            .unwrap()
            .identity
            .serial
            .is_none()
        {
            Some(CaptureReason::SerialUnknown)
        } else if self.uncertain {
            Some(CaptureReason::NeedsReopen)
        } else if self.file.is_none() {
            Some(CaptureReason::NoFile)
        } else {
            None
        };
        if let Some(reason) = refusal {
            self.refuse_start(reason);
            return;
        }
        let state = self.connection.as_ref().unwrap().state.as_ref().unwrap();
        let identity = state.identity.clone();
        let report = crate::preflight::evaluate(state, facts);
        self.emit(EngineEvent::PreflightReport { report });
        if !report.can_start() {
            self.emit(EngineEvent::CaptureRefused {
                reason: CaptureReason::PreflightBlocked,
            });
            return;
        }
        let ticket = self.submit(
            Job::StartSession {
                collection: id,
                device: s::device_snapshot(&identity),
                at: self.clock.utc_now(),
            },
            Pending::Start(identity),
        );
        self.starting = Some(ticket);
    }
    pub(super) fn store_answer(&mut self, ticket: u64, answer: s::Result<Answer>) {
        let Some(pending) = self.jobs.remove(&ticket) else {
            return;
        };
        if !matches!(pending, Pending::Interactions(_))
            && matches!(
                &answer,
                Err(s::Error::Commit {
                    outcome: s::CommitOutcome::Unknown | s::CommitOutcome::Saved,
                    ..
                } | s::Error::FileMovedDuringCommit)
            )
        {
            self.uncertain = true;
        }

        match pending {
            Pending::Create(path) | Pending::Open(path) => {
                let create = self.file_creating.take() == Some(ticket);
                self.file = None;
                self.uncertain = false;
                self.session = None;
                self.capture = None;
                match answer {
                    Ok(Answer::File { collections }) => {
                        self.file = Some(path.clone());
                        self.emit(EngineEvent::FileReady { path, collections });
                    }
                    Err(e) => {
                        if create {
                            self.emit(EngineEvent::CreateRefused {
                                reason: (&e).into(),
                            });
                        } else {
                            self.emit(EngineEvent::FileRefused {
                                path,
                                reason: (&e).into(),
                            });
                        }
                    }
                    _ => unreachable!(),
                }
            }
            Pending::Interactions(number) => self.emit(EngineEvent::InteractionsAnswered {
                number,
                refusal: answer.err().map(|_| InteractionReason::Store),
            }),
            Pending::List => match answer {
                Ok(Answer::Collections(collections)) => {
                    if let Some(path) = &self.file {
                        self.emit(EngineEvent::FileReady {
                            path: path.clone(),
                            collections,
                        });
                    }
                }
                Err(e) => self.emit(EngineEvent::CollectionRefused {
                    reason: (&e).into(),
                }),
                _ => unreachable!(),
            },
            Pending::Load => match answer {
                Ok(Answer::Loaded(snapshot, resume_available)) => {
                    let colors: BTreeMap<_, _> = snapshot
                        .canonical_colors
                        .iter()
                        .filter_map(|(id, set)| Some((*id, set.as_ref()?.color.as_ref()?)))
                        .collect();
                    let rows = snapshot
                        .collection
                        .items
                        .iter()
                        .map(|item| LoadedRow {
                            item: item.clone(),
                            color: colors.get(&item.id).map(|c| (*c).into()),
                        })
                        .collect();
                    self.emit(EngineEvent::CollectionLoaded {
                        collection: snapshot.collection,
                        rows,
                        resume_available,
                    });
                }
                Err(e) => self.emit(EngineEvent::CollectionRefused {
                    reason: (&e).into(),
                }),
                _ => unreachable!(),
            },
            Pending::Collection => match answer {
                Ok(Answer::Created(id)) => self.emit(EngineEvent::CollectionCreated { id }),
                Err(e) => self.emit(EngineEvent::CollectionRefused {
                    reason: (&e).into(),
                }),
                _ => unreachable!(),
            },
            Pending::Start(identity) => {
                if self.starting != Some(ticket) {
                    return;
                }
                self.starting = None;
                match answer {
                    Ok(Answer::Started(collection, session)) => {
                        let resumed = session.previous_session_id.is_some();
                        let sid = session.id;
                        let cid = collection.id;
                        let capture = Capture::new(collection, session, self.clock.now())
                            .expect("worker checked opening target");
                        let row = capture.current;
                        let needed = capture.needed();
                        self.capture = Some(capture);
                        self.session = Some(Session {
                            identity: identity.clone(),
                            halted: false,
                        });
                        self.emit(EngineEvent::CaptureStarted {
                            session: sid,
                            collection: cid,
                            resumed,
                            current_row: row,
                            samples_needed: needed,
                        });
                        self.emit(EngineEvent::SessionStarted { identity });
                        self.capture_snapshot();
                        self.load_review_list();
                        // The device may have gone, or been swapped, while the file answered.
                        let same = self
                            .connection
                            .as_ref()
                            .and_then(|c| c.state.as_ref())
                            .zip(self.session.as_ref())
                            .is_some_and(|(now, s)| s.identity.same_device(&now.identity));
                        if !same {
                            self.halt(HaltCause::Disconnected);
                        }
                    }
                    Err(e) => self.emit(EngineEvent::CaptureRefused {
                        reason: match e {
                            s::Error::InvalidSet("reopen required") => CaptureReason::NeedsReopen,
                            s::Error::InvalidSet("nothing to capture") => {
                                CaptureReason::NothingToCapture
                            }
                            s::Error::SessionDeviceDiffers => CaptureReason::SessionDeviceDiffers,
                            s::Error::ActiveSessionElsewhere => {
                                CaptureReason::ActiveSessionElsewhere
                            }
                            s::Error::FileMoved
                            | s::Error::CommittedFileMoved
                            | s::Error::FileMovedDuringCommit => CaptureReason::FileMoved,
                            _ if self.uncertain => CaptureReason::NeedsReopen,
                            ref e => match e.write_failure() {
                                Some(s::WriteFailure::Locked) => CaptureReason::Locked,
                                Some(s::WriteFailure::NoRoom) => CaptureReason::NoRoom,
                                Some(s::WriteFailure::NoPermission) => CaptureReason::NoPermission,
                                _ => CaptureReason::Store,
                            },
                        },
                    }),
                    _ => unreachable!(),
                }
            }
            Pending::Save { row, color, spread } => {
                if self.saving != Some(ticket) {
                    return;
                }
                self.saving = None;
                // The answer is reported even after a halt: it is the only word on this reading.
                let capture = self.capture.as_mut().expect("a save has its capture");
                match answer {
                    Ok(Answer::Saved {
                        remembered,
                        complete,
                    }) => {
                        let collection = capture.collection.id;
                        let next = capture.saved(remembered, complete.is_some(), self.clock.now());
                        self.emit(EngineEvent::RowSaved {
                            row,
                            color,
                            spread,
                            next_row: next.unwrap_or(None),
                        });
                        match next {
                            Ok(Some(_)) => {
                                self.capture_snapshot();
                            }
                            Ok(None) if complete.is_some() => {
                                // Finished: a later disconnect is not a halt, and another may start.
                                self.session = None;
                                let summary = complete.expect("last save has completion figures");
                                self.emit(EngineEvent::CaptureComplete {
                                    collection,
                                    captured: summary.captured,
                                    elapsed_ms: summary.elapsed_ms,
                                    chain_captured: summary.chain_captured,
                                });
                            }
                            Ok(None) => {
                                self.capture_snapshot();
                                self.load_review_list();
                            }
                            Err(_) => self.halt(HaltCause::FileChanged),
                        }
                    }
                    Err(e) => {
                        let (cause, outcome) = failure(&e);
                        self.uncertain = outcome == SaveOutcome::Unknown;
                        // SaveRefused says what became of the set; "discarded" could be untrue.
                        capture.discard();
                        self.emit(EngineEvent::SaveRefused {
                            row,
                            cause,
                            outcome,
                        });
                        self.halt(HaltCause::Save);
                        if self.quitting {
                            self.quitting = false;
                            self.emit(EngineEvent::QuitCancelled);
                        }
                    }
                    _ => unreachable!(),
                }
            }
            Pending::ReviewList(session) => {
                if self
                    .capture
                    .as_ref()
                    .is_some_and(|c| c.session.id == session)
                {
                    match answer {
                        Ok(Answer::ReviewList(rows)) => {
                            self.emit(EngineEvent::ReviewListChanged { rows })
                        }
                        Err(_) => self.halt(HaltCause::FileChanged),
                        _ => unreachable!(),
                    }
                }
            }
            Pending::QueueWrite(action) => {
                if self.saving != Some(ticket) {
                    return;
                }
                self.saving = None;
                match answer {
                    Ok(Answer::Progress(progress)) => {
                        use crate::{capture::QueueMove, store_worker::CaptureWrite};
                        let capture = self.capture.as_mut().unwrap();
                        let preserve = match action {
                            CaptureWrite::Leave(row) => capture.current != Some(row),
                            CaptureWrite::LeaveAll => capture.current.is_some_and(|row| {
                                capture
                                    .collection
                                    .items
                                    .iter()
                                    .any(|i| i.id == row && i.settled)
                            }),
                            _ => false,
                        };
                        let discarded = (preserve
                            && progress.status == c::SessionStatus::Complete
                            && capture.accepted() > 0)
                            .then(|| (capture.current.unwrap(), capture.accepted()));
                        match action {
                            CaptureWrite::Skip(row) => capture.last_move = QueueMove::Skipped(row),
                            CaptureWrite::SetAside(row, _, _) | CaptureWrite::FlagSaved(row) => {
                                let item = capture
                                    .collection
                                    .items
                                    .iter_mut()
                                    .find(|i| i.id == row)
                                    .unwrap();
                                item.state = c::ItemState::SetAside;
                                item.settled = false;
                                capture.last_move = QueueMove::SetAside(row);
                            }
                            CaptureWrite::Choose(_) => capture.place = Place::Review,
                            CaptureWrite::Leave(row) => {
                                capture
                                    .collection
                                    .items
                                    .iter_mut()
                                    .find(|i| i.id == row)
                                    .unwrap()
                                    .settled = true
                            }
                            CaptureWrite::LeaveAll => {
                                for item in &mut capture.collection.items {
                                    if item.state == c::ItemState::SetAside {
                                        item.settled = true;
                                    }
                                }
                            }
                        }
                        let current = match action {
                            CaptureWrite::Choose(None) => None,
                            CaptureWrite::SetAside(..) if capture.place == Place::Review => None,
                            CaptureWrite::FlagSaved(_) if capture.place == Place::Review => {
                                capture.current
                            }
                            CaptureWrite::Leave(row) if capture.current == Some(row) => None,
                            CaptureWrite::LeaveAll if !preserve => None,
                            _ => progress.remembered_item_id,
                        };
                        if preserve && progress.status != c::SessionStatus::Complete {
                            if capture.state != State::Halted {
                                capture.state = if self.scan.is_some() {
                                    State::Scanning
                                } else if capture.accepted() == capture.needed() {
                                    State::Review
                                } else {
                                    State::Waiting
                                };
                            }
                        } else {
                            capture.progress(
                                current,
                                progress.status == c::SessionStatus::Complete,
                                self.clock.now(),
                            );
                        }
                        capture.collection.remembered_item_id = progress.remembered_item_id;
                        if let Some(summary) = progress.summary {
                            self.cancel_scan();
                            if let Some((row, count)) = discarded {
                                self.emit(EngineEvent::SamplesDiscarded {
                                    row,
                                    count,
                                    reason: DiscardReason::Ended,
                                });
                            }
                            self.complete_capture(summary);
                        }
                        self.capture_snapshot();
                        self.load_review_list();
                    }
                    Err(e) => {
                        let (cause, outcome) = failure(&e);
                        self.uncertain = outcome == SaveOutcome::Unknown;
                        let capture = self.capture.as_mut().unwrap();
                        let row = match action {
                            crate::store_worker::CaptureWrite::Skip(row)
                            | crate::store_worker::CaptureWrite::SetAside(row, _, _)
                            | crate::store_worker::CaptureWrite::FlagSaved(row)
                            | crate::store_worker::CaptureWrite::Leave(row) => row,
                            _ => capture.current.unwrap_or(0),
                        };
                        if matches!(
                            action,
                            crate::store_worker::CaptureWrite::Leave(_)
                                | crate::store_worker::CaptureWrite::LeaveAll
                        ) {
                            self.cancel_scan();
                            self.discard_samples(DiscardReason::Halted);
                        } else {
                            capture.discard();
                        }
                        self.emit(EngineEvent::SaveRefused {
                            row,
                            cause,
                            outcome,
                        });
                        self.halt(HaltCause::Save);
                        if self.quitting {
                            self.quitting = false;
                            self.emit(EngineEvent::QuitCancelled);
                        }
                    }
                    _ => unreachable!(),
                }
            }
            Pending::End => {
                if answer.is_err() {
                    // Still active in the file: ending can be asked for again, and the next
                    // open marks it interrupted.
                    self.reject(Rejection::EndNotSaved);
                } else {
                    if let Ok(Answer::Ended(summary)) = answer {
                        let collection = self.capture.as_ref().unwrap().collection.id;
                        self.emit(EngineEvent::SessionSummary {
                            collection,
                            captured: summary.captured,
                            elapsed_ms: summary.elapsed_ms,
                            chain_captured: summary.chain_captured,
                        });
                    }
                    self.capture = None;
                    self.session = None;
                    self.emit(EngineEvent::SessionEnded);
                }
            }
            Pending::QuitWrite => {
                self.submit(Job::Close, Pending::QuitClose);
                self.quit_closing = true;
            }
            Pending::QuitClose => {
                self.file = None;
                self.capture = None;
                self.session = None;
                self.quit_ready = true;
                self.emit(EngineEvent::ReadyToQuit);
            }
            #[cfg(feature = "test-controls")]
            Pending::Hook => {}
        }
        if self.quitting {
            self.quit_progress();
        }
    }
    pub(super) fn record_interactions(&mut self, number: u64, entries: Vec<Interaction>) {
        if !self.answered.insert(number) {
            return;
        }
        let refusal = if self.quitting {
            Some(InteractionReason::Quitting)
        } else if self.uncertain {
            Some(InteractionReason::NeedsReopen)
        } else if self.file.is_none() {
            Some(InteractionReason::NoFile)
        } else if self.starting.is_some() {
            Some(InteractionReason::Starting)
        } else if self.saving.is_some() || self.jobs.values().any(|j| matches!(j, Pending::End)) {
            Some(InteractionReason::Saving)
        } else if self.scan.is_some() {
            Some(InteractionReason::ScanInFlight)
        } else if self
            .capture
            .as_ref()
            .is_some_and(|c| !c.paused && !matches!(c.state, State::Halted | State::Complete))
        {
            Some(InteractionReason::SetWaiting)
        } else {
            None
        };
        if refusal.is_some() {
            self.emit(EngineEvent::InteractionsAnswered { number, refusal });
        } else {
            self.submit(
                Job::RecordInteractions(entries),
                Pending::Interactions(number),
            );
        }
    }
    pub(super) fn capture_rejection(&self) -> Option<Rejection> {
        match &self.session {
            _ if self.quitting => Some(Rejection::Quitting),
            _ if self.saving.is_some() || self.jobs.values().any(|j| matches!(j, Pending::End)) => {
                Some(Rejection::Saving)
            }
            _ if self.starting.is_some() => Some(Rejection::Starting),
            _ if self
                .capture
                .as_ref()
                .is_some_and(|c| c.state == State::Complete) =>
            {
                Some(Rejection::Complete)
            }
            None => Some(Rejection::NoSession),
            Some(s) if s.halted => Some(Rejection::SessionHalted),
            _ if self.scan.is_some() => Some(Rejection::ScanInFlight),
            _ if self.capture.as_ref().is_some_and(|c| c.paused) => Some(Rejection::Paused),
            _ => None,
        }
    }
    pub(super) fn accept_sample(&mut self, row: i64, value: Measurement) {
        let capture = self.capture.as_mut().unwrap();
        match capture.sample(row, value, self.clock.utc_now()) {
            Ok((index, color)) => {
                let accepted = capture.accepted();
                let needed = capture.needed();
                self.emit(EngineEvent::SampleAccepted {
                    row,
                    index,
                    color,
                    accepted,
                    needed,
                });
            }
            Err(e) => {
                self.emit(EngineEvent::CaptureRefused { reason: e.into() });
                self.halt(HaltCause::InvalidMeasurement);
            }
        }
    }
    pub(super) fn save_row(&mut self, row: i64) {
        let rejection = self.capture_rejection().or_else(|| {
            self.capture
                .as_ref()
                .filter(|c| c.current == Some(row) && c.state == State::Review)
                .is_none()
                .then_some(Rejection::NothingToSave)
        });
        if let Some(reason) = rejection {
            self.emit(EngineEvent::TriggerRejected { reason });
            return;
        }
        let capture = self.capture.as_ref().unwrap();
        match capture.reading(self.clock.utc_now()) {
            Ok(reading) => {
                let color = reading
                    .derived
                    .iter()
                    .find(|d| d.scan_mode == capture.session.scan_mode)
                    .and_then(|d| d.color.as_ref())
                    .unwrap()
                    .into();
                let spread = reading.spread.as_ref().map(|s| s.value);
                let elapsed = capture.elapsed_ms(self.clock.now());
                self.capture.as_mut().unwrap().state = State::Saving;
                self.emit(EngineEvent::SavingRow { row });
                let ticket = self.submit(
                    Job::Save {
                        reading: Box::new(reading),
                        elapsed,
                    },
                    Pending::Save { row, color, spread },
                );
                self.saving = Some(ticket);
            }
            Err(e) => {
                self.emit(EngineEvent::CaptureRefused { reason: e.into() });
                self.halt(HaltCause::InvalidMeasurement);
            }
        }
    }
    pub(super) fn retake_sample(&mut self, row: i64, index: u8) {
        if let Some(reason) = self.capture_rejection() {
            self.emit(EngineEvent::TriggerRejected { reason });
            return;
        }
        let capture = self.capture.as_mut().unwrap();
        if capture.current != Some(row) || !capture.retake(index) {
            self.emit(EngineEvent::TriggerRejected {
                reason: Rejection::NoSuchSample,
            });
            return;
        }
        let accepted = capture.accepted();
        let needed = capture.needed();
        self.emit(EngineEvent::SampleRetaken {
            row,
            index,
            accepted,
            needed,
        });
    }
    pub(super) fn discard_samples(&mut self, reason: DiscardReason) {
        if let Some(c) = &mut self.capture
            && c.accepted() > 0
        {
            let row = c.current.unwrap();
            let count = c.accepted();
            c.discard();
            self.emit(EngineEvent::SamplesDiscarded { row, count, reason });
        }
    }
    pub(super) fn sleep(&mut self) {
        if self
            .saving
            .and_then(|ticket| self.jobs.get(&ticket))
            .is_some_and(|pending| {
                matches!(
                    pending,
                    Pending::Save { .. }
                        | Pending::QueueWrite(crate::store_worker::CaptureWrite::SetAside(..))
                )
            })
        {
            return;
        }
        self.cancel_scan();
        self.discard_samples(DiscardReason::Sleep);
        if let Some(c) = &mut self.capture
            && c.state == State::Scanning
        {
            c.discard();
        }
    }

    pub(super) fn cancel_scan(&mut self) {
        if let (Some(c), Some(o)) = (&self.connection, self.scan.take())
            && let Some(w) = &mut self.worker
        {
            w.call(c.id, o, Call::Cancel);
        }
        self.scan_row = None;
    }
    pub(super) fn quit_progress(&mut self) {
        if self.quit_ready || self.quit_closing || self.saving.is_some() || !self.jobs.is_empty() {
            return;
        }
        self.cancel_scan();
        self.discard_samples(DiscardReason::Ended);
        if let Some(c) = &mut self.capture {
            let elapsed = c.elapsed_ms(self.clock.now());
            let id = c.session.id;
            let guard = c.guard_count;
            let job = match c.state {
                State::Complete => None,
                State::Halted => Some(Job::EndSession {
                    id,
                    elapsed,
                    guard,
                    at: self.clock.utc_now(),
                }),
                _ => Some(Job::InterruptSession { id, elapsed, guard }),
            };
            c.discard();
            if let Some(job) = job {
                self.submit(job, Pending::QuitWrite);
                return;
            }
        }
        self.submit(Job::Close, Pending::QuitClose);
        self.quit_closing = true;
    }
}

impl Loop {
    fn load_review_list(&mut self) {
        if let Some(c) = &self.capture {
            self.submit(
                Job::ReviewList(c.collection.id),
                Pending::ReviewList(c.session.id),
            );
        }
    }
    fn complete_capture(&mut self, summary: s::CaptureSummary) {
        let collection = self.capture.as_ref().unwrap().collection.id;
        self.session = None;
        self.emit(EngineEvent::CaptureComplete {
            collection,
            captured: summary.captured,
            elapsed_ms: summary.elapsed_ms,
            chain_captured: summary.chain_captured,
        });
    }
    pub(super) fn review_command(&mut self, command: CaptureCommand) {
        use crate::{capture::QueueMove, store_worker::CaptureWrite};
        let bypass_scan = matches!(
            command,
            CaptureCommand::Pause
                | CaptureCommand::ReviewNow
                | CaptureCommand::LeaveReview
                | CaptureCommand::LeaveAllSetAside
                | CaptureCommand::LeaveSetAside { .. }
        );
        let reason = self.capture_rejection().filter(|reason| {
            !(*reason == Rejection::ScanInFlight && bypass_scan
                || *reason == Rejection::Paused
                    && matches!(
                        command,
                        CaptureCommand::Pause
                            | CaptureCommand::Resume
                            | CaptureCommand::LeaveReview
                            | CaptureCommand::ReviewNow
                    ))
        });
        if let Some(reason) = reason {
            self.reject(reason);
            return;
        }
        let capture = self.capture.as_ref().unwrap();
        let action = match command {
            CaptureCommand::Pause => {
                if capture.paused {
                    self.reject(Rejection::AlreadyPaused);
                    return;
                }
                self.cancel_scan();
                self.discard_samples(DiscardReason::Paused);
                self.capture.as_mut().unwrap().pause(self.clock.now());
                return;
            }
            CaptureCommand::Resume => {
                if !capture.paused {
                    self.reject(Rejection::NotPaused);
                    return;
                }
                self.capture.as_mut().unwrap().resume(self.clock.now());
                return;
            }
            CaptureCommand::Skip { row } => {
                if capture.current != Some(row) {
                    self.reject(Rejection::StaleRow);
                    return;
                }
                if capture.place == Place::Queue && capture.accepted() == 0 {
                    CaptureWrite::Skip(row)
                } else {
                    CaptureWrite::SetAside(row, c::SetAsideCause::SkippedMidSet, capture.samples())
                }
            }
            CaptureCommand::Flag => match capture.last_move {
                QueueMove::Saved(row) => CaptureWrite::FlagSaved(row),
                QueueMove::Skipped(row) => {
                    self.emit(EngineEvent::FlagUnchanged {
                        row,
                        reason: FlagUnchanged::StillWaiting,
                    });
                    return;
                }
                QueueMove::SetAside(row) => {
                    self.emit(EngineEvent::FlagUnchanged {
                        row,
                        reason: FlagUnchanged::AlreadySetAside,
                    });
                    return;
                }
                QueueMove::Nothing => {
                    let Some(row) = capture.current else {
                        self.reject(Rejection::SetWaiting);
                        return;
                    };
                    CaptureWrite::SetAside(row, c::SetAsideCause::FlaggedDamaged, capture.samples())
                }
            },
            CaptureCommand::ChooseReview { row } | CaptureCommand::LeaveSetAside { row } => {
                if capture.place != Place::Review {
                    self.reject(Rejection::NotInReview);
                    return;
                }
                let item = capture
                    .collection
                    .items
                    .iter()
                    .find(|i| i.id == row && i.state == c::ItemState::SetAside);
                if item.is_none()
                    || matches!(command, CaptureCommand::LeaveSetAside { .. })
                        && item.unwrap().settled
                {
                    self.reject(Rejection::NoSuchRow);
                    return;
                }
                if matches!(command, CaptureCommand::ChooseReview { .. }) {
                    self.discard_samples(DiscardReason::Review);
                    CaptureWrite::Choose(Some(row))
                } else {
                    if capture.current == Some(row) {
                        self.cancel_scan();
                        self.discard_samples(DiscardReason::Settled);
                    }
                    CaptureWrite::Leave(row)
                }
            }
            CaptureCommand::LeaveAllSetAside => {
                if capture.place != Place::Review {
                    self.reject(Rejection::NotInReview);
                    return;
                }
                if !capture
                    .collection
                    .items
                    .iter()
                    .any(|i| i.state == c::ItemState::SetAside && !i.settled)
                {
                    self.reject(Rejection::NoSuchRow);
                    return;
                }
                let discard = capture.current.is_some_and(|row| {
                    capture
                        .collection
                        .items
                        .iter()
                        .any(|i| i.id == row && !i.settled)
                });
                if discard {
                    self.cancel_scan();
                    self.discard_samples(DiscardReason::Settled);
                }
                CaptureWrite::LeaveAll
            }
            CaptureCommand::ReviewNow => {
                if capture.place != Place::Queue {
                    self.reject(Rejection::NotInReview);
                    return;
                }
                if !capture
                    .collection
                    .items
                    .iter()
                    .any(|i| i.state == c::ItemState::SetAside)
                {
                    self.reject(Rejection::NoSuchRow);
                    return;
                }
                self.cancel_scan();
                self.discard_samples(DiscardReason::Review);
                let capture = self.capture.as_mut().unwrap();
                if capture.paused {
                    capture.resume(self.clock.now());
                }
                CaptureWrite::Choose(None)
            }
            CaptureCommand::LeaveReview => {
                if capture.place != Place::Review {
                    self.reject(Rejection::NotInReview);
                    return;
                }
                self.end();
                return;
            }
            _ => unreachable!(),
        };
        let capture = self.capture.as_mut().unwrap();
        let session = capture.session.id;
        let elapsed = capture.elapsed_ms(self.clock.now());
        capture.state = State::Saving;
        let ticket = self.submit(
            Job::QueueWrite {
                session,
                action: action.clone(),
                elapsed,
                at: self.clock.utc_now(),
            },
            Pending::QueueWrite(action),
        );
        self.saving = Some(ticket);
    }
}
