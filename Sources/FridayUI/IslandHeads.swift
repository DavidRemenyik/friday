import AppKit

struct PointerHoverGuard {
    static let screenSwitchCooldown: TimeInterval = 0.45
    static let arrivalCooldown: TimeInterval = 0.55

    private(set) var lastScreenID: String?
    private(set) var suppressHoverUntil: TimeInterval = 0

    @discardableResult
    mutating func recordScreen(_ screenID: String, at now: TimeInterval) -> Bool {
        var switched = false
        if let prev = lastScreenID, !prev.isEmpty, !screenID.isEmpty, prev != screenID {
            switched = true
            suppressHoverUntil = max(suppressHoverUntil, now + Self.screenSwitchCooldown)
        }
        if !screenID.isEmpty {
            lastScreenID = screenID
        }
        return switched
    }

    mutating func noteHeadArrived(at now: TimeInterval) {
        suppressHoverUntil = max(suppressHoverUntil, now + Self.arrivalCooldown)
    }

    func allowsHoverOpen(pointerScreenID: String, headScreenID: String, at now: TimeInterval) -> Bool {
        guard !headScreenID.isEmpty, pointerScreenID == headScreenID else { return false }
        return now >= suppressHoverUntil
    }

    static func shouldAutoCloseHoverCard(
        isComposing: Bool,
        openedByHover: Bool,
        cardPinned: Bool,
        forcedCompose: Bool,
        pointerScreenID: String,
        headScreenID: String
    ) -> Bool {
        guard isComposing, openedByHover, !cardPinned, !forcedCompose else { return false }
        guard !pointerScreenID.isEmpty, !headScreenID.isEmpty else { return false }
        return pointerScreenID != headScreenID
    }
}

extension IslandController {
    private static var heads: [IslandController] = []
    private static let headGap: CGFloat = 8
    private static let headMargin: CGFloat = 8
    private static let readAfter: TimeInterval = 5

    public func installHead(state: AppState, screenID: String, from origin: CGPoint?) {
        install(state: state)
        let edge = Self.heads.first?.placement.edge ?? (Self.shared.placement.edge == .right ? .left : .right)
        setPlacement(DropPlacement(edge: edge, fraction: 0.5, screenID: screenID), persist: false)
        Self.heads.append(self)
        let target = Self.restackHeads(holding: self)
        if let origin {
            arrive(from: origin, to: target, persist: false)
        } else {
            setPlacement(target, persist: false)
        }
    }

    func leaveHeads() {
        guard let index = Self.heads.firstIndex(where: { $0 === self }) else { return }
        Self.heads.remove(at: index)
        Self.restackHeads()
    }

    func headSurfaceChanged() {
        guard Self.heads.contains(where: { $0 === self }) else { return }
        Self.restackHeads()
    }

    func claimHeadCard(explicit: Bool) -> Bool {
        guard Self.heads.contains(where: { $0 === self }) else { return true }
        let others = Self.heads.filter { $0 !== self && $0.showsCard }
        if !explicit && others.contains(where: \.cardPinned) { return false }
        others.forEach { $0.closeCompose(dismissViewedFinished: $0.composeOpenedAt.map { Date().timeIntervalSince($0) >= Self.readAfter } ?? false) }
        return true
    }

    var anotherHeadPinned: Bool {
        Self.heads.contains { $0 !== self && $0.showsCard && $0.cardPinned }
    }

    static func headIndex(for controller: IslandController) -> Int? {
        heads.firstIndex(where: { $0 === controller })
    }

    @discardableResult
    private static func restackHeads(holding held: IslandController? = nil) -> DropPlacement {
        guard let first = heads.first else { return held?.placement ?? .init(edge: .right, fraction: 0.5, screenID: "") }
        let screen = ScreenMetrics.resolve(screenID: first.placement.screenID)
        let edge = first.placement.edge
        let room = screen.visibleFrame.height
        let mouse = NSEvent.mouseLocation
        let anchor = heads.firstIndex { $0 !== held && $0.currentFrame.contains(mouse) } ?? heads.firstIndex(where: \.showsCard)

        let heights = heads.map { max(1, $0.surfaceHeight) }
        let sum = heights.reduce(0, +)
        let usable = room - headMargin * 2
        let gap = heads.count > 1 && sum + headGap * CGFloat(heads.count - 1) > usable
            ? (usable - sum) / CGFloat(heads.count - 1)
            : headGap
        var tops: [CGFloat] = []
        var top: CGFloat = 0
        for h in heights {
            tops.append(top)
            top += h + gap
        }
        let used = top - gap
        var shift = (room - used) / 2
        let zoo = AgentZooController.shared
        let zooFrame = zoo.currentFrame
        if AgentZooLayout.normalizedEdge(zoo.placement.edge) == edge, screen.screenFrame.intersects(zooFrame) {
            let zooTop = screen.visibleFrame.maxY - zooFrame.maxY
            let zooBottom = screen.visibleFrame.maxY - zooFrame.minY
            shift = zooTop > room - zooBottom ? zooTop - headGap - used : zooBottom + headGap
        }
        if let anchor {
            shift = heads[anchor].placement.fraction * room - tops[anchor] - heights[anchor] / 2
        }
        if used <= usable {
            shift = min(max(shift, headMargin), room - headMargin - used)
        }

        var heldTarget = held?.placement ?? first.placement
        for (i, head) in heads.enumerated() {
            let target = DropPlacement(edge: edge, fraction: (shift + tops[i] + heights[i] / 2) / room, screenID: screen.screenID)
            if head === held {
                heldTarget = target
            } else if i != anchor, head.placement.edge != edge || abs(head.placement.fraction - target.fraction) > 0.001 {
                head.setPlacement(target, animated: true, persist: false)
            }
        }
        return heldTarget
    }
}
