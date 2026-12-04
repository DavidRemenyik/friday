import AppKit
import CoreGraphics
import SwiftUI

public enum GlassStyle: String, CaseIterable, Identifiable, Sendable {
    case tinted
    case clear
    case solid

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .tinted: return "Tinted"
        case .clear: return "Clear"
        case .solid: return "Solid"
        }
    }

    public var summary: String {
        switch self {
        case .tinted: return "Clear glass with an adaptive tint controlled by the slider."
        case .clear: return "Pure Liquid Glass that lets content behind shine through."
        case .solid: return "Opaque surface with no transparency."
        }
    }
}

public enum GlassSettings {
    public static let styleKey = "friday.glass.style"
    public static let clarityKey = "friday.glass.clarity"
    public static let defaultStyle: GlassStyle = .tinted
    public static let defaultClarity: Double = 0.55

    public static var style: GlassStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: styleKey),
                  let value = GlassStyle(rawValue: raw) else {
                return defaultStyle
            }
            return value
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: styleKey)
        }
    }

    public static var clarity: Double {
        get {
            guard UserDefaults.standard.object(forKey: clarityKey) != nil else {
                return defaultClarity
            }
            return min(1, max(0, UserDefaults.standard.double(forKey: clarityKey)))
        }
        set {
            UserDefaults.standard.set(min(1, max(0, newValue)), forKey: clarityKey)
        }
    }

    public static func resolvedStyle(_ raw: String, reduceTransparency: Bool) -> GlassStyle {
        let style = GlassStyle(rawValue: raw) ?? defaultStyle
        return effectiveStyle(style, reduceTransparency: reduceTransparency)
    }

    public static func effectiveStyle(_ style: GlassStyle, reduceTransparency: Bool) -> GlassStyle {
        if reduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            return .solid
        }
        return style
    }

    public static func isGlassActive(_ style: GlassStyle, reduceTransparency: Bool) -> Bool {
        if #available(macOS 26, *) {
            return effectiveStyle(style, reduceTransparency: reduceTransparency) != .solid
        }
        return false
    }

    public static func tintOpacity(style: GlassStyle, clarity: Double) -> Double {
        let c = min(1, max(0, clarity))
        switch style {
        case .tinted:
            return 0.88 - c * 0.78
        case .clear:
            let amount = pow(1.0 - c, 1.5) * 0.30
            return amount < 0.025 ? 0 : amount
        case .solid:
            return 1.0
        }
    }

    public static func veilOpacity(style: GlassStyle, clarity: Double, isDark: Bool) -> Double {
        let c = min(1, max(0, clarity))
        switch style {
        case .tinted:
            let peak = isDark ? 0.72 : 0.78
            let floor = isDark ? 0.04 : 0.06
            return peak - c * (peak - floor)
        case .clear:
            let peak = isDark ? 0.24 : 0.28
            let amount = pow(1.0 - c, 1.7) * peak
            return amount < 0.02 ? 0 : amount
        case .solid:
            return 1.0
        }
    }
}

@MainActor
public final class GlassWindowHostView<Content: View>: NSView {
    private let hostingView: NSHostingView<Content>
    private var glassViewAny: NSView?
    private let veilView = NSView()
    private var defaultsObserver: NSObjectProtocol?
    private var axObserver: NSObjectProtocol?

    public init(rootView: Content, cornerRadius: CGFloat = 16) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.autoresizingMask = [.width, .height]

        veilView.wantsLayer = true
        veilView.autoresizingMask = [.width, .height]

        if #available(macOS 26, *) {
            let gv = NSGlassEffectView(frame: .zero)
            gv.style = .clear
            gv.cornerRadius = cornerRadius
            gv.autoresizingMask = [.width, .height]

            let container = NSView(frame: .zero)
            container.wantsLayer = true
            container.layer?.backgroundColor = NSColor.clear.cgColor
            container.autoresizingMask = [.width, .height]
            veilView.frame = container.bounds
            hostingView.frame = container.bounds
            container.addSubview(veilView)
            container.addSubview(hostingView)
            gv.contentView = container

