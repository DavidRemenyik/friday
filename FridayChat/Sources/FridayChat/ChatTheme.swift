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

    private static func dynamic(_ provider: @escaping @Sendable (Bool) -> (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
        #if canImport(UIKit)
        Color(UIColor { traits in
            let c = provider(traits.userInterfaceStyle == .dark)
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = provider(isDark)
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #endif
    }

    private static func dynamic(dark: (CGFloat, CGFloat, CGFloat, CGFloat), light: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
        dynamic { isDark in isDark ? dark : light }
    }

    private static func dynamic(_ provider: @escaping @Sendable (Bool, EyeColor) -> (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
        dynamic { isDark in provider(isDark, EyeColor.current) }
    }

    private static func dynamicAccent(darkAlpha: CGFloat = 1, lightAlpha: CGFloat = 1) -> Color {
        dynamic { isDark, eye in
            let rgb = isDark ? eye.darkAccentRGB : eye.lightAccentRGB
            return (CGFloat(rgb.red), CGFloat(rgb.green), CGFloat(rgb.blue), isDark ? darkAlpha : lightAlpha)
        }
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
    public static var mint: Color { dynamicAccent() }
    public static var mintSoft: Color { dynamicAccent(darkAlpha: 0.14, lightAlpha: 0.11) }

    public static var onMint: Color {
        dynamic(dark: (0.05, 0.06, 0.08, 1), light: (1, 1, 1, 1))
    }

    public static var hairline: Color { dynamicAccent(darkAlpha: 0.18, lightAlpha: 0.20) }
    public static var hairlineStrong: Color { dynamicAccent(darkAlpha: 0.36, lightAlpha: 0.38) }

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
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}
