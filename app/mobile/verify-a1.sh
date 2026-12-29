#!/usr/bin/env bash
# Run from a Linux-native checkout with Flutter on PATH and ANDROID_HOME set.
set -euo pipefail
cd "$(dirname "$0")"
export OMADSP_RUST_MODEL="${OMADSP_RUST_MODEL:-../../crates/omadsp-core/src/model.rs}"
sdk="${ANDROID_HOME:?}/build-tools/36.0.0"
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter build apk --release --no-pub --target-platform android-arm,android-arm64,android-x64
(cd android && ./gradlew --max-workers=2 --no-watch-fs :app:testDebugUnitTest)
apk=build/app/outputs/flutter-apk/app-release.apk
"$sdk/apksigner" verify --verbose "$apk"
"$sdk/aapt" dump badging "$apk" > build/a1-manifest.txt
"$sdk/aapt" dump xmltree "$apk" AndroidManifest.xml >build/a1-tree.txt
"$sdk/dexdump" "$apk" >build/a1-dex.txt
python3 - <<'PY'
from pathlib import Path
from xml.etree import ElementTree
from zipfile import ZipFile
root = Path("build")
report = next(root.glob("app/test-results/testDebugUnitTest/*SessionRackTest.xml"))
suite = ElementTree.parse(report).getroot()
assert int(suite.get("tests")) >= 10
assert all(suite.get(key) == "0" for key in ("errors", "failures", "skipped"))
print("Kotlin cases passed", suite.get("tests"))
app = "io.github.sudharamachandranrajeev.omadsp.mobile"
manifest = (root/"a1-manifest.txt").read_text()
tree = (root/"a1-tree.txt").read_text()
dex = (root/"a1-dex.txt").read_text()
assert "package: name='"+app+"'" in manifest
assert "sdkVersion:'26'" in manifest and "targetSdkVersion:'36'" in manifest
assert "android.permission.RECORD_AUDIO" not in manifest and "android.permission.INTERNET" not in manifest
for name in ("SessionService","SessionTile","MainActivity"):
    assert app+"."+name in tree and "L"+app.replace(".","/")+"/"+name+";" in dex, name
    print("Verified manifest and DEX", name)
with ZipFile(root/"app/outputs/flutter-apk/app-release.apk") as apk:
    assert apk.testzip() is None
    for abi in ("armeabi-v7a","arm64-v8a","x86_64"):
        for lib in ("libapp.so","libflutter.so"):
            assert apk.getinfo(f"lib/{abi}/{lib}").file_size > 0
        print("Verified Flutter libraries", abi)
PY
sha256sum "$apk"
