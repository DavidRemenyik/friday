# Sources/Friday - the app target

Executable target (38 files, ~14k lines): agent loop, tools, memory, capture, dashboard, selftests. Scored >15 (file count, symbol density, `Config` alone has ~100 references). The root file says what each main file does; this one covers how they connect.

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Add or change a tool | `Tools.swift` | see "Adding a tool" below |
| Session-only tools | `Agent.swift` `perform` | `end_conversation`, `look_at_screen`, `ignore_audio` |
| Live event handling | `Agent.swift` `handle`, `runTools` | results go back via `VoiceSession.sendToolResponses`: `LiveSession` (Gemini Live), `RealtimeSession` (OpenAI Realtime, when `Provider.shared.usesOpenAIVoice`: OpenAI backend with no Gemini key) or `LocalSession` |
| Persona prompt | `Agent.swift` `instruction(chat:)` | shared by voice and text chat |
| Text chat | `Chat.swift`: `Chat.shared.engine` is the shared `ChatEngine` from `FridayChat/`, given `MacTurns` (gateway `/v1/turns`), `MacTools` (`Tools.declarations(live: false)`, `Tools.run`) and a context client only while cloud context is on. `App.swift` mirrors the engine into `AppState` for the island composer | history in `Config.home/chats`; passive recall runs per turn; `Memory.learn` runs after replies; `Memory.consolidate` runs on new chat / idle / quit |
| Drop chat agent pick | `AppState.dropChatKind`, `AppState.sendFromDrop`, `App.swift` `state.sendChat`, `Subagents.direct` | every time the composer opens it starts on Friday herself (`dropChatKind` nil, sent to `Chat.shared`); Casual or Complex starts a thread in Friday Agent Chat through `handOff(ask: false)` with its own head, in the picked project; tapping the picked button clears it; the arrows button opens Friday Agent Chat. The old chat window and the dashboard Chat page were removed 2026-12-03 (user decision) |
| Island project picker | `DropComposerView.swift` `DropProjectIcon`, `DropProjectPicker`; `AppState.projects`, `dropProjectPath` (UserDefaults `friday.drop.project`), `projectPickerOpen`; `Subagents.projects`, `createProject`, `Desk.projects` | the composer's folder button shows the picked project's icon (logo file, emoji, else the letters and colour Friday Agent Chat shows; folder only before anything was picked; the pick is kept across launches and the list loads at launch) and opens a glass list in the bubble area; while it is open the composer text is the search, Return picks the top row, Esc closes it, and "New project" creates `~/projects/<name>` with `git init` and adds it to Friday Agent Chat. The list comes from Friday Agent Chat's `project list --json`. A Casual/Complex message with no project waits in `pendingProjectMessage` until one is picked. Friday's chat persona gets the picked project as her default hand-off folder. `swift run IslandDemo --projects [--draft text]` shows it |
| Tasks from the iPhone | `Subagents.direct(fromPhone:)`, `CloudContext.pullInbox` | an inbox item `friday_task` asks on the island (Start / Not now) unless `Config.relayAutomatic`, then starts a Casual thread in Friday Agent Chat; the inbox is checked every 20 s while cloud context is on |
| Settings | `Support.swift` `enum Config` | UserDefaults: `gatewayURL`, `contextURL`, `firebaseAPIKey`, `voice`, `appLanguage`, `voiceLanguage`, `wakeWord`, `wakePhrase`; debug only: `contextDigests`, `contextAttestationJWKS`, `contextTestIdentity` |
| Feature settings files | `Capture.swift` (`capture.json`) | JSON under `Config.home`, not UserDefaults |
| Storage root | `Config.home` | `FRIDAY_HOME` or `~/Library/Application Support/Friday` |
| Errors, logging, JSON | `Support.swift` | `FridayError`, `Log.write` -> `friday.log`, `JSON` typealias |
| Model calls | `Google.swift` `enum Vertex` (`generate`, `structured`, `stream`) + `Provider.swift` + `LocalLLM.swift` | routes to Friday Cloud / custom gateway, direct Gemini API key, OpenAI, OpenRouter, Anthropic, custom OpenAI-compatible endpoint (`provider.json` 0600), or local MLX servers when `Provider.shared.usesLocal` (`Config.localEnabled && LocalServer.shared.ready`); `Config.ready` / `Provider.shared.canTalk` gate features; computer use is off in local mode; with only an OpenAI key (`Provider.shared.usesOpenAIDrive`) the Computer Use extension drives with `gpt-5.4-mini` and plain function tools in screenshot pixels, which it maps to the 0-1000 grid `PluginHost.act` takes |
| Gateway / sign-in | `Account.swift` | Firebase refresh token in `account.json` (0600) under `Config.home`; see `server/AGENTS.md` |
| Cloud context | `CloudContext.swift` | off by default (`cloudContext`); seals records with `vault.key`, pushes changes per `cloud-sync.json` to `Config.contextURL` through `Account.contextRequest`, releases the key only after verifying the attestation JWT (digests from `scripts/context-digests.txt`); contract in `.omo/plans/cloud-context.md`. `chat:<uuid>` records are written by the user's devices through the service, never by this sync, so it never seeds them into its state and never deletes them |
| macOS permissions | `Permissions.swift` | `Permissions.shared[kind]`, `refresh()`, `failed(kind)`, `request(kind)`; `App.swift` `permission(_:_:)` turns changes into island notes and the restart |
| MCP client (other servers) | `MCPClient.swift` | `connections.json`, `MCPSelftest` |
| Skills | `Skills.swift` | `skills.json`, built-in snippets only (hosted MCP skills unavailable) |
| Extensions (plugins) | `Plugins.swift`, `DashboardStorePage.swift` | dylibs under `Config.home/plugins/` (`plugins.json`), loaded with `dlopen`; one C entry `friday_plugin(json) -> strdup'd json` with ops `describe`, `call`, `tick`, `stop`; a plugin that lists `uses` (screen, input, model, voice; must match the store listing, shown on the install card) also exports `friday_plugin_host` and gets `PluginHost.callback` to call Friday back; a tool with `narrates` runs non-blocking by voice and its `say` lines are spoken (`Agent.pluginAloud`); `Plugins.stop` reaches every such plugin when the user starts talking; tools must be prefixed with the id and match the store listing, as must instructions and tick, or the load is refused; tools join `Tools.declarations` and `dispatch`, instructions join the skills block in `Agent.instruction`, tick notes go to `state.nudge`. Store index: UserDefaults `pluginIndexURL`, default the raw `index.json` of `kristianvast/friday-extensions` (that repo builds, Developer ID signs and notarizes reviewed plugins, so library validation stays on); install checks the listing's SHA-256. A listing with `app` (a bundle name, e.g. Friday Desktop = `Friday Agent Chat.app`, published from friday-desktop's signed zip with the index repo's `publish-app.ts`) is a whole app: one click, no confirm card, unzips it, checks the signing team with `Updater.verifyAppSignature`, moves it to `/Applications` (UserDefaults `pluginAppsFolder` in tests) and opens it; the row shows Install, Open or Update by the installed `CFBundleShortVersionString`. `Desk.app` uses the helper inside Friday.app, then `/Applications/Friday Agent Chat.app`, then the older `/Applications/Friday Complex.app`. `plugins-store` installs every live store entry (apps into a scratch folder) |
| Built-in addons | `Support.swift` `enum Addon`, `DashboardStorePage.swift` `AddonRow`, `DashboardAddonPages.swift` | Animations (`addon.animations`, on by default: the `animate` tool and its prompt lines), Agent Sessions (`agentBridgeEnabled`, on by default: the agent tools and bridge notes) and Local Models (`addon.local`, off; counts as added while Incognito is on). Add/Remove rows sit in the Extensions page's Built in section, and each one's sidebar page (`.animations`, `.agents`, `.local`) shows only while it is added (user decision 2026-12-04). The sidebar groups are Memory, Friday, Extensions, System. `DashboardSection(collapseKey:)` makes a section collapsible and remembers it in UserDefaults; Connections uses it |
| Register Friday in Claude Code/Codex/VS Code | `MCPRegistration.swift` | runs at app launch on the real HOME |
| Wake word | `WakeWord.swift` | macOS 26 gate |
| Menu bar menu | `App.swift` `menuNeedsUpdate` | SF Symbol outlines, no color; includes **Run Onboarding** and **Incognito Mode** toggle wired to `LocalServer`; settings live in the dashboard |
| Dashboard style tokens | `Dashboard.swift` `enum FridayStyle` | mint accent (the site's tokens); chat blue lives in `FridayUI` |
| Entry / CLI modes | `main.swift` (`--selftest`, `--friday-onboarding`), `MCPServer.swift` (`--mcp`) | |
| Selftests | `Selftest.swift` `Selftest.run` switch | add a case; feature tests live as `static func selftest()` on their type |

## Adding a tool
1. Declaration in `Tools.declarations(live:)` (live-only tools gated by the flag).
2. Status label in the switch at the top of `Tools.swift`.
3. Handler: device switch in `Tools.swift`, or `Agent.perform` for session-level tools.
4. If it changes the screen, add it to `Tools.showsScreen` so Live gets a screenshot after it. Results go through `Tools.finished`: every one carries `status` (`ok` or `error`) and, when there is something to say, `message`.
5. MCP exposure: a case in `MCPServer.swift` plus its client-facing text in `MCPRegistration.swift`.
6. `Guide.swift` has its own topics; update the matching one.

## CONVENTIONS
- `@MainActor` on agent and UI classes (Agent, LiveSession, Account, Chat, Onboarding, Selftest, App). `Chronicle.Runner` is an actor. Stores (`ActivityStore`, `Computer`, `Capture`) are `@unchecked Sendable` with their own lock or serial queue.
- Tools return JSON error payloads and never throw across the Live boundary. Background passes log and retry on the next tick.
- Singletons via `.shared` (`Memory`, `Capture`, `ActivityStore`, `Computer`, `Account`, `Chat`, `Onboarding`).
- Hotspots: `DashboardSettingsPages.swift` 1059, `Dashboard.swift` 850, `DashboardMemoryPages.swift` 743, `DashboardPages.swift` 653, `Agent.swift` 594, `Selftest.swift` 562.

## ANTI-PATTERNS
- Launching the app or the `mcp` selftest without `FRIDAY_REGISTER_HOME=<scratch>` rewrites the user's real MCP client configs; `mcp` refuses to run without both scratch homes.
- To turn the wake word off for one QA process, pass `-wakeWord '<false/>'`; `NO`, `0` and `false` are ignored (`object as? Bool`).
- A memory-write check reads the `memory/notes/` and `memory/people/` files via `Memory.shared.recent()`, never `core.md` alone.
- Never use `make new document` in TextEdit tests: untitled documents autosave to iCloud, and TextEdit cannot open inside a full-screen Space. It is localized here (`Tekstredigering`, `Uten navn`).
- SourceKit shows stale "cannot find X" for newly added files; `swift build` is authoritative.
- Run screen-grabbing selftests only when touching those files; the user dislikes tests taking over the screen.
