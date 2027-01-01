"""Offline tests of the development package layout. No Windows APIs or devices."""

from pathlib import Path
import struct
import tempfile
import unittest
import zlib

import app_layout as layout


def fake_runtime(app):
    for relative in layout.RUNTIME:
        path = app / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        data = bytearray(90)
        if path.suffix in (".exe", ".dll"):
            data[0:2] = b"MZ"
            data[60] = 64
            data[64:70] = b"PE\0\0\x64\x86"
            data[87] = 0x20 if path.suffix == ".dll" else 0
            data[88:90] = b"\x0b\x02"
        elif path.suffix == ".so":
            data[:6] = b"\x7fELF\x02\x01"
            data[18] = 0x3e
        path.write_bytes(data)


class LayoutTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.app = self.root / "app"
        self.out = self.root / "layout"
        fake_runtime(self.app)

    def check_png(self, png, size):
        self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")
        offset = 8
        for kind in (b"IHDR", b"IDAT", b"IEND"):
            length, tag = struct.unpack_from(">I4s", png, offset)
            self.assertEqual(kind, tag)
            data = png[offset + 8:offset + 8 + length]
            crc, = struct.unpack_from(">I", png, offset + 8 + length)
            self.assertEqual(zlib.crc32(tag + data), crc)
            offset += length + 12
            if kind == b"IHDR":
                self.assertEqual(struct.unpack(">IIBBBBB", data), (size, size, 8, 2, 0, 0, 0))
            if kind == b"IDAT":
                raw = zlib.decompress(data)
                self.assertEqual(len(raw), size * (1 + 3 * size))
                self.assertGreater(len(set(raw)), 16)
        self.assertEqual(offset, len(png))

    def test_layout(self):
        for unwanted in ("omadsp-preview.json", "data/flutter_assets/.last_build_id", "stray.dll"):
            (self.app / unwanted).write_bytes(b"private")
        layout.assemble(self.app, self.out)
        names = {p.relative_to(self.out).as_posix() for p in self.out.rglob("*") if p.is_file()}
        icons = {"Assets/Logo150.png": 150, "Assets/Logo44.png": 44, "Assets/StoreLogo.png": 50}
        self.assertEqual(names, set(layout.RUNTIME) | set(icons) | {"AppxManifest.xml"})
        self.assertEqual(len(names), 20)
        for name in layout.RUNTIME:
            self.assertEqual((self.out / name).read_bytes(), (self.app / name).read_bytes())
        for name, size in icons.items():
            self.check_png((self.out / name).read_bytes(), size)
        expected = layout.TEMPLATE.read_text(encoding="utf-8").replace("@PUBLISHER@", "CN=OmaDSP Development")
        self.assertEqual((self.out / "AppxManifest.xml").read_bytes(), expected.encode("utf-8"))
        with self.assertRaises(FileExistsError):
            layout.assemble(self.app, self.out)

    def test_bad_manifest(self):
        other = self.root / "template"
        for bad in (b"<!DOCTYPE x>", b"x" * 8200, layout.TEMPLATE.read_bytes().replace(b"Studio", b"Other")):
            other.write_bytes(bad)
            with self.assertRaises(ValueError):
                layout.assemble(self.app, self.out, other)
            self.assertFalse(self.out.exists())

    def test_broken_runtime(self):
        for relative in ("data/app.so", "OmaDSP.exe", "oma_preview.dll", "OmaDSP-Control.exe"):
            with self.subTest(relative):
                path = self.app / relative
                saved = path.read_bytes()
                path.write_bytes(b"invalid")
                with self.assertRaises(ValueError):
                    layout.assemble(self.app, self.out)
                self.assertFalse(self.out.exists())
                path.write_bytes(saved)
        (self.app / "data/icudtl.dat").unlink()
        with self.assertRaises(FileNotFoundError):
            layout.assemble(self.app, self.out)
        self.assertFalse(self.out.exists())

    def test_no_nested_output(self):
        with self.assertRaises(ValueError):
            layout.assemble(self.app, self.app / "layout")

    def test_no_linked_inputs(self):
        (self.app / "data").rename(self.app / "saved")
        try:
            (self.app / "data").symlink_to(self.app / "saved", target_is_directory=True)
        except OSError as exc:
            self.skipTest(f"test filesystem does not support symlinks: {exc}")
        with self.assertRaises(ValueError):
            layout.assemble(self.app, self.out)
        self.assertFalse(self.out.exists())


if __name__ == "__main__":
    unittest.main()
