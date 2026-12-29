//! Backend control plane. Implementations own their audio loop and handle
//! changes asynchronously. Never call observers from a real-time audio thread.
use omadsp_core::model::Preset;
use omadsp_core::protocol::{DeviceInfo, Engine as EngineState};

/// What the user wants; the engine makes the filter follow it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Desired {
    pub enabled: bool,
    pub ab: bool,
    pub preset: Preset,
}

/// A link alone does not establish playback or rule out A/B bypass.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Route {
    Unknown,
    DefaultFallback,
    Linked,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Status {
    pub engine: EngineState,
    pub error: Option<String>,
    /// Selected or fallback output, not proof of active processing. Check bypass separately.
    pub device: Option<DeviceInfo>,
    pub route: Route,
    /// The preamp (dB), auto headroom included.
    pub preamp_db: f64,
    /// The auto-headroom part of it.
    pub headroom_db: f64,
    /// Graph rate the curve and headroom are computed for.
    pub rate: u32,
    /// The overload LED (always off while not metering).
    pub overload: bool,
}

/// One meter window, for drivers that show levels.
#[derive(Clone, Debug, PartialEq)]
pub struct MeterReading {
    /// Post-chain sample peak per channel (dBFS).
    pub peak_db: [f64; 2],
    pub overload: bool,
}

/// Supported operations, independent of whether the current device is connected.
/// A missing feature must not be advertised simply because a preset stores it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Feature {
    GraphicEq,
    ParametricEq,
    Preamp,
    AutoHeadroom,
    Tone,
    Limiter,
    Bypass,
    PeakMeter,
    Stereo,
    Crossfeed,
    Spatial,
    Reverb,
    Leveler,
}

pub type MeterObserver = Box<dyn FnMut(&MeterReading)>;

pub trait Backend {
    fn features(&self) -> &'static [Feature];
    fn status(&self) -> &Status;
    fn desired(&self) -> &Desired;
    fn set_preset(&mut self, preset: Preset, smooth: bool);
    fn set_ab(&mut self, bypass: bool);
    fn set_enabled(&mut self, enabled: bool);
    fn set_metering(&mut self, on: bool);
    /// The observer must not call back into the backend.
    fn set_meter_observer(&mut self, observer: MeterObserver);
    fn retry(&mut self);

    /// Preserve the daemon's change ordering. Prepare the sound before enabling it.
    fn apply_desired(&mut self, next: Desired, smooth: bool) {
        let current = self.desired();
        let (ab, enabled) = (current.ab, current.enabled);
        if current.preset != next.preset {
            self.set_preset(next.preset, smooth);
        }
        if ab != next.ab {
            self.set_ab(next.ab);
        }
        if enabled != next.enabled {
            self.set_enabled(next.enabled);
        }
    }
}
