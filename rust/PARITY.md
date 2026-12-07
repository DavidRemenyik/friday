# Parity with the Mac app

Friday for Windows and Linux is done when every row below passes on all three targets.
The rows are the Mac app's own selftests (`Sources/Friday/Selftest.swift`), under the same names:

```sh
FRIDAY_HOME=$(mktemp -d) friday --selftest <name>     # prints SELFTEST PASS|FAIL <name>
```

Status: `-` not started, `WIP`, `PASS`, `FAIL`, `N/A` (with the reason in Notes).

## Platform proofs (milestone 0)

Each risky platform part, proven on the real machines before anything is built on it.
Windows is Windows Server 2022 in a remote-desktop session; nothing has run on Windows 11 yet.
Linux rows were proven in private nested sessions on an Arch PC (Hyprland 0.55, KWin 6.7, NVIDIA);
only the island has also run on the live Hyprland screen.

The KDE desktop entry must carry `X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2` and
`X-KDE-Wayland-Interfaces=org_kde_kwin_fake_input`, with `Exec` pointing at the installed binary.

| Part | Windows | Hyprland | KDE | Notes |
|---|---|---|---|---|
| Island overlay window (transparent, on top, click-through) | PASS | PASS | PASS | Proven by `friday --selftest overlay` with real pixels and real clicks on Windows, in a nested Hyprland session, and on KDE in both `linux-session.sh kde` (`KWin::VirtualBackend`, NVIDIA OpenGL) and `linux-session.sh kde-nested` (`KWin::Wayland::WaylandBackend`, NVIDIA OpenGL) after passing `hide-caller-windows: false` to `org.kde.KWin.ScreenShot2`; on the live Hyprland screen with NVIDIA the island is drawn, transparent and leaves no pixels behind (live physical DRM Plasma session still to verify). NVIDIA needs `__NV_DISABLE_EXPLICIT_SYNC=1` (set at startup). |
| Talk key (right Ctrl down and up) | PASS | PASS | PASS | Windows: low-level hook, also reports another key pressed while held. Hyprland: its global-shortcut protocol, with the rule set at runtime and removed on exit (no config edit). KDE cannot report a bare right Ctrl without taking it from other apps, so its default is a normal shortcut (Pause, changeable) through KGlobalAccel, which registers without a dialog; press and release were proven with an injected F13. Right Ctrl on any desktop is an opt-in that reads the keyboard device (one admin step: a udev rule); that route is proven only against a pipe of real event records, never a real keyboard. |
| Screenshot | PASS | PASS | PASS | Windows: GDI capture, proven inside a remote-desktop session. Hyprland: screencopy through `grim`. KDE: KWin's screenshot interface, granted by the installed desktop entry and refused without it. |
| Read and write the focused text field | PASS | PASS | PASS | Windows: UI Automation. Linux: AT-SPI. Password fields are never read. |
| Clicks and typing | PASS | PASS | PASS | Windows: SendInput. Hyprland: virtual pointer and keyboard protocols. KDE: KWin's input interface for trusted apps, granted by the same desktop entry. Unicode typing on all three. |
| Microphone, speaker, echo removal | PASS | PASS | PASS | Echo removal: 46.7 dB offline on both systems (the Mac measures 25 to 44) and 44.16 dB live through the Windows virtual cable. Device input and output proven on Linux through PipeWire with virtual devices, and on Windows (Server 2022) through a virtual audio cable (VB-CABLE) on a VM with no sound hardware, not a real microphone and speaker. |
| On-device speech (Parakeet, Kokoro) | PASS | PASS | PASS | Kokoro speaks, Parakeet transcribes it back exactly (English). Parakeet's multilingual model has no Norwegian, as on the Mac. About 1 GB of models, downloaded on first use with a checksum. |

### Decision (milestone 0, 2026-12-07): go on all seven parts

Every part above passed on Windows, Hyprland and KDE, so building continues on all of them. Limits that stay open until the parity audit:
- Windows was Windows Server 2022 over remote desktop, not Windows 11 on hardware.
- Windows sound went through a virtual audio cable (VB-CABLE) on a VM without sound hardware: the audio path and echo canceller alignment are proven, a real microphone, speaker and room are not.
- Linux parts ran in private nested sessions on one Arch PC with NVIDIA; only the island has run on the live Hyprland screen, and no real Plasma login yet.

