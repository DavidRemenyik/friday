import AppKit
import Combine
import SwiftUI

@MainActor
public final class AgentZooController {
    public static let shared = AgentZooController()
    private static let placementKey = "friday.agentZoo.placement.v1"

    private weak var state: AppState?
    private var model: AgentZooModel?
    private var zooPanel: AgentZooPanel?
    private var cardPanel: AgentZooPanel?
    private var tooltipWindow: AgentTooltipWindow?
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var eventMonitors: [Any] = []
    private var hoverCloseTimer: Timer?
    private var forcedHover = false
    private var installed = false
    private var follows = AgentZooLayout.followsScreen
    private var travelTimer: Timer?
    private var knownIDs: Set<String> = []
    private var arriving: Set<String> = []
    private var pendingOrigins: [String: CGPoint] = [:]
    private var lastOrigins: [String: (point: CGPoint, at: TimeInterval)] = [:]
    private var flights: [String: AgentFlightWindow] = [:]
    public var arrivalObserver: ((String) -> Void)?

    public init() {}

    public var homeScreenID: String {
        AgentZooLayout.followsScreen
            ? ScreenMetrics.screenContaining(point: NSEvent.mouseLocation).screenID
            : ScreenMetrics.resolve(screenID: placement.screenID).screenID
    }

    public func arrive(ids: [String], from origin: CGPoint) {
        for id in ids where !id.isEmpty { pendingOrigins[id] = origin }
    }

