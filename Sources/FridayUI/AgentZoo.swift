import AppKit
import Combine
import FridayChat
import SwiftUI

public enum AgentZooLayout {
    public static let earRadius: CGFloat = 8
    public static let cornerRadius: CGFloat = 14
    public static let compactCross: CGFloat = 38
    public static let expandedCross: CGFloat = 44
    public static let compactSlotSize: CGFloat = 30
    public static let expandedSlotSize: CGFloat = 36
    public static let compactPitch: CGFloat = 20
    public static let expandedPitch: CGFloat = 40
    public static let dragPillHeight: CGFloat = 42
    public static let cardWidth: CGFloat = 340
    public static let cardMaxHeight: CGFloat = 310
    public static let cardGap: CGFloat = 10
    public static let followsScreenKey = "friday.agents.followScreen"

    public static var followsScreen: Bool {
        UserDefaults.standard.object(forKey: followsScreenKey) as? Bool ?? true
    }

    public static func normalizedEdge(_ edge: DropEdge) -> DropEdge {
        edge == .notch ? .top : edge
    }

    public static func isVertical(_ edge: DropEdge) -> Bool {
        let e = normalizedEdge(edge)
        return e == .left || e == .right
    }

    public static func pillSize(count: Int, edge: DropEdge, expanded: Bool, dragging: Bool) -> CGSize {
        let n = max(1, count)
        if dragging {
            let w = 16 + compactSlotSize + CGFloat(n - 1) * compactPitch
            return CGSize(width: ceil(w), height: dragPillHeight)
        }
        let pitch = expanded ? expandedPitch : compactPitch
        let slot = expanded ? expandedSlotSize : compactSlotSize
        let pad: CGFloat = expanded ? 14 : 10
        let mainLen = ceil(earRadius * 2 + pad + slot + CGFloat(n - 1) * pitch)
        let cross = expanded ? expandedCross : compactCross
        return isVertical(edge)
            ? CGSize(width: cross, height: mainLen)
            : CGSize(width: mainLen, height: cross)
    }

    public static func slotCenters(count: Int, edge: DropEdge, expanded: Bool, dragging: Bool, in size: CGSize) -> [CGPoint] {
        let n = max(0, count)
        guard n > 0 else { return [] }
        let pitch = (expanded && !dragging) ? expandedPitch : compactPitch
        let span = CGFloat(n - 1) * pitch
        if !dragging && isVertical(edge) {
            let startY = (size.height - span) * 0.5
            return (0..<n).map { CGPoint(x: size.width * 0.5, y: startY + CGFloat($0) * pitch) }
        } else {
            let startX = (size.width - span) * 0.5
            return (0..<n).map { CGPoint(x: startX + CGFloat($0) * pitch, y: size.height * 0.5) }
        }
    }

