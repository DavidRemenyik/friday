import AppKit
import SwiftUI

struct NotchGeometry: Equatable {
    let hasNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let screenFrame: CGRect
    let notchCenterX: CGFloat

    static let fallback = NotchGeometry(
        hasNotch: false,
        notchWidth: 0,
        notchHeight: 0,
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        notchCenterX: 720
    )

    static func resolve(from screens: [NSScreen], main: NSScreen?) -> NotchGeometry {
        let target = screens.first { $0.safeAreaInsets.top > 0 } ?? main ?? screens.first
        guard let screen = target else { return .fallback }
        let safeTop = screen.safeAreaInsets.top
        if safeTop > 0 {
            let calculatedWidth: CGFloat
            let calculatedCenterX: CGFloat
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                let gap = right.minX - left.maxX
                calculatedWidth = gap > 40 ? gap : 185
                calculatedCenterX = (left.maxX + right.minX) / 2
            } else {
                calculatedWidth = 185
                calculatedCenterX = screen.frame.midX
            }
            return NotchGeometry(
                hasNotch: true,
                notchWidth: calculatedWidth,
                notchHeight: safeTop,
                screenFrame: screen.frame,
                notchCenterX: calculatedCenterX
            )
        }
        return NotchGeometry(
            hasNotch: false,
            notchWidth: 0,
            notchHeight: 0,
            screenFrame: screen.frame,
            notchCenterX: screen.frame.midX
        )
    }
}

enum IslandTheme {
    enum Colors {
        static let surface = Color.black
        static let surfaceBadge = Color.white.opacity(0.12)
        static let surfaceBadgeStroke = Color.white.opacity(0.16)
        static let rimNeutral = Color.white.opacity(0.14)
        static let rimSubtle = Color.white.opacity(0.06)
        static let dropShadow = Color.black.opacity(0.58)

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

        static func accent(for phase: AgentPhase) -> Color {
            switch phase {
            case .idle:
                return .clear
            case .connecting:
                return accentConnect
            case .listening:
                return accentSystem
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
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let pillTopInset: CGFloat = 8
    }

    enum Radius {
        static let notchTopCompact: CGFloat = 10
        static let notchTopExpanded: CGFloat = 14
        static let bottomCompact: CGFloat = 16
        static let bottomExpanded: CGFloat = 22
        static let pillCompact: CGFloat = 20
        static let pillExpanded: CGFloat = 24
        static let badge: CGFloat = 9
    }

    enum Typography {
        static let wingLabel = Font.system(size: 11, weight: .semibold, design: .rounded)
        static let actionTitle = Font.system(size: 13.5, weight: .semibold, design: .rounded)
        static let errorTitle = Font.system(size: 13, weight: .semibold, design: .rounded)
        static let caption = Font.system(size: 12.5, weight: .regular, design: .default)
        static let badge = Font.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit()
    }

    enum Motion {
        static let expandSpring = Animation.spring(response: 0.42, dampingFraction: 0.76, blendDuration: 0.12)
        static let collapseSpring = Animation.spring(response: 0.34, dampingFraction: 0.86, blendDuration: 0.1)
        static let contentFade = Animation.easeOut(duration: 0.2)
        static let reducedMotion = Animation.easeInOut(duration: 0.18)
    }

    enum Panel {
        static let minWidth: CGFloat = 540
        static let height: CGFloat = 200
        static let horizontalBleed: CGFloat = 140
    }
}

struct IslandMetrics: Equatable {
    let width: CGFloat
    let height: CGFloat
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    let headerHeight: CGFloat
    let isVisible: Bool

