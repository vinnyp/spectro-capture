#![allow(dead_code)]
use spectro_catalog::*;
use spectro_store::*;
pub const T: &str = "2026-12-29T18:04:05.123Z";
pub fn device() -> DeviceSnapshot {
    DeviceSnapshot {
        kind: "simulated".into(),
        model: Some("Demo".into()),
        serial: Some("DEMO-0001".into()),
        firmware: Some("synthetic-fw".into()),
    }
}
pub fn rows() -> Vec<NewItem> {
    ["A", "B"]
        .map(|code| NewItem {
            code: code.into(),
            name: None,
            alternate_code: None,
            alternate_name: None,
        })
        .to_vec()
}
pub fn value() -> ModeValue {
    ModeValue {
        scan_mode: "M1".into(),
        spectrum: Some(Spectrum {
            start_nm: 400.,
            end_nm: 420.,
            step_nm: 10.,
            values: vec![0.1 + 0.2, f64::from_bits(1), -0.0],
        }),
        xyz: Some([0.2, 0.3, 0.4]),
        illuminant: Some("D65".into()),
        observer: Some("10".into()),
    }
}
pub fn reading(item_id: i64, session_id: i64) -> Reading {
    Reading {
        item_id,
        session_id: Some(session_id),
        measured_at: T.into(),
        recorded_at: T.into(),
        device: device(),
        averaging_basis: Some("spectra".into()),
        averaging_version: Some(1),
        spread: Some(Spread {
            value: 0.7,
            statistic: "max_delta_e_2000".into(),
            scan_mode: "M1".into(),
            illuminant: "D50".into(),
            observer: "2".into(),
            agreement: "recorded_only".into(),
        }),
        values: vec![value()],
        samples: (0..3)
            .map(|i| {
                let mut v = value();
                v.spectrum.as_mut().unwrap().values[0] = 0.1 * f64::from(i + 1);
                v.xyz = Some([f64::from(i) + 0.2, 0.3, 0.4]);
                Sample {
                    measured_at: format!("2026-12-29T18:04:05.12{i}Z"),
                    values: vec![v],
                    raw_payload: None,
                }
            })
            .collect(),
        derived: vec![DerivedSet {
            scan_mode: "M1".into(),
            illuminant: Some("D50".into()),
            observer: Some("2".into()),
            version: 1,
            absent_reason: None,
            color: Some(DerivedColor {
                xyz: [0.1; 3],
                lab: [0.2; 3],
                lch: [0.3; 3],
                luv: [0.4; 3],
                srgb: [1.2; 3],
                hsl: [0.5; 3],
                gamut_clipped: true,
            }),
        }],
    }
}
pub fn setup() -> (tempfile::TempDir, Writer, i64, Vec<i64>, i64) {
    let dir = tempfile::tempdir().unwrap();
    let mut writer =
        Writer::create_with_lock(&dir.path().join("test.spectro"), &dir.path().join("owner"))
            .unwrap();
    let c = writer.create_collection("Test", &rows(), T).unwrap();
    let items = writer
        .reader()
        .unwrap()
        .collection(c)
        .unwrap()
        .items
        .iter()
        .map(|i| i.id)
        .collect();
    let session = writer.start_session(c, &device(), T).unwrap();
    (dir, writer, c, items, session.id)
}
