import AppKit
import CoreGraphics
import SwiftUI

struct IslandTuckPhysics {
    static let anticipationKick: CGFloat = -3.8
    static let tuckTarget: CGFloat = 1.16
    static let tuckPull: CGFloat = 48.0
    static let tuckDamping: CGFloat = 5.0
    static let pulseKick: CGFloat = -2.2
    static let pulsePull: CGFloat = 68.0
    static let pulseApex: CGFloat = 0.85
    static let pulseReturnVelocity: CGFloat = -4.2

    static let popInitialVelocity: CGFloat = -4.6
    static let popDuration: CGFloat = 0.36
    static let popBounce: CGFloat = 0.50

    var value: CGFloat = 0
    var velocity: CGFloat = 0
    var hiding: Bool = false
    var pulsing: Bool = false

    private static var popOmega: CGFloat { 2 * .pi / popDuration }
    private static var popStiffness: CGFloat { popOmega * popOmega }
    private static var popDamping: CGFloat { 2 * (1 - popBounce) * popOmega }

    mutating func setTarget(hidden: Bool) {
        pulsing = false
        hiding = hidden
        if hidden {
            if value < 0.15 && velocity >= -0.5 {
                velocity = Self.anticipationKick
            }
        } else {
            if value > 0.85 && velocity >= 0 {
                velocity = Self.popInitialVelocity
            }
        }
    }

    mutating func startPulse() {
        pulsing = true
        hiding = true
        if value < 0.15 && velocity >= -0.5 {
            velocity = Self.pulseKick
        }
    }

    @discardableResult
    mutating func step(dt rawDT: CGFloat) -> Bool {
        let dt = min(max(rawDT, 1.0 / 240.0), 1.0 / 30.0)
        let h = dt * 0.5
        for _ in 0..<2 {
            if hiding {
                let pull = pulsing ? Self.pulsePull : Self.tuckPull
                let a = (Self.tuckTarget - value) * pull - velocity * Self.tuckDamping
                velocity += a * h
                value += velocity * h
                if pulsing && value >= Self.pulseApex {
                    pulsing = false
                    hiding = false
                    velocity = Self.pulseReturnVelocity
                } else if !pulsing && value >= 1.0 {
                    value = 1.0
                    velocity = 0
                    return true
                }
            } else {
                let a = -value * Self.popStiffness - velocity * Self.popDamping
                velocity += a * h
                value += velocity * h
                if value < -0.32 {
                    value = -0.32
                    if velocity < 0 { velocity = 0 }
                }
            }
        }
        if !hiding && abs(value) < 0.002 && abs(velocity) < 0.04 {
            value = 0
            velocity = 0
            return true
        }
        return false
    }
}

struct IslandTuckRender: Equatable {
    static let edgeOvershootPad: CGFloat = 18
    static let notchOvershootPad: CGFloat = 12

    let dropSize: CGSize
    let earRadius: CGFloat
    let offset: CGSize
    let scaleX: CGFloat
    let scaleY: CGFloat
    let scaleAnchor: UnitPoint
    let contentOffset: CGSize
    let eyeScaleX: CGFloat
    let eyeScaleY: CGFloat
    let contentOpacity: Double

    static func animFrame(home: CGRect, edge: DropEdge, isHardwareNotch: Bool) -> CGRect {
        if isHardwareNotch {
            return CGRect(
                x: home.minX - notchOvershootPad,
                y: home.minY,
                width: home.width + notchOvershootPad * 2,
                height: home.height
            )
        }
        switch edge {
        case .left:
            return CGRect(x: home.minX, y: home.minY, width: home.width + edgeOvershootPad, height: home.height)
        case .right:
            return CGRect(x: home.minX - edgeOvershootPad, y: home.minY, width: home.width + edgeOvershootPad, height: home.height)
        case .top, .notch:
            return CGRect(x: home.minX, y: home.minY - edgeOvershootPad, width: home.width, height: home.height + edgeOvershootPad)
        case .bottom:
            return CGRect(x: home.minX, y: home.minY, width: home.width, height: home.height + edgeOvershootPad)
        }
    }

    static func alignment(edge: DropEdge, isHardwareNotch: Bool) -> Alignment {
        if isHardwareNotch { return .top }
        switch edge {
        case .left: return .leading
        case .right: return .trailing
        case .top, .notch: return .top
        case .bottom: return .bottom
        }
    }

    static func scaleAnchor(edge: DropEdge, isHardwareNotch: Bool) -> UnitPoint {
        if isHardwareNotch { return .top }
        switch edge {
        case .left: return .leading
        case .right: return .trailing
        case .top, .notch: return .top
        case .bottom: return .bottom
        }
    }

