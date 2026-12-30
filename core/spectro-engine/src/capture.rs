//! Pure queue and accepted sample set; timestamps are supplied by the coordinator.
use spectro_catalog as c;
use spectro_device as d;
use std::time::Duration;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CaptureError {
    NonSpectralUnsupported,
    RawPayloadUnsupported,
    ModesDiffer,
    InvalidColor,
    NoPendingRow,
    /// Another tool changed the collection while it was being scanned.
    QueueChanged,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum State {
    Starting,
    Waiting,
    Scanning,
    Saving,
    Complete,
    Halted,
}
#[derive(Clone, Debug, PartialEq)]
pub struct RowColor {
    pub l: f64,
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub h: f64,
    pub xyz: [f64; 3],
    pub outside_srgb: bool,
}
impl From<&c::DerivedColor> for RowColor {
    fn from(v: &c::DerivedColor) -> Self {
        Self {
            l: v.lab[0],
            a: v.lab[1],
            b: v.lab[2],
            c: v.lch[1],
            h: v.lch[2],
            xyz: v.xyz,
            outside_srgb: v.gamut_clipped,
        }
    }
}
fn mode_name(mode: d::ScanMode) -> &'static str {
    match mode {
        d::ScanMode::M0 => "M0",
        d::ScanMode::M1 => "M1",
        d::ScanMode::M2 => "M2",
    }
}
pub struct Capture {
    pub collection: c::Collection,
    pub session: c::Session,
    pub current: i64,
    pub(crate) state: State,
    pub guard_count: i64,
    samples: Vec<c::Sample>,
    elapsed: Duration,
    since: Option<Duration>,
}
impl Capture {
    pub fn new(
        collection: c::Collection,
        session: c::Session,
        now: Duration,
    ) -> Result<Self, CaptureError> {
        let c::QueueTarget::Row(current) =
            c::opening_target(&collection.items, collection.remembered_item_id)
        else {
            return Err(CaptureError::NoPendingRow);
        };
        let elapsed = u64::try_from(session.elapsed_ms).unwrap_or(0);
        Ok(Self {
            collection,
            session,
            current,
            state: State::Waiting,
            guard_count: 0,
            samples: vec![],
            elapsed: Duration::from_millis(elapsed),
            since: Some(now),
        })
    }
    pub fn elapsed_ms(&self, now: Duration) -> i64 {
        i64::try_from(
            (self.elapsed + self.since.map_or(Duration::ZERO, |s| now.saturating_sub(s)))
                .as_millis(),
        )
        .unwrap_or(i64::MAX)
    }
    pub fn halt(&mut self, now: Duration) {
        if let Some(s) = self.since.take() {
            self.elapsed += now.saturating_sub(s);
        }
        self.samples.clear();
        self.state = State::Halted;
    }
    pub fn discard(&mut self) {
        self.samples.clear();
        if self.state != State::Halted && self.state != State::Complete {
            self.state = State::Waiting;
        }
    }
    pub fn accepted(&self) -> u8 {
        self.samples.len() as u8
    }
    pub fn needed(&self) -> u8 {
        self.session.samples_per_row
    }
    pub fn sample(
        &mut self,
        row: i64,
        value: d::Measurement,
        at: String,
    ) -> Result<bool, CaptureError> {
        if row != self.current {
            return Err(CaptureError::NoPendingRow);
        }
        if value.raw_payload.is_some() {
            return Err(CaptureError::RawPayloadUnsupported);
        }
        let mut values = vec![];
        for m in value.modes {
            if m.spectrum.is_none()
                && m.color
                    .as_ref()
                    .is_none_or(|c| c.illuminant != "D50" || c.observer != "2")
            {
                return Err(CaptureError::NonSpectralUnsupported);
            }
            let mode = mode_name(m.condition).to_owned();
            if values.iter().any(|v: &c::ModeValue| v.scan_mode == mode) {
                return Err(CaptureError::ModesDiffer);
            }
            values.push(c::ModeValue {
                scan_mode: mode,
                spectrum: m.spectrum.map(|s| c::Spectrum {
                    start_nm: s.start_nm(),
                    end_nm: s.start_nm() + s.step_nm() * (s.reflectances().len() - 1) as f64,
                    step_nm: s.step_nm(),
                    values: s.reflectances().to_vec(),
                }),
                xyz: m.color.as_ref().map(|v| v.xyz),
                illuminant: m.color.as_ref().map(|v| v.illuminant.clone()),
                observer: m.color.map(|v| v.observer),
            });
        }
        values.sort_by(|a, b| a.scan_mode.cmp(&b.scan_mode));
        if values.is_empty()
            || !values.iter().any(|v| v.scan_mode == self.session.scan_mode)
            || self.samples.first().is_some_and(|s| {
                s.values
                    .iter()
                    .map(|v| &v.scan_mode)
                    .ne(values.iter().map(|v| &v.scan_mode))
            })
        {
            return Err(CaptureError::ModesDiffer);
        }
        self.samples.push(c::Sample {
            measured_at: at,
            values,
            raw_payload: None,
        });
        let full = self.accepted() == self.needed();
        self.state = if full { State::Saving } else { State::Waiting };
        Ok(full)
    }
    pub fn reading(&self, recorded_at: String) -> Result<c::Reading, CaptureError> {
        if self.accepted() != self.needed() {
            return Err(CaptureError::InvalidColor);
        }
        let mut values = vec![];
        let mut derived = vec![];
        let mut spread = None;
        let spectral = self
            .samples
            .iter()
            .flat_map(|s| &s.values)
            .all(|v| v.spectrum.is_some());
        let nonspectral = self
            .samples
            .iter()
            .flat_map(|s| &s.values)
            .all(|v| v.spectrum.is_none() && v.xyz.is_some());
        // The file has one averaging basis per reading, so mixed bases cannot be represented.
        if !spectral && !nonspectral {
            return Err(CaptureError::NonSpectralUnsupported);
        }
        for (i, first) in self.samples[0].values.iter().enumerate() {
            let (col, mode_value, mode_spread) = if spectral {
                let s = first.spectrum.as_ref().unwrap();
                let spectra = self
                    .samples
                    .iter()
                    .map(|v| v.values[i].spectrum.as_ref().unwrap())
                    .collect::<Vec<_>>();
                if spectra.iter().any(|v| {
                    v.start_nm != s.start_nm || v.step_nm != s.step_nm || v.end_nm != s.end_nm
                }) {
                    return Err(CaptureError::InvalidColor);
                }
                let slices = spectra
                    .iter()
                    .map(|v| v.values.as_slice())
                    .collect::<Vec<_>>();
                let mean = spectro_color::mean_spectra(s.start_nm, s.step_nm, &slices)
                    .map_err(|_| CaptureError::InvalidColor)?;
                (
                    mean.color,
                    c::ModeValue {
                        scan_mode: first.scan_mode.clone(),
                        spectrum: Some(c::Spectrum {
                            values: mean.values,
                            ..s.clone()
                        }),
                        xyz: None,
                        illuminant: None,
                        observer: None,
                    },
                    mean.spread,
                )
            } else {
                let mut xyz = [0.; 3];
                for sample in &self.samples {
                    let v = &sample.values[i];
                    if v.illuminant.as_deref() != Some("D50") || v.observer.as_deref() != Some("2")
                    {
                        return Err(CaptureError::NonSpectralUnsupported);
                    }
                    for (a, b) in xyz.iter_mut().zip(v.xyz.unwrap()) {
                        *a += b / self.samples.len() as f64;
                    }
                }
                let color =
                    spectro_color::derive_xyz(xyz).map_err(|_| CaptureError::InvalidColor)?;
                let mut spread: f64 = 0.;
                for sample in &self.samples {
                    let sample_color = spectro_color::derive_xyz(sample.values[i].xyz.unwrap())
                        .map_err(|_| CaptureError::InvalidColor)?;
                    spread = spread.max(
                        spectro_color::delta_e_2000(sample_color.lab, color.lab)
                            .map_err(|_| CaptureError::InvalidColor)?,
                    );
                }
                (
                    color,
                    c::ModeValue {
                        scan_mode: first.scan_mode.clone(),
                        spectrum: None,
                        xyz: Some(xyz),
                        illuminant: Some("D50".into()),
                        observer: Some("2".into()),
                    },
                    spread,
                )
            };
            if first.scan_mode == self.session.scan_mode && self.samples.len() > 1 {
                spread = Some(c::Spread {
                    value: mode_spread,
                    statistic: "max_delta_e_2000_from_mean".into(),
                    scan_mode: first.scan_mode.clone(),
                    illuminant: "D50".into(),
                    observer: "2".into(),
                    agreement: "recorded_only".into(),
                });
            }
            values.push(mode_value);
            derived.push(c::DerivedSet {
                scan_mode: first.scan_mode.clone(),
                illuminant: Some("D50".into()),
                observer: Some("2".into()),
                version: i64::from(spectro_color::DERIVATION_VERSION),
                absent_reason: None,
                color: Some(c::DerivedColor {
                    xyz: col.xyz,
                    lab: col.lab,
                    lch: col.lch,
                    luv: col.luv,
                    srgb: col.srgb,
                    hsl: col.hsl,
                    gamut_clipped: col.gamut_clipped,
                }),
            });
        }
        Ok(c::Reading {
            item_id: self.current,
            session_id: Some(self.session.id),
            measured_at: self.samples.last().unwrap().measured_at.clone(),
            recorded_at,
            device: self.session.device.clone(),
            averaging_basis: Some(if spectral { "spectra" } else { "colors" }.into()),
            averaging_version: Some(1),
            spread,
            values,
            samples: self.samples.clone(),
            derived,
        })
    }
    /// The save may finish after a halt: the row is captured either way, and a halt stays.
    pub fn saved(
        &mut self,
        remembered: Option<i64>,
        now: Duration,
    ) -> Result<Option<i64>, CaptureError> {
        self.samples.clear();
        self.collection
            .items
            .iter_mut()
            .find(|v| v.id == self.current)
            .unwrap()
            .state = c::ItemState::Captured;
        let next = c::next_pending(&self.collection.items, Some(self.current));
        if next != remembered {
            return Err(CaptureError::QueueChanged);
        }
        self.collection.remembered_item_id = remembered;
        if let Some(row) = next {
            self.current = row;
            if self.state != State::Halted {
                self.state = State::Waiting;
            }
        } else {
            if let Some(s) = self.since.take() {
                self.elapsed += now.saturating_sub(s);
            }
            self.state = State::Complete;
        }
        Ok(next)
    }
}
