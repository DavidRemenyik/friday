# FRIDAY

Native macOS menu bar app: talk to your Mac. Gemini Live (voice + screen frames on demand), on Vertex AI through the user's gcloud project or through the Friday gateway (`server/`), controls the desktop through local tools, hands long tasks to a Gemini worker, and keeps local memory. User-facing docs: README.md.

## Layout
- `Sources/Friday/`: the app. `Agent.swift` (conversation flow, persona prompt, talk key), `LiveSession.swift` (Live websocket), `AudioIO.swift`, `Screen.swift`, `Computer.swift` (accessibility + input), `Tools.swift` (tool declarations shared by Live and worker), `Workers.swift`, `Memory.swift` (core.md + SQLite), `ActivityStore.swift` (local `activity.sqlite`), `Capture.swift` (passive front-window capture, pause/ignore list, exclusions, secret masking), `Chronicle.swift` (hourly/daily/weekly/monthly summaries, recent activity, time reports), `Personal.swift` (entity wiki + weekly `profile.md`), `Proactive.swift` (reminders, morning brief, evening wrap, nudges), `Extensive.swift` (opt-in screenshot + OCR history under `frames/`, 14-day retention), `Dashboard.swift` + `DashboardPages.swift` + `DashboardSettingsPages.swift` + `DashboardMemoryPages.swift` (Liquid Glass dashboard), `Guide.swift` (built-in manual), `Writer.swift` + `WriterOverlay.swift` (right Option in a focused text field: reply, fix, continue, edit bar; `TalkKey.Gesture` in `App.swift` decides tap, double tap, hold), `Today.swift` (to-dos from conversations and from `salient_flags` in the activity store, each backed by a quote from its snapshot), `Onboarding.swift`, `MCPServer.swift` (exposes memory, Today, task, plus `friday_recent_activity`, `friday_search_activity`, `friday_snapshots`, `friday_chronicle`, `friday_time_report`, `friday_wiki`, `friday_about_me`), `Google.swift` (gcloud ADC auth, Vertex calls), `App.swift` (menu bar, hotkeys), `Selftest.swift`, `Chat.swift` + `ChatWindow.swift` (text chat), `Account.swift` (gateway sign-in), `MCPClient.swift` (other MCP servers) + `MCPRegistration.swift` (adds Friday to Claude Code, Codex, VS Code), `ExtensiveAudio.swift`, `MenuIcons.swift`, `Support.swift` (`Config`, `Log`, `FridayError`). How they connect, and the steps for adding a tool: `Sources/Friday/AGENTS.md`.
- `Sources/FridayUI/`: notch island, drop, Today widget and the glass shared with the dashboard. `AppState.swift` is the contract between the agent and the UI. Layout and motion rules: `Sources/FridayUI/AGENTS.md`.
- `Sources/IslandDemo/`: `swift run IslandDemo --phase listening` shows one island state. `--edge left|right|bottom|notch`, `--hover`, `--hover-action chat`, `--compose` (drop composer with sample bubbles), `--replying`, `--today`, and `--hover-after 1.5` / `--compose-after 1.5` (trigger the transition after a delay, for frame captures) show the rest without touching the pointer.
- `scripts/bundle.sh`: release build, assembles and signs `.build/Friday.app` (hidden from Spotlight) with the icon from `Assets/AppIcon.png`, then installs it as `/Applications/Friday.app`. Signed with Developer ID, hardened runtime and `scripts/Friday.entitlements`.
- `scripts/release.sh`: bundle, then a signed `.build/Friday-<version>.dmg`, notarized through the keychain profile `friday-notary` (create once: `xcrun notarytool store-credentials friday-notary --key ~/.orbit-signing/AuthKey_UT2KT44DG9.p8 --key-id UT2KT44DG9 --issuer <issuer id>`), stapled and checked with `spctl`. Mac App Store is out: the sandbox forbids controlling other apps through accessibility, synthetic input and AppleScript. Overrides: `FRIDAY_SIGN_IDENTITY`, `FRIDAY_NOTARY_PROFILE`.
- `server/`: Bun gateway on Cloud Run (Firebase sign-in, daily quota, server-held Gemini key). See `server/AGENTS.md`.
- `site/`: static landing page (no build step; `main.js` defines the globals `$`, `$$`, `reduced` that `hero.js`, `fx.js`, `game.js` use). Hero video `site/media/friday-demo.mp4` is a web encode of the film. Serve it locally with `Bun.serve`. REA screenshots fail above about 16000 px viewport height, and the page pins with `vh`, so capture at 1440x900 with key presses.
- `film/`: HyperFrames demo film (`compositions/screen.html`, notes in `REVIEW.md`); its `AGENTS.md` is HyperFrames boilerplate. Run `npx hyperframes check --json`, then `npx hyperframes render --quality delivery --output renders/friday-demo.mp4`. `renders/` is git-ignored. Run `elevenlabs` as `env -u SSL_CERT_FILE -u SSL_CERT_DIR elevenlabs ...`.

