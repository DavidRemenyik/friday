import AppKit
import Combine
import SwiftUI

@MainActor
final class IslandModel: ObservableObject {
    @Published var placement: DropPlacement
    @Published var screen: ScreenMetrics
    @Published var isHovered: Bool = false
    @Published var hoveredAction: DropAction? = nil
    @Published var isDragging: Bool = false
    @Published var isHoveringNotchTarget: Bool = false
    @Published var showsBriefError: Bool = false
    @Published var measuredOnboardingHeight: CGFloat = 220

    init(placement: DropPlacement, screen: ScreenMetrics) {
        self.placement = placement
        self.screen = screen
    }
}

struct IslandSurfaceLayout: Equatable {
    let contentWidth: CGFloat
    let contentHeight: CGFloat
    let topCornerRadius: CGFloat
    let bottomCornerRadius: CGFloat
    let isHardwareNotch: Bool
    let isFakeNotch: Bool
    let showsExtraHoverInfo: Bool

    var totalWidth: CGFloat {
        isHardwareNotch ? contentWidth + topCornerRadius * 2 : contentWidth
    }

    var panelSize: CGSize {
        CGSize(width: ceil(totalWidth), height: ceil(contentHeight))
    }

    @MainActor
    static func resolve(state: AppState, model: IslandModel) -> IslandSurfaceLayout {
        let screen = model.screen
        let isNotchEdge = model.placement.edge == .notch
        let isHardwareNotch = isNotchEdge && screen.hasNotch
        let isFakeNotch = isNotchEdge && !screen.hasNotch
        let hasOnboarding = !state.onboarding.isEmpty
        let hasNudge = !state.nudge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasErrorText = state.phase == .error && !state.errorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasActionText = state.phase == .acting && !state.actionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if model.isDragging {
            let d = IslandTheme.Size.dropDiameter
            return IslandSurfaceLayout(
                contentWidth: d,
                contentHeight: d,
                topCornerRadius: 0,
                bottomCornerRadius: d * 0.5,
                isHardwareNotch: false,
                isFakeNotch: false,
                showsExtraHoverInfo: false
            )
        }

        if hasOnboarding {
            let w = IslandTheme.Size.onboardingWidth
            let estimatedRows = CGFloat(state.onboarding.count) * 48
            let hintH: CGFloat = state.onboardingHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 38
            let headerH: CGFloat = isHardwareNotch ? max(screen.notchHeight, 32) + 32 : 38
            let fallbackH = headerH + estimatedRows + hintH + 22
            let h = max(fallbackH, model.measuredOnboardingHeight)
            return IslandSurfaceLayout(
                contentWidth: w,
                contentHeight: min(h, screen.visibleFrame.height - 40),
                topCornerRadius: isHardwareNotch ? IslandTheme.Radius.notchTopExpanded : 0,
                bottomCornerRadius: isHardwareNotch ? IslandTheme.Radius.bottomExpanded : IslandTheme.Radius.card,
                isHardwareNotch: isHardwareNotch,
                isFakeNotch: isFakeNotch,
                showsExtraHoverInfo: false
            )
        }

        if model.isHovered {
            let showsExtra = hasErrorText || hasNudge || hasActionText
            if isHardwareNotch {
                let w = max(screen.notchWidth + 32, showsExtra ? 252 : 216)
                let h = max(screen.notchHeight, 32) + (showsExtra ? 82 : 58)
                return IslandSurfaceLayout(
                    contentWidth: w,
                    contentHeight: h,
                    topCornerRadius: IslandTheme.Radius.notchTopExpanded,
                    bottomCornerRadius: IslandTheme.Radius.bottomExpanded,
                    isHardwareNotch: true,
                    isFakeNotch: false,
                    showsExtraHoverInfo: showsExtra
                )
            }
            let w: CGFloat = showsExtra ? 236 : 186
            let h: CGFloat = showsExtra ? 82 : IslandTheme.Size.hoverBarLabeledHeight
            return IslandSurfaceLayout(
                contentWidth: w,
                contentHeight: h,
                topCornerRadius: 0,
                bottomCornerRadius: IslandTheme.Radius.pill,
                isHardwareNotch: false,
                isFakeNotch: isFakeNotch,
                showsExtraHoverInfo: showsExtra
            )
        }

        if isHardwareNotch {
            let notchH = max(screen.notchHeight, 32)
            let topR = IslandTheme.Radius.notchTopCompact
            let botR = IslandTheme.Radius.bottomCompact
            let baseW = screen.notchWidth
            if state.phase == .error && model.showsBriefError && hasErrorText {
                return IslandSurfaceLayout(
                    contentWidth: max(baseW + 52, 244),
                    contentHeight: notchH + 28,
                    topCornerRadius: IslandTheme.Radius.notchTopExpanded,
                    bottomCornerRadius: IslandTheme.Radius.bottomExpanded,
                    isHardwareNotch: true,
                    isFakeNotch: false,
                    showsExtraHoverInfo: false
                )
            }
            let w: CGFloat
            switch state.phase {
            case .idle:
                w = baseW + 46
            case .connecting:
                w = baseW + 72
            case .listening:
                w = state.micClosed ? baseW + 106 : baseW + 92
            case .thinking:
                w = baseW + 88
            case .speaking:
                w = baseW + 96
            case .acting:
                w = state.runningTasks > 0 ? baseW + 92 : baseW + 76
            case .error:
                w = baseW + 64
            }
            return IslandSurfaceLayout(
                contentWidth: w,
                contentHeight: notchH,
                topCornerRadius: topR,
                bottomCornerRadius: botR,
                isHardwareNotch: true,
                isFakeNotch: false,
                showsExtraHoverInfo: false
            )
        }

        if isFakeNotch {
            if state.phase == .error && model.showsBriefError && hasErrorText {
                return IslandSurfaceLayout(
                    contentWidth: 224,
                    contentHeight: 32,
                    topCornerRadius: 0,
                    bottomCornerRadius: 16,
                    isHardwareNotch: false,
                    isFakeNotch: true,
                    showsExtraHoverInfo: false
                )
            }
            let h = IslandTheme.Size.fakeNotchHeight
            let w: CGFloat
            switch state.phase {
            case .idle:
                w = hasNudge ? IslandTheme.Size.fakeNotchIdleWidth + 14 : IslandTheme.Size.fakeNotchIdleWidth
            case .connecting:
                w = 136
            case .listening:
                w = state.micClosed ? 152 : 146
            case .thinking:
                w = 140
            case .speaking:
                w = 148
            case .acting:
                w = state.runningTasks > 0 ? 148 : 134
            case .error:
                w = 128
            }
            return IslandSurfaceLayout(
                contentWidth: w,
                contentHeight: h,
                topCornerRadius: 0,
                bottomCornerRadius: h * 0.5,
                isHardwareNotch: false,
                isFakeNotch: true,
                showsExtraHoverInfo: false
            )
        }

        let d = IslandTheme.Size.dropDiameter
        let w: CGFloat
        switch state.phase {
        case .idle:
            w = d
        case .connecting:
            w = 68
        case .listening:
            w = state.micClosed ? 88 : 80
        case .thinking:
            w = 74
        case .speaking:
            w = 82
        case .acting:
            w = state.runningTasks > 0 ? 78 : 58
        case .error:
            w = (model.showsBriefError && hasErrorText) ? 216 : 38
        }
        return IslandSurfaceLayout(
            contentWidth: w,
            contentHeight: d,
            topCornerRadius: 0,
            bottomCornerRadius: d * 0.5,
            isHardwareNotch: false,
            isFakeNotch: false,
            showsExtraHoverInfo: false
        )
    }
}

