import AppKit
import Foundation
import FridayUI

private let inkSample = """
step(1); say("First I circle the thing and name it.");
ring(240, 160, 150, 60, "Save");
underline(520, 300, 180);
ink([[700, 420], [560, 320]], {arrow: true});
step(2); say("Then a badge, a highlight and a note.");
num(820, 180, 1);
highlight(240, 520, 360, 34);
label(900, 420, "Name pill");
write(900, 560, "A note from Friday");
line([[120, 700], [420, 690]], {tone: "orange", size: 4});
circle(160, 420, 46, {tone: "sky", size: 4});
"""

private struct DemoOptions {
    var fixedPhase: AgentPhase?
    var edge: DropEdge?
    var fraction: CGFloat = 0.5
    var hover = false
    var hoverAction: DropAction?
    var compose = false
    var projects = false
    var replying = false
    var draftOverride: String?
    var animateHoverDelay: TimeInterval?
    var animateComposeDelay: TimeInterval?
    var nudge = false
    var agentNotice = false
    var agentQuestion = false
    var agentLongQuestion = false
    var agentFinished = false
    var agentShortFinished = false
    var agents = false
    var agentHome = false
    var agentHomeEmpty = false
    var agentLaunch = false
    var agentLaunchNotify = false
    var agentOpen: Int?
    var zoo = false
    var zooHover = false
    var zooSelect: Int?
    var zooShot: String?
    var localLoading = false
    var micClosed = false
    var cursor = false
    var ink: String?
    var inkShot: String?
    var inkShotAfter: TimeInterval?
    var inkHidden = false
    var shotPath: String?
    var takeOverCard: String?
    var demoThrow = false
    var demoHoop = false
    var fridayOnboarding = false
    var fridayStep: FridayJumpStep?
    var fridayClean = false
    var fridayShot: String?
    var fridayShotsDir: String?
    var fridayFlightAt: Double?
    var fridayScreenShot: String?
    var glassStyle: GlassStyle?
    var clarity: Double?
    var appearance: NSAppearance.Name?
    var captionOverride: String?
    var actionOverride: String?
    var errorOverride: String?
    var avatar: EyeAvatar?
    var eyeColor: EyeColor?
    var mood: FaceMood?

    var holdsStaticState: Bool {
        fixedPhase != nil || edge != nil || hover || compose || animateHoverDelay != nil || animateComposeDelay != nil || nudge || agentNotice || agentQuestion || agentLongQuestion || agentFinished || agentShortFinished || agents || agentHome || agentHomeEmpty || agentLaunch || agentLaunchNotify || agentOpen != nil || zoo || localLoading || micClosed || cursor || ink != nil || takeOverCard != nil || demoThrow || demoHoop || fridayOnboarding
    }

