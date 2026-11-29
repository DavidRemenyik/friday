import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

public enum ChatTheme {
    public enum Space {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
    }

    public enum Radius {
        public static let chip: CGFloat = 10
        public static let card: CGFloat = 16
        public static let bubble: CGFloat = 20
        public static let composer: CGFloat = 26
    }

    public static let brandMint = Color(red: 173 / 255, green: 250 / 255, blue: 167 / 255)
    public static let lightMint = Color(red: 11 / 255, green: 110 / 255, blue: 58 / 255)

    private static func dynamic(dark: (CGFloat, CGFloat, CGFloat, CGFloat), light: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
        #if canImport(UIKit)
        Color(UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #endif
    }

    public static var background: Color {
        dynamic(dark: (0.027, 0.039, 0.035, 1), light: (0.957, 0.978, 0.961, 1))
    }

    public static var canvasElevated: Color {
        dynamic(dark: (0.047, 0.067, 0.059, 1), light: (0.922, 0.957, 0.931, 1))
    }

    public static var surface: Color {
        dynamic(dark: (0.067, 0.094, 0.082, 1), light: (0.985, 0.996, 0.988, 1))
    }

    public static var surfaceSubtle: Color {
        dynamic(dark: (0.075, 0.110, 0.094, 0.88), light: (0.902, 0.949, 0.916, 0.92))
    }

    public static var userBubble: Color {
        dynamic(dark: (0.082, 0.137, 0.110, 0.94), light: (0.855, 0.933, 0.880, 0.96))
    }

    public static var mint: Color {
        dynamic(dark: (173 / 255, 250 / 255, 167 / 255, 1), light: (11 / 255, 110 / 255, 58 / 255, 1))
    }

    public static var mintSoft: Color {
        dynamic(dark: (173 / 255, 250 / 255, 167 / 255, 0.13), light: (11 / 255, 110 / 255, 58 / 255, 0.11))
    }

    public static var onMint: Color {
        dynamic(dark: (0.024, 0.067, 0.039, 1), light: (1, 1, 1, 1))
    }

    public static var hairline: Color {
        dynamic(dark: (173 / 255, 250 / 255, 167 / 255, 0.18), light: (11 / 255, 110 / 255, 58 / 255, 0.20))
    }

    public static var hairlineStrong: Color {
        dynamic(dark: (173 / 255, 250 / 255, 167 / 255, 0.36), light: (11 / 255, 110 / 255, 58 / 255, 0.38))
    }

    public static var inkPrimary: Color {
        dynamic(dark: (0.949, 0.973, 0.953, 1), light: (0.047, 0.090, 0.063, 1))
    }

    public static var inkSecondary: Color {
        dynamic(dark: (0.678, 0.765, 0.710, 1), light: (0.200, 0.302, 0.243, 1))
    }

    public static var inkMuted: Color {
        dynamic(dark: (0.525, 0.616, 0.561, 1), light: (0.294, 0.400, 0.337, 1))
    }

    public static var danger: Color {
        dynamic(dark: (1.0, 0.604, 0.541, 1), light: (0.765, 0.157, 0.157, 1))
    }

    public static var eyeHousing: Color {
        dynamic(dark: (0.039, 0.063, 0.051, 0.95), light: (0.051, 0.094, 0.071, 0.96))
    }

    public static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.027, green: 0.039, blue: 0.035)
            : Color(red: 0.957, green: 0.978, blue: 0.961)
    }

    public static func mint(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? brandMint : lightMint
    }

    public static func onMint(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.024, green: 0.067, blue: 0.039) : .white
    }

    public static func hairline(_ scheme: ColorScheme) -> Color {
        mint(scheme).opacity(scheme == .dark ? 0.18 : 0.20)
    }

    public static func doto(size: CGFloat, weight: Double = 700) -> Font {
        DotoFont.font(size: size, weight: weight)
    }
}

private enum DotoFont {
    private static let wghtTag: UInt32 = 0x77676874
    private static let rondTag: UInt32 = 0x524F4E44

    private static let baseDescriptor: CTFontDescriptor? = {
        let url = Bundle.module.url(forResource: "Doto", withExtension: "ttf", subdirectory: "Fonts")
            ?? Bundle.module.url(forResource: "Doto", withExtension: "ttf")
        guard let url else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first else { return nil }
        return first
    }()

