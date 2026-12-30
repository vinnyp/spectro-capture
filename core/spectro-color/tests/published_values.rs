#![forbid(unsafe_code)]

use spectro_color::*;

fn close(a: f64, b: f64, tolerance: f64) {
    assert!(
        (a - b).abs() <= tolerance,
        "{a:.15} != {b:.15}, difference {}",
        (a - b).abs()
    );
}

#[test]
fn sharma_wu_dalal_all_34() {
    let rows: Vec<_> = include_str!("fixtures/ciede2000testdata.txt")
        .lines()
        .filter(|line| !line.trim().is_empty())
        .collect();
    assert_eq!(rows.len(), 34);
    for row in rows {
        let v: Vec<f64> = row.split_whitespace().map(|x| x.parse().unwrap()).collect();
        close(
            delta_e_2000([v[0], v[1], v[2]], [v[3], v[4], v[5]]).unwrap(),
            v[6],
            0.00005,
        );
    }
}

#[test]
fn independent_astm_weights_and_colors() {
    let weights = spectral_weights(400.0, 10.0, 31).unwrap();
    for (actual, row) in weights
        .iter()
        .zip(include_str!("fixtures/weights.csv").lines())
    {
        for (a, b) in actual
            .iter()
            .zip(row.split(',').map(|x| x.parse::<f64>().unwrap()))
        {
            close(*a, b, 2e-12);
        }
    }
    for (row_index, row) in include_str!("fixtures/colors.csv").lines().enumerate() {
        let v: Vec<f64> = row.split(',').map(|x| x.parse().unwrap()).collect();
        let c = derive_spectrum(400.0, 10.0, &v[..31]).unwrap();
        let actual: Vec<_> = [c.xyz, c.lab, c.lch, c.luv, c.srgb, c.hsl]
            .into_iter()
            .flatten()
            .collect();
        for (i, (a, b)) in actual.iter().zip(&v[31..]).enumerate() {
            // Achromatic hue is defined as zero; independent roundoff may
            // produce an arbitrary hue for mathematically neutral spectra.
            if (i == 8 && c.lch[1] < 1e-10) || (i == 15 && c.hsl[1] < 1e-10) {
                continue;
            }
            assert!(
                (a - b).abs() <= 2e-9,
                "row {row_index} component {i}: {a} != {b}"
            );
        }
    }
}

#[test]
fn white_black_and_neutrals() {
    let white = derive_spectrum(400., 10., &[1.; 31]).unwrap();
    assert_eq!(white.lab, [100., 0., 0.]);
    assert_eq!(white.hsl, [0., 0., 1.]);
    assert!(!white.gamut_clipped);
    assert_eq!(derive_spectrum(400., 10., &[0.; 31]).unwrap().lab, [0.; 3]);
    for i in 0..=100 {
        let c = derive_spectrum(400., 10., &[f64::from(i) / 100.; 31]).unwrap();
        assert!(!c.gamut_clipped, "gray {i}: {:?}", c.srgb);
    }
}

#[test]
fn identical_mean_and_spread() {
    let r: Vec<_> = (0..31).map(|i| f64::from(i) / 37.).collect();
    for n in 1..=5 {
        let samples = vec![r.as_slice(); n];
        let mean = mean_spectra(400., 10., &samples).unwrap();
        assert_eq!(mean.values, r);
        assert_eq!(mean.spread, 0.);
    }
}

