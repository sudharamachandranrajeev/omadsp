"""Create a private portable build without including settings, logs or test binaries."""
from hashlib import sha256
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

here = Path(__file__).resolve().parent
out = here.parent / "target/w2"
app = out / "app"
archive = out / "OmaDSP-W2-Windows-x64-preview.zip"
files = [
    "OmaDSP.exe", "oma_preview.dll", "flutter_windows.dll",
    "LICENSE.windows_flutter.md", "LICENSE.engine.txt",
    "data/icudtl.dat", "data/app.so",
]
files += ["data/flutter_assets/" + name for name in (
    "AssetManifest.bin", "FontManifest.json", "NativeAssetsManifest.json",
    "NOTICES.Z", "fonts/MaterialIcons-Regular.otf",
    "packages/material_ui/shaders/ink_sparkle.frag",
    "shaders/ink_sparkle.frag", "shaders/stretch_effect.frag",
)]
for name in files:
    path = app / name
    if path.resolve() != path or not path.is_file() or not path.stat().st_size:
        raise ValueError(name)
with ZipFile(archive, "w", ZIP_DEFLATED) as bundle:
    for name in files:
        bundle.write(app / name, name)
    bundle.write(here / "W2.md", "W2.md")
with ZipFile(archive) as bundle:
    if bundle.testzip() is not None or bundle.namelist() != files + ["W2.md"]:
        raise ValueError("Archive verification failed")
digest = sha256(archive.read_bytes()).hexdigest()
(out / "SHA256SUMS").write_text(f"{digest}  {archive.name}\n", encoding="ascii")
print(f"Verified {len(files)+1} files, SHA256 {digest}")
