"""Exercise the staged daemon, CLI and optional effects without a live PipeWire server."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading
import time


def check(bundle, scratch):
    base = Path(bundle).resolve() / "bin"
    env = dict(os.environ, HOME=str(scratch), XDG_RUNTIME_DIR=str(scratch),
               XDG_CONFIG_HOME=str(scratch / "config"), XDG_STATE_HOME=str(scratch / "state"),
               PIPEWIRE_RUNTIME_DIR=str(scratch), PIPEWIRE_REMOTE="offline-test")
    path = str(scratch / "omadsp/omadsp.sock")
    env["OMADSP_SOCKET"] = path
    # No system configuration, hardware discovery or audio modules in this test.
    (scratch / "client.conf").write_text("context.properties = { }\ncontext.modules = [ ]\n")
    env["PIPEWIRE_CONFIG_DIR"] = str(scratch)

    def cli(*args, ok=True):
        result = subprocess.run([base / "omadsp", *args], env=env, capture_output=True,
                                text=True, timeout=6)
        assert (result.returncode == 0) == ok, (args, result.stderr)
        return result.stdout

    def request(kind, **payload):
        with socket.socket(socket.AF_UNIX) as sock:
            sock.settimeout(4)
            sock.connect(path)
            sock.sendall((json.dumps(dict(v=1, id=1, type=kind, payload=payload)) + "\n").encode())
            with sock.makefile() as stream:
                for line in stream:
                    msg = json.loads(line)
                    if msg.get("id") == 1:
                        return msg
                raise AssertionError("daemon closed before replying")

    source = scratch / "headphones.txt"
    source.write_text("Preamp: -3 dB\nFilter 1: ON PK Fc 1000 Hz Gain 2 dB Q 1.41\n")
    exported = scratch / "new.json"
    for first in (True, False):
        proc = subprocess.Popen([base / "omadspd"], env=env)
        try:
            end = time.monotonic() + 8
            while True:
                assert proc.poll() is None, "daemon exited"
                try:
                    state = request("state.get")["payload"]
                    break
                except (FileNotFoundError, ConnectionRefusedError):
                    assert time.monotonic() < end, "socket unavailable"
                    threading.Event().wait(0.025)
            assert state["route"] == "unknown" and state["device"] is None, state
            assert state["effects_available"] == (base / "libomadsp_fx.so").is_file()
            assert not request("profile.assign", preset="Flat", key="node:test")["ok"]
            if first:
                cli("preset", "import", source, "Local")
                cli("preset", "import", source, "Local", ok=False)
                exported.write_text(cli("preset", "export"))
                preset = json.loads(exported.read_text())
                assert preset["name"] == "Local" and preset["parametric"][0]["g"] == 2
                assert "device" not in preset
                cli("preset", "import", exported, "Copy")
                changed = request("effects.set", stereo={"mono": True})
                assert changed["ok"] == state["effects_available"], changed
                assert not request("effects.set", stereo={"width": 80})["ok"]
            else:
                assert state["preset"] == "Copy", state
                assert state["working"]["stereo"]["mono"] == state["effects_available"]
                assert {"Local", "Copy"} <= {p["name"] for p in state["presets"]}
                with socket.socket(socket.AF_UNIX) as oversized:
                    oversized.settimeout(4)
                    oversized.connect(path)
                    oversized.sendall(b" " * 65536 + b'{"v":1,"id":2,"type":"state.get"}\n')
                    with oversized.makefile() as stream:
                        try:
                            for line in stream:
                                assert "id" not in json.loads(line)
                        except ConnectionResetError:
                            pass
                Path(path).rename(path + ".moved")
                Path(path).write_text("unrelated")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=6)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
                raise
            assert proc.returncode == 0, proc.returncode
            if not first:
                assert Path(path).read_text() == "unrelated"
    print("Offline daemon, CLI, import, export, effects and restart passed")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="omadsp-test-") as temp:
        check(sys.argv[1], Path(temp))
