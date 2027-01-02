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
    Review,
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
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Place {
    Queue,
    Review,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum QueueMove {
    Nothing,
    Saved(i64),
    Skipped(i64),
    SetAside(i64),
}
pub struct Capture {
    pub collection: c::Collection,
    pub session: c::Session,
    pub current: Option<i64>,
    pub place: Place,
    pub paused: bool,
    pub last_move: QueueMove,
    pub(crate) state: State,
    pub guard_count: i64,
    samples: Vec<Option<c::Sample>>,
    elapsed: Duration,
    since: Option<Duration>,
}
impl Capture {
    pub fn new(
        collection: c::Collection,
        session: c::Session,
        now: Duration,
    ) -> Result<Self, CaptureError> {
        let (current, place) =
            match c::opening_target(&collection.items, collection.remembered_item_id) {
                c::QueueTarget::Row(row) => (Some(row), Place::Queue),
                c::QueueTarget::SetAside => (None, Place::Review),
                _ => return Err(CaptureError::NoPendingRow),
            };
        let (current, place) = if place == Place::Review && collection.remembered_in_review {
            (
                collection.remembered_item_id.filter(|id| {
                    collection
                        .items
                        .iter()
                        .any(|i| i.id == *id && i.state == c::ItemState::SetAside)
                }),
                Place::Review,
            )
        } else {
            (current, place)
        };
        let elapsed = u64::try_from(session.elapsed_ms).unwrap_or(0);
        Ok(Self {
            collection,
            current,
            place,
            paused: false,
            last_move: QueueMove::Nothing,
            state: State::Waiting,
            guard_count: 0,
            samples: vec![None; usize::from(session.samples_per_row)],
            session,
            elapsed: Duration::from_millis(elapsed),
            since: current.is_some().then_some(now),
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
        self.samples.fill(None);
        self.state = State::Halted;
    }
    pub fn discard(&mut self) {
        self.samples.fill(None);
        if self.state != State::Halted && self.state != State::Complete {
            self.state = State::Waiting;
        }
    }
    pub fn accepted(&self) -> u8 {
        self.samples.iter().flatten().count() as u8
    }
    pub fn needed(&self) -> u8 {
        self.session.samples_per_row
    }
    pub fn sample(
        &mut self,
        row: i64,
        value: d::Measurement,
        at: String,
    ) -> Result<(u8, RowColor), CaptureError> {
        if Some(row) != self.current {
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
            || self.samples.iter().flatten().next().is_some_and(|s| {
                s.values
                    .iter()
                    .map(|v| &v.scan_mode)
                    .ne(values.iter().map(|v| &v.scan_mode))
            })
        {
            return Err(CaptureError::ModesDiffer);
        }
        let value = values
            .iter()
            .find(|v| v.scan_mode == self.session.scan_mode)
            .unwrap();
        let color = if let Some(spectrum) = &value.spectrum {
            spectro_color::mean_spectra(spectrum.start_nm, spectrum.step_nm, &[&spectrum.values])
                .map_err(|_| CaptureError::InvalidColor)?
                .color
        } else {
            spectro_color::derive_xyz(value.xyz.ok_or(CaptureError::InvalidColor)?)
                .map_err(|_| CaptureError::InvalidColor)?
        };
        let color = RowColor {
            l: color.lab[0],
            a: color.lab[1],
            b: color.lab[2],
            c: color.lch[1],
            h: color.lch[2],
            xyz: color.xyz,
            outside_srgb: color.gamut_clipped,
        };
        let index = self
            .samples
            .iter()
            .position(Option::is_none)
            .ok_or(CaptureError::InvalidColor)?;
        self.samples[index] = Some(c::Sample {
            measured_at: at,
            values,
            raw_payload: None,
        });
        self.state = if self.accepted() == self.needed() {
            State::Review
        } else {
            State::Waiting
        };
        Ok((index as u8 + 1, color))
    }
    pub fn retake(&mut self, index: u8) -> bool {
        if !matches!(self.state, State::Waiting | State::Review) {
            return false;
        }
        let Some(place) = index
            .checked_sub(1)
            .and_then(|i| self.samples.get_mut(usize::from(i)))
        else {
            return false;
        };
        if place.take().is_none() {
            return false;
        }
        self.state = State::Waiting;
        true
    }
    pub fn reading(&self, recorded_at: String) -> Result<c::Reading, CaptureError> {
        if self.accepted() != self.needed() {
            return Err(CaptureError::InvalidColor);
        }
        let samples = self.samples.iter().flatten().cloned().collect::<Vec<_>>();
        let mut values = vec![];
        let mut derived = vec![];
        let mut spread = None;
        let spectral = samples
            .iter()
            .flat_map(|s| &s.values)
            .all(|v| v.spectrum.is_some());
        let nonspectral = samples
            .iter()
            .flat_map(|s| &s.values)
            .all(|v| v.spectrum.is_none() && v.xyz.is_some());
        // The file has one averaging basis per reading, so mixed bases cannot be represented.
        if !spectral && !nonspectral {
            return Err(CaptureError::NonSpectralUnsupported);
        }
        for (i, first) in samples[0].values.iter().enumerate() {
            let (col, mode_value, mode_spread) = if spectral {
                let s = first.spectrum.as_ref().unwrap();
                let spectra = samples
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
                for sample in &samples {
                    let v = &sample.values[i];
                    if v.illuminant.as_deref() != Some("D50") || v.observer.as_deref() != Some("2")
                    {
                        return Err(CaptureError::NonSpectralUnsupported);
                    }
                    for (a, b) in xyz.iter_mut().zip(v.xyz.unwrap()) {
                        *a += b / samples.len() as f64;
                    }
                }
                let color =
                    spectro_color::derive_xyz(xyz).map_err(|_| CaptureError::InvalidColor)?;
                let mut spread: f64 = 0.;
                for sample in &samples {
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
            if first.scan_mode == self.session.scan_mode && samples.len() > 1 {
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
            item_id: self.current.ok_or(CaptureError::NoPendingRow)?,
            session_id: Some(self.session.id),
            measured_at: samples
                .iter()
                .map(|s| &s.measured_at)
                .max()
                .unwrap()
                .clone(),
            recorded_at,
            device: self.session.device.clone(),
            averaging_basis: Some(if spectral { "spectra" } else { "colors" }.into()),
            averaging_version: Some(1),
            spread,
            values,
            samples,
            derived,
        })
    }
    pub fn samples(&self) -> Vec<c::Sample> {
        self.samples.iter().flatten().cloned().collect()
    }
    pub fn pause(&mut self, now: Duration) {
        self.stop_clock(now);
        self.discard();
        self.paused = true;
    }
    pub fn resume(&mut self, now: Duration) {
        self.paused = false;
        self.since = self.current.is_some().then_some(now);
    }
    fn stop_clock(&mut self, now: Duration) {
        if let Some(since) = self.since.take() {
            self.elapsed += now.saturating_sub(since);
        }
    }
    /// A committed write can arrive after a device halt; keep the halt in that case.
    pub fn saved(
        &mut self,
        remembered: Option<i64>,
        complete: bool,
        now: Duration,
    ) -> Result<Option<i64>, CaptureError> {
        let row = self.current.ok_or(CaptureError::NoPendingRow)?;
        self.samples.fill(None);
        self.collection
            .items
            .iter_mut()
            .find(|v| v.id == row)
            .unwrap()
            .state = c::ItemState::Captured;
        let next = if self.place == Place::Review {
            None
        } else {
            c::next_pending(&self.collection.items, Some(row))
        };
        if self.place == Place::Queue && next != remembered {
            return Err(CaptureError::QueueChanged);
        }
        self.last_move = QueueMove::Saved(row);
        self.progress(next, complete, now);
        self.collection.remembered_item_id = remembered;
        Ok(next)
    }
    pub fn progress(&mut self, current: Option<i64>, complete: bool, now: Duration) {
        self.samples.fill(None);
        self.current = current;
        self.collection.remembered_item_id = current;
        if complete {
            self.stop_clock(now);
            self.state = State::Complete;
        } else {
            if current.is_none() {
                self.place = Place::Review;
                self.stop_clock(now);
            } else if !self.paused && self.state != State::Halted && self.since.is_none() {
                self.since = Some(now);
            }
            if self.state != State::Halted {
                self.state = State::Waiting;
            }
        }
    }
}
