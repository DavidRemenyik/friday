import AppKit
import FridayChat
import SwiftUI

public typealias FaceMood = FridayChat.FaceMood
public typealias EyeAvatar = FridayChat.EyeAvatar
public typealias EyeColor = FridayChat.EyeColor
public typealias FaceSettings = FridayChat.FaceSettings
public typealias FridayFacePreview = FridayChat.FridayFacePreview

extension AgentPhase {
    public var facePhase: FacePhase {
        switch self {
        case .idle: return .idle
        case .connecting: return .connecting
        case .listening: return .listening
        case .thinking: return .thinking
        case .speaking: return .speaking
        case .acting: return .acting
        case .error: return .error
        }
    }
}

enum IslandPointerGaze {
    @MainActor
    static func vector(for local: CGRect) -> CGPoint {
        vector(for: local, in: IslandController.shared.panelFrame)
    }

    @MainActor
    static func vector(for local: CGRect, in panel: CGRect) -> CGPoint {
        guard panel != .zero else { return .zero }
        let center = CGPoint(x: panel.minX + local.midX, y: panel.maxY - local.midY)
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - center.x
        let dy = center.y - mouse.y
        let distance = max(1, hypot(dx, dy))
        let reach = min(1, distance / 180)
        return CGPoint(x: dx / distance * reach, y: dy / distance * reach)
    }
}

public enum AgentEyeSwatch: String, CaseIterable, Equatable, Sendable {
    case coral
    case cyan
    case lime
    case tangerine
    case violet
    case magenta
    case emerald
    case gold

    public var rgb: (red: Double, green: Double, blue: Double) {
        switch self {
        case .coral: return (1.00, 0.42, 0.38)
        case .cyan: return (0.20, 0.90, 0.98)
        case .lime: return (0.64, 0.96, 0.30)
        case .tangerine: return (1.00, 0.56, 0.18)
        case .violet: return (0.68, 0.46, 1.00)
        case .magenta: return (1.00, 0.34, 0.76)
        case .emerald: return (0.22, 0.92, 0.60)
        case .gold: return (1.00, 0.88, 0.24)
        }
    }

    public var color: Color {
        Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    var darkPupilInk: Color {
        Color(red: rgb.red * 0.14, green: rgb.green * 0.14, blue: rgb.blue * 0.18)
    }

    var resemblesFridayColor: EyeColor? {
        switch self {
        case .coral, .lime: return nil
        case .cyan: return .sky
        case .tangerine, .gold: return .amber
        case .violet: return .lavender
        case .magenta: return .pink
        case .emerald: return .mint
        }
    }
}

public enum AgentPupilStyle: String, CaseIterable, Equatable, Sendable {
    case classic
    case tinted
    case brightDot
    case ring
}

public enum AgentEyeProportion: String, CaseIterable, Equatable, Sendable {
    case balanced
    case wide
    case tall
    case petite
    case bold

    public var scaleX: CGFloat {
        switch self {
        case .balanced: return 1.0
        case .wide: return 1.14
        case .tall: return 0.88
        case .petite: return 0.88
        case .bold: return 1.08
        }
    }

    public var scaleY: CGFloat {
        switch self {
        case .balanced: return 1.0
        case .wide: return 0.90
        case .tall: return 1.12
        case .petite: return 0.88
        case .bold: return 1.06
        }
    }
}

public enum AgentAccessory: String, CaseIterable, Equatable, Sendable {
    case none
    case brows
    case glasses
    case monocle
    case antenna
    case spark
    case lashes
}

public struct AgentEyeLook: Equatable, Sendable {
    public let id: String
    public let swatch: AgentEyeSwatch
    public let avatar: EyeAvatar
    public let mood: FaceMood
    public let proportion: AgentEyeProportion
    public let pupilStyle: AgentPupilStyle
    public let blinkInterval: Double
    public let blinkPhase: Double
    public let accessory: AgentAccessory
    public let launchDirection: CGFloat

    public var color: Color { swatch.color }

    public var pupilInk: Color {
        switch pupilStyle {
        case .classic, .brightDot:
            return Color.black
        case .tinted, .ring:
            return swatch.darkPupilInk
        }
    }

