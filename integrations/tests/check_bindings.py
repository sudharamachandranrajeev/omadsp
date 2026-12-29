"""Send every CLI command in the example bindings to a private socket."""
from pathlib import Path
from subprocess import Popen, PIPE
import json
import os
import shlex
import socket
import tempfile

base = Path(__file__).resolve().parents[1]
bindings = (base / "desktop/omadsp-bindings.conf.example").read_text().splitlines()
commands = [shlex.split(line.split(", exec, ", 1)[1]) for line in bindings if line.startswith("bind")]
assert commands.pop(0) == ["omadsp-desktop", "--quick"]
assert commands == [["omadsp","toggle"], ["omadsp","ab"], ["omadsp","preamp","--delta","0.5"],
                    ["omadsp","preamp","--delta","-0.5"]]
state = json.loads((base.parent / "app/flutter/test/snapshot.json").read_text())
expected = [("dsp.toggle", {}), ("dsp.abHold", {"hold": True}),
            ("preamp.set", {"delta": 0.5}), ("preamp.set", {"delta": -0.5})]
with tempfile.TemporaryDirectory(prefix="omadsp-keys-") as folder, socket.socket(socket.AF_UNIX) as server:
    path = folder + "/test.sock"
    server.bind(path)
    server.listen(1)
    server.settimeout(3)
    for cmd, (action, values) in zip(commands, expected, strict=True):
        with Popen(cmd, env={**os.environ,"OMADSP_SOCKET":path}, stdout=PIPE, stderr=PIPE) as proc:
            try:
                peer, _ = server.accept()
                with peer, peer.makefile("rb") as stream:
                    peer.settimeout(3)
                    for _ in range(2):
                        req = json.loads(stream.readline())
                        assert req["v"] == 1
                        answer = {"v":1,"id":req["id"],"ok":True}
                        if req["type"] == "state.get":
                            answer["payload"] = state
                        else:
                            assert req["type"] == action, req
                            assert all(req["payload"][k] == v for k,v in values.items())
                        peer.sendall((json.dumps(answer) + "\n").encode())
                        if req["type"] == action:
                            break
                    else:
                        raise AssertionError(action)
                _, errors = proc.communicate(timeout=3)
                assert proc.returncode == 0, errors
            finally:
                if proc.poll() is None:
                    proc.kill()
        print("PASS", action, values)
