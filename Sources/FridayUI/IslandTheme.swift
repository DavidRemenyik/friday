import AppKit
import CoreGraphics
import SwiftUI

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
        static let badge: CGFloat = 9
    }

    enum Size {
        static let dropDiameter: CGFloat = 34
        static let fakeNotchIdleWidth: CGFloat = 112
        static let fakeNotchHeight: CGFloat = 28
        static let hoverButton: CGFloat = 32
        static let hoverBarHeight: CGFloat = 44
        static let hoverBarLabeledHeight: CGFloat = 60
        static let onboardingWidth: CGFloat = 324
        static let todayWidth: CGFloat = 316
        static let nudgeDot: CGFloat = 8
    }

    enum Typography {
        static let microLabel = Font.system(size: 10.5, weight: .semibold, design: .rounded)
        static let wingLabel = Font.system(size: 10.5, weight: .semibold, design: .rounded)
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
        static let hoverSpring = Animation.spring(response: 0.28, dampingFraction: 0.80, blendDuration: 0.08)
        static let expandSpring = Animation.spring(response: 0.34, dampingFraction: 0.80, blendDuration: 0.1)
        static let collapseSpring = Animation.spring(response: 0.26, dampingFraction: 0.86, blendDuration: 0.08)
        static let contentFade = Animation.easeOut(duration: 0.16)
        static let reducedMotion = Animation.easeInOut(duration: 0.15)
    }
}
