//! Pure D50 / CIE 1931 2° colorimetry. XYZ uses the Y=100 scale.
//!
//! Reflectance is a fraction, including negative and greater-than-one values.
//! No device types, I/O, runtime dependencies, or display state enter this crate.
#![forbid(unsafe_code)]

use std::sync::OnceLock;

pub const DERIVATION_VERSION: u32 = 1;
pub const ILLUMINANT: &str = "D50";
pub const OBSERVER: &str = "2";
type Matrix = [[f64; 3]; 3];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ColorError {
    UnsupportedGrid,
    NonFiniteInput,
    InvalidSampleCount,
    UnequalGrids,
    InvalidRgbSpace,
    ArithmeticOverflow,
}
impl std::fmt::Display for ColorError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::UnsupportedGrid => {
                "expected at least four bands on a 10 nm whole-tens grid within 360–830 nm"
            }
            Self::NonFiniteInput => "color input is not finite",
            Self::InvalidSampleCount => "expected one to five samples",
            Self::UnequalGrids => "sample grids differ",
            Self::InvalidRgbSpace => {
                "RGB primaries or white do not define an invertible physical space"
            }
            Self::ArithmeticOverflow => "color calculation exceeds finite arithmetic",
        })
    }
}
impl std::error::Error for ColorError {}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Color {
    pub xyz: [f64; 3],
    pub lab: [f64; 3],
    /// Lightness, chroma, hue in degrees.
    pub lch: [f64; 3],
    pub luv: [f64; 3],
    /// Odd-symmetric transfer encoding; deliberately NOT clamped.
    pub srgb: [f64; 3],
    /// Hue in degrees, saturation, lightness, from clipped sRGB.
    pub hsl: [f64; 3],
    pub gamut_clipped: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct MeanSpectrum {
    pub values: Vec<f64>,
    pub color: Color,
    /// Largest CIEDE2000 distance of a sample from the mean color.
    pub spread: f64,
}

struct Tables {
    weights: Vec<[f64; 3]>,
    white: [f64; 3],
    srgb: Matrix,
}
static TABLES: OnceLock<Tables> = OnceLock::new();

fn tables() -> &'static Tables {
    TABLES.get_or_init(|| {
        let cmf: Vec<[f64; 4]> = include_str!("../data/CIE_xyz_1931_2deg.csv")
            .lines()
            .map(|line| {
                let v: Vec<f64> = line
                    .split(',')
                    .map(|x| x.parse().expect("embedded CIE number"))
                    .collect();
                [v[0], v[1], v[2], v[3]]
            })
            .collect();
        let illuminant: Vec<f64> = include_str!("../data/CIE_std_illum_D50.csv")
            .lines()
            .filter_map(|line| {
                let (w, s) = line.split_once(',').expect("embedded CIE row");
                let w: usize = w.parse().expect("embedded wavelength");
                (360..=830)
                    .contains(&w)
                    .then(|| s.parse().expect("embedded illuminant"))
            })
            .collect();
        assert_eq!(cmf.len(), 471);
        assert_eq!(illuminant.len(), 471);
        let mut weights = vec![[0.; 3]; 48];
        let mut total = [0.; 3];
        // Distribute every 1 nm S*CMF contribution through the Lagrange
        // basis on the full 360–830 grid. Boundary intervals are quadratic;
        // every inner interval uses four neighboring bands (ASTM E2022).
        for (nm, (cmf, s)) in cmf.iter().zip(illuminant).enumerate() {
            let p = [s * cmf[1], s * cmf[2], s * cmf[3]];
            for j in 0..3 {
                total[j] += p[j];
            }
            if nm % 10 == 0 {
                for (j, value) in p.iter().enumerate() {
                    weights[nm / 10][j] += value;
                }
                continue;
            }
            let interval = nm / 10;
            let (first, count) = if interval == 0 {
                (0, 3)
            } else if interval == 46 {
                (45, 3)
            } else {
                (interval - 1, 4)
            };
            let x = nm as f64 / 10.;
            for (band, weight) in weights.iter_mut().enumerate().skip(first).take(count) {
                let mut basis = 1.;
                for other in first..first + count {
                    if other != band {
                        basis *= (x - other as f64) / (band as f64 - other as f64);
                    }
                }
                for (j, value) in p.iter().enumerate() {
                    weight[j] += basis * value;
                }
            }
        }
        let white = [100. * total[0] / total[1], 100., 100. * total[2] / total[1]];
        for w in &mut weights {
            for x in w {
                *x *= 100. / total[1];
            }
        }
        close_sum(&mut weights, white);
        let srgb = combined_matrix(white, RgbSpace::SRGB).expect("sRGB is invertible");
        Tables {
            weights,
            white,
            srgb,
        }
    })
}

