<div align="center">

<img src="Assets/AppIcon.png" width="128" height="128" alt="Friday app icon">

# F R I D A Y

**Talk to your Mac.**

A native macOS menu bar assistant that listens, looks at your screen, speaks back,<br>
drives your apps, writes in any text field, and remembers - all from one key.

### [🌐 friday.vastveit.dev](https://friday.vastveit.dev)

<br>

![macOS](https://img.shields.io/badge/macOS-14%2B%20%C2%B7%2026%20for%20Liquid%20Glass-000000?style=for-the-badge&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6.1-F05138?style=for-the-badge&logo=swift&logoColor=white)
![Gemini Live](https://img.shields.io/badge/Gemini-Live-4285F4?style=for-the-badge&logo=googlegemini&logoColor=white)
![Local first](https://img.shields.io/badge/memory-local%20first-2ea44f?style=for-the-badge)
![MCP](https://img.shields.io/badge/MCP-server%20%2B%20client-8A2BE2?style=for-the-badge)
[![License](https://img.shields.io/badge/license-AGPL--3.0-blue?style=for-the-badge)](LICENSE)

<br>

<kbd>right ⌥</kbd> hold to talk &nbsp;·&nbsp; <kbd>right ⌥</kbd> tap in a text field to write &nbsp;·&nbsp; *"Hey Friday"* hands-free

</div>

---

## ✦ What she does

<table>
<tr>
<td width="50%" valign="top">

### 🎙️ Voice that sees
Real-time conversation over Gemini Live. Friday sees the screen your pointer is on (and can look at the others), knows which apps and Chrome tabs are open, and answers out loud with barge-in.

### 🖱️ Hands on the desktop
Looks at the screen, then clicks, types, scrolls and switches tabs herself, one checked step at a time.

### ✍️ Write anywhere
Tap <kbd>right ⌥</kbd> in any text field. An empty field gets a reply drafted from the thread around it; a draft is fixed or continued; a selection is rewritten. Tap twice for the edit bar.

</td>
<td width="50%" valign="top">

### 🧠 Memory that stays home
`core.md` plus SQLite on your Mac: facts, preferences, procedures, a passive activity timeline, hourly to monthly Chronicle summaries, a wiki of the people and projects in your life, and a weekly "About you" profile.

### ✅ Today
A widget with your top three to-dos, pulled from what you saw on screen and said in conversation. Every automatic item is backed by a quote from the window it came from.

### 🔌 MCP both ways
Friday registers herself with Claude Code, Codex, VS Code, Claude Desktop and Cursor, so your other AI tools can read her memory and activity. She can also use other MCP servers herself.

</td>
</tr>
</table>

---

## ⌨️ One key, every mode

| Gesture | What happens |
| :-- | :-- |
| <kbd>right ⌥</kbd> **hold** | Talk: she hears you only while the key is down and keeps the half second before the press. Tap to end the conversation. |
| <kbd>right ⌥</kbd> **tap** in a text field | Write there: reply, fix, continue, or rewrite the selection. A line starting with `/f` is a question to her. |
| <kbd>right ⌥</kbd> **double tap** in a text field | Open the edit bar: type or say what to change, as many rounds as you like. |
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
        Capture["👁️ Capture + Chronicle<br/><sub>timeline, wiki, Today</sub>"]
        Island["🏝️ Notch island<br/>Dashboard · Today"]
        MCP["🔌 MCP server"]
    end

    Live["☁️ Gemini Live<br/><sub>voice + vision</sub>"]
    Worker["⚙️ Gemini Flash<br/><sub>chat, memory, summaries</sub>"]
    Gateway["🛡️ Friday gateway<br/><sub>server/ on Cloud Run</sub>"]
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

**Requirements:** macOS 14 or later (macOS 26 for Liquid Glass and Apple's speech engine), Xcode 26 / Swift 6.1, and a local model server, Google Cloud project, or Friday gateway account.

```bash
git clone https://github.com/kristianvast/friday.git
cd friday
scripts/bundle.sh          # release build, signs and installs /Applications/Friday.app
open /Applications/Friday.app
```

> [!NOTE]
> `scripts/bundle.sh` signs with your Developer ID or Apple Development certificate, or creates a local "Friday Local" one, so macOS keeps Friday's permissions across rebuilds. See [CONTRIBUTING.md](CONTRIBUTING.md#-setup).

Friday asks for three permissions on first launch: **Microphone**, **Screen Recording** and **Accessibility**. The menu bar icon shows which are still missing.

### Pick a brain

<details>
<summary><b>☁️ Your own Google Cloud project</b> (no API key)</summary>

```bash
gcloud auth application-default login
gcloud config set project <project-id>
```

The project needs Vertex AI enabled. The voice model `gemini-3.8-live` runs in `us-central1`; the chat and memory models (`gemini-3.8-flash`) run on location `global`.

</details>

<details>
<summary><b>🛡️ Friday gateway</b> (sign in, no Cloud project)</summary>

Sign in from the app. The gateway in [`server/`](server/) verifies a Firebase ID token, meters a daily quota and calls Gemini with a server-held key, so no key ever ships in the app. See [`server/README.md`](server/README.md) to run your own.

</details>

<details>
<summary><b>💻 Local, on this Mac</b> (no cloud account)</summary>

Friday uses an MLX model server on `127.0.0.1`, Parakeet for speech to text, and Kokoro for speech out. Turn it on under Settings > Local Models; Friday asks before it downloads the runtime and the models, and stops the servers when local mode is turned off or Friday quits.

```bash
bash scripts/local-server.sh                    # downloads Qwen3.5-9B (4-bit, about 6 GB) on first run
FRIDAY_HOME=/tmp/friday-check FRIDAY_REGISTER_HOME=/tmp/friday-register swift run Friday --selftest local
```

Set `FRIDAY_LOCAL=1` to force local mode, `FRIDAY_LOCAL=0` to disable it, `FRIDAY_LOCAL_URL` for another OpenAI-compatible text endpoint, `FRIDAY_LOCAL_VISION_URL` for a vision endpoint, and `FRIDAY_LOCAL_MODEL` for a different model. Both endpoints must be running for screen-based tasks. Friday requests screenshots after screen actions and when it needs a fresh look; it does not stream the screen continuously in local mode.

</details>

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
- Today has no direct Mail or Calendar access; items come only from what was on screen, conversations, and what you add.

---

## 🔌 MCP tools

Other AI apps on your Mac can call:

`friday_recall` · `friday_remember` · `friday_core_memory` · `friday_today` · `friday_recent_activity` · `friday_search_activity` · `friday_snapshots` · `friday_chronicle` · `friday_time_report` · `friday_wiki` · `friday_about_me`

---

## 🗺️ Project layout

```
Sources/
├── Friday/       the app: agent, Live session, tools, memory, capture, dashboard, selftests
├── FridayUI/     notch island, drop composer, Today widget, shared Liquid Glass
└── IslandDemo/   render any island state without the agent
server/           Bun gateway on Cloud Run (sign-in, quota, server-held key)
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

`doctor` · `live` · `voice` · `audio` · `wake` · `dictation` · `idle` · `noise` · `push-to-talk` · `open-talk` · `end-mid-turn` · `chat` · `mcp` · `action` · `scroll` · `open-apps` · `memory-write` · `memory-read` · `capture` · `capture-live` · `writer` · `today` · `personal` · `extensive` · `reminders` · `guide` · `onboarding` · `soak`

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
