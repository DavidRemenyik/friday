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
    private let cornerRadius: CGFloat
    private let hostingView: NSHostingView<Content>
    private var glassViewAny: NSView?
    private let veilView = NSView()
    private var defaultsObserver: NSObjectProtocol?
    private var axObserver: NSObjectProtocol?

    public init(rootView: Content, cornerRadius: CGFloat = 16) {
        self.cornerRadius = cornerRadius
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
                if fallbackBorderWidth > 0 {
                    shape.strokeBorder(fallbackBorder, lineWidth: fallbackBorderWidth)
                }
            }
        }
    }
}

struct IslandPalette {
    let isLight: Bool
    let surfaceRow: Color
    let surfaceRowHover: Color
    let surfaceRowDone: Color
    let surfaceBadge: Color
    let surfaceBadgeStroke: Color
    let surfaceButton: Color
    let surfaceButtonHover: Color
    let surfaceInput: Color
    let rimNeutral: Color
    let rimSubtle: Color
    let divider: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let primaryButtonText: Color
    let accentSystem: Color
    let accentSystemLight: Color
    let accentThinking: Color
    let accentVoice: Color
    let accentVoiceLight: Color
    let accentError: Color
    let accentErrorLight: Color
    let accentConnect: Color
    let accentNudge: Color
    let accentSuccess: Color
    let accentMuted: Color
    let spinnerTrack: Color
    let nudgeStroke: Color

    static let dark = IslandPalette(
        isLight: false,
        surfaceRow: IslandTheme.Colors.surfaceRow,
        surfaceRowHover: IslandTheme.Colors.surfaceRowHover,
        surfaceRowDone: IslandTheme.Colors.surfaceRowDone,
        surfaceBadge: IslandTheme.Colors.surfaceBadge,
        surfaceBadgeStroke: IslandTheme.Colors.surfaceBadgeStroke,
        surfaceButton: IslandTheme.Colors.surfaceButton,
        surfaceButtonHover: IslandTheme.Colors.surfaceButtonHover,
        surfaceInput: IslandTheme.Colors.surfaceInput,
        rimNeutral: IslandTheme.Colors.rimNeutral,
        rimSubtle: IslandTheme.Colors.rimSubtle,
        divider: IslandTheme.Colors.divider,
        textPrimary: IslandTheme.Colors.textPrimary,
        textSecondary: Color.white.opacity(0.76),
        textMuted: Color.white.opacity(0.62),
        primaryButtonText: Color.black,
        accentSystem: IslandTheme.Colors.accentSystem,
        accentSystemLight: IslandTheme.Colors.accentSystemLight,
        accentThinking: IslandTheme.Colors.accentThinking,
        accentVoice: IslandTheme.Colors.accentVoice,
        accentVoiceLight: IslandTheme.Colors.accentVoiceLight,
        accentError: IslandTheme.Colors.accentError,
        accentErrorLight: IslandTheme.Colors.accentErrorLight,
        accentConnect: IslandTheme.Colors.accentConnect,
        accentNudge: IslandTheme.Colors.accentNudge,
        accentSuccess: IslandTheme.Colors.accentSuccess,
        accentMuted: IslandTheme.Colors.accentMuted,
        spinnerTrack: Color.white.opacity(0.14),
        nudgeStroke: Color.black.opacity(0.85)
    )

    static let light = IslandPalette(
        isLight: true,
        surfaceRow: Color.black.opacity(0.06),
        surfaceRowHover: Color.black.opacity(0.12),
        surfaceRowDone: Color.black.opacity(0.03),
        surfaceBadge: Color.black.opacity(0.08),
        surfaceBadgeStroke: Color.black.opacity(0.14),
        surfaceButton: Color.black.opacity(0.09),
        surfaceButtonHover: Color.black.opacity(0.15),
        surfaceInput: Color.black.opacity(0.06),
        rimNeutral: Color.black.opacity(0.22),
        rimSubtle: Color.black.opacity(0.10),
        divider: Color.black.opacity(0.12),
        textPrimary: Color.black.opacity(0.92),
        textSecondary: Color.black.opacity(0.70),
        textMuted: Color.black.opacity(0.56),
        primaryButtonText: Color.white,
        accentSystem: Color(red: 0.0, green: 0.48, blue: 0.84),
        accentSystemLight: Color(red: 0.06, green: 0.56, blue: 0.90),
        accentThinking: Color(red: 0.32, green: 0.35, blue: 0.84),
        accentVoice: Color(red: 0.82, green: 0.48, blue: 0.0),
        accentVoiceLight: Color(red: 0.92, green: 0.60, blue: 0.06),
        accentError: Color(red: 0.82, green: 0.14, blue: 0.22),
        accentErrorLight: Color(red: 0.86, green: 0.18, blue: 0.26),
        accentConnect: Color(red: 0.14, green: 0.46, blue: 0.78),
        accentNudge: Color(red: 0.92, green: 0.42, blue: 0.05),
        accentSuccess: Color(red: 0.10, green: 0.58, blue: 0.28),
        accentMuted: Color.black.opacity(0.45),
        spinnerTrack: Color.black.opacity(0.14),
        nudgeStroke: Color.white.opacity(0.85)
    )

