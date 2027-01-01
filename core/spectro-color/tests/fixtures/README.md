# Independent reference fixtures

`ciede2000testdata.txt` is the unmodified 34-pair supplementary dataset by
Gaurav Sharma, Wencheng Wu and Edul N. Dalal, fetched from the authors:
https://hajim.rochester.edu/ece/sites/gsharma/ciede2000/dataNprograms/ciede2000testdata.txt

Paper and implementation notes:
https://hajim.rochester.edu/ece/sites/gsharma/ciede2000/

The test allows 0.00005 absolute ΔE, the half-unit rounding bound of the
published four-decimal results. These numbers were downloaded, not transcribed
from memory.

## Spectral oracle

`generate.py` uses **colour-science 0.4.4**, **NumPy 1.26.4**, Python 3.9.
Install those versions in an external throwaway virtual environment and run
`python core/spectro-color/tests/fixtures/generate.py` from the repository root.
The generator reads the unmodified CIE tables in `../../data/`; their attribution
and CC BY-SA 4.0 licence apply to the tabulated source and derived weight fixture.
The production code never reads these fixtures.

- `weights.csv`: 31 XYZ rows, 400–700 nm every 10 nm; colour-science's
  `tristimulus_weighting_factors_ASTME2022` on 360–830 nm, followed by
  `adjust_tristimulus_weighting_factors_ASTME308` end-band folding.
- `colors.csv`: 14 synthetic spectra. Each row has 31 reflectances followed by
  XYZ, Lab, LCh, Luv, sRGB and HSL, three numbers each. XYZ uses Y=100, hue
  uses degrees. Includes black, white, gray, ramps, alternating bands, a sine,
  three narrow peaks, negative and greater-than-one reflectance, a step and
  a cubic. sRGB uses Bradford and the primaries-derived sRGB matrix rather
  than the rounded matrix shipped as the package's default.
- `faces.csv`: space name, expected clipped flag (0/1), D50 XYZ, target linear
  RGB. Points are 1e-12 inside/outside each of the six faces, in sRGB and
  Display P3. Inverse adaptation is done independently in colour-science.

All numbers are serialized with 17 significant digits. The absolute tolerances
are 2e-12 for weights and 2e-9 for colors: the two implementations distribute,
normalize and sum floating-point terms in different orders, and nonlinear
conversions, especially hue, amplify these last-bit differences. Face coordinates
are compared at 1e-14, well below their 1e-12 boundary offsets. Flag comparisons
are exact, with no tolerance. None of these tolerances enters production code.

Neutral hue is undefined in floating-point independent calculations; comparison
omits LCh/HSL hue when chroma/saturation is below 1e-10. Explicit production
assertions require hue zero for exact achromatic black/white. Independently
calculated HSL is singular at white (a roughly 1e-16 channel error can give
saturation 1); the generator uses the analytic neutral HSL for constant spectra.
This correction is explicit in the generator, rather than widening a tolerance.
