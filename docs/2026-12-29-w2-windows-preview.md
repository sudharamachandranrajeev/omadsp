# Windows W2 validation · 29 December 2026

The user approved Windows work with the isolated W1 backend while Linux and Omarchy acceptance remain pending. Work took place in Linux-L0 on phase1-daemon with existing changes. Repo was left alone. The local unsigned artifact is `target/w2/OmaDSP-W2-Windows-x64-preview.zip` (12,458,476 bytes).

SHA-256 `a9fdb387283138a5e3ccb9fdf8679b2db5a25c3f683ee7ce25f570f4e4addef2`

## What runs

The shared Flutter studio selects the preview client on Windows. Presets, EQ, per-simulation profiles and local settings run in Dart. The W2 DLL processes synthetic stereo buffers through W1 in the app process at 44.1, 48 and 96 kHz. Each measurement starts a fresh numerical probe. Exiting ends processing. Meters cannot report Windows playback. The graph displays the configured filters during bypass.

The native host supplies tray commands and launch flags. Discovery accepts an injected enumerator in its test executable only. The preview has no physical endpoints. It leaves sign-in, driver and audio settings unchanged. See [the preview guide](../windows/W2.md).

## Reproduction and evidence

1. With Ubuntu WSL Flutter 3.50.4 on PATH and the locked packages cached, run `bash windows/prepare-w2.sh` from the project root. The script verifies the matching Windows runtime, uses a fresh working directory and produces the Windows kernel and assets. `flutter analyze --no-pub` reported no issues. `flutter test --no-pub --reporter expanded` passed 30 tests, including device recall, Rust reference coefficients, file protection, retry, discard and both layouts at 464 × 520. See `target/w2/flutter-tests.log`.
2. In PowerShell run `.\windows\build-w2.ps1 -Tools $llvmBin` with the existing W1 header cache. Set `$llvmBin` to the trusted portable LLVM-MinGW bin directory. Eight W1 groups, four bridge groups, two fake discovery groups and two hidden Windows self-tests passed. The W1 DLL retained SHA-256 `2e43584cd44a9ae53aa71133ec8d4f45415318f711507f6a7242611cb955b56b`. See `target/w2/native-tests.log`.
3. In WSL run `python3 windows/package-w2.py`. All 16 entries passed archive verification. After fresh extraction, `OmaDSP.exe --self-test` and `OmaDSP.exe --self-test --quick` both returned 0. Both test synthetic bypass and a 6 dB cut at all three rates. They skip tray installation and user settings.
4. The shared Linux client also built with `flutter build linux --release --no-pub` in Ubuntu. The final Windows-only profile label was clarified after that Linux build. No audio tests ran.
5. Two engineering agents worked in separate scratch directories on discovery, native processing and the model. Independent review identified save failures, launch races, tray sequencing, DPI sizing and misleading status. Follow-up review found no blockers for isolated mode. Visual review confirmed actual Windows icons and chart labels in a temporary instrumented build. The compact subtitle was subsequently clarified and retested. The capture code is absent from the package.

## UNVERIFIED and deferred

- Actual tray clicks, Explorer restart, multi-monitor DPI transitions, sign-in launch and Windows filesystem integration. Launch flags are available without an automatic sign-in entry.
- Real endpoint enumeration, driver compatibility, registration, signing, rollback, audio quality and continuity after UI exit. Keep physical routing disabled pending separate integration work. Shared, exclusive and offloaded playback all remain unverified.
- Linux live audio and Omarchy acceptance. No distribution or Android work in this phase.

Checkpoint complete
