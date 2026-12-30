//! Pure start gate. These development boundaries await hardware evidence.
use spectro_device::{CalibrationSignal, DeviceKind, DeviceState};
pub const BATTERY_PREFLIGHT_WARN_LEVEL: u8 = 20;
pub const BATTERY_PREFLIGHT_BLOCK_LEVEL: u8 = 5;
pub const STORAGE_WARN_BYTES: u64 = 1_000_000_000;
pub const STORAGE_BLOCK_BYTES: u64 = 200_000_000;
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ShellFacts {
    pub free_bytes: Option<u64>,
    pub output_muted: Option<bool>,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Check {
    Pass,
    Warn,
    Block,
    Unknown,
    NotApplicableSimulated,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Report {
    pub battery: Check,
    pub calibration: Check,
    pub authorization: Check,
    pub storage: Check,
    pub muted_audio: bool,
}
impl Report {
    pub fn can_start(self) -> bool {
        // Unknown calibration is explicitly non-blocking; an unknown authorization cannot authorize.
        ![
            self.battery,
            self.calibration,
            self.authorization,
            self.storage,
        ]
        .contains(&Check::Block)
            && self.authorization != Check::Unknown
    }
}
pub fn evaluate(state: &DeviceState, facts: ShellFacts) -> Report {
    let boundary = |value: Option<u64>, warn, block| match value {
        None => Check::Unknown,
        Some(v) if v < block => Check::Block,
        Some(v) if v < warn => Check::Warn,
        Some(_) => Check::Pass,
    };
    Report {
        battery: boundary(
            state.battery_percent.map(u64::from),
            u64::from(BATTERY_PREFLIGHT_WARN_LEVEL),
            u64::from(BATTERY_PREFLIGHT_BLOCK_LEVEL),
        ),
        calibration: match state.calibration {
            CalibrationSignal::Due => Check::Block,
            CalibrationSignal::NotDue => Check::Pass,
            CalibrationSignal::Unknown => Check::Unknown,
        },
        authorization: if state.identity.kind == DeviceKind::Simulated {
            Check::NotApplicableSimulated
        } else {
            Check::Unknown
        },
        storage: boundary(facts.free_bytes, STORAGE_WARN_BYTES, STORAGE_BLOCK_BYTES),
        muted_audio: facts.output_muted == Some(true),
    }
}