    static func resolve(
        phase: AgentPhase,
        hasCaption: Bool,
        geometry: NotchGeometry
    ) -> IslandMetrics {
        let baseNotchW = geometry.hasNotch ? geometry.notchWidth : 0
        let baseHeaderH = geometry.hasNotch ? max(geometry.notchHeight, 32) : 28
        let captionExtra: CGFloat = hasCaption ? 26 : 0

        switch phase {
        case .idle:
            if geometry.hasNotch {
                return IslandMetrics(
                    width: max(baseNotchW - 8, 120),
                    height: max(geometry.notchHeight - 2, 24),
                    topRadius: 4,
                    bottomRadius: 10,
                    headerHeight: baseHeaderH,
                    isVisible: false
                )
            }
            return IslandMetrics(
                width: 140,
                height: 32,
                topRadius: IslandTheme.Radius.pillCompact,
                bottomRadius: IslandTheme.Radius.pillCompact,
                headerHeight: baseHeaderH,
                isVisible: false
            )

        case .connecting:
            let w = geometry.hasNotch ? max(baseNotchW + 104, 288) : 220
            let h = baseHeaderH + 12 + captionExtra
            return IslandMetrics(
                width: w,
                height: h,
                topRadius: geometry.hasNotch ? IslandTheme.Radius.notchTopCompact : IslandTheme.Radius.pillCompact,
                bottomRadius: geometry.hasNotch ? IslandTheme.Radius.bottomCompact : IslandTheme.Radius.pillCompact,
                headerHeight: baseHeaderH,
                isVisible: true
            )

        case .listening:
            let w = geometry.hasNotch ? max(baseNotchW + 168, 356) : 320
            let h = baseHeaderH + 46 + captionExtra
            return IslandMetrics(
                width: w,
                height: h,
                topRadius: geometry.hasNotch ? IslandTheme.Radius.notchTopExpanded : IslandTheme.Radius.pillExpanded,
                bottomRadius: geometry.hasNotch ? IslandTheme.Radius.bottomExpanded : IslandTheme.Radius.pillExpanded,
                headerHeight: baseHeaderH,
                isVisible: true
            )

        case .thinking:
            let w = geometry.hasNotch ? max(baseNotchW + 148, 336) : 300
            let h = baseHeaderH + 46 + captionExtra
            return IslandMetrics(
                width: w,
                height: h,
                topRadius: geometry.hasNotch ? IslandTheme.Radius.notchTopExpanded : IslandTheme.Radius.pillExpanded,
                bottomRadius: geometry.hasNotch ? IslandTheme.Radius.bottomExpanded : IslandTheme.Radius.pillExpanded,
                headerHeight: baseHeaderH,
                isVisible: true
            )

        case .speaking:
            let w = geometry.hasNotch ? max(baseNotchW + 206, 392) : 368
            let h = baseHeaderH + 46 + (hasCaption ? 26 : 0)
            return IslandMetrics(
                width: w,
                height: h,
                topRadius: geometry.hasNotch ? IslandTheme.Radius.notchTopExpanded : IslandTheme.Radius.pillExpanded,
                bottomRadius: geometry.hasNotch ? IslandTheme.Radius.bottomExpanded : IslandTheme.Radius.pillExpanded,
                headerHeight: baseHeaderH,
                isVisible: true
            )

        case .acting:
            let w = geometry.hasNotch ? max(baseNotchW + 184, 372) : 344
            let h = baseHeaderH + 44 + captionExtra
            return IslandMetrics(
                width: w,
                height: h,
                topRadius: geometry.hasNotch ? IslandTheme.Radius.notchTopExpanded : IslandTheme.Radius.pillExpanded,
                bottomRadius: geometry.hasNotch ? IslandTheme.Radius.bottomExpanded : IslandTheme.Radius.pillExpanded,
                headerHeight: baseHeaderH,
                isVisible: true
            )

        case .error:
            let w = geometry.hasNotch ? max(baseNotchW + 188, 376) : 348
            let h = baseHeaderH + 44
            return IslandMetrics(
                width: w,
                height: h,
                topRadius: geometry.hasNotch ? IslandTheme.Radius.notchTopExpanded : IslandTheme.Radius.pillExpanded,
                bottomRadius: geometry.hasNotch ? IslandTheme.Radius.bottomExpanded : IslandTheme.Radius.pillExpanded,
                headerHeight: baseHeaderH,
                isVisible: true
            )
        }
    }
}
