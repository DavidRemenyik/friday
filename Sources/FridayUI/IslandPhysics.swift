import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum DockFloor {
    private static var cachedDockList: AXUIElement?
    private static var cachedDockPID: pid_t = 0
    private static var lastRect: CGRect?
    private static var lastSampleTime: TimeInterval = 0

    static func cachedRectCG(maxAge: TimeInterval = 0.08) -> CGRect? {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSampleTime <= maxAge {
            return lastRect
        }
        return refreshRectCG()
    }

    @discardableResult
    static func refreshRectCG() -> CGRect? {
        lastSampleTime = ProcessInfo.processInfo.systemUptime
        guard let list = resolveDockList() else {
            lastRect = nil
            return nil
        }
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(list, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(list, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef else {
            cachedDockList = nil
            lastRect = nil
            return nil
        }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else {
            lastRect = nil
            return nil
        }
        let rect = CGRect(origin: pos, size: size)
        lastRect = rect
        return rect
    }

    static func bottomFloorY(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        primaryMaxY: CGFloat,
        dockRectCG: CGRect?
    ) -> CGFloat {
        guard let dock = dockRectCG else {
            return visibleFrame.minY
        }
        guard dock.width > dock.height else {
            return screenFrame.minY
        }
        let dockMidX = dock.midX
        guard dockMidX >= screenFrame.minX && dockMidX <= screenFrame.maxX else {
            return screenFrame.minY
        }
        let cgBottom = primaryMaxY - screenFrame.minY
        let intrusion = cgBottom - dock.minY
        if intrusion <= 1 {
            return screenFrame.minY
        }
        let maxReasonable = max(visibleFrame.minY - screenFrame.minY + 32, dock.height + 24)
        return screenFrame.minY + min(intrusion, maxReasonable)
    }

    private static func resolveDockList() -> AXUIElement? {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            cachedDockList = nil
            cachedDockPID = 0
            return nil
        }
        let pid = dockApp.processIdentifier
        if let existing = cachedDockList, cachedDockPID == pid {
            return existing
        }
        let appEl = AXUIElementCreateApplication(pid)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return nil
        }
        for child in children {
            var roleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef) == .success,
               (roleRef as? String) == (kAXListRole as String) {
                cachedDockList = child
                cachedDockPID = pid
                return child
            }
        }
        return nil
    }
}

struct DragTracker {
    private struct Sample {
        let point: CGPoint
        let time: TimeInterval
    }

    private struct AxisShake {
        var extreme: CGFloat?
        var direction: Int = 0
        var reversals: [TimeInterval] = []

        mutating func record(_ value: CGFloat, at time: TimeInterval, strokeMin: CGFloat, window: TimeInterval) -> Bool {
            reversals.removeAll { time - $0 > window }
            guard let ext = extreme else {
                extreme = value
                return false
            }
            if direction == 0 {
                let delta = value - ext
                if abs(delta) >= strokeMin {
                    direction = delta > 0 ? 1 : -1
                    extreme = value
                }
                return false
            }
            if direction > 0 {
                if value > ext {
                    extreme = value
                } else if ext - value >= strokeMin {
                    direction = -1
                    extreme = value
                    reversals.append(time)
                }
            } else {
                if value < ext {
                    extreme = value
                } else if value - ext >= strokeMin {
                    direction = 1
                    extreme = value
                    reversals.append(time)
                }
            }
            return reversals.count >= 3
        }

        mutating func clearReversals() {
            reversals.removeAll()
        }
    }

    private var samples: [Sample] = []
    private var xShake = AxisShake()
    private var yShake = AxisShake()
    private var lastShakeTime: TimeInterval = -.infinity

    mutating func reset(at point: CGPoint, time: TimeInterval) {
        samples = [Sample(point: point, time: time)]
        xShake = AxisShake()
        yShake = AxisShake()
        _ = xShake.record(point.x, at: time, strokeMin: 30, window: 0.65)
        _ = yShake.record(point.y, at: time, strokeMin: 30, window: 0.65)
    }

    @discardableResult
    mutating func record(_ point: CGPoint, at time: TimeInterval) -> Bool {
        samples.append(Sample(point: point, time: time))
        samples.removeAll { time - $0.time > 0.45 }

        let shookX = xShake.record(point.x, at: time, strokeMin: 30, window: 0.65)
        let shookY = yShake.record(point.y, at: time, strokeMin: 30, window: 0.65)
        if (shookX || shookY) && time - lastShakeTime >= 1.0 {
            lastShakeTime = time
            xShake.clearReversals()
            yShake.clearReversals()
            return true
        }
        return false
    }

