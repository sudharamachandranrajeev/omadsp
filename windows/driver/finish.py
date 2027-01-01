"""Verify a fresh WDK/MakeAppx test run and seal the local unsigned outputs."""
import argparse
import hashlib
import json
from pathlib import Path
import zipfile

import app_layout
import generate
from test_driver import FIXTURE

NOTICE = b"Unsigned OmaDSP development fixture. Fictitious device only. DO NOT INSTALL.\r\n"


def check_files(root, names):
    if root.is_symlink() or not root.is_dir():
        raise ValueError(f"bad directory: {root.name}")
    found = set()
    for file in root.rglob("*"):
        if file.is_symlink():
            raise ValueError("linked package member")
        if not file.is_dir():
            app_layout._check(file)
            found.add(file.relative_to(root).as_posix())
    if found != set(names):
        raise ValueError(f"unexpected inventory in {root.name}: {found ^ set(names)}")


def verify_archive(path, expected):
    app_layout._check(path)
    with zipfile.ZipFile(path) as archive:
        if sorted(archive.namelist()) != sorted(expected):
            raise ValueError("unexpected or duplicate archive entries")
        for entry in archive.infolist():
            data = expected[entry.filename]
            if entry.file_size > 128 * 1024 * 1024 or not entry.file_size:
                raise ValueError("invalid member size")
            if data is not None and entry.file_size != len(data):
                raise ValueError("member size changed")
            body = archive.read(entry)
            if data is not None and data != body:
                raise ValueError(f"member changed: {entry.filename}")


def checked_catalogs(stage):
    data = {}
    for name in ("component/omadsp-efx.cat", "extension/omadsp-extension.cat"):
        path = stage / "fixture" / name
        app_layout._check(path)
        data[name] = path.read_bytes()
    record = stage / "catalogs.sha256"
    app_layout._check(record)
    expected = [hashlib.sha256(body).hexdigest() + "  " + name for name, body in data.items()]
    if record.read_text(encoding="ascii").splitlines() != expected:
        raise ValueError("catalogs changed after Inf2Cat")
    return data


def finish(stage, build):
    folder = stage / "result"
    msix = folder / "OmaDSP-Development-x64-unsigned.msix"
    check_files(folder, {msix.name})
    record = stage / "msix.sha256"
    app_layout._check(record)
    if record.read_text(encoding="ascii").strip() != hashlib.sha256(msix.read_bytes()).hexdigest():
        raise ValueError("MSIX changed after MakeAppx")
    layout = stage / "layout"
    unpacked = stage / "unpacked"
    files = {name: (build / "app" / name).read_bytes() for name in app_layout.RUNTIME}
    files["AppxManifest.xml"] = app_layout.manifest(app_layout.TEMPLATE)
    for name, size in app_layout.LOGOS.items():
        files["Assets/" + name] = app_layout.logo(size)
    check_files(layout, files)
    check_files(unpacked, set(files) | {"AppxBlockMap.xml"})
    for name, data in files.items():
        if (layout / name).read_bytes() != data or (unpacked / name).read_bytes() != data:
            raise ValueError(f"MakeAppx round-trip mismatch: {name}")
    files["AppxBlockMap.xml"] = (unpacked / "AppxBlockMap.xml").read_bytes()
    files["[Content_Types].xml"] = None
    verify_archive(msix, files)

    driver = stage / "fixture"
    payload = {name.as_posix(): data for name, data in generate.render(json.dumps(FIXTURE)).items()}
    payload["component/OmaDSP-EFX.dll"] = (build / "OmaDSP-EFX.dll").read_bytes()
    cats = {"component/omadsp-efx.cat", "extension/omadsp-extension.cat"}
    check_files(driver, set(payload) | cats)
    for name, data in payload.items():
        if (driver / name).read_bytes() != data:
            raise ValueError(f"driver input changed: {name}")
    payload.update(checked_catalogs(stage))
    payload["DO-NOT-INSTALL.txt"] = NOTICE
    archive = folder / "OmaDSP-EFX-x64-synthetic-unsigned.zip"
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED) as output:
        for name, data in sorted(payload.items()):
            output.writestr(name, data)
    verify_archive(archive, payload)
    with (folder / "SHA256SUMS").open("x", encoding="ascii", newline="\n") as sums:
        for path in (archive, msix):
            sums.write(hashlib.sha256(path.read_bytes()).hexdigest() + "  " + path.name + "\n")
    print("PASS exact runtime, icons, manifest, MakeAppx round trip, driver inputs and ZIP contents")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", type=Path, required=True)
    parser.add_argument("--build", type=Path, required=True)
    args = parser.parse_args()
    finish(args.stage, args.build)
