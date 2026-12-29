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

## Remaining validation

1. In a separately authorized Windows driver environment, check both packages with
   WDK InfVerif and Inf2Cat. Confirm the protected audio signing requirements and
   run the relevant HLK tests. Keep Windows signature enforcement enabled.
2. For the hardware support app, supply a verified publisher identity in
   `AppxManifest.xml.in`, the three referenced PNG assets, the studio and its runtime
   files and the adjacent console helper. Validate the resulting AppxManifest.xml
   with the Windows packaging tools. The restricted capability requires review.
3. On an approved disposable target, verify engine loading, settings persistence,
   bypass and removal. Compare original effects, enhancement settings, audio
   routing and playback after rollback. Shared, exclusive and offload paths all
   require separate testing.

Microsoft documents [CAPX settings and capabilities](https://learn.microsoft.com/en-us/windows-hardware/drivers/audio/windows-11-apis-for-audio-processing-objects),
[component registration](https://github.com/microsoft/Windows-driver-samples/blob/main/audio/sysvad/TabletAudioSample/ComponentizedApoSample.inx),
[extension interfaces](https://github.com/microsoft/Windows-driver-samples/blob/main/audio/sysvad/TabletAudioSample/ComponentizedAudioSampleExtension.inx)
and [AddReg flags](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/inf-addreg-directive).