    public static func derive(from id: String, avoiding fridayColor: EyeColor = EyeColor.current) -> AgentEyeLook {
        var state = fnv1a64(id)
        let hColor = splitMix64(&state)
        let hAvatar = splitMix64(&state)
        let hMood = splitMix64(&state)
        let hProp = splitMix64(&state)
        let hPupil = splitMix64(&state)
        let hBlink = splitMix64(&state)
        let hAcc = splitMix64(&state)
        let hDir = splitMix64(&state)

        let allowedSwatches = AgentEyeSwatch.allCases.filter { $0.resemblesFridayColor != fridayColor }
        let palette = allowedSwatches.isEmpty ? AgentEyeSwatch.allCases : allowedSwatches
        let swatch = palette[Int(hColor % UInt64(palette.count))]
        let avatar = EyeAvatar.allCases[Int(hAvatar % UInt64(EyeAvatar.allCases.count))]
        let mood = FaceMood.allCases[Int(hMood % UInt64(FaceMood.allCases.count))]
        let proportion = AgentEyeProportion.allCases[Int(hProp % UInt64(AgentEyeProportion.allCases.count))]
        let pupilStyle = AgentPupilStyle.allCases[Int(hPupil % UInt64(AgentPupilStyle.allCases.count))]
        let blinkInterval = 2.2 + Double(hBlink % 280) / 100.0
        let blinkPhase = Double((hBlink >> 16) % 1000) / 1000.0
        let accessory = AgentAccessory.allCases[Int(hAcc % UInt64(AgentAccessory.allCases.count))]
        let launchDirection: CGFloat = (hDir & 1) == 0 ? 1 : -1

        return AgentEyeLook(
            id: id,
            swatch: swatch,
            avatar: avatar,
            mood: mood,
            proportion: proportion,
            pupilStyle: pupilStyle,
            blinkInterval: blinkInterval,
            blinkPhase: blinkPhase,
            accessory: accessory,
            launchDirection: launchDirection
        )
    }

    private static func fnv1a64(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }

    private static func splitMix64(_ state: inout UInt64) -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

public struct AgentFaceView: View {
    public let look: AgentEyeLook
    public let inputs: FaceInputs
    public var isLight: Bool
    public let reduceMotion: Bool
    public var animated: Bool
    public var showAccessories: Bool
    public var gaze: ((CGRect) -> CGPoint)?

    public init(
        look: AgentEyeLook,
        inputs: FaceInputs,
        isLight: Bool = false,
        reduceMotion: Bool = false,
        animated: Bool = true,
        showAccessories: Bool = true,
        gaze: ((CGRect) -> CGPoint)? = nil
    ) {
        self.look = look
        self.inputs = inputs
        self.isLight = isLight
        self.reduceMotion = reduceMotion
        self.animated = animated
        self.showAccessories = showAccessories
        self.gaze = gaze
    }

    public var body: some View {
        ZStack {
            FridayFace(
                inputs: inputs,
                isLight: isLight,
                reduceMotion: reduceMotion,
                animated: animated,
                gaze: gaze,
                avatarOverride: look.avatar,
                colorOverride: .white,
                tintOverride: look.color,
                inkOverride: look.pupilInk,
                moodOverride: look.mood
            )
            .scaleEffect(x: look.proportion.scaleX, y: look.proportion.scaleY)

            if showAccessories && (look.accessory != .none || look.pupilStyle == .brightDot || look.pupilStyle == .ring) {
                AgentEyeAccentOverlay(look: look)
                    .allowsHitTesting(false)
            }
        }
        .modifier(AgentBlinkRhythmModifier(
            interval: look.blinkInterval,
            phase: look.blinkPhase,
            enabled: animated && !reduceMotion && inputs.phase != .error && !inputs.cheer
        ))
    }
}

private struct AgentBlinkRhythmModifier: ViewModifier {
    let interval: Double
    let phase: Double
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let cycle = (t + phase * interval).truncatingRemainder(dividingBy: max(1.2, interval))
                let blinkScaleY: CGFloat = {
                    let dur = 0.14
                    guard cycle >= 0 && cycle < dur else { return 1.0 }
                    let s = sin((cycle / dur) * .pi)
                    return CGFloat(max(0.18, 1.0 - 0.82 * s))
                }()
                content.scaleEffect(x: 1.0, y: blinkScaleY)
            }
        } else {
            content
        }
    }
}

private struct AgentEyeAccentOverlay: View {
    let look: AgentEyeLook

