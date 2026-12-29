# L4 · Profiles and effects

The user approved autonomous continuation after L3 and deferred audio and Omarchy testing. Changes are in Linux-L0. The local test build includes the L5 packaging version 0.9.0.

## Controls

- Use **Profiles & effects** to remember a saved preset for the displayed output. Clear it with **Forget profile**. Output identifiers stay in local profiles.json. A Bluetooth address or stable node name identifies the output. Unstable numeric IDs cannot be assigned. Multiple jacks on one node may share a profile.
- A reported default can have an assignment. Recall waits for a confirmed link. Unsaved edits take priority. The daemon rejects a stale device key. Forget the assignment before deleting or renaming a referenced preset.
- **Import** accepts schema-1 JSON or local AutoEq ParametricEQ text with PK, LS/LSC and HS/HSC filters. It creates a new preset and applies it if there are no unsaved changes. **Copy JSON** exports the working settings. No network catalogue is fetched. The CLI accepts `omadsp preset import FILE NAME` and `omadsp preset export`. Export prints JSON to standard output.
- **Edit effects** stages edits until **Apply effects**. The optional local LADSPA module handles balance, width, mono, headphone crossfeed, stereo externalisation, room reverb, compression and approximate RMS leveling before the limiter. The response curve shows EQ only. Levels are not calibrated LUFS. Virtual 7.1, custom HRTF, custom crossfeed and impulse responses remain inactive. The daemon preserves those settings. A module discovered on disk does not prove PipeWire loaded it.
- The device rate is shown only if reported by the device. No unproven rate, codec, bit depth, dither, resampling or bit-perfect controls are exposed. Extra output targeting remains experimental. App routing, simultaneous outputs and automatic Paattu double-EQ prevention are pending. Keep only one equalizer active during comparison.

## Ubuntu WSL checks

The final combined build passed 102 Rust tests with `cargo test --workspace --locked --offline`, workspace formatting, Clippy for all targets with warnings denied, and a release build. Flutter analysis, 19 widget/client tests and the release build passed. Tests include stale device changes, local preset import, unsupported settings, linked routes, damaged settings, backup collisions, symlinks and protection of newer schemas.

Six ctypes plugin checks passed with the built module, including flat/bypass identity for that module alone, crossfeed, reflections, reverb, stereo matrix, dynamics, nonfinite input and sample rates. The effects engineer also ran these with undefined-behavior sanitization. The model checks sampled AutoEq responses at three rates. These checks do not establish full-chain accuracy.

`python3 -IB tests/offline_session.py BUNDLE` ran with the real binaries, an isolated temporary home and an empty PipeWire client module list. NoServer is expected. It checks CLI import, duplicate rejection, export, effects availability, restart, oversized IPC requests and a replacement file at the socket path. It passed both with the module and without. L4 previews used Xvfb and the actual daemon with processing off.

Engineering agents worked on separate copies for profiles, effects and packaging. An independent reviewer verified corrections for backup loss, newer schemas, managed markers, stale assignments, request limits, reply IDs, socket cleanup and module lookup. Native host loading, audible results, device switches and latency remain UNVERIFIED.

Checkpoint complete
