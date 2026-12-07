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

| Part | Windows | Hyprland | KDE | Notes |
|---|---|---|---|---|
| Island overlay window (transparent, on top, click-through) | PASS | WIP | WIP | Windows: pixels and real clicks. Linux: on the overlay layer above a full-screen window in a nested session; clicks and the live NVIDIA screen still to prove. NVIDIA needs `__NV_DISABLE_EXPLICIT_SYNC=1` (set at startup). |
| Talk key (right Ctrl down and up) | PASS | - | - | Windows: low-level hook, also reports another key pressed while held. |
| Screenshot | PASS | - | - | Windows: GDI capture, proven inside a remote-desktop session. |
| Read and write the focused text field | PASS | - | - | Windows: UI Automation; password fields are never read. |
| Clicks and typing | PASS | - | - | Windows: SendInput, Unicode typing. |
| Microphone, speaker, echo removal | WIP | PASS | PASS | Echo removal: 46.7 dB on both systems (the Mac measures 25 to 44). Device input and output proven on Linux through PipeWire with virtual devices; the Windows VM has no sound device, so WASAPI input and output are unproven. |
| On-device speech (Parakeet, Kokoro) | PASS | PASS | PASS | Kokoro speaks, Parakeet transcribes it back exactly (English). Parakeet's multilingual model has no Norwegian, as on the Mac. About 1 GB of models, downloaded on first use with a checksum. |

## Selftests

| Selftest | Milestone | Windows | Hyprland | KDE | Notes |
|---|---|---|---|---|---|
| startup | Skeleton | - | - | - | |
| permissions | Skeleton | - | - | - | |
| secrets | Skeleton | - | - | - | |
| sealed | Skeleton | - | - | - | |
| onboarding | Skeleton | - | - | - | |
| guide | Skeleton | PASS | PASS | PASS | |
| issue | Skeleton | - | - | - | |
| files | Skeleton | PASS | PASS | PASS | |
| audio | Voice | - | - | - | |
| live | Voice | - | - | - | |
| voice | Voice | - | - | - | |
| voice-preview | Voice | - | - | - | |
| push-to-talk | Voice | - | - | - | |
| open-talk | Voice | - | - | - | |
| end-mid-turn | Voice | - | - | - | |
| talk-over | Voice | - | - | - | |
| wake | Voice | - | - | - | |
| dictation | Voice | - | - | - | |
| idle | Voice | - | - | - | |
| noise | Voice | - | - | - | |
| web-search | Voice | - | - | - | |
| refusal | Voice | - | - | - | |
| soak | Voice | - | - | - | |
| keyboard | Voice | - | - | - | |
| chat | Chat and memory | - | - | - | |
| provider | Chat and memory | - | - | - | |
| local-routing | Chat and memory | - | - | - | |
| omo-subscriptions | Chat and memory | - | - | - | |
| skills | Chat and memory | - | - | - | |
| memory | Chat and memory | - | - | - | |
| memory-dream | Chat and memory | - | - | - | |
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
| plugins | Extensions and agents | - | - | - | |
| plugins-store | Extensions and agents | - | - | - | |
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
| updater | Install and update | - | - | - | |

## Not on the Mac list

| Check | Windows | Hyprland | KDE | Notes |
|---|---|---|---|---|
| FridaySetup.exe installs per user and is signed | - | N/A | N/A | |
| One-line install from a clean home | N/A | - | - | |
| Tool names and parameters match `Setup.swift` | - | - | - | one check, any machine |