## Code map
| Symbol | Location | Refs | Role |
|--------|----------|------|------|
| `FridayStyle` | `Sources/Friday/Dashboard.swift` | 172 | dashboard tokens (orange accent) |
| `Config` | `Sources/Friday/Support.swift` | 101 | settings, `home`, `project` |
| `Log.write` | `Sources/Friday/Support.swift` | 65 | `friday.log` |
| `GlassSettings` | `Sources/FridayUI/IslandTheme.swift` | ~40 | glass style for every window |
| `Screen` | `Sources/Friday/Screen.swift` | 37 | capture, frames to Live |
| `AppState` | `Sources/FridayUI/AppState.swift` | 27 | agent to UI contract |
| `Memory.shared` | `Sources/Friday/Memory.swift` | 27 | core.md + `memory.sqlite` |
| `Capture.shared` | `Sources/Friday/Capture.swift` | 23 | passive capture |

## Build and check
- `swift build --product Friday`, then `scripts/bundle.sh` for the app.
- Selftests hit the real service and print `SELFTEST PASS|FAIL <name>`: `FRIDAY_HOME=<scratch dir> .build/debug/Friday --selftest <name>`. Names: doctor, live, voice, audio, wake, idle, noise, push-to-talk, tap-to-talk, end-mid-turn, chat, mcp, action, scroll, open-apps, memory-write, memory-read, capture, capture-live, writer, today, personal, extensive, reminders, guide, onboarding, worker, worker-cancel, soak.
- `capture` runs off-screen on synthetic readings (masking, store, ledger, search, time report, summary). `capture-live` opens a TextEdit and a Finder fixture for about 5 s each to prove real windows are read; it fails if you take focus meanwhile.
- `dashboard-shots [dir]` is a visual review tool, not a regression test: it saves 19 window-only PNGs (`screencapture -l`) without activating Friday. Run it only when the dashboard or chat window changes, and look at the images.
- Run selftests one at a time; parallel screen captures hang. Always set `FRIDAY_HOME` so the user's memory in `~/Library/Application Support/Friday` is untouched. Also set `FRIDAY_REGISTER_HOME=<scratch>` for `mcp` and any real-app launch.
- Gateway: `cd server && bun test`.
- `action` passing is not proof: read the TextEdit document back with AppleScript.
- `doctor "Google Chrome"` prints exactly what `read_ui` returns for that app; `doctor` also prints `list_open` and captures each screen.
- `scroll` and `open-apps` drive Friday on the user's real windows (`scroll` saves page screenshots to $TMPDIR; look at them, a playing clock alone also changes pixels). `open-apps` needs Chrome with two or more tabs and restores the active tab.
- AppleScript `tell application "Google Chrome"` can hit a second Chrome instance (an automation browser) and see 0 windows; Chrome tabs then come from accessibility (titles only, ids like t3).
- Chrome's full-screen vertical tab strip is not hit-testable through accessibility, and Friday aims poorly at the 56 pt strip; she uses list_open/switch_tab for tabs.

## Facts that cost time to learn
- Live model `gemini-3.8-live` works only in `us-central1`; worker and memory models only on location `global`. Project comes from `gcloud config`.
- Hold-to-talk needs `realtimeInput.audioStreamEnd` on release, or the service never answers.
- The worker must put screenshots inside `functionResponse.parts`, not beside them.
- Echo-cancelling setup takes ~1 s, so `AudioIO` prepares once and only starts/stops per conversation.
- Chrome exposes a page's text and address through an accessibility web area (seen 2026-11-26); capture reads both from there, because the AppleScript route can reach a headless automation Chrome. A page without a web area still needs the screen image, and extensive capture then uses OCR.
- Screen frames go to Live only when a conversation opens, when speech starts after 3 s of quiet, after screen-changing tools (`Tools.changesScreen`), and on `look_at_screen`; the old 1 fps stream was most of the Live bill.
- The wake word (`WakeWord.swift`) is Apple's SpeechAnalyzer/SpeechTranscriber on device, matching `Config.wakePhrase` (default "Hey Friday") as whole consecutive words; `Config.wakeChanged` restarts it when the dashboard or menu changes the phrase or toggle; the first start downloads the model (~6 s), and it needs no speech-recognition prompt.
- `writer` opens its own fixture window and takes focus for a few seconds; it drives the writer directly with a stubbed generator plus one real model call. Real-field checks need a text field focused in another app and synthetic right Option events.
- Today has no direct Mail or Calendar reads (user decision 2026-11-26): items come only from screen snapshots, conversations and manual entry.
- The omo shell's `SSL_CERT_FILE` breaks curl; probe HTTP from the eval kernel instead. Do not change certificate settings.

## Rules
- The user wants it slim: no extra abstractions. Overheard speech is handled only by the `ignore_audio` tool (three in a row ends the conversation) and the 30 s idle close they asked for; no further prompt guardrails.
- No comments in code unless essential.
- Git repo on `main` (initialized 2026-11-26 at the user's request); commit verified increments.
- Live QA on the real app opens the user's microphone: keep it short and delete memory it creates.
