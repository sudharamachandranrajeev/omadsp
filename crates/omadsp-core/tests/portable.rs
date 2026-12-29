use omadsp_core::dsp_math::{Side, preamp_db, preset_filters, response_db};
use omadsp_core::model::{Preset, builtin_presets};

const REFERENCE: &str = include_str!("../../../tests/reference/left-peak.json");

#[test]
fn preserve_schema_one_including_inactive_effects() {
    let reference = Preset::from_json(REFERENCE).unwrap();
    let input: serde_json::Value = serde_json::from_str(REFERENCE).unwrap();
    let exported = serde_json::to_value(&reference).unwrap();
    for key in ["stereo", "crossfeed", "spatial", "reverb", "leveler"] {
        for (name, value) in input[key].as_object().into_iter().flatten() {
            assert_eq!(exported[key][name], *value);
        }
    }
    for preset in builtin_presets().into_iter().chain([reference]) {
        assert_eq!(preset.schema, 1);
        assert_eq!(Preset::from_json(&serde_json::to_string(&preset).unwrap()).unwrap(), preset);
    }
}

#[test]
fn one_channel_peak_and_shared_headroom_at_reference_rates() {
    let p = Preset::from_json(REFERENCE).unwrap();
    for rate in [44100., 48000., 96000.] {
        for (side, expected) in [(Side::Left, 6.), (Side::Right, 0.)] {
            let gain = response_db(&preset_filters(&p, side), &[1000.], rate)[0];
            assert!((gain - expected).abs() < 1e-7);
        }
        let (total, auto) = preamp_db(&p, rate);
        assert!((total + 7.).abs() < 1e-7 && (auto + 6.).abs() < 1e-7);
    }
}
