import SwiftUI

public struct FridayGlassBackground<S: InsettableShape>: View {
    let shape: S
    let interactive: Bool
    let prominent: Bool
    let borderColor: Color?
    let borderWidth: CGFloat

    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        shape: S,
        interactive: Bool = false,
        prominent: Bool = false,
        borderColor: Color? = nil,
        borderWidth: CGFloat = 0.85
    ) {
        self.shape = shape
        self.interactive = interactive
        self.prominent = prominent
        self.borderColor = borderColor
        self.borderWidth = borderWidth
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        let eyeColor = EyeColor(rawValue: eyeColorRaw) ?? .white
        let baseTint = ChatTheme.glassTint(colorScheme, color: eyeColor)
        let stroke = borderColor ?? ChatTheme.hairline(colorScheme, color: eyeColor)

        ZStack {
            if #available(iOS 26, macOS 26, *), !reduceTransparency {
                let baseGlass: Glass = .regular.tint(baseTint.opacity(isDark ? (prominent ? 0.56 : 0.42) : (prominent ? 0.62 : 0.48)))
                let glass = interactive ? baseGlass.interactive() : baseGlass
                Color.clear.glassEffect(glass, in: shape)
                shape.fill(baseTint.opacity(isDark ? (prominent ? 0.34 : 0.24) : (prominent ? 0.28 : 0.18)))
            } else if !reduceTransparency {
                shape.fill(.ultraThinMaterial)
                shape.fill(baseTint.opacity(isDark ? (prominent ? 0.72 : 0.58) : (prominent ? 0.74 : 0.60)))
            } else {
                shape.fill(baseTint)
            }

            if borderWidth > 0 {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            isDark ? stroke.opacity(1.35) : Color.white.opacity(0.85),
                            stroke,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: borderWidth
                )
            }
        }
    }
}

public extension View {
    func fridayGlass<S: InsettableShape>(
        in shape: S,
        interactive: Bool = false,
        prominent: Bool = false,
        borderColor: Color? = nil,
        borderWidth: CGFloat = 0.85
    ) -> some View {
        background(
            FridayGlassBackground(
                shape: shape,
                interactive: interactive,
                prominent: prominent,
                borderColor: borderColor,
                borderWidth: borderWidth
            )
        )
    }
}

public struct FridayEyeBadge: View {
    public let inputs: FaceInputs
    public var width: CGFloat
    public var height: CGFloat
    public var animated: Bool
    public var glow: Bool
    public var gaze: ((CGRect) -> CGPoint)?

    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        inputs: FaceInputs,
        width: CGFloat = 34,
        height: CGFloat = 22,
        animated: Bool = true,
        glow: Bool = false,
        gaze: ((CGRect) -> CGPoint)? = nil
    ) {
        self.inputs = inputs
        self.width = width
        self.height = height
        self.animated = animated
        self.glow = glow
        self.gaze = gaze
    }

    public var body: some View {
        let isError = inputs.phase == .error
        let eyeColor = EyeColor(rawValue: eyeColorRaw) ?? .white
        let accent = ChatTheme.mint(colorScheme, color: eyeColor)
        let rim = isError
            ? ChatTheme.danger.opacity(0.65)
            : (glow ? eyeColor.darkAccent.opacity(0.65) : accent.opacity(colorScheme == .dark ? 0.36 : 0.38))

        FridayFace(
            inputs: inputs,
            isLight: false,
            reduceMotion: reduceMotion,
            animated: animated,
            gaze: gaze,
            tintOverride: isError ? ChatTheme.danger : nil,
            inkOverride: Color(red: 0.03, green: 0.04, blue: 0.05),
            moodOverride: inputs.phase == .searching ? .sassy : nil
        )
        .frame(width: width - 2, height: height - 2)
        .frame(width: width, height: height)
        .background(ChatTheme.eyeHousing, in: Capsule())
        .overlay(Capsule().strokeBorder(rim, lineWidth: glow ? 1.1 : 0.85))
        .shadow(
            color: (isError ? ChatTheme.danger : accent).opacity(glow ? (colorScheme == .dark ? 0.36 : 0.22) : 0),
            radius: glow ? 8 : 0
        )
    }
}

public struct FridayLivingBackdrop: View {
    public var active: Bool
    public var pulse: Int
    public var subtle: Bool

    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseTime: TimeInterval = -10

    public init(active: Bool = true, pulse: Int = 0, subtle: Bool = false) {
        self.active = active
        self.pulse = pulse
        self.subtle = subtle
    }

    public var body: some View {
        Group {
            if active && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: false)) { timeline in
                    draw(at: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                draw(at: 0)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: pulse) {
            pulseTime = Date.timeIntervalSinceReferenceDate
        }
    }

