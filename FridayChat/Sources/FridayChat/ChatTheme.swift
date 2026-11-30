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

    private static func blend(_ base: (Double, Double, Double), toward tint: (red: Double, green: Double, blue: Double), amount: Double, alpha: Double = 1) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        (
            CGFloat(base.0 + (tint.red - base.0) * amount),
            CGFloat(base.1 + (tint.green - base.1) * amount),
            CGFloat(base.2 + (tint.blue - base.2) * amount),
            CGFloat(alpha)
        )
    }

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

    private static func dynamic(_ provider: @escaping @Sendable (Bool, EyeColor) -> (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
        #if canImport(UIKit)
        Color(UIColor { traits in
            let c = provider(traits.userInterfaceStyle == .dark, EyeColor.current)
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = provider(isDark, EyeColor.current)
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #endif
    }

    public static var background: Color {
        dynamic { isDark, eye in
            isDark
                ? blend((0.032, 0.034, 0.038), toward: eye.tintRGB, amount: 0.025)
                : blend((0.966, 0.970, 0.974), toward: eye.tintRGB, amount: 0.035)
        }
    }

    public static var canvasElevated: Color {
        dynamic { isDark, eye in
            isDark
                ? blend((0.052, 0.055, 0.060), toward: eye.tintRGB, amount: 0.035)
                : blend((0.934, 0.940, 0.946), toward: eye.tintRGB, amount: 0.045)
        }
    }

    public static var surface: Color {
        dynamic { isDark, eye in
            isDark
                ? blend((0.072, 0.076, 0.082), toward: eye.tintRGB, amount: 0.045)
                : blend((0.988, 0.990, 0.992), toward: eye.tintRGB, amount: 0.020)
        }
    }

    public static var surfaceSubtle: Color {
        dynamic { isDark, eye in
            isDark
                ? blend((0.082, 0.088, 0.094), toward: eye.tintRGB, amount: 0.055, alpha: 0.88)
                : blend((0.916, 0.922, 0.930), toward: eye.tintRGB, amount: 0.055, alpha: 0.92)
        }
    }

    public static var userBubble: Color {
        dynamic { isDark, eye in
            isDark
                ? blend((0.094, 0.100, 0.110), toward: eye.tintRGB, amount: 0.11, alpha: 0.94)
                : blend((0.888, 0.896, 0.906), toward: eye.tintRGB, amount: 0.12, alpha: 0.96)
        }
    }

    public static var accent: Color { mint }

    public static var mint: Color {
        dynamic { isDark, eye in
            let rgb = isDark ? eye.darkAccentRGB : eye.lightAccentRGB
            return (CGFloat(rgb.red), CGFloat(rgb.green), CGFloat(rgb.blue), 1)
        }
    }

    public static var mintSoft: Color {
        dynamic { isDark, eye in
            let rgb = isDark ? eye.darkAccentRGB : eye.lightAccentRGB
            return (CGFloat(rgb.red), CGFloat(rgb.green), CGFloat(rgb.blue), isDark ? 0.14 : 0.11)
        }
    }

    public static var onMint: Color {
        dynamic(dark: (0.05, 0.06, 0.08, 1), light: (1, 1, 1, 1))
    }

    public static var hairline: Color {
        dynamic { isDark, eye in
            let rgb = isDark ? eye.darkAccentRGB : eye.lightAccentRGB
            return (CGFloat(rgb.red), CGFloat(rgb.green), CGFloat(rgb.blue), isDark ? 0.18 : 0.20)
        }
    }

    public static var hairlineStrong: Color {
        dynamic { isDark, eye in
            let rgb = isDark ? eye.darkAccentRGB : eye.lightAccentRGB
            return (CGFloat(rgb.red), CGFloat(rgb.green), CGFloat(rgb.blue), isDark ? 0.36 : 0.38)
        }
    }

    public static var inkPrimary: Color {
        dynamic(dark: (0.955, 0.962, 0.968, 1), light: (0.060, 0.070, 0.080, 1))
    }

    public static var inkSecondary: Color {
        dynamic(dark: (0.700, 0.725, 0.745, 1), light: (0.240, 0.265, 0.285, 1))
    }

    public static var inkMuted: Color {
        dynamic(dark: (0.545, 0.575, 0.600, 1), light: (0.350, 0.380, 0.405, 1))
    }

    public static var danger: Color {
        dynamic(dark: (1.0, 0.604, 0.541, 1), light: (0.765, 0.157, 0.157, 1))
    }

    public static var eyeHousing: Color {
        dynamic { isDark, eye in
            isDark
                ? blend((0.044, 0.048, 0.054), toward: eye.tintRGB, amount: 0.04, alpha: 0.96)
                : blend((0.060, 0.066, 0.074), toward: eye.tintRGB, amount: 0.05, alpha: 0.96)
        }
    }

    public static func canvas(_ scheme: ColorScheme, color: EyeColor = .current) -> Color {
        let c = scheme == .dark
            ? blend((0.032, 0.034, 0.038), toward: color.tintRGB, amount: 0.025)
            : blend((0.966, 0.970, 0.974), toward: color.tintRGB, amount: 0.035)
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    public static func mint(_ scheme: ColorScheme, color: EyeColor = .current) -> Color {
        color.accent(for: scheme)
    }

    public static func onMint(_ scheme: ColorScheme, color: EyeColor = .current) -> Color {
        color.onAccent(for: scheme)
    }

    public static func hairline(_ scheme: ColorScheme, color: EyeColor = .current) -> Color {
        mint(scheme, color: color).opacity(scheme == .dark ? 0.18 : 0.20)
    }

    public static func glassTint(_ scheme: ColorScheme, color: EyeColor = .current) -> Color {
        let c = scheme == .dark
            ? blend((0.060, 0.064, 0.070), toward: color.tintRGB, amount: 0.055)
            : blend((0.972, 0.976, 0.980), toward: color.tintRGB, amount: 0.045)
        return Color(red: c.0, green: c.1, blue: c.2)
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
                shape.fill(ChatTheme.glassTint(colorScheme, color: eyeColor))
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
            let g2 = Gradient(colors: [
                deepAccent.opacity((isDark ? 0.12 : 0.10) * intensity),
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
