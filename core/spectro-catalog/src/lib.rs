//! Pure collection, measurement and capture queue values. No I/O or clock.
#![forbid(unsafe_code)]

use icu_casemap::CaseMapper;
use icu_normalizer::DecomposingNormalizer;
use icu_properties::{CodePointSetData, props::WhiteSpace};

pub const UNICODE_VERSION: &str = "18.0.0";

/// Import R2.3: White_Space collapse, NFD, full default fold, NFD.
pub fn comparison_key(text: &str) -> String {
    let whitespace = CodePointSetData::new::<WhiteSpace>();
    let mut collapsed = String::new();
    let mut space = false;
    for ch in text.chars() {
        if whitespace.contains(ch) {
            space = !collapsed.is_empty();
        } else {
            if space {
                collapsed.push(' ');
            }
            collapsed.push(ch);
            space = false;
        }
    }
    let nfd = DecomposingNormalizer::new_nfd();
    nfd.normalize(&CaseMapper::new().fold_string(&nfd.normalize(&collapsed)))
        .into_owned()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ItemState {
    Pending,
    Captured,
    SetAside,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item {
    pub id: i64,
    pub collection_id: i64,
    pub position: i64,
    pub code: String,
    pub name: Option<String>,
    pub alternate_code: Option<String>,
    pub alternate_name: Option<String>,
    pub state: ItemState,
    pub settled: bool,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NewItem {
    pub code: String,
    pub name: Option<String>,
    pub alternate_code: Option<String>,
    pub alternate_name: Option<String>,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Collection {
    pub id: i64,
    pub name: String,
    pub samples_per_row: u8,
    pub scan_mode: String,
    pub illuminant: String,
    pub observer: String,
    pub remembered_item_id: Option<i64>,
    pub remembered_in_review: bool,
    pub created_at: String,
    pub items: Vec<Item>,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum QueueTarget {
    Row(i64),
    SetAside,
    NothingToCapture,
}
/// Next pending after this row, wrapping to the first pending at the end.
pub fn next_pending(items: &[Item], after: Option<i64>) -> Option<i64> {
    let mut ordered: Vec<_> = items.iter().collect();
    ordered.sort_by_key(|i| (i.position, i.id));
    let pivot = after.and_then(|id| ordered.iter().position(|i| i.id == id));
    let start = pivot.map_or(0, |p| p + 1);
    ordered[start..]
        .iter()
        .chain(ordered[..start].iter())
        .find(|i| i.state == ItemState::Pending)
        .map(|i| i.id)
}
pub fn opening_target(items: &[Item], remembered: Option<i64>) -> QueueTarget {
    if let Some(id) = remembered.filter(|id| {
        items
            .iter()
            .any(|i| i.id == *id && i.state == ItemState::Pending)
    }) {
        return QueueTarget::Row(id);
    }
    next_pending(items, remembered).map_or_else(
        || {
            if items
                .iter()
                .any(|i| i.state == ItemState::SetAside && !i.settled)
            {
                QueueTarget::SetAside
            } else {
                QueueTarget::NothingToCapture
            }
        },
        QueueTarget::Row,
    )
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SessionStatus {
    Active,
    Interrupted,
    Ended,
    Complete,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SessionExit {
    QuitCapturing,
    QuitPaused,
    Crash,
    Sleep,
    End,
    QueueExhausted,
}
pub fn status_after(exit: SessionExit) -> SessionStatus {
    match exit {
        SessionExit::QuitCapturing | SessionExit::QuitPaused | SessionExit::Crash => {
            SessionStatus::Interrupted
        }
        SessionExit::Sleep => SessionStatus::Active,
        SessionExit::End => SessionStatus::Ended,
        SessionExit::QueueExhausted => SessionStatus::Complete,
    }
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceSnapshot {
    pub kind: String,
    pub model: Option<String>,
    pub serial: Option<String>,
    pub firmware: Option<String>,
}
#[derive(Clone, Debug, PartialEq)]
pub struct Spectrum {
    pub start_nm: f64,
    pub end_nm: f64,
    pub step_nm: f64,
    pub values: Vec<f64>,
}
#[derive(Clone, Debug, PartialEq)]
pub struct ModeValue {
    pub scan_mode: String,
    pub spectrum: Option<Spectrum>,
    pub xyz: Option<[f64; 3]>,
    pub illuminant: Option<String>,
    pub observer: Option<String>,
}
#[derive(Clone, Debug, PartialEq)]
pub struct Sample {
    pub measured_at: String,
    pub values: Vec<ModeValue>,
    pub raw_payload: Option<Vec<u8>>,
}
#[derive(Clone, Debug, PartialEq)]
pub struct Spread {
    pub value: f64,
    pub statistic: String,
    pub scan_mode: String,
    pub illuminant: String,
    pub observer: String,
    pub agreement: String,
}
#[derive(Clone, Debug, PartialEq)]
pub struct DerivedColor {
    pub xyz: [f64; 3],
    pub lab: [f64; 3],
    pub lch: [f64; 3],
    pub luv: [f64; 3],
    pub srgb: [f64; 3],
    pub hsl: [f64; 3],
    pub gamut_clipped: bool,
}
#[derive(Clone, Debug, PartialEq)]
pub struct DerivedSet {
    pub scan_mode: String,
    pub illuminant: Option<String>,
    pub observer: Option<String>,
    pub version: i64,
    pub absent_reason: Option<String>,
    pub color: Option<DerivedColor>,
}
#[derive(Clone, Debug, PartialEq)]
pub struct Reading {
    pub item_id: i64,
    pub session_id: Option<i64>,
    pub measured_at: String,
    pub recorded_at: String,
    pub device: DeviceSnapshot,
    pub averaging_basis: Option<String>,
    pub averaging_version: Option<i64>,
    pub spread: Option<Spread>,
    pub values: Vec<ModeValue>,
    pub samples: Vec<Sample>,
    pub derived: Vec<DerivedSet>,
}
/// The immutable measurement together with its file identity and history marks.
#[derive(Clone, Debug, PartialEq)]
pub struct StoredReading {
    pub id: i64,
    pub sequence: i64,
    pub is_current: bool,
    pub predecessor_id: Option<i64>,
    pub reason: String,
    pub never_true: bool,
    pub quarantined: bool,
    pub measurement: Reading,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Session {
    pub id: i64,
    pub collection_id: i64,
    pub previous_session_id: Option<i64>,
    pub status: SessionStatus,
    pub samples_per_row: u8,
    pub scan_mode: String,
    pub device: DeviceSnapshot,
    pub started_at: String,
    pub ended_at: Option<String>,
    pub elapsed_ms: i64,
    pub guard_count: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SetAsideCause {
    SkippedMidSet,
    FlaggedDamaged,
    FlaggedAfterCapture,
}
impl SetAsideCause {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::SkippedMidSet => "skipped_mid_set",
            Self::FlaggedDamaged => "flagged_damaged",
            Self::FlaggedAfterCapture => "flagged_after_capture",
        }
    }
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UnknownSetAsideCause(pub String);
impl std::fmt::Display for UnknownSetAsideCause {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "unknown set-aside cause: {}", self.0)
    }
}
impl std::error::Error for UnknownSetAsideCause {}
impl std::str::FromStr for SetAsideCause {
    type Err = UnknownSetAsideCause;
    fn from_str(text: &str) -> Result<Self, Self::Err> {
        match text {
            "skipped_mid_set" => Ok(Self::SkippedMidSet),
            "flagged_damaged" => Ok(Self::FlaggedDamaged),
            "flagged_after_capture" => Ok(Self::FlaggedAfterCapture),
            _ => Err(UnknownSetAsideCause(text.into())),
        }
    }
}
impl std::fmt::Display for SetAsideCause {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.as_str())
    }
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SetAsideRow {
    pub item_id: i64,
    pub code: String,
    pub name: Option<String>,
    pub settled: bool,
    pub latest_cause: SetAsideCause,
    pub attempts: i64,
    pub samples_kept: i64,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WriteProgress {
    pub summary: Option<CaptureSummary>,
    pub status: SessionStatus,
    pub remembered_item_id: Option<i64>,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SavedSet {
    pub reading_id: i64,
    pub progress: WriteProgress,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CaptureSummary {
    pub captured: i64,
    pub elapsed_ms: i64,
    pub chain_captured: i64,
}
