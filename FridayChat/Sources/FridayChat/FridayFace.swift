import SwiftUI

public enum FacePhase: String, CaseIterable, Sendable {
    case idle
    case connecting
    case listening
    case thinking
    case speaking
    case acting
    case error
    case searching
}

public struct FaceInputs: Equatable, Sendable {
    public var phase: FacePhase
    public var micClosed: Bool
    public var micLevel: Float
    public var outLevel: Float
    public var dragging: Bool
    public var travel: CGPoint?
    public var awake: Bool
    public var cheer: Bool
    public var startAwake: Bool
    public var speechBounce: Bool

    public init(
        phase: FacePhase,
        micClosed: Bool = false,
        micLevel: Float = 0,
        outLevel: Float = 0,
        dragging: Bool = false,
        travel: CGPoint? = nil,
        awake: Bool = false,
        cheer: Bool = false,
        startAwake: Bool = false,
        speechBounce: Bool = false
    ) {
        self.phase = phase
        self.micClosed = micClosed
        self.micLevel = micLevel
        self.outLevel = outLevel
        self.dragging = dragging
        self.travel = travel
        self.awake = awake
        self.cheer = cheer
        self.startAwake = startAwake
        self.speechBounce = speechBounce
    }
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
    var snore: Double = 0
}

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

public enum EyeAvatar: String, CaseIterable, Identifiable, Codable, Sendable {
    case classic, glow, sparkle, pixel, beads

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .classic: return "Classic"
        case .glow: return "Glow"
        case .sparkle: return "Sparkle"
        case .pixel: return "Pixel"
        case .beads: return "Beads"
        }
    }
}

public enum EyeColor: String, CaseIterable, Identifiable, Codable, Sendable {
    case white, mint, sky, lavender, pink, amber

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }

    public var rgb: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (1, 1, 1)
        case .mint: return (0.45, 0.95, 0.78)
        case .sky: return (0.45, 0.75, 1.0)
        case .lavender: return (0.74, 0.62, 1.0)
        case .pink: return (1.0, 0.55, 0.72)
        case .amber: return (1.0, 0.76, 0.32)
        }
    }

    public var darkAccentRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (0.95, 0.96, 0.98)
        case .mint: return (0.45, 0.95, 0.78)
        case .sky: return (0.45, 0.75, 1.0)
        case .lavender: return (0.74, 0.62, 1.0)
        case .pink: return (1.0, 0.55, 0.72)
        case .amber: return (1.0, 0.76, 0.32)
        }
    }

    public var lightAccentRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (0.12, 0.14, 0.16)
        case .mint: return (0.04, 0.45, 0.30)
        case .sky: return (0.06, 0.38, 0.72)
        case .lavender: return (0.40, 0.24, 0.78)
        case .pink: return (0.74, 0.14, 0.40)
        case .amber: return (0.62, 0.35, 0.02)
        }
    }

    public var tintRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (0.68, 0.71, 0.76)
        default: return rgb
        }
    }

    public var deepOrbRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (0.48, 0.52, 0.58)
        case .mint: return (0.16, 0.68, 0.44)
        case .sky: return (0.14, 0.46, 0.86)
        case .lavender: return (0.44, 0.28, 0.86)
        case .pink: return (0.82, 0.24, 0.50)
        case .amber: return (0.84, 0.46, 0.10)
        }
    }

    public var color: Color { Color(red: rgb.red, green: rgb.green, blue: rgb.blue) }
    public var darkAccent: Color { Color(red: darkAccentRGB.red, green: darkAccentRGB.green, blue: darkAccentRGB.blue) }
    public var lightAccent: Color { Color(red: lightAccentRGB.red, green: lightAccentRGB.green, blue: lightAccentRGB.blue) }

    public func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkAccent : lightAccent
    }

    public func onAccent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.05, green: 0.06, blue: 0.08) : .white
    }

    public var hex: String {
        String(format: "#%02X%02X%02X", Int((rgb.red * 255).rounded()), Int((rgb.green * 255).rounded()), Int((rgb.blue * 255).rounded()))
    }

    public static var current: EyeColor {
        EyeColor(rawValue: UserDefaults.standard.string(forKey: FaceSettings.colorKey) ?? "") ?? .white
    }
}