private final class DropPanel: NSPanel {
    var onDragStart: ((CGPoint) -> Void)?
    var onDragMove: ((CGPoint) -> Void)?
    var onDragEnd: ((CGPoint) -> Void)?
    var onCompactClick: (() -> Void)?
    var canStartDrag: (() -> Bool)?

    private var mouseDownScreen: CGPoint?
    private var dragActive = false

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDownScreen = NSEvent.mouseLocation
            dragActive = false
            super.sendEvent(event)

        case .leftMouseDragged:
            guard let start = mouseDownScreen else {
                super.sendEvent(event)
                return
            }
            let current = NSEvent.mouseLocation
            if !dragActive {
                let distance = hypot(current.x - start.x, current.y - start.y)
                if distance >= 5, canStartDrag?() ?? true {
                    dragActive = true
                    onDragStart?(current)
                }
            }
            if dragActive {
                onDragMove?(current)
            } else {
                super.sendEvent(event)
            }

        case .leftMouseUp:
            let wasDragging = dragActive
            mouseDownScreen = nil
            dragActive = false
            if wasDragging {
                onDragEnd?(NSEvent.mouseLocation)
            } else {
                super.sendEvent(event)
                onCompactClick?()
            }

        default:
            super.sendEvent(event)
        }
    }
}