// Define the last coefficient from the others to normalize to the shared
// white. Baseline-centered integration also preserves constant spectra exactly
// when a heavily folded last band makes the final addition round by one ulp.
fn close_sum(weights: &mut [[f64; 3]], white: [f64; 3]) {
    let last = weights.len() - 1;
    for j in 0..3 {
        let prefix: f64 = weights[..last].iter().map(|w| w[j]).sum();
        weights[last][j] = white[j] - prefix;
    }
}

fn grid(start: f64, step: f64, count: usize) -> Result<usize, ColorError> {
    finite(&[start, step])?;
    if !(4..=48).contains(&count)
        || step != 10.
        || start % 10. != 0.
        || start < 360.
        || start + 10. * (count - 1) as f64 > 830.
    {
        return Err(ColorError::UnsupportedGrid);
    }
    Ok(((start - 360.) / 10.) as usize)
}

/// ASTM E2022 weights with ASTM E308 end-band folding, XYZ Y=100 scale.
/// Any 10 nm whole-tens grid inside 360–830 nm with >=4 bands is accepted.
pub fn spectral_weights(start: f64, step: f64, count: usize) -> Result<Vec<[f64; 3]>, ColorError> {
    let first = grid(start, step, count)?;
    let table = tables();
    let mut result = table.weights[first..first + count].to_vec();
    for w in &table.weights[..first] {
        for (j, v) in w.iter().enumerate() {
            result[0][j] += v;
        }
    }
    for w in &table.weights[first + count..] {
        for (j, v) in w.iter().enumerate() {
            result[count - 1][j] += v;
        }
    }
    close_sum(&mut result, table.white);
    Ok(result)
}

pub fn reference_white() -> [f64; 3] {
    tables().white
}

pub fn derive_spectrum(start: f64, step: f64, values: &[f64]) -> Result<Color, ColorError> {
    finite(values)?;
    let weights = spectral_weights(start, step, values.len())?;
    // Integrate deviations from the first band. This is the same normalized
    // weighted sum, but a constant reflector has exactly zero deviations,
    // preserving the shared white even on heavily folded, shortened grids.
    let baseline = values[0];
    let mut deviation = [0.; 3];
    for (r, w) in values.iter().zip(weights) {
        for j in 0..3 {
            deviation[j] += (r - baseline) * w[j];
        }
    }
    let xyz = std::array::from_fn(|j| baseline * tables().white[j] + deviation[j]);
    calculated(&xyz)?;
    derive_xyz(xyz)
}

/// Derive an instrument's already-D50/2° XYZ (Y=100), without inventing a spectrum.
pub fn derive_xyz(xyz: [f64; 3]) -> Result<Color, ColorError> {
    finite(&xyz)?;
    let table = tables();
    let ratios = std::array::from_fn(|j| xyz[j] / table.white[j]);
    let f = ratios.map(lab_f);
    let lab = [
        116. * f[1] - 16.,
        500. * (f[0] - f[1]),
        200. * (f[1] - f[2]),
    ];
    let chroma = lab[1].hypot(lab[2]);
    let lch = [
        lab[0],
        chroma,
        if chroma == 0. {
            0.
        } else {
            hue(lab[1], lab[2])
        },
    ];
    let denom = xyz[0] + 15. * xyz[1] + 3. * xyz[2];
    let wd = table.white[0] + 15. * table.white[1] + 3. * table.white[2];
    // CIE's zero-denominator convention makes black well defined.
    let uv = if denom == 0. {
        [0., 0.]
    } else {
        [4. * xyz[0] / denom, 9. * xyz[1] / denom]
    };
    let luv = [
        lab[0],
        13. * lab[0] * (uv[0] - 4. * table.white[0] / wd),
        13. * lab[0] * (uv[1] - 9. * table.white[1] / wd),
    ];
    let linear = multiply(table.srgb, ratios);
    let gamut_clipped = outside(linear);
    let srgb = linear.map(encode);
    let hsl = rgb_to_hsl(srgb.map(|v| v.clamp(0., 1.)));
    for v in [xyz, lab, lch, luv, srgb, hsl] {
        calculated(&v)?;
    }
    Ok(Color {
        xyz,
        lab,
        lch,
        luv,
        srgb,
        hsl,
        gamut_clipped,
    })
}

