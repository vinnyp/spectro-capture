use spectro_catalog as cat;
use spectro_engine::{capture as c, coordinator as e, preflight as p};
macro_rules! values {
    ($name:ident,$source:ty,$($variant:ident),+) => {
        #[derive(Clone,Copy,Debug,uniffi::Enum)] pub enum $name {$($variant),+}
        impl From<$source> for $name {fn from(v:$source)->Self {match v {$(<$source>::$variant=>Self::$variant),+}}}
    }
}
values!(
    FileReason,
    e::FileReason,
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
    Busy,
    Other
);
values!(
    CollectionReason,
    e::CollectionReason,
    NeedsReopen,
    NoFile,
    DuplicateName,
    DuplicateCode,
    Invalid,
    NotFound,
    Busy,
    FileMoved,
    Other
);
values!(
    CaptureReason,
    e::CaptureReason,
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
    InvalidMeasurement
);
values!(
    SaveCause,
    e::SaveCause,
    Locked,
    NoRoom,
    NoPermission,
    Io,
    FileMoved,
    Other
);
values!(
    SaveOutcome,
    e::SaveOutcome,
    NotSaved,
    Unknown,
    InTheMovedFile
);
values!(
    DiscardReason,
    e::DiscardReason,
    Sleep,
    Halted,
    Ended,
    Paused,
    Review,
    Settled
);
values!(
    Check,
    p::Check,
    Pass,
    Warn,
    Block,
    Unknown,
    NotApplicableSimulated
);
values!(ItemState, cat::ItemState, Pending, Captured, SetAside);
#[derive(Clone, Debug, uniffi::Record)]
pub struct ShellFacts {
    pub free_bytes: Option<u64>,
    pub output_muted: Option<bool>,
}
impl From<ShellFacts> for p::ShellFacts {
    fn from(v: ShellFacts) -> Self {
        Self {
            free_bytes: v.free_bytes,
            output_muted: v.output_muted,
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct PreflightReport {
    pub battery: Check,
    pub calibration: Check,
    pub authorization: Check,
    pub storage: Check,
    pub muted_audio: bool,
}
impl From<p::Report> for PreflightReport {
    fn from(v: p::Report) -> Self {
        Self {
            battery: v.battery.into(),
            calibration: v.calibration.into(),
            authorization: v.authorization.into(),
            storage: v.storage.into(),
            muted_audio: v.muted_audio,
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct CollectionSummary {
    pub id: i64,
    pub name: String,
    pub total: i64,
    pub captured: i64,
    pub resume_available: bool,
}
// The engine owns the store boundary; the FFI never calls it.
impl From<e::CollectionSummary> for CollectionSummary {
    fn from(v: e::CollectionSummary) -> Self {
        Self {
            id: v.id,
            name: v.name,
            total: v.total,
            captured: v.captured,
            resume_available: v.resume_available,
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct Collection {
    pub id: i64,
    pub name: String,
    pub samples_per_row: u8,
    pub scan_mode: String,
    pub illuminant: String,
    pub observer: String,
    pub remembered_item_id: Option<i64>,
}
impl From<cat::Collection> for Collection {
    fn from(v: cat::Collection) -> Self {
        Self {
            id: v.id,
            name: v.name,
            samples_per_row: v.samples_per_row,
            scan_mode: v.scan_mode,
            illuminant: v.illuminant,
            observer: v.observer,
            remembered_item_id: v.remembered_item_id,
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct NewItem {
    pub code: String,
    pub name: Option<String>,
    pub alternate_code: Option<String>,
    pub alternate_name: Option<String>,
}
impl From<NewItem> for cat::NewItem {
    fn from(v: NewItem) -> Self {
        Self {
            code: v.code,
            name: v.name,
            alternate_code: v.alternate_code,
            alternate_name: v.alternate_name,
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct RowColor {
    pub l: f64,
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub h: f64,
    pub xyz: Vec<f64>,
    pub outside_srgb: bool,
}
impl From<c::RowColor> for RowColor {
    fn from(v: c::RowColor) -> Self {
        Self {
            l: v.l,
            a: v.a,
            b: v.b,
            c: v.c,
            h: v.h,
            xyz: v.xyz.to_vec(),
            outside_srgb: v.outside_srgb,
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct LoadedRow {
    pub id: i64,
    pub position: i64,
    pub code: String,
    pub name: Option<String>,
    pub state: ItemState,
    pub settled: bool,
    pub color: Option<RowColor>,
}
impl From<e::LoadedRow> for LoadedRow {
    fn from(v: e::LoadedRow) -> Self {
        Self {
            id: v.item.id,
            position: v.item.position,
            code: v.item.code,
            name: v.item.name,
            state: v.item.state.into(),
            settled: v.item.settled,
            color: v.color.map(Into::into),
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct DisplayGamut {
    pub red_x: f64,
    pub red_y: f64,
    pub green_x: f64,
    pub green_y: f64,
    pub blue_x: f64,
    pub blue_y: f64,
    pub white_x: f64,
    pub white_y: f64,
}
#[derive(Debug, uniffi::Error)]
pub enum GamutError {
    InvalidInput,
}
impl std::fmt::Display for GamutError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("invalid gamut input")
    }
}
impl std::error::Error for GamutError {}
#[uniffi::export]
pub fn cannot_show(xyz: Vec<f64>, display: Option<DisplayGamut>) -> Result<bool, GamutError> {
    let xyz = xyz.try_into().map_err(|_| GamutError::InvalidInput)?;
    let space = display.map_or(spectro_color::RgbSpace::SRGB, |d| spectro_color::RgbSpace {
        primaries: [
            [d.red_x, d.red_y],
            [d.green_x, d.green_y],
            [d.blue_x, d.blue_y],
        ],
        white: [d.white_x, d.white_y],
    });
    spectro_color::gamut_clipped(xyz, space).map_err(|_| GamutError::InvalidInput)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn display_gamut_and_default_srgb_follow_the_color_test() {
        let xyz = spectro_color::derive_spectrum(
            400.,
            10.,
            &(0..31)
                .map(|i| {
                    0.01 + 0.98 * (-0.5 * ((400. + f64::from(i) * 10. - 530.) / 18.).powi(2)).exp()
                })
                .collect::<Vec<_>>(),
        )
        .unwrap()
        .xyz;
        assert!(cannot_show(xyz.to_vec(), None).unwrap());
        let srgb = spectro_color::RgbSpace::SRGB;
        let display = DisplayGamut {
            red_x: srgb.primaries[0][0],
            red_y: srgb.primaries[0][1],
            green_x: srgb.primaries[1][0],
            green_y: srgb.primaries[1][1],
            blue_x: srgb.primaries[2][0],
            blue_y: srgb.primaries[2][1],
            white_x: srgb.white[0],
            white_y: srgb.white[1],
        };
        assert!(cannot_show(xyz.to_vec(), Some(display)).unwrap());
        let wide = DisplayGamut {
            red_x: 0.7347,
            red_y: 0.2653,
            green_x: 0.1152,
            green_y: 0.8264,
            blue_x: 0.1566,
            blue_y: 0.0177,
            white_x: 0.3457,
            white_y: 0.3585,
        };
        assert!(cannot_show(vec![60., 30., 5.], None).unwrap());
        assert!(!cannot_show(vec![60., 30., 5.], Some(wide)).unwrap());
        assert!(!cannot_show(vec![0.; 3], None).unwrap());
        assert!(cannot_show(vec![0.; 2], None).is_err());
        assert!(cannot_show(vec![f64::NAN; 3], None).is_err());
    }
}

values!(CapturePlace, c::Place, Queue, Review);
values!(
    FlagUnchangedReason,
    e::FlagUnchanged,
    StillWaiting,
    AlreadySetAside
);
values!(
    SetAsideCause,
    cat::SetAsideCause,
    SkippedMidSet,
    FlaggedDamaged,
    FlaggedAfterCapture
);
#[derive(Clone, Debug, uniffi::Record)]
pub struct SetAsideRow {
    pub item_id: i64,
    pub code: String,
    pub name: Option<String>,
    pub settled: bool,
    pub latest_cause: SetAsideCause,
    pub attempts: i64,
    pub samples_kept: i64,
}
impl From<cat::SetAsideRow> for SetAsideRow {
    fn from(v: cat::SetAsideRow) -> Self {
        Self {
            item_id: v.item_id,
            code: v.code,
            name: v.name,
            settled: v.settled,
            latest_cause: v.latest_cause.into(),
            attempts: v.attempts,
            samples_kept: v.samples_kept,
        }
    }
}
#[derive(Clone, Copy, Debug, uniffi::Enum)]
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
impl From<CaptureCommand> for e::CaptureCommand {
    fn from(v: CaptureCommand) -> Self {
        match v {
            CaptureCommand::Trigger { row } => Self::Trigger { row },
            CaptureCommand::Save { row } => Self::Save { row },
            CaptureCommand::Retake { row, index } => Self::Retake { row, index },
            CaptureCommand::Pause => Self::Pause,
            CaptureCommand::Resume => Self::Resume,
            CaptureCommand::Skip { row } => Self::Skip { row },
            CaptureCommand::Flag => Self::Flag,
            CaptureCommand::ChooseReview { row } => Self::ChooseReview { row },
            CaptureCommand::LeaveSetAside { row } => Self::LeaveSetAside { row },
            CaptureCommand::LeaveAllSetAside => Self::LeaveAllSetAside,
            CaptureCommand::ReviewNow => Self::ReviewNow,
            CaptureCommand::LeaveReview => Self::LeaveReview,
            CaptureCommand::End => Self::End,
        }
    }
}