    static func panelFrame(size: CGSize, placement: DropPlacement, screen: ScreenMetrics) -> CGRect {
        let edge = normalizedEdge(placement.edge)
        let frac = min(0.92, max(0.08, placement.fraction))
        let sf = screen.screenFrame
        let x: CGFloat
        let y: CGFloat
        switch edge {
        case .left:
            x = sf.minX
            let usableH = max(0, sf.height - size.height - 64)
            y = round(sf.minY + 32 + usableH * frac)
        case .right:
            x = sf.maxX - size.width
            let usableH = max(0, sf.height - size.height - 64)
            y = round(sf.minY + 32 + usableH * frac)
        case .top, .notch:
            let usableW = max(0, sf.width - size.width - 64)
            var rawX = round(sf.minX + 32 + usableW * frac)
            if screen.hasNotch {
                let notchLeft = screen.notchCenterX - screen.notchWidth * 0.5 - 12
                let notchRight = screen.notchCenterX + screen.notchWidth * 0.5 + 12
                if rawX + size.width > notchLeft && rawX < notchRight {
                    rawX = (rawX + size.width * 0.5) < screen.notchCenterX
                        ? max(sf.minX + 16, notchLeft - size.width)
                        : min(sf.maxX - size.width - 16, notchRight)
                }
            }
            x = rawX
            y = sf.maxY - size.height
        case .bottom:
            let usableW = max(0, sf.width - size.width - 64)
            x = round(sf.minX + 32 + usableW * frac)
            y = round(screen.bottomFloorY)
        }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    static func latchPlacement(for point: CGPoint, screens: [NSScreen] = NSScreen.screens) -> DropPlacement {
        let screen = screens.first { $0.frame.contains(point) } ?? NSScreen.main ?? screens.first
        let metrics = ScreenMetrics.resolve(screenID: nil, screens: screens, main: screen)
        let sf = metrics.screenFrame
        let dLeft = abs(point.x - sf.minX)
        let dRight = abs(sf.maxX - point.x)
        let dTop = abs(sf.maxY - point.y)
        let dBottom = abs(point.y - metrics.bottomFloorY)
        let best = min(dLeft, dRight, dTop, dBottom)
        let edge: DropEdge
        let frac: CGFloat
        if best == dLeft {
            edge = .left
            frac = sf.height > 1 ? (point.y - sf.minY) / sf.height : 0.5
        } else if best == dRight {
            edge = .right
            frac = sf.height > 1 ? (point.y - sf.minY) / sf.height : 0.5
        } else if best == dTop {
            edge = .top
            frac = sf.width > 1 ? (point.x - sf.minX) / sf.width : 0.5
        } else {
            edge = .bottom
            frac = sf.width > 1 ? (point.x - sf.minX) / sf.width : 0.5
        }
        return DropPlacement(edge: edge, fraction: min(0.92, max(0.08, frac)), screenID: metrics.screenID)
    }

    static func cardFrame(for zooFrame: CGRect, edge: DropEdge, cardHeight: CGFloat, screen: ScreenMetrics) -> CGRect {
        let e = normalizedEdge(edge)
        let w = cardWidth
        let h = min(cardMaxHeight, max(120, cardHeight))
        let vf = screen.visibleFrame
        let x: CGFloat
        let y: CGFloat
        switch e {
        case .left:
            x = zooFrame.maxX + cardGap
            y = min(max(zooFrame.midY - h * 0.5, vf.minY + 12), vf.maxY - h - 12)
        case .right:
            x = zooFrame.minX - cardGap - w
            y = min(max(zooFrame.midY - h * 0.5, vf.minY + 12), vf.maxY - h - 12)
        case .top, .notch:
            x = min(max(zooFrame.midX - w * 0.5, vf.minX + 12), vf.maxX - w - 12)
            y = max(vf.minY + 12, zooFrame.minY - cardGap - h)
        case .bottom:
            x = min(max(zooFrame.midX - w * 0.5, vf.minX + 12), vf.maxX - w - 12)
            y = min(vf.maxY - h - 12, zooFrame.maxY + cardGap)
        }
        return CGRect(x: round(x), y: round(y), width: w, height: ceil(h))
    }
}

@MainActor
private final class AgentZooModel: ObservableObject {
    @Published var jobs: [RunningAgentJob] = []
    @Published var placement: DropPlacement
    @Published var isHovered = false
    @Published var hoveredAgentID: String?
    @Published var selectedAgentID: String?
    @Published var isLifted = false
    @Published var steerDraft = ""
    @Published var cardMeasuredHeight: CGFloat = 190

    var isExpanded: Bool {
        !isLifted && (isHovered || selectedAgentID != nil)
    }

    var selectedJob: RunningAgentJob? {
        guard let id = selectedAgentID else { return nil }
        return jobs.first { $0.id == id }
    }

    init(placement: DropPlacement) {
        self.placement = placement
    }
}

@MainActor
private final class AgentZooPanel: NSPanel {
    var onDragStart: ((CGPoint) -> Void)?
    var onDragMove: ((CGPoint) -> Void)?
    var onDragEnd: ((CGPoint) -> Void)?
    var onClick: ((CGPoint) -> Void)?
    var onEscape: (() -> Void)?
    var acceptsKey = false

