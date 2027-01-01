"""Build the two unsigned driver test layouts. Never accept real hardware IDs."""
import argparse
import json
from pathlib import Path

import app_layout
import generate
from test_driver import FIXTURE


def stage(dll, out):
    if dll.name != "OmaDSP-EFX.dll" or dll.is_symlink() or not dll.is_file():
        raise ValueError("expected the W3 endpoint effect")
    app_layout.check_binary(dll)
    with dll.open("rb") as source:
        data = source.read(8 * 1024 * 1024 + 1)
    if len(data) > 8 * 1024 * 1024 or not all(
        marker in data for marker in (b"DllGetClassObject\0", b"DllCanUnloadNow\0",
                                      "OmaDSP EFX".encode("utf-16le"))
    ):
        raise ValueError("unexpected endpoint effect payload")
    files = generate.render(json.dumps(FIXTURE))
    files[Path("component/OmaDSP-EFX.dll")] = data
    out.mkdir()
    for name, payload in files.items():
        dest = out / name
        dest.parent.mkdir(exist_ok=True)
        with dest.open("xb") as handle:
            handle.write(payload)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    stage(args.dll, args.out)
    print("Synthetic test fixture only. Do not install.")
