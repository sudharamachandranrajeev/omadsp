"""Render unsigned, device-specific driver inputs offline. Never contact a device."""

import argparse
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parent
CLSID = "{34440435-4410-4E8B-9FDC-0B6032E9C2CC}"
COMPONENT = "VEN_OMAD&CID_5BD7157ABDAB43A58B0364C4372137F5"
PARENT = re.compile(
    r"HDAUDIO\\FUNC_01&VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}&SUBSYS_[0-9A-F]{8}&REV_[0-9A-F]{4}"
    r"|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}&REV_[0-9A-F]{4}(?:&MI_[0-9A-F]{2})?"
)
NODES = {
    "speaker": "{DFF21CE1-F70F-11D0-B917-00A0C9223196}",
    "headphones": "{DFF21CE2-F70F-11D0-B917-00A0C9223196}",
}
CHECKS = {
    "all_matching_devices_reviewed": True,
    "single_render_endpoint": True,
    "stereo_float_verified": True,
    "rollback_verified": True,
    "existing_fx_keys": [],
}


def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate review field")
        result[key] = value
    return result


def render(review):
    """Require an explicit attestation. It cannot establish the live OEM state."""
    target = json.loads(review, object_pairs_hook=unique_keys)
    if not isinstance(target, dict) or set(target) != CHECKS.keys() | {
        "hardware_id", "topology_reference", "render_node"
    }:
        raise ValueError("missing or unexpected review fields")
    for key, expected in CHECKS.items():
        value = target[key]
        if type(value) is not type(expected) or value != expected:
            raise ValueError(f"unsafe or unverified target ({key})")
    parent = target["hardware_id"]
    if not isinstance(parent, str) or not PARENT.fullmatch(parent):
        raise ValueError("expected one specific, revision-qualified audio hardware ID")
    reference = target["topology_reference"]
    if not isinstance(reference, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]{0,63}", reference):
        raise ValueError("unsupported topology reference")
    node = target["render_node"]
    if not isinstance(node, str) or node not in NODES:
        raise ValueError("expected a speaker or headphones render node")

    fields = {"CLSID": CLSID, "COMPONENT": COMPONENT, "PARENT": parent,
              "REFERENCE": reference, "NODE": NODES[node]}
    outputs = {}
    for folder, filename in (("component", "OmaDSP-EFX.inf"), ("extension", "OmaDSP-Extension.inf")):
        text = (ROOT / (filename + ".in")).read_text(encoding="ascii")
        for name, value in fields.items():
            text = text.replace(f"@{name}@", value)
        if "@" in text:
            raise ValueError("unknown INF template field")
        outputs[Path(folder) / filename] = text.replace("\n", "\r\n").encode("ascii")
    return outputs


def generate(target, out):
    with target.open("rb") as source:
        data = source.read(4097)
    if len(data) > 4096:
        raise ValueError("review exceeds 4096 bytes")
    outputs = render(data.decode("utf-8-sig"))
    out.mkdir()
    for relative, payload in outputs.items():
        destination = out / relative
        destination.parent.mkdir()
        with destination.open("xb") as handle:
            handle.write(payload)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", type=Path, required=True, help="reviewed local JSON record")
    parser.add_argument("--out", type=Path, required=True, help="new local output directory")
    args = parser.parse_args()
    try:
        generate(args.target, args.out)
    except (OSError, ValueError, RecursionError) as error:
        parser.error(str(error))
    print("Unsigned INF inputs generated. WDK validation, signing and device checks remain required.")


if __name__ == "__main__":
    main()
