import AppKit
import SwiftUI

struct FaceInputs {
    var phase: AgentPhase
    var micClosed = false
    var micLevel: Float = 0
    var outLevel: Float = 0
    var dragging = false
}

enum EyeShape {
    case open, happy, cross, heart
}

struct EyePose {
    var open: Double = 1
    var look = CGPoint.zero
    var shape: EyeShape = .open
    var pupil: Double = 1
}

struct FacePose {
    var left = EyePose()
    var right = EyePose()
    var offset = CGPoint.zero
    var stretch: Double = 1
    var sleeping = false
}

private enum FaceTrick: CaseIterable {
    case lookAround, doubleBlink, wink, roll, happy, surprised, crossEyed, peek, yawn, heart

    var duration: TimeInterval {
        switch self {
        case .lookAround: return 2.4
        case .doubleBlink: return 0.7
        case .wink: return 0.8
        case .roll: return 1.6
        case .happy: return 1.5
        case .surprised: return 1.0
        case .crossEyed: return 1.4
        case .peek: return 1.6
        case .yawn: return 2.6
        case .heart: return 1.8
        }
    }
}

final class FaceBrain {
    static let sleepAfter: TimeInterval = 90

    private var last: TimeInterval = 0
    private var look = CGPoint.zero
    private var open: Double = 0.7
    private var nextBlink: TimeInterval = 0
    private var blinkStart: TimeInterval = -10
    private var trick: FaceTrick?
    private var trickStart: TimeInterval = 0
    private var nextTrick: TimeInterval = 0
    private var phase: AgentPhase = .idle
    private var wakeStart: TimeInterval = -10
    private var wasAsleep = false
    private var lastMouse = CGPoint.zero
    private var lastMouseMove: TimeInterval = -10
    private var idleSeconds: TimeInterval = 0
    private var nextIdleCheck: TimeInterval = 0
    private var wander = CGPoint.zero
    private var nextWander: TimeInterval = 0
    private let mic = LevelSmoother()
    private let voice = LevelSmoother()

    func pose(at t: TimeInterval, inputs: FaceInputs, center: CGPoint?) -> FacePose {
        let dt = last == 0 ? 1.0 / 60.0 : min(max(t - last, 0.001), 0.1)
        last = t
        if nextBlink == 0 {
            nextBlink = t + 1.5
            nextTrick = t + 4
        }

        if t >= nextIdleCheck {
            idleSeconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            nextIdleCheck = t + 1
        }
        let mouse = NSEvent.mouseLocation
        if hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) > 2 {
            lastMouse = mouse
            lastMouseMove = t
        }
        var cursor = CGPoint.zero
        if let center {
            let dx = mouse.x - center.x
            let dy = center.y - mouse.y
            let distance = max(1, hypot(dx, dy))
            let reach = min(1, distance / 180)
            cursor = CGPoint(x: dx / distance * reach, y: dy / distance * reach)
        }

        let asleep = inputs.phase == .idle && !inputs.dragging && idleSeconds > Self.sleepAfter
        if inputs.phase != phase {
            if phase == .idle { wakeStart = t }
            phase = inputs.phase
            trick = nil
        }
        if wasAsleep && !asleep { wakeStart = t }
        wasAsleep = asleep

        let micLevel = mic.step(target: inputs.micClosed ? 0 : inputs.micLevel, at: t)
        let outLevel = voice.step(target: inputs.outLevel, at: t)

        var pose = FacePose()
        var target = CGPoint.zero
        var targetOpen = 1.0
        var rate = 10.0
        var shape = EyeShape.open
        var pupil = 1.0