    static func resolve(colorScheme: ColorScheme, glassActive: Bool) -> IslandPalette {
        (glassActive && colorScheme == .light) ? .light : .dark
    }

    func accent(for phase: AgentPhase, micClosed: Bool = false) -> Color {
        switch phase {
        case .idle: return .clear
        case .connecting: return accentConnect
        case .listening: return micClosed ? accentMuted : accentSystem
        case .thinking: return accentThinking
        case .speaking: return accentVoice
        case .acting: return accentSystem
        case .error: return accentError
        }
    }
}

public enum DropEdge: String, CaseIterable, Codable, Sendable {
    case left, right, top, bottom, notch
}

public struct DropPlacement: Equatable, Codable, Sendable {
    public var edge: DropEdge
    public var fraction: CGFloat
    public var screenID: String

    public init(edge: DropEdge, fraction: CGFloat = 0.5, screenID: String = "") {
        self.edge = edge
        self.fraction = min(1, max(0, fraction))
        self.screenID = screenID
    }
}

struct ScreenMetrics: Equatable {
    let screenID: String
    let hasNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let notchCenterX: CGFloat

    static let fallback = ScreenMetrics(
        screenID: "",
        hasNotch: false,
        notchWidth: 0,
        notchHeight: 0,
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
        notchCenterX: 720
    )

    static func identifier(for screen: NSScreen) -> String {
        if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let displayID = CGDirectDisplayID(num.uint32Value)
            if let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
               let str = CFUUIDCreateString(nil, uuid) as String? {
                return str
            }
            return "display-\(displayID)"
        }
        return screen.localizedName
    }

    static func from(screen: NSScreen) -> ScreenMetrics {
        let safeTop = screen.safeAreaInsets.top
        let id = identifier(for: screen)
        if safeTop > 0 {
            let width: CGFloat
            let centerX: CGFloat
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                let gap = right.minX - left.maxX
                width = gap > 40 ? gap : 185
                centerX = (left.maxX + right.minX) * 0.5
            } else {
                width = 185
                centerX = screen.frame.midX
            }
            return ScreenMetrics(
                screenID: id,
                hasNotch: true,
                notchWidth: width,
                notchHeight: safeTop,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                notchCenterX: centerX
            )
        }
        return ScreenMetrics(
            screenID: id,
            hasNotch: false,
            notchWidth: 0,
            notchHeight: 0,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            notchCenterX: screen.frame.midX
        )
    }

    static func resolve(screenID: String?, screens: [NSScreen] = NSScreen.screens, main: NSScreen? = NSScreen.main) -> ScreenMetrics {
        if let targetID = screenID, !targetID.isEmpty,
           let matched = screens.first(where: { identifier(for: $0) == targetID }) {
            return from(screen: matched)
        }
        if let notchScreen = screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return from(screen: notchScreen)
        }
        if let target = main ?? screens.first {
            return from(screen: target)
        }
        return .fallback
    }

    static func screenContaining(point: CGPoint, screens: [NSScreen] = NSScreen.screens) -> ScreenMetrics {
        if let hit = screens.first(where: { $0.frame.contains(point) }) {
            return from(screen: hit)
        }
        var best: NSScreen?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for screen in screens {
            let f = screen.frame
            let cx = min(max(point.x, f.minX), f.maxX)
            let cy = min(max(point.y, f.minY), f.maxY)
            let d = hypot(point.x - cx, point.y - cy)
            if d < bestDist {
                bestDist = d
                best = screen
            }
        }
        return best.map(from(screen:)) ?? .fallback
    }

    static func defaultPlacement(screens: [NSScreen] = NSScreen.screens, main: NSScreen? = NSScreen.main) -> DropPlacement {
        if let notchScreen = screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return DropPlacement(edge: .notch, fraction: 0.5, screenID: identifier(for: notchScreen))
        }
        let target = main ?? screens.first
        let id = target.map(identifier(for:)) ?? ""
        return DropPlacement(edge: .top, fraction: 0.5, screenID: id)
    }
}