public struct FacePreferences: Codable, Equatable, Sendable {
    public var avatar: EyeAvatar
    public var color: EyeColor
    public var mood: FaceMood
    public var updated: Double

    public init(avatar: EyeAvatar, color: EyeColor, mood: FaceMood, updated: Double) {
        self.avatar = avatar
        self.color = color
        self.mood = mood
        self.updated = updated
    }
}

public enum FaceSettings {
    public static let avatarKey = "friday.face.avatar"
    public static let colorKey = "friday.face.color"
    public static let moodKey = "friday.face.mood"
    public static let updatedKey = "friday.face.updated"
    public static let hideDuringVideoKey = "friday.face.hideDuringVideo"

    public static var hidesDuringVideo: Bool {
        get { UserDefaults.standard.object(forKey: hideDuringVideoKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: hideDuringVideoKey) }
    }

    public static func current(defaults: UserDefaults = .standard) -> FacePreferences {
        FacePreferences(
            avatar: EyeAvatar(rawValue: defaults.string(forKey: avatarKey) ?? "") ?? .classic,
            color: EyeColor(rawValue: defaults.string(forKey: colorKey) ?? "") ?? .white,
            mood: FaceMood(rawValue: defaults.string(forKey: moodKey) ?? "") ?? .happy,
            updated: defaults.double(forKey: updatedKey)
        )
    }

    public static func save(_ preferences: FacePreferences, defaults: UserDefaults = .standard) {
        defaults.set(preferences.avatar.rawValue, forKey: avatarKey)
        defaults.set(preferences.color.rawValue, forKey: colorKey)
        defaults.set(preferences.mood.rawValue, forKey: moodKey)
        defaults.set(preferences.updated, forKey: updatedKey)
    }

    @discardableResult
    public static func recordLocalChange(
        avatar: EyeAvatar? = nil,
        color: EyeColor? = nil,
        mood: FaceMood? = nil,
        now: Double = Date().timeIntervalSince1970,
        defaults: UserDefaults = .standard
    ) -> FacePreferences {
        var next = current(defaults: defaults)
        if let avatar { next.avatar = avatar }
        if let color { next.color = color }
        if let mood { next.mood = mood }
        next.updated = max(now, next.updated + 0.001)
        save(next, defaults: defaults)
        return next
    }

    @discardableResult
    public static func applyRemote(_ remote: FacePreferences, defaults: UserDefaults = .standard) -> Bool {
        let local = current(defaults: defaults)
        guard remote.updated > local.updated else { return false }
        save(remote, defaults: defaults)
        return true
    }
}