    static func wallDirection(edge: DropEdge, isHardwareNotch: Bool) -> CGPoint {
        if isHardwareNotch { return CGPoint(x: 1, y: 0) }
        switch edge {
        case .left: return CGPoint(x: -1, y: 0)
        case .right: return CGPoint(x: 1, y: 0)
        case .top, .notch: return CGPoint(x: 0, y: -1)
        case .bottom: return CGPoint(x: 0, y: 1)
        }
    }

    static func gazeVector(edge: DropEdge, isHardwareNotch: Bool, hiding: Bool, tuck: CGFloat) -> CGPoint? {
        let dir = wallDirection(edge: edge, isHardwareNotch: isHardwareNotch)
        if hiding {
            return dir
        }
        if tuck > -0.02 {
            return CGPoint(x: -dir.x * 0.85, y: -dir.y * 0.85)
        }
        return nil
    }

    static func compute(
        tuck: CGFloat,
        edge: DropEdge,
        isHardwareNotch: Bool,
        homeSize: CGSize,
        notchWidth: CGFloat = 0,
        earRadius: CGFloat
    ) -> IslandTuckRender {
        let anchor = scaleAnchor(edge: edge, isHardwareNotch: isHardwareNotch)
        guard abs(tuck) >= 0.0001 else {
            return IslandTuckRender(
                dropSize: homeSize,
                earRadius: earRadius,
                offset: .zero,
                scaleX: 1,
                scaleY: 1,
                scaleAnchor: anchor,
                contentOffset: .zero,
                eyeScaleX: 1,
                eyeScaleY: 1,
                contentOpacity: 1
            )
        }

        let t = min(1, max(-0.32, tuck))

        if isHardwareNotch {
            if t <= 0 {
                let s = -t
                let extra = min(notchOvershootPad * 2 - 2, s * 46)
                return IslandTuckRender(
                    dropSize: CGSize(width: homeSize.width + extra, height: homeSize.height),
                    earRadius: earRadius,
                    offset: .zero,
                    scaleX: 1,
                    scaleY: 1,
                    scaleAnchor: anchor,
                    contentOffset: CGSize(width: -extra * 0.14, height: 0),
                    eyeScaleX: 1 + s * 0.28,
                    eyeScaleY: 1 - s * 0.14,
                    contentOpacity: 1
                )
            }
            let smooth = t * t * (3 - 2 * t)
            let minW = min(homeSize.width, max(notchWidth, 0))
            let dropW = homeSize.width - (homeSize.width - minW) * smooth
            let ear = earRadius * max(0, 1 - max(0, (t - 0.55) / 0.45))
            let opacity = Double(max(0, min(1, 1 - (t - 0.18) / 0.50)))
            return IslandTuckRender(
                dropSize: CGSize(width: dropW, height: homeSize.height),
                earRadius: ear,
                offset: .zero,
                scaleX: 1,
                scaleY: 1,
                scaleAnchor: anchor,
                contentOffset: CGSize(width: t * 8, height: 0),
                eyeScaleX: max(0.45, 1 - t * 0.48),
                eyeScaleY: 1 + t * 0.08,
                contentOpacity: opacity
            )
        }

        let vertical = edge == .left || edge == .right
        let depth = vertical ? homeSize.width : homeSize.height

        if t <= 0 {
            let s = -t
            let stretch = min(edgeOvershootPad - 2, s * depth * 0.85)
            let dropSize = vertical
                ? CGSize(width: homeSize.width + stretch, height: homeSize.height)
                : CGSize(width: homeSize.width, height: homeSize.height + stretch)
            let crossPinch = max(0.92, 1 - s * 0.20)
            let push = stretch * 0.32
            let contentOffset: CGSize
            switch edge {
            case .left: contentOffset = CGSize(width: push, height: 0)
            case .right: contentOffset = CGSize(width: -push, height: 0)
            case .top, .notch: contentOffset = CGSize(width: 0, height: push)
            case .bottom: contentOffset = CGSize(width: 0, height: -push)
            }
            return IslandTuckRender(
                dropSize: dropSize,
                earRadius: earRadius,
                offset: .zero,
                scaleX: vertical ? 1 : crossPinch,
                scaleY: vertical ? crossPinch : 1,
                scaleAnchor: anchor,
                contentOffset: contentOffset,
                eyeScaleX: vertical ? (1 + s * 0.28) : (1 - s * 0.14),
                eyeScaleY: vertical ? (1 - s * 0.14) : (1 + s * 0.28),
                contentOpacity: 1
            )
        }

        let slide = t * (depth + 3)
        let offset: CGSize
        let lean = t * 4
        let contentOffset: CGSize
        switch edge {
        case .left:
            offset = CGSize(width: -slide, height: 0)
            contentOffset = CGSize(width: -lean, height: 0)
        case .right:
            offset = CGSize(width: slide, height: 0)
            contentOffset = CGSize(width: lean, height: 0)
        case .top, .notch:
            offset = CGSize(width: 0, height: -slide)
            contentOffset = CGSize(width: 0, height: -lean)
        case .bottom:
            offset = CGSize(width: 0, height: slide)
            contentOffset = CGSize(width: 0, height: lean)
        }
        let crossPinch = max(0.80, 1 - t * 0.20)
        let normalStretch = 1 + t * 0.10
        let opacity = Double(max(0, min(1, 1 - (t - 0.32) / 0.55)))
        return IslandTuckRender(
            dropSize: homeSize,
            earRadius: earRadius,
            offset: offset,
            scaleX: vertical ? normalStretch : crossPinch,
            scaleY: vertical ? crossPinch : normalStretch,
            scaleAnchor: anchor,
            contentOffset: contentOffset,
            eyeScaleX: vertical ? max(0.65, 1 - t * 0.28) : (1 + t * 0.10),
            eyeScaleY: vertical ? (1 + t * 0.10) : max(0.65, 1 - t * 0.28),
            contentOpacity: opacity
        )
    }
}

