import FridayChat
import SwiftUI

public struct FridayGelButtonStyle: ButtonStyle {
    public let fill: Color
    public let foreground: Color
    public let compact: Bool

    public init(fill: Color = .white, foreground: Color = .black, compact: Bool = false) {
        self.fill = fill
        self.foreground = foreground
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 7 : 9)
            .background(
                Capsule()
                    .fill(fill)
                    .overlay(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), Color.clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    )
            )
            .shadow(color: fill.opacity(0.28), radius: configuration.isPressed ? 2 : 8, y: configuration.isPressed ? 1 : 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(duration: 0.18, bounce: 0.2), value: configuration.isPressed)
    }
}

public struct FridaySecondaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 16)
            .padding(.vertical, 8.5)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 999, style: .circular)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct FridayTutorialKeyCap: View {
    public let symbol: String
    public let name: String
    public let isPressed: Bool
    public let accent: Color

    public init(symbol: String, name: String, isPressed: Bool, accent: Color) {
        self.symbol = symbol
        self.name = name
        self.isPressed = isPressed
        self.accent = accent
    }

    public var body: some View {
        HStack(spacing: 4) {
            Text(symbol)
                .font(.system(size: 12.5, weight: .semibold))
            Text(name)
                .font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(isPressed ? Color.white : Color.white.opacity(0.88))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isPressed ? accent : Color.white.opacity(0.08))
                .shadow(color: isPressed ? accent.opacity(0.45) : Color.black.opacity(0.35), radius: isPressed ? 6 : 2, y: isPressed ? 0 : 1.5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isPressed ? accent : Color.white.opacity(0.18), lineWidth: 0.8)
        )
        .scaleEffect(isPressed ? 0.94 : 1.0)
        .animation(.spring(duration: 0.16, bounce: 0.25), value: isPressed)
        .accessibilityLabel("\(name) key\(isPressed ? ", pressed" : "")")
    }
}

public struct FridayMicLevelMeter: View {
    public let levels: [Float]
    public let accent: Color

    public init(levels: [Float], accent: Color) {
        self.levels = levels
        self.accent = accent
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(Array(levels.enumerated()), id: \.offset) { idx, level in
                let clamped = CGFloat(min(1, max(0.08, level)))
                let active = level > 0.18
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(active ? accent : Color.white.opacity(0.16))
                    .frame(width: 5, height: 8 + clamped * 34)
                    .shadow(color: active ? accent.opacity(0.45) : .clear, radius: active ? 4 : 0)
                    .animation(.easeOut(duration: 0.08), value: level)
                    .id(idx)
            }
        }
        .frame(height: 46)
        .accessibilityLabel("Microphone level meter")
    }
}

public struct FridayPenUnderline: View {
    public let color: Color
    public init(color: Color) { self.color = color }

    public var body: some View {
        GeometryReader { geo in
            Path { p in
                let w = geo.size.width
                let y = geo.size.height * 0.6
                p.move(to: CGPoint(x: 0, y: y + 1))
                p.addCurve(
                    to: CGPoint(x: w, y: y - 1),
                    control1: CGPoint(x: w * 0.32, y: y - 3),
                    control2: CGPoint(x: w * 0.68, y: y + 3)
                )
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        .frame(height: 8)
    }
}

public struct FridaySpokenBubble: View {
    public let text: String
    public let accent: Color

    public init(text: String, accent: Color) {
        self.text = text
        self.accent = accent
    }

    public var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "quote.bubble.fill")
                .font(.system(size: 12))
                .foregroundStyle(accent)
            Text("“\(text)”")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.92))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.07))
                .overlay(RoundedRectangle(cornerRadius: 999, style: .circular).strokeBorder(accent.opacity(0.38), lineWidth: 1))
        )
    }
}

public struct FridayDarkPanelSurface<Content: View>: View {
    public let cornerRadius: CGFloat
    public let accentGlow: Color
    public let content: Content

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity

    public init(cornerRadius: CGFloat = 22, accentGlow: Color = EyeColor.current.color, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.accentGlow = accentGlow
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let style = GlassStyle(rawValue: glassStyleRaw) ?? GlassSettings.defaultStyle
        content
            .background(
                ZStack {
                    FridayGlassSurface(
                        shape: shape,
                        style: style,
                        clarity: glassClarity,
                        fallbackFill: FridayPaperPalette.panelFill,
                        fallbackBorder: FridayPaperPalette.panelBorder,
                        fallbackBorderWidth: 1,
                        accentGlow: accentGlow,
                        accentGlowStrength: 0.11,
                        showsSpecularBorder: true
                    )
                    shape
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.06), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                        .allowsHitTesting(false)
                }
            )
            .clipShape(shape)
            .shadow(color: Color.black.opacity(0.55), radius: 24, x: 0, y: 12)
    }
}