enum FaceRenderer {
    static func draw(
        _ pose: FacePose,
        t: TimeInterval,
        in context: inout GraphicsContext,
        size: CGSize,
        isLight: Bool,
        avatar: EyeAvatar,
        color: EyeColor,
        mood: FaceMood,
        tintOverride: Color? = nil,
        inkOverride: Color? = nil
    ) {
        let darkInk = isLight && color == .white && tintOverride == nil
        let tint = tintOverride ?? (darkInk ? Color.black.opacity(0.86) : color.color)
        let ink = inkOverride ?? (darkInk ? Color.white : Color.black)
        let w = min(size.width * 0.28, size.height * 0.33)
        let h = w * 1.38
        let gap = w * 0.42
        let driftX = (pose.left.look.x + pose.right.look.x) * 0.5
        let driftY = (pose.left.look.y + pose.right.look.y) * 0.5
        let drift = avatar == .glow || avatar == .beads ? 0.42 : 0.22
        let cx = size.width / 2 + pose.offset.x + driftX * w * drift
        let cy = size.height / 2 + pose.offset.y + driftY * w * drift * 0.75

        for (index, eye) in [pose.left, pose.right].enumerated() {
            let ex = cx + (index == 0 ? -1 : 1) * (gap + w) / 2
            drawEye(eye, avatar: avatar, mood: mood, at: CGPoint(x: ex, y: cy), width: w, height: h * pose.stretch, tint: tint, ink: ink, in: &context)
        }

        if pose.snore > 0 {
            for k in 0..<2 {
                let p = (t * 0.4 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                let at = CGPoint(x: cx + gap / 2 + w * (0.7 + 0.5 * p), y: cy - h * (0.45 + 0.5 * p))
                let letter = Text("z")
                    .font(.system(size: w * (0.6 + 0.4 * p), weight: .heavy, design: .rounded))
                    .foregroundColor(tint.opacity(sin(p * .pi) * 0.8 * pose.snore))
                context.draw(letter, at: at)
            }
        }
    }

    private static func drawEye(_ eye: EyePose, avatar: EyeAvatar, mood: FaceMood, at c: CGPoint, width w: CGFloat, height h: CGFloat, tint: Color, ink: Color, in context: inout GraphicsContext) {
        let stroke = StrokeStyle(lineWidth: max(1.4, w * 0.26), lineCap: avatar == .pixel ? .square : .round, lineJoin: .round)
        switch eye.shape {
        case .happy:
            var path = Path()
            path.move(to: CGPoint(x: c.x - w * 0.5, y: c.y + h * 0.12))
            path.addQuadCurve(to: CGPoint(x: c.x + w * 0.5, y: c.y + h * 0.12), control: CGPoint(x: c.x, y: c.y - h * 0.42))
            context.stroke(path, with: .color(tint), style: stroke)
        case .cross:
            let r = w * 0.42
            var path = Path()
            path.move(to: CGPoint(x: c.x - r, y: c.y - r))
            path.addLine(to: CGPoint(x: c.x + r, y: c.y + r))
            path.move(to: CGPoint(x: c.x + r, y: c.y - r))
            path.addLine(to: CGPoint(x: c.x - r, y: c.y + r))
            context.stroke(path, with: .color(tint), style: stroke)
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
                context.stroke(path, with: .color(tint), style: stroke)
                return
            }
            var eyeContext = context
            switch avatar {
            case .classic:
                let full = h * max(1, o)
                let ball = Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - full / 2, width: w, height: full))
                lid(&eyeContext, center: c, width: w, full: full, open: o, mood: mood)
                eyeContext.fill(ball, with: .color(tint))
                eyeContext.clip(to: ball)
                let r = w * 0.3 * eye.pupil
                let p = pupilCenter(c, look: eye.look, width: w, full: full, radius: r)
                eyeContext.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(ink))
            case .glow:
                let gw = w * 0.92
                let full = max(gw * 0.45, h * o)
                let at = CGPoint(x: c.x + eye.look.x * w * 0.12, y: c.y + eye.look.y * w * 0.1)
                let ball = Path(roundedRect: CGRect(x: at.x - gw / 2, y: at.y - full / 2, width: gw, height: full), cornerRadius: gw / 2)
                var halo = context
                halo.addFilter(.blur(radius: w * 0.4))
                halo.fill(ball, with: .color(tint.opacity(0.8)))
                eyeContext.fill(ball, with: .color(tint))
            case .sparkle:
                let full = w * 1.2 * max(1, o)
                let ball = Path(ellipseIn: CGRect(x: c.x - w * 0.6, y: c.y - full / 2, width: w * 1.2, height: full))
                lid(&eyeContext, center: c, width: w * 1.2, full: full, open: o, mood: mood)
                eyeContext.fill(ball, with: .color(tint))
                eyeContext.clip(to: ball)
                let r = w * 0.3 * eye.pupil
                let p = pupilCenter(c, look: eye.look, width: w * 1.2, full: full, radius: r)
                eyeContext.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(ink))
                let shine = w * 0.14
                eyeContext.fill(Path(ellipseIn: CGRect(x: p.x - r * 0.95, y: p.y - r * 1.05, width: shine * 2, height: shine * 2)), with: .color(.white))
                eyeContext.fill(Path(ellipseIn: CGRect(x: p.x + r * 0.35, y: p.y + r * 0.3, width: shine, height: shine)), with: .color(.white.opacity(0.85)))
            case .pixel:
                let u = max(1, (w / 4).rounded())
                let full = (u * 5 * max(1, o)).rounded()
                let rect = CGRect(x: (c.x - u * 2).rounded(), y: (c.y - full / 2).rounded(), width: u * 4, height: full)
                lid(&eyeContext, center: c, width: u * 4, full: full, open: o, mood: mood, step: u)
                eyeContext.fill(Path(rect), with: .color(tint))
                let px = rect.minX + u + (eye.look.x * u).rounded()
                let py = rect.midY - u + (eye.look.y * u * 1.5).rounded()
                let size = eye.pupil < 0.8 ? u : u * 2
                eyeContext.clip(to: Path(rect))
                eyeContext.fill(Path(CGRect(x: px + (u * 2 - size) / 2, y: py + (u * 2 - size) / 2, width: size, height: size)), with: .color(ink))
            case .beads:
                let d = w * 0.82
                let at = CGPoint(x: c.x + eye.look.x * w * 0.14, y: c.y + eye.look.y * w * 0.12)
                let full = d * max(1, o)
                let ball = Path(ellipseIn: CGRect(x: at.x - d / 2, y: at.y - full / 2, width: d, height: full))
                lid(&eyeContext, center: at, width: d, full: full, open: o, mood: mood)
                eyeContext.fill(ball, with: .color(tint))
                let shine = d * 0.22
                eyeContext.fill(Path(ellipseIn: CGRect(x: at.x - d * 0.28, y: at.y - full * 0.3, width: shine, height: shine)), with: .color(.white.opacity(0.6)))
            }
        }
    }

    private static func lid(_ context: inout GraphicsContext, center c: CGPoint, width w: CGFloat, full: CGFloat, open o: Double, mood: FaceMood, step: CGFloat = 0) {
        guard o < 1 || mood.cheek > 0 else { return }
        let cut = full * max(1 - o, mood.cheek)
        var path = Path()
        switch mood {
        case .sassy:
            var top = c.y - full / 2 + cut
            if step > 0 { top = (top / step).rounded() * step }
            path.addRect(CGRect(x: c.x - w, y: top, width: w * 2, height: full))
        case .calm:
            let top = c.y - full / 2 + cut
            path.move(to: CGPoint(x: c.x - w, y: c.y + full))
            path.addLine(to: CGPoint(x: c.x - w, y: top + cut * 0.6))
            path.addQuadCurve(to: CGPoint(x: c.x + w, y: top + cut * 0.6), control: CGPoint(x: c.x, y: top - cut * 0.9))
            path.addLine(to: CGPoint(x: c.x + w, y: c.y + full))
            path.closeSubpath()
        case .happy, .playful:
            let bottom = c.y + full / 2 - cut
            path.move(to: CGPoint(x: c.x - w, y: c.y - full))
            path.addLine(to: CGPoint(x: c.x + w, y: c.y - full))
            path.addLine(to: CGPoint(x: c.x + w, y: bottom + cut * 0.7))
            path.addQuadCurve(to: CGPoint(x: c.x - w, y: bottom + cut * 0.7), control: CGPoint(x: c.x, y: bottom - cut * 1.1))
            path.closeSubpath()
        }
        context.clip(to: path)
    }

    private static func pupilCenter(_ c: CGPoint, look: CGPoint, width w: CGFloat, full: CGFloat, radius r: CGFloat) -> CGPoint {
        CGPoint(
            x: c.x + look.x * max(0, w / 2 - r - w * 0.05),
            y: c.y + look.y * max(0, full / 2 - r - w * 0.05)
        )
    }
}

