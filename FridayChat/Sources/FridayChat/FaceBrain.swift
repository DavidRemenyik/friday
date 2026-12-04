import SwiftUI

public enum FaceMood: String, CaseIterable, Identifiable, Codable, Sendable {
    case happy, playful, calm, sassy

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }

    var openBoost: Double {
        switch self {
        case .happy: return 0.06
        case .playful: return 0.16
        case .calm: return 0
        case .sassy: return -0.14
        }
    }

    var cheek: Double {
        switch self {
        case .happy: return 0.22
        case .playful: return 0.12
        case .calm, .sassy: return 0
        }
    }

    var trickGap: ClosedRange<Double> {
        switch self {
        case .happy: return 8...16
        case .playful: return 4...9
        case .calm: return 16...30
        case .sassy: return 9...18
        }
    }

    fileprivate var tricks: [FaceTrick] {
        switch self {
        case .happy: return [.dream, .heart, .wink, .peek, .yawn, .snore]
        case .playful: return [.wink, .lookAround, .roll, .heart, .startle, .peek, .dream, .snore]
        case .calm: return [.peek, .yawn, .snore, .dream]
        case .sassy: return [.roll, .peek, .yawn, .lookAround, .snore]
        }
    }
}

private enum FaceTrick {
    case peek, wink, lookAround, roll, dream, heart, yawn, snore, startle

    var duration: TimeInterval {
        switch self {
        case .peek: return 2.0
        case .wink: return 1.6
        case .lookAround: return 2.6
        case .roll: return 2.2
        case .dream, .yawn: return 2.4
        case .heart: return 1.8
        case .snore: return 4.0
        case .startle: return 1.4
        }
    }
}

private final class LevelSmoother {
    private var current: Double = 0
    private var lastTime: TimeInterval = 0

    func step(target: Float, at time: TimeInterval) -> Double {
        let clamped = Double(max(0, min(1, target)))
        let dt = lastTime == 0 ? 1.0 / 60.0 : min(max(time - lastTime, 0.001), 0.1)
        lastTime = time
        let rate = clamped > current ? 22.0 : 9.5
        let factor = 1.0 - exp(-rate * dt)
        current += (clamped - current) * factor
        return current
    }
}

final class FaceBrain {
    private var last: TimeInterval = 0
    private var look = CGPoint.zero
    private var open: Double = 0
    private var nextBlink: TimeInterval = 0
    private var blinkStart: TimeInterval = -10
    private var trick: FaceTrick?
    private var trickStart: TimeInterval = 0
    private var nextTrick: TimeInterval = 0
    private var phase: FacePhase = .idle
    private var wasAsleep = true
    private var wakeStart: TimeInterval = -10
    private let mic = LevelSmoother()
    private let voice = LevelSmoother()
    private var initialized = false

