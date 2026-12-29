"""Check both packaged GTK windows in Xvfb with an isolated socket and no audio modules."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import time

from package import require


def wait_for(proc, check):
    deadline = time.monotonic() + 12
    while not check():
        require(proc.poll() is None and time.monotonic() < deadline, "Startup failed or timed out")
        threading.Event().wait(0.05)


def stop(proc):
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
        raise


def check(root, work):
    private = root / "usr/lib/omadsp"
    path = work / "omadsp/omadsp.sock"
    (work / "client.conf").write_text("context.modules = [ ]\n")
    env = dict(os.environ, HOME=str(work), XDG_RUNTIME_DIR=str(work), GDK_BACKEND="x11",
               XDG_CONFIG_HOME=str(work / "config"), XDG_STATE_HOME=str(work / "state"),
               XDG_CACHE_HOME=str(work / "cache"), LIBGL_ALWAYS_SOFTWARE="1",
               PIPEWIRE_CONFIG_DIR=str(work), PIPEWIRE_RUNTIME_DIR=str(work),
               PIPEWIRE_REMOTE="offline-test", OMADSP_SOCKET=str(path))
    daemon = subprocess.Popen([private / "omadspd"], env=env)
    try:
        wait_for(daemon, path.is_socket)
        for flags, size in [([], "1240x820"), (["--quick"], "464x660")]:
            app = subprocess.Popen([private / "desktop/omadsp-desktop", *flags], env=env)
            try:
                def visible():
                    windows = subprocess.check_output(["xwininfo", "-root", "-tree"], env=env,
                                                      text=True, timeout=3)
                    return any("omadsp" in line.lower() and size in line for line in windows.splitlines())

                wait_for(app, visible)
                require(daemon.poll() is None, "Daemon exited")
                print("PASS packaged window", size)
            finally:
                stop(app)
    finally:
        stop(daemon)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path, help="Trusted package extracted in a temporary folder")
    args = parser.parse_args()
    require(os.geteuid() != 0 and args.root.resolve() != Path("/"), "Use an isolated extracted package")
    with tempfile.TemporaryDirectory(prefix="omadsp-ui-") as folder:
        check(args.root.resolve(), Path(folder))
