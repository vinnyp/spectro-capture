"""Run with colour-science==0.4.4, numpy==1.26.4 (Python 3.9).

Reads only public CIE tables and emits synthetic fixtures beside this script.
"""
from pathlib import Path
import csv
import colour
import numpy as np
from colour.colorimetry import (
    tristimulus_weighting_factors_ASTME2022,
    adjust_tristimulus_weighting_factors_ASTME308,
)

assert colour.__version__ == '0.4.4'
root = Path(__file__).resolve().parents[2]
out = Path(__file__).resolve().parent
cmf = np.loadtxt(root / 'data/CIE_xyz_1931_2deg.csv', delimiter=',')
spd = np.loadtxt(root / 'data/CIE_std_illum_D50.csv', delimiter=',')
cmfs = colour.MultiSpectralDistributions(dict(zip(cmf[:, 0], cmf[:, 1:])))
illuminant = colour.SpectralDistribution(dict(spd)).align(colour.SpectralShape(360, 830, 1))
full = tristimulus_weighting_factors_ASTME2022(cmfs, illuminant, colour.SpectralShape(360, 830, 10))
w = adjust_tristimulus_weighting_factors_ASTME308(full, colour.SpectralShape(360, 830, 10), colour.SpectralShape(400, 700, 10))
with (out / 'weights.csv').open('w') as f:
    csv.writer(f).writerows([[format(float(x), '.17g') for x in row] for row in w])
white = w.sum(axis=0)
white_xy = colour.XYZ_to_xy(white)
space = colour.RGB_COLOURSPACES['sRGB'].copy()
space.use_derived_transformation_matrices(True)
t = np.linspace(0, 1, 31)
spectra = [np.zeros(31), np.ones(31), np.full(31, .18), t, 1-t,
           (np.arange(31) % 2).astype(float), .5+.45*np.sin(t*2*np.pi),
           np.exp(-((t-.2)/.1)**2), np.exp(-((t-.5)/.08)**2),
           np.exp(-((t-.8)/.12)**2), .1+1.2*t, -.2+.3*t,
           np.where(t < .5, .05, .95), .2+.6*t**3]
with (out / 'colors.csv').open('w') as f:
    writer = csv.writer(f)
    for r in spectra:
        xyz = r @ w
        lab = colour.XYZ_to_Lab(xyz/100, white_xy)
        luv = colour.XYZ_to_Luv(xyz/100, white_xy)
        lch = colour.Lab_to_LCHab(lab)
        linear = colour.XYZ_to_RGB(xyz/100, space, illuminant=white_xy, chromatic_adaptation_transform='Bradford', apply_cctf_encoding=False)
        # Odd-symmetric extension required by the product, including negatives.
        rgb = np.sign(linear)*colour.models.eotf_inverse_sRGB(np.abs(linear))
        hsl = colour.RGB_to_HSL(np.clip(rgb, 0, 1))
        hsl[0] *= 360
        # HSL is singular at white: roundoff in independent matrix products
        # produces saturation 1 from a ~1e-16 numerator/denominator. For a
        # constant reflector use its analytic achromatic RGB instead.
        if np.all(r == r[0]):
            gray = np.clip(np.sign(r[0])*colour.models.eotf_inverse_sRGB(abs(r[0])), 0, 1)
            hsl = np.array([0., 0., gray])
        writer.writerow([format(float(x), '.17g') for x in [*r, *xyz, *lab, *lch, *luv, *rgb, *hsl]])
print('colour', colour.__version__, 'numpy', np.__version__, 'white', white)
# Points 1e-12 inside/outside each of six faces, independently adapted back
# into the source D50 XYZ. No rounded published sRGB matrix is used.
with (out / 'faces.csv').open('w') as f:
    writer = csv.writer(f)
    for name in ['sRGB', 'Display P3']:
        target = colour.RGB_COLOURSPACES[name].copy()
        target.use_derived_transformation_matrices(True)
        for channel in range(3):
            for face in [0., 1.]:
                for outside in [False, True]:
                    rgb = np.full(3, .5)
                    rgb[channel] = face + (1 if face == 0 else -1)*(1e-12 if not outside else -1e-12)
                    xyz = 100*colour.RGB_to_XYZ(rgb, target, illuminant=white_xy, chromatic_adaptation_transform='Bradford', apply_cctf_decoding=False)
                    writer.writerow([name, int(outside), *[format(float(x), '.17g') for x in [*xyz, *rgb]]])
