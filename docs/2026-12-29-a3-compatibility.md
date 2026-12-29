# Android A3 · Compatibility matrix

A2 is skipped at the user's request. Scope is validation of the existing independent Android build. No player modifications. Use the existing A1 APK as the device candidate, run isolated Flutter and JVM fixtures, and record physical checks separately. No Linux or Windows integration changes.

## Offline findings

The user explicitly deferred hardware testing. **Zero physical device and player combinations are certified.** This local report covers the unchanged 3.0.0-a1 source and the existing private APK with SHA-256 `7213b6257093684b2a737a6e3b34ac40217f0ecd8a2c26ba88996e63e88daaed`. No installation, external publication or player access occurred.

| Test environment | Scenario | Observed outcome |
|---|---|---|
| Kotlin fake players, two active sessions | One loses EQ control | PASS. The other stays active. A curve update reacquires the first. |
| Kotlin recycled session ID | Replacement player receives a late control callback and former owner's close | PASS. Replacement remains active. |
| Kotlin fake players, three sessions | Creation and update fail independently | PASS. Healthy player stays attached. A new open retries each failed player. |
| Kotlin fake sessions | Bypass, close, reconnect, enable | PASS. Only the current player receives the new curve. |
| Kotlin service lifecycle | Shutdown with one failed release followed by a restart | PASS. Remaining releases run and stale stop requests cannot stop the replacement. |
| Flutter simulated app lifecycle | Five minutes paused, external stop, resume | PASS. Zero status calls during pause and one refresh on resume. |
| Flutter platform channel | Rejected start, no player, loss, partial recovery | PASS. The UI distinguishes these states without automatically reapplying EQ. |
| Flutter platform channel | Delayed poll during bypass or channel disconnect | PASS. No overlapping polls. Retry reads the current state without starting the service. |
| Flutter recreated widget with retained fixture data | Save a named copy, bypass and reopen | PASS. Name, gains and bypass return without duplicate writes. Physical storage is unverified. |

One limitation remains when a player reuses the same session ID under the same package. A late close carrying those same identifiers is indistinguishable from a current close. The old-owner test only proves isolation when the owner changes. A later valid open can reconnect.

## Device matrix · deferred

| Player behavior to test | Device and route | Result |
|---|---|---|
| Announces open and close | Android 8–12, speaker and wired output | UNVERIFIED |
| Announces sessions with notification permission denied | Android 13+, speaker | UNVERIFIED |
| Recreates a session after an interruption | Android 14–16, Bluetooth disconnect and reconnect | UNVERIFIED |
| Uses its own equalizer or withholds sessions | Same device and route as a working control player | UNVERIFIED |
| Background playback under manufacturer restrictions | Physical phone, normal and restricted battery settings | UNVERIFIED |

For each future observation, log the APK digest, phone model, Android build, player and version, route, notification and battery policy, and date. Omit account, serial and device identifiers. Record announcement, EQ control and audible or measured response separately. Confirm bypass, competing EQ, interruption and recovery, stop from tile and notification, and saved settings after process restart. A changing status label alone cannot establish playback compatibility.

For battery checks, compare the same local track, player, volume, output, screen state and duration on an unplugged phone with the service stopped, listening in bypass and processing. Repeat in reverse order. Record elapsed time, starting and ending charge, interruptions and temperature changes. Report inconclusive runs separately. No power estimate follows from UI poll counts.

## Verification record

Ubuntu WSL baseline passed eight existing Flutter cases and built the ARM64 debug APK. In a prepared Linux-native checkout run `bash app/mobile/verify-a3.sh` with the A1 toolchain and dependencies cached. Set `OMADSP_RUST_MODEL` to the original Rust model file if testing an isolated copy. The script runs Flutter analysis and tests and Gradle `:app:testDebugUnitTest`, checking the two JVM suite reports for skips and failures. The final result was clean analysis, 13 Flutter and 15 JVM tests passed. The runner writes `app/mobile/build/a3/checks.txt`. This run's copy is `target/a3/checks.txt`. Initial fixes removed invalid awaits on synchronous fixture callbacks and handled Flutter's blank lines and process events in the test report.

Added this checkpoint, [the verification script](../app/mobile/verify-a3.sh), [Flutter cases](../app/mobile/test/compatibility_test.dart) and [Kotlin cases](../app/mobile/android/app/src/test/kotlin/io/github/sudharamachandranrajeev/omadsp/mobile/CompatibilityTest.kt). A development agent wrote the five Kotlin scenarios. The lead integrated and reviewed them, wrote the Flutter tests and runner, and verified all results. Approximately 1.19 GiB of temporary build data removed. No production source changes. Physical testing remains deferred by request.

Checkpoint complete
