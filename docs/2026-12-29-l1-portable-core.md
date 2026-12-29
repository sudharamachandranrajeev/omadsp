# L1 · Portable core and Linux backend

2026-12-29 · Based on phase1-daemon at 73dc58d9ffb0f8309a474347473dbe2b76e86e92. L1 was approved with the live L0 audio gate explicitly deferred to Omarchy. No live sound tests, service changes or new packages in L1.

## Boundaries

- `omadsp-core` holds the schema-1 model, v1 messages, filter mathematics, curves and headroom. Serialized formats and calculations are unchanged.
- `omadsp-audio` defines the backend interface, feature list, desired settings, status, peak readings and recovery. The daemon applies only differences, in preset, A/B and power order. Bypass and power remain distinct. An implementation must not imply support for a stored effect it cannot run.
- `omadsp-linux` translates presets to LSP controls and PipeWire graph configuration and owns Unix file handling. The daemon still owns the PipeWire connection and processing loop. The Linux CLI retains its socket protocol.
- The shared preset in `tests/reference/left-peak.json` exercises a left-only 6 dB peak at 1 kHz with −1 dB manual preamp. Expected total preamp is −7 dB. The tests cover 44.1, 48 and 96 kHz and preservation of known, inactive effect settings. These are calculations and configuration checks. Physical output measurements are pending.

## Verification

Run on the Linux filesystem in Ubuntu WSL with the cached L0 tools. Keep UPDATE_GOLDEN unset. On the clean starting revision 81 tests passed. The initial split passed 85 tests.

Independent review identified that the default output and internal meter could be mistaken for a linked device. The approved correction in `crates/omadspd/src/device.rs` excludes the meter by its configured name. Backend status records linked, default fallback or unknown. A link alone does not guarantee audible processing. V1 clients retain the same message format. Review also corrected the moved golden test command.

Final run passed 86 tests (23 core, 1 backend, 21 Linux adapter and 41 daemon). All 76 files in the tested WSL copy matched the applied working files byte for byte before adding this report.

```bash
export PATH=/usr/lib/rust-1.91/bin:$PATH CARGO_BUILD_JOBS=2
unset UPDATE_GOLDEN
cargo test --workspace --locked --offline
cargo test --locked --offline -p omadsp-core -p omadsp-audio
cargo test --locked --offline -p omadsp-linux --test golden
cargo build --workspace --locked --offline
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --locked --offline -- -D warnings
```

The standalone portable suites passed 24 tests. The five Linux graph fixtures matched without regeneration. The debug binaries built, CLI version and daemon help returned normally, and an absent private socket produced expected exit code 2. Formatting and strict Clippy passed.

For each of x86_64-unknown-linux-gnu, x86_64-pc-windows-msvc and aarch64-linux-android, `cargo tree -p omadsp-audio --target TARGET --locked --offline` resolved the same portable dependencies. No Unix imports, PipeWire or Linux adapter dependency in the portable sources. Only Linux was compiled. No Windows or Android runtime compatibility claim.

## Changed files

- Workspace `Cargo.toml` and `Cargo.lock`. Only local package relationships changed.
- `crates/omadsp-core/{Cargo.toml,src/lib.rs,tests/portable.rs}`
- `crates/omadsp-audio/{Cargo.toml,src/lib.rs,tests/backend.rs}`
- `crates/omadsp-linux/{Cargo.toml,src/lib.rs,tests/reference.rs}`. Moved `src/{controls,graph,managed_file}.rs` and `tests/golden.rs` here from omadsp-core.
- `crates/omadspd/{Cargo.toml,examples/enginecheck.rs,src/{apply,engine,host,ipc,main,store}.rs}`
- `tests/reference/left-peak.json` and this report.

## Outstanding verification

On Omarchy check actual outputs, null and response measurements, switching, A/B, CPU, latency, xruns and recovery as planned. Obtain approval for live device changes or service restarts. The next development phase is L2, pending separate approval. No commit or publication.

Checkpoint complete
