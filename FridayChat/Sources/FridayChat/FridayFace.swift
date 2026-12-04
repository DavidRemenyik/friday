import SwiftUI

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
        GeometryReader { geo in
            let local = geo.frame(in: .global)
            if animated && !reduceMotion {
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
            } else {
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