enum IslandTheme {
    enum Colors {
        static let surface = Color.black
        static let surfacePanel = Color(red: 0.06, green: 0.06, blue: 0.07)
        static let surfaceRow = Color.white.opacity(0.05)
        static let surfaceRowHover = Color.white.opacity(0.11)
        static let surfaceRowDone = Color.white.opacity(0.025)
        static let surfaceBadge = Color.white.opacity(0.12)
        static let surfaceBadgeStroke = Color.white.opacity(0.16)
        static let surfaceButton = Color.white.opacity(0.14)
        static let surfaceButtonHover = Color.white.opacity(0.22)
        static let surfaceInput = Color.white.opacity(0.07)

        static let rimNeutral = Color.white.opacity(0.16)
        static let rimSubtle = Color.white.opacity(0.08)
        static let divider = Color.white.opacity(0.09)
        static let dropShadow = Color.black.opacity(0.55)

        static let textPrimary = Color.white.opacity(0.96)
        static let textSecondary = Color.white.opacity(0.68)
        static let textMuted = Color.white.opacity(0.46)

        static let accentSystem = Color(red: 0.22, green: 0.74, blue: 0.97)
        static let accentSystemLight = Color(red: 0.56, green: 0.87, blue: 1.0)
        static let accentThinking = Color(red: 0.51, green: 0.55, blue: 0.98)
        static let accentVoice = Color(red: 0.98, green: 0.75, blue: 0.19)
        static let accentVoiceLight = Color(red: 1.0, green: 0.91, blue: 0.62)
        static let accentError = Color(red: 0.96, green: 0.28, blue: 0.36)
        static let accentErrorLight = Color(red: 1.0, green: 0.56, blue: 0.60)
        static let accentConnect = Color(red: 0.70, green: 0.88, blue: 1.0)
        static let accentNudge = Color(red: 1.0, green: 0.54, blue: 0.16)
        static let accentSuccess = Color(red: 0.25, green: 0.84, blue: 0.48)
        static let accentMuted = Color.white.opacity(0.52)

        static let hoverIcon = Color.white.opacity(0.88)
        static let hoverIconFill = Color.white.opacity(0.16)
        static let tooltipFill = Color(red: 0x18 / 255.0, green: 0x18 / 255.0, blue: 0x1a / 255.0).opacity(0.94)
        static let tooltipBorder = Color.white.opacity(0.14)
        static let tooltipText = Color.white.opacity(0.94)

        static let composerPlaceholder = Color.white.opacity(0.42)
        static let composerActionIcon = Color.white.opacity(0.50)
        static let composerActionHoverFill = Color.white.opacity(0.12)
        static let composerSendIdleFill = Color.white.opacity(0.14)
        static let composerSendReadyInk = Color.black

        static let bubbleGlassDarkFill = Color(red: 0x28 / 255.0, green: 0x28 / 255.0, blue: 0x2c / 255.0).opacity(0.84)
        static let bubbleGlassDarkSolid = Color(red: 0x28 / 255.0, green: 0x28 / 255.0, blue: 0x2c / 255.0)
        static let bubbleGlassDarkText = Color.white.opacity(0.95)
        static let bubbleGlassDarkRim = Color.white.opacity(0.28)
        static let bubbleGlassLightFill = Color(red: 0xfa / 255.0, green: 0xfa / 255.0, blue: 0xfc / 255.0).opacity(0.86)
        static let bubbleGlassLightSolid = Color(red: 0xfa / 255.0, green: 0xfa / 255.0, blue: 0xfc / 255.0)
        static let bubbleGlassLightText = Color(red: 0x12 / 255.0, green: 0x12 / 255.0, blue: 0x14 / 255.0)
        static let bubbleGlassLightRim = Color.white.opacity(0.85)
        static let bubbleUserDarkInk = Color(red: 0.03, green: 0.10, blue: 0.16)

