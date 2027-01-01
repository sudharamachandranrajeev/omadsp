"""Synthetic, offline INF and controller manifest checks. No driver APIs."""

import json
from pathlib import Path
import re
import tempfile
import unittest

import generate


FIXTURE = {
    "hardware_id": r"HDAUDIO\FUNC_01&VEN_FFFF&DEV_FFFF&SUBSYS_FFFFFFFF&REV_FFFF",
    "topology_reference": "TestRenderTopology",
    "render_node": "speaker",
    "all_matching_devices_reviewed": True,
    "single_render_endpoint": True,
    "stereo_float_verified": True,
    "rollback_verified": True,
    "existing_fx_keys": [],
}


class DriverTests(unittest.TestCase):
    def setUp(self):
        self.review = json.dumps(FIXTURE)
        files = generate.render(self.review)
        self.component = files[Path("component/OmaDSP-EFX.inf")].decode("ascii")
        self.extension = files[Path("extension/OmaDSP-Extension.inf")].decode("ascii")

    def test_package_pair(self):
        for text in (self.component, self.extension):
            self.assertIn("[Models.NTamd64.10.0.1..22621]", text)
            self.assertIn('{34440435-4410-4E8B-9FDC-0B6032E9C2CC}', text)
            self.assertNotRegex(text, r"@|(?<!\r)\n|HKLM|HKCU|HKCR|DelReg|RunPreSetupCommands")
            tokens = set(re.findall(r"%([^%]+)%", text))
            names = set(re.findall(r"^(\w+) =", text.split("[Strings]")[1], re.M))
            self.assertFalse(tokens - names - {"13"})
        self.assertIn("Class = AudioProcessingObject", self.component)
        self.assertIn("Class = Extension", self.extension)
        child = self.extension.split("ComponentIDs = ")[1].splitlines()[0]
        self.assertIn("SWC\\" + child + "\r\n", self.component)
        self.assertIn("Payload = 13", self.component)
        self.assertIn(r"%13%\OmaDSP-EFX.dll", self.component)
        self.assertIn("Flags,0x00010001,0x0000000F", self.component)
        self.assertIn("OmaDSP-EFX.dll = SignatureAttributes.PETrust", self.component)
        self.assertIn("[SignatureAttributes.PETrust]\r\nPETrust = true", self.component)
        self.assertEqual(self.extension.count(FIXTURE["hardware_id"]), 1)
        self.assertIn('Reference = "TestRenderTopology"', self.extension)
        self.assertIn(generate.NODES["speaker"], self.extension)

    def test_effect_isolation(self):
        self.assertIn("{368FFF89-79FE-41D5-98B5-35938DC9ABDD}", self.extension)
        self.assertIn("{D04E05A6-594B-4FB6-A80D-01AF5EED7D1D},7", self.extension)
        self.assertIn("{D3993A3F-99C2-4402-B5EC-A92A0367664B},7", self.extension)
        self.assertEqual([line for line in self.extension.splitlines() if line.startswith("HK")], [
            r"HKR,FX\0,%EndpointEffect%,0x00000002,%ClassId%",
            r"HKR,FX\0,%StreamingModes%,0x00010002,%DefaultMode%",
            r"HKR,FX\0\%Context%,%Association%,0x00000002,%RenderNode%",
            r"HKR,FX\0\%Context%\User,,0x00000010",
        ])

    def test_usb_headphones(self):
        target = dict(FIXTURE, hardware_id=r"USB\VID_FFFF&PID_FFFF&REV_FFFF&MI_FF",
                      render_node="headphones")
        output = generate.render(json.dumps(target))[Path("extension/OmaDSP-Extension.inf")]
        self.assertIn(generate.NODES["headphones"].encode("ascii"), output)

    def test_refuse_incomplete_ambiguous_or_occupied(self):
        for field in FIXTURE:
            missing = FIXTURE.copy()
            del missing[field]
            with self.subTest(missing=field), self.assertRaises(ValueError):
                generate.render(json.dumps(missing))
        for key in generate.CHECKS:
            for value in (False, None, 1, "true", ["OEM composite effect"]):
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    generate.render(json.dumps(dict(FIXTURE, **{key: value})))
        for review in ("null", "{}", self.review[:-1] + ', "existing_fx_keys":[]}',
                       self.review[:-1] + ', "skip_checks":true}'):
            with self.assertRaises(ValueError):
                generate.render(review)

    def test_refuse_unsafe_fields(self):
        for field, values in {
            "hardware_id": ["*", "USB\\Class_01", "PCI\\VEN_AAAA",
                            "USB\\VID_FFFF&PID_FFFF", FIXTURE["hardware_id"] + ",x", None],
            "topology_reference": ["", "..", "%13%", "Bad\n[Version]", "x,y", "a" * 65, 4],
            "render_node": ["any", "capture", {}, "microphone"],
        }.items():
            for value in values:
                with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                    generate.render(json.dumps(dict(FIXTURE, **{field: value})))

    def test_reproducible_and_no_overwrite(self):
        with tempfile.TemporaryDirectory(dir=generate.ROOT) as temp:
            target = Path(temp) / "test.json"
            out = Path(temp) / "inputs"
            for invalid in ("[", " " * 4097, json.dumps(dict(FIXTURE, existing_fx_keys=["FX"]))):
                target.write_text(invalid, encoding="ascii")
                with self.assertRaises(ValueError):
                    generate.generate(target, out)
                self.assertFalse(out.exists())
            target.write_text(self.review, encoding="ascii")
            generate.generate(target, out)
            with self.assertRaises(FileExistsError):
                generate.generate(target, out)
            self.assertEqual({p.relative_to(out): p.read_bytes() for p in out.rglob("*") if p.is_file()},
                             generate.render(self.review))

    def test_controller_manifest(self):
        # Match the reviewed template exactly, including the two executables,
        # hidden helper, absent execution alias and restricted capabilities.
        # Never interpret XML declarations or expand entities in a checkout.
        expected = r'''<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
         xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
         xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
         IgnorableNamespaces="uap rescap">
  <Identity Name="OmaDSP.Control.5bd7157abdab43a5" Publisher="@PUBLISHER@"
            Version="1.0.0.0" ProcessorArchitecture="x64"/>
  <Properties>
    <DisplayName>OmaDSP</DisplayName>
    <PublisherDisplayName>OmaDSP</PublisherDisplayName>
    <Logo>Assets\StoreLogo.png</Logo>
  </Properties>
  <Dependencies>
    <TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.22621.0" MaxVersionTested="10.0.22621.0"/>
  </Dependencies>
  <Resources>
    <Resource Language="en-us"/>
  </Resources>
  <Applications>
    <Application Id="Studio" Executable="OmaDSP.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="OmaDSP" Description="OmaDSP studio"
         Square150x150Logo="Assets\Logo150.png" Square44x44Logo="Assets\Logo44.png"
         BackgroundColor="transparent"/>
    </Application>
    <Application Id="Control" Executable="OmaDSP-Control.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="OmaDSP Control" Description="OmaDSP endpoint controls"
         Square150x150Logo="Assets\Logo150.png" Square44x44Logo="Assets\Logo44.png"
         AppListEntry="none" BackgroundColor="transparent"/>
    </Application>
  </Applications>
  <Capabilities>
    <rescap:Capability Name="runFullTrust"/>
    <rescap:Capability Name="audioDeviceConfiguration"/>
  </Capabilities>
</Package>
'''
        with (generate.ROOT / "AppxManifest.xml.in").open("rb") as source:
            data = source.read(8193)
        self.assertLessEqual(len(data), 8192)
        self.assertEqual(data.decode("utf-8").replace("\r\n", "\n"), expected)


if __name__ == "__main__":
    unittest.main()