    static func parse(arguments: [String]) -> DemoOptions {
        var opts = DemoOptions()
        var i = 1
        while i < arguments.count {
            let arg = arguments[i]
            let next = i + 1 < arguments.count ? arguments[i + 1] : nil
            switch arg {
            case "--phase":
                if let name = next, let phase = AgentPhase(rawValue: name.lowercased()) {
                    opts.fixedPhase = phase
                    i += 1
                } else {
                    let valid = AgentPhase.allCases.map(\.rawValue).joined(separator: ", ")
                    fputs("Unknown phase. Valid values: \(valid)\n", stderr)
                    exit(2)
                }
            case "--edge":
                if let name = next, let edge = DropEdge(rawValue: name.lowercased()) {
                    opts.edge = edge
                    i += 1
                } else {
                    let valid = DropEdge.allCases.map(\.rawValue).joined(separator: ", ")
                    fputs("Unknown edge. Valid values: \(valid)\n", stderr)
                    exit(2)
                }
            case "--fraction":
                if let num = next.flatMap(Double.init) {
                    opts.fraction = CGFloat(min(1, max(0, num)))
                    i += 1
                }
            case "--hover":
                opts.hover = true
            case "--hover-action":
                if let name = next, let action = DropAction(rawValue: name.lowercased()) {
                    opts.hoverAction = action
                    i += 1
                } else {
                    let valid = DropAction.allCases.map(\.rawValue).joined(separator: ", ")
                    fputs("Unknown hover action. Valid values: \(valid)\n", stderr)
                    exit(2)
                }
            case "--compose":
                opts.compose = true
            case "--projects":
                opts.compose = true
                opts.projects = true
            case "--replying":
                opts.replying = true
            case "--draft":
                if let val = next {
                    opts.draftOverride = val
                    i += 1
                }
            case "--animate-hover", "--hover-after":
                if let num = next.flatMap(Double.init) {
                    opts.animateHoverDelay = max(0.05, num)
                    i += 1
                } else {
                    opts.animateHoverDelay = 1.5
                }
            case "--animate-compose", "--compose-after":
                if let num = next.flatMap(Double.init) {
                    opts.animateComposeDelay = max(0.05, num)
                    i += 1
                } else {
                    opts.animateComposeDelay = 1.5
                }
            case "--nudge":
                opts.nudge = true
            case "--agent-notice":
                opts.agentNotice = true
            case "--agent-question":
                opts.agentQuestion = true
            case "--agent-long-question":
                opts.agentLongQuestion = true
            case "--agent-finished":
                opts.agentFinished = true
            case "--agent-short-finished":
                opts.agentShortFinished = true
            case "--agents":
                opts.agents = true
            case "--agent-home":
                opts.agentHome = true
            case "--agent-home-empty":
                opts.agentHomeEmpty = true
            case "--agent-launch":
                opts.agentLaunch = true
            case "--agent-launch-notify":
                opts.agentLaunchNotify = true
            case "--agent-open":
                if let num = next.flatMap(Int.init) {
                    opts.agentOpen = max(1, num)
                    i += 1
                } else {
                    opts.agentOpen = 1
                }
            case "--zoo":
                opts.zoo = true
            case "--zoo-hover":
                opts.zoo = true
                opts.zooHover = true
            case "--zoo-select":
                opts.zoo = true
                if let raw = next, let idx = Int(raw) {
                    opts.zooSelect = max(0, idx)
                    i += 1
                } else {
                    opts.zooSelect = 0
                }
            case "--zoo-shot":
                opts.zoo = true
                if let p = next {
                    opts.zooShot = p
                    i += 1
                }
            case "--local-loading":
                opts.localLoading = true
            case "--mic-closed":
                opts.micClosed = true
            case "--cursor":
                opts.cursor = true
            case "--ink":
                if let path = next, !path.hasPrefix("--"), let program = try? String(contentsOfFile: path, encoding: .utf8) {
                    opts.ink = program
                    i += 1
                } else {
                    opts.ink = inkSample
                }
            case "--ink-shot":
                opts.inkShot = next
                i += 1
            case "--takeover-card":
                opts.takeOverCard = next == "driving" ? "driving" : "ask"
                if next == "driving" || next == "ask" { i += 1 }
            case "--throw":
                opts.demoThrow = true
            case "--hoop":
                opts.demoHoop = true
            case "--friday-onboarding":
                opts.fridayOnboarding = true
            case "--friday-step":
                if let name = next, let step = FridayJumpStep(rawValue: name) {
                    opts.fridayOnboarding = true
                    opts.fridayStep = step
                    i += 1
                } else {
                    let valid = FridayJumpStep.allCases.map(\.rawValue).joined(separator: ", ")
                    fputs("Unknown friday step. Valid values: \(valid)\n", stderr)
                    exit(2)
                }
            case "--friday-clean":
                opts.fridayClean = true
            case "--friday-shot":
                if let path = next {
                    opts.fridayOnboarding = true
                    opts.fridayShot = path
                    i += 1
                }
            case "--friday-shots-dir":
                if let path = next {
                    opts.fridayOnboarding = true
                    opts.fridayShotsDir = path
                    i += 1
                }
            case "--friday-flight":
                opts.fridayOnboarding = true
                if let raw = next, let t = Double(raw) {
                    opts.fridayFlightAt = t
                    i += 1
                } else {
                    opts.fridayFlightAt = 0.48
                }
            case "--friday-screen-shot":
                if let path = next {
                    opts.fridayOnboarding = true
                    opts.fridayScreenShot = path
                    i += 1
                }
            case "--ink-hidden":
                opts.inkHidden = true
            case "--shot":
                if let p = next {
                    opts.shotPath = p
                    i += 1
                }
            case "--ink-shot-after":
                opts.inkShotAfter = next.flatMap(Double.init)
                i += 1
            case "--glass":
                if let name = next, let style = GlassStyle(rawValue: name.lowercased()) {
                    opts.glassStyle = style
                    i += 1
                } else {
                    let valid = GlassStyle.allCases.map(\.rawValue).joined(separator: ", ")
                    fputs("Unknown glass style. Valid values: \(valid)\n", stderr)
                    exit(2)
                }
            case "--clarity":
                if let num = next.flatMap(Double.init) {
                    opts.clarity = min(1, max(0, num))
                    i += 1
                } else {
                    fputs("Invalid clarity value. Expected 0..1\n", stderr)
                    exit(2)
                }
            case "--appearance":
                guard let name = next?.lowercased() else { break }
                switch name {
                case "light":
                    opts.appearance = .aqua
                case "dark":
                    opts.appearance = .darkAqua
                default:
                    fputs("Unknown appearance. Valid values: light, dark\n", stderr)
                    exit(2)
                }
                i += 1
            case "--avatar":
                if let name = next, let avatar = EyeAvatar(rawValue: name.lowercased()) {
                    opts.avatar = avatar
                    i += 1
                } else {
                    let valid = EyeAvatar.allCases.map(\.rawValue).joined(separator: ", ")
                    fputs("Unknown avatar. Valid values: \(valid)\n", stderr)
                    exit(2)
                }
            case "--eye-color":
                if let name = next, let color = EyeColor(rawValue: name.lowercased()) {
                    opts.eyeColor = color
                    i += 1
                } else {
                    let valid = EyeColor.allCases.map(\.rawValue).joined(separator: ", ")
                    fputs("Unknown eye color. Valid values: \(valid)\n", stderr)
                    exit(2)
                }
            case "--mood":
                if let name = next, let mood = FaceMood(rawValue: name.lowercased()) {
                    opts.mood = mood
                    i += 1
                } else {
                    let valid = FaceMood.allCases.map(\.rawValue).joined(separator: ", ")
                    fputs("Unknown mood. Valid values: \(valid)\n", stderr)
                    exit(2)
                }
            case "--caption":
                if let val = next {
                    opts.captionOverride = val
                    i += 1
                }
            case "--action":
                if let val = next {
                    opts.actionOverride = val
                    i += 1
                }
            case "--error":
                if let val = next {
                    opts.errorOverride = val
                    i += 1
                }
            default:
                break
            }
            i += 1
        }
        return opts
    }
}

