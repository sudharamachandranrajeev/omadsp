use omadsp_audio::*;
use omadsp_core::model::Preset;

#[derive(Default)]
struct Fake {
    desired: Desired,
    events: Vec<&'static str>,
}

impl Backend for Fake {
    fn features(&self) -> &'static [Feature] {
        &[]
    }
    fn desired(&self) -> &Desired {
        &self.desired
    }
    fn status(&self) -> &Status {
        unreachable!()
    }
    fn set_preset(&mut self, preset: Preset, smooth: bool) {
        self.events.push(if smooth { "fade" } else { "live" });
        self.desired.preset = preset;
    }
    fn set_ab(&mut self, bypass: bool) {
        self.events.push("bypass");
        self.desired.ab = bypass;
    }
    fn set_enabled(&mut self, on: bool) {
        self.events.push("power");
        self.desired.enabled = on;
    }
    fn set_metering(&mut self, _: bool) {
        unreachable!()
    }
    fn set_meter_observer(&mut self, _: MeterObserver) {
        unreachable!()
    }
    fn retry(&mut self) {
        unreachable!()
    }
}

#[test]
fn prepare_before_power_and_skip_unchanged_controls() {
    let mut fake = Fake::default();
    let mut next = Desired { enabled: true, ab: true, ..Default::default() };
    next.preset.preamp.db = -3.0;
    let backend: &mut dyn Backend = &mut fake;
    backend.apply_desired(next.clone(), true);
    backend.apply_desired(next.clone(), false);
    next.preset.preamp.db = -4.0;
    backend.apply_desired(next.clone(), false);
    assert_eq!(fake.events, ["fade", "bypass", "power", "live"]);
    assert_eq!(fake.desired, next);
}
