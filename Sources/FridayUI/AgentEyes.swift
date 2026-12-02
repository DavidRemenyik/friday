import AppKit
import Combine
import SwiftUI

public extension Notification.Name {
    static let fridayAgentLaunch = Notification.Name("FridayAgentLaunch")
}

public enum AgentWallSide: Equatable, Sendable {
    case right
    case left
}

public struct AgentWallSlot: Equatable, Sendable {
    public let item: IslandPromptItem
    public let look: AgentEyeLook
    public let frame: CGRect
    public let side: AgentWallSide
    public let indexOnSide: Int
}

public enum AgentWallLayout {
    public static let podWidth: CGFloat = 48
    public static let podEarRadius: CGFloat = 6
    public static let podCornerRadius: CGFloat = 11
    public static let islandGap: CGFloat = 6
    public static let podGap: CGFloat = 4
    public static let edgeMargin: CGFloat = 12

    static func avoidSpan(
        islandRect: CGRect,
        islandEdge: DropEdge,
        islandScreenID: String,
        screen: ScreenMetrics
    ) -> ClosedRange<CGFloat> {
        if islandScreenID == screen.screenID && (islandEdge == .notch || islandEdge == .top) && islandRect.width > 1 {
            return islandRect.minX...islandRect.maxX
        }
        if screen.hasNotch {
            let half = screen.notchWidth * 0.5 + 8
            return (screen.notchCenterX - half)...(screen.notchCenterX + half)
        }
        let mid = screen.screenFrame.midX
        return (mid - 4)...(mid + 4)
    }

    static func slots(
        for items: [IslandPromptItem],
        avoidSpan: ClosedRange<CGFloat>,
        screen: ScreenMetrics,
        fridayColor: EyeColor = EyeColor.current
    ) -> [AgentWallSlot] {
        guard !items.isEmpty else { return [] }
        let podH: CGFloat = screen.hasNotch ? max(screen.notchHeight, 32) : 32
        let podY = round(screen.screenFrame.maxY - podH)
        let minX = screen.screenFrame.minX + edgeMargin
        let maxX = screen.screenFrame.maxX - edgeMargin

        var rightCount = 0
        var leftCount = 0
        var result: [AgentWallSlot] = []

        func xFor(side: AgentWallSide, index: Int) -> CGFloat {
            switch side {
            case .right:
                return round(avoidSpan.upperBound + islandGap + CGFloat(index) * (podWidth + podGap))
            case .left:
                return round(avoidSpan.lowerBound - islandGap - podWidth - CGFloat(index) * (podWidth + podGap))
            }
        }

        func fits(_ x: CGFloat) -> Bool {
            x >= minX && x + podWidth <= maxX
        }

        for (i, item) in items.enumerated() {
            let preferred: AgentWallSide = (i % 2 == 0) ? .right : .left
            let look = AgentEyeLook.derive(from: item.agentKey, avoiding: fridayColor)

            let chosen: (AgentWallSide, Int, CGFloat)? = {
                let primaryIdx = preferred == .right ? rightCount : leftCount
                let primaryX = xFor(side: preferred, index: primaryIdx)
                if fits(primaryX) {
                    return (preferred, primaryIdx, primaryX)
                }
                let alt: AgentWallSide = preferred == .right ? .left : .right
                let altIdx = alt == .right ? rightCount : leftCount
                let altX = xFor(side: alt, index: altIdx)
                if fits(altX) {
                    return (alt, altIdx, altX)
                }
                return nil
            }()

            guard let (side, idx, x) = chosen else { continue }
            if side == .right { rightCount += 1 } else { leftCount += 1 }
            result.append(AgentWallSlot(
                item: item,
                look: look,
                frame: CGRect(x: x, y: podY, width: podWidth, height: podH),
                side: side,
                indexOnSide: idx
            ))
        }
        return result
    }
}

@MainActor
public final class AgentEyesController {
    public static let shared = AgentEyesController()

    private enum DepartKind {
        case backToWork
        case dismissed
    }

    private weak var state: AppState?
    private var installed = false
    private var cancellables: Set<AnyCancellable> = []
    private var launchObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?

    private var islandRect: CGRect = .zero
    private var islandEdge: DropEdge = .notch
    private var islandScreen: ScreenMetrics = ScreenMetrics.resolve(screenID: nil)
    private var activePromptID: String?