    func shakeCentroid(fallback: CGPoint) -> CGPoint {
        guard !samples.isEmpty else { return fallback }
        let sum = samples.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.point.x, y: $0.y + $1.point.y) }
        return CGPoint(x: sum.x / CGFloat(samples.count), y: sum.y / CGFloat(samples.count))
    }

    func releaseVelocity(at now: TimeInterval) -> CGVector {
        guard let last = samples.last, now - last.time <= 0.065 else { return .zero }
        let recent = samples.filter { last.time - $0.time <= 0.085 }
        guard recent.count >= 2 else { return .zero }

        var sumVx: CGFloat = 0
        var sumVy: CGFloat = 0
        var totalWeight: CGFloat = 0

        for i in 1..<recent.count {
            let a = recent[i - 1]
            let b = recent[i]
            let dt = b.time - a.time
            guard dt >= 0.001 else { continue }
            let segVx = (b.point.x - a.point.x) / CGFloat(dt)
            let segVy = (b.point.y - a.point.y) / CGFloat(dt)
            let age = last.time - b.time
            let weight = CGFloat(exp(-age * 24.0)) * CGFloat(dt)
            sumVx += segVx * weight
            sumVy += segVy * weight
            totalWeight += weight
        }

        guard totalWeight > 0 else { return .zero }
        var vx = sumVx / totalWeight
        var vy = sumVy / totalWeight
        let speed = hypot(vx, vy)
        if speed > BallPhysics.maxSpeed {
            let scale = BallPhysics.maxSpeed / speed
            vx *= scale
            vy *= scale
        }
        return CGVector(dx: vx, dy: vy)
    }
}

struct HoopGeometry: Equatable {
    static let backboardWidth: CGFloat = 10
    static let backboardHeight: CGFloat = 112
    static let rimWidth: CGFloat = 82
    static let rimPostRadius: CGFloat = 4.5
    static let panelWidth: CGFloat = 124
    static let panelHeight: CGFloat = 236

    let screenID: String
    let edge: DropEdge
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let backboardRect: CGRect
    let rimY: CGFloat
    let rimFrontX: CGFloat
    let rimBackX: CGFloat
    let panelFrame: CGRect

    var rimMinX: CGFloat { min(rimFrontX, rimBackX) }
    var rimMaxX: CGFloat { max(rimFrontX, rimBackX) }
    var rimCenterX: CGFloat { (rimFrontX + rimBackX) * 0.5 }
    var backboardFaceX: CGFloat { edge == .right ? backboardRect.minX : backboardRect.maxX }
    var rimPosts: [CGPoint] { [CGPoint(x: rimFrontX, y: rimY), CGPoint(x: rimBackX, y: rimY)] }

    static func make(on screen: ScreenMetrics, edge: DropEdge) -> HoopGeometry {
        let side: DropEdge = edge == .left ? .left : .right
        let vis = screen.visibleFrame
        let sf = screen.screenFrame
        let centerY = min(
            max(vis.minY + vis.height * 0.58, vis.minY + 130),
            vis.maxY - 120
        )
        let bbMinY = round(centerY - backboardHeight * 0.5)
        let bbX = side == .right ? (sf.maxX - backboardWidth) : sf.minX
        let backboardRect = CGRect(x: bbX, y: bbMinY, width: backboardWidth, height: backboardHeight)

        let rimY = bbMinY + 28
        let rimBackX: CGFloat
        let rimFrontX: CGFloat
        if side == .right {
            rimBackX = backboardRect.minX - 4
            rimFrontX = rimBackX - rimWidth
        } else {
            rimBackX = backboardRect.maxX + 4
            rimFrontX = rimBackX + rimWidth
        }

        let panelX = side == .right ? (sf.maxX - panelWidth) : sf.minX
        let rawPanelY = rimY - 76
        let panelY = round(min(max(rawPanelY, vis.minY), sf.maxY - panelHeight))
        let panelFrame = CGRect(x: round(panelX), y: panelY, width: panelWidth, height: panelHeight)

        return HoopGeometry(
            screenID: screen.screenID,
            edge: side,
            screenFrame: sf,
            visibleFrame: vis,
            backboardRect: backboardRect,
            rimY: rimY,
            rimFrontX: rimFrontX,
            rimBackX: rimBackX,
            panelFrame: panelFrame
        )
    }
}

