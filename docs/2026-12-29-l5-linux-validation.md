# L5 · Linux 0.9.0 offline build

Status is unsigned, local and pre-release. On 2026-12-29 the user authorized Ubuntu packaging tools and autonomous offline L5 work. The working tree is Linux-L0 on phase1-daemon at 73dc58d9ffb0f8309a474347473dbe2b76e86e92 with uncommitted changes. No host installation of OmaDSP, system audio changes, live integration or publication took place. The original Repo is unchanged.

## Saved outputs

Use target/linux-0.9.0-l5 for the Arch package, RPM, Debian package, portable Linux x86-64 archive and packaging inputs. Check with `sha256sum -c SHA256SUMS` from that folder. See offline-checks.txt for results. The standalone archive contains bin, desktop and integrations. Extract on a Linux filesystem with normal Unix permissions. The effects module must be beside the daemon in a directory protected against writes by other users. The local package has no automatic service activation. See packaging/BUILD.md for requirements.

Keep the earlier target/linux-0.9.0 files private. Anyone receiving those files could read the local account name in archive ownership or embedded Rust source paths. The new Rust binaries were rebuilt with paths remapped and symbols stripped. Numeric root ownership and runtime-only portable files were verified. The checked home and Windows project paths were absent from extracted outputs. Arch .BUILDINFO retains random temporary build paths. This targeted review does not replace the publication scans.

The Debian build requires PipeWire at least 1.6.6, WirePlumber at least 0.5, LSP LV2, GTK 3 and glibc at least 2.39. The WSL host does not satisfy the live audio requirements. Do not treat successful extraction as proof of installability.

## Rebuild on a prepared Linux machine

Use the cached tools described in the L1–L4 reports. Start in a clean native Linux copy of Linux-L0 with no existing target/bundle. These commands create only local build outputs and use the existing tool caches.

```sh
set -eu
export CARGO_BUILD_JOBS=2 CMAKE_BUILD_PARALLEL_LEVEL=2
export RUSTFLAGS="--remap-path-prefix=$HOME=/build --remap-path-prefix=$PWD=/src/omadsp -C strip=symbols"
cargo build --release --workspace --offline --locked
(cd app/flutter && flutter pub get --offline --enforce-lockfile && flutter build linux --release --no-pub)
mkdir target/bundle
mkdir target/bundle/bin
cp target/release/omadsp target/release/omadspd target/bundle/bin/
cc -std=c11 -Wall -Wextra -Werror -pedantic -O2 -fPIC -shared -o target/bundle/bin/libomadsp_fx.so crates/omadsp-linux/fx/omadsp_fx.c -lm
cp -r app/flutter/build/linux/x64/release/bundle target/bundle/desktop
cp -r integrations target/bundle/
python3 -IB crates/omadsp-linux/fx/test_fx.py "$PWD/target/bundle/bin/libomadsp_fx.so" -v
python3 -IB tests/offline_session.py target/bundle
python3 -B packaging/test_package.py
bash packaging/build.sh target/bundle target/packages all
bash packaging/build.sh target/bundle target/packages portable
bash packaging/build.sh target/bundle target/packages recipes
```

## Results and remaining gates

- PASS · 102 Rust, 19 Flutter and six native effects checks. The CLI bindings passed again with the release binary. Visual review checked three Xvfb screenshots at 1240 × 820 including the disconnected device state. See the L3 and L4 reports for scope.
- PASS · Installed Ubuntu rpm, rpm2cpio, cpio, makepkg, zstd, libarchive-tools and pacman-package-manager. The first Arch build stopped because makepkg requires pacman even with dependency checks disabled. Added the missing tool to preflight. All 10 package tests passed with zero skips. The final build reused the earlier Flutter and effects outputs and rebuilt Rust. All three package formats matched 26 staged file hashes and modes. The five final checksums passed. A fresh independent reviewer checked the packaging changes, artifacts and logs.
- PASS · packaging/check_lifecycle.py verified isolated dpkg, pacman and rpm databases through install, upgrade, rollback and removal. The recorded versions were 0.8.99-1, 0.9.0-1 and 0.8.99-1. The lower package used the same payload for testing. The preset, preamp and unrelated user file were preserved. Dependency resolution was suppressed in these empty roots. No registered host packages or live services were changed by these tests.
- PASS · packaging/check_migration.py separately loaded one preset and its preamp using real L3, current, L3 and current daemons. The checks reject identical builds and equal package versions. The earlier build did not edit newer effects. From the scratch folder, `xvfb-run -a -s "-screen 0 1280x900x24" python3 -B "$r/packaging/check_desktop.py" audit/arch` checked the extracted Arch app's full and quick windows. Here r is the repository root. See packaging/BUILD.md for transaction commands.
- UNVERIFIED · On Omarchy first use an isolated null sink. Record the baseline, then check filter loading, bypass, limiter, response, overhead, latency, xruns, recovery and shell integration against the thresholds in Plans/2026-12-29-omadsp-build-plan.md. Keep real devices and changes to system settings separately authorized. Test USB, Bluetooth, extra outputs, per-app routing and Paattu coexistence. Check KDE and GNOME independently.
- UNVERIFIED · On disposable supported distro installations check install, launch, diagnostics, persistence, upgrade, rollback, service stop, removal and restoration of the original audio path. Confirm dependency availability and licensing before distribution. Windows W1 waits for Linux acceptance and Android A1 waits for Windows acceptance.

The autonomous continuation covered local build decisions. Review target/L4-L5.patch for the earlier implementation and target/L5-packaging.patch for this follow-up. Next verify dependency resolution and the service lifecycle on disposable supported systems. The WSL Ubuntu 24.04 repository candidates for PipeWire 1.0.5 and WirePlumber 0.4.17 fall below the required minimums. Keep audio and Omarchy checks deferred.

Checkpoint complete
