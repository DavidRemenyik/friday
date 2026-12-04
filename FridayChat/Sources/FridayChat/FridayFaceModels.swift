import SwiftUI

public enum FacePhase: String, CaseIterable, Sendable {
    case idle
    case connecting
    case listening
    case thinking
    case speaking
    case acting
    case error
    case searching
}

public struct FaceInputs: Equatable, Sendable {
    public var phase: FacePhase
    public var micClosed: Bool
    public var micLevel: Float
    public var outLevel: Float
    public var dragging: Bool
    public var travel: CGPoint?
    public var awake: Bool
    public var cheer: Bool
    public var startAwake: Bool
    public var speechBounce: Bool

    public init(
        phase: FacePhase,
        micClosed: Bool = false,
        micLevel: Float = 0,
        outLevel: Float = 0,
        dragging: Bool = false,
        travel: CGPoint? = nil,
        awake: Bool = false,
        cheer: Bool = false,
        startAwake: Bool = false,
        speechBounce: Bool = false
    ) {
        self.phase = phase
        self.micClosed = micClosed
        self.micLevel = micLevel
        self.outLevel = outLevel
        self.dragging = dragging
        self.travel = travel
        self.awake = awake
        self.cheer = cheer
        self.startAwake = startAwake
        self.speechBounce = speechBounce
    }
}

enum EyeShape {
    case open, happy, cross, heart
}

struct EyePose {
    var open: Double = 1
    var look = CGPoint.zero
    var shape: EyeShape = .open
    var pupil: Double = 1
}

struct FacePose {
    var left = EyePose()
    var right = EyePose()
    var offset = CGPoint.zero
    var stretch: Double = 1
    var snore: Double = 0
}

public enum EyeAvatar: String, CaseIterable, Identifiable, Codable, Sendable {
    case classic, glow, sparkle, pixel, beads

    public var id: String { rawValue }

    public var label: String { rawValue.capitalized }
}

public enum EyeColor: String, CaseIterable, Identifiable, Codable, Sendable {
    case white, mint, sky, lavender, pink, amber

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }

    public var rgb: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (1, 1, 1)
        case .mint: return (0.45, 0.95, 0.78)
        case .sky: return (0.45, 0.75, 1.0)
        case .lavender: return (0.74, 0.62, 1.0)
        case .pink: return (1.0, 0.55, 0.72)
        case .amber: return (1.0, 0.76, 0.32)
        }
    }

    public var darkAccentRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (0.95, 0.96, 0.98)
        default: return rgb
        }
    }

    public var lightAccentRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (0.12, 0.14, 0.16)
        case .mint: return (0.04, 0.45, 0.30)
        case .sky: return (0.06, 0.38, 0.72)
        case .lavender: return (0.40, 0.24, 0.78)
        case .pink: return (0.74, 0.14, 0.40)
        case .amber: return (0.62, 0.35, 0.02)
        }
    }

    public var tintRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (0.68, 0.71, 0.76)
        default: return rgb
        }
    }

    public var deepOrbRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .white: return (0.48, 0.52, 0.58)
        case .mint: return (0.16, 0.68, 0.44)
        case .sky: return (0.14, 0.46, 0.86)
        case .lavender: return (0.44, 0.28, 0.86)
        case .pink: return (0.82, 0.24, 0.50)
        case .amber: return (0.84, 0.46, 0.10)
        }
    }

    public var color: Color { Color(red: rgb.red, green: rgb.green, blue: rgb.blue) }
    public var darkAccent: Color { Color(red: darkAccentRGB.red, green: darkAccentRGB.green, blue: darkAccentRGB.blue) }
    public var lightAccent: Color { Color(red: lightAccentRGB.red, green: lightAccentRGB.green, blue: lightAccentRGB.blue) }

    public func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkAccent : lightAccent
    }

    public func onAccent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.05, green: 0.06, blue: 0.08) : .white
    }

    public var hex: String {
        String(format: "#%02X%02X%02X", Int((rgb.red * 255).rounded()), Int((rgb.green * 255).rounded()), Int((rgb.blue * 255).rounded()))
    }

    public static var current: EyeColor {
        EyeColor(rawValue: UserDefaults.standard.string(forKey: FaceSettings.colorKey) ?? "") ?? .white
    }
}

public struct FacePreferences: Codable, Equatable, Sendable {
    public var avatar: EyeAvatar
    public var color: EyeColor
    public var mood: FaceMood
    public var updated: Double

    public init(avatar: EyeAvatar, color: EyeColor, mood: FaceMood, updated: Double) {
        self.avatar = avatar
        self.color = color
        self.mood = mood
        self.updated = updated
    }
}

public enum FaceSettings {
    public static let avatarKey = "friday.face.avatar"
    public static let colorKey = "friday.face.color"
    public static let moodKey = "friday.face.mood"
    public static let updatedKey = "friday.face.updated"
    public static let hideDuringVideoKey = "friday.face.hideDuringVideo"

    public static var hidesDuringVideo: Bool {
        get { UserDefaults.standard.object(forKey: hideDuringVideoKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: hideDuringVideoKey) }
    }

    public static func current(defaults: UserDefaults = .standard) -> FacePreferences {
        FacePreferences(
            avatar: EyeAvatar(rawValue: defaults.string(forKey: avatarKey) ?? "") ?? .classic,
            color: EyeColor(rawValue: defaults.string(forKey: colorKey) ?? "") ?? .white,
            mood: FaceMood(rawValue: defaults.string(forKey: moodKey) ?? "") ?? .happy,
            updated: defaults.double(forKey: updatedKey)
        )
    }

    public static func save(_ preferences: FacePreferences, defaults: UserDefaults = .standard) {
        defaults.set(preferences.avatar.rawValue, forKey: avatarKey)
        defaults.set(preferences.color.rawValue, forKey: colorKey)
        defaults.set(preferences.mood.rawValue, forKey: moodKey)
        defaults.set(preferences.updated, forKey: updatedKey)
    }

    @discardableResult
    public static func recordLocalChange(
        avatar: EyeAvatar? = nil,
        color: EyeColor? = nil,
        mood: FaceMood? = nil,
        now: Double = Date().timeIntervalSince1970,
        defaults: UserDefaults = .standard
    ) -> FacePreferences {
        var next = current(defaults: defaults)
        if let avatar { next.avatar = avatar }
        if let color { next.color = color }
        if let mood { next.mood = mood }
        next.updated = max(now, next.updated + 0.001)
        save(next, defaults: defaults)
        return next
    }

    @discardableResult
    public static func applyRemote(_ remote: FacePreferences, defaults: UserDefaults = .standard) -> Bool {
        let local = current(defaults: defaults)
        guard remote.updated > local.updated else { return false }
        save(remote, defaults: defaults)
        return true
    }
}