fn lab_f(t: f64) -> f64 {
    if t > (6_f64 / 29.).powi(3) {
        t.cbrt()
    } else {
        t / (3. * (6_f64 / 29.).powi(2)) + 4. / 29.
    }
}
fn degrees(h: f64) -> f64 {
    let h = h.rem_euclid(360.);
    if h == 360. || h == 0. { 0. } else { h }
}
fn hue(a: f64, b: f64) -> f64 {
    degrees(b.atan2(a).to_degrees())
}
fn encode(x: f64) -> f64 {
    let a = x.abs();
    x.signum()
        * if a <= 0.0031308 {
            12.92 * a
        } else {
            1.055 * (a.powf(1. / 2.4) - 1.) + 1.
        }
}
fn rgb_to_hsl(rgb: [f64; 3]) -> [f64; 3] {
    let [r, g, b] = rgb;
    let max = r.max(g).max(b);
    let min = r.min(g).min(b);
    let d = max - min;
    let l = (max + min) / 2.;
    if d == 0. {
        return [0., 0., l];
    }
    let s = d / if l <= 0.5 {
        max + min
    } else {
        (1. - max) + (1. - min)
    };
    let h = if max == r {
        (g - b) / d
    } else if max == g {
        (b - r) / d + 2.
    } else {
        (r - g) / d + 4.
    };
    [degrees(60. * h), s, l]
}
fn finite(v: &[f64]) -> Result<(), ColorError> {
    if v.iter().all(|x| x.is_finite()) {
        Ok(())
    } else {
        Err(ColorError::NonFiniteInput)
    }
}
fn calculated(v: &[f64]) -> Result<(), ColorError> {
    finite(v).map_err(|_| ColorError::ArithmeticOverflow)
}
fn outside(rgb: [f64; 3]) -> bool {
    rgb.iter().any(|x| *x < 0. || *x > 1.)
}
fn multiply(m: Matrix, v: [f64; 3]) -> [f64; 3] {
    m.map(|r| (r[0] * v[0] + r[1] * v[1]) + r[2] * v[2])
}
fn product(a: Matrix, b: Matrix) -> Matrix {
    std::array::from_fn(|i| std::array::from_fn(|j| (0..3).map(|k| a[i][k] * b[k][j]).sum()))
}
fn inverse(m: Matrix) -> Result<Matrix, ColorError> {
    let mut co = [[0.; 3]; 3];
    for i in 0..3 {
        for j in 0..3 {
            co[j][i] = m[(i + 1) % 3][(j + 1) % 3] * m[(i + 2) % 3][(j + 2) % 3]
                - m[(i + 1) % 3][(j + 2) % 3] * m[(i + 2) % 3][(j + 1) % 3];
        }
    }
    let det = (0..3).map(|j| m[0][j] * co[j][0]).sum::<f64>();
    if det == 0. || !det.is_finite() {
        return Err(ColorError::InvalidRgbSpace);
    }
    let result = co.map(|r| r.map(|v| v / det));
    if result.iter().flatten().any(|x| !x.is_finite()) {
        return Err(ColorError::InvalidRgbSpace);
    }
    Ok(result)
}

/// Chromaticities of an additive RGB space. No transfer function is needed
/// for a gamut test; the zero-tolerance test is in linear light.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RgbSpace {
    pub primaries: [[f64; 2]; 3],
    pub white: [f64; 2],
}
impl RgbSpace {
    pub const SRGB: Self = Self {
        primaries: [[0.64, 0.33], [0.30, 0.60], [0.15, 0.06]],
        white: [0.3127, 0.3290],
    };
}
fn xy_xyz([x, y]: [f64; 2]) -> Result<[f64; 3], ColorError> {
    finite(&[x, y])?;
    if x < 0. || y <= 0. || x + y > 1. {
        return Err(ColorError::InvalidRgbSpace);
    }
    Ok([x / y, 1., (1. - x - y) / y])
}
fn combined_matrix(source_white: [f64; 3], space: RgbSpace) -> Result<Matrix, ColorError> {
    let primaries = space.primaries.map(xy_xyz);
    let p = [primaries[0]?, primaries[1]?, primaries[2]?];
    let p: Matrix = std::array::from_fn(|i| std::array::from_fn(|j| p[j][i]));
    let dest = xy_xyz(space.white)?;
    let scales = multiply(inverse(p)?, dest);
    if scales.iter().any(|s| *s <= 0.) {
        return Err(ColorError::InvalidRgbSpace);
    }
    let rgb_xyz: Matrix = std::array::from_fn(|i| std::array::from_fn(|j| p[i][j] * scales[j]));
    let b = [
        [0.8951, 0.2664, -0.1614],
        [-0.7502, 1.7135, 0.0367],
        [0.0389, -0.0685, 1.0296],
    ];
    let source = source_white.map(|v| v / 100.);
    let sc = multiply(b, source);
    let dc = multiply(b, dest);
    let scaled_b: Matrix = std::array::from_fn(|i| b[i].map(|v| v * dc[i] / sc[i]));
    let adaptation = product(inverse(b)?, scaled_b);
    let mut combined = product(inverse(rgb_xyz)?, adaptation);
    for row in &mut combined {
        for j in 0..3 {
            row[j] *= source[j];
        }
        row[2] = 1. - (row[0] + row[1]);
    }
    if combined.iter().flatten().any(|v| !v.is_finite()) {
        return Err(ColorError::InvalidRgbSpace);
    }
    Ok(combined)
}

