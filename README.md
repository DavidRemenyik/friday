<div align="center">

<img src="Assets/AppIcon.png" width="128" height="128" alt="Friday app icon">

# F R I D A Y

**Your context, every device, every agent.**

An open-source context layer across all your apps and devices — paired with a native Mac &amp; iPhone companion agent<br>
that sees your screen, teaches with live 2D drawings &amp; 3D shapes, does any task you can do, writes anywhere,<br>
and plugs into every other agent you use through MCP and the encrypted Context API.

### [🌐 friday.vastveit.dev](https://friday.vastveit.dev)

<br>

![macOS](https://img.shields.io/badge/macOS-14%2B%20%C2%B7%2026%20for%20Liquid%20Glass-000000?style=for-the-badge&logo=apple&logoColor=white)
![iOS](https://img.shields.io/badge/iOS-iPhone%20companion-000000?style=for-the-badge&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6.1-F05138?style=for-the-badge&logo=swift&logoColor=white)
![Local first](https://img.shields.io/badge/context-local%20first%20%2B%20E2EE%20sync-2ea44f?style=for-the-badge)
![MCP](https://img.shields.io/badge/Context%20API-MCP%20%2B%20OAuth-8A2BE2?style=for-the-badge)
[![License](https://img.shields.io/badge/license-AGPL--3.0-blue?style=for-the-badge)](LICENSE)

<br>

<kbd>right ⌥</kbd> tap to talk &nbsp;·&nbsp; <kbd>right ⌥</kbd> three taps in a text field to write &nbsp;·&nbsp; *"Hey Friday"* hands-free &nbsp;·&nbsp; **circle &amp; ask** on screen

</div>

---

## ✦ What she does

<table>
<tr>
<td width="50%" valign="top">

### <a id="teach"></a>✏️ Teach &amp; show in 2D and 3D
Circle anything on your screen and ask. Friday draws directly over your apps with crisp 2D callouts, arrows, and live 3D holographic shapes while walking you through it — and saves lessons so you can replay them any time.

### <a id="run"></a>🖱️ Do any task you can
Live voice and full-screen chat that sees your screen and, with the Computer Use extension, takes over mouse and keyboard with your consent — clicking, typing, scrolling, and driving any Mac app step by step. Move the mouse or press <kbd>Esc</kbd> to take back control, or hand off tasks from your iPhone.

### <a id="write-anywhere"></a>✍️ Write anywhere
Double tap <kbd>right ⌥</kbd> in any text field for the edit bar, then tap once more. An empty field gets a reply drafted from the thread around it and your shared context; a draft is fixed or continued; a selection is rewritten. Or say what to change before the last tap.

</td>
<td width="50%" valign="top">

### <a id="memory"></a>🧠 Open-source context layer
Git-backed Markdown memory (`memory/core.md`, `notes/`, `people/`, `sessions/`) plus `activity.sqlite` on your Mac for recent snapshots and daily summaries. Turn on optional end-to-end encrypted **Cloud Context** to sync your context and chats between your Mac, your iPhone, and remote agents.

### 🔌 Plugs into any agent (Context API &amp; MCP)
Friday registers herself locally with Claude Code, Codex, VS Code, Claude Desktop, and Cursor — and exposes the same encrypted **Context API** remotely with OAuth 2.1 and scoped tokens so any agent you use shares your context.

</td>
</tr>
</table>

---

## ⌨️ One key, every mode

| Gesture | What happens |
| :-- | :-- |
| <kbd>right ⌥</kbd> **tap** | Talk openly, anywhere; tap again to end the conversation. |
| <kbd>right ⌥</kbd> **hold** | Talk: she hears you only while the key is down and keeps the half second before the press. |
| <kbd>right ⌥</kbd> **double tap** in a text field | Open the edit bar: type or say what to change, as many rounds as you like. |
| <kbd>right ⌥</kbd> **double tap, then tap** in a text field | Write from context: reply, fix, continue, or rewrite the selection. A line starting with `/f` is a question to her. |
| <kbd>right ⌥</kbd> + <kbd>esc</kbd> | Stop everything, background tasks included. |
| *"Hey Friday"* | Hands-free wake word, transcribed on the Neural Engine. No audio leaves the Mac until she wakes. |
| <kbd>⌘</kbd> <kbd>,</kbd> | Dashboard: Timeline, Wiki, About you, Reminders, Memory, Privacy, Voice & Keys. |

Option shortcuts such as <kbd>⌥</kbd><kbd>2</kbd> for `@` keep typing normally. A conversation closes by itself after 30 seconds of quiet, or after three turns of only background noise.

---

## 🧩 How it fits together

```mermaid
flowchart LR
    subgraph Mac["🖥️  Your Mac"]
        direction TB
        Key["⌨️ right ⌥ / Hey Friday<br/><sub>Parakeet on the Neural Engine</sub>"]
        Agent["🧠 Agent<br/><sub>conversation flow, persona</sub>"]
        Tools["🛠️ Tools<br/><sub>Accessibility, input, AppleScript</sub>"]
        Screen["📸 Screen<br/><sub>frames on demand</sub>"]
        Memory[("🗄️ core.md<br/>memory.sqlite<br/>activity.sqlite")]
        Capture["👁️ Capture + Chronicle<br/><sub>timeline, wiki</sub>"]
        Island["🏝️ Notch island<br/>Dashboard"]
        MCP["🔌 MCP server"]
    end

    Live["☁️ Gemini Live<br/><sub>voice + vision</sub>"]
    Worker["⚙️ Gemini Flash<br/><sub>chat, memory, summaries</sub>"]
    Gateway["🛡️ Friday gateway<br/><sub>server/ in a sealed Confidential Space box</sub>"]
    Clients["🤖 Claude Code · Codex<br/>VS Code · Cursor"]

    Key --> Agent
    Agent <--> Live
    Agent --> Tools
    Agent --> Screen --> Live
    Agent <--> Memory
    Capture --> Memory
    Agent --> Worker
    Agent --> Island
    Live -. signed-in mode .- Gateway
    Worker -. signed-in mode .- Gateway
    MCP --> Memory
    Clients --> MCP
```

Screen frames go to Live only when a conversation opens, when speech starts after a pause, after a tool changes the screen, and when she asks to look. No constant video stream.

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

Sign in to **Friday Cloud** (invite only — sign in at [friday.vastveit.dev/account](https://friday.vastveit.dev/account) to join the waitlist) — or click **Use your own key** in onboarding / **Dashboard → Account** to bring your own **Gemini API key**, **OpenAI / OpenRouter / Anthropic / custom OpenAI-compatible** endpoint, or a self-hosted [`server/`](server/) gateway. For fully offline **Incognito Mode**, enable **Local Models** in **Dashboard → Local Models** or toggle **Incognito Mode** in the menu bar (runs MLX text + vision servers with Parakeet STT and Kokoro TTS on Apple Silicon; cloud/BYOK stays active while models download and warm up, and takes over again when turned off). If you already signed in from the DMG and later build from source (`scripts/bundle.sh --debug --relaunch`), your session carries over automatically.

---

## 🔒 Privacy

Everything Friday remembers lives in `~/Library/Application Support/Friday`, on your Mac.

<details>
<summary><b>What's in the folder</b></summary>

| File | Holds |
| :-- | :-- |
| `core.md` | Short notes about you, always in her instructions. She edits it; so can you. |
| `memory.sqlite` | Facts, preferences, saved procedures and a summary of each conversation. |
| `activity.sqlite` | Front-window titles and text, foreground time, Chronicle summaries and the wiki. |
| `profile.md` | Your "About you" profile, refreshed weekly while keeping your edits. |
| `proactive.json` | Reminders, morning brief, evening wrap and nudges. |
| `frames/` | Opt-in extensive capture: screenshots and OCR text, kept 14 days. Off by default. |
| `friday.log` | What she did, how long each step took, and why each conversation ended. |

</details>

- Password managers, private windows, sign-in pages, banking and payment sites are **never captured**, and secrets are masked before anything is stored.
- She never reads or writes password fields.
- Pause capture or manage the ignore list in **Dashboard → Privacy**.

> [!IMPORTANT]
> **Friday Cloud can't see your data, and you can check that in the code.** The cloud runs only inside sealed Confidential Space servers. Your Mac and iPhone refuse to send anything until the server proves it runs a released open-source build ([`FridayChat/…/Sealed.swift`](FridayChat/Sources/FridayChat/Sealed.swift), [released builds](FridayChat/Sources/FridayChat/Released/)). Your memory key stays yours and is never stored in the cloud. Google still runs the models. The details, and what this does not cover, are in [SECURITY.md](SECURITY.md#what-friday-cloud-can-and-cannot-see).

---

## 🔌 MCP &amp; Context API

Other AI apps on your Mac can call:

`friday_core_memory` · `friday_recall` · `friday_remember` · `friday_snapshots` · `friday_chronicle`

**Cloud context** (off by default, **Dashboard → Account**) gives agents off your Mac the same tools. Every 5 minutes Friday encrypts memory, the wiki, summaries, time reports and the last 7 days of snapshots with a key that never leaves your Mac unwrapped. She hands that key only to a sealed server that proves, through Google Confidential Space attestation, that it runs a released Friday build. That server keeps the key in memory only and never stores it. Agent tokens can read, or also write notes she merges into memory. Turning it off deletes the cloud copy.

---

## 🗺️ Project layout

```
Sources/
├── Friday/       the Mac app: agent, Live session, tools, ink lessons, lasso, extensions, memory, capture, dashboard, selftests
├── FridayUI/     notch island, drop composer, InkOverlay + InkEngine, shared Liquid Glass
└── IslandDemo/   render any island, cursor, or ink state without the agent
FridayChat/       shared Swift package for full-screen chat, streaming, markdown, and Context API sync (macOS + iOS)
ios/              native iPhone companion app (SwiftUI: chat, voice, Context browser, Share, widget, App Intents)
server/           Bun gateway (sign-in, quota, turns) and Context API service, each in its own Confidential Space box
site-v2/          production 3D website on friday.vastveit.dev (Cloudflare Worker)
clips-v2/         HyperFrames source for site showcase clips
scripts/          bundle.sh (build, sign, install) and release.sh (DMG + notarize)
Assets/           app icon
```

Each source directory has an `AGENTS.md` that maps where things live, for humans and coding agents alike.

---

## 🧪 Checks

Every selftest talks to the real service and prints `SELFTEST PASS` or `SELFTEST FAIL`:

```bash
swift build --product Friday
FRIDAY_HOME=/tmp/friday-check .build/debug/Friday --selftest doctor
```

`doctor` · `live` · `voice` · `audio` · `wake` · `dictation` · `idle` · `noise` · `push-to-talk` · `open-talk` · `end-mid-turn` · `chat` · `mcp` · `action` · `scroll` · `open-apps` · `memory` · `memory-write` · `memory-read` · `capture` · `capture-live` · `writer` · `reminders` · `guide` · `onboarding` · `provider` · `local` · `local-routing` · `local-server` · `soak`

Preview the notch overlay without the agent:

```bash
swift run IslandDemo --phase listening --edge notch --hover
```

---

<div align="center">

**[Website](https://friday.vastveit.dev)** · **[Contributing](CONTRIBUTING.md)** · **[Security](SECURITY.md)** · **[Gateway](server/README.md)** · **[Code map](Sources/Friday/AGENTS.md)**

<sub>Copyright 2026 Kristian Vastveit. Licensed under [AGPL-3.0](LICENSE). Contributions are made under the [CLA](CLA.md).</sub>

<br>

🌱 **Made at [Green Room](https://joingreenroom.com), an institute for ambition in Dublin, Ireland 🇮🇪**

<sub>by [Kristian Vastveit](https://github.com/kristianvast) from Finnøy 🇳🇴</sub>

</div>