@MainActor
public final class IslandController {
    public static let shared = IslandController()

    private static let placementKey = "friday.drop.placement.v1"

    private var panel: DropPanel?
    private var state: AppState?
    private var model: IslandModel?
    private var screenObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []

    private var hoverOpenTimer: Timer?
    private var hoverCloseTimer: Timer?
    private var errorPeekTimer: Timer?
    private var springTimer: Timer?
    private var forcedHover = false
    private var persistPlacement = true

    public init() {}

    public var placement: DropPlacement {
        model?.placement ?? Self.loadPlacement()
    }

    public var currentFrame: CGRect {
        panel?.frame ?? .zero
    }

    public func install(state: AppState) {
        guard panel == nil else { return }
        self.state = state

        let saved = Self.loadPlacement()
        let resolvedScreen = ScreenMetrics.resolve(screenID: saved.screenID)
        var initialPlacement = saved
        initialPlacement.screenID = resolvedScreen.screenID

        let model = IslandModel(placement: initialPlacement, screen: resolvedScreen)
        self.model = model

        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let frame = computeFrame(size: layout.panelSize, placement: initialPlacement, screen: resolvedScreen, isHardwareNotch: layout.isHardwareNotch, isFakeNotch: layout.isFakeNotch)

        let panel = DropPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        panel.canStartDrag = { [weak self] in
            guard let self, let state = self.state else { return true }
            return state.onboarding.isEmpty
        }
        panel.onDragStart = { [weak self] pt in
            self?.beginDrag(at: pt)
        }
        panel.onDragMove = { [weak self] pt in
            self?.updateDrag(to: pt)
        }
        panel.onDragEnd = { [weak self] pt in
            self?.endDrag(at: pt)
        }
        panel.onCompactClick = { [weak self] in
            self?.handleCompactClick()
        }

        let rootView = IslandRootView(state: state, model: model) { [weak self] in
            self?.relayout(animated: false)
        }
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView

        panel.orderFrontRegardless()
        self.panel = panel

        bindState(state, model: model)
        installMonitors()
    }

    public func setPlacement(_ placement: DropPlacement, animated: Bool = false, persist: Bool = true) {
        self.persistPlacement = persist
        guard let model else { return }
        stopSpring()
        let targetScreen = ScreenMetrics.resolve(screenID: placement.screenID.isEmpty ? model.screen.screenID : placement.screenID)
        var resolved = placement
        resolved.screenID = targetScreen.screenID
        model.screen = targetScreen
        model.placement = resolved
        if persist {
            Self.savePlacement(resolved)
        }
        relayout(animated: animated)
    }

    public func setEdge(_ edge: DropEdge, fraction: CGFloat = 0.5, persist: Bool = true) {
        let screenID = model?.screen.screenID ?? ScreenMetrics.resolve(screenID: nil).screenID
        setPlacement(DropPlacement(edge: edge, fraction: fraction, screenID: screenID), animated: false, persist: persist)
    }

    public func setForcedHover(_ hovered: Bool, action: DropAction? = nil) {
        forcedHover = hovered
        hoverOpenTimer?.invalidate()
        hoverCloseTimer?.invalidate()
        guard let model else { return }
        model.isHovered = hovered
        model.hoveredAction = hovered ? (action ?? .talk) : nil
        relayout(animated: false)
    }

