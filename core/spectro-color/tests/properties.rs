#![forbid(unsafe_code)]

use proptest::prelude::*;
use spectro_color::*;

proptest! {
    #[test]
    fn delta_e_is_symmetric(a in prop::array::uniform3(-200_f64..200.), b in prop::array::uniform3(-200_f64..200.)) {
        let ab = delta_e_2000(a,b).unwrap();
        let ba = delta_e_2000(b,a).unwrap();
        prop_assert!((ab-ba).abs() < 1e-10);
        prop_assert_eq!(delta_e_2000(a,a).unwrap(),0.);
    }

    #[test]
    fn finite_spectra_never_yield_nan(values in prop::collection::vec(any::<f64>().prop_filter("finite", |x| x.is_finite()),31)) {
        if let Ok(c) = derive_spectrum(400.,10.,&values) {
            for x in [c.xyz,c.lab,c.lch,c.luv,c.srgb,c.hsl].into_iter().flatten() {
                prop_assert!(x.is_finite());
            }
            prop_assert!(c.lch[2] >= 0. && c.lch[2] < 360.);
            prop_assert!(c.hsl[0] >= 0. && c.hsl[0] < 360.);
        }
    }

    #[test]
    fn mean_stays_between_sample_extrema(samples in prop::collection::vec(prop::collection::vec(-1_f64..2.,31),1..=5)) {
        let refs: Vec<_> = samples.iter().map(Vec::as_slice).collect();
        let mean = mean_spectra(400.,10.,&refs).unwrap();
        for (i,m) in mean.values.iter().enumerate() {
            let min = samples.iter().map(|s|s[i]).fold(f64::INFINITY,f64::min);
            let max = samples.iter().map(|s|s[i]).fold(f64::NEG_INFINITY,f64::max);
            prop_assert!(*m >= min && *m <= max);
        }
        let expected = refs.iter().map(|s| delta_e_2000(derive_spectrum(400.,10.,s).unwrap().lab,mean.color.lab).unwrap()).fold(0.,f64::max);
        prop_assert_eq!(mean.spread,expected);
    }
}