public struct FridayFace: View {
    public let inputs: FaceInputs
    public var isLight: Bool
    public let reduceMotion: Bool
    public var animated: Bool
    public var gaze: ((CGRect) -> CGPoint)?
    public var avatarOverride: EyeAvatar?
    public var colorOverride: EyeColor?
    public var tintOverride: Color?
    public var inkOverride: Color?
    public var moodOverride: FaceMood?

    @AppStorage(FaceSettings.avatarKey) private var avatarRaw = EyeAvatar.classic.rawValue
    @AppStorage(FaceSettings.colorKey) private var colorRaw = EyeColor.white.rawValue
    @AppStorage(FaceSettings.moodKey) private var moodRaw = FaceMood.happy.rawValue
    @State private var brain = FaceBrain()

    public init(
        inputs: FaceInputs,
        isLight: Bool = false,
        reduceMotion: Bool = false,
        animated: Bool = true,
        gaze: ((CGRect) -> CGPoint)? = nil,
        avatarOverride: EyeAvatar? = nil,
        colorOverride: EyeColor? = nil,
        tintOverride: Color? = nil,
        inkOverride: Color? = nil,
        moodOverride: FaceMood? = nil
    ) {
        self.inputs = inputs
        self.isLight = isLight
        self.reduceMotion = reduceMotion
        self.animated = animated
        self.gaze = gaze
        self.avatarOverride = avatarOverride
        self.colorOverride = colorOverride
        self.tintOverride = tintOverride
        self.inkOverride = inkOverride
        self.moodOverride = moodOverride
    }

