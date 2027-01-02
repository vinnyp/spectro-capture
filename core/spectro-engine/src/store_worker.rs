//! The sole file owner. No database call runs on the coordinator.
use crate::file_state::FileOwner;
use spectro_catalog as c;
use spectro_store as s;
use std::{path::PathBuf, sync::mpsc};
pub(crate) enum Job {
    Create {
        path: PathBuf,
        lock: PathBuf,
    },
    Open {
        path: PathBuf,
        lock: PathBuf,
    },
    RecordInteractions(Vec<s::Interaction>),
    ListCollections,
    LoadCollection(i64),
    CreateCollection {
        name: String,
        rows: Vec<c::NewItem>,
        at: String,
    },
    StartSession {
        collection: i64,
        device: c::DeviceSnapshot,
        at: String,
    },
    Save {
        reading: Box<c::Reading>,
        elapsed: i64,
    },
    QueueWrite {
        session: i64,
        action: CaptureWrite,
        elapsed: i64,
        at: String,
    },
    ReviewList(i64),
    EndSession {
        id: i64,
        elapsed: i64,
        guard: i64,
        at: String,
    },
    InterruptSession {
        id: i64,
        elapsed: i64,
        guard: i64,
    },
    Close,
    #[cfg(feature = "test-controls")]
    FailSave(s::Error),
    #[cfg(feature = "test-controls")]
    Hook(Box<dyn FnOnce(&mut s::Writer) + Send>),
}
#[derive(Clone, Debug)]
pub(crate) enum CaptureWrite {
    Skip(i64),
    SetAside(i64, c::SetAsideCause, Vec<c::Sample>),
    FlagSaved(i64),
    Choose(Option<i64>),
    Leave(i64),
    LeaveAll,
}
#[derive(Debug)]
pub(crate) enum Answer {
    File {
        collections: Vec<s::CollectionSummary>,
    },
    Collections(Vec<s::CollectionSummary>),
    Loaded(s::CollectionSnapshot, bool),
    Created(i64),
    Started(c::Collection, c::Session),
    Saved {
        remembered: Option<i64>,
        complete: Option<s::CaptureSummary>,
    },
    Progress(c::WriteProgress),
    ReviewList(Vec<c::SetAsideRow>),
    Ended(s::CaptureSummary),
    Done,
}
pub(crate) struct Worker(mpsc::Sender<(u64, Job)>);
impl Worker {
    pub fn new(
        reply: impl Fn(u64, s::Result<Answer>) + Send + 'static,
        moved: impl Fn() + Send + 'static,
        fatal: impl Fn() + Send + 'static,
    ) -> Self {
        let (tx, rx) = mpsc::channel();
        std::thread::Builder::new()
            .name("spectro-store-writer".into())
            .spawn(move || {
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    let mut owner = FileOwner::default();
                    let mut pending = None;
                    let mut idle_allowed = true;
                    let mut quarantined = false;
                    #[cfg(feature = "test-controls")]
                    let mut failure = None;
                    while let Some((ticket, job)) = pending.take().or_else(|| rx.recv().ok()) {
                        let interactions = matches!(job, Job::RecordInteractions(_));
                        let is_save = matches!(job, Job::Save { .. } | Job::QueueWrite { .. });
                        if matches!(job, Job::Open { .. } | Job::Create { .. }) {
                            idle_allowed = true;
                            quarantined = false;
                        }
                        #[cfg(feature = "test-controls")]
                        if let Job::FailSave(error) = job {
                            failure = Some(error);
                            reply(ticket, Ok(Answer::Done));
                            continue;
                        }
                        let blocked = quarantined
                            && matches!(
                                job,
                                Job::RecordInteractions(_)
                                    | Job::CreateCollection { .. }
                                    | Job::StartSession { .. }
                                    | Job::Save { .. }
                                    | Job::QueueWrite { .. }
                                    | Job::EndSession { .. }
                                    | Job::InterruptSession { .. }
                            );
                        #[cfg(feature = "test-controls")]
                        let result = if blocked {
                            Err(s::Error::InvalidSet("reopen required"))
                        } else if is_save && failure.is_some() {
                            Err(failure.take().unwrap())
                        } else {
                            execute(&mut owner, job)
                        };
                        #[cfg(not(feature = "test-controls"))]
                        let result = if blocked {
                            Err(s::Error::InvalidSet("reopen required"))
                        } else {
                            execute(&mut owner, job)
                        };
                        if is_save && result.is_err() {
                            idle_allowed = false;
                        }
                        if !interactions
                            && matches!(
                                &result,
                                Err(s::Error::Commit {
                                    outcome: s::CommitOutcome::Unknown | s::CommitOutcome::Saved,
                                    ..
                                } | s::Error::FileMovedDuringCommit)
                            )
                        {
                            quarantined = true;
                            idle_allowed = false;
                        }
                        reply(ticket, result);
                        match rx.try_recv() {
                            Ok(job) => pending = Some(job),
                            Err(mpsc::TryRecvError::Disconnected) => break,
                            Err(mpsc::TryRecvError::Empty) => {
                                if idle_allowed && matches!(owner.idle(), Err(s::Error::FileMoved))
                                {
                                    moved();
                                }
                            }
                        }
                    }
                }));
                if result.is_err() {
                    fatal();
                }
            })
            .expect("could not start store worker");
        Self(tx)
    }
    pub fn send(&self, ticket: u64, job: Job) {
        self.0
            .send((ticket, job))
            .unwrap_or_else(|_| panic!("store worker stopped"));
    }
}
fn execute(owner: &mut FileOwner, job: Job) -> s::Result<Answer> {
    match job {
        Job::Create { path, lock } => {
            owner.create(&path, &lock)?;
            Ok(Answer::File {
                collections: owner.writer().unwrap().reader()?.collections()?,
            })
        }
        Job::Open { path, lock } => {
            owner.open(&path, &lock)?;
            Ok(Answer::File {
                collections: owner.writer().unwrap().reader()?.collections()?,
            })
        }
        Job::Close => {
            owner.close()?;
            Ok(Answer::Done)
        }
        other => {
            let w = owner.writer().ok_or(s::Error::Missing)?;
            match other {
                Job::RecordInteractions(entries) => {
                    w.record_interactions(&entries)?;
                    Ok(Answer::Done)
                }
                Job::ListCollections => Ok(Answer::Collections(w.reader()?.collections()?)),
                Job::LoadCollection(id) => {
                    let r = w.reader()?;
                    let snapshot = r.collection_with_colors(id)?;
                    let resume = r
                        .open_session(id)?
                        .is_some_and(|s| s.status == c::SessionStatus::Interrupted);
                    Ok(Answer::Loaded(snapshot, resume))
                }
                Job::CreateCollection { name, rows, at } => {
                    Ok(Answer::Created(w.create_collection(&name, &rows, &at)?))
                }
                Job::StartSession {
                    collection,
                    device,
                    at,
                } => {
                    let c = w.reader()?.collection(collection)?;
                    if !matches!(
                        c::opening_target(&c.items, c.remembered_item_id),
                        c::QueueTarget::Row(_) | c::QueueTarget::SetAside
                    ) {
                        return Err(s::Error::InvalidSet("nothing to capture"));
                    }
                    let session = w.start_session(collection, &device, &at)?;
                    Ok(Answer::Started(c, session))
                }
                Job::Save { reading, elapsed } => {
                    let saved = w.save_set(&reading, elapsed)?;
                    w.path_is_current()?;
                    Ok(Answer::Saved {
                        remembered: saved.progress.remembered_item_id,
                        complete: saved.progress.summary,
                    })
                }
                Job::ReviewList(id) => Ok(Answer::ReviewList(w.reader()?.set_aside_list(id)?)),
                Job::QueueWrite {
                    session,
                    action,
                    elapsed,
                    at,
                } => {
                    let progress = match action {
                        CaptureWrite::Skip(row) => w.skip_pending(session, row, elapsed, &at)?,
                        CaptureWrite::SetAside(row, cause, samples) => {
                            w.set_aside(session, row, cause, &samples, elapsed, &at)?
                        }
                        CaptureWrite::FlagSaved(row) => {
                            w.flag_after_capture(session, row, elapsed, &at)?
                        }
                        CaptureWrite::Choose(row) => w.choose_review(session, row, elapsed, &at)?,
                        CaptureWrite::Leave(row) => {
                            w.leave_set_aside(session, row, elapsed, &at)?
                        }
                        CaptureWrite::LeaveAll => w.leave_all_set_aside(session, elapsed, &at)?,
                    };
                    w.path_is_current()?;
                    Ok(Answer::Progress(progress))
                }
                Job::EndSession {
                    id,
                    elapsed,
                    guard,
                    at,
                } => {
                    let summary = w.end_session(id, elapsed, guard, &at)?;
                    w.path_is_current()?;
                    Ok(Answer::Ended(summary))
                }
                Job::InterruptSession { id, elapsed, guard } => {
                    w.interrupt_session(id, elapsed, guard)?;
                    Ok(Answer::Done)
                }
                #[cfg(feature = "test-controls")]
                Job::Hook(hook) => {
                    hook(w);
                    Ok(Answer::Done)
                }
                _ => unreachable!(),
            }
        }
    }
}
