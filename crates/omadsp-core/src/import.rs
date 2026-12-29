//! Local text only. Imports never resolve files, URLs or Equalizer APO include directives.
use crate::model::{EqMode, FilterKind, MAX_PARAMETRIC_BANDS, PRESET_SCHEMA, ParamBand, Preset};
use serde_json::Value;

/// Reject fields that would disappear on a round trip (including nested misspellings).
pub fn known_fields(input: &Value, output: &Value) -> bool {
    match (input, output) {
        (Value::Object(a), Value::Object(b)) => a.iter().all(|(k, v)| {
            b.get(k).is_some_and(|o| known_fields(v, o)) || (k == "color" && v.is_null() && b.contains_key("q"))
        }),
        (Value::Array(a), Value::Array(b)) => a.len() == b.len() && a.iter().zip(b).all(|(v, o)| known_fields(v, o)),
        _ => true,
    }
}

pub fn parse(text: &str) -> Result<Preset, String> {
    let text = text.trim().trim_start_matches('\u{feff}').trim();
    let preset = if text.starts_with('{') {
        let mut input: Value = serde_json::from_str(text).map_err(|e| e.to_string())?;
        if input["schema"] != PRESET_SCHEMA || !input["name"].is_string() || !input["eq"].is_object() {
            return Err("Expected an OmaDSP preset with schema 1, name and eq".into());
        }
        input.as_object_mut().unwrap().remove("//");
        let preset: Preset = serde_json::from_str(text).map_err(|e| e.to_string())?;
        if !known_fields(&input, &serde_json::to_value(&preset).unwrap()) {
            return Err("Preset contains unsupported fields".into());
        }
        preset
    } else {
        autoeq(text)?
    };
    let mut checked = preset.clone();
    checked.sanitize();
    if preset != checked {
        return Err("Values or band counts outside supported ranges".into());
    }
    Ok(preset)
}

fn autoeq(text: &str) -> Result<Preset, String> {
    let mut p = Preset::default();
    p.eq.mode = EqMode::Parametric;
    let mut numbers = std::collections::BTreeSet::new();
    for (i, line) in text.lines().enumerate() {
        let bad = || format!("Invalid AutoEq ParametricEQ syntax on line {}", i + 1);
        let num = |s: &str| s.parse::<f64>().map_err(|_| bad());
        let line = line.split('#').next().unwrap_or_default();
        let words = line.split_whitespace().collect::<Vec<_>>();
        match words.as_slice() {
            [] => continue,
            ["Preamp:", db, "dB"] if p.preamp.auto => {
                p.preamp.auto = false;
                p.preamp.db = num(db)?;
            }
            ["Filter", id, on, kind, "Fc", hz, "Hz", "Gain", gain, "dB", "Q", q] => {
                let n = id.strip_suffix(':').and_then(|v| v.parse::<u32>().ok()).ok_or_else(bad)?;
                if n == 0 || !numbers.insert(n) || numbers.len() > MAX_PARAMETRIC_BANDS {
                    return Err(bad());
                }
                let kind = match *kind {
                    "PK" => FilterKind::Peak,
                    "LSC" | "LS" => FilterKind::LowShelf,
                    "HSC" | "HS" => FilterKind::HighShelf,
                    _ => return Err(bad()),
                };
                let on = match *on {
                    "ON" => true,
                    "OFF" => false,
                    _ => return Err(bad()),
                };
                p.parametric.push(ParamBand { kind, on, f: num(hz)?, g: num(gain)?, q: num(q)?, ..Default::default() });
            }
            _ => return Err(bad()),
        }
    }
    if p.parametric.is_empty() {
        return Err("Expected at least one AutoEq filter".into());
    }
    Ok(p)
}

#[cfg(test)]
mod tests {
    use super::*;

    const FILTER: &str = "Filter 1: ON PK Fc 1000 Hz Gain 6.0 dB Q 1.41";

    #[test]
    fn parametric_and_json_round_trip() {
        let p = parse(&format!("\u{feff}Preamp: -6.0 dB\r\n{FILTER}\nFilter 2: OFF HSC Fc 7000 Hz Gain -3 dB Q 0.7\nFilter 3: ON LSC Fc 100 Hz Gain 2 dB Q 0.7")).unwrap();
        assert_eq!(p.eq.mode, EqMode::Parametric);
        assert!(!p.preamp.auto);
        assert_eq!(p.preamp.db, -6.);
        assert!(!p.parametric[1].on);
        assert_eq!(p.parametric[1].kind, FilterKind::HighShelf);
        assert_eq!(p.parametric[2].kind, FilterKind::LowShelf);
        assert_eq!(parse(&serde_json::to_string(&p).unwrap()).unwrap(), p);
    }

    #[test]
    fn imported_filter_matches_reference_gain_at_center_and_extremes() {
        use crate::dsp_math::{Side, preamp_db, preset_filters, response_db};
        for (kind, reference) in [("PK", [0., 6., 0.]), ("LSC", [6., 3., 0.]), ("HSC", [0., 3., 6.])] {
            let p = parse(&format!("Preamp: -6 dB\nFilter 1: ON {kind} Fc 1000 Hz Gain 6 dB Q 0.707")).unwrap();
            for rate in [44100., 48000., 96000.] {
                assert_eq!(preamp_db(&p, rate), (-6., 0.));
                for side in [Side::Left, Side::Right] {
                    let measured = response_db(&preset_filters(&p, side), &[20., 1000., 20000.], rate);
                    for (gain, expected) in measured.into_iter().zip(reference) {
                        assert!((gain - expected).abs() < 0.1, "{kind} at {rate}: {gain} vs {expected}");
                    }
                }
            }
        }
    }

    #[test]
    fn imports_are_all_or_nothing() {
        for text in [
            "",
            "{}",
            "Preamp: 0 dB",
            "Include: foo",
            "Filter 2: ON BP Fc 100 Hz Gain 1 dB Q 1",
            r#"{"schema":2,"name":"x","eq":{}}"#,
            r#"{"schema":1,"name":"x","eq":{"gain":4}}"#,
            r#"{"schema":1,"name":"x","eq":{},"preamp":{"db":15}}"#,
        ] {
            assert!(parse(text).is_err(), "{text}");
        }
        for bad in [
            FILTER.replace("6.0", "NaN"),
            FILTER.replace("6.0", "16.0"),
            format!("{FILTER}\n{FILTER}"),
            format!("{FILTER}\nInclude: bad"),
        ] {
            assert!(parse(&bad).is_err());
        }
    }
}