            addSubview(gv)
            glassViewAny = gv
        } else {
            addSubview(veilView)
            addSubview(hostingView)
        }

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAppearance()
            }
        }
        axObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAppearance()
            }
        }
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        if let axObserver { NSWorkspace.shared.notificationCenter.removeObserver(axObserver) }
    }

    public override func layout() {
        super.layout()
        glassViewAny?.frame = bounds
        if let container = hostingView.superview {
            veilView.frame = container.bounds
            hostingView.frame = container.bounds
        }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshAppearance()
    }

    public func refreshAppearance() {
        let style = GlassSettings.effectiveStyle(GlassSettings.style, reduceTransparency: false)
        let clarity = GlassSettings.clarity
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        if #available(macOS 26, *), let gv = glassViewAny as? NSGlassEffectView {
            if style == .solid {
                gv.style = .regular
                gv.tintColor = nil
                veilView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            } else {
                gv.style = .clear
                let baseColor = isDark
                    ? NSColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1)
                    : NSColor(red: 0.97, green: 0.97, blue: 0.99, alpha: 1)
                let tintAlpha = GlassSettings.tintOpacity(style: style, clarity: clarity)
                gv.tintColor = tintAlpha > 0 ? baseColor.withAlphaComponent(tintAlpha) : nil
                let veilAlpha = GlassSettings.veilOpacity(style: style, clarity: clarity, isDark: isDark) * 0.72
                veilView.layer?.backgroundColor = veilAlpha > 0
                    ? baseColor.withAlphaComponent(veilAlpha).cgColor
                    : NSColor.clear.cgColor
            }
        } else {
            veilView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        window?.invalidateShadow()
    }
}

public struct FridayGlassSurface<S: InsettableShape>: View {
    private let shape: S
    private let style: GlassStyle
    private let clarity: Double
    private let fallbackFill: Color
    private let fallbackBorder: Color
    private let fallbackBorderWidth: CGFloat
    private let interactive: Bool
    private let accentGlow: Color
    private let accentGlowStrength: Double
    private let showsSpecularBorder: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        shape: S,
        style: GlassStyle,
        clarity: Double,
        fallbackFill: Color = Color.black,
        fallbackBorder: Color = Color.white.opacity(0.16),
        fallbackBorderWidth: CGFloat = 0.85,
        interactive: Bool = false,
        accentGlow: Color = .clear,
        accentGlowStrength: Double = 0.14,
        showsSpecularBorder: Bool = true
    ) {
        self.shape = shape
        self.style = style
        self.clarity = clarity
        self.fallbackFill = fallbackFill
        self.fallbackBorder = fallbackBorder
        self.fallbackBorderWidth = fallbackBorderWidth
        self.interactive = interactive
        self.accentGlow = accentGlow
        self.accentGlowStrength = accentGlowStrength
        self.showsSpecularBorder = showsSpecularBorder
    }

    public var body: some View {
        let effective = GlassSettings.effectiveStyle(style, reduceTransparency: reduceTransparency)
        if #available(macOS 26, *), effective != .solid {
            let isDark = colorScheme == .dark
            let baseTint = isDark
                ? Color(red: 0.07, green: 0.07, blue: 0.09)
                : Color(red: 0.97, green: 0.97, blue: 0.99)
            let glassTintAlpha = GlassSettings.tintOpacity(style: effective, clarity: clarity)
            let veilAlpha = GlassSettings.veilOpacity(style: effective, clarity: clarity, isDark: isDark)
            let baseGlass: Glass = {
                var g: Glass = .clear
                if glassTintAlpha > 0 {
                    g = g.tint(baseTint.opacity(glassTintAlpha))
                }
                if interactive {
                    g = g.interactive()
                }
                return g
            }()

            ZStack {
                Color.clear
                    .glassEffect(baseGlass, in: shape)

                if veilAlpha > 0 {
                    shape.fill(baseTint.opacity(veilAlpha))
                }

                accentGlowLayer

                if showsSpecularBorder {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.30 : 0.65),
                                accentGlow == .clear
                                    ? Color.white.opacity(isDark ? 0.10 : 0.24)
                                    : accentGlow.opacity(0.55)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                }
            }
        } else {
            ZStack {
                shape.fill(fallbackFill)
                accentGlowLayer
                if fallbackBorderWidth > 0 {
                    shape.strokeBorder(fallbackBorder, lineWidth: fallbackBorderWidth)
                }
            }
        }
    }

    @ViewBuilder
    private var accentGlowLayer: some View {
        if accentGlow != .clear {
            shape.fill(
                RadialGradient(
                    colors: [accentGlow.opacity(accentGlowStrength), Color.clear],
                    center: .center,
                    startRadius: 2,
                    endRadius: 160
                )
            )
        }
    }
}
