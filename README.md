<div align="center">

<img src="Assets/AppIcon.png" width="128" height="128" alt="Friday app icon">

# F R I D A Y

**Talk to your Mac.**

A native macOS companion that hears you, sees your screen, writes anywhere,<br>
teaches with live drawings, and works your apps.

### [🌐 friday.vastveit.dev](https://friday.vastveit.dev)

<br>

![macOS](https://img.shields.io/badge/macOS-14%2B%20%C2%B7%2026%20for%20Liquid%20Glass-000000?style=for-the-badge&logo=apple&logoColor=white)
![iOS](https://img.shields.io/badge/iOS-iPhone%20companion-000000?style=for-the-badge&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6.1-F05138?style=for-the-badge&logo=swift&logoColor=white)
![Local first](https://img.shields.io/badge/memory-local%20first%20%2B%20E2EE%20sync-2ea44f?style=for-the-badge)
![MCP](https://img.shields.io/badge/Context%20API-MCP%20%2B%20Agent%20Bridge-8A2BE2?style=for-the-badge)
[![License](https://img.shields.io/badge/license-AGPL--3.0-blue?style=for-the-badge)](LICENSE)

<br>

<kbd>right ⌥</kbd> tap to talk &nbsp;·&nbsp; <kbd>right ⌥</kbd> hold for push-to-talk &nbsp;·&nbsp; <kbd>right ⌥</kbd> double tap in a text field to write &nbsp;·&nbsp; *"Hey Friday"* &nbsp;·&nbsp; **circle &amp; ask**

</div>

---

## ✦ What she does

<table>
<tr>
<td width="50%" valign="top">

### <a id="talk"></a>🎙️ Hear you &amp; see your screen
Lives in your Mac's notch and menu bar. Tap <kbd>right ⌥</kbd> or say *"Hey Friday"* to talk naturally while you work. She sees your screen on demand, keeps local Git-backed Markdown memory of what matters, and remembers context across days.

### <a id="write-anywhere"></a>✍️ Write anywhere
Double tap <kbd>right ⌥</kbd> in any text field to open the edit bar. Tap once more with nothing typed and she drafts a reply from the surrounding thread and your memory, fixes a draft, or rewrites a selection. Type or speak a few words before that tap whenever you want to steer her.

</td>
<td width="50%" valign="top">

### <a id="teach"></a>✏️ Teach with live drawings
Circle anything on your screen and ask (**circle &amp; ask**). Friday draws directly on a click-through overlay over your apps with 2D callouts, arrows, and live 3D shapes while talking you through each step, and saves lessons so you can replay them later.

### <a id="run"></a>🖱️ Work your apps
Install the **Computer Use** extension and Friday can take over mouse and keyboard with your consent, clicking, typing, scrolling, and driving any Mac app step by step while telling you what she's doing. Move the mouse or press <kbd>Esc</kbd> at any time to take back control.

</td>
</tr>
</table>

---

## ⌨️ One key, every mode

| Gesture | What happens |
| :-- | :-- |
| <kbd>right ⌥</kbd> **tap** | Toggle open talk anywhere (text fields included); tap again to end the conversation. |
| <kbd>right ⌥</kbd> **hold** | Push-to-talk: she hears you only while the key is down and keeps the half second before the press. |
| <kbd>right ⌥</kbd> **double tap** in a text field | Open the edit bar so you can type or say what to change across as many rounds as you like. |
| <kbd>right ⌥</kbd> **tap** inside the edit bar (nothing typed) | Write from context: draft a reply, fix or continue a draft, or rewrite the selection. A line starting with `/f` asks her a question instead. |
| <kbd>right ⌥</kbd> + <kbd>esc</kbd> | Stop everything, background tasks included. |
| *"Hey Friday"* | Hands-free wake phrase, transcribed on the Neural Engine. No audio leaves the Mac until she wakes. |
| **Circle &amp; ask** | Circle anything on screen to ask about that exact spot and get a visual walkthrough. |
| <kbd>⌘</kbd> <kbd>,</kbd> | Dashboard: Timeline, Wiki, About you, Reminders, Memory, Extensions, Privacy, Voice &amp; Keys. |

Option shortcuts such as <kbd>⌥</kbd><kbd>2</kbd> for `@` keep typing normally. A conversation closes on its own after 30 seconds of quiet, or after three turns of only background speech.

---

## 🧭 Everything around the companion

<table>
<tr>
<td width="50%" valign="top">

### <a id="memory"></a>🧠 Context layer, MCP &amp; Agent Bridge
Local Git-backed Markdown memory (`memory/core.md`, `notes/`, `people/`, `inbox/`, `sessions/`, `ARCHIVE.md`) plus `activity.sqlite` for passive activity capture, daily summaries, and your personal wiki. Friday serves that context locally over MCP (`--mcp`), connects interactive coding sessions to the notch island and iPhone through the [Agent Bridge](docs/agent-bridge.md) (`connectors/`), and offers opt-in end-to-end encrypted **Cloud Context** sync.

### 📱 iPhone companion &amp; FridayChat
Native SwiftUI iPhone app ([`ios/`](ios/)) for voice, full-screen chat, browsing your synced context, Share sheet saves, widgets, and App Intents. Both the Mac and iPhone apps share the standalone [`FridayChat/`](FridayChat/) Swift package for chat streaming, rich Markdown, face rendering, and cloud verification.

### 🧑‍💻 Friday Agents Chat
Hand off coding and multi-step project work by voice or from the notch composer to **Casual** and **Complex** coding agents in [Friday Agents Chat](https://github.com/kristianvast/friday-chat), a separate MIT app that pairs with Friday's notch cards and Agent Bridge.

</td>
<td width="50%" valign="top">

### 🧩 Extensions
Native signed dylibs installed from the reviewed index at [kristianvast/friday-extensions](https://github.com/kristianvast/friday-extensions):
- **Computer Use**: full desktop driving (`click`, `type`, `hotkey`, `scroll`, `drag_and_drop`, `zoom`) with live spoken narration and instant mouse / <kbd>Esc</kbd> hand-back.
- **Local Models**: fully offline text, vision, speech-to-text, and text-to-speech on Apple Silicon for **Incognito Mode**.
- **Animations**: local lesson rendering engine.

### 🛡️ Sealed Friday Cloud
**Friday Cloud** (`server/`) runs the gateway and the context service inside separate Confidential Space servers. Both the Mac and iPhone apps verify hardware attestation and check the server image digest against [`FridayChat/Sources/FridayChat/Released/`](FridayChat/Sources/FridayChat/Released/) before sending a byte, so the operator cannot inspect user traffic or memory keys. Full threat model in [SECURITY.md](SECURITY.md).

</td>
</tr>
</table>

---

## 🧩 How it fits together

```mermaid
flowchart LR
    subgraph Mac["🖥️  Your Mac"]
        direction TB
        Key["⌨️ right ⌥ / Hey Friday<br/><sub>Neural Engine wake + dictation</sub>"]
        Agent["🧠 Agent<br/><sub>voice, chat, writer, ink</sub>"]
        Ext["🧩 Extensions<br/><sub>Computer Use, Local Models, Animations</sub>"]
        Screen["📸 Screen<br/><sub>frames on demand</sub>"]
        Memory[("🗄️ memory/ (Git Markdown)<br/>activity.sqlite")]
        Capture["👁️ Capture + Chronicle<br/><sub>timeline, wiki</sub>"]
        Island["🏝️ Notch island<br/>Dashboard"]
        MCP["🔌 MCP + Agent Bridge"]
    end

    Cloud["🛡️ Friday Cloud<br/><sub>sealed gateway + context boxes</sub>"]
    Phone["📱 iPhone app<br/><sub>FridayChat + Context</sub>"]
    Clients["🤖 Coding agents<br/><sub>Friday Agents Chat · Claude Code · Codex · Cursor</sub>"]

    Key --> Agent
    Agent <--> Cloud
    Agent --> Ext
    Agent --> Screen --> Cloud
    Agent <--> Memory
    Capture --> Memory
    Agent --> Island
    Phone <--> Cloud
    MCP --> Memory
    Clients <--> MCP
```

Screen frames go to the live session only when a conversation opens, when speech resumes after quiet, after a tool changes the screen, and when she asks to look. There is no constant video stream, and voice never clicks or types on its own without the Computer Use extension.

---

## 🚀 Quick start

**Requirements:** macOS 14 or later (macOS 26 for Liquid Glass and Apple's speech engine), Xcode 26 / Swift 6.1, and a Friday account (sign in from the app).

```bash
git clone https://github.com/kristianvast/friday.git
git clone https://github.com/kristianvast/friday-chat.git
cd friday
corepack pnpm --dir ../friday-chat install
scripts/bundle.sh          # release build, signs and installs /Applications/Friday.app
open /Applications/Friday.app
```

> [!NOTE]
> `scripts/bundle.sh` signs with your Developer ID or Apple Development certificate, or creates a local "Friday Local" one, so macOS keeps Friday's permissions across rebuilds. See [CONTRIBUTING.md](CONTRIBUTING.md#-setup).

Friday Agents Chat (the Casual and Complex agent app that hand-offs run in) lives in its own repo, [kristianvast/friday-chat](https://github.com/kristianvast/friday-chat), cloned next to this one. `scripts/bundle.sh` builds it from `../friday-chat` (or `FRIDAY_AGENTS_SOURCE`) and installs it to `/Applications/Friday Agents Chat.app`, the same place the Extensions page installs it, and stops if it can't; set `FRIDAY_SKIP_AGENTS=1` to build Friday without it.

Friday asks for three permissions on first launch: **Microphone**, **Screen Recording** and **Accessibility**. The menu bar icon shows which are still missing.

### Sign in or bring your own key

Sign in to **Friday Cloud** (invite only; sign in at [friday.vastveit.dev/account](https://friday.vastveit.dev/account) to join the waitlist), or click **Use your own key** in onboarding or **Dashboard → Account** to bring your own **Gemini API key**, **OpenAI / OpenRouter / Anthropic / custom OpenAI-compatible** endpoint, or a self-hosted [`server/`](server/) gateway. For fully offline **Incognito Mode**, install the **Local Models** extension in **Dashboard → Extensions** (runs local MLX text and vision servers with Parakeet STT and Kokoro TTS on Apple Silicon; your cloud or API key stays active while models download and warm up, and takes over again when turned off). If you already signed in from the DMG and later build from source (`scripts/bundle.sh --debug --relaunch`), your session in `account.json` carries over automatically.

---

## 🔒 Privacy

Everything Friday remembers lives in `~/Library/Application Support/Friday`, on your Mac.

<details>
<summary><b>What's in the folder</b></summary>

| File | Holds |
| :-- | :-- |
| `memory/core.md` | Short notes about you, always in her instructions. She edits it, and so can you. |
| `memory/notes/` · `people/` · `inbox/` · `sessions/` | Git-backed Markdown slip-box of facts, preferences, procedures, people, and conversation notes (`ARCHIVE.md` holds retired items). |
| `activity.sqlite` | Front-window titles and text, foreground time, Chronicle summaries and the wiki. |
| `profile.md` | Your "About you" profile, refreshed weekly while keeping your edits. |
| `proactive.json` | Reminders, morning brief, evening wrap and nudges. |
| `account.json` | Your Friday Cloud session (`0600`), separate from macOS Keychain so rebuilds don't prompt on every sign change. |
| `frames/` | Opt-in extensive capture: screenshots and OCR text, kept 14 days. Off by default. |
| `friday.log` | What she did, how long each step took, and why each conversation ended. |

</details>

- Password managers, private windows, sign-in pages, banking and payment sites are **never captured**, and secrets are masked before anything is stored.
- She never reads or writes password fields.
- Pause capture or manage the ignore list in **Dashboard → Privacy**.

> [!IMPORTANT]
> **Friday Cloud can't see your data, and you can check that in the code.** Both Friday Cloud services run inside sealed Confidential Space VMs. Your Mac and iPhone refuse to send anything until each server proves it runs a released open-source build ([`FridayChat/Sources/FridayChat/Sealed.swift`](FridayChat/Sources/FridayChat/Sealed.swift), [released digests](FridayChat/Sources/FridayChat/Released/)). Your memory key (`vault.key`) stays yours and is never stored in the cloud. What is covered and what is not: [SECURITY.md](SECURITY.md#what-friday-cloud-can-and-cannot-see).

---

## 🔌 MCP, Agent Bridge &amp; Cloud Context

Other AI apps on your Mac can call Friday's local MCP server (`Friday --mcp`):

`friday_core_memory` · `friday_recall` · `friday_remember` · `friday_snapshots` · `friday_chronicle`

Interactive coding agents (omo, Claude Code, custom tools) also connect over the local [Agent Bridge](docs/agent-bridge.md) socket so turn finishes and questions show up right in Friday's notch island and on your iPhone.

**Cloud Context** (off by default, **Dashboard → Account**) gives your iPhone and remote agents the same memory and tools with OAuth 2.1 and scoped tokens. Every 5 minutes Friday encrypts your memory, wiki, summaries, time reports, and the last 7 days of snapshots with a key that never leaves your Mac unwrapped. She hands that key only to a sealed Friday Cloud context server that proves its attestation digest matches a released Friday build. That server holds the key in RAM only and never writes it to disk. Turning Cloud Context off deletes the cloud copy.

---

## 🔓 Open source

Friday is split across three public repositories:

| Repository | What lives there | License |
| :-- | :-- | :-- |
| [github.com/kristianvast/friday](https://github.com/kristianvast/friday) | Mac companion app, `FridayChat`, iPhone app (`ios/`), sealed gateway + context service (`server/`), Agent Bridge connectors (`connectors/`), docs, and sites | [AGPL-3.0](LICENSE) + [CLA](CLA.md) |
| [github.com/kristianvast/friday-chat](https://github.com/kristianvast/friday-chat) | **Friday Agents Chat** (Casual and Complex coding agents, a t3code fork), checked out as `../friday-chat` when bundling | MIT |
| [github.com/kristianvast/friday-extensions](https://github.com/kristianvast/friday-extensions) | Reviewed extensions index and source (`../friday-extensions`): Computer Use, Local Models, Animations, and community extensions | First-party: AGPL-3.0 · Community: MIT |

---

## 🗺️ Project layout

```
Sources/
├── Friday/       the Mac app: voice, tools, writer, ink lessons, lasso, extensions host, memory, capture, dashboard, selftests
├── FridayUI/     notch island, drop composer, Agent Home/Zoo, InkOverlay + InkEngine, onboarding, Liquid Glass
└── IslandDemo/   render any island, cursor, onboarding, or ink state without running the agent
Tests/            FridayUITests (island physics, mini chat, ink overlay)
FridayChat/       standalone Swift package (macOS 14 + iOS 17): chat engine, face, markdown, Sealed.swift + Released/ digests
ios/              native iPhone app (SwiftUI, XcodeGen project.yml, Share + Widget extensions, QA harness)
server/           Bun gateway and context service, each deployed in a sealed Confidential Space box
connectors/       Agent Bridge connectors (omo extension; protocol in docs/agent-bridge.md)
docs/             documentation index, Agent Bridge spec, and maintainer release/deploy notes
Vendor/           vendored WebRTC AEC3 acoustic echo canceller
scripts/          bundle.sh (local build, sign, install), release.sh (maintainers), entitlements
site/ site-v2/    original landing page and production 3D site on friday.vastveit.dev
clips-v2/ film-v2/ film/  HyperFrames showcase clips and product films
Assets/           app icon and DMG artwork
```

---

## 🤖 Working with an AI agent (or contributing)

Every major directory carries a concise [`AGENTS.md`](AGENTS.md) knowledge base for contributors and coding agents: architecture, file maps, runtime invariants, and local traps, with a `CLAUDE.md` pointer beside each one so Claude Code loads it too. Start at the root [`AGENTS.md`](AGENTS.md), then check [`Sources/Friday/AGENTS.md`](Sources/Friday/AGENTS.md), [`Sources/FridayUI/AGENTS.md`](Sources/FridayUI/AGENTS.md), [`FridayChat/AGENTS.md`](FridayChat/AGENTS.md), [`ios/AGENTS.md`](ios/AGENTS.md), [`server/AGENTS.md`](server/AGENTS.md), [`connectors/AGENTS.md`](connectors/AGENTS.md), and [`docs/README.md`](docs/README.md).

Common newcomer commands from a fresh clone:

```bash
swift build --product Friday                   # build the Mac app target
FRIDAY_SKIP_AGENTS=1 scripts/bundle.sh --debug # bundle + sign without ../friday-chat (drop the env var if cloned)
scripts/bundle.sh --debug                      # bundle + sign with ../friday-chat into /Applications/Friday.app
cd server && bun install && bun test           # install + test gateway and context service
cd FridayChat && swift test                    # run shared chat + attestation package tests
cd ios && xcodegen generate                    # generate ios/Friday.xcodeproj
```

Full contributor workflow, signing notes, and PR checklist: [CONTRIBUTING.md](CONTRIBUTING.md).

---

## 🧪 Checks

Every selftest runs against the real app code and prints `SELFTEST PASS` or `SELFTEST FAIL` (always point `FRIDAY_HOME` at a scratch directory, never your real memory):

```bash
swift build --product Friday
FRIDAY_HOME=$(mktemp -d) .build/debug/Friday --selftest onboarding
swift test
```

Off-screen checks include `onboarding` · `startup` · `provider` · `skills` · `plugins` · `permissions` · `guide` · `chat` · `local-routing` · `capture` · `files` · `memory` · `reminders` · `sealed` · `agent-bridge` · `subagents` · `dashboard`. Live voice, screen, and extension selftests (`doctor`, `audio`, `live`, `voice`, `wake`, `dictation`, `push-to-talk`, `open-talk`, `talk-over`, `writer`, `lessons`, `lasso`, `memory-dream`, `takeover`, `local-models`) are documented in [`Sources/Friday/AGENTS.md`](Sources/Friday/AGENTS.md).

Preview the notch island without starting the agent:

```bash
swift run IslandDemo --phase listening --edge notch --hover
```

---

<div align="center">

**[Website](https://friday.vastveit.dev)** · **[Docs](docs/README.md)** · **[Contributing](CONTRIBUTING.md)** · **[Security](SECURITY.md)** · **[Gateway](server/README.md)** · **[Agent Guide](AGENTS.md)**

<sub>Copyright 2026 Kristian Vastveit. Licensed under [AGPL-3.0](LICENSE). Contributions are made under the [CLA](CLA.md).</sub>

<br>

🌱 **Made at [Green Room](https://joingreenroom.com), an institute for ambition in Dublin, Ireland 🇮🇪**

<sub>by [Kristian Vastveit](https://github.com/kristianvast) from Finnøy 🇳🇴</sub>

</div>
