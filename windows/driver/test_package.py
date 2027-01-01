"""Offline negative tests for fixture staging and archive verification."""
import hashlib
from pathlib import Path
import tempfile
import unittest
import zipfile

from finish import check_files, checked_catalogs, verify_archive
from stage_fixture import stage


class PackageTests(unittest.TestCase):
    def test_catalog_corruption(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            lines = []
            for name in ("component/omadsp-efx.cat", "extension/omadsp-extension.cat"):
                path = root / "fixture" / name
                path.parent.mkdir(parents=True)
                path.write_bytes(name.encode("ascii"))
                lines.append(hashlib.sha256(path.read_bytes()).hexdigest() + "  " + name)
            (root / "catalogs.sha256").write_text("\n".join(lines), encoding="ascii")
            self.assertEqual(len(checked_catalogs(root)), 2)
            path.write_bytes(b"damaged")
            with self.assertRaises(ValueError):
                checked_catalogs(root)

    def test_archive_and_inventory(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            path = folder / "sample.zip"
            with zipfile.ZipFile(path, "x") as archive:
                archive.writestr("sample", b"abc")
            verify_archive(path, {"sample": b"abc"})
            for bad in ({"sample": b"xyz"}, {"sample": b"ab"}, {}, {"extra": b"abc"}):
                with self.assertRaises(ValueError):
                    verify_archive(path, bad)
            check_files(folder, {"sample.zip"})
            (folder / "profile.json").write_bytes(b"{}")
            with self.assertRaises(ValueError):
                check_files(folder, {"sample.zip"})

    def test_reject_preview_and_corrupt_dll(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            for name in ("OmaDSP-W1.dll", "OmaDSP-EFX.dll"):
                path = folder / name
                path.write_bytes(b"not a PE image")
                with self.assertRaises(ValueError):
                    stage(path, folder / "out")
                self.assertFalse((folder / "out").exists())


if __name__ == "__main__":
    unittest.main()
