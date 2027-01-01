"""Assemble an unsigned Windows x64 development app layout without installing it."""

import argparse
import hashlib
from pathlib import Path
import shutil
import stat
import struct
import zlib


TEMPLATE = Path(__file__).with_name("AppxManifest.xml.in")
# LF-normalized template reviewed in test_driver.py. Reject edits before substitution.
TEMPLATE_SHA256 = "a80a82c8705a0fdba9f16a501fe805d48092e641f37199d16bc0b079fb2df01e"
PUBLISHER = "CN=OmaDSP Development"
LOGOS = {"StoreLogo.png": 50, "Logo150.png": 150, "Logo44.png": 44}
RUNTIME = (
    "OmaDSP.exe",
    "OmaDSP-Control.exe",
    "oma_preview.dll",
    "flutter_windows.dll",
    "LICENSE.engine.txt",
    "LICENSE.windows_flutter.md",
    "data/app.so",
    "data/icudtl.dat",
    "data/flutter_assets/AssetManifest.bin",
    "data/flutter_assets/FontManifest.json",
    "data/flutter_assets/NativeAssetsManifest.json",
    "data/flutter_assets/NOTICES.Z",
    "data/flutter_assets/fonts/MaterialIcons-Regular.otf",
    "data/flutter_assets/packages/material_ui/shaders/ink_sparkle.frag",
    "data/flutter_assets/shaders/ink_sparkle.frag",
    "data/flutter_assets/shaders/stretch_effect.frag",
)


def _check(path, directory=False):
    info = path.lstat()
    expected = stat.S_ISDIR if directory else stat.S_ISREG
    if (not expected(info.st_mode) or
            getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT):
        raise ValueError(f"unexpected or linked path: {path}")
    if not directory and not 0 < info.st_size <= 128 * 1024 * 1024:
        raise ValueError(f"empty or oversized input: {path}")


def manifest(template):
    _check(template)
    with template.open("rb") as src:
        data = src.read(8193).replace(b"\r\n", b"\n")
    if hashlib.sha256(data).hexdigest() != TEMPLATE_SHA256:
        raise ValueError("manifest differs from the reviewed development template")
    return data.replace(b"@PUBLISHER@", PUBLISHER.encode("ascii"))


def logo(size):
    """Original equalizer mark, rendered directly at each manifest resolution."""
    def chunk(tag, data):
        crc = zlib.crc32(tag + data)
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    pixels = bytearray()
    for y in range(size):
        pixels.append(0)  # PNG scanline filter
        for x in range(size):
            # Five capsule bars on a midnight blue tile. Four samples per axis.
            covered = 0
            for dy in range(4):
                v = abs((y + (dy + .5) / 4) / size - .5)
                for dx in range(4):
                    u = (x + (dx + .5) / 4) / size - .5
                    i = round(u / .14)
                    if -2 <= i <= 2:
                        h = (.09, .22, .30, .16, .075)[i + 2]
                        covered += (u - i * .14) ** 2 + max(0, v - h) ** 2 <= .047 ** 2
            color = (100 + 100 * y // size, 232, 255 - 140 * y // size)
            pixels.extend((a * (16 - covered) + b * covered) // 16
                          for a, b in zip((11, 23, 40), color))
    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) +
            chunk(b"IDAT", zlib.compress(pixels, 9)) + chunk(b"IEND", b""))


def check_binary(path):
    if path.suffix.lower() not in (".dll", ".exe", ".so"):
        return
    with path.open("rb") as src:
        header = src.read(64)
        if path.suffix == ".so":
            if (len(header) != 64 or not header.startswith(b"\x7fELF\x02\x01")
                    or header[18:20] != b"\x3e\x00"):
                raise ValueError("expected a Flutter x64 AOT image")
            return
        if len(header) != 64 or header[:2] != b"MZ":
            raise ValueError(f"missing PE header: {path.name}")
        src.seek(int.from_bytes(header[60:64], "little"))
        pe = src.read(26)
        if (len(pe) != 26 or pe[:6] != b"PE\0\0\x64\x86" or pe[24:26] != b"\x0b\x02" or
                bool(pe[23] & 0x20) != (path.suffix.lower() == ".dll")):
            raise ValueError(f"expected matching x64 PE image: {path.name}")


def assemble(app, out, template=TEMPLATE):
    """Only copy named build artifacts. Never include profiles or other local state."""
    _check(app, directory=True)
    if out.resolve().is_relative_to(app.resolve()):
        raise ValueError("keep the package layout separate from the runtime")
    rendered = manifest(template)
    for name in RUNTIME:
        source = app / name
        for parent in source.relative_to(app).parents:
            _check(app / parent, directory=True)
        _check(source)
        check_binary(source)
    out.mkdir()
    for name in RUNTIME:
        dest = out / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        with (app / name).open("rb") as src, dest.open("xb") as dst:
            shutil.copyfileobj(src, dst)
    (out / "Assets").mkdir()
    for name, size in LOGOS.items():
        with (out / "Assets" / name).open("xb") as dst:
            dst.write(logo(size))
    with (out / "AppxManifest.xml").open("xb") as dst:
        dst.write(rendered)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True, help="W3 app directory")
    parser.add_argument("--out", type=Path, required=True, help="new layout in an existing directory")
    args = parser.parse_args()
    try:
        assemble(args.app, args.out)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print(f"Unsigned app layout ready. Development publisher only ({PUBLISHER}).")
