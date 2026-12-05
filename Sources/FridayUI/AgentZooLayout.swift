import AppKit
import Combine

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
    static let maxExpandedSpan: CGFloat = 360
    static let crowdedMagnification: CGFloat = 0.45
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
        let pitch = expanded ? expandedPitch(count: n) : compactPitch
        let slot = expanded ? expandedSlot(count: n) : compactSlotSize
        let pad: CGFloat = expanded ? 14 : 10
        let bulge = expanded ? 2 * magnification(count: n) * pitch : 0
        let mainLen = ceil(earRadius * 2 + pad + slot + CGFloat(n - 1) * pitch + bulge)
        let cross = expanded ? expandedCross : compactCross
        return isVertical(edge)
            ? CGSize(width: cross, height: mainLen)
            : CGSize(width: mainLen, height: cross)
    }

    static func expandedPitch(count: Int) -> CGFloat {
        count > 1 ? max(compactPitch, min(expandedPitch, maxExpandedSpan / CGFloat(count - 1))) : expandedPitch
    }

    static func expandedSlot(count: Int) -> CGFloat {
        min(expandedSlotSize, expandedPitch(count: count) + 6)
    }

    static func magnification(count: Int) -> CGFloat {
        expandedPitch(count: count) < expandedPitch ? crowdedMagnification : 0
    }

    public static func slotCenters(count: Int, edge: DropEdge, expanded: Bool, dragging: Bool, in size: CGSize, pointer: CGFloat? = nil) -> [CGPoint] {
        slotLayout(count: count, edge: edge, expanded: expanded, dragging: dragging, in: size, pointer: pointer).map(\.center)
    }

    static func slotLayout(count: Int, edge: DropEdge, expanded: Bool, dragging: Bool, in size: CGSize, pointer: CGFloat?) -> [(center: CGPoint, scale: CGFloat)] {
        guard count > 0 else { return [] }
        let open = expanded && !dragging
        let pitch = open ? expandedPitch(count: count) : compactPitch
        let vertical = !dragging && isVertical(edge)
        let length = vertical ? size.height : size.width
        let mag = open ? magnification(count: count) : 0
        let start = (length - CGFloat(count - 1) * pitch) * 0.5
        let weights: [CGFloat] = (0..<count).map { i in
            guard mag > 0, let pointer else { return 0 }
            return max(0, 1 - abs(start + CGFloat(i) * pitch - pointer) / (2 * pitch))
        }
        var offsets: [CGFloat] = [0]
        for i in 1..<max(1, count) {
            offsets.append(offsets[i - 1] + pitch * (1 + mag * (weights[i - 1] + weights[i]) * 0.5))
        }
        let first = (length - (offsets.last ?? 0)) * 0.5
        return (0..<count).map { i in
            let along = first + offsets[i]
            let center = vertical ? CGPoint(x: size.width * 0.5, y: along) : CGPoint(x: along, y: size.height * 0.5)
            return (center, 1 + mag * weights[i])
        }
    }

    static func panelFrame(size: CGSize, placement: DropPlacement, screen: ScreenMetrics) -> CGRect {
        let edge = normalizedEdge(placement.edge)
        let frac = min(0.92, max(0.08, placement.fraction))
        let sf = screen.screenFrame
        let x: CGFloat
        let y: CGFloat
        switch edge {
        case .left, .right:
            x = edge == .left ? sf.minX : sf.maxX - size.width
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
        if best == dLeft { edge = .left }
        else if best == dRight { edge = .right }
        else if best == dTop { edge = .top }
        else { edge = .bottom }
        let frac: CGFloat
        if isVertical(edge) {
            frac = sf.height > 1 ? (point.y - sf.minY) / sf.height : 0.5
        } else {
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
        case .left, .right:
            x = e == .left ? zooFrame.maxX + cardGap : zooFrame.minX - cardGap - w
            y = min(max(zooFrame.midY - h * 0.5, vf.minY + 12), vf.maxY - h - 12)
        case .top, .notch, .bottom:
            x = min(max(zooFrame.midX - w * 0.5, vf.minX + 12), vf.maxX - w - 12)
            y = e == .bottom
                ? min(vf.maxY - h - 12, zooFrame.maxY + cardGap)
                : max(vf.minY + 12, zooFrame.minY - cardGap - h)
        }
        return CGRect(x: round(x), y: round(y), width: w, height: ceil(h))
    }
}

@MainActor
final class AgentZooModel: ObservableObject {
    @Published var jobs: [RunningAgentJob] = []
    @Published var placement: DropPlacement
    @Published var isHovered = false
    @Published var hoveredAgentID: String?
    @Published var pointer: CGFloat?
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
final class AgentZooPanel: NSPanel {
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
