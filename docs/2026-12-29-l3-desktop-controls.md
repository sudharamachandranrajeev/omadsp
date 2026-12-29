# L3 · Desktop controls · 0.5.0

Working tree Linux-L0. The original checkout and desktop preferences were left alone. The two approved changes are recorded under target/L3.patch and target/L3-bypass.patch.

- Start omadsp-desktop --quick or use Ctrl+K to switch views. Ctrl+P toggles power, Ctrl+B toggles bypass, Ctrl+Up and Ctrl+Down adjust preamp and Escape returns from compact view. The launcher and optional bindings live in integrations/desktop.
- integrations/omarchy/brahma.omadsp provides a bar widget and panel. Left click opens controls, right click toggles power, middle hold temporarily bypasses, wheel adjusts preamp. A socket disconnect releases only that client's temporary hold. The indicator reports overload, not limiter activity.
- Ubuntu WSL passed cargo test --workspace --offline --locked (87), cargo fmt --all -- --check, workspace Clippy with warnings denied and release build. Flutter analyze, flutter test (14) and flutter build linux --release passed. The compact release preview used a simulated socket in Xvfb.
- desktop-file-validate, integrations/tests/check_bindings.py with the built CLI, qmllint on the controller and controls, qmltestrunner on tst_controls.qml and check_shell.py passed. Shell types were simulated for all four edges. See target/L3-quick.png and target/L3-panel.png.
- Local test archive target/OmaDSP-0.5.0-linux-x64.tar.gz has SHA-256 78fd5e0485cad4457445b165b5b3a07ccc492cd49c9d1954c097b5a2ebe61a90.

UNVERIFIED on Omarchy are native panel placement, theme switching, restart during hold and real audio. Check GNOME and KDE launchers and shortcuts on their respective desktops. Proceed with offline profiles and packaging under the user's autonomous approval. No publication.

Checkpoint complete
