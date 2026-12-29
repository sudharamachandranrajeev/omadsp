"""Offline package tests using tiny, inert native binaries. No app or service is run."""

import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest

from package import HERE, TOOLS, WIDGET, compare, manifest


class PackageTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="omadsp-package-test-")
        self.addCleanup(self.tmp.cleanup)
        self.work = Path(self.tmp.name)
        self.bundle = self.work / "bundle"
        self.output = self.work / "output"
        for directory in ["bin", "desktop/lib", "desktop/data/flutter_assets",
                          "integrations/desktop", WIDGET]:
            (self.bundle / directory).mkdir(parents=True)
        self.fx = self.bundle / "bin/libomadsp_fx.so"
        self.desktop = self.bundle / "desktop/omadsp-desktop"
        subprocess.run(["cc", "-x", "c", "-", "-shared", "-fPIC", "-o", self.fx], check=True,
                       input=b'const char *ladspa_descriptor(unsigned long i){return "omadsp_fx_v1";}')
        subprocess.run(["cc", "-x", "c", "-", "-Wl,-rpath,$ORIGIN/lib", "-o", self.desktop],
                       check=True, input=b"int main(void){return 0;}")
        for name in ("bin/omadsp", "bin/omadspd", "desktop/lib/libapp.so",
                     "desktop/lib/libflutter_linux_gtk.so"):
            shutil.copyfile(self.desktop, self.bundle / name)
        for name in ("desktop/data/icudtl.dat", "desktop/data/flutter_assets/AssetManifest.bin",
                     "desktop/data/flutter_assets/NOTICES.Z", "integrations/desktop/omadsp-bindings.conf.example",
                     f"{WIDGET}/BarWidget.qml", f"{WIDGET}/Controls.qml", f"{WIDGET}/Controller.qml"):
            (self.bundle / name).write_text("fixture\n")
        (self.bundle / WIDGET / "manifest.json").write_text('{"id":"brahma.omadsp"}')
        (self.bundle / "integrations/desktop/test.desktop").write_text(
            "[Desktop Entry]\nType=Application\nName=Test\nExec=omadsp-desktop\nActions=Quick;\n"
            "[Desktop Action Quick]\nName=Quick\nExec=omadsp-desktop --quick\n")

    def build(self, target="deb", failure="", version="0.8.2"):
        result = subprocess.run(["bash", HERE / "build.sh", "bundle", "output", target],
                                cwd=self.work, env=dict(os.environ, OMADSP_VERSION=version),
                                text=True, capture_output=True)
        if failure:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(failure, result.stderr)
        else:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("Verified", result.stdout)

    def test_deb_and_existing_output(self):
        self.build()
        archive = self.output / "omadsp_0.8.2-1_amd64.deb"
        before = archive.read_bytes()
        self.build(failure="Output exists")
        self.assertEqual(archive.read_bytes(), before)
        extracted = self.work / "installed"
        subprocess.run(["dpkg-deb", "-x", archive, extracted], check=True)
        self.assertEqual({"usr"}, {item.name for item in extracted.iterdir()})
        self.assertEqual((extracted / "usr/lib/omadsp/libomadsp_fx.so").read_bytes(), self.fx.read_bytes())
        self.assertIn('exec /usr/lib/omadsp/desktop/omadsp-desktop "$@"',
                      (extracted / "usr/bin/omadsp-desktop").read_text())
        self.assertTrue((extracted / "usr/lib/systemd/user/omadspd.service").is_file())
        self.assertFalse(list(extracted.rglob("*.wants")))
        expected = manifest(extracted)
        (extracted / "usr/bin/omadsp").chmod(0o777)
        with self.assertRaisesRegex(ValueError, "usr/bin/omadsp"):
            compare(expected, extracted)

    def test_missing_effects_and_wrong_abi(self):
        self.fx.write_bytes(self.fx.read_bytes().replace(b"omadsp_fx_v1", b"omadsp_fx_v0"))
        self.build(failure="Incompatible effects module")
        self.fx.unlink()
        self.build(failure="Missing or empty input")
        shutil.copyfile(self.desktop, self.fx)
        self.build(failure="missing ladspa_descriptor")
        self.assertFalse(self.output.exists())

    def test_symlink_and_hidden_data(self):
        link = self.bundle / "desktop/data/unwanted"
        link.symlink_to(self.fx)
        self.build(failure="input link")
        link.unlink()
        (self.bundle / "desktop/data/.env").write_text("fixture")
        self.build(failure="hidden")
        self.assertFalse(self.output.exists())

    def test_invalid_version(self):
        self.build(version="../escape", failure="Expected OMADSP_VERSION")
        self.assertFalse(self.output.exists())

    def test_recipe_inputs(self):
        self.build(target="recipes")
        archive, = self.output.iterdir()
        subprocess.run(["tar", "-xf", archive], cwd=self.work, check=True)
        subprocess.run(["sha256sum", "-c", "SHA256SUMS"], cwd=self.work, check=True)
        self.assertIn("pkgver=0.8.2", (self.work / "PKGBUILD").read_text())
        self.assertIn("Version:        0.8.2", (self.work / "omadsp.spec").read_text())
        self.assertNotIn("@PAYLOAD", (self.work / "PKGBUILD").read_text())

    def test_portable(self):
        (self.bundle / "integrations/tests").mkdir()
        (self.bundle / "integrations/tests/local.txt").write_text("private")
        self.build(target="portable")
        archive, = self.output.iterdir()
        with tarfile.open(archive) as tar:
            self.assertTrue(all(m.uid == m.gid == 0 and not m.uname and not m.gname for m in tar))
            self.assertFalse(any("integrations/tests" in m.name for m in tar))
            self.assertEqual(tar.getmember("OmaDSP-0.8.2/bin/omadspd").mode, 0o755)
            self.assertEqual(tar.getmember(f"OmaDSP-0.8.2/{WIDGET}/Controls.qml").mode, 0o644)

    def test_private_paths(self):
        with (self.bundle / "bin/omadspd").open("ab") as binary:
            binary.write(b"/home/example/.cargo/registry")
        self.build(failure="Private build path")
        self.assertFalse(self.output.exists())

    def test_optional_ladspa(self):
        optional = self.bundle / "lib/ladspa"
        optional.mkdir(parents=True)
        shutil.copyfile(self.fx, optional / "fixture.so")
        self.build()
        archive, = self.output.iterdir()
        contents = subprocess.check_output(["dpkg-deb", "-c", archive], text=True)
        self.assertIn("usr/lib/ladspa/fixture.so", contents)

    @unittest.skipUnless(all(map(shutil.which, TOOLS["rpm"])), "Native RPM tools unavailable")
    def test_rpm(self):
        self.build(target="rpm")

    @unittest.skipUnless(all(map(shutil.which, TOOLS["arch"])), "Native Arch tools unavailable")
    def test_arch(self):
        self.build(target="arch")


if __name__ == "__main__":
    unittest.main(verbosity=2)
