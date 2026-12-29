#!/usr/bin/env bash
# Run in Ubuntu WSL with Flutter 3.50.4 and the locked packages cached.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/target/w2"
defines=()
if [[ ${1:-} == --efx ]]; then
  out="$root/target/w3"
  defines+=(--dart-define=OMADSP_EFX=true)
  mkdir -p "$out"
  if [[ ! -f "$out/engine.zip" && -f "$root/target/w2/engine.zip" ]]; then
    cp "$root/target/w2/engine.zip" "$out/engine.zip"
  fi
fi
flutter_root=$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")
engine=$(cat "$flutter_root/bin/cache/engine.stamp")
test "$engine" = 9cd60c2018612c4602571f959abc20236181c996 || { echo "Flutter engine mismatch"; exit 1; }
work=$(mktemp -d /var/tmp/omadsp-preview.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$out/app/data/flutter_assets"
cd "$work"
if [[ ! -f "$out/engine.zip" ]]; then
  curl -fsSL "https://storage.googleapis.com/flutter_infra_release/flutter/$engine/windows-x64-release/windows-x64-flutter.zip" -o engine.zip
  cp engine.zip "$out/engine.zip"
fi
echo "e2fc1d421180d52dbe50a3e95a5f5f1d8304d95964b98b2190a80dbe70114902  $out/engine.zip" | sha256sum -c -
unzip -oq "$out/engine.zip" -x "*.pdb" -d "$out/engine"
cp "$out/engine/"{flutter_windows.dll,LICENSE.windows_flutter.md} "$out/app/"
cp "$flutter_root/bin/cache/pkg/sky_engine/LICENSE" "$out/app/LICENSE.engine.txt"
cp "$flutter_root/bin/cache/artifacts/engine/linux-x64/icudtl.dat" "$out/app/data/"
cp -r "$root/app/flutter/"{lib,test,linux,pubspec.yaml,pubspec.lock,analysis_options.yaml,.metadata} .
flutter pub get --offline --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub --reporter expanded | tee "$out/flutter-tests.log"
if [[ ${1:-} == --efx ]]; then
  flutter test --no-pub --reporter expanded "${defines[@]}" | tee "$out/efx-tests.log"
fi
flutter build bundle --no-pub --release --target-platform windows-x64 "${defines[@]}"
kernels=(.dart_tool/flutter_build/*/app.dill)
[[ ${#kernels[@]} == 1 && -f ${kernels[0]} ]]
cp "${kernels[0]}" "$out/app.dill"
cp -r build/flutter_assets/. "$out/app/data/flutter_assets/"