    func pose(at t: TimeInterval, inputs: FaceInputs, cursor: CGPoint, mood: FaceMood) -> FacePose {
        if !initialized {
            initialized = true
            if inputs.startAwake {
                wasAsleep = false
                phase = inputs.phase
                open = inputs.phase == .searching ? 0.78 : 1.0
                look = Self.initialLook(inputs: inputs, cursor: cursor)
            }
        }
        let dt = last == 0 ? 1.0 / 60.0 : min(max(t - last, 0.001), 0.1)
        last = t
        if nextBlink == 0 {
            nextBlink = t + Double.random(in: 2.8...5.5)
            nextTrick = t + 3
        }

        let asleep = inputs.phase == .idle && !inputs.dragging && !inputs.awake && !inputs.cheer
        if inputs.phase != phase || asleep != wasAsleep {
            if wasAsleep && !asleep { wakeStart = t }
            wasAsleep = asleep
            phase = inputs.phase
            trick = nil
            nextTrick = t + 3
        }

        let micLevel = mic.step(target: inputs.micClosed ? 0 : inputs.micLevel, at: t)
        let syntheticOut: Float = inputs.speechBounce && inputs.phase == .speaking
            ? Float(max(0, 0.45 + 0.35 * sin(t * 8.5) + 0.2 * sin(t * 15.3)))
            : inputs.outLevel
        let outLevel = voice.step(target: syntheticOut, at: t)

        var pose = FacePose()
        var target = CGPoint.zero
        var targetOpen = 1.0
        var rate = 10.0
        var shape = EyeShape.open
        var pupil = 1.0

        switch inputs.phase {
        case .idle:
            if inputs.awake {
                target = cursor
                rate = 13
            } else {
                targetOpen = 0
                rate = 2
                pose.offset.y = sin(t * 1.3) * 0.6
            }
        case .connecting:
            target = CGPoint(x: sin(t * 3.2) * 0.75, y: -0.15)
            rate = 9
        case .listening:
            target = cursor
            targetOpen = inputs.micClosed ? 0.78 : 1 + micLevel * 0.28
            rate = 12
        case .thinking:
            target = CGPoint(x: 0.62 + cos(t * 1.8) * 0.18, y: -0.62 + sin(t * 1.8) * 0.18)
            targetOpen = 0.86
            rate = 5
        case .searching:
            target = CGPoint(x: sin(t * 3.6) * 0.82, y: -0.05 + cos(t * 1.9) * 0.06)
            targetOpen = 0.78
            pupil = 0.82
            rate = 11
        case .speaking:
            target = cursor
            targetOpen = 1 - outLevel * 0.32
            pose.offset.y = -outLevel * 1.8
            pose.stretch = 1 + outLevel * 0.1
        case .acting:
            target = cursor
            targetOpen = 0.84
            pupil = 0.86
            rate = 14
        case .error:
            shape = .cross
        }
        if inputs.cheer {
            shape = .happy
            target = .zero
            pose.offset.y = -abs(sin(t * 7)) * 1.6
        }
        if !asleep && shape == .open && inputs.phase != .searching {
            targetOpen += mood.openBoost
        }

        if inputs.dragging {
            target = CGPoint(x: sin(t * 11) * 0.35, y: -0.2)
            targetOpen = 1.22
            pupil = 0.7
            rate = 16
        }
        if let travel = inputs.travel {
            target = travel
            targetOpen = 1.15
            pupil = 0.8
            rate = 24
        }

        let follow = 1 - exp(-rate * dt)
        look.x += (target.x - look.x) * follow
        look.y += (target.y - look.y) * follow
        open += (targetOpen - open) * (1 - exp(-(asleep ? 2.5 : 9) * dt))

        var openL = open
        var openR = open
        var lookL = look
        var lookR = look
        var shapeL = shape
        var shapeR = shape

        let wake = t - wakeStart
        if wake >= 0 && wake < 0.55 {
            let swell = sin(wake / 0.55 * .pi)
            openL *= 1 + 0.3 * swell
            openR *= 1 + 0.3 * swell
            pupil *= 1 - 0.25 * swell
            pose.offset.y -= swell * 1.4
        }

        if !asleep && shape == .open {
            if t >= nextBlink {
                blinkStart = t
                nextBlink = t + Double.random(in: 2.2...5.5)
            }
            let blink = Self.blink(t - blinkStart)
            openL *= blink
            openR *= blink
        }

        if asleep {
            if trick == nil && t >= nextTrick {
                trick = mood.tricks.randomElement()
                trickStart = t
            }
            if let current = trick {
                let p = (t - trickStart) / current.duration
                if p >= 1 {
                    trick = nil
                    nextTrick = t + Double.random(in: mood.trickGap)
                } else {
                    let env = min(1, sin(p * .pi) * 2.5)
                    switch current {
                    case .peek:
                        openR = max(openR, 0.85 * env)
                        lookR = Self.mix(.zero, cursor, env)
                    case .wink:
                        openL = max(openL, 0.95 * env)
                        lookL = Self.mix(.zero, cursor, env)
                        if env > 0.3 { shapeR = .happy }
                    case .lookAround:
                        openL = max(openL, 0.9 * env)
                        openR = openL
                        lookL = Self.mix(.zero, CGPoint(x: sin(p * 2 * .pi) * 0.9, y: 0), env)
                        lookR = lookL
                    case .roll:
                        openL = max(openL, env)
                        openR = openL
                        let angle = p * 2 * .pi - .pi / 2
                        lookL = Self.mix(.zero, CGPoint(x: cos(angle) * 0.85, y: sin(angle) * 0.85), env)
                        lookR = lookL
                    case .dream:
                        if env > 0.2 {
                            shapeL = .happy
                            shapeR = .happy
                        }
                        pose.offset.y -= abs(sin(p * 4 * .pi)) * 1.0
                    case .heart:
                        if env > 0.2 {
                            shapeL = .heart
                            shapeR = .heart
                        }
                        pose.stretch *= 1 + 0.08 * sin(p * 6 * .pi)
                    case .yawn:
                        openL = max(openL, 0.6 * env)
                        openR = openL
                        pose.stretch *= 1 + 0.35 * env
                        pose.offset.y += env * 0.8
                    case .snore:
                        pose.offset.y -= sin(p * .pi) * 1.6
                        pose.snore = env
                    case .startle:
                        openL = max(openL, 1.3 * env)
                        openR = openL
                        pupil *= 1 - 0.4 * env
                        pose.offset.y -= env * 1.2
                    }
                }
            }
        }

        pose.left = EyePose(open: openL, look: lookL, shape: shapeL, pupil: pupil)
        pose.right = EyePose(open: openR, look: lookR, shape: shapeR, pupil: pupil)
        return pose
    }