    private var downScreen: CGPoint?
    private var dragging = false

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            onEscape?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        guard onDragStart != nil || onClick != nil else {
            super.sendEvent(event)
            return
        }
        switch event.type {
        case .leftMouseDown:
            downScreen = NSEvent.mouseLocation
            dragging = false
            super.sendEvent(event)
        case .leftMouseDragged:
            if let down = downScreen {
                let now = NSEvent.mouseLocation
                if !dragging && hypot(now.x - down.x, now.y - down.y) >= 5 {
                    dragging = true
                    onDragStart?(now)
                }
                if dragging {
                    onDragMove?(now)
                    return
                }
            }
            super.sendEvent(event)
        case .leftMouseUp:
            if dragging {
                let now = NSEvent.mouseLocation
                dragging = false
                downScreen = nil
                onDragEnd?(now)
                return
            }
            let hadDown = downScreen != nil
            downScreen = nil
            if hadDown, let onClick {
                onClick(event.locationInWindow)
                return
            }
            super.sendEvent(event)
        default:
            super.sendEvent(event)
        }
    }
}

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
    private var screenObserver: NSObjectProtocol?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var hoverCloseTimer: Timer?
    private var forcedHover = false
    private var installed = false
    private var dragOffset: CGSize = .zero
    private var globalMoveMonitor: Any?
    private var localMoveMonitor: Any?
    private var defaultsObserver: NSObjectProtocol?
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

        let panel = AgentZooPanel(
            contentRect: CGRect(x: 0, y: 0, width: 44, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.onDragStart = { [weak self] pt in self?.beginDrag(at: pt) }
        panel.onDragMove = { [weak self] pt in self?.updateDrag(to: pt) }
        panel.onDragEnd = { [weak self] pt in self?.endDrag(at: pt) }
        panel.onClick = { [weak self] pt in self?.handlePanelClick(atWindowPoint: pt) }
        panel.onEscape = { [weak self] in self?.selectAgent(nil) }
        FridayWindows.include(panel)

        let zooView = AgentZooPillView(
            model: model,
            panelFrameProvider: { [weak panel] in panel?.frame ?? .zero },
            onHoverZoo: { [weak self] inside in self?.handleZooHover(inside) },
            onHoverAgent: { [weak self] id in self?.handleAgentHover(id) }
        )
        let hosting = NSHostingView(rootView: zooView)
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        self.zooPanel = panel

        let card = AgentZooPanel(
            contentRect: CGRect(x: 0, y: 0, width: AgentZooLayout.cardWidth, height: 190),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        card.isOpaque = false
        card.backgroundColor = .clear
        card.hasShadow = false
        card.acceptsKey = true
        card.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 4)
        card.ignoresMouseEvents = false
        card.hidesOnDeactivate = false
        card.isMovable = false
        card.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        card.onEscape = { [weak self] in self?.selectAgent(nil) }
        FridayWindows.include(card)

        let cardView = AgentZooOutputCardView(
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
        )
        let cardHosting = NSHostingView(rootView: cardView)
        cardHosting.sizingOptions = []
        cardHosting.autoresizingMask = [.width, .height]
        cardHosting.wantsLayer = true
        cardHosting.layer?.backgroundColor = NSColor.clear.cgColor
        card.contentView = cardHosting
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

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.layoutZoo(animated: false)
                self?.layoutCard(animated: false)
            }
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleOutsideClick()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, self?.model?.selectedAgentID != nil {
                self?.selectAgent(nil)
                return nil
            }
            return event
        }

        globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.followPointer(to: NSEvent.mouseLocation)
            }
        }
        localMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.followPointer(to: NSEvent.mouseLocation)
            return event
        }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleFollowSettingChange()
            }
        }

        reconcile(animated: false)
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
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        globalClickMonitor = nil
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        localKeyMonitor = nil
        if let globalMoveMonitor { NSEvent.removeMonitor(globalMoveMonitor) }
        globalMoveMonitor = nil
        if let localMoveMonitor { NSEvent.removeMonitor(localMoveMonitor) }
        localMoveMonitor = nil
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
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
        if let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: local,
            modifierFlags: [],
            timestamp: now,
            windowNumber: zooPanel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) {
            zooPanel.sendEvent(down)
        }
        if let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: local,
            modifierFlags: [],
            timestamp: now + 0.02,
            windowNumber: zooPanel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ) {
            zooPanel.sendEvent(up)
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
            in: size
        )
        let slot = model.isExpanded ? AgentZooLayout.expandedSlotSize : AgentZooLayout.compactSlotSize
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
        toggleAgent(id)
    }

    private func agentID(atWindowPoint point: CGPoint) -> String? {
        guard let model, let zooPanel, !model.jobs.isEmpty else { return nil }
        let size = zooPanel.frame.size
        let centers = AgentZooLayout.slotCenters(
            count: model.jobs.count,
            edge: model.placement.edge,
            expanded: model.isExpanded,
            dragging: model.isLifted,
            in: size
        )
        let swiftUIY = size.height - point.y
        let slot = model.isExpanded ? AgentZooLayout.expandedSlotSize : AgentZooLayout.compactSlotSize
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

    private func toggleAgent(_ id: String) {
        IslandHaptics.play(.optionSelected)
        if model?.selectedAgentID == id {
            selectAgent(nil)
        } else {
            selectAgent(id)
        }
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
            }
        } else if !forcedHover {
            model.hoveredAgentID = nil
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
        dragOffset = CGSize(width: dragSize.width * 0.5, height: dragSize.height * 0.5)
        let rect = CGRect(x: round(point.x - dragOffset.width), y: round(point.y - dragOffset.height), width: dragSize.width, height: dragSize.height)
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

private struct AgentZooPillView: View {
    @ObservedObject var model: AgentZooModel
    let panelFrameProvider: () -> CGRect
    let onHoverZoo: (Bool) -> Void
    let onHoverAgent: (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var edge: DropEdge {
        AgentZooLayout.normalizedEdge(model.placement.edge)
    }

    private var shape: DockedDropShape {
        DockedDropShape(edge: edge, earRadius: AgentZooLayout.earRadius, outerCornerRadius: AgentZooLayout.cornerRadius)
    }

    private var contour: DockedDropContourShape {
        DockedDropContourShape(edge: edge, earRadius: AgentZooLayout.earRadius, outerCornerRadius: AgentZooLayout.cornerRadius)
    }

    var body: some View {
        GeometryReader { geo in
            let centers = AgentZooLayout.slotCenters(
                count: model.jobs.count,
                edge: edge,
                expanded: model.isExpanded,
                dragging: model.isLifted,
                in: geo.size
            )
            let slotSize = model.isExpanded ? AgentZooLayout.expandedSlotSize : AgentZooLayout.compactSlotSize

            ZStack {
                if model.isLifted {
                    Capsule(style: .continuous)
                        .fill(IslandTheme.Colors.surface)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1.0)
                        )
                } else {
                    shape.fill(IslandTheme.Colors.surface)
                    contour.stroke(
                        model.isExpanded ? IslandTheme.Colors.rimNeutral : IslandTheme.Colors.rimSubtle,
                        lineWidth: 0.85
                    )
                }

                ForEach(Array(model.jobs.enumerated()), id: \.element.id) { idx, job in
                    if idx < centers.count {
                        let look = AgentEyeLook.derive(from: job.agentKey)
                        let isSelected = model.selectedAgentID == job.id
                        let isHovered = model.hoveredAgentID == job.id
                        let center = centers[idx]

                        ZStack {
                            if model.isExpanded {
                                Circle()
                                    .fill(look.color.opacity(isSelected ? 0.24 : (isHovered ? 0.16 : 0.06)))
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                look.color.opacity(isSelected ? 0.45 : (isHovered ? 0.35 : 0.2)),
                                                lineWidth: isSelected ? 1.25 : 0.85
                                            )
                                    )
                                    .overlay {
                                        if let pct = job.clampedProgress {
                                            Circle()
                                                .inset(by: 0.9)
                                                .trim(from: 0, to: max(0.06, CGFloat(pct)))
                                                .stroke(
                                                    look.color.opacity(isSelected ? 0.98 : 0.88),
                                                    style: StrokeStyle(lineWidth: isSelected ? 2.0 : 1.75, lineCap: .round)
                                                )
                                                .rotationEffect(.degrees(-90))
                                                .animation(reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.3, bounce: 0.1), value: pct)
                                        }
                                    }
                                    .frame(width: slotSize - 2, height: slotSize - 2)
                            }

                            AgentFaceView(
                                look: look,
                                inputs: FaceInputs(phase: .acting, awake: true, startAwake: true),
                                isLight: false,
                                reduceMotion: reduceMotion,
                                gaze: { local in
                                    IslandPointerGaze.vector(for: local, in: panelFrameProvider())
                                }
                            )
                            .frame(width: model.isExpanded ? 26 : 22, height: model.isExpanded ? 20 : 17)
                        }
                        .frame(width: slotSize, height: slotSize)
                        .scaleEffect(isHovered ? 1.08 : 1.0)
                        .contentShape(Circle())
                        .onHover { inside in
                            onHoverAgent(inside ? job.id : (model.hoveredAgentID == job.id ? nil : model.hoveredAgentID))
                        }
                        .position(center)
                        .zIndex(isSelected ? 20 : (isHovered ? 15 : Double(idx)))
                    }
                }
            }
            .clipShape(model.isLifted ? AnyShape(Capsule(style: .continuous)) : AnyShape(shape))
            .animation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring, value: model.isExpanded)
            .animation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring, value: model.jobs.map(\.id))
        }
        .contentShape(Rectangle())
        .onHover { inside in
            onHoverZoo(inside)
        }
    }
}

