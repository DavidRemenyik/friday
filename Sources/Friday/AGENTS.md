# Sources/Friday - the app target

Executable target (38 files, ~14k lines): agent loop, tools, memory, capture, dashboard, selftests. Scored >15 (file count, symbol density, `Config` alone has ~100 references). The root file says what each main file does; this one covers how they connect.

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Add or change a tool | `Tools.swift` | see "Adding a tool" below |
| Session-only tools | `Agent.swift` `perform` | `end_conversation`, `look_at_screen`, `ignore_audio` |
| Which voice session opens | `Agent.swift` `start(woken:)` | wake word: `LiveSession`; talk key, menu and text: `CascadeSession`; Incognito: `LocalSession` |
| Talk-key voice turn | `CascadeSession.swift` `run`, `respond`, `speak` | `Ears` (socket from `Provider.liveRequest(ears:)`), brain stream through `Vertex.stream`, speech through `CascadeSession.voice` (`Vertex.chunks`); `draw`, `click` and `start_takeover` are handled in `run`, every other tool goes to `Agent.runTools` |
| Driving the screen | `TakeOver.swift` `begin`, `step`, `end` | the guard rails and one action; `TakeOver.drive` (chat, wake word) and `CascadeSession.drive` (talk key) are the two loops on top |
| Session event handling | `Agent.swift` `handle`, `runTools` | results go back via `sendToolResponses`; `.cue` runs when the audio queued before it has played (`AudioIO.cue`) |
| Persona prompt | `Agent.swift` `instruction(chat:)` | shared by voice and text chat |
| Text chat | `Chat.swift`: `Chat.shared.engine` is the shared `ChatEngine` from `FridayChat/`, given `MacTurns` (gateway `/v1/turns`), `MacTools` (`Tools.declarations(live: false)`, `Tools.run`) and a context client only while cloud context is on. `App.swift` mirrors the engine into `AppState` for the island composer | history in `Config.home/chats`; passive recall runs per turn; `Memory.learn` and `Today.noteExchange` run after replies; `Memory.consolidate` runs on new chat / idle / quit |
| Chat window | `ChatWindow.swift` | `ChatWindow.shared.show(fullScreen:activate:)`, opened by the island's arrows button (full screen), the menu's Chat Window and the dashboard's Chat page; `chat-shots [dir]` is its visual review tool (it enters full screen for a few seconds and makes one model call) |
| Tasks from the iPhone | `Chat.swift` `Relay`, `CloudContext.pullInbox` | an inbox item `friday_task` waits in `Relay.shared.pending` (banner with Run and Dismiss in the chat window, island note) unless `Config.relayAutomatic`; the inbox is checked every 20 s while cloud context is on |
| Settings | `Support.swift` `enum Config` | UserDefaults: `gatewayURL`, `contextURL`, `firebaseAPIKey`, `voice`, `wakeWord`, `wakePhrase`; debug only: `contextDigests`, `contextAttestationJWKS`, `contextTestIdentity` |
| Feature settings files | `Capture.swift` (`capture.json`) | JSON under `Config.home`, not UserDefaults |
| Storage root | `Config.home` | `FRIDAY_HOME` or `~/Library/Application Support/Friday` |
| Errors, logging, JSON | `Support.swift` | `FridayError`, `Log.write` -> `friday.log`, `JSON` typealias |
| Model calls | `Google.swift` `enum Vertex` (`generate`, `structured`, `stream`) + `Provider.swift` + `LocalLLM.swift` | routes to Friday Cloud / custom gateway, direct Gemini API key, OpenAI, OpenRouter, Anthropic, custom OpenAI-compatible endpoint (`provider.json` 0600), or local MLX servers when `Provider.shared.usesLocal` (`Config.localEnabled && LocalServer.shared.ready`); `Config.ready` / `Provider.shared.canTalk` gate features; `TakeOver` is disabled in local mode |
| Gateway / sign-in | `Account.swift` | Firebase refresh token in `account.json` (0600) under `Config.home`; see `server/AGENTS.md` |
| Cloud context | `CloudContext.swift` | off by default (`cloudContext`); seals records with `vault.key`, pushes changes per `cloud-sync.json` to `Config.contextURL` through `Account.contextRequest`, releases the key only after verifying the attestation JWT (digests from `scripts/context-digests.txt`); contract in `.omo/plans/cloud-context.md`. `chat:<uuid>` records are written by the user's devices through the service, never by this sync, so it never seeds them into its state and never deletes them |
| macOS permissions | `Permissions.swift` | `Permissions.shared[kind]`, `refresh()`, `failed(kind)`, `request(kind)`; `App.swift` `permission(_:_:)` turns changes into island notes and the restart |
| MCP client (other servers) | `MCPClient.swift` | `connections.json`, `MCPSelftest` |
| Register Friday in Claude Code/Codex/VS Code | `MCPRegistration.swift` | runs at app launch on the real HOME |
| Wake word | `WakeWord.swift` | macOS 26 gate |
| Menu bar menu | `App.swift` `menuNeedsUpdate` | SF Symbol outlines, no color; includes **Incognito Mode** toggle wired to `LocalServer`; settings live in the dashboard |
| Dashboard style tokens | `Dashboard.swift` `enum FridayStyle` | mint accent (the site's tokens); chat blue lives in `FridayUI` |
| Entry / CLI modes | `main.swift` (`--selftest`), `MCPServer.swift` (`--mcp`) | |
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
- Singletons via `.shared` (`Memory`, `Capture`, `Today`, `ActivityStore`, `Computer`, `Account`, `Chat`, `Onboarding`).
- Hotspots: `DashboardSettingsPages.swift` 1059, `Dashboard.swift` 850, `DashboardMemoryPages.swift` 743, `DashboardPages.swift` 653, `Agent.swift` 594, `Selftest.swift` 562.

## ANTI-PATTERNS
- Launching the app or the `mcp` selftest without `FRIDAY_REGISTER_HOME=<scratch>` rewrites the user's real MCP client configs; `mcp` refuses to run without both scratch homes.
- To turn the wake word off for one QA process, pass `-wakeWord '<false/>'`; `NO`, `0` and `false` are ignored (`object as? Bool`).
- A memory-write check reads the `memory/notes/` and `memory/people/` files via `Memory.shared.recent()`, never `core.md` alone.
- Never use `make new document` in TextEdit tests: untitled documents autosave to iCloud, and TextEdit cannot open inside a full-screen Space. It is localized here (`Tekstredigering`, `Uten navn`).
- SourceKit shows stale "cannot find X" for newly added files; `swift build` is authoritative.
- Run screen-grabbing selftests only when touching those files; the user dislikes tests taking over the screen.
