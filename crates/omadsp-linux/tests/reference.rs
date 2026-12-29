use omadsp_core::model::Preset;
use omadsp_linux::controls::{controls, preamp_volume};

#[test]
fn translate_shared_reference_to_linux_controls() {
    let p = Preset::from_json(include_str!("../../../tests/reference/left-peak.json")).unwrap();
    let ports = controls(&p);
    assert_eq!(ports["eq:ftl_0"], 1.);
    assert_eq!(ports["eq:ftr_0"], 0.);
    assert!((ports["eq:gl_0"] - 10_f32.powf(6. / 20.)).abs() < 1e-6);
    for rate in [44100., 48000., 96000.] {
        assert!((preamp_volume(&p, rate) - 10_f32.powf(-7. / 20.)).abs() < 1e-6);
    }
}
