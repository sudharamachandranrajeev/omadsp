# W3 · Windows 11 endpoint integration

Development source for x64 Windows 11 build 22621 or newer. No driver is installed by building or running the tests. The native endpoint effect, controller and desktop app are separate binaries. Real Windows activation and playback remain **UNVERIFIED**.

## Offline build

1. Use the pinned SDK header cache and trusted LLVM-MinGW tools described in the [W1 validation notes](2026-12-29-w1-windows-validation.md). Run `windows/build.ps1` first to verify headers. The native-only command is `./windows/build-efx.ps1 -Tools $env:OMADSP_LLVM_BIN`.
2. In Ubuntu WSL with the W2 Flutter toolchain, run `python3 -B windows/driver/test_driver.py -v` and `bash windows/prepare-w2.sh --efx`. The script runs analysis and both Flutter test configurations before building the Windows bundle.
3. In PowerShell run `./windows/build-w2.ps1 -Tools $env:OMADSP_LLVM_BIN -Efx`. This repeats W1 and preview checks, runs the native EFX and controller tests and exercises both app sizes with synthetic input. The unsigned endpoint DLL is in `target/w3/OmaDSP-EFX.dll`. The studio and adjacent control helper are under `target/w3/app`. Omitting the EFX options builds the isolated W2 app.

## Behavior

On a provisioned system, open **Windows output**, choose **Find outputs**, select an active render ID, then choose **Apply EQ** or **Bypass**. Applying captures the current editor settings. Later edits and preview power, meters and A/B controls affect the simulation only. Reapply to update Windows. Editor presets use the local app data folder under `OmaDSP/W3`. The Windows effect reads its own per-user, per-output store and does not require the studio to remain open.

The helper rechecks the exact active output before writing. It never redirects a stale selection to the default. A successful commit confirms storage only. The controller passes the endpoint ID as a process argument, which local process inspection can reveal. Coefficients travel through standard input.

The versioned 8,240-byte payload carries stereo preamp, EQ and tone at 44.1, 48 and 96 kHz. The APO accepts stereo float32 with matching formats. It bypasses absent or malformed settings, honors Windows enhancement and effect switches, and refreshes settings when a graph relocks. Three fixed slots transfer validated plans at buffer boundaries. There is no file access, COM call, waiting or allocation in the render loop. Coefficient changes reset filter history and may produce a transient. Check this on hardware.

## Deployment boundary

Follow the [driver input review](../windows/driver/DRIVER.md). The templates deliberately lack a selected hardware model and publisher. An incorrect extension could displace manufacturer effects or speaker protection for every matching device. Treat that as a serious risk. Stop if the existing graph is occupied or unknown. Verify driver ownership, recovery and every matching endpoint before targeting a model. No generic registry attachment is provided.

Still required are the hardware review, WDK and MSIX validation, package assets, restricted capability approval, trusted signatures, installation and rollback tests. Verify settings persistence, bypass after restart, changes during idle playback, clipping, dropouts, hotplug and sleep. Check multiple shared-mode apps independently. Exclusive, raw, offload, multichannel and protected playback are unverified. No claim of universal device coverage is made.

Microsoft references for [APO settings and notifications](https://learn.microsoft.com/en-us/windows-hardware/drivers/audio/windows-11-apis-for-audio-processing-objects) and the [endpoint enhancement switch](https://learn.microsoft.com/en-us/windows/win32/coreaudio/pkey-audioendpoint-disable-sysfx).
