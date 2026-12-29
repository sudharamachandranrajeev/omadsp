"""Build and inspect local Linux packages without installing or running the payload."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
TOOLS = {
    "deb": ("dpkg-deb",),
    "rpm": ("rpm", "rpmbuild", "rpm2cpio", "cpio"),
    "arch": ("makepkg", "pacman", "bsdtar", "zstd", "fakeroot"),
}
DESKTOP = "usr/lib/omadsp/desktop"
WIDGET = "integrations/omarchy/brahma.omadsp"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def run(*args, cwd=None, capture=False, **kwargs):
    return subprocess.run(args, cwd=cwd, check=True, text=True, capture_output=capture,
                          **kwargs).stdout


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def manifest(root):
    result = {}
    for path in sorted(root.rglob("*")):
        st = path.lstat()
        require(stat.S_ISDIR(st.st_mode) or stat.S_ISREG(st.st_mode),
                f"Unexpected link or special file: {path}")
        if path.is_dir():
            require(stat.S_IMODE(st.st_mode) == 0o755, f"Unsafe directory mode: {path}")
        if path.is_file():
            result[path.relative_to(root).as_posix()] = (stat.S_IMODE(st.st_mode), digest(path))
    return result


def check_elf(path):
    if path.name in ("omadsp", "omadspd"):
        require(not re.search(rb"/home/[^/\x00]+/|/mnt/[a-z]/|/var/tmp/omadsp-", path.read_bytes()),
                "Private build path in Rust binary. Rebuild with --remap-path-prefix")
    with path.open("rb") as binary:
        header = binary.read(20)
    require(header[:6] == b"\x7fELF\x02\x01" and header[18:] == b"\x3e\x00",
            f"Expected x86-64 ELF: {path.name}")
    info = run("readelf", "-W", "-d", "-V", path, capture=True)
    if path.name == "omadsp-desktop":
        require("[$ORIGIN/lib]" in info, "Desktop requires the relative $ORIGIN/lib search path")
    if path.name == "libomadsp_fx.so":
        symbols = run("readelf", "-W", "--dyn-syms", path, capture=True)
        require(re.search(r"GLOBAL\s+DEFAULT\s+\d+\s+ladspa_descriptor\b", symbols),
                "Effects library is missing ladspa_descriptor")
        # Mirror omadsp_linux::effects::discover so an incompatible library is
        # rejected during packaging instead of silently disabling effects.
        require(header[16:18] == b"\x03\x00" and path.stat().st_size <= 4 * 1024 * 1024
                and b"omadsp_fx_v1" in path.read_bytes(), "Incompatible effects module")
    return [tuple(map(int, v.split("."))) for v in re.findall(r"GLIBC_(\d+(?:\.\d+)+)", info)]


def stage(bundle, root):
    # Only accept a dedicated, local release bundle. Never follow a symlink.
    bundle = bundle.absolute()
    require(bundle.is_dir() and not bundle.is_symlink(), "Expected a release bundle directory")
    for item in bundle.rglob("*"):
        require(not item.is_symlink() and (item.is_dir() or item.is_file()),
                f"Unexpected input link or special file: {item}")
        require(not item.name.startswith(".") and not re.search(r"[\x00-\x1f]", item.name),
                f"Unexpected hidden or control-character path: {item}")
    versions = []

    def copy(src, dst, executable=False, elf=False):
        src = bundle / src
        require(src.is_file() and src.stat().st_size > 0, f"Missing or empty input: {src}")
        target = root / dst
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, target)
        target.chmod(0o755 if executable else 0o644)
        if elf:
            versions.extend(check_elf(target))

    copy("bin/omadsp", "usr/bin/omadsp", True, True)
    copy("bin/omadspd", "usr/lib/omadsp/omadspd", True, True)
    copy("bin/libomadsp_fx.so", "usr/lib/omadsp/libomadsp_fx.so", elf=True)
    copy("desktop/omadsp-desktop", f"{DESKTOP}/omadsp-desktop", True, True)
    for required in ("lib/libapp.so", "lib/libflutter_linux_gtk.so", "data/icudtl.dat",
                     "data/flutter_assets/AssetManifest.bin", "data/flutter_assets/NOTICES.Z"):
        require((bundle / "desktop" / required).is_file(), f"Missing Flutter file: {required}")
    for name in ("lib", "data"):
        for item in (bundle / "desktop" / name).rglob("*"):
            if item.is_file():
                path = item.relative_to(bundle / "desktop")
                copy(item, f"{DESKTOP}/{path}", elf=item.suffix == ".so")
    for item in (bundle / "lib/ladspa").glob("*.so"):
        copy(item, f"usr/lib/ladspa/{item.name}", elf=True)

    for name, binary in (("omadspd", "omadspd"), ("omadsp-desktop", "desktop/omadsp-desktop")):
        launcher = root / "usr/bin" / name
        launcher.write_text(f'#!/bin/sh\nexec /usr/lib/omadsp/{binary} "$@"\n')
        launcher.chmod(0o755)

    unit = root / "usr/lib/systemd/user/omadspd.service"
    unit.parent.mkdir(parents=True)
    shutil.copyfile(HERE / unit.name, unit)
    desktop, = (bundle / "integrations/desktop").glob("*.desktop")
    run("desktop-file-validate", desktop)
    require([line for line in desktop.read_text().splitlines() if line.startswith("Exec=")]
            == ["Exec=omadsp-desktop", "Exec=omadsp-desktop --quick"], "Unexpected desktop actions")
    copy(desktop, f"usr/share/applications/{desktop.name}")
    example = "omadsp-bindings.conf.example"
    copy(f"integrations/desktop/{example}", f"usr/share/omadsp/{example}")
    widget = json.loads((bundle / WIDGET / "manifest.json").read_text())
    require(widget.get("id") == "brahma.omadsp", "Unexpected Omarchy widget ID")
    for name in ("manifest.json", "BarWidget.qml", "Controller.qml", "Controls.qml"):
        copy(f"{WIDGET}/{name}", f"usr/share/omadsp/omarchy/brahma.omadsp/{name}")
    require(versions, "No glibc requirements found in the Linux binaries")
    return ".".join(map(str, max(versions)))


def compare(expected, extracted):
    actual = manifest(extracted)
    changed = sorted(key for key in set(actual) | set(expected) if actual.get(key) != expected.get(key))
    require(not changed, f"Package differs from staged files or modes: {changed}")


def verify_owners(command):
    with subprocess.Popen(command, stdout=subprocess.PIPE) as child:
        with child.stdout as stream, tarfile.open(fileobj=stream, mode="r|") as archive:
            for item in archive:
                require(item.uid == item.gid == 0, f"Non-root ownership: {item.name}")
                require(item.isfile() or (item.isdir() and item.mode == 0o755),
                        f"Unexpected link or directory mode: {item.name}")
            while stream.read(65536):
                pass
        require(child.wait() == 0, "Could not inspect archive")


def deb(work, root, version, glibc, expected):
    metadata = root / "DEBIAN"
    metadata.mkdir()
    size = sum((root / file).stat().st_size + 1023 for file in expected) // 1024
    (metadata / "control").write_text((HERE / "debian/control").read_text().format(
        version=version, glibc=glibc, size=size))
    package = work / f"omadsp_{version}-1_amd64.deb"
    run("dpkg-deb", "--root-owner-group", "--threads-max=2", "-Zxz", "-z3", "-b", root, package)
    extracted = work / "check-deb"
    verify_owners(["dpkg-deb", "--fsys-tarfile", package])
    run("dpkg-deb", "-x", package, extracted)
    run("dpkg-deb", "-e", package, work / "control")
    require(manifest(work / "control") == manifest(metadata), "Unexpected Debian control files")
    compare(expected, extracted)
    return package


def rpm(work, root, version, expected):
    args = ["rpmbuild", "-bb", "--define", f"_topdir {work}", "--define", f"_sourcedir {work}",
            "--define", f"_tmppath {work}", "--define", "_buildhost localhost",
            "--define", f"bundle_version {version}", "--define", "_smp_build_ncpus 2",
            "--define", f"has_ladspa {int((root / 'usr/lib/ladspa').exists())}"]
    run(*args, HERE / "fedora/omadsp.spec", cwd=work)
    package, = (work / "RPMS").rglob("*.rpm")
    require(run("rpm", "-qp", "--qf", "%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}", package,
                capture=True) == f"omadsp-{version}-1.x86_64", "Wrong RPM identity")
    require(not run("rpm", "-qp", "--scripts", package, capture=True).strip(), "Unexpected RPM scripts")
    ownership = run("rpm", "-qp", "--qf", "[%{FILEUSERNAME}:%{FILEGROUPNAME}\n]", package, capture=True)
    require(set(ownership.splitlines()) == {"root:root"}, "Incorrect RPM ownership")
    dependencies = run("rpm", "-qp", "--requires", package, capture=True)
    require("libflutter_linux_gtk.so" not in dependencies, "RPM requires a private bundled library")
    extracted = work / "check-rpm"
    extracted.mkdir()
    with (work / "files.cpio").open("w+b") as stream:
        run("rpm2cpio", package, stdout=stream)
        stream.seek(0)
        run("cpio", "-id", "--no-absolute-filenames", "--quiet", stdin=stream, cwd=extracted)
    compare(expected, extracted)
    return package


def portable(work, version, root):
    # Only ship the files selected and normalized by stage().
    name = f"OmaDSP-{version}"
    dest = work / name
    (dest / "bin").mkdir(parents=True)
    shutil.copy(root / "usr/bin/omadsp", dest / "bin")
    for file in ("omadspd", "libomadsp_fx.so"):
        shutil.copy(root / "usr/lib/omadsp" / file, dest / "bin")
    shutil.copytree(root / DESKTOP, dest / "desktop")
    shutil.copytree(root / "usr/share/omadsp/omarchy", dest / "integrations/omarchy")
    desktop = dest / "integrations/desktop"
    shutil.copytree(root / "usr/share/applications", desktop)
    shutil.copy(root / "usr/share/omadsp/omadsp-bindings.conf.example", desktop)
    if (root / "usr/lib/ladspa").exists():
        shutil.copytree(root / "usr/lib/ladspa", dest / "lib/ladspa")
    archive = work / f"{name}-linux-x64.tar.gz"
    run("tar", "--sort=name", "--numeric-owner", "--owner=0", "--group=0",
        "-czf", archive, name, cwd=work)
    with tarfile.open(archive) as tar:
        require(all(m.uid == m.gid == 0 and not m.uname and not m.gname and
                    (m.isdir() or m.isfile()) for m in tar), "Unexpected portable metadata")
    check = work / "check-portable"
    check.mkdir()
    run("tar", "-xf", archive, "-C", check)
    compare(manifest(dest), check / name)
    return archive


def prepare_arch(work, version, payload):
    recipe = (HERE / "arch/PKGBUILD").read_text()
    recipe = recipe.replace("pkgver=0.9.0", f"pkgver={version}").replace("@PAYLOAD_SHA256@", digest(payload))
    (work / "PKGBUILD").write_text(recipe)
    run("bash", "-n", work / "PKGBUILD")


def recipes(work, version, payload, expected, root):
    prepare_arch(work, version, payload)
    spec = (HERE / "fedora/omadsp.spec").read_text()
    spec = spec.replace("%{bundle_version}", version).replace(
        "%{?has_ladspa}", str(int((root / "usr/lib/ladspa").exists())))
    (work / "omadsp.spec").write_text(spec)
    check = work / "check-payload"
    check.mkdir()
    run("tar", "-xf", payload, "-C", check)
    compare(expected, check)
    names = ["PKGBUILD", "omadsp.spec", payload.name]
    (work / "SHA256SUMS").write_text("".join(f"{digest(work / n)}  {n}\n" for n in names))
    archive = work / f"omadsp-{version}-packaging-inputs.tar.gz"
    run("tar", "--owner=0", "--group=0", "-czf", archive, *names, "SHA256SUMS", cwd=work)
    return archive


def arch(work, version, payload, expected):
    prepare_arch(work, version, payload)
    run("makepkg", "--nodeps", "--noconfirm", cwd=work,
        env=dict(os.environ, PKGEXT=".pkg.tar.zst", PACKAGER="OmaDSP local builds", MAKEFLAGS="-j2",
                 PKGDEST=str(work), SRCDEST=str(work), BUILDDIR=str(work)))
    package, = work.glob("omadsp-*.pkg.tar.*")
    require(package.name.endswith(".pkg.tar.zst"), "Expected Zstandard Arch package")
    verify_owners(["zstd", "-dc", package])
    extracted = work / "check-arch"
    extracted.mkdir()
    run("bsdtar", "-xf", package, "-C", extracted)
    metadata = (extracted / ".PKGINFO").read_text().splitlines()
    info = (extracted / ".BUILDINFO").read_text().splitlines()
    require(not any(line.startswith("installed = ") or "/home/" in line or "/mnt/" in line
                    for line in info), "Arch build metadata contains local paths or package inventory")
    require({"pkgname = omadsp", f"pkgver = {version}-1", "arch = x86_64"}.issubset(metadata),
            "Wrong Arch identity")
    require({p.name for p in extracted.iterdir()} == {".BUILDINFO", ".PKGINFO", ".MTREE", "usr"},
            "Unexpected Arch package entries")
    compare({key[4:]: value for key, value in expected.items()}, extracted / "usr")
    return package


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("target", choices=[*TOOLS, "recipes", "portable", "all"], nargs="?", default="all")
    args = parser.parse_args()
    require(not args.output.resolve().is_relative_to(args.bundle.resolve()),
            "Keep the package output separate from the input bundle")
    require(not args.output.is_symlink(), "Output directory cannot be a symlink")
    version = os.getenv("OMADSP_VERSION", "0.9.0")
    require(re.fullmatch(r"\d+\.\d+\.\d+", version, re.ASCII), "Expected OMADSP_VERSION=x.y.z")
    targets = list(TOOLS) if args.target == "all" else [args.target]
    tools = ["readelf", "desktop-file-validate", "tar"] + [tool for t in targets for tool in TOOLS.get(t, ())]
    missing = [tool for tool in tools if not shutil.which(tool)]
    require(not missing, f"Missing package tools: {', '.join(missing)}")
    require(os.geteuid() != 0, "Build as a regular user")
    os.umask(0o022)
    with tempfile.TemporaryDirectory(prefix="omadsp-pack-") as tmp:
        work = Path(tmp)
        os.environ.update(HOME=tmp, TMPDIR=tmp, LC_ALL="C", ZSTD_NBTHREADS="2")
        root = work / "stage"
        glibc = stage(args.bundle, root)
        expected = manifest(root)
        require(expected["usr/bin/omadsp"][0] == 0o755, "TMPDIR must support Linux permissions")
        artifacts = []
        if "portable" in targets:
            artifacts.append(portable(work, version, root))
        if set(targets) & {"arch", "rpm", "recipes"}:
            payload = work / f"omadsp-{version}-payload.tar"
            run("tar", "--sort=name", "--owner=0", "--group=0", "-cf", payload, "-C", root, "usr")
            if "recipes" in targets:
                artifacts.append(recipes(work, version, payload, expected, root))
            if "rpm" in targets:
                artifacts.append(rpm(work, root, version, expected))
            if "arch" in targets:
                artifacts.append(arch(work, version, payload, expected))
        if "deb" in targets:
            artifacts.append(deb(work, root, version, glibc, expected))
        args.output.mkdir(parents=True, exist_ok=True)
        for artifact in artifacts:
            require(not os.path.lexists(args.output / artifact.name), f"Output exists: {artifact.name}")
        for artifact in artifacts:
            result = args.output / artifact.name
            with artifact.open("rb") as src, result.open("xb") as dst:
                shutil.copyfileobj(src, dst)
            require(digest(artifact) == digest(result), f"Copy failed: {result}")
            print(f"Verified {len(expected)} files, SHA-256 {digest(result)}  {result}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Packaging failed: {error}")