    var body: some View {
        Canvas { context, size in
            let base = min(size.width * 0.28, size.height * 0.33)
            let w = base * look.proportion.scaleX
            let h = base * 1.38 * look.proportion.scaleY
            let gap = w * 0.42
            let cx = size.width * 0.5
            let cy = size.height * 0.5
            let leftX = cx - (gap + w) * 0.5
            let rightX = cx + (gap + w) * 0.5
            let tint = look.color

            if look.pupilStyle == .brightDot && (look.avatar == .classic || look.avatar == .pixel) {
                let d = max(1.3, w * 0.17)
                for ex in [leftX, rightX] {
                    let dot = CGRect(x: ex - w * 0.18, y: cy - h * 0.24, width: d, height: d)
                    context.fill(Path(ellipseIn: dot), with: .color(Color.white.opacity(0.92)))
                }
            } else if look.pupilStyle == .ring && look.avatar == .classic {
                let r = w * 0.34
                for ex in [leftX, rightX] {
                    let rect = CGRect(x: ex - r, y: cy - r, width: r * 2, height: r * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(0.42)), lineWidth: max(0.75, w * 0.08))
                }
            }

            let lineW = max(1.0, w * 0.15)
            let stroke = StrokeStyle(lineWidth: lineW, lineCap: .round, lineJoin: .round)

            switch look.accessory {
            case .none:
                break
            case .brows:
                let by = cy - h * 0.72
                var p = Path()
                p.move(to: CGPoint(x: leftX - w * 0.46, y: by + h * 0.08))
                p.addLine(to: CGPoint(x: leftX + w * 0.42, y: by - h * 0.06))
                p.move(to: CGPoint(x: rightX - w * 0.42, y: by - h * 0.06))
                p.addLine(to: CGPoint(x: rightX + w * 0.46, y: by + h * 0.08))
                context.stroke(p, with: .color(tint.opacity(0.88)), style: stroke)
            case .glasses:
                let rx = w * 0.72
                let ry = h * 0.66
                let lRect = CGRect(x: leftX - rx, y: cy - ry, width: rx * 2, height: ry * 2)
                let rRect = CGRect(x: rightX - rx, y: cy - ry, width: rx * 2, height: ry * 2)
                let frameStroke = StrokeStyle(lineWidth: max(0.85, w * 0.11), lineCap: .round)
                context.stroke(Path(roundedRect: lRect, cornerRadius: rx * 0.45), with: .color(Color.white.opacity(0.72)), style: frameStroke)
                context.stroke(Path(roundedRect: rRect, cornerRadius: rx * 0.45), with: .color(Color.white.opacity(0.72)), style: frameStroke)
                var bridge = Path()
                bridge.move(to: CGPoint(x: lRect.maxX, y: cy - ry * 0.15))
                bridge.addLine(to: CGPoint(x: rRect.minX, y: cy - ry * 0.15))
                context.stroke(bridge, with: .color(Color.white.opacity(0.72)), style: frameStroke)
            case .monocle:
                let r = max(w, h) * 0.66
                let rRect = CGRect(x: rightX - r, y: cy - r, width: r * 2, height: r * 2)
                let ringStroke = StrokeStyle(lineWidth: max(0.9, w * 0.12), lineCap: .round)
                context.stroke(Path(ellipseIn: rRect), with: .color(Color.white.opacity(0.76)), style: ringStroke)
                var chain = Path()
                chain.move(to: CGPoint(x: rightX + r * 0.72, y: cy + r * 0.72))
                chain.addLine(to: CGPoint(x: rightX + r * 0.92, y: cy + r * 1.15))
                context.stroke(chain, with: .color(tint.opacity(0.60)), style: ringStroke)
            case .antenna:
                let baseY = cy - h * 0.66
                let tipY = max(2.0, baseY - h * 0.42)
                var stem = Path()
                stem.move(to: CGPoint(x: cx, y: baseY))
                stem.addLine(to: CGPoint(x: cx, y: tipY + 1.5))
                context.stroke(stem, with: .color(tint.opacity(0.75)), style: StrokeStyle(lineWidth: max(0.9, w * 0.12), lineCap: .round))
                let dotR = max(1.5, w * 0.18)
                context.fill(Path(ellipseIn: CGRect(x: cx - dotR, y: tipY - dotR, width: dotR * 2, height: dotR * 2)), with: .color(tint))
            case .spark:
                let sx = rightX + w * 0.66
                let sy = cy - h * 0.56
                let r = max(2.2, w * 0.28)
                var star = Path()
                star.move(to: CGPoint(x: sx, y: sy - r))
                star.addLine(to: CGPoint(x: sx, y: sy + r))
                star.move(to: CGPoint(x: sx - r, y: sy))
                star.addLine(to: CGPoint(x: sx + r, y: sy))
                context.stroke(star, with: .color(tint.opacity(0.95)), style: StrokeStyle(lineWidth: max(1.0, w * 0.12), lineCap: .round))
            case .lashes:
                let ly = cy - h * 0.36
                var p = Path()
                p.move(to: CGPoint(x: leftX - w * 0.46, y: ly))
                p.addLine(to: CGPoint(x: leftX - w * 0.76, y: ly - h * 0.22))
                p.move(to: CGPoint(x: rightX + w * 0.46, y: ly))
                p.addLine(to: CGPoint(x: rightX + w * 0.76, y: ly - h * 0.22))
                context.stroke(p, with: .color(tint.opacity(0.88)), style: stroke)
            }
        }
    }
}
