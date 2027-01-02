use spectro_engine::coordinator as e;

#[derive(Clone, Debug, uniffi::Record)]
pub struct Interaction {
    pub session_id: Option<i64>,
    pub elapsed_ms: i64,
    pub recorded_at: String,
    pub version: String,
    pub step: Option<i64>,
    pub kind: String,
    pub action: Option<String>,
    pub input: Option<String>,
    pub surface: Option<String>,
    pub outcome: Option<String>,
    pub reason: Option<String>,
    pub item_id: Option<i64>,
    pub target_item_id: Option<i64>,
    pub needed: Option<Vec<String>>,
    /// Snapshot at the input, not at its eventual acknowledgement.
    pub waiting: bool,
}
impl From<Interaction> for e::Interaction {
    fn from(v: Interaction) -> Self {
        Self {
            session_id: v.session_id,
            elapsed_ms: v.elapsed_ms,
            recorded_at: v.recorded_at,
            version: v.version,
            step: v.step,
            kind: v.kind,
            action: v.action,
            input: v.input,
            surface: v.surface,
            outcome: v.outcome,
            reason: v.reason,
            item_id: v.item_id,
            target_item_id: v.target_item_id,
            needed: v.needed,
            waiting: v.waiting,
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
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
impl From<e::InteractionReason> for InteractionReason {
    fn from(v: e::InteractionReason) -> Self {
        match v {
            e::InteractionReason::NoFile => Self::NoFile,
            e::InteractionReason::ScanInFlight => Self::ScanInFlight,
            e::InteractionReason::SetWaiting => Self::SetWaiting,
            e::InteractionReason::Saving => Self::Saving,
            e::InteractionReason::Starting => Self::Starting,
            e::InteractionReason::Quitting => Self::Quitting,
            e::InteractionReason::NeedsReopen => Self::NeedsReopen,
            e::InteractionReason::Store => Self::Store,
        }
    }
}
#[cfg(test)]
mod tests {
    use crate::boundary::*;
    use spectro_engine::coordinator as e;
    #[test]
    fn acknowledgements_keep_the_number_and_refusal() {
        for (reason, expected) in [
            (e::InteractionReason::NoFile, InteractionReason::NoFile),
            (
                e::InteractionReason::ScanInFlight,
                InteractionReason::ScanInFlight,
            ),
            (
                e::InteractionReason::SetWaiting,
                InteractionReason::SetWaiting,
            ),
            (e::InteractionReason::Saving, InteractionReason::Saving),
            (e::InteractionReason::Starting, InteractionReason::Starting),
            (e::InteractionReason::Quitting, InteractionReason::Quitting),
            (
                e::InteractionReason::NeedsReopen,
                InteractionReason::NeedsReopen,
            ),
            (e::InteractionReason::Store, InteractionReason::Store),
        ] {
            let event: EngineEvent = e::EngineEvent::InteractionsAnswered {
                number: 47,
                refusal: Some(reason),
            }
            .into();
            let EngineEvent::InteractionsAnswered { number, refusal } = event else {
                panic!("wrong event")
            };
            assert_eq!(number, 47);
            assert_eq!(refusal, Some(expected));
        }
        let event: EngineEvent = e::EngineEvent::InteractionsAnswered {
            number: 48,
            refusal: None,
        }
        .into();
        assert!(matches!(
            event,
            EngineEvent::InteractionsAnswered {
                number: 48,
                refusal: None
            }
        ));
    }
}