    public var body: some View {
        let avatar = avatarOverride ?? EyeAvatar(rawValue: avatarRaw) ?? .classic
        let color = colorOverride ?? EyeColor(rawValue: colorRaw) ?? .white
        let mood = moodOverride ?? FaceMood(rawValue: moodRaw) ?? .happy
        if animated && !reduceMotion {
            GeometryReader { geo in
                let local = geo.frame(in: .global)
                TimelineView(.animation(minimumInterval: (inputs.phase == .idle && !inputs.awake) ? 1.0 / 20.0 : nil, paused: false)) { timeline in
                    let cursor = gaze?(local) ?? .zero
                    Canvas { context, size in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        let pose = brain.pose(at: t, inputs: inputs, cursor: cursor, mood: mood)
                        FaceRenderer.draw(
                            pose, t: t, in: &context, size: size, isLight: isLight,
                            avatar: avatar, color: color, mood: mood,
                            tintOverride: tintOverride, inkOverride: inkOverride
                        )
                    }
                }
            }
        } else {
            GeometryReader { geo in
                let local = geo.frame(in: .global)
                let cursor = gaze?(local) ?? .zero
                Canvas { context, size in
                    let pose = FaceBrain.staticPose(inputs: inputs, cursor: cursor, mood: mood)
                    FaceRenderer.draw(
                        pose, t: 0, in: &context, size: size, isLight: isLight,
                        avatar: avatar, color: color, mood: mood,
                        tintOverride: tintOverride, inkOverride: inkOverride
                    )
                }
            }
        }
    }
}

public struct FridayFacePreview: View {
    private let avatar: EyeAvatar
    private let color: EyeColor
    private let mood: FaceMood?

    public init(avatar: EyeAvatar, color: EyeColor, mood: FaceMood? = nil) {
        self.avatar = avatar
        self.color = color
        self.mood = mood
    }

    public var body: some View {
        FridayFace(
            inputs: FaceInputs(phase: .acting, startAwake: true),
            reduceMotion: false,
            avatarOverride: avatar,
            colorOverride: color,
            moodOverride: mood
        )
    }
}