        static func accent(for phase: AgentPhase, micClosed: Bool = false) -> Color {
            switch phase {
            case .idle:
                return .clear
            case .connecting:
                return accentConnect
            case .listening:
                return micClosed ? accentMuted : accentSystem
            case .thinking:
                return accentThinking
            case .speaking:
                return accentVoice
            case .acting:
                return accentSystem
            case .error:
                return accentError
            }
        }
    }

    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let edgeInset: CGFloat = 10
        static let fakeNotchTopInset: CGFloat = 6
        static let tooltipV: CGFloat = 3
        static let tooltipH: CGFloat = 8
        static let bubbleGap: CGFloat = 8
        static let bubbleStackOffset: CGFloat = 10
    }

    enum Radius {
        static let notchTopCompact: CGFloat = 8
        static let notchTopExpanded: CGFloat = 12
        static let bottomCompact: CGFloat = 12
        static let bottomExpanded: CGFloat = 18
        static let drop: CGFloat = 17
        static let pill: CGFloat = 18
        static let fakeNotch: CGFloat = 14
        static let card: CGFloat = 16
        static let row: CGFloat = 10
        static let button: CGFloat = 8
        static let tooltip: CGFloat = 6
        static let badge: CGFloat = 9
        static let composer: CGFloat = 22
        static let bubble: CGFloat = 19
        static let bubbleTail: CGFloat = 7
        static let pendingPill: CGFloat = 13
    }

    enum Size {
        static let dropDiameter: CGFloat = 34
        static let fakeNotchIdleWidth: CGFloat = 72
        static let fakeNotchHeight: CGFloat = 28
        static let hoverButton: CGFloat = 24
        static let hoverIconGlyph: CGFloat = 15
        static let hoverIconStep: CGFloat = 26
        static let hoverBarHeight: CGFloat = 44
        static let hoverBarLabeledHeight: CGFloat = 60
        static let composerWidth: CGFloat = 356
        static let composerMinHeight: CGFloat = 48
        static let composerButton: CGFloat = 28
        static let pendingHeight: CGFloat = 26
        static let bubbleStackMaxHeight: CGFloat = 320
        static let onboardingWidth: CGFloat = 324
        static let todayWidth: CGFloat = 316
        static let nudgeDot: CGFloat = 8
    }

    enum Typography {
        static let microLabel = Font.system(size: 10.5, weight: .semibold, design: .rounded)
        static let wingLabel = Font.system(size: 10.5, weight: .semibold, design: .rounded)
        static let tooltip = Font.system(size: 11, weight: .regular)
        static let composerInput = Font.system(size: 14, weight: .regular)
        static let bubbleText = Font.system(size: 13, weight: .regular)
        static let pendingText = Font.system(size: 12, weight: .medium)
        static let panelTitle = Font.system(size: 13, weight: .semibold, design: .rounded)
        static let rowTitle = Font.system(size: 12.5, weight: .semibold, design: .rounded)
        static let rowDetail = Font.system(size: 11, weight: .regular, design: .default)
        static let hint = Font.system(size: 11, weight: .medium, design: .rounded)
        static let actionButton = Font.system(size: 11, weight: .semibold, design: .rounded)
        static let todoText = Font.system(size: 12.5, weight: .regular, design: .default)
        static let todoSource = Font.system(size: 10.5, weight: .regular, design: .default)
        static let badge = Font.system(size: 10, weight: .bold, design: .rounded).monospacedDigit()
    }

    enum Motion {
        static let hoverOpenDelay: TimeInterval = 0.35
        static let hoverCloseDelay: TimeInterval = 0.26
        static let tooltipDelay: TimeInterval = 0.45
        static let hoverIconFadeInDelay: TimeInterval = 0.09
        static let hoverIconFadeIn: TimeInterval = 0.22
        static let hoverIconFadeOut: TimeInterval = 0.14
        static let contentRevealDelay: TimeInterval = 0.09
        static let contentFadeIn: TimeInterval = 0.26
        static let contentBlurIn: TimeInterval = 0.32
        static let contentExit: TimeInterval = 0.11
        static let bubbleEnterDelay: TimeInterval = 0.09
        static let bubbleEnterStagger: TimeInterval = 0.028
        static let bubbleExitDuration: TimeInterval = 0.34
        static let bubbleExitStagger: TimeInterval = 0.032

        static let hoverSpring = Animation.spring(duration: 0.5, bounce: 0.15)
        static let composeOpenSpring = Animation.spring(duration: 0.5, bounce: 0.18)
        static let composeCloseSpring = Animation.spring(duration: 0.42, bounce: 0.0)
        static let latchSpring = Animation.spring(duration: 0.42, bounce: 0.32)
        static let bubbleMoveSpring = Animation.spring(duration: 0.5, bounce: 0.12)
        static let bubbleExitCurve = Animation.timingCurve(0.32, 0.0, 0.67, 0.0, duration: 0.34)
        static let expandSpring = Animation.spring(duration: 0.5, bounce: 0.15)
        static let collapseSpring = Animation.spring(duration: 0.42, bounce: 0.0)
        static let contentFade = Animation.easeOut(duration: 0.16)
        static let reducedMotion = Animation.spring(duration: 0.22, bounce: 0.0)
    }
}

public enum FridayChatColors {
    public static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? IslandTheme.Colors.accentSystem : IslandPalette.light.accentSystem
    }

    public static func userInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? IslandTheme.Colors.bubbleUserDarkInk : .white
    }
}