    private func bindState(_ state: AppState, model: IslandModel) {
        let triggers: [AnyPublisher<Void, Never>] = [
            state.$phase.map { _ in () }.eraseToAnyPublisher(),
            state.$micClosed.map { _ in () }.eraseToAnyPublisher(),
            state.$nudge.map { _ in () }.eraseToAnyPublisher(),
            state.$onboarding.map { _ in () }.eraseToAnyPublisher(),
            state.$onboardingHint.map { _ in () }.eraseToAnyPublisher(),
            state.$errorText.map { _ in () }.eraseToAnyPublisher(),
            state.$actionText.map { _ in () }.eraseToAnyPublisher(),
            state.$runningTasks.map { _ in () }.eraseToAnyPublisher(),
            model.$measuredOnboardingHeight.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(triggers)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                self?.relayout(animated: false)
            }
            .store(in: &cancellables)

        state.$phase
            .combineLatest(state.$errorText)
            .receive(on: RunLoop.main)
            .sink { [weak self] phase, errorText in
                self?.updateErrorPeek(phase: phase, errorText: errorText)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.panel?.invalidateShadow()
            }
            .store(in: &cancellables)
    }

    private func updateErrorPeek(phase: AgentPhase, errorText: String) {
        guard let model else { return }
        errorPeekTimer?.invalidate()
        errorPeekTimer = nil
        let trimmed = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        if phase == .error && !trimmed.isEmpty {
            model.showsBriefError = true
            relayout(animated: false)
            errorPeekTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let model = self.model else { return }
                    model.showsBriefError = false
                    self.relayout(animated: false)
                }
            }
        } else if model.showsBriefError {
            model.showsBriefError = false
            relayout(animated: false)
        }
    }

    private func installMonitors() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenChange()
            }
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePointerMoved()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            self?.handlePointerMoved()
            return event
        }
    }

    private func handleScreenChange() {
        guard let model else { return }
        stopSpring()
        let updated = ScreenMetrics.resolve(screenID: model.placement.screenID)
        model.screen = updated
        if model.placement.screenID != updated.screenID {
            model.placement.screenID = updated.screenID
        }
        relayout(animated: false)
        panel?.orderFrontRegardless()
    }

    private func followPointerScreen(_ mouse: CGPoint) {
        guard let model, !model.isDragging, !model.isHovered, !model.screen.screenFrame.contains(mouse),
              let target = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return }
        stopSpring()
        model.screen = ScreenMetrics.from(screen: target)
        model.placement.screenID = model.screen.screenID
        relayout(animated: false)
        panel?.orderFrontRegardless()
    }

    private func handlePointerMoved() {
        followPointerScreen(NSEvent.mouseLocation)
        guard let panel, let model, let state, !model.isDragging, state.onboarding.isEmpty, !forcedHover else { return }
        let mouse = NSEvent.mouseLocation
        let hitRect = model.isHovered ? panel.frame.insetBy(dx: -8, dy: -8) : panel.frame
        let inside = hitRect.contains(mouse)

        if inside {
            hoverCloseTimer?.invalidate()
            hoverCloseTimer = nil
            if !model.isHovered && hoverOpenTimer == nil {
                hoverOpenTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.openHover()
                    }
                }
            }
        } else {
            hoverOpenTimer?.invalidate()
            hoverOpenTimer = nil
            if model.isHovered && hoverCloseTimer == nil {
                hoverCloseTimer = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.closeHover()
                    }
                }
            }
        }
    }

    private func openHover() {
        hoverOpenTimer = nil
        guard let panel, let model, let state, !model.isDragging, state.onboarding.isEmpty else { return }
        guard panel.frame.contains(NSEvent.mouseLocation) else { return }
        model.isHovered = true
        relayout(animated: false)
    }

    private func closeHover() {
        hoverCloseTimer = nil
        guard let model, !forcedHover else { return }
        model.isHovered = false
        model.hoveredAction = nil
        relayout(animated: false)
    }

    private func handleCompactClick() {
        guard let model, let state else { return }
        guard !model.isHovered && state.onboarding.isEmpty else { return }
        if !state.nudge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state.perform(.chat)
        }
    }

    private func beginDrag(at point: CGPoint) {
        guard let panel, let model else { return }
        stopSpring()
        hoverOpenTimer?.invalidate()
        hoverCloseTimer?.invalidate()
        model.isHovered = false
        model.hoveredAction = nil
        model.isDragging = true

        let d = IslandTheme.Size.dropDiameter
        let dragFrame = CGRect(x: point.x - d * 0.5, y: point.y - d * 0.5, width: d, height: d)
        panel.setFrame(dragFrame, display: true)
        panel.invalidateShadow()
        updateNotchTargetState(at: point)
    }

    private func updateDrag(to point: CGPoint) {
        guard let panel, let model, model.isDragging else { return }
        let d = IslandTheme.Size.dropDiameter
        panel.setFrameOrigin(CGPoint(x: point.x - d * 0.5, y: point.y - d * 0.5))
        updateNotchTargetState(at: point)
    }

    private func updateNotchTargetState(at point: CGPoint) {
        guard let model else { return }
        let screen = ScreenMetrics.screenContaining(point: point)
        model.isHoveringNotchTarget = isInNotchCaptureZone(point: point, screen: screen)
    }

    private func endDrag(at point: CGPoint) {
        guard let panel, let model, let state else { return }
        let latched = latchPlacement(for: point)
        let targetScreen = ScreenMetrics.resolve(screenID: latched.screenID)

        model.isDragging = false
        model.isHoveringNotchTarget = false
        model.screen = targetScreen
        model.placement = latched
        if persistPlacement {
            Self.savePlacement(latched)
        }

        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let targetFrame = computeFrame(
            size: layout.panelSize,
            placement: latched,
            screen: targetScreen,
            isHardwareNotch: layout.isHardwareNotch,
            isFakeNotch: layout.isFakeNotch
        )
        animatePanel(panel, to: targetFrame)
    }

    private func isInNotchCaptureZone(point: CGPoint, screen: ScreenMetrics) -> Bool {
        if screen.hasNotch {
            let halfW = screen.notchWidth * 0.5 + 52
            let minY = screen.screenFrame.maxY - screen.notchHeight - 54
            return abs(point.x - screen.notchCenterX) <= halfW && point.y >= minY
        } else {
            let halfW: CGFloat = 86
            let minY = screen.screenFrame.maxY - 64
            return abs(point.x - screen.screenFrame.midX) <= halfW && point.y >= minY
        }
    }

    func latchPlacement(for point: CGPoint) -> DropPlacement {
        let screen = ScreenMetrics.screenContaining(point: point)
        if isInNotchCaptureZone(point: point, screen: screen) {
            return DropPlacement(edge: .notch, fraction: 0.5, screenID: screen.screenID)
        }

        let usable = screen.visibleFrame.insetBy(dx: IslandTheme.Spacing.edgeInset, dy: IslandTheme.Spacing.edgeInset)
        let dLeft = abs(point.x - usable.minX)
        let dRight = abs(usable.maxX - point.x)
        let dTop = abs(usable.maxY - point.y)
        let dBottom = abs(point.y - usable.minY)
        let minDist = min(dLeft, dRight, dTop, dBottom)

        let edge: DropEdge
        var fraction: CGFloat
        if minDist == dLeft {
            edge = .left
            fraction = usable.height > 0 ? (usable.maxY - point.y) / usable.height : 0.5
        } else if minDist == dRight {
            edge = .right
            fraction = usable.height > 0 ? (usable.maxY - point.y) / usable.height : 0.5
        } else if minDist == dTop {
            edge = .top
            fraction = usable.width > 0 ? (point.x - usable.minX) / usable.width : 0.5
        } else {
            edge = .bottom
            fraction = usable.width > 0 ? (point.x - usable.minX) / usable.width : 0.5
        }

        fraction = min(1, max(0, fraction))
        if fraction < 0.06 { fraction = 0 }
        else if fraction > 0.94 { fraction = 1 }

        return DropPlacement(edge: edge, fraction: fraction, screenID: screen.screenID)
    }

    private func relayout(animated: Bool) {
        guard let panel, let state, let model, !model.isDragging else { return }
        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let target = computeFrame(
            size: layout.panelSize,
            placement: model.placement,
            screen: model.screen,
            isHardwareNotch: layout.isHardwareNotch,
            isFakeNotch: layout.isFakeNotch
        )
        if animated {
            animatePanel(panel, to: target)
        } else {
            stopSpring()
            panel.setFrame(target, display: true)
            panel.invalidateShadow()
        }
    }

    private func computeFrame(
        size: CGSize,
        placement: DropPlacement,
        screen: ScreenMetrics,
        isHardwareNotch: Bool,
        isFakeNotch: Bool
    ) -> CGRect {
        let w = size.width
        let h = size.height

        if isHardwareNotch {
            let x = screen.notchCenterX - w * 0.5
            let y = screen.screenFrame.maxY - h
            return CGRect(x: round(x), y: round(y), width: w, height: h)
        }

        if isFakeNotch {
            let x = screen.screenFrame.midX - w * 0.5
            let y = screen.screenFrame.maxY - IslandTheme.Spacing.fakeNotchTopInset - h
            return CGRect(x: round(x), y: round(y), width: w, height: h)
        }

        let inset = IslandTheme.Spacing.edgeInset
        let usable = screen.visibleFrame.insetBy(dx: inset, dy: inset)
        let frac = min(1, max(0, placement.fraction))

        let x: CGFloat
        let y: CGFloat
        switch placement.edge {
        case .left:
            x = usable.minX
            let centerY = usable.maxY - frac * usable.height
            y = min(max(centerY - h * 0.5, usable.minY), max(usable.minY, usable.maxY - h))
        case .right:
            x = usable.maxX - w
            let centerY = usable.maxY - frac * usable.height
            y = min(max(centerY - h * 0.5, usable.minY), max(usable.minY, usable.maxY - h))
        case .top:
            let centerX = usable.minX + frac * usable.width
            x = min(max(centerX - w * 0.5, usable.minX), max(usable.minX, usable.maxX - w))
            y = usable.maxY - h
        case .bottom:
            let centerX = usable.minX + frac * usable.width
            x = min(max(centerX - w * 0.5, usable.minX), max(usable.minX, usable.maxX - w))
            y = usable.minY
        case .notch:
            x = screen.screenFrame.midX - w * 0.5
            y = screen.screenFrame.maxY - IslandTheme.Spacing.fakeNotchTopInset - h
        }

        return CGRect(x: round(x), y: round(y), width: w, height: h)
    }

    private func animatePanel(_ panel: DropPanel, to target: CGRect) {
        stopSpring()
        var current = panel.frame
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        var vw: CGFloat = 0
        var vh: CGFloat = 0
        let stiffness: CGFloat = 290
        let damping: CGFloat = 26
        let dt: CGFloat = 1.0 / 60.0
        var steps = 0

        springTimer = Timer.scheduledTimer(withTimeInterval: Double(dt), repeats: true) { [weak self, weak panel] timer in
            Task { @MainActor in
                guard let panel else {
                    timer.invalidate()
                    return
                }
                steps += 1
                let ax = (target.origin.x - current.origin.x) * stiffness - vx * damping
                let ay = (target.origin.y - current.origin.y) * stiffness - vy * damping
                let aw = (target.size.width - current.size.width) * stiffness - vw * damping
                let ah = (target.size.height - current.size.height) * stiffness - vh * damping

                vx += ax * dt
                vy += ay * dt
                vw += aw * dt
                vh += ah * dt

                current.origin.x += vx * dt
                current.origin.y += vy * dt
                current.size.width = max(16, current.size.width + vw * dt)
                current.size.height = max(16, current.size.height + vh * dt)

                let done = abs(target.origin.x - current.origin.x) < 0.4
                    && abs(target.origin.y - current.origin.y) < 0.4
                    && abs(target.size.width - current.size.width) < 0.4
                    && abs(target.size.height - current.size.height) < 0.4
                    && hypot(vx, vy) < 4
                    || steps >= 48

                if done {
                    panel.setFrame(target, display: true)
                    panel.invalidateShadow()
                    self?.stopSpring()
                } else {
                    panel.setFrame(current, display: true)
                    panel.invalidateShadow()
                }
            }
        }
    }

    private func stopSpring() {
        springTimer?.invalidate()
        springTimer = nil
    }

    private static func loadPlacement() -> DropPlacement {
        if let data = UserDefaults.standard.data(forKey: placementKey),
           let decoded = try? JSONDecoder().decode(DropPlacement.self, from: data) {
            return decoded
        }
        return ScreenMetrics.defaultPlacement()
    }

    private static func savePlacement(_ placement: DropPlacement) {
        if let data = try? JSONEncoder().encode(placement) {
            UserDefaults.standard.set(data, forKey: placementKey)
        }
    }
}