/// D50/2° XYZ to the chosen space's linear RGB after Bradford adaptation.
pub fn linear_rgb(xyz: [f64; 3], space: RgbSpace) -> Result<[f64; 3], ColorError> {
    finite(&xyz)?;
    let white = reference_white();
    let result = multiply(
        combined_matrix(white, space)?,
        std::array::from_fn(|j| xyz[j] / white[j]),
    );
    calculated(&result)?;
    Ok(result)
}
pub fn gamut_clipped(xyz: [f64; 3], space: RgbSpace) -> Result<bool, ColorError> {
    Ok(outside(linear_rgb(xyz, space)?))
}

pub fn mean_spectra(start: f64, step: f64, samples: &[&[f64]]) -> Result<MeanSpectrum, ColorError> {
    if !(1..=5).contains(&samples.len()) {
        return Err(ColorError::InvalidSampleCount);
    }
    let count = samples[0].len();
    grid(start, step, count)?;
    if samples.iter().any(|s| s.len() != count) {
        return Err(ColorError::UnequalGrids);
    }
    for s in samples {
        finite(s)?;
    }
    let mut values = samples[0].to_vec();
    for (i, sample) in samples.iter().enumerate().skip(1) {
        for (m, x) in values.iter_mut().zip(*sample) {
            *m += (x - *m) / (i + 1) as f64;
        }
    }
    calculated(&values)?;
    let color = derive_spectrum(start, step, &values)?;
    let mut spread: f64 = 0.;
    for s in samples {
        spread = spread.max(delta_e_2000(
            derive_spectrum(start, step, s)?.lab,
            color.lab,
        )?);
    }
    Ok(MeanSpectrum {
        values,
        color,
        spread,
    })
}

/// CIEDE2000 with unit parametric factors (Sharma, Wu and Dalal, 2005).
pub fn delta_e_2000(first: [f64; 3], second: [f64; 3]) -> Result<f64, ColorError> {
    finite(&first)?;
    finite(&second)?;
    let [l1, a1, b1] = first;
    let [l2, a2, b2] = second;
    let c1 = a1.hypot(b1);
    let c2 = a2.hypot(b2);
    let cbar = c1 / 2. + c2 / 2.;
    let seventh_ratio = |c: f64| {
        if c <= 25. {
            let r = (c / 25.).powi(7);
            r / (r + 1.)
        } else {
            1. / (1. + (25. / c).powi(7))
        }
    };
    let g = 0.5 * (1. - seventh_ratio(cbar).sqrt());
    let ap1 = (1. + g) * a1;
    let ap2 = (1. + g) * a2;
    let cp1 = ap1.hypot(b1);
    let cp2 = ap2.hypot(b2);
    let h1 = if cp1 == 0. { 0. } else { hue(ap1, b1) };
    let h2 = if cp2 == 0. { 0. } else { hue(ap2, b2) };
    let dl = l2 - l1;
    let dc = cp2 - cp1;
    let zero = cp1 == 0. || cp2 == 0.;
    let mut dh = h2 - h1;
    if zero {
        dh = 0.;
    } else if dh > 180. {
        dh -= 360.;
    } else if dh < -180. {
        dh += 360.;
    }
    let dh = 2. * cp1.sqrt() * cp2.sqrt() * (dh / 2.).to_radians().sin();
    let lp = l1 / 2. + l2 / 2.;
    let cp = cp1 / 2. + cp2 / 2.;
    let hp = if zero {
        h1 + h2
    } else if (h1 - h2).abs() <= 180. {
        (h1 + h2) / 2.
    } else if h1 + h2 < 360. {
        (h1 + h2 + 360.) / 2.
    } else {
        (h1 + h2 - 360.) / 2.
    };
    let cos = |v: f64| v.to_radians().cos();
    let t = 1. - 0.17 * cos(hp - 30.) + 0.24 * cos(2. * hp) + 0.32 * cos(3. * hp + 6.)
        - 0.20 * cos(4. * hp - 63.);
    let sl = 1. + 0.015 * (lp - 50.).powi(2) / (20. + (lp - 50.).powi(2)).sqrt();
    let sc = 1. + 0.045 * cp;
    let sh = 1. + 0.015 * cp * t;
    let theta = 30. * (-((hp - 275.) / 25.).powi(2)).exp();
    let rt = -2. * seventh_ratio(cp).sqrt() * (2. * theta).to_radians().sin();
    let (l, c, h) = (dl / sl, dc / sc, dh / sh);
    let result = (l * l + c * c + h * h + rt * c * h).max(0.).sqrt();
    // Check intermediates as well: f64::max must not conceal a NaN.
    calculated(&[sl, sc, sh, rt, l, c, h, result])?;
    Ok(result)
}