    private func draw(at t: TimeInterval) -> some View {
        let isDark = colorScheme == .dark
        let eyeColor = EyeColor(rawValue: eyeColorRaw) ?? .white
        let base = ChatTheme.canvas(colorScheme, color: eyeColor)
        let accent = ChatTheme.mint(colorScheme, color: eyeColor)
        let orbRGB = eyeColor.deepOrbRGB
        let deepAccent = Color(red: orbRGB.red, green: orbRGB.green, blue: orbRGB.blue)
        let intensity = subtle ? 0.65 : 1.0
        let pulseElapsed = t > 0 ? t - pulseTime : 10
        let pulseProgress = (pulseElapsed >= 0 && pulseElapsed < 0.95) ? pulseElapsed / 0.95 : -1

        return Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))

            let w = size.width
            let h = size.height
            let minDim = min(w, h)

            let orbs: [(CGPoint, CGFloat, [Color])] = [
                (
                    CGPoint(x: w * (0.50 + 0.16 * sin(t * 0.27)), y: h * (0.28 + 0.08 * cos(t * 0.21))),
                    minDim * 0.85,
                    [
                        accent.opacity((isDark ? 0.15 : 0.11) * intensity),
                        accent.opacity((isDark ? 0.04 : 0.03) * intensity),
                        .clear,
                    ]
                ),
                (
                    CGPoint(x: w * (0.24 + 0.18 * cos(t * 0.19)), y: h * (0.68 + 0.09 * sin(t * 0.23))),
                    minDim * 0.72,
                    [deepAccent.opacity((isDark ? 0.12 : 0.10) * intensity), .clear]
                ),
                (
                    CGPoint(x: w * (0.78 + 0.12 * sin(t * 0.17 + 1.4)), y: h * (0.52 + 0.10 * cos(t * 0.25))),
                    minDim * 0.58,
                    [accent.opacity((isDark ? 0.08 : 0.07) * intensity), .clear]
                ),
            ]
            for (center, radius, colors) in orbs {
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                context.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(Gradient(colors: colors), center: center, startRadius: 0, endRadius: radius)
                )
            }

            let step: CGFloat = 18
            let cols = Int(ceil(w / step))
            let rows = Int(ceil(h / step))
            let pulseOrigin = CGPoint(x: w * 0.5, y: h * 0.82)
            let maxDist = hypot(w, h)
            let pulseRadius = pulseProgress >= 0 ? CGFloat(pulseProgress) * maxDist * 0.9 : -1
            let pulseFade = pulseProgress >= 0 ? (1 - pulseProgress) : 0
            let halfW = w * 0.5
            let denomX = max(halfW, 1)
            let centerY = h * 0.36
            let denomY = max(h * 0.55, 1)
            let baseAlpha = (isDark ? 0.035 : 0.045) * intensity
            let waveAlpha = (isDark ? 0.07 : 0.065) * intensity
            let pulseBoostScale = isDark ? 0.42 : 0.32
            let timePhase = t * 0.9

            for row in 0...rows {
                let y = CGFloat(row) * step + 6
                let dy = (y - centerY) / denomY
                let dyTerm = dy * dy * 0.65
                let rowPhase = Double(row) * 0.26 - timePhase
                for col in 0...cols {
                    let x = CGFloat(col) * step + 6
                    let wave = 0.5 + 0.5 * sin(Double(col) * 0.38 + rowPhase)
                    let dx = (x - halfW) / denomX
                    let vignette = max(0, 1 - (dx * dx * 0.55 + dyTerm))
                    var alpha = baseAlpha + wave * waveAlpha * Double(vignette)
                    var dotSize: CGFloat = 1.6

                    if pulseRadius > 0 {
                        let dist = hypot(x - pulseOrigin.x, y - pulseOrigin.y)
                        let band = abs(dist - pulseRadius)
                        if band < 72 {
                            let boost = (1 - Double(band / 72)) * pulseFade
                            alpha += boost * pulseBoostScale
                            dotSize += CGFloat(boost * 1.4)
                        }
                    }

                    guard alpha > 0.015 else { continue }
                    let rect = CGRect(x: x - dotSize / 2, y: y - dotSize / 2, width: dotSize, height: dotSize)
                    context.fill(Path(rect), with: .color(accent.opacity(min(alpha, 0.75))))
                }
            }

            if pulseRadius > 0 {
                let ringRect = CGRect(x: pulseOrigin.x - pulseRadius, y: pulseOrigin.y - pulseRadius, width: pulseRadius * 2, height: pulseRadius * 2)
                context.stroke(
                    Path(ellipseIn: ringRect),
                    with: .color(accent.opacity(pulseFade * (isDark ? 0.24 : 0.18))),
                    lineWidth: 1.5
                )
            }
        }
    }
}
