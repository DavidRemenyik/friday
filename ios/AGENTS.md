# ios

iPhone app (SwiftUI, iOS 26, iPhone portrait) with Share and Widget extensions, on top of `../FridayChat`. Distinct platform, build system (XcodeGen + xcodebuild) and QA harness, so it has its own file.

## STRUCTURE
```
ios/
├── project.yml   # XcodeGen source: targets Friday, Share, FridayWidget, UITests; schemes Friday, Walk
├── App/          # FridayApp.swift (screens), Account.swift (Session), Voice*.swift, Context*.swift, Intents.swift
├── Shared/       # Auth.swift (Settings, Keychain, Tokens), Handoff.swift, Today.swift; compiled into several targets
├── Share/        # share extension: <=4 images, text, 1 URL -> Handoff.save
├── Widget/       # Today widget, small/medium, refresh 30 min
├── UITests/      # Walk.swift (against harness), Gestures.swift (offline, -sampleScreen)
└── qa/harness.ts # local gateway + context + scripted model
```

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Sign-in | `App/Account.swift` | gateway `/signin` in `ASWebAuthenticationSession`; refresh token in keychain (`kSecAttrAccessibleAfterFirstUnlock`) so widget/intents work while locked |
| Tokens, URLs | `Shared/Auth.swift` | `Tokens: ChatAccount`; `Settings.sealed` pins gateway and context; only Firebase token exchange uses `URLSession.shared` |
| Home, chat screen | `App/FridayApp.swift` (609 lines) | `HomeView` wires `ChatEngine`, drawer, push events, `Handoff.take()`, `friday://ask` |
| Voice | `App/VoiceSession.swift`, `App/VoiceScreen.swift` | gateway `/v1/live` websocket, 16 kHz up / 24 kHz down; transcript saved to chat on close |
| Context area | `App/ContextView.swift`, `App/ContextPages.swift`, `App/ContextStore.swift` | Today, Memory, Days over `ContextClient.tool` |
| Mac agent events | `App/AgentEventsView.swift` | `/v1/context/events`, answers via `QuestionCardView` |
| Drawer gestures | `App/DrawerView.swift` | hit-tests for horizontal scrollers before claiming a drag |
| Siri/Shortcuts | `App/Intents.swift` | Ask, Talk, Remember |
| Debug fixtures | `App/SampleData.swift` | `-sampleScreen <case>` states |

## CONVENTIONS
- Edit `project.yml` only; `cd ios && xcodegen generate` writes `Friday.xcodeproj` and the three `Info.plist`s (all git-ignored).
- Extensions share code by compiling `Shared/` files directly, not via a framework: keep `Shared/` extension-safe (no `UIApplication.shared`).
- App group `group.com.kristianvastveit.friday` and a shared keychain group in all three entitlements. `friday://ask?text=` opens a new chat.
- Signing: `project.yml` carries the maintainer's team and manual Release profiles. Contributors build Debug for the simulator with their own team (`DEVELOPMENT_TEAM=<yours>`) or none (`CODE_SIGNING_ALLOWED=NO`); never commit a team change.

## DEBUG LAUNCH ARGUMENTS
Debug builds only, mirrored to the app group at start: `-idToken`, `-gatewayURL`, `-contextURL`, `-ask '<text>'`, `-voice YES`, `-voiceSeconds N`, `-context today|memory|days`, `-intentRemember '<text>'`, `-widgetPreview YES`, `-appearance system|light|dark`, `-sampleChat YES`, `-sampleScreen <case>`, `-seedAgentEvent YES`.

## QA HARNESS
`cd server && bun install` once, then `cd ios/qa && bun harness.ts`. Ports from `PORT_BASE` (8800): scripted model :8800 ("on my mac" calls `friday_mac_task`, "long" streams 30 paragraphs, "short" one line; also fakes Gemini Live with a tone and "Hello from Friday"), real gateway :8801, real context service :8802. Seeds a vault, writes a signed token to `qa/token.txt`. Env: `CHUNK_MS`, `SEED_AGENT_EVENT=1`, `TOKEN_FILE`.
```sh
xcrun simctl privacy <sim> grant microphone com.kristianvastveit.friday
xcrun simctl launch <sim> com.kristianvastveit.friday -idToken "$(cat qa/token.txt)" \
  -gatewayURL http://127.0.0.1:8801 -contextURL http://127.0.0.1:8802 -ask 'short'
xcrun simctl io <sim> screenshot out.png
```

## COMMANDS
```sh
cd ios && xcodegen generate
xcodebuild -project Friday.xcodeproj -scheme Friday -configuration Debug \
  -destination 'platform=iOS Simulator,id=<sim>' CODE_SIGNING_ALLOWED=NO build
# Walk: typing, sending, long reply, jump to latest, chat list, reopen, Context; ~1 min headless
TEST_RUNNER_TOKEN="$(cat qa/token.txt)" TEST_RUNNER_GATEWAY=http://127.0.0.1:8801 \
  TEST_RUNNER_CONTEXT=http://127.0.0.1:8802 TEST_RUNNER_SHOTS=<dir> \
  xcodebuild -project Friday.xcodeproj -scheme Walk -destination 'platform=iOS Simulator,id=<sim>' test
# offline gestures only
xcodebuild -project Friday.xcodeproj -scheme Walk -destination 'platform=iOS Simulator,id=<sim>' \
  -only-testing:UITests/Gestures test
```

## ANTI-PATTERNS
- Pass the simulator by id; `name=iPhone 17 Pro` does not resolve.
- No `xcrun simctl openurl` headless: its confirmation cannot be dismissed. Use `-ask`.
- `Walk` force-unwraps `TOKEN`, `GATEWAY`, `CONTEXT`, `SHOTS`: set all four `TEST_RUNNER_*` vars (xcodebuild strips the prefix).
- Voice processing raises `AVAudioEngineConfigurationChange`, which stops the engine; `VoiceAudio` must restart it.
- No gateway/context call on `URLSession.shared`: it skips attestation pinning.