    static func staticPose(inputs: FaceInputs, cursor: CGPoint, mood: FaceMood) -> FacePose {
        var pose = FacePose()
        var target = Self.initialLook(inputs: inputs, cursor: cursor)
        var targetOpen = 1.0
        var shape = EyeShape.open
        var pupil = 1.0

        switch inputs.phase {
        case .idle:
            if !inputs.awake && !inputs.dragging && !inputs.cheer {
                targetOpen = 0
            }
        case .connecting:
            target = CGPoint(x: 0.45, y: -0.15)
        case .listening:
            targetOpen = inputs.micClosed ? 0.78 : 1.0
        case .thinking:
            target = CGPoint(x: 0.62, y: -0.62)
            targetOpen = 0.86
        case .searching:
            target = CGPoint(x: 0.55, y: -0.05)
            targetOpen = 0.78
            pupil = 0.82
        case .speaking:
            targetOpen = 0.90
            pose.offset.y = -0.8
            pose.stretch = 1.05
        case .acting:
            targetOpen = 0.84
            pupil = 0.86
        case .error:
            shape = .cross
        }
        if inputs.cheer {
            shape = .happy
            target = .zero
        }
        if targetOpen > 0 && shape == .open && inputs.phase != .searching {
            targetOpen += mood.openBoost
        }
        if let travel = inputs.travel {
            target = travel
            targetOpen = 1.15
            pupil = 0.8
        }

        let eye = EyePose(open: targetOpen, look: target, shape: shape, pupil: pupil)
        pose.left = eye
        pose.right = eye
        return pose
    }

    private static func initialLook(inputs: FaceInputs, cursor: CGPoint) -> CGPoint {
        switch inputs.phase {
        case .thinking: return CGPoint(x: 0.62, y: -0.62)
        case .searching: return CGPoint(x: 0.55, y: -0.06)
        default: return inputs.travel ?? cursor
        }
    }

    private static func blink(_ elapsed: TimeInterval) -> Double {
        guard elapsed >= 0 && elapsed < 0.16 else { return 1 }
        return 1 - sin(elapsed / 0.16 * .pi)
    }

    private static func mix(_ a: CGPoint, _ b: CGPoint, _ f: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}
