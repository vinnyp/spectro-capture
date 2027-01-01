#![forbid(unsafe_code)]
use spectro_color::{delta_e_2000, mean_spectra};
use spectro_device_sim::{DEMO_SCANS_PER_COLOR, demo_state, synthetic_result};

#[test]
fn demo_rows_agree_but_eight_colors_are_distinct_and_one_is_outside_srgb() {
    assert_eq!(DEMO_SCANS_PER_COLOR, 3);
    let mut colors = vec![];
    let mut outside = 0;
    for row in 0..8 {
        let measurements: Vec<_> = (0..3)
            .map(|sample| synthetic_result(&demo_state(), row * 3 + sample))
            .collect();
        let curves: Vec<_> = measurements
            .iter()
            .map(|m| m.modes[0].spectrum.as_ref().unwrap().reflectances())
            .collect();
        let mean = mean_spectra(400., 10., &curves).unwrap();
        assert!(
            mean.spread > 0. && mean.spread < 0.5,
            "row {row}: {}",
            mean.spread
        );
        for other in &colors {
            let distance = delta_e_2000(mean.color.lab, *other).unwrap();
            assert!(distance >= 10., "row {row}: {distance}");
        }
        outside += usize::from(mean.color.gamut_clipped);
        colors.push(mean.color.lab);
        assert_eq!(
            synthetic_result(&demo_state(), row * 3),
            synthetic_result(&demo_state(), row * 3 + 24)
        );
    }
    assert_eq!(outside, 1);
}
