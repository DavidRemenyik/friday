import AppKit
import SwiftUI

@MainActor
final class FridayLiveDesktopDirector: ObservableObject {
    static let shared = FridayLiveDesktopDirector()

    @Published var activePose: FridayIntroPose = .heroCenter
    @Published var cursorScreenPoint = CGPoint(x: 420, y: 260)
    @Published private(set) var handoffTask: String?

    private let eyes = AgentEyesController()
    private let eyesState = AppState()
    private var handoffID: String?
    private var dockTask: Task<Void, Never>?
    private var openedInk = false
    private var openedComposer = false

    func reset() {
        activePose = .heroCenter
        cursorScreenPoint = point(for: .heroCenter)
        if openedInk { InkOverlay.shared.dismiss() }
        closeComposer()
        openedInk = false
        dockTask?.cancel()
        dockTask = nil
        if let handoffID { eyesState.removeLocalAgentPrompt(id: handoffID) }
        handoffID = nil
        handoffTask = nil
    }

    private func point(for pose: FridayIntroPose) -> CGPoint {
        let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let top = NSScreen.screens.first?.frame.maxY ?? area.maxY
        let fractions: CGPoint
        switch pose {
        case .heroCenter: fractions = CGPoint(x: 0.38, y: 0.36)
        case .bottomRight: fractions = CGPoint(x: 0.68, y: 0.64)
        case .bottomLeft: fractions = CGPoint(x: 0.14, y: 0.64)
        }
        return CGPoint(
            x: max(area.minX + 16, min(area.minX + area.width * fractions.x, area.maxX - FridayIntroNarration.cardSize.width - 26)),
            y: max(top - area.maxY + 16, min(top - area.maxY + area.height * fractions.y, top - area.minY - FridayIntroNarration.cardSize.height - 34))
        )
    }

    func fire(_ cue: FridayIntroCue, state: FridayOnboardingState) {
        guard !state.cleanCaptureMode else { return }
        activePose = .bottomRight
        switch cue {
        case .writer(let text):
            cursorScreenPoint = point(for: .bottomRight)
            state.onPlaySound?("friday-text-open.wav")
            state.onIntroWrite?(text)
        case .draw(let program, let label):
            cursorScreenPoint = point(for: .bottomRight)
            state.onPlaySound?("friday-text-open.wav")
            draw(program, label: label, at: state.onIntroScreenTarget?() ?? cursorScreenPoint, state: state)
        case .typeAndPoint(let prompt, let label):
            cursorScreenPoint = point(for: .bottomRight)
            state.onPlaySound?("friday-text-open.wav")
            openedComposer = true
            IslandController.shared.setForcedCompose(true, draft: prompt)
            let target = state.onIntroScreenTarget?() ?? cursorScreenPoint
            CursorHalo.press(at: target)
            draw("ring", label: label, at: target, state: state)
        case .handOff(let task):
            closeComposer()
            activePose = .bottomLeft
            cursorScreenPoint = point(for: .bottomLeft)
            state.onPlaySound?("agent-launch.wav")
            sendOff(task: task)
        }
    }

    private func closeComposer() {
        if openedComposer { IslandController.shared.setForcedCompose(false) }
        openedComposer = false
    }

    private func draw(_ program: String, label: String, at point: CGPoint, state: FridayOnboardingState) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first,
              InkOverlay.shared.begin(on: screen, ink: state.pickedCursorColor.hex) else { return }
        openedInk = true
        let top = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let scale = 1280 / max(1, screen.frame.width)
        let x = Int((point.x - screen.frame.minX) * scale)
        let y = Int((point.y - (top - screen.frame.maxY)) * scale)
        let escapedLabel = label.replacingOccurrences(of: "\"", with: "")
        let drawing = program.contains("(") ? program : "ring(\(x), \(y), 130, 58, \"\(escapedLabel)\");"
        InkOverlay.shared.feed(drawing, done: true)
        InkOverlay.shared.finish()
    }

    private func sendOff(task: String) {
        handoffTask = task
        let id = "friday-intro-\(UUID().uuidString)"
        handoffID = id
        eyes.install(state: eyesState)
        let anchor = IslandController.shared.currentFrame
        let screen = (NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main)
        let metrics = ScreenMetrics.resolve(screenID: screen.flatMap { ScreenMetrics.identifier(for: $0) })
        eyes.updateIslandAnchor(rect: anchor, edge: .notch, screen: metrics, activePromptID: nil)
        eyes.sendOff(id: id, name: task, trackRunning: false) { [weak self] in
            guard let self, self.handoffID == id else { return }
            self.eyesState.upsertLocalAgentPrompt(IslandPromptItem(
                id: id, kind: .agentFinished, agent: task, preview: "", summary: ""
            ))
            self.dockTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.eyesState.removeLocalAgentPrompt(id: id)
                self?.handoffID = nil
                self?.handoffTask = nil
            }
        }
    }

    var dockedHandoff: String? {
        eyesState.dockedAgentPrompts.first { eyes.dockedSlotFrames[$0.id] != nil }?.agent
    }

    var handoffHasJobs: Bool { !eyesState.runningAgents.isEmpty }
}