struct BallPhysics {
    static let ballRadius: CGFloat = 22
    static let gravity: CGFloat = 2100
    static let airDrag: CGFloat = 0.22
    static let restitution: CGFloat = 0.60
    static let tangentialFriction: CGFloat = 0.88
    static let throwMinSpeed: CGFloat = 160
    static let maxSpeed: CGFloat = 2800
    static let wallBounceMinSpeed: CGFloat = 820
    static let floorBounceMinSpeed: CGFloat = 420
    static let maxBounces: Int = 8

    enum StepEvent: Equatable {
        case bounced(normal: CGVector, intensity: CGFloat)
        case scored
        case landed(placement: DropPlacement, screen: ScreenMetrics)
    }

    var position: CGPoint
    var velocity: CGVector
    var bounces: Int = 0
    var scoredThisThrow: Bool = false
    var flightTime: CGFloat = 0

    init(position: CGPoint, velocity: CGVector) {
        self.position = position
        self.velocity = velocity
    }

    mutating func step(
        dt: CGFloat,
        screens: [ScreenMetrics],
        hoop: HoopGeometry? = nil
    ) -> [StepEvent] {
        guard !screens.isEmpty else { return [] }
        let clampedDt = min(max(dt, 0.001), 1.0 / 30.0)
        let substeps = 2
        let subDt = clampedDt / CGFloat(substeps)
        var events: [StepEvent] = []

        for _ in 0..<substeps {
            let prev = position
            flightTime += subDt
            let dragFactor = max(0, 1 - Self.airDrag * subDt)
            velocity.dx *= dragFactor
            velocity.dy = (velocity.dy - Self.gravity * subDt) * dragFactor
            position.x += velocity.dx * subDt
            position.y += velocity.dy * subDt

            if let hoop {
                if let bounce = collideHoop(hoop: hoop) {
                    events.append(bounce)
                }
                if !scoredThisThrow && prev.y >= hoop.rimY && position.y < hoop.rimY {
                    let denom = prev.y - position.y
                    let t = denom > 0.0001 ? (prev.y - hoop.rimY) / denom : 0.5
                    let crossX = prev.x + (position.x - prev.x) * t
                    if crossX >= hoop.rimMinX + 4 && crossX <= hoop.rimMaxX - 4 {
                        scoredThisThrow = true
                        velocity.dx *= 0.48
                        velocity.dy = max(velocity.dy * 0.62, -460)
                        events.append(.scored)
                    }
                }
            }

            let screen = Self.screenContaining(point: position, screens: screens)
            if hoop == nil && flightTime >= 0.08 && screen.hasNotch
                && Self.isInNotchCatchCore(point: position, screen: screen)
                && velocity.dy > -500 && hypot(velocity.dx, velocity.dy) < 1500 {
                events.append(.landed(placement: DropPlacement(edge: .notch, fraction: 0.5, screenID: screen.screenID), screen: screen))
                return events
            }
            if let edgeEvent = collideScreenBounds(screen: screen, screens: screens, hoop: hoop) {
                events.append(edgeEvent)
                if case .landed = edgeEvent {
                    return events
                }
            }
        }

        return events
    }

    private mutating func collideHoop(hoop: HoopGeometry) -> StepEvent? {
        let r = Self.ballRadius
        let bb = hoop.backboardRect

        if position.y >= bb.minY - r * 0.4 && position.y <= bb.maxY + r * 0.4 {
            if hoop.edge == .right {
                if position.x + r > bb.minX && position.x < bb.maxX && velocity.dx > 0 {
                    let impact = abs(velocity.dx)
                    position.x = bb.minX - r
                    velocity.dx = -impact * 0.72
                    velocity.dy *= 0.92
                    return .bounced(normal: CGVector(dx: -1, dy: 0), intensity: min(1, impact / 1200))
                }
            } else {
                if position.x - r < bb.maxX && position.x > bb.minX && velocity.dx < 0 {
                    let impact = abs(velocity.dx)
                    position.x = bb.maxX + r
                    velocity.dx = impact * 0.72
                    velocity.dy *= 0.92
                    return .bounced(normal: CGVector(dx: 1, dy: 0), intensity: min(1, impact / 1200))
                }
            }
        }

        for post in hoop.rimPosts {
            let dx = position.x - post.x
            let dy = position.y - post.y
            let dist = hypot(dx, dy)
            let minDist = r + HoopGeometry.rimPostRadius
            if dist > 0.001 && dist < minDist {
                let nx = dx / dist
                let ny = dy / dist
                position.x = post.x + nx * minDist
                position.y = post.y + ny * minDist
                let vn = velocity.dx * nx + velocity.dy * ny
                if vn < 0 {
                    let bounceScale: CGFloat = 1 + 0.58
                    velocity.dx -= bounceScale * vn * nx
                    velocity.dy -= bounceScale * vn * ny
                    return .bounced(normal: CGVector(dx: nx, dy: ny), intensity: min(1, abs(vn) / 1100))
                }
            }
        }

        return nil
    }