private struct ZooCardHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 180
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct AgentZooOutputCardView: View {
    @ObservedObject var model: AgentZooModel
    let onClose: () -> Void
    let onFocusInput: () -> Void
    let onSteer: (String, String) -> Void
    let onMeasuredHeight: (CGFloat) -> Void

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @FocusState private var steerFocused: Bool
    @State private var hoverClose = false

    private var isDark: Bool { colorScheme == .dark }
    private var effectiveGlass: GlassStyle { GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency) }
    private var palette: IslandPalette { IslandPalette.resolve(colorScheme: colorScheme, glassActive: effectiveGlass != .solid) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: IslandTheme.Radius.bubble, style: .continuous) }

    var body: some View {
        if let job = model.selectedJob {
            let look = AgentEyeLook.derive(from: job.agentKey)
            let outputText = job.latestOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayOutput = outputText.isEmpty ? "Working…" : outputText
            let stepBadge: String? = job.totalSteps > 1 ? "\(min(job.stepIndex + 1, job.totalSteps))/\(job.totalSteps)" : nil
            let stepText = job.step.trimmingCharacters(in: .whitespacesAndNewlines)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    AgentFaceView(
                        look: look,
                        inputs: FaceInputs(phase: .acting, awake: true, startAwake: true),
                        isLight: !isDark,
                        reduceMotion: reduceMotion
                    )
                    .frame(width: 24, height: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(job.name)
                                .font(IslandTheme.Typography.actionButton)
                                .foregroundStyle(isDark ? Color.white : palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if let stepBadge {
                                Text(stepBadge)
                                    .font(IslandTheme.Typography.badge)
                                    .foregroundStyle(look.color.opacity(0.95))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule(style: .continuous).fill(look.color.opacity(0.16)))
                            }
                        }
                        HStack(spacing: 5) {
                            if !job.agent.isEmpty && job.agent != job.name {
                                Text(job.agent)
                                    .font(IslandTheme.Typography.badge)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text(Self.elapsedLabel(from: job.startedAt, to: ctx.date))
                                    .font(IslandTheme.Typography.badge)
                                    .foregroundStyle(palette.textMuted)
                                    .monospacedDigit()
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    ActingOrbitalSpinner(reduceMotion: reduceMotion, size: 11, palette: palette)

                    Button(action: onClose) {
                        DropIcon(kind: .close, size: 9.5, lineWidth: 1.6)
                            .foregroundStyle(hoverClose ? (isDark ? Color.white : palette.textPrimary) : palette.textMuted)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(hoverClose ? palette.surfaceButton : .clear))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoverClose = $0 }
                    .help("Close")
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(stepText.isEmpty ? "Working…" : stepText)
                            .font(IslandTheme.Typography.badge)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        if let pct = job.clampedProgress {
                            Text("\(Int(round(pct * 100)))%")
                                .font(IslandTheme.Typography.badge)
                                .foregroundStyle(look.color.opacity(0.9))
                                .monospacedDigit()
                        }
                    }
                    GeometryReader { geo in
                        let pct = job.clampedProgress ?? 0.3
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                            Capsule(style: .continuous)
                                .fill(look.color.opacity(job.clampedProgress != nil ? 0.9 : 0.45))
                                .frame(width: max(14, geo.size.width * CGFloat(pct)))
                                .animation(reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.3, bounce: 0.1), value: pct)
                        }
                    }
                    .frame(height: 3)
                }

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(displayOutput)
                                .font(.system(size: 12, weight: .regular, design: .monospaced))
                                .foregroundStyle(outputText.isEmpty ? palette.textMuted : (isDark ? Color.white.opacity(0.92) : palette.textPrimary))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Color.clear.frame(height: 1).id("zoo-output-bottom")
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(minHeight: 54, maxHeight: job.canSteer ? 185 : 225)
                    .onChange(of: displayOutput) { _, _ in
                        proxy.scrollTo("zoo-output-bottom", anchor: .bottom)
                    }
                    .onAppear {
                        proxy.scrollTo("zoo-output-bottom", anchor: .bottom)
                    }
                }

                if job.canSteer {
                    HStack(spacing: 6) {
                        ZStack(alignment: .leading) {
                            if model.steerDraft.isEmpty {
                                Text("Steer \(job.agent.isEmpty ? "agent" : job.agent)…")
                                    .font(IslandTheme.Typography.rowDetail)
                                    .foregroundStyle(palette.textMuted)
                                    .lineLimit(1)
                                    .allowsHitTesting(false)
                            }
                            TextField("", text: $model.steerDraft, axis: .vertical)
                                .textFieldStyle(.plain)
                                .font(IslandTheme.Typography.rowDetail)
                                .foregroundStyle(isDark ? Color.white : palette.textPrimary)
                                .lineLimit(1...3)
                                .focused($steerFocused)
                                .onTapGesture {
                                    onFocusInput()
                                    steerFocused = true
                                }
                                .onKeyPress(.return) {
                                    guard !NSEvent.modifierFlags.contains(.shift) else { return .ignored }
                                    onSteer(job.id, model.steerDraft)
                                    return .handled
                                }
                                .onKeyPress(.escape) {
                                    onClose()
                                    return .handled
                                }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(look.color.opacity(steerFocused ? 0.55 : 0.2), lineWidth: 0.75)
                                )
                        )

                        let canSend = !model.steerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        Button {
                            onSteer(job.id, model.steerDraft)
                        } label: {
                            Circle()
                                .fill(canSend ? look.color : palette.surfaceButton)
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(canSend ? Color.black : palette.textMuted)
                                )
                        }
                        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
                        .disabled(!canSend)
                        .help("Send steer")
                    }
                }
            }
            .padding(.top, 11)
            .padding(.bottom, 12)
            .padding(.horizontal, 13)
            .frame(width: AgentZooLayout.cardWidth, alignment: .leading)
            .background(
                DropGlassFill(shape: shape, style: effectiveGlass, clarity: glassClarity, isDark: isDark)
                    .overlay(shape.strokeBorder(look.color.opacity(isDark ? 0.34 : 0.24), lineWidth: 0.85))
            )
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ZooCardHeightKey.self, value: geo.size.height)
                }
            )
            .onPreferenceChange(ZooCardHeightKey.self) { onMeasuredHeight($0) }
        }
    }

    private static func elapsedLabel(from start: Date, to now: Date) -> String {
        let secs = max(0, Int(now.timeIntervalSince(start)))
        if secs < 60 { return "\(secs)s" }
        let mins = secs / 60
        let rem = secs % 60
        return rem == 0 ? "\(mins)m" : "\(mins)m \(rem)s"
    }
}