        switch inputs.phase {
        case .idle:
            if asleep {
                targetOpen = 0
                rate = 2
                pose.sleeping = true
                pose.offset.y = sin(t * 1.3) * 0.6
            } else if t - lastMouseMove < 1.2 {
                targetOpen = 0.72
                target = CGPoint(x: cursor.x * 0.8, y: cursor.y * 0.8)
                rate = 3
            } else {
                targetOpen = 0.72
                if t >= nextWander {
                    let angle = Double.random(in: 0..<(2 * .pi))
                    let radius = Double.random(in: 0...0.6)
                    wander = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius * 0.6)
                    nextWander = t + Double.random(in: 1.5...4.5)
                }
                target = wander
                rate = 4
            }
        case .connecting:
            target = CGPoint(x: sin(t * 3.2) * 0.75, y: -0.15)
            rate = 9
        case .listening:
            target = cursor
            targetOpen = inputs.micClosed ? 0.74 : 1 + micLevel * 0.28
            rate = 12
        case .thinking:
            target = CGPoint(x: 0.62 + cos(t * 1.8) * 0.18, y: -0.62 + sin(t * 1.8) * 0.18)
            targetOpen = 0.86
            rate = 5
        case .speaking:
            target = cursor
            targetOpen = 1 - outLevel * 0.32
            pose.offset.y = -outLevel * 1.8
            pose.stretch = 1 + outLevel * 0.1
            rate = 10
        case .acting:
            target = cursor
            targetOpen = 0.8
            pupil = 0.86
            rate = 14
        case .error:
            shape = .cross
        }

        if inputs.dragging {
            target = CGPoint(x: sin(t * 11) * 0.35, y: -0.2)
            targetOpen = 1.22
            pupil = 0.7
            rate = 16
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
        if wake < 0.55 {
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

        if inputs.phase == .idle && !asleep && !inputs.dragging {
            if trick == nil && t >= nextTrick {
                trick = FaceTrick.allCases.randomElement()
                trickStart = t
            }
            if let current = trick {
                let elapsed = t - trickStart
                let p = elapsed / current.duration
                if p >= 1 {
                    trick = nil
                    nextTrick = t + Double.random(in: 5...12)
                } else {
                    let swell = sin(p * .pi)
                    let ease = min(1, swell * 3)
                    switch current {
                    case .lookAround:
                        lookL = Self.mix(look, CGPoint(x: sin(p * 2 * .pi) * 0.9, y: -0.1), ease)
                        lookR = lookL
                    case .doubleBlink:
                        let blink = Self.blink(elapsed) * Self.blink(elapsed - 0.28)
                        openL *= blink
                        openR *= blink
                    case .wink:
                        if swell > 0.25 { shapeR = .happy }
                    case .roll:
                        let angle = p * 2 * .pi - .pi / 2
                        lookL = Self.mix(look, CGPoint(x: cos(angle) * 0.85, y: sin(angle) * 0.85), ease)
                        lookR = lookL
                    case .happy:
                        if swell > 0.15 {
                            shapeL = .happy
                            shapeR = .happy
                        }
                        pose.offset.y -= abs(sin(p * 4 * .pi)) * 1.2
                    case .surprised:
                        openL *= 1 + 0.35 * swell
                        openR *= 1 + 0.35 * swell
                        pupil *= 1 - 0.35 * swell
                        pose.offset.y -= swell * 1.2
                    case .crossEyed:
                        lookL = Self.mix(look, CGPoint(x: 0.85, y: 0.1), ease)
                        lookR = Self.mix(look, CGPoint(x: -0.85, y: 0.1), ease)
                    case .peek:
                        lookL = Self.mix(look, cursor, ease)
                        lookR = lookL
                        openL *= 1 + 0.25 * swell
                        openR *= 1 + 0.25 * swell
                    case .yawn:
                        openL *= 1 - 0.75 * swell
                        openR *= 1 - 0.75 * swell
                        pose.stretch *= 1 + 0.2 * swell
                        pose.offset.y += swell * 0.8
                    case .heart:
                        if swell > 0.12 {
                            shapeL = .heart
                            shapeR = .heart
                        }
                        pose.stretch *= 1 + 0.08 * sin(p * 6 * .pi)
                    }
                }
            }
        }

        pose.left = EyePose(open: openL, look: lookL, shape: shapeL, pupil: pupil)
        pose.right = EyePose(open: openR, look: lookR, shape: shapeR, pupil: pupil)
        return pose
    }

    private static func blink(_ elapsed: TimeInterval) -> Double {
        guard elapsed >= 0 && elapsed < 0.16 else { return 1 }
        return 1 - sin(elapsed / 0.16 * .pi)
    }

    private static func mix(_ a: CGPoint, _ b: CGPoint, _ f: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}

enum FaceRenderer {
    static func draw(_ pose: FacePose, t: TimeInterval, in context: inout GraphicsContext, size: CGSize, palette: IslandPalette) {
        let white = palette.isLight ? Color.black.opacity(0.86) : Color.white
        let ink = palette.isLight ? Color.white : Color.black
        let w = min(size.width * 0.28, size.height * 0.33)
        let h = w * 1.38
        let gap = w * 0.42
        let driftX = (pose.left.look.x + pose.right.look.x) * 0.5
        let driftY = (pose.left.look.y + pose.right.look.y) * 0.5
        let cx = size.width / 2 + pose.offset.x + driftX * w * 0.22
        let cy = size.height / 2 + pose.offset.y + driftY * w * 0.16

        for (index, eye) in [pose.left, pose.right].enumerated() {
            let ex = cx + (index == 0 ? -1 : 1) * (gap + w) / 2
            drawEye(eye, at: CGPoint(x: ex, y: cy), width: w, height: h * pose.stretch, white: white, ink: ink, in: &context)
        }

        if pose.sleeping {
            for k in 0..<2 {
                let p = (t * 0.4 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                let at = CGPoint(x: cx + gap / 2 + w * (0.7 + 0.5 * p), y: cy - h * (0.45 + 0.5 * p))
                let letter = Text("z")
                    .font(.system(size: w * (0.6 + 0.4 * p), weight: .heavy, design: .rounded))
                    .foregroundColor(white.opacity(sin(p * .pi) * 0.8))
                context.draw(letter, at: at)
            }
        }
    }

    private static func drawEye(_ eye: EyePose, at c: CGPoint, width w: CGFloat, height h: CGFloat, white: Color, ink: Color, in context: inout GraphicsContext) {
        let stroke = StrokeStyle(lineWidth: max(1.4, w * 0.26), lineCap: .round, lineJoin: .round)
        switch eye.shape {
        case .happy:
            var path = Path()
            path.move(to: CGPoint(x: c.x - w * 0.5, y: c.y + h * 0.12))
            path.addQuadCurve(to: CGPoint(x: c.x + w * 0.5, y: c.y + h * 0.12), control: CGPoint(x: c.x, y: c.y - h * 0.42))
            context.stroke(path, with: .color(white), style: stroke)
        case .cross:
            let r = w * 0.42
            var path = Path()
            path.move(to: CGPoint(x: c.x - r, y: c.y - r))
            path.addLine(to: CGPoint(x: c.x + r, y: c.y + r))
            path.move(to: CGPoint(x: c.x + r, y: c.y - r))
            path.addLine(to: CGPoint(x: c.x - r, y: c.y + r))
            context.stroke(path, with: .color(white), style: stroke)
        case .heart:
            let s = w * 1.2
            var path = Path()
            path.move(to: CGPoint(x: c.x, y: c.y + s * 0.45))
            path.addCurve(to: CGPoint(x: c.x - s * 0.5, y: c.y - s * 0.1), control1: CGPoint(x: c.x - s * 0.15, y: c.y + s * 0.3), control2: CGPoint(x: c.x - s * 0.5, y: c.y + s * 0.15))
            path.addCurve(to: CGPoint(x: c.x, y: c.y - s * 0.25), control1: CGPoint(x: c.x - s * 0.5, y: c.y - s * 0.45), control2: CGPoint(x: c.x - s * 0.05, y: c.y - s * 0.45))
            path.addCurve(to: CGPoint(x: c.x + s * 0.5, y: c.y - s * 0.1), control1: CGPoint(x: c.x + s * 0.05, y: c.y - s * 0.45), control2: CGPoint(x: c.x + s * 0.5, y: c.y - s * 0.45))
            path.addCurve(to: CGPoint(x: c.x, y: c.y + s * 0.45), control1: CGPoint(x: c.x + s * 0.5, y: c.y + s * 0.15), control2: CGPoint(x: c.x + s * 0.15, y: c.y + s * 0.3))
            context.fill(path, with: .color(Color(red: 1, green: 0.36, blue: 0.5)))
        case .open:
            let o = max(0, min(1.4, eye.open))
            if o < 0.16 {
                var path = Path()
                path.move(to: CGPoint(x: c.x - w * 0.5, y: c.y))
                path.addQuadCurve(to: CGPoint(x: c.x + w * 0.5, y: c.y), control: CGPoint(x: c.x, y: c.y + h * 0.22))
                context.stroke(path, with: .color(white), style: stroke)
                return
            }
            let full = h * max(1, o)
            let ball = Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - full / 2, width: w, height: full))
            var eyeContext = context
            if o < 1 {
                let lidTop = c.y - full / 2 + full * (1 - o)
                eyeContext.clip(to: Path(CGRect(x: c.x - w, y: lidTop, width: w * 2, height: full)))
            }
            eyeContext.fill(ball, with: .color(white))
            eyeContext.clip(to: ball)
            let r = w * 0.3 * eye.pupil
            let px = c.x + eye.look.x * max(0, w / 2 - r - w * 0.05)
            let py = c.y + eye.look.y * max(0, full / 2 - r - w * 0.05)
            eyeContext.fill(Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)), with: .color(ink))
        }
    }
}

struct FridayFace: View {
    let inputs: FaceInputs
    var palette: IslandPalette = .dark
    let reduceMotion: Bool
    @State private var brain = FaceBrain()

    var body: some View {
        GeometryReader { geo in
            let local = geo.frame(in: .global)
            TimelineView(.animation(minimumInterval: inputs.phase == .idle ? 1.0 / 30.0 : nil, paused: reduceMotion)) { timeline in
                let center = Self.screenPoint(local)
                Canvas { context, size in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let pose = brain.pose(at: t, inputs: inputs, center: center)
                    FaceRenderer.draw(pose, t: t, in: &context, size: size, palette: palette)
                }
            }
        }
    }

    @MainActor
    private static func screenPoint(_ local: CGRect) -> CGPoint? {
        let panel = IslandController.shared.panelFrame
        guard panel != .zero else { return nil }
        return CGPoint(x: panel.minX + local.midX, y: panel.maxY - local.midY)
    }
}
