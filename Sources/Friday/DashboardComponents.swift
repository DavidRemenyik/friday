import AppKit
import FridayUI
import SwiftUI

enum FridayStyle {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.18, green: 0.65, blue: 0.49, alpha: 1)
            : NSColor(srgbRed: 0.03, green: 0.50, blue: 0.35, alpha: 1)
    })
    static let accentSoft = accent.opacity(0.14)
    static let cardFill = Color(nsColor: .controlBackgroundColor)
    static let editorFill = Color(nsColor: .textBackgroundColor)
    static let subtleFill = Color.primary.opacity(0.05)
    static let border = Color.primary.opacity(0.10)
    static let statusOK = Color(red: 0.18, green: 0.72, blue: 0.36)
    static let statusWarn = Color(red: 0.95, green: 0.58, blue: 0.12)
    static let statusError = Color(red: 0.90, green: 0.26, blue: 0.26)
    static let statusMuted = Color.secondary.opacity(0.55)

    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 14
    }
}

struct StatusDot: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(color.opacity(0.28), lineWidth: 2).padding(-2))
    }
}

struct DashboardScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FridayStyle.Space.lg) {
                content
            }
            .padding(.horizontal, FridayStyle.Space.xl)
            .padding(.vertical, FridayStyle.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
    }
}

struct DashboardSection<Header: View, Content: View>: View {
    let collapseKey: String?
    let header: Header
    let content: Content
    @State private var collapsed: Bool

    init(collapseKey: String? = nil, @ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.collapseKey = collapseKey
        self.header = header()
        self.content = content()
        _collapsed = State(initialValue: collapseKey.map { UserDefaults.standard.bool(forKey: $0) } ?? false)
    }

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var effectiveStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(effectiveStyle, reduceTransparency: reduceTransparency)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FridayStyle.Radius.lg, style: .continuous)
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            HStack(spacing: FridayStyle.Space.sm) {
                if let collapseKey {
                    Button {
                        collapsed.toggle()
                        UserDefaults.standard.set(collapsed, forKey: collapseKey)
                    } label: {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                    }
                    .buttonStyle(.plain)
                }
                header
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, FridayStyle.Space.xs)

            if !collapsed {
                VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                    content
                }
                .padding(FridayStyle.Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if #available(macOS 26, *), isGlassActive {
                        let isDark = colorScheme == .dark
                        let c = min(1, max(0, glassClarity))
                        let cardTintAlpha: Double = {
                            switch effectiveStyle {
                            case .tinted:
                                return isDark ? (0.58 - c * 0.24) : (0.76 - c * 0.24)
                            case .clear:
                                return isDark ? (0.42 - c * 0.14) : (0.62 - c * 0.18)
                            case .solid:
                                return 1.0
                            }
                        }()
                        let baseTint = isDark
                            ? Color(red: 0.08, green: 0.08, blue: 0.10)
                            : Color(red: 0.98, green: 0.98, blue: 1.0)
                        ZStack {
                            Color.clear
                                .glassEffect(.clear.tint(baseTint.opacity(cardTintAlpha)), in: shape)
                            shape.fill(baseTint.opacity(cardTintAlpha * 0.72))
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDark ? 0.28 : 0.78),
                                        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.10)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.85
                            )
                        }
                    } else {
                        shape
                            .fill(FridayStyle.cardFill)
                            .overlay(shape.strokeBorder(FridayStyle.border, lineWidth: 1))
                    }
                }
            }
        }
    }
}

extension DashboardSection where Header == Text {
    init(_ title: String, collapseKey: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(collapseKey: collapseKey, header: { Text(title) }, content: content)
    }
}

extension DashboardSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(header: { EmptyView() }, content: content)
    }
}

struct DashboardDivider: View {
    var body: some View {
        Rectangle()
            .fill(FridayStyle.border)
            .frame(height: 1)
    }
}

struct DashboardTileBackground: View {
    let selected: Bool

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(
            GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency),
            reduceTransparency: reduceTransparency
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
        let fill: Color = {
            if selected {
                return FridayStyle.accent.opacity(isGlassActive ? 0.22 : 0.14)
            }
            if isGlassActive {
                return colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.42)
            }
            return FridayStyle.subtleFill
        }()
        let stroke: Color = {
            if selected {
                return FridayStyle.accent.opacity(0.55)
            }
            if isGlassActive {
                return colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
            }
            return .clear
        }()
        shape
            .fill(fill)
            .overlay(shape.strokeBorder(stroke, lineWidth: selected ? 1.1 : 0.75))
    }
}

struct KeyCap: View {
    let label: String
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(
            GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency),
            reduceTransparency: reduceTransparency
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
        let base = Text(label)
            .font(.system(.caption, design: .rounded, weight: .semibold))
            .padding(.horizontal, FridayStyle.Space.sm)
            .padding(.vertical, 3)

        if #available(macOS 26, *), isGlassActive {
            base.glassEffect(.regular, in: shape)
        } else {
            base
                .background(shape.fill(FridayStyle.cardFill))
                .overlay(shape.strokeBorder(FridayStyle.border, lineWidth: 1))
        }
    }
}