Evidence in `.omo/evidence/rust-port/`: overlay `m0-overlay/`; talk key `m0-talk/`; screenshot `m0-windows/`, `m0-linux/`, `m0-kde/`, `m0-kdepix/`; text field and input `m0-windows/`, `m0-linux/`, `m0-kde/`; audio and speech `m0-audio/`, `m0-winaudio/`.

## Selftests

| Selftest | Milestone | Windows | Hyprland | KDE | Notes |
|---|---|---|---|---|---|
| startup | Skeleton | - | - | - | |
| permissions | Skeleton | - | - | - | |
| secrets | Skeleton | PASS | PASS | PASS | Headless; backed by `friday_platform::SecretStore` (`FileSecretStore` owner-only JSON blob in data folder; OS keyrings come later in platform crates). Verified with `.selftest` suffix on macOS, Linux, and Windows. |
| sealed | Skeleton | PASS | PASS | PASS | Four live checks against Friday Cloud (the released gateway build is trusted; no digest, an unlisted digest and a server that does not attest are refused) and four checks against a local test server that need no network (released build trusted, unlisted digest refused, a changed TLS key after attestation refused, a rotation to a valid new key attested again). Each refusal must be seen by the test server within 5 s, so a timeout cannot pass as a refusal. |
| onboarding | Skeleton | - | - | - | |
| guide | Skeleton | PASS | PASS | PASS | |
| issue | Skeleton | - | - | - | |
| files | Skeleton | PASS | PASS | PASS | |
| audio | Voice | - | - | - | |
| live | Voice | PASS | PASS | - | Headless CLI against a local mock WebSocket gateway on macOS, Windows Server 2022, and Arch Linux (Hyprland host). One real, text-only Friday Cloud session also passed on macOS; no microphone or playback. |
| voice | Voice | PASS | PASS | - | Headless CLI (`AgentHandle` + real `LiveSession` against local mock WebSocket gateway) on macOS, Windows Server 2022, and Arch Linux (Hyprland host); KDE not run separately. One real, text-only Friday Cloud `AgentHandle` turn also passed on macOS (`tests/agent_real.rs`); no microphone or playback. |
| voice-preview | Voice | - | - | - | |
| push-to-talk | Voice | PASS | PASS | - | Headless CLI (`AgentHandle` + real `LiveSession` against local mock WebSocket gateway) on macOS, Windows Server 2022, and Arch Linux (Hyprland host); KDE not run separately. Covers cold hold released before `Ready`, deferred `audioStreamEnd`, mic-closed buffering, second hold, and tap close. |
| open-talk | Voice | PASS | PASS | - | Headless CLI (`AgentHandle` + real `LiveSession` against local mock WebSocket gateway) on macOS, Windows Server 2022, and Arch Linux (Hyprland host); KDE not run separately. Covers open conversation, hold staying open, key-up speech, and tap close. |
| end-mid-turn | Voice | PASS | PASS | - | Headless CLI (`AgentHandle` + real `LiveSession` against local mock WebSocket gateway) on macOS, Windows Server 2022, and Arch Linux (Hyprland host); KDE not run separately. Ends on `FirstSound` before `TurnComplete` and verifies partial exchange recording. |
| talk-over | Voice | PASS | PASS | - | Headless CLI (`AgentHandle` + real `LiveSession` + scripted `TalkOverTranscriber` against local mock WebSocket gateway) on macOS, Windows Server 2022, and Arch Linux (Hyprland host); KDE not run separately. Covers pure `talks_over`/`sounds_like` rules, two-hop confirmation, interruption, trailing-audio drop, held-audio replay, and tool cancellation (`tests/agent_talk_over.rs`). |
| wake | Voice | PASS | PASS | - | Headless on Windows and the Arch/Hyprland host; synthetic Kokoro PCM through Silero/Parakeet. macOS reports FAIL with a missing-model diagnostic. |
| dictation | Voice | - | - | - | |
| idle | Voice | PASS | PASS | - | Headless CLI (`AgentHandle` + real `LiveSession` against local mock WebSocket gateway, paused Tokio clock) on macOS, Windows Server 2022, and Arch Linux (Hyprland host); KDE not run separately. Closes after 6 s quiet (`nobody talked for 6 s`); 30 s default covered in `tests/agent_lifecycle.rs`. |
| noise | Voice | PASS | PASS | - | Headless CLI (`AgentHandle` + real `LiveSession` against local mock WebSocket gateway) on macOS, Windows Server 2022, and Arch Linux (Hyprland host); KDE not run separately. Closes after 3 consecutive `ignore_audio` tool calls (`only background noise`). |
| web-search | Voice | - | - | - | |
| refusal | Voice | PASS | PASS | - | Headless pure check (`agent::refusal_selftest`) on macOS, Windows Server 2022, and Arch Linux (Hyprland host); KDE not run separately. Blocks stray screen and narrated-plugin tools while narrating, allows outside narration. |
| soak | Voice | - | - | - | |
| keyboard | Voice | - | - | - | |
| talk-gestures | Voice | PASS | PASS | - | Headless on Windows and the Arch/Hyprland host; paused-clock edge replay of the gesture portion of Mac `writer`; also passed on macOS. No keyboard device or hook. |
| chat | Chat and memory | - | - | - | |
| provider | Chat and memory | PASS | PASS | PASS | Headless; all 8 backends, `provider.json` (owner-only), readiness watch, OpenAI/Anthropic/OmoChatGPT/OmoClaude translation, and local mock HTTP round-trips (Gemini, OpenAI, Anthropic generate + SSE stream + tool calls) pass on macOS, Linux, and Windows. Real Friday Cloud `generate`/`stream`/`structured` + `Memory::learn` also proven on macOS. |
| local-routing | Chat and memory | PASS | PASS | PASS | Headless; pure-Rust loopback mock HTTP server verifying loopback-only lease enforcement, text + vision endpoint routing, `<think>`/`<tool_call>` stream filtering, and restore to previous authenticated backend on macOS, Linux, and Windows. |
| omo-subscriptions | Chat and memory | - | - | - | Requires real omo ChatGPT/Claude subscription sign-ins and live network calls (`Prompts.subscriptionCheck`). Offline request, SSE, lock-file token renewal, and CLI command/reply fixtures are covered in `provider` selftest and unit tests. |
| skills | Chat and memory | - | - | - | |
| memory | Chat and memory | PASS | PASS | PASS | Headless; pure-Rust Git (`gix`), no external `git` CLI required. |
| memory-dream | Chat and memory | PASS | PASS | PASS | Ran against a scripted model stand-in (`MemoryModel`); real model client not wired yet. |
| memory-write | Chat and memory | - | - | - | |
| memory-read | Chat and memory | - | - | - | |
| cloud-context | Chat and memory | - | - | - | |
| screen | Screen | - | - | - | |
| doctor | Screen | - | - | - | |
| lessons | Screen | - | - | - | |
| lasso | Screen | - | - | - | |
| lasso-live | Screen | - | - | - | |
| draw-aloud | Screen | - | - | - | |
| writer | Writer | - | - | - | |
| plugins | Extensions and agents | PASS | PASS | PASS | Headless; `friday-plugin-abi` (`friday_plugin_free` + `friday_plugin_host_v2`), `friday-core::plugins`, 3 Rust cdylib fixtures (`cargo build -p friday-plugin-abi --examples`, `-pluginFixturesDir <dir>`). Verified on macOS, Arch Linux (headless, same binary for Hyprland/KDE), and Windows Server 2022: checksum refusal, strict load-time checks (declared/listed tool set equality, id prefix, `uses`, `instructions`, `tick`), per-extension host-op permission enforcement, 60 s tick pacing, provider lease set/clear, disable, and uninstall. |
| plugins-store | Extensions and agents | WIP | WIP | WIP | Prints `SELFTEST PASS plugins-store` on macOS, Arch Linux, and Windows Server 2022 by fetching and validating the live index (`id`/version safety, tool prefix, 64-hex SHA-256) and cleanly refusing missing `linux-x86_64`/`windows-x86_64` downloads. Remains `WIP` until Rust extension binaries are published to `index.json` with per-platform `downloads` entries (real Swift Mac binaries are never loaded). |
| extension-call | Extensions and agents | - | - | - | |
| takeover | Extensions and agents | - | - | - | |
| local-models | Extensions and agents | - | - | - | |
| cloud-handoff | Extensions and agents | - | - | - | |
| cloud-coding | Extensions and agents | - | - | - | |
| subagents | Extensions and agents | - | - | - | |
| subagents-live | Extensions and agents | - | - | - | |
| subagents-heads | Extensions and agents | - | - | - | |
| subagents-zoo | Extensions and agents | - | - | - | |
| agent-bridge | Extensions and agents | - | - | - | |
| friday-onboarding | Onboarding and dashboard | - | - | - | |
| dashboard | Onboarding and dashboard | - | - | - | |
| dashboard-shot | Onboarding and dashboard | - | - | - | |
| capture | Background features | - | - | - | |
| capture-live | Background features | - | - | - | |
| reminders | Background features | - | - | - | |
| meeting | Background features | - | - | - | |
| meeting-tap | Background features | - | - | - | |
| calendar | Background features | - | - | - | |
| google-calendar | Background features | - | - | - | |
| calendar-book | Background features | - | - | - | |
| calendar-accounts | Background features | - | - | - | |
| google-calendar-live | Background features | - | - | - | |
| github | Background features | - | - | - | |
| updater | Install and update | PASS | PASS | PASS | Headless (`friday-updater`, registered in `friday-core::selftest` as `updater`). Verified on macOS (`friday --selftest updater`), Arch Linux (same binary for Hyprland/KDE), and Windows Server 2022 against a loopback mock server with throwaway Ed25519 keys: valid atomic `~/.local` install + rollback, refusal of wrong manifest signature, wrong artifact signature, tampered manifest, wrong SHA-256 hash, downgrade, oversized streamed download, and (on Windows) real `WinVerifyTrust` refusal of unsigned `FridaySetup.exe` plus deferred silent setup after PID exit. Release builds fail closed without `FRIDAY_RELEASE_PUBKEY` (or `FRIDAY_RELEASE_PUBKEY_FILE`). App tray/dashboard/link wiring and the production release key are follow-ups. |