    static func font(size: CGFloat, weight: Double) -> Font {
        guard let base = baseDescriptor else {
            return .system(size: size, weight: .bold, design: .monospaced)
        }
        let clamped = min(900, max(100, weight))
        let variations: [NSNumber: NSNumber] = [
            NSNumber(value: wghtTag): NSNumber(value: clamped),
            NSNumber(value: rondTag): NSNumber(value: 0.0),
        ]
        let attrs: [CFString: Any] = [kCTFontVariationAttribute: variations]
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(base, attrs as CFDictionary)
        let ctFont = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        return Font(ctFont)
    }
}

public struct FridayGlassBackground<S: InsettableShape>: View {
    let shape: S
    let interactive: Bool
    let prominent: Bool
    let borderColor: Color?
    let borderWidth: CGFloat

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
        let baseTint = isDark
            ? Color(red: 0.055, green: 0.086, blue: 0.071)
            : Color(red: 0.965, green: 0.992, blue: 0.973)
        let stroke = borderColor ?? ChatTheme.hairline(colorScheme)

        ZStack {
            if #available(iOS 26, macOS 26, *), !reduceTransparency {
                let glass: Glass = {
                    var g: Glass = .regular.tint(baseTint.opacity(isDark ? (prominent ? 0.56 : 0.42) : (prominent ? 0.62 : 0.48)))
                    if interactive { g = g.interactive() }
                    return g
                }()
                Color.clear.glassEffect(glass, in: shape)
                shape.fill(baseTint.opacity(isDark ? (prominent ? 0.34 : 0.24) : (prominent ? 0.28 : 0.18)))
            } else if !reduceTransparency {
                shape.fill(.ultraThinMaterial)
                shape.fill(baseTint.opacity(isDark ? (prominent ? 0.72 : 0.58) : (prominent ? 0.74 : 0.60)))
            } else {
                shape.fill(isDark ? Color(red: 0.075, green: 0.106, blue: 0.090) : Color(red: 0.953, green: 0.980, blue: 0.961))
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
        let eyeTint = isError ? ChatTheme.danger : ChatTheme.brandMint
        let rim = isError
            ? ChatTheme.danger.opacity(0.65)
            : (glow ? ChatTheme.brandMint.opacity(0.65) : ChatTheme.hairlineStrong)

        FridayFace(
            inputs: inputs,
            isLight: false,
            reduceMotion: reduceMotion,
            animated: animated,
            gaze: gaze,
            avatarOverride: .classic,
            tintOverride: eyeTint,
            inkOverride: Color(red: 0.03, green: 0.06, blue: 0.045),
            moodOverride: inputs.phase == .searching ? .sassy : nil
        )
        .frame(width: width - 2, height: height - 2)
        .frame(width: width, height: height)
        .background(ChatTheme.eyeHousing, in: Capsule())
        .overlay(Capsule().strokeBorder(rim, lineWidth: glow ? 1.1 : 0.85))
        .shadow(
            color: (isError ? ChatTheme.danger : ChatTheme.mint(colorScheme)).opacity(glow ? (colorScheme == .dark ? 0.36 : 0.22) : 0),
            radius: glow ? 8 : 0
        )
    }
}

public struct FridayLivingBackdrop: View {
    public var active: Bool
    public var pulse: Int
    public var subtle: Bool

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
        let base = ChatTheme.canvas(colorScheme)
        let accent = isDark ? ChatTheme.brandMint : ChatTheme.lightMint
        let intensity = subtle ? 0.65 : 1.0
        let pulseElapsed = t > 0 ? t - pulseTime : 10
        let pulseProgress = (pulseElapsed >= 0 && pulseElapsed < 0.95) ? pulseElapsed / 0.95 : -1

