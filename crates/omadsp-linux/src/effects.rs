//! Optional in-tree LADSPA stage. Only a packaged sibling of the daemon is eligible.
//! Never search a working directory, a preset path or an environment-specified path.
use std::os::unix::fs::MetadataExt;
use std::path::Path;
use std::sync::OnceLock;

use omadsp_core::model::{CrossfeedMode, Preset, SpatialMode};

use crate::controls::Controls;

pub const LABEL: &str = "omadsp_fx_v1";
const MODULE: &str = "libomadsp_fx.so";

fn discover(exe: &Path) -> Option<String> {
    let dir = exe.parent()?;
    let path = dir.join(MODULE);
    let name = dir.to_str()?;
    // LADSPA_PATH is a colon-separated search path. Require exactly one entry.
    if !path.is_absolute() || name.contains(':') || name.chars().any(char::is_control) {
        return None;
    }
    let owner = exe.metadata().ok()?.uid();
    let file = path.symlink_metadata().ok()?;
    if !file.is_file() || file.len() > 4 * 1024 * 1024 {
        return None;
    }
    // The module and directory must be as trusted as the daemon. The versioned
    // label and ELF header catch accidentally shipping an old or invalid build.
    for metadata in [dir.metadata().ok()?, file] {
        if (metadata.uid() != 0 && metadata.uid() != owner) || metadata.mode() & 0o022 != 0 {
            return None;
        }
    }
    let bytes = std::fs::read(&path).ok()?;
    let elf_class = if cfg!(target_pointer_width = "64") { 2 } else { 1 };
    let byte_order = if cfg!(target_endian = "little") { 1 } else { 2 };
    let descriptor = b"ladspa_descriptor\0";
    if !bytes.starts_with(&[0x7f, b'E', b'L', b'F', elf_class, byte_order, 1])
        || bytes.get(16..18)? != 3_u16.to_ne_bytes()
        || !bytes.windows(descriptor.len()).any(|s| s == descriptor)
        || !bytes.windows(LABEL.len()).any(|s| s == LABEL.as_bytes())
    {
        return None;
    }
    Some(name.to_owned())
}

/// Resolve once so a change on disk cannot alter the set of live control ports.
pub fn module_dir() -> Option<&'static str> {
    static MODULE_PATH: OnceLock<Option<String>> = OnceLock::new();
    MODULE_PATH.get_or_init(|| discover(&std::env::current_exe().ok()?)).as_deref()
}

/// A compatible module was found at startup. Host failures still surface in engine status.
pub fn available() -> bool {
    module_dir().is_some()
}

pub(crate) fn ports(p: &Preset) -> Controls {
    let crossfeed = match p.crossfeed.mode {
        CrossfeedMode::Low => 1.0,
        CrossfeedMode::High => 2.0,
        CrossfeedMode::Off | CrossfeedMode::Custom => 0.0,
    };
    let spatial = p.spatial.mode == SpatialMode::Externalise && p.spatial.hrtf.is_none();
    let wet = if p.reverb.ir.is_none() { p.reverb.wet } else { 0.0 };
    [
        ("balance", p.stereo.balance),
        ("width", p.stereo.width),
        ("mono", f64::from(p.stereo.mono)),
        ("crossfeed", crossfeed),
        ("spatial", f64::from(spatial)),
        ("wet", wet),
        ("leveler", f64::from(p.leveler.on)),
        ("target", p.leveler.target_lufs),
        ("compressor", f64::from(p.compressor.on)),
        ("threshold", p.compressor.threshold_db),
        ("ratio", p.compressor.ratio),
    ]
    .into_iter()
    .map(|(k, v)| (format!("fx:{k}"), v as f32))
    .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::os::unix::fs::{DirBuilderExt, PermissionsExt, symlink};
    use std::process::Command;

    #[test]
    fn discovery_accepts_built_module_but_not_missing_bad_or_writable_files() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let dir = root.join(format!("../../target/test-tmp/fx-{}", std::process::id()));
        fs::create_dir_all(dir.parent().unwrap()).unwrap();
        fs::DirBuilder::new().mode(0o700).create(&dir).unwrap();
        let exe = dir.join("omadspd");
        let module = dir.join(MODULE);
        fs::write(&exe, "test").unwrap();
        assert!(discover(&exe).is_none());
        symlink(&exe, &module).unwrap();
        assert!(discover(&exe).is_none());
        fs::remove_file(&module).unwrap();
        fs::write(&module, LABEL).unwrap();
        assert!(discover(&exe).is_none());
        let built = Command::new("cc")
            .args(["-std=c11", "-Wall", "-Wextra", "-Werror", "-fPIC", "-shared", "-O2"])
            .arg(root.join("fx/omadsp_fx.c"))
            .args(["-lm", "-o"])
            .arg(&module)
            .status()
            .unwrap();
        assert!(built.success());
        fs::set_permissions(&module, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(discover(&exe).as_deref(), dir.to_str());
        fs::set_permissions(&module, fs::Permissions::from_mode(0o775)).unwrap();
        assert!(discover(&exe).is_none());
        fs::remove_file(module).unwrap();
        fs::remove_file(exe).unwrap();
        fs::remove_dir(dir).unwrap();
    }

    #[test]
    fn unsupported_presets_do_not_substitute_unrelated_effects() {
        let mut p = Preset::default();
        p.spatial.mode = SpatialMode::Externalise;
        p.reverb.wet = 0.5;
        p.crossfeed.mode = CrossfeedMode::High;
        let active = ports(&p);
        assert_eq!((active["fx:spatial"], active["fx:wet"], active["fx:crossfeed"]), (1., 0.5, 2.));
        p.spatial.hrtf = Some("custom.sofa".into());
        p.reverb.ir = Some("room.wav".into());
        p.crossfeed.mode = CrossfeedMode::Custom;
        assert_eq!(ports(&p), ports(&Preset::default()));
        p.spatial.hrtf = None;
        p.spatial.mode = SpatialMode::Virtual71;
        assert_eq!(ports(&p), ports(&Preset::default()));
    }
}
