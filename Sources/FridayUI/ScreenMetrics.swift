import AppKit
import CoreGraphics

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

public enum FridayScreen {
    public static func identifier(for screen: NSScreen) -> String {
        ScreenMetrics.identifier(for: screen)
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
    let bottomFloorY: CGFloat

    init(
        screenID: String,
        hasNotch: Bool,
        notchWidth: CGFloat,
        notchHeight: CGFloat,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        notchCenterX: CGFloat,
        bottomFloorY: CGFloat? = nil
    ) {
        self.screenID = screenID
        self.hasNotch = hasNotch
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.notchCenterX = notchCenterX
        self.bottomFloorY = bottomFloorY ?? visibleFrame.minY
    }

    func withBottomFloorY(_ y: CGFloat) -> ScreenMetrics {
        ScreenMetrics(
            screenID: screenID,
            hasNotch: hasNotch,
            notchWidth: notchWidth,
            notchHeight: notchHeight,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            notchCenterX: notchCenterX,
            bottomFloorY: y
        )
    }

    static let fallback = ScreenMetrics(
        screenID: "",
        hasNotch: false,
        notchWidth: 0,
        notchHeight: 0,
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
        notchCenterX: 720,
        bottomFloorY: 0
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
        from(screen: screen, dockRectCG: DockFloor.cachedRectCG(), primaryMaxY: nil)
    }

    static func from(screen: NSScreen, dockRectCG: CGRect?, primaryMaxY: CGFloat?) -> ScreenMetrics {
        let safeTop = screen.safeAreaInsets.top
        let id = identifier(for: screen)
        let refMaxY = primaryMaxY ?? NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let floorY = DockFloor.bottomFloorY(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            primaryMaxY: refMaxY,
            dockRectCG: dockRectCG
        )
        let hasNotch = safeTop > 0
        let notchWidth: CGFloat
        let notchCenterX: CGFloat
        if hasNotch, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let gap = right.minX - left.maxX
            notchWidth = gap > 40 ? gap : 185
            notchCenterX = (left.maxX + right.minX) * 0.5
        } else {
            notchWidth = hasNotch ? 185 : 0
            notchCenterX = screen.frame.midX
        }
        return ScreenMetrics(
            screenID: id,
            hasNotch: hasNotch,
            notchWidth: notchWidth,
            notchHeight: hasNotch ? safeTop : 0,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            notchCenterX: notchCenterX,
            bottomFloorY: floorY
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