private struct SpeechEnvelope {
    static func level(at t: Double, seed: Double) -> Float {
        let phraseGate = sin(t * 0.85 + seed) * 0.5 + 0.5
        let pauseDamp = phraseGate < 0.14 ? (phraseGate / 0.14) * 0.25 : 1.0
        let syllable1 = sin(t * 4.9 + seed) * 0.5 + 0.5
        let syllable2 = sin(t * 7.6 + seed * 1.7) * 0.5 + 0.5
        let cadence = sin(t * 2.1 + seed * 0.6) * 0.5 + 0.5
        let combined = (syllable1 * 0.45 + syllable2 * 0.30 + cadence * 0.25) * pauseDamp
        let shaped = pow(combined, 1.15)
        return Float(min(0.95, max(0.06, 0.08 + shaped * 0.84)))
    }
}

private struct DemoStage {
    let phase: AgentPhase
    let duration: TimeInterval
    let caption: String
    let actionText: String
    let errorText: String
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

private let options = DemoOptions.parse(arguments: CommandLine.arguments)

if let appearanceName = options.appearance {
    app.appearance = NSAppearance(named: appearanceName)
}
if let style = options.glassStyle {
    GlassSettings.style = style
}
if let clarity = options.clarity {
    GlassSettings.clarity = clarity
}
UserDefaults.standard.set((options.avatar ?? .classic).rawValue, forKey: FaceSettings.avatarKey)
UserDefaults.standard.set((options.eyeColor ?? .white).rawValue, forKey: FaceSettings.colorKey)
UserDefaults.standard.set((options.mood ?? .happy).rawValue, forKey: FaceSettings.moodKey)

MainActor.assumeIsolated {
    let state = AppState.shared

    state.perform = { action in
        print("DEMO_ACTION \(action.rawValue)")
        fflush(stdout)
        if action == .chat && !state.nudge.isEmpty {
            state.nudge = ""
        }
    }

    state.sendChat = { text in
        print("DEMO_CHAT_SEND \(text)")
        fflush(stdout)
        state.chat.append(ChatLine(fromUser: true, text: text))
        state.chatReplying = true
        state.chatAction = "Checking open windows…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            MainActor.assumeIsolated {
                state.chatReplying = false
                state.chatAction = ""
                state.chat.append(ChatLine(fromUser: false, text: "Got it — I checked your open windows and updated your notes."))
            }
        }
    }

    state.newChat = {
        print("DEMO_NEW_CHAT")
        fflush(stdout)
        state.chat = []
        state.chatReplying = false
        state.chatAction = ""
    }

    state.submitPrompt = { submission in
        print("DEMO_PROMPT_SUBMIT id=\(submission.itemID) mode=\(submission.mode.rawValue) answers=\(submission.answers.count) text=\(submission.text)")
        fflush(stdout)
        state.prompts.removeAll { $0.id == submission.itemID }
    }

    state.dismissPrompt = { id in
        print("DEMO_PROMPT_DISMISS id=\(id)")
        fflush(stdout)
        state.prompts.removeAll { $0.id == id }
    }

    state.markPromptInteracted = { id in
        print("DEMO_PROMPT_INTERACT id=\(id)")
        fflush(stdout)
    }

    if options.fridayOnboarding {
        if !options.fridayClean {
            app.setActivationPolicy(.regular)
            IslandController.shared.install(state: state)
        }
        if let dir = options.fridayShotsDir {
            Task { @MainActor in
                let ok = await FridayOnboardingCoordinator.shared.captureAllMatrix(into: URL(fileURLWithPath: dir))
                FridayOnboardingCoordinator.shared.close()
                exit(ok ? 0 : 1)
            }
        } else if let flightAt = options.fridayFlightAt {
            FridayOnboardingCoordinator.shared.show(initialStep: .whatIsFriday, clean: false)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                FridayOnboardingCoordinator.shared.flyMarkToIsland(pausedAt: flightAt)
                if let screenShot = options.fridayScreenShot {
                    try? await Task.sleep(for: .milliseconds(350))
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    proc.arguments = ["-x", screenShot]
                    try? proc.run()
                    proc.waitUntilExit()
                    print("FRIDAY_SCREEN_SHOT \(proc.terminationStatus == 0 ? "PASS" : "FAIL") flight \(screenShot)")
                    fflush(stdout)
                    FridayOnboardingCoordinator.shared.close()
                    exit(proc.terminationStatus == 0 ? 0 : 1)
                }
            }
        } else {
            FridayOnboardingCoordinator.shared.show(initialStep: options.fridayStep, clean: options.fridayClean)
            if let screenShot = options.fridayScreenShot {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(900))
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    proc.arguments = ["-x", screenShot]
                    try? proc.run()
                    proc.waitUntilExit()
                    print("FRIDAY_SCREEN_SHOT \(proc.terminationStatus == 0 ? "PASS" : "FAIL") \(options.fridayStep?.rawValue ?? "default") \(screenShot)")
                    fflush(stdout)
                    FridayOnboardingCoordinator.shared.close()
                    exit(proc.terminationStatus == 0 ? 0 : 1)
                }
            } else if let shot = options.fridayShot {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(550))
                    let ok = await FridayOnboardingCoordinator.shared.captureCurrentWindow(to: URL(fileURLWithPath: shot))
                    print("FRIDAY_SHOT \(ok ? "PASS" : "FAIL") \(options.fridayStep?.rawValue ?? "default") \(shot)")
                    fflush(stdout)
                    FridayOnboardingCoordinator.shared.close()
                    exit(ok ? 0 : 1)
                }
            }
        }
    } else {
        IslandController.shared.install(state: state)
    }

    if let edge = options.edge {
        IslandController.shared.setEdge(edge, fraction: options.fraction, persist: false)
    }

    if options.nudge {
        state.nudge = "Gate changed to B14 for your 3:20 PM flight."
    }

    let sampleQuestionItem = IslandPromptItem(
        id: "demo-q-1",
        kind: .agentQuestion,
        agent: "omo",
        sessionID: "sess-friday-ui",
        sessionTitle: "Island prompts",
        cwd: "/Users/kristianvastveit/projects/FRIDAY",
        surface: "mac",
        preview: "Question: Which transport should relay agent events?",
        summary: "Choosing the event channel for live agent prompt updates.",
        questions: [
            PromptQuestion(
                id: "transport",
                header: "Transport",
                question: "Which transport should relay live agent prompts to the island?",
                options: [
                    PromptOption(
                        label: "Local Unix socket",
                        description: "Zero-config IPC in Application Support with sub-millisecond delivery."
                    ),
                    PromptOption(
                        label: "Loopback HTTP + SSE",
                        description: "Easy to inspect with curl and works across sandboxed helper tools."
                    ),
                    PromptOption(
                        label: "Distributed notifications",
                        description: "Lightweight macOS broadcast without maintaining a persistent connection."
                    )
                ],
                multiSelect: false
            ),
            PromptQuestion(
                id: "behaviors",
                header: "Behaviors",
                question: "Which prompt behaviors should be enabled by default?",
                options: [
                    PromptOption(
                        label: "Hover preview expansion",
                        description: "Expand the interactive card smoothly after a brief hover over the bubble."
                    ),
                    PromptOption(
                        label: "Soundless visual dot",
                        description: "Show an amber dot for questions and mint dot when a turn finishes."
                    ),
                    PromptOption(
                        label: "Ask Friday routing",
                        description: "Allow switching from Direct reply to Ask Friday for extra context."
                    )
                ],
                multiSelect: true
            )
        ]
    )

    let sampleFinishedItem = IslandPromptItem(
        id: "demo-fin-1",
        kind: .agentFinished,
        agent: "omo",
        sessionID: "sess-friday-build",
        sessionTitle: "Release build",
        cwd: "/Users/kristianvastveit/projects/FRIDAY",
        surface: "mac",
        preview: "Mac app relaunched, push live, iOS build 266 on TestFlight",
        summary: """
        - Mac app is fixed and relaunched with accurate idle detection.
        - Gateway push notifications are live on Cloud Run.
        - iOS build 266 is uploaded to TestFlight with Push enabled.
        """
    )

    let sampleShortFinishedItem = IslandPromptItem(
        id: "demo-fin-short",
        kind: .agentFinished,
        agent: "omo",
        sessionID: "sess-ios-ship",
        sessionTitle: "iOS deploy",
        cwd: "/Users/kristianvastveit/projects/FRIDAY",
        surface: "mac",
        preview: "iOS build 266 is uploaded to TestFlight.",
        summary: "iOS build 266 is uploaded to TestFlight."
    )

    let longQuestionItem = IslandPromptItem(
        id: "demo-long-q-1",
        kind: .agentQuestion,
        agent: "omo",
        sessionID: "sess-long-test",
        sessionTitle: "Refactor auth & offline sync",
        cwd: "/Users/kristianvastveit/projects/FRIDAY",
        surface: "desktop",
        preview: "How should we structure the multi-device session sync and conflict resolution?",
        summary: "When both Mac and iPhone edit the same thread offline before reconnecting, we need a clear conflict policy so messages and tool results are never lost or duplicated.",
        questions: [
            PromptQuestion(
                id: "sync",
                header: "Conflict Policy",
                question: "How should we handle conflicting offline edits across Mac and iPhone when both devices reconnect to Cloud Context after working independently for several hours with interleaved tool calls?",
                options: [
                    PromptOption(
                        label: "Timestamp-ordered merge with per-message UUID deduplication",
                        description: "Preserves every user turn and assistant reply from both devices by merging arrays by stable message UUID and sorting chronologically, while flagging divergent branches cleanly."
                    ),
                    PromptOption(
                        label: "Fork into a second branch chat automatically on 409 conflict",
                        description: "Keeps the primary thread linear and untouched while creating a sibling chat holding the offline device's local turns so nothing is silently overwritten or interleaved out of order."
                    ),
                    PromptOption(
                        label: "Last-writer-wins with local backup snapshot before overwrite",
                        description: "Simplest protocol semantics; saves a recoverable local JSON snapshot of the overwritten draft before accepting the remote version from Cloud Context."
                    ),
                    PromptOption(
                        label: "Prompt the user to pick local vs remote per conflicting thread",
                        description: "Blocks background sync for that specific thread until you explicitly choose which version to keep in the chat header banner."
                    )
                ],
                multiSelect: false
            ),
            PromptQuestion(
                id: "notify",
                header: "Notifications",
                question: "Which events should also notify your phone?",
                options: [
                    PromptOption(label: "Agent questions", description: "Always push when waiting on your choice."),
                    PromptOption(label: "Task finishes", description: "Push when a long turn completes.")
                ],
                multiSelect: true
            )
        ]
    )

    let dockedDemoAgents: [IslandPromptItem] = [
        IslandPromptItem(
            id: "agent-dock-1",
            kind: .agentQuestion,
            agent: "omo",
            sessionID: "sess-auth-review",
            sessionTitle: "Auth review",
            cwd: "/Users/kristianvastveit/projects/FRIDAY",
            surface: "tui",
            preview: "Question: Should token refresh retry on 503?",
            summary: "Deciding retry backoff policy for gateway token refresh.",
            questions: [
                PromptQuestion(
                    id: "retry",
                    header: "Retry",
                    question: "Should token refresh retry automatically on transient 503 responses?",
                    options: [
                        PromptOption(label: "Exponential backoff", description: "Retry up to 3 times with jitter before surfacing an error."),
                        PromptOption(label: "Single immediate retry", description: "Retry once right away, then fall back to offline notice."),
                        PromptOption(label: "Fail fast", description: "Surface the outage immediately without background retries.")
                    ],
                    multiSelect: false
                )
            ],
            createdAt: Date().addingTimeInterval(-10)
        ),
        IslandPromptItem(
            id: "agent-dock-2",
            kind: .agentFinished,
            agent: "omo",
            sessionID: "sess-search-idx",
            sessionTitle: "Search index",
            cwd: "/Users/kristianvastveit/projects/FRIDAY",
            surface: "desktop",
            preview: "Rebuilt BM25 index across 142 notes in 18 ms.",
            summary: """
            - Rebuilt local BM25 recall index across 142 notes in 18 ms.
            - Verified top-5 recall precision on memory fixtures.
            """,
            createdAt: Date().addingTimeInterval(-20)
        ),
        IslandPromptItem(
            id: "agent-dock-3",
            kind: .agentQuestion,
            agent: "omo",
            sessionID: "sess-ui-polish",
            sessionTitle: "Island motion",
            cwd: "/Users/kristianvastveit/projects/FRIDAY",
            surface: "tui",
            preview: "Question: Keep spring bounce on wall dock shift?",
            summary: "Tuning docked eye pod animation when the island widens.",
            questions: [
                PromptQuestion(
                    id: "motion",
                    header: "Motion",
                    question: "How should docked pods move when Friday's island widens?",
                    options: [
                        PromptOption(label: "Crisp ease-out", description: "260 ms smooth glide without overshoot."),
                        PromptOption(label: "Light spring", description: "Match the island's hover spring feel.")
                    ],
                    multiSelect: false
                )
            ],
            createdAt: Date().addingTimeInterval(-30)
        ),
        IslandPromptItem(
            id: "agent-dock-4",
            kind: .agentFinished,
            agent: "Friday",
            sessionID: "sess-ci-watch",
            sessionTitle: "Release build",
            cwd: "/Users/kristianvastveit/projects/FRIDAY",
            surface: "mac",
            preview: "macOS build green and MiniChatTests passed.",
            summary: "macOS build green and all MiniChatTests passed cleanly.",
            createdAt: Date().addingTimeInterval(-40)
        )
    ]

    let runningDemoAgents: [RunningAgentJob] = [
        RunningAgentJob(
            id: "agent-run-tests",
            name: "Test suite",
            step: "Running MiniChatTests and layout checks",
            stepIndex: 1,
            totalSteps: 3,
            progress: 0.62,
            startedAt: Date().addingTimeInterval(-18)
        ),
        RunningAgentJob(
            id: "agent-run-notes",
            name: "Docs sync",
            step: "Updating FridayUI layout notes",
            stepIndex: 0,
            totalSteps: 2,
            progress: 0.35,
            startedAt: Date().addingTimeInterval(-42)
        )
    ]

    if options.zoo {
        let zooAgents: [RunningAgentJob] = [
            RunningAgentJob(
                id: "zoo-omo-scroll",
                name: "Fix chat scroll",
                agent: "omo",
                step: "Working…",
                latestOutput: "$ swift test --filter ScrollPerfTests\nRunning 6 tests...\n✓ testBottomAnchorStability (14 ms)\n✓ testHighVelocityWheel (28 ms)\nEditing Sources/FridayUI/DropComposerView.swift (lines 412-438)...",
                canSteer: true,
                startedAt: Date().addingTimeInterval(-35)
            ),
            RunningAgentJob(
                id: "zoo-pi-auth",
                name: "Audit token refresh",
                agent: "pi",
                step: "Working…",
                latestOutput: "Inspecting server/index.ts refresh middleware...\nFound missing 401 retry guard on /v1/turns.",
                canSteer: false,
                startedAt: Date().addingTimeInterval(-20)
            ),
            RunningAgentJob(
                id: "zoo-claude-docs",
                name: "Update release notes",
                agent: "claude",
                step: "Working…",
                latestOutput: "Drafting changelog entries from git log main..HEAD...",
                canSteer: true,
                startedAt: Date().addingTimeInterval(-8)
            ),
        ]
        state.runningAgents = zooAgents
        AgentZooController.shared.install(state: state)
        AgentZooController.shared.setPlacement(DropPlacement(edge: options.edge ?? .right, fraction: options.fraction), animated: false, persist: false)
        if options.zooHover {
            AgentZooController.shared.setForcedHover(true)
        }
        if let idx = options.zooSelect, idx < zooAgents.count {
            AgentZooController.shared.setForcedHover(true)
            AgentZooController.shared.selectAgent(zooAgents[idx].id)
        }
        if let zooShot = options.zooShot {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                MainActor.assumeIsolated {
                    let zooFrame = AgentZooController.shared.currentFrame
                    let cardFrame = AgentZooController.shared.cardFrame
                    let windows = NSApp.windows.filter { w in
                        w.isVisible && (w.frame == zooFrame || (!cardFrame.isEmpty && w.frame == cardFrame))
                    }
                    let union = windows.map(\.frame).reduce(CGRect.null) { $0.union($1) }
                    if !union.isNull, union.width > 1, union.height > 1 {
                        let pad: CGFloat = 18
                        let canvasSize = CGSize(width: ceil(union.width + pad * 2), height: ceil(union.height + pad * 2))
                        let image = NSImage(size: canvasSize)
                        image.lockFocus()
                        NSColor(calibratedWhite: 0.14, alpha: 1.0).setFill()
                        NSBezierPath(rect: CGRect(origin: .zero, size: canvasSize)).fill()
                        for w in windows {
                            guard let view = w.contentView else { continue }
                            view.layoutSubtreeIfNeeded()
                            let b = view.bounds
                            if let rep = view.bitmapImageRepForCachingDisplay(in: b) {
                                view.cacheDisplay(in: b, to: rep)
                                let dest = CGRect(
                                    x: w.frame.minX - union.minX + pad,
                                    y: w.frame.minY - union.minY + pad,
                                    width: w.frame.width,
                                    height: w.frame.height
                                )
                                rep.draw(in: dest)
                            }
                        }
                        image.unlockFocus()
                        if let tiff = image.tiffRepresentation,
                           let bmp = NSBitmapImageRep(data: tiff),
                           let png = bmp.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: zooShot))
                        }
                    }
                    NSApp.terminate(nil)
                }
            }
        }
    } else if options.agentHome {
        AgentEyesController.shared.setStaticMode(true)
        state.runningAgents = runningDemoAgents
        state.prompts = dockedDemoAgents
    } else if options.agentHomeEmpty {
        AgentEyesController.shared.setStaticMode(true)
        state.runningAgents = []
        state.prompts = []
        state.localAgentPrompts = []
    } else if options.agents || options.agentOpen != nil {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = dockedDemoAgents
    } else if options.agentQuestion {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [sampleQuestionItem, sampleFinishedItem]
    } else if options.agentLongQuestion {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [longQuestionItem]
    } else if options.agentShortFinished {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [sampleShortFinishedItem]
    } else if options.agentFinished {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [sampleFinishedItem]
    } else if options.agentNotice {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [sampleQuestionItem, sampleFinishedItem]
    }

    if options.localLoading {
        state.localMode = true
        state.localLoadingSince = Date().addingTimeInterval(-14)
        state.localLoadingStatus = "Loading local models…"
    }

    if options.compose || options.animateComposeDelay != nil {
        state.chat = [
            ChatLine(fromUser: true, text: "What’s left on my list before 3 PM?"),
            ChatLine(fromUser: false, text: "Two things: **Review Q2 pricing sheet** and reply to Sara about the Thursday launch notes."),
            ChatLine(fromUser: true, text: "Check if Chrome still has the pricing sheet open.")
        ]
        if options.replying {
            state.chatReplying = true
            state.chatAction = options.actionOverride ?? "Reading Google Chrome"
        } else {
            state.chat.append(ChatLine(fromUser: false, text: "Yes — it’s open in your second Chrome tab right next to GitHub."))
        }
    }

    let stages: [DemoStage] = [
        DemoStage(phase: .idle, duration: 2.2, caption: "", actionText: "", errorText: ""),
        DemoStage(phase: .connecting, duration: 2.6, caption: "", actionText: "", errorText: ""),
        DemoStage(phase: .listening, duration: 3.4, caption: "", actionText: "", errorText: ""),
        DemoStage(phase: .listening, duration: 2.6, caption: "Check my calendar and open Safari for flights to Tokyo", actionText: "", errorText: ""),
        DemoStage(phase: .thinking, duration: 3.0, caption: "", actionText: "", errorText: ""),
        DemoStage(phase: .acting, duration: 2.6, caption: "", actionText: "Opening Safari", errorText: ""),
        DemoStage(phase: .acting, duration: 2.6, caption: "", actionText: "Checking Calendar events", errorText: ""),
        DemoStage(phase: .speaking, duration: 3.4, caption: "On it. Your Tuesday afternoon is clear, and I pulled up three nonstop flights.", actionText: "", errorText: ""),
        DemoStage(phase: .speaking, duration: 2.8, caption: "Want me to hold the 11:20 AM departure on ANA?", actionText: "", errorText: ""),
        DemoStage(phase: .error, duration: 3.2, caption: "", actionText: "", errorText: "Lost connection to voice server")
    ]

    @MainActor
    func applyFixedPhase(_ phase: AgentPhase) {
        state.phase = phase
        state.micClosed = options.micClosed
        state.micLevel = 0
        state.outLevel = 0
        switch phase {
        case .idle:
            state.caption = options.captionOverride ?? ""
            state.actionText = options.actionOverride ?? ""
            state.errorText = options.errorOverride ?? ""
        case .connecting, .listening, .thinking:
            state.caption = options.captionOverride ?? ""
            state.actionText = ""
            state.errorText = ""
        case .speaking:
            state.caption = options.captionOverride ?? "On it. Your Tuesday afternoon is clear."
            state.actionText = ""
            state.errorText = ""
        case .acting:
            state.caption = options.captionOverride ?? ""
            state.actionText = options.actionOverride ?? "Opening Safari"
            state.errorText = ""
        case .error:
            state.caption = ""
            state.actionText = ""
            state.errorText = options.errorOverride ?? "Lost connection to voice server"
        }
    }

    var stageIndex = 0
    var elapsedInStage: TimeInterval = 0
    var simTime: Double = 0

    if options.holdsStaticState {
        let phase = options.fixedPhase ?? (options.cursor ? .acting : .idle)
        applyFixedPhase(phase)
        if let card = options.takeOverCard {
            let goal = "Trim the clip to five seconds and export it in 720p."
            if card == "driving" { TakeOverCard.shared.driving(goal) } else { TakeOverCard.shared.ask(goal) { print("DEMO_TAKEOVER \($0)"); fflush(stdout) } }
        }
        if let program = options.ink, let screen = NSScreen.main ?? NSScreen.screens.first {
            let overlay = InkOverlay.shared
            overlay.invisible = options.inkHidden
            overlay.dismissOnInput = options.inkShot == nil
            let shoot = { (delay: TimeInterval) in
                guard let shot = options.inkShot else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated {
                        overlay.snapshot(to: URL(fileURLWithPath: shot)) { saved in
                            print("INK_SHOT \(saved)")
                            fflush(stdout)
                            exit(saved ? 0 : 1)
                        }
                    }
                }
            }
            overlay.log = { text in
                print("INK_LOG \(text)")
                fflush(stdout)
            }
            overlay.dismissed = {
                print("INK_DISMISSED")
                fflush(stdout)
            }
            overlay.finished = { errors in
                print("INK_DONE errors=\(errors)")
                fflush(stdout)
                if options.inkShotAfter == nil { shoot(0.5) }
            }
            if overlay.begin(on: screen) {
                overlay.feed(program, done: true)
                if let delay = options.inkShotAfter { shoot(delay) }
            } else if options.inkShot != nil {
                exit(3)
            }
        }
        if options.cursor {
            let bounds = NSScreen.screens.first?.frame ?? .zero
            Thread.detachNewThread {
                var point = CGPoint(x: bounds.midX, y: bounds.midY)
                while true {
                    let target = CGPoint(x: .random(in: bounds.width * 0.15...bounds.width * 0.85), y: .random(in: bounds.height * 0.2...bounds.height * 0.85))
                    CursorHalo.glide(from: point, to: target) { _ in }
                    point = target
                    usleep(70_000)
                    CursorHalo.press(at: target)
                    usleep(useconds_t.random(in: 450_000...1_400_000))
                }
            }
        }
        if let delay = options.animateHoverDelay {
            IslandController.shared.triggerAnimatedHover(after: delay, action: options.hoverAction)
            print("DEMO_ARMED")
            fflush(stdout)
        } else if let delay = options.animateComposeDelay {
            IslandController.shared.triggerAnimatedCompose(after: delay, draft: options.draftOverride ?? "")
            print("DEMO_ARMED")
            fflush(stdout)
        } else if let openIndex = options.agentOpen {
            IslandController.shared.setForcedAgentPromptOpen(index: openIndex - 1)
        } else if options.agentHome || options.agentHomeEmpty {
            IslandController.shared.setForcedAgentHome(true)
        } else if options.agentLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                MainActor.assumeIsolated {
                    print("DEMO_AGENT_LAUNCH_START")
                    fflush(stdout)
                    AgentEyesController.shared.sendOff(id: "demo-agent-launch", name: "Research", duration: 1.0)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                MainActor.assumeIsolated {
                    let item = IslandPromptItem(
                        id: "demo-agent-launch",
                        kind: .agentFinished,
                        agent: "Research",
                        sessionID: "demo-agent-launch",
                        sessionTitle: "Flight check",
                        preview: "Found two nonstop departures tomorrow morning.",
                        summary: "Found two nonstop departures tomorrow morning with seats open."
                    )
                    state.upsertLocalAgentPrompt(item)
                    print("DEMO_AGENT_LAUNCH_DOCKED")
                    fflush(stdout)
                }
            }
        } else if options.agentLaunchNotify {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                MainActor.assumeIsolated {
                    print("DEMO_AGENT_NOTIFY_POST")
                    fflush(stdout)
                    NotificationCenter.default.post(
                        name: Notification.Name("FridayAgentLaunch"),
                        object: nil,
                        userInfo: [
                            "id": "demo-notify-agent",
                            "name": "Build Check",
                            "prompt": "Verify targets and tests",
                            "steps": ["Compiled Friday and IslandDemo", "Ran MiniChatTests green"],
                            "stepDuration": 1.1
                        ]
                    )
                }
            }
        } else if options.compose {
            IslandController.shared.setForcedCompose(true, draft: options.draftOverride ?? "", focus: false)
            if options.projects {
                let root = FileManager.default.currentDirectoryPath
                state.projects = [
                    DropProject(title: "FRIDAY", path: root, iconPath: root + "/Assets/AppIcon.png"),
                    DropProject(title: "friday-desktop", path: NSHomeDirectory() + "/projects/friday-desktop", letters: "FD", color: "sky"),
                    DropProject(title: "Harry-website", path: NSHomeDirectory() + "/projects/Harry-website", emoji: "\u{1F332}"),
                    DropProject(title: "musicroom", path: NSHomeDirectory() + "/projects/musicroom", letters: "MM", color: "green"),
                ]
                state.dropProjectPath = root
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { state.projectPickerOpen = true }
            }
        } else if options.agentQuestion || options.agentLongQuestion || options.agentFinished || options.agentShortFinished {
            IslandController.shared.setForcedPromptExpanded(true)
        } else if options.agentNotice {
            IslandController.shared.setForcedPromptExpanded(false)
        } else if options.hover {
            IslandController.shared.setForcedHover(true, action: options.hoverAction ?? .chat, showTooltip: true)
        }
        if options.demoHoop {
            let hoopEdge: DropEdge = options.edge == .left ? .left : .right
            IslandController.shared.showDemoHoop(edge: hoopEdge)
            print("DEMO_HOOP_READY")
            fflush(stdout)
            let vis = IslandController.shared.visibleFrame
            let sf = IslandController.shared.screenFrame
            let centerY = min(max(vis.minY + vis.height * 0.58, vis.minY + 130), vis.maxY - 120)
            let rimY = round(centerY - 56) + 28
            let rimCenterX = hoopEdge == .right ? (sf.maxX - 10 - 4 - 41) : (sf.minX + 10 + 4 + 41)
            let shotOrigin = CGPoint(x: rimCenterX + (hoopEdge == .right ? -240 : 240), y: rimY - 30)
            let vx: CGFloat = hoopEdge == .right ? 365 : -365
            let vy: CGFloat = 840

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                MainActor.assumeIsolated {
                    print("DEMO_HOOP_SHOT 1")
                    fflush(stdout)
                    IslandController.shared.launchDemoThrow(from: shotOrigin, velocity: CGVector(dx: vx, dy: vy), autoDismissHoop: false)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                MainActor.assumeIsolated {
                    print("DEMO_HOOP_STREAK \(IslandController.shared.hoopStreak)")
                    fflush(stdout)
                    print("DEMO_HOOP_SHOT 2")
                    fflush(stdout)
                    IslandController.shared.launchDemoThrow(from: shotOrigin, velocity: CGVector(dx: vx, dy: vy), autoDismissHoop: false)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) {
                MainActor.assumeIsolated {
                    print("DEMO_HOOP_STREAK \(IslandController.shared.hoopStreak)")
                    fflush(stdout)
                }
            }
        } else if options.demoThrow {
            let vis = IslandController.shared.visibleFrame
            let start = CGPoint(x: vis.minX + vis.width * 0.16, y: vis.minY + vis.height * 0.65)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                MainActor.assumeIsolated {
                    print("DEMO_THROW_LAUNCH 1")
                    fflush(stdout)
                    IslandController.shared.launchDemoThrow(from: start, velocity: CGVector(dx: 760, dy: 420), autoDismissHoop: true)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) {
                MainActor.assumeIsolated {
                    let catchPt = CGPoint(x: vis.minX + vis.width * 0.34, y: vis.minY + vis.height * 0.68)
                    let wasFlying = IslandController.shared.isFlying
                    IslandController.shared.simulateCatch(at: catchPt)
                    print("DEMO_CATCH wasFlying=\(wasFlying) nowFlying=\(IslandController.shared.isFlying)")
                    fflush(stdout)
                    IslandController.shared.launchDemoThrow(from: catchPt, velocity: CGVector(dx: 540, dy: 340), autoDismissHoop: true)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                MainActor.assumeIsolated {
                    let p = IslandController.shared.placement
                    print("DEMO_THROW_LANDED edge=\(p.edge.rawValue) fraction=\(String(format: "%.2f", p.fraction)) flying=\(IslandController.shared.isFlying)")
                    fflush(stdout)
                }
            }
        }
    } else {
        let initial = stages[0]
        state.phase = initial.phase
        state.caption = initial.caption
        state.actionText = initial.actionText
        state.errorText = initial.errorText
    }

    if let shotPath = options.shotPath {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            MainActor.assumeIsolated {
                if let win = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 10 }),
                   let view = win.contentView {
                    view.layoutSubtreeIfNeeded()
                    let bounds = view.bounds
                    if let rep = view.bitmapImageRepForCachingDisplay(in: bounds) {
                        view.cacheDisplay(in: bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: shotPath))
                        }
                    }
                }
                NSApp.terminate(nil)
            }
        }
    }

    Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
        MainActor.assumeIsolated {
            simTime += 0.05

            if !options.holdsStaticState {
                elapsedInStage += 0.05
                if elapsedInStage >= stages[stageIndex].duration {
                    elapsedInStage = 0
                    stageIndex = (stageIndex + 1) % stages.count
                    let next = stages[stageIndex]
                    state.phase = next.phase
                    state.caption = next.caption
                    state.actionText = next.actionText
                    state.errorText = next.errorText
                }
            }

            switch state.phase {
            case .listening:
                state.micLevel = state.micClosed ? 0 : SpeechEnvelope.level(at: simTime, seed: 0.4)
                state.outLevel = 0
            case .speaking:
                state.micLevel = 0
                state.outLevel = SpeechEnvelope.level(at: simTime, seed: 2.1)
            default:
                state.micLevel = 0
                state.outLevel = 0
            }
        }
    }
}

app.run()