@MainActor
final class IslandTuckDriver {
    private(set) var physics = IslandTuckPhysics()
    private var timer: Timer?
    private var delayTimer: Timer?
    private var lastTick: TimeInterval = 0

    var isRunning: Bool { timer != nil || delayTimer != nil }
    var isTicking: Bool { timer != nil }
    var targetHidden: Bool { physics.hiding }

    func animate(
        to hidden: Bool,
        delay: TimeInterval = 0,
        onStart: @escaping @MainActor () -> Void,
        onFrame: @escaping @MainActor (CGFloat, Bool) -> Void,
        onFinish: @escaping @MainActor (Bool) -> Void
    ) {
        delayTimer?.invalidate()
        delayTimer = nil

        if timer != nil {
            physics.setTarget(hidden: hidden)
            onFrame(physics.value, hidden)
            return
        }

        let start: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            self.physics.setTarget(hidden: hidden)
            self.lastTick = ProcessInfo.processInfo.systemUptime
            onStart()
            onFrame(self.physics.value, self.physics.hiding)
            let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, self.timer === timer else {
                        timer.invalidate()
                        return
                    }
                    let now = ProcessInfo.processInfo.systemUptime
                    let dt = CGFloat(now - self.lastTick)
                    self.lastTick = now
                    let done = self.physics.step(dt: dt)
                    onFrame(self.physics.value, self.physics.hiding)
                    if done {
                        self.timer?.invalidate()
                        self.timer = nil
                        onFinish(self.physics.hiding)
                    }
                }
            }
            RunLoop.main.add(t, forMode: .common)
            self.timer = t
        }

        if delay > 0 {
            let d = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.delayTimer = nil
                    start()
                }
            }
            RunLoop.main.add(d, forMode: .common)
            delayTimer = d
        } else {
            start()
        }
    }

    func pulse(
        delay: TimeInterval = 0,
        onStart: @escaping @MainActor () -> Void,
        onFrame: @escaping @MainActor (CGFloat, Bool) -> Void,
        onFinish: @escaping @MainActor (Bool) -> Void
    ) {
        delayTimer?.invalidate()
        delayTimer = nil

        if timer != nil {
            physics.startPulse()
            onFrame(physics.value, physics.hiding)
            return
        }

        let start: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            self.physics.startPulse()
            self.lastTick = ProcessInfo.processInfo.systemUptime
            onStart()
            onFrame(self.physics.value, self.physics.hiding)
            let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, self.timer === timer else {
                        timer.invalidate()
                        return
                    }
                    let now = ProcessInfo.processInfo.systemUptime
                    let dt = CGFloat(now - self.lastTick)
                    self.lastTick = now
                    let done = self.physics.step(dt: dt)
                    onFrame(self.physics.value, self.physics.hiding)
                    if done {
                        self.timer?.invalidate()
                        self.timer = nil
                        onFinish(self.physics.hiding)
                    }
                }
            }
            RunLoop.main.add(t, forMode: .common)
            self.timer = t
        }

        if delay > 0 {
            let d = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.delayTimer = nil
                    start()
                }
            }
            RunLoop.main.add(d, forMode: .common)
            delayTimer = d
        } else {
            start()
        }
    }

    func snap(hidden: Bool) {
        cancel()
        physics.pulsing = false
        physics.hiding = hidden
        physics.value = hidden ? 1 : 0
        physics.velocity = 0
    }

    func cancel() {
        delayTimer?.invalidate()
        delayTimer = nil
        timer?.invalidate()
        timer = nil
    }
}
