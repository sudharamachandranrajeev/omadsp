# Windows 11 x64 endpoint package inputs

These are offline development templates for Windows 11 client build 22621 or later.
No hardware is selected by default. Nothing here discovers devices, installs drivers,
signs files, restarts audio or edits the registry. The app and driver packages
require separate signatures and validation.

## Offline checks

From the repository root in Ubuntu WSL, run `python3 -B windows/driver/test_driver.py -v`.
The tests use fictitious IDs and exercise both generation and refusal paths.
Keep review records and generated files private under ignored build output.

The generator accepts a local UTF-8 JSON object of at most 4096 bytes with exactly
the following fields. Only a driver integrator who has reviewed the matching base
driver, every applicable extension and the recovery procedure can supply this record.

| Field | Required evidence |
| --- | --- |
| `hardware_id` | One uppercase HDAUDIO function 01 ID with vendor, device, subsystem and revision, or USB VID, PID, revision and optional MI. Use a hardware ID from the base driver, never an endpoint ID or serial number. |
| `topology_reference` | Exact shared AUDIO and TOPOLOGY reference from that driver. ASCII letter first, then letters, digits, underscores or hyphens, 64 characters maximum. |
| `render_node` | `speaker` or `headphones` matching the physical bridge pin category. |
| `all_matching_devices_reviewed` | True only after checking all instances with this ID. The extension applies to every matching model. |
| `single_render_endpoint` | True only for a unique render endpoint on this topology with no capture or other pins affected. |
| `stereo_float_verified` | True only if the endpoint's engine formats are supported by the APO. |
| `rollback_verified` | True only with a tested recovery path to the original driver and effects. |
| `existing_fx_keys` | Empty array only. Review both interfaces, all associations and contexts, including composite effects and manufacturer processing. Unknown or occupied means stop. |

After that review, the offline command is `python3 -B windows/driver/generate.py --target target/review.json --out target/driver-inputs`.
The output directory must be new. Review both generated INFs. Put the matching
`OmaDSP-EFX.dll` beside the component INF during later packaging. Keep the extension
package separate. A single component identity links these packages. Reserve the
extension ID for this driver line and review identity ownership, dates and versions
before submission.

The extension associates the render node with the private CAPX context, creates
an empty User store and requests the default EFX streaming mode. The no-overwrite
flags protect individual existing values. They cannot detect another effect in a
different key or a stale review. A mismatched extension could interrupt playback
or defeat hardware protection. Recheck the actual driver state immediately before
deployment and after any driver change. Stop on any discrepancy.

## Reproduce the unsigned validation build

This path uses only the fictitious test model with vendor and device IDs FFFF.
Never install the fixture or reuse its review fields for a real endpoint.
There is no signing key or certificate in these packages. Keep generated files private.

Start with the [W3 desktop build](../../docs/2026-12-29-w3-windows-integration.md).
Rebuild the effect with `./windows/build-efx.ps1 -Tools $env:OMADSP_LLVM_BIN`.
The effect uses a narrow import library for the supported memcpy entry point.
Run all commands from the repository root with an unused staging directory.

In Ubuntu WSL run

```sh
python3 -B -m unittest discover -s windows/driver -v
mkdir -p target/w4/run
python3 -B windows/driver/stage_fixture.py --dll target/w3/OmaDSP-EFX.dll --out target/w4/run/fixture
python3 -B windows/driver/app_layout.py --app target/w3/app --out target/w4/run/layout
```

Use the official NuGet archives [Microsoft.Windows.WDK.x64 10.0.26100.6584](https://www.nuget.org/packages/Microsoft.Windows.WDK.x64/10.0.26100.6584)
and [Microsoft.Windows.SDK.BuildTools 10.0.26100.9457](https://www.nuget.org/packages/Microsoft.Windows.SDK.BuildTools/10.0.26100.9457).
The command below assumes the archives are saved under the indicated filenames.
The script checks their NuGet SHA-512 digests and expands them locally.
The standalone Inf2Cat executable used in this run had an internal Microsoft
certificate chain that Windows could not validate. Package verification is separate
from executable trust. No certificate store changes are required or performed.

In PowerShell run

```powershell
./windows/driver/package.ps1 -WdkPackage target/w4/microsoft.windows.wdk.x64.nupkg -SdkPackage target/w4/microsoft.windows.sdk.buildtools.nupkg -Stage target/w4/run
```

The script runs InfVerif in Windows driver and WHQL modes, ApiValidator
against the WDK x64 UniversalDDIs list, and Inf2Cat for Windows 11 22H2 and
24H2 x64. MakeAppx packs and unpacks the development app. The publisher
is a development placeholder. Use the entire pipeline in a trusted local
directory. The recorded hashes detect accidental damage and do not
authenticate files against someone who can replace both data and hashes.

Finish in Ubuntu WSL

```sh
python3 -B windows/driver/finish.py --stage target/w4/run --build target/w3
cd target/w4/run/result
sha256sum -c SHA256SUMS
```

Only use a result after both commands pass. The ZIP contains the synthetic
component and extension packages. The companion MSIX includes the studio,
helper, runtime, licenses and icons. Neither output is ready for installation.

## Remaining validation on a reviewed hardware target

1. In a separately authorized Windows driver environment, check both packages with
   WDK InfVerif and Inf2Cat. Confirm the protected audio signing requirements and
   run the relevant HLK tests. Keep Windows signature enforcement enabled.
2. For the hardware support app, supply a verified publisher identity in
   place of the development publisher and update the reviewed template checks.
   Validate the resulting AppxManifest.xml
   with the Windows packaging tools. The restricted capability requires review.
3. On an approved disposable target, verify engine loading, settings persistence,
   bypass and removal. Compare original effects, enhancement settings, audio
   routing and playback after rollback. Shared, exclusive and offload paths all
   require separate testing.

Microsoft documents [CAPX settings and capabilities](https://learn.microsoft.com/en-us/windows-hardware/drivers/audio/windows-11-apis-for-audio-processing-objects),
[component registration](https://github.com/microsoft/Windows-driver-samples/blob/main/audio/sysvad/TabletAudioSample/ComponentizedApoSample.inx),
[extension interfaces](https://github.com/microsoft/Windows-driver-samples/blob/main/audio/sysvad/TabletAudioSample/ComponentizedAudioSampleExtension.inx)
and [AddReg flags](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/inf-addreg-directive).
