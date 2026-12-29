"""Read the same local preset with two trusted builds in a temporary home."""
import argparse
import os
from pathlib import Path
import tempfile

from check_lifecycle import settings
from package import digest, require


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("earlier", type=Path)
    parser.add_argument("current", type=Path)
    args = parser.parse_args()
    require(os.geteuid() != 0, "Run only as a regular account")
    require(digest(args.earlier / "bin/omadspd") != digest(args.current / "bin/omadspd"),
            "Two different daemon builds are required")
    with tempfile.TemporaryDirectory(prefix="omadsp-transition-") as tmp:
        work = Path(tmp)
        home = work / "home"
        home.mkdir()
        for i, build in enumerate([args.earlier, args.current, args.earlier, args.current]):
            base = build.resolve() / "bin"
            settings(base / "omadsp", base / "omadspd", home, work, create=i == 0)
            print("PASS", build.name, "preset and preamp", flush=True)
