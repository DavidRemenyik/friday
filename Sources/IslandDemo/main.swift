import AppKit
import Foundation
import FridayUI

private struct DemoOptions {
    var fixedPhase: AgentPhase?
    var captionOverride: String?
    var actionOverride: String?
    var tasksOverride: Int?
    var errorOverride: String?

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
            case "--tasks":
                if let val = next, let count = Int(val) {
                    opts.tasksOverride = count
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
    let runningTasks: Int
    let errorText: String
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

private let options = DemoOptions.parse(arguments: CommandLine.arguments)

MainActor.assumeIsolated {
    let state = AppState.shared
    IslandController.shared.install(state: state)

    let stages: [DemoStage] = [
        DemoStage(phase: .idle, duration: 2.2, caption: "", actionText: "", runningTasks: 0, errorText: ""),
        DemoStage(phase: .connecting, duration: 2.6, caption: "", actionText: "", runningTasks: 0, errorText: ""),
        DemoStage(phase: .listening, duration: 3.4, caption: "", actionText: "", runningTasks: 0, errorText: ""),
        DemoStage(phase: .listening, duration: 2.6, caption: "Check my calendar and open Safari for flights to Tokyo", actionText: "", runningTasks: 0, errorText: ""),
        DemoStage(phase: .thinking, duration: 3.0, caption: "", actionText: "", runningTasks: 0, errorText: ""),
        DemoStage(phase: .acting, duration: 2.6, caption: "", actionText: "Opening Safari", runningTasks: 2, errorText: ""),
        DemoStage(phase: .acting, duration: 2.6, caption: "", actionText: "Checking Calendar events", runningTasks: 1, errorText: ""),
        DemoStage(phase: .speaking, duration: 3.4, caption: "On it. Your Tuesday afternoon is clear, and I pulled up three nonstop flights.", actionText: "", runningTasks: 0, errorText: ""),
        DemoStage(phase: .speaking, duration: 2.8, caption: "Want me to hold the 11:20 AM departure on ANA?", actionText: "", runningTasks: 0, errorText: ""),
        DemoStage(phase: .error, duration: 3.2, caption: "", actionText: "", runningTasks: 0, errorText: "Lost connection to voice server")
    ]

    @MainActor
    func applyFixedPhase(_ phase: AgentPhase) {
        state.phase = phase
        state.micLevel = 0
        state.outLevel = 0
        switch phase {
        case .idle:
            state.caption = options.captionOverride ?? ""
            state.actionText = options.actionOverride ?? ""
            state.runningTasks = options.tasksOverride ?? 0
            state.errorText = options.errorOverride ?? ""
        case .connecting:
            state.caption = options.captionOverride ?? ""
            state.actionText = ""
            state.runningTasks = 0
            state.errorText = ""
        case .listening:
            state.caption = options.captionOverride ?? ""
            state.actionText = ""
            state.runningTasks = 0
            state.errorText = ""
        case .thinking:
            state.caption = options.captionOverride ?? ""
            state.actionText = ""
            state.runningTasks = 0
            state.errorText = ""
        case .speaking:
            state.caption = options.captionOverride ?? "On it. Your Tuesday afternoon is clear, and I pulled up three nonstop flights."
            state.actionText = ""
            state.runningTasks = 0
            state.errorText = ""
        case .acting:
            state.caption = options.captionOverride ?? ""
            state.actionText = options.actionOverride ?? "Opening Safari"
            state.runningTasks = options.tasksOverride ?? 2
            state.errorText = ""
        case .error:
            state.caption = ""
            state.actionText = ""
            state.runningTasks = 0
            state.errorText = options.errorOverride ?? "Lost connection to voice server"
        }
    }

    var stageIndex = 0
    var elapsedInStage: TimeInterval = 0
    var simTime: Double = 0

    if let fixed = options.fixedPhase {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            MainActor.assumeIsolated {
                applyFixedPhase(fixed)
            }
        }
    } else {
        let initial = stages[0]
        state.phase = initial.phase
        state.caption = initial.caption
        state.actionText = initial.actionText
        state.runningTasks = initial.runningTasks
        state.errorText = initial.errorText
    }

    Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
        MainActor.assumeIsolated {
            simTime += 0.05

            if options.fixedPhase == nil {
                elapsedInStage += 0.05
                if elapsedInStage >= stages[stageIndex].duration {
                    elapsedInStage = 0
                    stageIndex = (stageIndex + 1) % stages.count
                    let next = stages[stageIndex]
                    state.phase = next.phase
                    state.caption = next.caption
                    state.actionText = next.actionText
                    state.runningTasks = next.runningTasks
                    state.errorText = next.errorText
                }
            }

            switch state.phase {
            case .listening:
                state.micLevel = SpeechEnvelope.level(at: simTime, seed: 0.4)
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
