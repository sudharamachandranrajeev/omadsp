# Linux package checks

These are unsigned x86-64 test builds. Use a regular Linux account, Python 3.11 or later, GNU tar, readelf and desktop-file-validate. Temporary work needs Linux file permissions. On WSL use the default Linux temporary directory. A mounted Windows folder is suitable for the bundle and final output.

Run from the repository root on a native Linux filesystem. Choose a separate output directory and a version matching the assembled build. The default version is 0.9.0. Before assembling the bundle, rebuild the Rust programs with paths remapped. The packager rejects private home paths in these binaries.

```sh
export RUSTFLAGS="--remap-path-prefix=$HOME=/build --remap-path-prefix=$PWD=/src/omadsp -C strip=symbols"
CARGO_BUILD_JOBS=2 cargo build --release --workspace --locked --offline
# Assemble the bundle as listed below with the new target/release programs.
python3 -B packaging/test_package.py
OMADSP_VERSION=0.9.0 bash packaging/build.sh target/bundle target/packages all
bash packaging/build.sh target/bundle target/packages portable
bash packaging/build.sh target/bundle target/packages recipes
```

Replace `all` with `deb`, `rpm` or `arch` to build one format. The fixture tests require a C compiler and dpkg-deb. They report missing RPM and Arch tooling as skips. The build itself fails if any requested tool is missing.

| Format | Required commands | What is checked |
| --- | --- | --- |
| Debian / Ubuntu | dpkg-deb | Extracted payload and complete control directory |
| Fedora | rpmbuild, rpm, rpm2cpio, cpio | Identity, root ownership, scriptlets, private Flutter dependency and extracted payload |
| Arch | makepkg, pacman, bsdtar, zstd, fakeroot | Identity, ownership, build metadata and extracted payload |

Ubuntu provides pacman in `pacman-package-manager`. The `portable` target builds a separate tarball with numeric root ownership and normalized file modes. It includes only runtime files and integration examples. Keep packages local until signing, dependency checks and native tests are complete.

Use `recipes` to produce a local archive with a checksum-pinned PKGBUILD, a versioned Fedora spec, a shared payload tar and SHA256SUMS. This checks shell syntax and re-extracts the payload for comparison. It does not run makepkg or rpmbuild. Native validation still requires the respective tools.

Supply a trusted release directory with these contents.

```text
bin/omadsp
bin/omadspd
bin/libomadsp_fx.so
desktop/omadsp-desktop
desktop/lib/
desktop/data/
integrations/desktop/
integrations/omarchy/brahma.omadsp/
lib/ladspa/*.so                         optional extra plugins
```

The builder checks ELF architecture, the desktop library search path, the effects module and launcher actions. Use a clean release bundle with no hidden files or links. The Arch recipe is a template. The builder pins the local payload checksum and version before invoking makepkg. Dependency installation is disabled. Each extracted package must match the staged file names, modes and SHA-256 digests. Existing outputs are preserved.

The CLI and launchers go in `/usr/bin`. The daemon and its private effects module are siblings under `/usr/lib/omadsp`. The desktop bundle retains its own `lib` and `data` folders. The optional user unit is `omadspd.service`. No package script enables or starts it. The optional widget and example bindings live under `/usr/share/omadsp`. No package writes user configuration.

## Offline package transactions

Use only packages just built from trusted local sources. The commands below use temporary roots and separate package databases. They suppress dependency checks, omit live service activation and use a lower test version of the same payload. Never use the lower test version for distribution. Run as a regular user.

```sh
OMADSP_VERSION=0.8.99 bash packaging/build.sh target/bundle target/fixture all
for format in deb arch rpm
do
    python3 -B packaging/check_lifecycle.py target/fixture target/packages "$format"
done
python3 -B packaging/check_migration.py target/earlier-bundle target/bundle
```

The last command needs a separately extracted, trusted earlier bundle with its own bin directory. It checks a saved preset and preamp across two real app builds. It does not establish compatibility of effects that the old build lacks.

## Service lifecycle on a disposable target

These steps are for future approved native tests. The controller connects to an existing daemon. Installing a package leaves the user service disabled on a clean system.

1. Record the current output route, running services and device settings. Verify dependencies and use the target package manager to install the matching package. Keep the previous package available.
2. As the desktop user run `systemctl --user daemon-reload`, then `systemctl --user start omadspd.service`. Check `omadsp status --json` before opening **OmaDSP**. If disconnected, inspect `journalctl --user -u omadspd.service -b` locally. Enabling startup at login is optional and needs separate consent.
3. Before upgrading or rolling back, exit the controller and run `systemctl --user stop omadspd.service` for each active user. Confirm the service and its filter child have stopped and the original route is restored. Preserve a private backup of the OmaDSP configuration and state under the user's XDG directories. Do not proceed if the route is wrong.
4. Replace the package using the target package manager. Repeat step 2. Check the version, assigned preset, bypass and restored audio route. Older software may discard newer settings on save. Keep the backup intact.
5. Before removing the package, stop the service as in step 3. If startup was enabled for this test, run `systemctl --user disable omadspd.service` before uninstalling. Remove the package, reload user units and verify no test process, launcher or filter remains. Verify the saved settings are preserved. Do not delete user presets or change defaults.

## Before distribution

Require PipeWire 1.6.6 or newer, WirePlumber 0.5 or newer and LSP LV2. Confirm the target repositories provide these versions. Fedora splits out [the LV2 filter plugin](https://packages.fedoraproject.org/pkgs/pipewire/pipewire-module-filter-chain-lv2/fedora-45-updates.html). Arch includes it in [pipewire-audio](https://archlinux.org/packages/extra/x86_64/pipewire-audio/files/) and Debian in [libspa-0.2-modules](https://packages.debian.org/sid/amd64/libspa-0.2-modules/filelist).

Package extraction leaves distro compatibility unverified. Before release, resolve the project license and redistribution rights, complete independent review and run the required release checks. On each target use a disposable test system to check dependency resolution, clean install, launch, diagnostics, settings after restart, upgrade, downgrade and removal. Verify the original audio route after service stop, failure and removal. Record versions, checksums and outcomes separately for each target.
