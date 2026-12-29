"""Package-manager smoke checks for trusted local OmaDSP builds in disposable roots only."""
import argparse
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time

from package import HERE, compare, manifest, require


def run(*args):
    subprocess.run(args, check=True, timeout=90)


def settings(cli, daemon, home, work, create=False):
    """Check actual disk state with the installed binaries and no audio modules."""
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        path = Path(tmp) / "omadsp/omadsp.sock"
        (Path(tmp) / "client.conf").write_text("context.modules = [ ]\n")
        env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"),
                   XDG_STATE_HOME=str(home / ".local/state"), XDG_RUNTIME_DIR=tmp,
                   PIPEWIRE_RUNTIME_DIR=tmp, PIPEWIRE_CONFIG_DIR=tmp,
                   PIPEWIRE_REMOTE="offline-test", OMADSP_SOCKET=str(path))
        proc = subprocess.Popen([daemon], env=env)
        try:
            end = time.monotonic() + 6
            while not path.is_socket():
                require(proc.poll() is None and time.monotonic() < end, "No test socket")
                threading.Event().wait(0.025)

            def call(*args):
                return subprocess.check_output([cli, *args], env=env, timeout=6)

            if create:
                call("preamp", "-4")
                call("preset", "save", "Lifecycle")
            state = json.loads(call("status", "--json"))
            require(state["preset"] == "Lifecycle" and state["working"]["preamp"]["db"] == -4,
                    "The stored preset did not survive the transaction")
            require(not state["enabled"] and state["device"] is None, "Unexpected audio state")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=6)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
                raise
        require(proc.returncode == 0, "Daemon did not shut down cleanly")


def lifecycle(kind, old, new, work):
    ext = {"arch": "*.pkg.tar.zst", "deb": "*.deb", "rpm": "*.rpm"}[kind]
    previous, = old.glob(ext)
    current, = new.glob(ext)

    def package_version(path):
        match = re.fullmatch(r"omadsp[-_](\d+\.\d+\.\d+)-1(?:_|-|\.).+", path.name)
        require(match, "Expected an OmaDSP test package with revision 1")
        return match[1]

    versions = [tuple(map(int, package_version(p).split("."))) for p in (previous, current)]
    require(versions[0] < versions[1], "Expected a strictly older fixture package")
    root = work / "root"
    root.mkdir()
    home = root / "home/test"
    home.mkdir(parents=True)
    marker = home / "keep"
    marker.write_text("retained")

    def settings_snapshot():
        return {p.relative_to(home): (p.lstat().st_mode, p.read_bytes() if p.is_file() else None)
                for p in home.rglob("*")}

    if kind == "deb":
        db = root / "var/lib/dpkg"
        db.mkdir(parents=True)
        (db / "status").touch()
        command = ["dpkg", f"--root={root}", f"--admindir={db}", "--force-not-root",
                   "--force-depends", "--no-triggers"]
        install, remove = ["--install"], ["--purge", "omadsp"]
        query = ["dpkg-query", f"--admindir={db}", "-W", "-f=${Version}", "omadsp"]
    elif kind == "arch":
        db = root / "var/lib/pacman"
        db.mkdir(parents=True)
        config = work / "pacman.conf"
        hooks = work / "hooks"
        hooks.mkdir()
        config.write_text("[options]\nArchitecture = auto\nLocalFileSigLevel = Optional\n")
        command = ["fakeroot", "pacman", "--config", config, "--root", root, "--dbpath", db,
                   "--logfile", work / "pacman.log", "--cachedir", work, "--noconfirm",
                   "--nodeps", "--nodeps", "--noscriptlet", "--hookdir", hooks]
        install, remove = ["-U"], ["-R", "omadsp"]
        query = ["pacman", "--config", config, "--root", root, "--dbpath", db, "-Q", "omadsp"]
    else:
        command = ["rpm", "--root", root, "--dbpath", "/var/lib/rpm", "--nodeps",
                   "--noscripts", "--notriggers", "--noplugins"]
        install, remove = ["-U", "--oldpackage"], ["-e", "omadsp"]
        query = ["rpm", "--root", root, "--dbpath", "/var/lib/rpm", "-q",
                 "--qf", "%{VERSION}-%{RELEASE}", "omadsp"]

    reference = work / "reference"
    run("dpkg-deb", "-x", next(new.glob("*.deb")), reference)
    expected = manifest(reference / "usr")
    saved = None
    for step, package in [("install", previous), ("upgrade", current), ("rollback", previous)]:
        run(*command, *install, package)
        version = subprocess.check_output(query, text=True, timeout=10).strip().removeprefix("omadsp ")
        require(version == package_version(package) + "-1", "Package database version mismatch")
        usr = root / "usr"
        compare(expected, usr)
        require(marker.read_text() == "retained", "Unrelated user data changed")
        if saved is not None:
            require(saved == settings_snapshot(), "User settings changed during package replacement")
        settings(usr / "bin/omadsp", usr / "lib/omadsp/omadspd", home, work, step == "install")
        if step == "upgrade":
            bundle = work / "smoke"
            binaries = bundle / "bin"
            binaries.mkdir(parents=True)
            for path in ("bin/omadsp", "lib/omadsp/omadspd", "lib/omadsp/libomadsp_fx.so"):
                shutil.copy(usr / path, binaries)
            run("python3", "-IB", HERE.parent / "tests/offline_session.py", bundle)
            run("desktop-file-validate", next((usr / "share/applications").glob("*.desktop")))
        saved = settings_snapshot()
        print(kind, step, version, "PASS", flush=True)
    run(*command, *remove)
    require(subprocess.run(query, capture_output=True, timeout=10).returncode == 1,
            "Package database did not report removal")
    require(not any(p.is_file() or p.is_symlink() for p in (root / "usr").rglob("*")),
            "Files left in /usr after removal")
    require(saved == settings_snapshot(), "User settings changed during removal")
    print(kind, "removal PASS")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("older", type=Path, help="Same trusted payload packaged under a lower test version")
    parser.add_argument("current", type=Path)
    parser.add_argument("format", choices=["arch", "deb", "rpm"])
    args = parser.parse_args()
    require(os.geteuid() != 0, "Use a regular account and a disposable temporary root")
    with tempfile.TemporaryDirectory(prefix="omadsp-lifecycle-") as tmp:
        lifecycle(args.format, args.older.resolve(), args.current.resolve(), Path(tmp))