## Not on the Mac list

| Check | Windows | Hyprland | KDE | Notes |
|---|---|---|---|---|
| FridaySetup.exe installs per user and is signed | WIP | N/A | N/A | `rust/installer/windows`: a native animated setup program. Built on Windows Server 2022, signed with the Orbit profile (Status Valid, signer AGROINTEL AS), installed per user without an admin prompt, the installed app ran, and uninstall left nothing. Still to do: signing in CI, a release build with onboarding behind it, a first-time WebView2 install, and Windows 11. |
| One-line install from a clean home | N/A | WIP | WIP | `rust/installer/linux/install.sh`, proven in a sandboxed throwaway home on Arch from a local copy of a release: install, upgrade, uninstall, purge, and refusal of a tampered download, a wrong signature and a hostile version string. In containers of Debian 12, Ubuntu 24.04, Fedora 45 and openSUSE Tumbleweed the printed install command works and the installed binary runs. Still to do: the real release key, the site address, and a release build made on an older base system (an Arch-built binary asks Debian 12 for a newer C library). |
| Tool names and parameters match `Setup.swift` | PASS | PASS | PASS | `rust/scripts/check-setup-parity.sh`: one check, any machine. It also compares descriptions, the voice and chat tool sets, model names, service addresses, switches and every prompt. |
| overlay | PASS | PASS | PASS | `friday --selftest overlay` (real pixels + real clicks against a custom-protocol `#ff00ff` fixture). Windows via `rust/scripts/windows-session.sh`, Hyprland via `rust/scripts/linux-session.sh hyprland`, KDE via both `rust/scripts/linux-session.sh kde` (`KWin::VirtualBackend`, NVIDIA OpenGL) and `rust/scripts/linux-session.sh kde-nested` (`KWin::Wayland::WaylandBackend`, NVIDIA OpenGL) after passing `hide-caller-windows: false` to `org.kde.KWin.ScreenShot2`. |