    public func takeDepartureOrigin(for id: String) -> CGPoint? {
        guard !id.isEmpty else { return nil }
        if let flight = flights.removeValue(forKey: id) {
            let pt = flight.currentCenter
            arriving.remove(id)
            flight.cancel()
            lastOrigins.removeValue(forKey: id)
            return pt
        }
        if let slot = slotFrames()[id] {
            lastOrigins.removeValue(forKey: id)
            return CGPoint(x: slot.midX, y: slot.midY)
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = lastOrigins.removeValue(forKey: id), now - cached.at <= 10 {
            return cached.point
        }
        return nil
    }

    public func followPointer(to point: CGPoint) {
        guard AgentZooLayout.followsScreen, let model, let zooPanel, zooPanel.isVisible, travelTimer == nil,
              !model.isLifted, !model.isHovered, model.selectedAgentID == nil,
              !ScreenMetrics.resolve(screenID: model.placement.screenID).screenFrame.contains(point),
              NSScreen.screens.contains(where: { $0.frame.contains(point) }) else { return }
        let target = ScreenMetrics.screenContaining(point: point)
        travel(to: DropPlacement(edge: model.placement.edge, fraction: model.placement.fraction, screenID: target.screenID))
    }

    public var placement: DropPlacement {
        model?.placement ?? Self.loadPlacement()
    }

    public var currentFrame: CGRect {
        guard let zooPanel, zooPanel.isVisible else { return .zero }
        return zooPanel.frame
    }

    public var cardFrame: CGRect {
        guard let cardPanel, cardPanel.isVisible else { return .zero }
        return cardPanel.frame
    }

    public var isExpanded: Bool {
        model?.isExpanded ?? false
    }

    public var selectedAgentID: String? {
        model?.selectedAgentID
    }

    public func install(state: AppState) {
        self.state = state
        if installed {
            reconcile(animated: false)
            return
        }
        installed = true
        let initialPlacement = Self.loadPlacement()
        let model = AgentZooModel(placement: initialPlacement)
        self.model = model

        let panel = makePanel(frame: CGRect(x: 0, y: 0, width: 44, height: 60), levelOffset: 3)
        panel.onDragStart = { [weak self] pt in self?.beginDrag(at: pt) }
        panel.onDragMove = { [weak self] pt in self?.updateDrag(to: pt) }
        panel.onDragEnd = { [weak self] pt in self?.endDrag(at: pt) }
        panel.onClick = { [weak self] pt in self?.handlePanelClick(atWindowPoint: pt) }
        panel.onEscape = { [weak self] in self?.selectAgent(nil) }
        attachHosting(
            AgentZooPillView(
                model: model,
                panelFrameProvider: { [weak panel] in panel?.frame ?? .zero },
                onHoverZoo: { [weak self] inside in self?.handleZooHover(inside) },
                onPointer: { [weak self] along in self?.handlePointer(along) }
            ),
            to: panel
        )
        self.zooPanel = panel

        let card = makePanel(frame: CGRect(x: 0, y: 0, width: AgentZooLayout.cardWidth, height: 190), levelOffset: 4)
        card.acceptsKey = true
        card.onEscape = { [weak self] in self?.selectAgent(nil) }
        attachHosting(
            AgentZooOutputCardView(
                model: model,
                onClose: { [weak self] in self?.selectAgent(nil) },
                onFocusInput: { [weak card] in card?.makeKey() },
                onSteer: { [weak self] id, text in self?.sendSteer(id: id, text: text) },
                onMeasuredHeight: { [weak self] h in
                    guard let self, let model = self.model else { return }
                    let clamped = min(AgentZooLayout.cardMaxHeight, max(120, ceil(h)))
                    if abs(model.cardMeasuredHeight - clamped) > 2 {
                        model.cardMeasuredHeight = clamped
                        self.layoutCard(animated: false)
                    }
                }
            ),
            to: card
        )
        self.cardPanel = card

        Publishers.CombineLatest3(state.$runningAgents, state.$prompts, state.$localAgentPrompts)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in
                self?.reconcile(animated: true)
            }
            .store(in: &cancellables)

        state.$fullScreenVideo
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] hidden in self?.tuck(hidden) }
            .store(in: &cancellables)

        observers = [
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.layoutZoo(animated: false)
                    self?.layoutCard(animated: false)
                }
            },
            NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleFollowSettingChange()
                }
            }
        ]

        eventMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleOutsideClick()
                }
            },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53, self?.model?.selectedAgentID != nil {
                    self?.selectAgent(nil)
                    return nil
                }
                return event
            },
            NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.followPointer(to: NSEvent.mouseLocation)
                }
            },
            NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                self?.followPointer(to: NSEvent.mouseLocation)
                return event
            }
        ].compactMap { $0 }

        reconcile(animated: false)
    }

    private func makePanel(frame: CGRect, levelOffset: Int) -> AgentZooPanel {
        let panel = AgentZooPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + levelOffset)
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        FridayWindows.include(panel)
        return panel
    }

    private func attachHosting<Content: View>(_ rootView: Content, to panel: AgentZooPanel) {
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
    }

    private func tuck(_ hidden: Bool) {
        guard let model, let zooPanel else { return }
        guard !model.jobs.isEmpty, !model.isLifted else {
            zooPanel.alphaValue = hidden ? 0 : 1
            return
        }
        let home = restFrame(count: model.jobs.count, placement: model.placement)
        let wall = IslandController.wallFrame(home, edge: AgentZooLayout.normalizedEdge(model.placement.edge))
        if hidden { selectAgent(nil) }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            zooPanel.alphaValue = hidden ? 0 : 1
            return
        }
        if hidden {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                zooPanel.animator().setFrame(wall, display: true)
            }, completionHandler: { [weak self, weak zooPanel] in
                MainActor.assumeIsolated {
                    guard self?.state?.fullScreenVideo == true, let zooPanel else { return }
                    zooPanel.alphaValue = 0
                    zooPanel.setFrame(home, display: false)
                }
            })
        } else {
            zooPanel.setFrame(wall, display: false)
            zooPanel.alphaValue = 1
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                zooPanel.animator().setFrame(home, display: true)
            }
        }
    }

    private func handleFollowSettingChange() {
        let now = AgentZooLayout.followsScreen
        guard now != follows else { return }
        follows = now
        if now {
            followPointer(to: NSEvent.mouseLocation)
        } else {
            returnToSavedScreen()
        }
    }

    private func returnToSavedScreen() {
        guard !AgentZooLayout.followsScreen, travelTimer == nil, zooPanel?.isVisible == true, let model else { return }
        let saved = Self.loadPlacement()
        guard ScreenMetrics.resolve(screenID: saved.screenID).screenID != ScreenMetrics.resolve(screenID: model.placement.screenID).screenID else { return }
        selectAgent(nil)
        travel(to: saved)
    }

    private func edgeRoute(from start: CGPoint, to end: CGPoint, edge: DropEdge) -> [CGPoint] {
        IslandController.edgePath(
            from: start, to: end, edge: edge,
            frames: NSScreen.screens.map { ScreenMetrics.from(screen: $0).screenFrame },
            fromFrame: ScreenMetrics.screenContaining(point: start).screenFrame,
            toFrame: ScreenMetrics.screenContaining(point: end).screenFrame,
            inset: 22
        )
    }

    private func restFrame(count: Int, placement: DropPlacement) -> CGRect {
        let size = AgentZooLayout.pillSize(count: count, edge: placement.edge, expanded: false, dragging: false)
        return AgentZooLayout.panelFrame(size: size, placement: placement, screen: ScreenMetrics.resolve(screenID: placement.screenID))
    }

    private func travel(to placement: DropPlacement) {
        guard let model, let zooPanel else { return }
        let start = CGPoint(x: zooPanel.frame.midX, y: zooPanel.frame.midY)
        model.placement = placement
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            layoutZoo(animated: false)
            return
        }
        let rest = restFrame(count: model.jobs.count, placement: placement)
        let path = edgeRoute(from: start, to: CGPoint(x: rest.midX, y: rest.midY), edge: placement.edge)
        tooltipWindow?.hide()
        model.isLifted = true
        let size = AgentZooLayout.pillSize(count: model.jobs.count, edge: placement.edge, expanded: false, dragging: true)
        travelTimer = edgeGlide(along: path, step: { [weak zooPanel] point, _ in
            zooPanel?.setFrame(CGRect(x: round(point.x - size.width * 0.5), y: round(point.y - size.height * 0.5), width: size.width, height: size.height), display: true)
        }, done: { [weak self] in
            guard let self, let model = self.model else { return }
            self.travelTimer = nil
            model.isLifted = false
            self.layoutZoo(animated: true)
            self.returnToSavedScreen()
        })
    }

    private func glideIn(_ job: RunningAgentJob, from origin: CGPoint, toward placement: DropPlacement, count: Int) {
        let rest = restFrame(count: count, placement: placement)
        let path = edgeRoute(from: origin, to: CGPoint(x: rest.midX, y: rest.midY), edge: placement.edge)
        let flight = AgentFlightWindow(look: AgentEyeLook.derive(from: job.agentKey))
        flights[job.id] = flight
        arriving.insert(job.id)
        flight.glide(along: path) { [weak self] in
            guard let self else { return }
            self.flights.removeValue(forKey: job.id)
            self.arriving.remove(job.id)
            self.reconcile(animated: true)
            IslandHaptics.play(.notificationArrived)
            self.arrivalObserver?(job.id)
        }
    }

    public func remove() {
        hoverCloseTimer?.invalidate()
        hoverCloseTimer = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        eventMonitors.removeAll()
        travelTimer?.invalidate()
        travelTimer = nil
        knownIDs = []
        arriving = []
        pendingOrigins = [:]
        lastOrigins = [:]
        for flight in flights.values { flight.cancel() }
        flights.removeAll()
        cancellables.removeAll()
        tooltipWindow?.hide()
        tooltipWindow = nil
        cardPanel?.orderOut(nil)
        cardPanel?.close()
        cardPanel = nil
        zooPanel?.orderOut(nil)
        zooPanel?.close()
        zooPanel = nil
        model = nil
        installed = false
    }

    public func setPlacement(_ placement: DropPlacement, animated: Bool = false, persist: Bool = true) {
        let normalized = DropPlacement(
            edge: AgentZooLayout.normalizedEdge(placement.edge),
            fraction: min(0.92, max(0.08, placement.fraction)),
            screenID: placement.screenID
        )
        model?.placement = normalized
        if persist { Self.savePlacement(normalized) }
        layoutZoo(animated: animated)
        layoutCard(animated: animated)
    }

    public func setForcedHover(_ hover: Bool) {
        forcedHover = hover
        hoverCloseTimer?.invalidate()
        hoverCloseTimer = nil
        model?.isHovered = hover
        layoutZoo(animated: false)
        layoutCard(animated: false)
    }

    public func setForcedPointer(fraction: CGFloat) {
        guard let zooPanel else { return }
        let size = zooPanel.frame.size
        handlePointer((AgentZooLayout.isVertical(placement.edge) ? size.height : size.width) * fraction)
    }

    public func selectAgent(_ id: String?) {
        guard let model else { return }
        if let id, !model.jobs.contains(where: { $0.id == id }) {
            model.selectedAgentID = nil
        } else {
            if model.selectedAgentID != id {
                model.steerDraft = ""
            }
            model.selectedAgentID = id
        }
        tooltipWindow?.hide()
        layoutZoo(animated: true)
        layoutCard(animated: true)
        if model.selectedAgentID != nil {
            cardPanel?.orderFrontRegardless()
        } else {
            cardPanel?.orderOut(nil)
        }
    }

    public func clickForTest(at screenPoint: CGPoint) {
        guard let zooPanel else { return }
        let local = CGPoint(x: screenPoint.x - zooPanel.frame.minX, y: screenPoint.y - zooPanel.frame.minY)
        let now = ProcessInfo.processInfo.systemUptime
        let clicks: [(NSEvent.EventType, TimeInterval, Float)] = [
            (.leftMouseDown, 0, 1),
            (.leftMouseUp, 0.02, 0)
        ]
        for (type, dt, pressure) in clicks {
            if let event = NSEvent.mouseEvent(
                with: type,
                location: local,
                modifierFlags: [],
                timestamp: now + dt,
                windowNumber: zooPanel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: pressure
            ) {
                zooPanel.sendEvent(event)
            }
        }
    }

    public func slotFrames() -> [String: CGRect] {
        guard let model, let zooPanel, zooPanel.isVisible, !model.jobs.isEmpty else { return [:] }
        let size = zooPanel.frame.size
        let centers = AgentZooLayout.slotCenters(
            count: model.jobs.count,
            edge: model.placement.edge,
            expanded: model.isExpanded,
            dragging: model.isLifted,
            in: size,
            pointer: model.pointer
        )
        let slot = model.isExpanded ? AgentZooLayout.expandedSlot(count: model.jobs.count) : AgentZooLayout.compactSlotSize
        var out: [String: CGRect] = [:]
        for (idx, job) in model.jobs.enumerated() where idx < centers.count {
            let c = centers[idx]
            let screenY = zooPanel.frame.maxY - c.y
            let screenX = zooPanel.frame.minX + c.x
            out[job.id] = CGRect(x: screenX - slot * 0.5, y: screenY - slot * 0.5, width: slot, height: slot)
        }
        return out
    }

    private func handlePanelClick(atWindowPoint point: CGPoint) {
        guard let id = agentID(atWindowPoint: point) else { return }
        IslandHaptics.play(.optionSelected)
        selectAgent(model?.selectedAgentID == id ? nil : id)
    }

    private func agentID(atWindowPoint point: CGPoint) -> String? {
        guard let model, let zooPanel, !model.jobs.isEmpty else { return nil }
        let size = zooPanel.frame.size
        let centers = AgentZooLayout.slotCenters(
            count: model.jobs.count,
            edge: model.placement.edge,
            expanded: model.isExpanded,
            dragging: model.isLifted,
            in: size,
            pointer: model.pointer
        )
        let swiftUIY = size.height - point.y
        let slot = max(AgentZooLayout.compactPitch, model.isExpanded ? AgentZooLayout.expandedSlot(count: model.jobs.count) : AgentZooLayout.compactSlotSize)
        let maxDist = slot * 0.65
        var best: (id: String, dist: CGFloat)?
        for (idx, job) in model.jobs.enumerated() where idx < centers.count {
            let c = centers[idx]
            let d = hypot(point.x - c.x, swiftUIY - c.y)
            if d <= maxDist, best == nil || d < best!.dist {
                best = (job.id, d)
            }
        }
        return best?.id
    }

    private func handleZooHover(_ inside: Bool) {
        guard let model, !model.isLifted, travelTimer == nil else { return }
        if inside {
            hoverCloseTimer?.invalidate()
            hoverCloseTimer = nil
            if !model.isHovered {
                model.isHovered = true
                layoutZoo(animated: true)
                layoutCard(animated: true)
                handleAgentHover(model.hoveredAgentID)
            }
        } else if !forcedHover {
            model.hoveredAgentID = nil
            model.pointer = nil
            tooltipWindow?.hide()
            hoverCloseTimer?.invalidate()
            hoverCloseTimer = Timer.scheduledTimer(withTimeInterval: 0.24, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let model = self.model, !self.forcedHover else { return }
                    model.isHovered = false
                    self.layoutZoo(animated: true)
                    self.layoutCard(animated: true)
                }
            }
        }
    }

    private func handlePointer(_ along: CGFloat?) {
        guard let model, let zooPanel, !model.isLifted else { return }
        model.pointer = along
        var id: String?
        if let along {
            let centers = AgentZooLayout.slotCenters(
                count: model.jobs.count, edge: model.placement.edge, expanded: model.isExpanded,
                dragging: false, in: zooPanel.frame.size, pointer: along
            )
            let vertical = AgentZooLayout.isVertical(model.placement.edge)
            id = zip(model.jobs, centers).min { abs((vertical ? $0.1.y : $0.1.x) - along) < abs((vertical ? $1.1.y : $1.1.x) - along) }?.0.id
        }
        if id != model.hoveredAgentID { handleAgentHover(id) }
    }

    private func handleAgentHover(_ id: String?) {
        guard let model, !model.isLifted else { return }
        model.hoveredAgentID = id
        guard let id, model.isExpanded, model.selectedAgentID == nil,
              let job = model.jobs.first(where: { $0.id == id }),
              let slotFrame = slotFrames()[id] else {
            tooltipWindow?.hide()
            return
        }
        var parts: [String] = []
        let title = job.agent.isEmpty || job.agent == job.name ? job.name : "\(job.agent) · \(job.name)"
        parts.append(title)
        if job.totalSteps > 1 {
            parts.append("\(min(job.stepIndex + 1, job.totalSteps))/\(job.totalSteps)")
        } else if let pct = job.clampedProgress {
            parts.append("\(Int(round(pct * 100)))%")
        }
        let step = job.step.trimmingCharacters(in: .whitespacesAndNewlines)
        if !step.isEmpty && step != "Working…" {
            parts.append(step.count > 44 ? String(step.prefix(43)) + "…" : step)
        }
        let label = parts.joined(separator: " · ")
        let tip = tooltipWindow ?? {
            let w = AgentTooltipWindow()
            tooltipWindow = w
            return w
        }()
        let screen = ScreenMetrics.resolve(screenID: model.placement.screenID)
        tip.show(text: label, below: slotFrame, in: screen.screenFrame)
    }

    private func handleOutsideClick() {
        guard let model, model.selectedAgentID != nil else { return }
        let pt = NSEvent.mouseLocation
        let inZoo = zooPanel?.isVisible == true && (zooPanel?.frame.contains(pt) ?? false)
        let inCard = cardPanel?.isVisible == true && (cardPanel?.frame.contains(pt) ?? false)
        if !inZoo && !inCard {
            selectAgent(nil)
        }
    }

    private func beginDrag(at point: CGPoint) {
        guard let model, let zooPanel, travelTimer == nil else { return }
        hoverCloseTimer?.invalidate()
        hoverCloseTimer = nil
        tooltipWindow?.hide()
        model.selectedAgentID = nil
        cardPanel?.orderOut(nil)
        model.isLifted = true
        let dragSize = AgentZooLayout.pillSize(count: model.jobs.count, edge: model.placement.edge, expanded: false, dragging: true)
        let rect = CGRect(x: round(point.x - dragSize.width * 0.5), y: round(point.y - dragSize.height * 0.5), width: dragSize.width, height: dragSize.height)
        zooPanel.setFrame(rect, display: true)
        IslandHaptics.play(.optionSelected)
    }

    private func updateDrag(to point: CGPoint) {
        guard let model, model.isLifted, let zooPanel else { return }
        let size = zooPanel.frame.size
        zooPanel.setFrameOrigin(CGPoint(x: round(point.x - size.width * 0.5), y: round(point.y - size.height * 0.5)))
    }

    private func endDrag(at point: CGPoint) {
        guard let model, model.isLifted else { return }
        model.isLifted = false
        model.isHovered = forcedHover
        let landed = AgentZooLayout.latchPlacement(for: point)
        setPlacement(landed, animated: true, persist: true)
        IslandHaptics.play(.notificationArrived)
    }

    private func sendSteer(id: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model?.steerDraft = ""
        state?.steerRunningAgent(id, trimmed)
    }

    private func reconcile(animated: Bool) {
        guard let state, let model, let zooPanel else { return }
        let all = state.activeRunningAgents
        let nextIDs = Set(all.map(\.id))
        let now = ProcessInfo.processInfo.systemUptime
        lastOrigins = lastOrigins.filter { now - $0.value.at <= 10 }
        let currentSlots = slotFrames()
        let fallbackCenter: CGPoint? = zooPanel.isVisible
            ? CGPoint(x: zooPanel.frame.midX, y: zooPanel.frame.midY)
            : nil
        for departed in knownIDs.subtracting(nextIDs) {
            if let flight = flights.removeValue(forKey: departed) {
                lastOrigins[departed] = (flight.currentCenter, now)
                flight.cancel()
            } else if let slot = currentSlots[departed] {
                lastOrigins[departed] = (CGPoint(x: slot.midX, y: slot.midY), now)
            } else if let fallbackCenter {
                lastOrigins[departed] = (fallbackCenter, now)
            }
        }
        if !zooPanel.isVisible, arriving.isEmpty, AgentZooLayout.followsScreen {
            model.placement.screenID = ScreenMetrics.screenContaining(point: NSEvent.mouseLocation).screenID
        }
        let fresh = all.filter { !knownIDs.contains($0.id) }
        knownIDs = nextIDs
        arriving.formIntersection(knownIDs)
        let friday = IslandController.shared.currentFrame
        for job in fresh {
            let origin = pendingOrigins.removeValue(forKey: job.id) ?? (friday.isEmpty ? nil : CGPoint(x: friday.midX, y: friday.midY))
            if let origin { pendingOrigins = pendingOrigins.filter { $0.value != origin } }
            guard animated, let origin, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { continue }
            glideIn(job, from: origin, toward: model.placement, count: all.count)
        }
        let active = all.filter { !arriving.contains($0.id) }
        model.jobs = active
        if active.isEmpty {
            hoverCloseTimer?.invalidate()
            hoverCloseTimer = nil
            tooltipWindow?.hide()
            model.selectedAgentID = nil
            model.hoveredAgentID = nil
            model.isHovered = forcedHover
            cardPanel?.orderOut(nil)
            zooPanel.orderOut(nil)
            return
        }
        if let sel = model.selectedAgentID, !active.contains(where: { $0.id == sel }) {
            model.selectedAgentID = nil
            cardPanel?.orderOut(nil)
        }
        layoutZoo(animated: animated && zooPanel.isVisible)
        if !zooPanel.isVisible {
            zooPanel.orderFrontRegardless()
        }
        layoutCard(animated: animated)
    }

    private func layoutZoo(animated: Bool) {
        guard let model, let zooPanel, !model.jobs.isEmpty, !model.isLifted else { return }
        let screen = ScreenMetrics.resolve(screenID: model.placement.screenID)
        let size = AgentZooLayout.pillSize(count: model.jobs.count, edge: model.placement.edge, expanded: model.isExpanded, dragging: false)
        let target = AgentZooLayout.panelFrame(size: size, placement: model.placement, screen: screen)
        guard zooPanel.frame != target else { return }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                zooPanel.animator().setFrame(target, display: true)
            }
        } else {
            zooPanel.setFrame(target, display: true)
        }
    }

    private func layoutCard(animated: Bool) {
        guard let model, let zooPanel, let cardPanel else { return }
        guard model.selectedJob != nil, zooPanel.isVisible else {
            cardPanel.orderOut(nil)
            return
        }
        let screen = ScreenMetrics.resolve(screenID: model.placement.screenID)
        let target = AgentZooLayout.cardFrame(
            for: zooPanel.frame,
            edge: model.placement.edge,
            cardHeight: model.cardMeasuredHeight,
            screen: screen
        )
        if animated && cardPanel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                cardPanel.animator().setFrame(target, display: true)
            }
        } else {
            cardPanel.setFrame(target, display: true)
        }
        if !cardPanel.isVisible {
            cardPanel.orderFrontRegardless()
        }
    }

    private static func loadPlacement() -> DropPlacement {
        if let data = UserDefaults.standard.data(forKey: placementKey),
           let decoded = try? JSONDecoder().decode(DropPlacement.self, from: data) {
            return DropPlacement(edge: AgentZooLayout.normalizedEdge(decoded.edge), fraction: decoded.fraction, screenID: decoded.screenID)
        }
        let defaultEdge: DropEdge = IslandController.shared.placement.edge == .right ? .left : .right
        return DropPlacement(edge: defaultEdge, fraction: 0.5)
    }

    private static func savePlacement(_ placement: DropPlacement) {
        if let data = try? JSONEncoder().encode(placement) {
            UserDefaults.standard.set(data, forKey: placementKey)
        }
    }
}