    private var dockedPods: [String: AgentPodWindow] = [:]
    private var lastSlots: [String: AgentWallSlot] = [:]
    private var pendingReturns: Set<String> = []
    private var pendingDepartures: [String: DepartKind] = [:]
    private var activeFlights: [UUID: AgentFlightWindow] = [:]
    private var scriptedTasks: [String: Task<Void, Never>] = [:]
    private var tooltipWindow: AgentTooltipWindow?
    private var hoveredPodID: String?
    private var staticMode = false

    public var onSelectAgent: ((String) -> Void)?

    public init() {}

    public func install(state: AppState) {
        self.state = state
        guard !installed else {
            reconcile(animated: false)
            return
        }
        installed = true
        islandScreen = ScreenMetrics.resolve(screenID: nil)

        Publishers.CombineLatest(state.$prompts, state.$localAgentPrompts)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.reconcile(animated: true)
            }
            .store(in: &cancellables)

        launchObserver = NotificationCenter.default.addObserver(
            forName: .fridayAgentLaunch,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.handleLaunchNotification(notification)
            }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenChange()
            }
        }

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcile(animated: false)
            }
        }

        reconcile(animated: false)
    }

    public func setStaticMode(_ enabled: Bool) {
        staticMode = enabled
        if enabled {
            reconcile(animated: false)
        }
    }

    func updateIslandAnchor(
        rect: CGRect,
        edge: DropEdge,
        screen: ScreenMetrics,
        activePromptID: String?
    ) {
        let changed = islandRect != rect || islandEdge != edge || islandScreen != screen || self.activePromptID != activePromptID
        islandRect = rect
        islandEdge = edge
        islandScreen = screen
        self.activePromptID = activePromptID
        guard changed else { return }
        reconcile(animated: !staticMode)
    }

    public func prepareDeparture(itemID: String, backToWork: Bool) {
        pendingDepartures[itemID] = backToWork ? .backToWork : .dismissed
    }

    public func contains(screenPoint: CGPoint) -> Bool {
        dockedPods.values.contains { $0.contains(screenPoint: screenPoint) }
    }

    public var dockedSlotFrames: [String: CGRect] {
        dockedPods.mapValues(\.frame)
    }

    public func sendOff(
        id: String,
        name: String = "",
        step: String = "Working…",
        trackRunning: Bool = true,
        from origin: CGPoint? = nil,
        duration: TimeInterval = 0.95,
        completion: (() -> Void)? = nil
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trackRunning {
            let displayName = trimmedName.isEmpty ? "Agent" : trimmedName
            let displayStep = step.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Working…" : step
            state?.upsertRunningAgent(RunningAgentJob(id: id, name: displayName, step: displayStep))
        }
        let screen = resolvedWallScreen()
        let look = AgentEyeLook.derive(from: id)
        let start = origin ?? defaultLaunchOrigin(on: screen)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            completion?()
            return
        }
        let dir = look.launchDirection
        let topY = screen.screenFrame.maxY
        let p0 = start
        let p1 = CGPoint(x: start.x + dir * 100, y: topY - 108)
        let p2 = CGPoint(x: start.x + dir * 280, y: topY - 92)
        let p3 = CGPoint(x: start.x + dir * 440, y: topY + 34)
        runFlight(
            look: look,
            points: (p0, p1, p2, p3),
            duration: duration,
            fadeOutTail: true,
            scaleInHead: true,
            completion: completion
        )
    }

    public func launchScripted(
        id: String,
        name: String,
        prompt: String,
        steps: [String],
        stepDuration: TimeInterval = 2.0
    ) {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let agentID = trimmedID.isEmpty ? "agent-\(UUID().uuidString.lowercased())" : trimmedID
        let agentName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Agent" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stepList = steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let clampedStep = max(0.35, min(15.0, stepDuration))
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let initialStep = stepList.first ?? (trimmedPrompt.isEmpty ? "Working…" : trimmedPrompt)
        let total = max(1, stepList.count)

        scriptedTasks[agentID]?.cancel()
        sendOff(id: agentID, name: agentName, step: initialStep, trackRunning: false)
        state?.upsertRunningAgent(RunningAgentJob(
            id: agentID,
            name: agentName,
            step: initialStep,
            stepIndex: 0,
            totalSteps: total,
            progress: 1.0 / Double(total + 1)
        ))

        scriptedTasks[agentID] = Task { @MainActor [weak self] in
            for idx in 0..<total {
                if let self, let state = self.state {
                    let currentStep = idx < stepList.count ? stepList[idx] : initialStep
                    state.upsertRunningAgent(RunningAgentJob(
                        id: agentID,
                        name: agentName,
                        step: currentStep,
                        stepIndex: idx,
                        totalSteps: total,
                        progress: Double(idx + 1) / Double(total + 1)
                    ))
                }
                try? await Task.sleep(nanoseconds: UInt64(clampedStep * 1_000_000_000))
                if Task.isCancelled { return }
            }
            guard let self, let state = self.state else { return }
            let resultLine: String
            if let last = stepList.last {
                resultLine = stepList.count > 1
                    ? stepList.map { "- \($0)" }.joined(separator: "\n")
                    : last
            } else if !trimmedPrompt.isEmpty {
                resultLine = "Done: \(trimmedPrompt)"
            } else {
                resultLine = "\(agentName) finished."
            }
            let preview = stepList.last ?? (trimmedPrompt.isEmpty ? "\(agentName) finished." : trimmedPrompt)
            let item = IslandPromptItem(
                id: agentID,
                kind: .agentFinished,
                agent: agentName,
                sessionID: agentID,
                sessionTitle: trimmedPrompt.isEmpty ? agentName : String(trimmedPrompt.prefix(40)),
                preview: preview,
                summary: resultLine
            )
            state.removeRunningAgent(id: agentID)
            state.upsertLocalAgentPrompt(item)
            self.scriptedTasks.removeValue(forKey: agentID)
        }
    }

    public func handleLaunchNotification(_ notification: Notification) {
        let info = notification.userInfo ?? [:]
        let id = (info["id"] as? String) ?? "agent-\(UUID().uuidString.lowercased())"
        let name = (info["name"] as? String) ?? "Agent"
        let prompt = (info["prompt"] as? String) ?? ""
        let steps = (info["steps"] as? [String]) ?? []
        let stepDuration = (info["stepDuration"] as? Double) ?? 2.0
        launchScripted(id: id, name: name, prompt: prompt, steps: steps, stepDuration: stepDuration)
    }

    private func handleScreenChange() {
        islandScreen = ScreenMetrics.resolve(screenID: islandScreen.screenID)
        reconcile(animated: false)
    }

    private func resolvedWallScreen() -> ScreenMetrics {
        if islandScreen.screenFrame.width > 1 {
            return islandScreen
        }
        return ScreenMetrics.resolve(screenID: nil)
    }

    private func defaultLaunchOrigin(on screen: ScreenMetrics) -> CGPoint {
        if islandScreen.screenID == screen.screenID && islandRect.width > 1 {
            return CGPoint(x: islandRect.midX, y: islandRect.midY)
        }
        if screen.hasNotch {
            return CGPoint(x: screen.notchCenterX, y: screen.screenFrame.maxY - max(screen.notchHeight, 32) * 0.5)
        }
        return CGPoint(x: screen.screenFrame.midX, y: screen.screenFrame.maxY - 18)
    }

    private func reconcile(animated: Bool) {
        guard let state else { return }
        let screen = resolvedWallScreen()
        let items = state.dockedAgentPrompts
        let dockedKeys = Set(items.map(\.agentKey))
        if state.runningAgents.contains(where: { dockedKeys.contains($0.agentKey) }) {
            state.runningAgents.removeAll { dockedKeys.contains($0.agentKey) }
        }
        let avoid = AgentWallLayout.avoidSpan(
            islandRect: islandRect,
            islandEdge: islandEdge,
            islandScreenID: islandScreen.screenID,
            screen: screen
        )
        let slots = AgentWallLayout.slots(for: items, avoidSpan: avoid, screen: screen)
        let newByID = Dictionary(uniqueKeysWithValues: slots.map { ($0.item.id, $0) })

        let removedIDs = Set(lastSlots.keys).subtracting(newByID.keys)
        for id in removedIDs {
            let oldSlot = lastSlots.removeValue(forKey: id)
            let depart = pendingDepartures.removeValue(forKey: id) ?? .dismissed
            pendingReturns.remove(id)
            if hoveredPodID == id {
                hoveredPodID = nil
                tooltipWindow?.hide()
            }
            if let pod = dockedPods.removeValue(forKey: id) {
                pod.close()
            }
            if animated, !staticMode, let oldSlot, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                playDepartureFlight(from: oldSlot, kind: depart, on: screen)
            }
        }

        for slot in slots {
            let id = slot.item.id
            let isSelected = activePromptID == id
            let isNew = lastSlots[id] == nil
            lastSlots[id] = slot

            if let existing = dockedPods[id] {
                existing.update(slot: slot, isSelected: isSelected, animated: animated && !staticMode)
                if hoveredPodID == id {
                    showTooltip(for: slot)
                }
            } else if isNew && animated && !staticMode && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                guard !pendingReturns.contains(id) else { continue }
                pendingReturns.insert(id)
                playReturnFlight(to: slot, on: screen) { [weak self] in
                    guard let self else { return }
                    self.pendingReturns.remove(id)
                    guard let latestSlot = self.lastSlots[id] else { return }
                    self.mountPod(for: latestSlot, isSelected: self.activePromptID == id)
                }
            } else if !pendingReturns.contains(id) {
                mountPod(for: slot, isSelected: isSelected)
            }
        }
    }

    private func mountPod(for slot: AgentWallSlot, isSelected: Bool) {
        let id = slot.item.id
        if let existing = dockedPods[id] {
            existing.update(slot: slot, isSelected: isSelected, animated: false)
            return
        }
        let pod = AgentPodWindow(
            slot: slot,
            isSelected: isSelected,
            onClick: { [weak self] in
                guard let self else { return }
                self.tooltipWindow?.hide()
                self.onSelectAgent?(id)
            },
            onHoverChanged: { [weak self] hovering in
                guard let self else { return }
                if hovering {
                    self.hoveredPodID = id
                    if let current = self.lastSlots[id] {
                        self.showTooltip(for: current)
                    }
                } else if self.hoveredPodID == id {
                    self.hoveredPodID = nil
                    self.tooltipWindow?.hide()
                }
            }
        )
        dockedPods[id] = pod
        pod.show()
    }

    private func showTooltip(for slot: AgentWallSlot) {
        let status = slot.item.isQuestion ? "Question" : "Done"
        let text = "\(slot.item.sourceLabel) · \(status)"
        let tip = tooltipWindow ?? {
            let w = AgentTooltipWindow()
            tooltipWindow = w
            return w
        }()
        tip.show(text: text, below: slot.frame, in: resolvedWallScreen().screenFrame)
    }

    private func playReturnFlight(to slot: AgentWallSlot, on screen: ScreenMetrics, completion: @escaping () -> Void) {
        let dir: CGFloat = slot.side == .right ? 1 : -1
        let target = CGPoint(x: slot.frame.midX, y: slot.frame.midY)
        let topY = screen.screenFrame.maxY
        let p0 = CGPoint(x: target.x + dir * 280, y: topY + 26)
        let p1 = CGPoint(x: target.x + dir * 180, y: topY - 90)
        let p2 = CGPoint(x: target.x + dir * 48, y: topY - 56)
        let p3 = target
        runFlight(
            look: slot.look,
            points: (p0, p1, p2, p3),
            duration: 0.58,
            fadeOutTail: false,
            scaleInHead: true,
            completion: {
                IslandHaptics.play(.notificationArrived)
                completion()
            }
        )
    }

    private func playDepartureFlight(from slot: AgentWallSlot, kind: DepartKind, on screen: ScreenMetrics) {
        let start = CGPoint(x: slot.frame.midX, y: slot.frame.midY)
        let dir: CGFloat = slot.side == .right ? 1 : -1
        let topY = screen.screenFrame.maxY
        switch kind {
        case .backToWork:
            let p0 = start
            let p1 = CGPoint(x: start.x + dir * 70, y: topY - 82)
            let p2 = CGPoint(x: start.x + dir * 210, y: topY - 68)
            let p3 = CGPoint(x: start.x + dir * 350, y: topY + 30)
            runFlight(look: slot.look, points: (p0, p1, p2, p3), duration: 0.65, fadeOutTail: true, scaleInHead: false, completion: nil)
        case .dismissed:
            let p0 = start
            let p1 = CGPoint(x: start.x + dir * 24, y: topY - 40)
            let p2 = CGPoint(x: start.x + dir * 72, y: topY - 22)
            let p3 = CGPoint(x: start.x + dir * 120, y: topY + 28)
            runFlight(look: slot.look, points: (p0, p1, p2, p3), duration: 0.36, fadeOutTail: true, scaleInHead: false, completion: nil)
        }
    }

    private func runFlight(
        look: AgentEyeLook,
        points: (CGPoint, CGPoint, CGPoint, CGPoint),
        duration: TimeInterval,
        fadeOutTail: Bool,
        scaleInHead: Bool,
        completion: (() -> Void)?
    ) {
        let id = UUID()
        let flight = AgentFlightWindow(look: look)
        activeFlights[id] = flight
        flight.fly(
            from: points.0,
            control1: points.1,
            control2: points.2,
            to: points.3,
            duration: duration,
            fadeOutTail: fadeOutTail,
            scaleInHead: scaleInHead
        ) { [weak self] in
            self?.activeFlights.removeValue(forKey: id)
            completion?()
        }
    }
}
