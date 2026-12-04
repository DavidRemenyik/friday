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
        private static let strokeMin: CGFloat = 30
        private static let window: TimeInterval = 0.65

        var extreme: CGFloat?
        var direction: Int = 0
        var reversals: [TimeInterval] = []

        mutating func record(_ value: CGFloat, at time: TimeInterval) -> Bool {
            reversals.removeAll { time - $0 > Self.window }
            guard let ext = extreme else {
                extreme = value
                return false
            }
            if direction == 0 {
                let delta = value - ext
                if abs(delta) >= Self.strokeMin {
                    direction = delta > 0 ? 1 : -1
                    extreme = value
                }
                return false
            }
            let progress = (value - ext) * CGFloat(direction)
            if progress > 0 {
                extreme = value
            } else if -progress >= Self.strokeMin {
                direction = -direction
                extreme = value
                reversals.append(time)
            }
            return reversals.count >= 3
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
        _ = xShake.record(point.x, at: time)
        _ = yShake.record(point.y, at: time)
    }

    @discardableResult
    mutating func record(_ point: CGPoint, at time: TimeInterval) -> Bool {
        samples.append(Sample(point: point, time: time))
        samples.removeAll { time - $0.time > 0.45 }

        let shookX = xShake.record(point.x, at: time)
        let shookY = yShake.record(point.y, at: time)
        if (shookX || shookY) && time - lastShakeTime >= 1.0 {
            lastShakeTime = time
            xShake.reversals.removeAll()
            yShake.reversals.removeAll()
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