    private mutating func collideScreenBounds(
        screen: ScreenMetrics,
        screens: [ScreenMetrics],
        hoop: HoopGeometry?
    ) -> StepEvent? {
        let r = Self.ballRadius
        let sf = screen.screenFrame
        let vis = screen.visibleFrame

        if position.x - r <= sf.minX && velocity.dx < 0 {
            if !Self.hasAdjacentScreen(from: screen, edge: .left, at: position, screens: screens) {
                let impact = abs(velocity.dx)
                let nearHoop = hoop?.screenID == screen.screenID && hoop?.edge == .left
                    && position.y >= (hoop?.backboardRect.minY ?? 0) - r && position.y <= (hoop?.backboardRect.maxY ?? 0) + r
                if !nearHoop && (impact < Self.wallBounceMinSpeed || bounces >= Self.maxBounces) {
                    position.x = sf.minX + r
                    let frac = Self.verticalFraction(y: position.y, visible: vis)
                    return .landed(placement: DropPlacement(edge: .left, fraction: frac, screenID: screen.screenID), screen: screen)
                }
                position.x = sf.minX + r
                velocity.dx = impact * Self.restitution
                velocity.dy *= Self.tangentialFriction
                bounces += 1
                return .bounced(normal: CGVector(dx: 1, dy: 0), intensity: min(1, impact / 1400))
            }
        }

        if position.x + r >= sf.maxX && velocity.dx > 0 {
            if !Self.hasAdjacentScreen(from: screen, edge: .right, at: position, screens: screens) {
                let impact = abs(velocity.dx)
                let nearHoop = hoop?.screenID == screen.screenID && hoop?.edge == .right
                    && position.y >= (hoop?.backboardRect.minY ?? 0) - r && position.y <= (hoop?.backboardRect.maxY ?? 0) + r
                if !nearHoop && (impact < Self.wallBounceMinSpeed || bounces >= Self.maxBounces) {
                    position.x = sf.maxX - r
                    let frac = Self.verticalFraction(y: position.y, visible: vis)
                    return .landed(placement: DropPlacement(edge: .right, fraction: frac, screenID: screen.screenID), screen: screen)
                }
                position.x = sf.maxX - r
                velocity.dx = -impact * Self.restitution
                velocity.dy *= Self.tangentialFriction
                bounces += 1
                return .bounced(normal: CGVector(dx: -1, dy: 0), intensity: min(1, impact / 1400))
            }
        }

        if position.y + r >= sf.maxY && velocity.dy > 0 {
            if !Self.hasAdjacentScreen(from: screen, edge: .top, at: position, screens: screens) {
                let impact = abs(velocity.dy)
                let inNotch = Self.isInNotchCaptureZone(point: position, screen: screen)
                    || Self.overlapsHardwareNotch(x: position.x, screen: screen)
                if (inNotch && impact < 1350) || impact < Self.wallBounceMinSpeed || bounces >= Self.maxBounces {
                    position.y = sf.maxY - r
                    if inNotch {
                        return .landed(placement: DropPlacement(edge: .notch, fraction: 0.5, screenID: screen.screenID), screen: screen)
                    }
                    let frac = Self.horizontalFraction(x: position.x, visible: vis)
                    let raw = DropPlacement(edge: .top, fraction: frac, screenID: screen.screenID)
                    return .landed(placement: Self.normalizePlacement(raw, on: screen), screen: screen)
                }
                position.y = sf.maxY - r
                velocity.dy = -impact * Self.restitution
                velocity.dx *= Self.tangentialFriction
                bounces += 1
                return .bounced(normal: CGVector(dx: 0, dy: -1), intensity: min(1, impact / 1400))
            }
        }

        let floorY = screen.bottomFloorY
        if position.y - r <= floorY && velocity.dy < 0 {
            if !Self.hasAdjacentScreen(from: screen, edge: .bottom, at: position, screens: screens) {
                let impact = abs(velocity.dy)
                if impact < Self.floorBounceMinSpeed || bounces >= Self.maxBounces {
                    position.y = floorY + r
                    let frac = Self.horizontalFraction(x: position.x, visible: vis)
                    return .landed(placement: DropPlacement(edge: .bottom, fraction: frac, screenID: screen.screenID), screen: screen)
                }
                position.y = floorY + r
                velocity.dy = impact * Self.restitution
                velocity.dx *= 0.84
                bounces += 1
                return .bounced(normal: CGVector(dx: 0, dy: 1), intensity: min(1, impact / 1400))
            }
        }

        return nil
    }