        return Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))

            let w = size.width
            let h = size.height
            let minDim = min(w, h)

            let orb1 = CGPoint(
                x: w * (0.50 + 0.16 * sin(t * 0.27)),
                y: h * (0.28 + 0.08 * cos(t * 0.21))
            )
            let orb2 = CGPoint(
                x: w * (0.24 + 0.18 * cos(t * 0.19)),
                y: h * (0.68 + 0.09 * sin(t * 0.23))
            )
            let orb3 = CGPoint(
                x: w * (0.78 + 0.12 * sin(t * 0.17 + 1.4)),
                y: h * (0.52 + 0.10 * cos(t * 0.25))
            )

            let r1 = minDim * 0.85
            let g1 = Gradient(colors: [
                accent.opacity((isDark ? 0.15 : 0.11) * intensity),
                accent.opacity((isDark ? 0.04 : 0.03) * intensity),
                .clear,
            ])
            context.fill(
                Path(ellipseIn: CGRect(x: orb1.x - r1, y: orb1.y - r1, width: r1 * 2, height: r1 * 2)),
                with: .radialGradient(g1, center: orb1, startRadius: 0, endRadius: r1)
            )

            let r2 = minDim * 0.72
            let deepMint = isDark
                ? Color(red: 0.16, green: 0.68, blue: 0.44)
                : Color(red: 0.24, green: 0.74, blue: 0.45)
            let g2 = Gradient(colors: [
                deepMint.opacity((isDark ? 0.12 : 0.10) * intensity),
                .clear,
            ])
            context.fill(
                Path(ellipseIn: CGRect(x: orb2.x - r2, y: orb2.y - r2, width: r2 * 2, height: r2 * 2)),
                with: .radialGradient(g2, center: orb2, startRadius: 0, endRadius: r2)
            )

            let r3 = minDim * 0.58
            let g3 = Gradient(colors: [
                accent.opacity((isDark ? 0.08 : 0.07) * intensity),
                .clear,
            ])
            context.fill(
                Path(ellipseIn: CGRect(x: orb3.x - r3, y: orb3.y - r3, width: r3 * 2, height: r3 * 2)),
                with: .radialGradient(g3, center: orb3, startRadius: 0, endRadius: r3)
            )

            let step: CGFloat = 18
            let cols = Int(ceil(w / step))
            let rows = Int(ceil(h / step))
            let pulseOrigin = CGPoint(x: w * 0.5, y: h * 0.82)
            let maxDist = hypot(w, h)
            let pulseRadius = pulseProgress >= 0 ? CGFloat(pulseProgress) * maxDist * 0.9 : -1
            let pulseFade = pulseProgress >= 0 ? (1 - pulseProgress) : 0

            for row in 0...rows {
                let y = CGFloat(row) * step + 6
                for col in 0...cols {
                    let x = CGFloat(col) * step + 6
                    let wave = 0.5 + 0.5 * sin(Double(col) * 0.38 + Double(row) * 0.26 - t * 0.9)
                    let dx = (x - w * 0.5) / max(w * 0.5, 1)
                    let dy = (y - h * 0.36) / max(h * 0.55, 1)
                    let vignette = max(0, 1 - (dx * dx * 0.55 + dy * dy * 0.65))
                    var alpha = (isDark ? 0.035 : 0.045) * intensity + wave * (isDark ? 0.07 : 0.065) * vignette * intensity
                    var dotSize: CGFloat = 1.6

                    if pulseRadius > 0 {
                        let dist = hypot(x - pulseOrigin.x, y - pulseOrigin.y)
                        let band = abs(dist - pulseRadius)
                        if band < 72 {
                            let boost = (1 - Double(band / 72)) * pulseFade
                            alpha += boost * (isDark ? 0.42 : 0.32)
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

public enum ChatHaptics {
    #if os(iOS)
    private static var lastStreamTick = Date.distantPast
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let select = UISelectionFeedbackGenerator()

    public static var enabled: Bool {
        UserDefaults.standard.object(forKey: "hapticsEnabled") as? Bool ?? true
    }

    @MainActor
    public static func send() {
        guard enabled else { return }
        light.impactOccurred(intensity: 0.7)
    }

    @MainActor
    public static func tap() {
        guard enabled else { return }
        select.selectionChanged()
    }

    @MainActor
    public static func streamTick() {
        guard enabled else { return }
        let now = Date()
        guard now.timeIntervalSince(lastStreamTick) >= 0.14 else { return }
        lastStreamTick = now
        soft.impactOccurred(intensity: 0.35)
    }
    #else
    public static var enabled: Bool { false }
    @MainActor public static func send() {}
    @MainActor public static func tap() {}
    @MainActor public static func streamTick() {}
    #endif
}

public func copyToClipboard(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #else
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

func decodeChatImage(_ base64: String) -> Image? {
    guard let data = Data(base64Encoded: base64) else { return nil }
    #if canImport(UIKit)
    return UIImage(data: data).map(Image.init(uiImage:))
    #else
    return NSImage(data: data).map(Image.init(nsImage:))
    #endif
}

#if canImport(UIKit)
func decodeUIImage(_ base64: String) -> UIImage? {
    Data(base64Encoded: base64).flatMap(UIImage.init(data:))
}
#endif

func formatFileSize(_ bytes: Int) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter.string(fromByteCount: Int64(bytes))
}
