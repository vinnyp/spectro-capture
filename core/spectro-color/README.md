# spectro-color

Pure, safe Rust color math with no runtime or project dependencies and no I/O.
The only dependency is proptest for tests.

- `derive_spectrum(start_nm, step_nm, values)` accepts 4–48 finite reflectances
  on any 10 nm whole-tens grid inside 360–830 nm. Reflectances are fractions;
  negative and greater-than-one values remain unchanged.
- `derive_xyz(xyz)` accepts instrument-supplied XYZ already under D50 / 2°,
  on the Y=100 scale. It does not fabricate spectral data or change reference.
- Both return XYZ, Lab, LCh, Luv, unclamped odd-symmetry encoded sRGB, clipped
  HSL, and a fixed-reference sRGB gamut flag. Hue is in degrees [0, 360).
- `spectral_weights` exposes computed ASTM E2022/E308 weights; `reference_white`
  is their normalized shared white. The embedded 1 nm CIE tables initialize
  `OnceLock` once. No production weight table is checked in.
- `linear_rgb` and `gamut_clipped` take `RgbSpace` xy primaries and white,
  Bradford-adapt from the D50 white and use strict linear-channel bounds.
- `mean_spectra` accepts 1–5 equal-grid slices, uses the running mean, and returns
  the derived mean color and largest sample-to-mean CIEDE2000 distance.
- `delta_e_2000` uses unit parametric factors.

`DERIVATION_VERSION = 1`, `ILLUMINANT = "D50"`, `OBSERVER = "2"`.
Named errors distinguish invalid grids, non-finite inputs, sample counts,
unequal grids, invalid RGB spaces and finite-arithmetic overflow. Extreme finite
inputs can exceed f64's range and return `ArithmeticOverflow`, never NaN values.
Zero XYZ/Luv denominator uses u′=v′=0, making black well defined.

The RGB matrix operates on XYZ/white ratios and defines its third coefficient
from the other two so rows sum to one. Spectrum integration sums deviations
from the first reflectance, retaining exact constant spectra even on strongly
folded grids. Neither step adds a gamut tolerance. The sRGB transfer is written
to preserve one exactly; HSL uses a cancellation-resistant denominator near
white. A gamut flag always tests the unclamped linear channels, never encoded
or clipped channels.

See [data attribution](data/README.md) and [independent fixtures](tests/fixtures/README.md).