#[test]
fn named_errors_and_extended_reflectance() {
    assert_eq!(
        derive_spectrum(400., 5., &[0.; 31]),
        Err(ColorError::UnsupportedGrid)
    );
    assert_eq!(
        derive_spectrum(405., 10., &[0.; 31]),
        Err(ColorError::UnsupportedGrid)
    );
    assert_eq!(
        derive_spectrum(350., 10., &[0.; 31]),
        Err(ColorError::UnsupportedGrid)
    );
    assert_eq!(
        derive_spectrum(400., 10., &[0.; 3]),
        Err(ColorError::UnsupportedGrid)
    );
    assert_eq!(
        derive_spectrum(400., 10., &[f64::NAN; 31]),
        Err(ColorError::NonFiniteInput)
    );
    assert_eq!(
        derive_xyz([0., f64::INFINITY, 0.]),
        Err(ColorError::NonFiniteInput)
    );
    assert_eq!(
        mean_spectra(400., 10., &[]),
        Err(ColorError::InvalidSampleCount)
    );
    assert_eq!(
        mean_spectra(400., 10., &[&[0.; 31], &[0.; 30]]),
        Err(ColorError::UnequalGrids)
    );
    assert!(
        derive_spectrum(400., 10., &[-0.1; 31])
            .unwrap()
            .srgb
            .iter()
            .all(|x| *x < 0.)
    );
    assert!(
        derive_spectrum(400., 10., &[1.1; 31])
            .unwrap()
            .gamut_clipped
    );
}

#[test]
fn six_faces_with_zero_tolerance_in_two_rgb_spaces() {
    for row in include_str!("fixtures/faces.csv").lines() {
        let v: Vec<_> = row.split(',').collect();
        let space = if v[0] == "sRGB" {
            RgbSpace::SRGB
        } else {
            RgbSpace {
                primaries: [[0.68, 0.32], [0.265, 0.69], [0.15, 0.06]],
                white: [0.3127, 0.3290],
            }
        };
        let n: Vec<f64> = v[2..].iter().map(|x| x.parse().unwrap()).collect();
        let xyz = [n[0], n[1], n[2]];
        let expected = v[1] == "1";
        assert_eq!(gamut_clipped(xyz, space).unwrap(), expected, "{row}");
        for (a, b) in linear_rgb(xyz, space).unwrap().iter().zip(&n[3..]) {
            close(*a, *b, 1e-14);
        }
        if v[0] == "sRGB" {
            assert_eq!(derive_xyz(xyz).unwrap().gamut_clipped, expected, "{row}");
        }
    }
}

#[test]
fn every_supported_grid_and_invalid_spaces() {
    for first in 0..=44 {
        for count in 4..=48 - first {
            let start = 360. + 10. * first as f64;
            let c = derive_spectrum(start, 10., &vec![1.; count]).unwrap();
            assert_eq!(c.lab, [100., 0., 0.], "{start}, {count}");
            assert!(!c.gamut_clipped, "{start}, {count}");
        }
    }
    assert_eq!(
        derive_spectrum(810., 10., &[1.; 4]),
        Err(ColorError::UnsupportedGrid)
    );
    assert_eq!(
        derive_spectrum(f64::NAN, 10., &[1.; 4]),
        Err(ColorError::NonFiniteInput)
    );
    assert_eq!(
        derive_spectrum(400., f64::INFINITY, &[1.; 4]),
        Err(ColorError::NonFiniteInput)
    );
    assert_eq!(
        gamut_clipped(
            reference_white(),
            RgbSpace {
                primaries: [[0.3, 0.3]; 3],
                white: [0.3127, 0.3290]
            }
        ),
        Err(ColorError::InvalidRgbSpace)
    );
    assert_eq!(
        linear_rgb(
            [0.; 3],
            RgbSpace {
                white: [0., 0.],
                ..RgbSpace::SRGB
            }
        ),
        Err(ColorError::InvalidRgbSpace)
    );
    assert_eq!(
        delta_e_2000([f64::NAN, 0., 0.], [0.; 3]),
        Err(ColorError::NonFiniteInput)
    );
    assert_eq!(
        mean_spectra(400., 10., &[&[1.; 31][..]; 6]),
        Err(ColorError::InvalidSampleCount)
    );
    assert_eq!(
        mean_spectra(400., 10., &[&[f64::INFINITY; 31]]),
        Err(ColorError::NonFiniteInput)
    );
}