    static func isInNotchCaptureZone(point: CGPoint, screen: ScreenMetrics) -> Bool {
        if screen.hasNotch {
            let halfW = screen.notchWidth * 0.5 + 68
            let minY = screen.screenFrame.maxY - screen.notchHeight - 68
            return abs(point.x - screen.notchCenterX) <= halfW && point.y >= minY
        } else {
            let halfW: CGFloat = 92
            let minY = screen.screenFrame.maxY - 68
            return abs(point.x - screen.screenFrame.midX) <= halfW && point.y >= minY
        }
    }

    static func isInNotchCatchCore(point: CGPoint, screen: ScreenMetrics) -> Bool {
        guard screen.hasNotch else { return false }
        let halfW = screen.notchWidth * 0.5 + 28
        let minY = screen.screenFrame.maxY - screen.notchHeight - 28
        return abs(point.x - screen.notchCenterX) <= halfW && point.y >= minY
    }

    static func shouldLockToNotchOnRelease(point: CGPoint, screen: ScreenMetrics) -> Bool {
        isInNotchCaptureZone(point: point, screen: screen)
    }

    static func overlapsHardwareNotch(x: CGFloat, screen: ScreenMetrics, halfItemWidth: CGFloat = 38) -> Bool {
        guard screen.hasNotch else { return false }
        let exclusionHalf = screen.notchWidth * 0.5 + halfItemWidth + 16
        return abs(x - screen.notchCenterX) <= exclusionHalf
    }

    static func normalizePlacement(_ placement: DropPlacement, on screen: ScreenMetrics) -> DropPlacement {
        guard placement.edge == .top, screen.hasNotch else { return placement }
        let centerX = screen.visibleFrame.minX + placement.fraction * screen.visibleFrame.width
        if overlapsHardwareNotch(x: centerX, screen: screen) {
            return DropPlacement(edge: .notch, fraction: 0.5, screenID: screen.screenID)
        }
        return placement
    }

    static func verticalFraction(y: CGFloat, visible: CGRect) -> CGFloat {
        let raw = visible.height > 0 ? (visible.maxY - y) / visible.height : 0.5
        return min(0.92, max(0.08, raw))
    }

    static func horizontalFraction(x: CGFloat, visible: CGRect) -> CGFloat {
        let raw = visible.width > 0 ? (x - visible.minX) / visible.width : 0.5
        return min(0.92, max(0.08, raw))
    }

    static func screenContaining(point: CGPoint, screens: [ScreenMetrics]) -> ScreenMetrics {
        if let hit = screens.first(where: { $0.screenFrame.contains(point) }) {
            return hit
        }
        var best = screens[0]
        var bestDist = CGFloat.greatestFiniteMagnitude
        for screen in screens {
            let f = screen.screenFrame
            let cx = min(max(point.x, f.minX), f.maxX)
            let cy = min(max(point.y, f.minY), f.maxY)
            let d = hypot(point.x - cx, point.y - cy)
            if d < bestDist {
                bestDist = d
                best = screen
            }
        }
        return best
    }

    static func hasAdjacentScreen(
        from current: ScreenMetrics,
        edge: DropEdge,
        at point: CGPoint,
        screens: [ScreenMetrics]
    ) -> Bool {
        let a = current.screenFrame
        let tol: CGFloat = 6
        for other in screens where other.screenID != current.screenID {
            let b = other.screenFrame
            switch edge {
            case .left:
                if abs(b.maxX - a.minX) <= tol && point.y >= b.minY - 8 && point.y <= b.maxY + 8 { return true }
            case .right:
                if abs(b.minX - a.maxX) <= tol && point.y >= b.minY - 8 && point.y <= b.maxY + 8 { return true }
            case .top:
                if abs(b.minY - a.maxY) <= tol && point.x >= b.minX - 8 && point.x <= b.maxX + 8 { return true }
            case .bottom:
                if abs(b.maxY - a.minY) <= tol && point.x >= b.minX - 8 && point.x <= b.maxX + 8 { return true }
            case .notch:
                break
            }
        }
        return false
    }
}
