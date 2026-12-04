import AppKit
import AudioToolbox
import AVFoundation
import Combine
import CoreAudio
import SwiftUI

public enum FridayPreSignInStep: String, CaseIterable, Identifiable, Sendable {
    case whatIsFriday
    case whereFridayLives
    case fridayGetsLost
    case whereHeardAbout
    case pickLanguage
    case pickVoiceLanguage
    case openFriday
    case hatched
    case skillSelection
    case subagents
    case readyToStart

    public var id: String { rawValue }
    public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

public enum FridayTutorialStep: String, CaseIterable, Identifiable, Sendable {
    case micCheck
    case speakerCheck
    case voiceHello
    case fridayInterview
    case drawDemo
    case drawHologram
    case drawToAsk
    case fridayDrive
    case textMode
    case emailDraft
    case dictation
    case editText
    case finale

    public var id: String { rawValue }
    public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public var shortLabel: String {
        switch self {
        case .micCheck: return "Mic"
        case .speakerCheck: return "Speaker"
        case .voiceHello: return "Voice"
        case .fridayInterview: return "Interview"
        case .drawDemo: return "Draw"
        case .drawHologram: return "Hologram"
        case .drawToAsk: return "Circle"
        case .fridayDrive: return "Drive"
        case .textMode: return "Text"
        case .emailDraft: return "Email"
        case .dictation: return "Dictate"
        case .editText: return "Edit"
        case .finale: return "Finale"
        }
    }
}

public enum FridayPermissionStepKind: String, CaseIterable, Identifiable, Sendable {
    case microphone
    case screenRecording
    case accessibility

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .microphone: return "Let me hear you"
        case .screenRecording: return "Let me see your screen"
        case .accessibility: return "I need accessibility permissions."
        }
    }

    public var shortName: String {
        switch self {
        case .microphone: return "Mic"
        case .screenRecording: return "Screen"
        case .accessibility: return "Accessibility"
        }
    }

    public var explanation: String {
        switch self {
        case .microphone:
            return "The microphone powers push-to-talk, HUD follow-up voice, and handoff capture. Nothing stays hot in the background unless you explicitly start it."
        case .screenRecording:
            return "I look at your screen when you ask, so I can point at things and draw on it."
        case .accessibility:
            return "Friday uses Accessibility to follow the focused app, attach to text inputs, and keep the companion feeling physically connected to your workflow."
        }
    }

    public var privacyLine: String {
        switch self {
        case .microphone: return "Only while you’re holding the shortcut."
        case .screenRecording: return "I only see your screen when you press the hotkey."
        case .accessibility: return "Needed for focus tracking and handoff, not background watching."
        }
    }

    public var actionTitle: String {
        switch self {
        case .microphone: return "Allow Microphone"
        case .screenRecording: return "Grant Screen Recording"
        case .accessibility: return "Grant Accessibility"
        }
    }

    public var readyMessage: String {
        switch self {
        case .microphone: return "Microphone is ready."
        case .screenRecording: return "Screen capture is ready."
        case .accessibility: return "Accessibility is ready."
        }
    }

    public var guideInstruction: String {
        switch self {
        case .microphone: return "I’m Friday — turn my toggle on above."
        case .screenRecording: return "I’m Friday — drag me into the list above."
        case .accessibility: return "Drag Friday into the Accessibility list."
        }
    }
}

public enum FridayModelPath: String, Sendable {
    case signIn, local, ownKey
}

public enum FridayNotchCardPhase: String, Equatable, Sendable {
    case signedOut
    case permissionIntro
    case permissionActive
    case ready
}

public enum FridayOnboardingStage: Equatable, Sendable {
    case preSignIn(FridayPreSignInStep)
    case notchPermissions
    case tourInvite
    case tutorial(FridayTutorialStep)
    case completed
}

public enum FridayJumpStep: String, CaseIterable, Identifiable, Sendable {
    case whatIsFriday
    case whereFridayLives
    case fridayGetsLost
    case whereHeardAbout
    case pickLanguage
    case pickVoiceLanguage
    case openFriday
    case hatched
    case skillSelection
    case subagents
    case readyToStart
    case notchPermissions
    case tourInvite
    case micCheck
    case speakerCheck
    case voiceHello
    case fridayInterview
    case drawDemo
    case drawHologram
    case drawToAsk
    case fridayDrive
    case textMode
    case emailDraft
    case dictation
    case editText
    case finale
    case skipWinBack
    case completed

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .whatIsFriday: return "A1 Welcome"
        case .whereFridayLives: return "A2 Notch"
        case .fridayGetsLost: return "A3 Dock"
        case .whereHeardAbout: return "A4 Source"
        case .pickLanguage: return "A5 App Lang"
        case .pickVoiceLanguage: return "A6 Voice Lang"
        case .openFriday: return "A7 Color"
        case .hatched: return "A8 Hatch+Voice"
        case .skillSelection: return "A9 Skills"
        case .subagents: return "A10 Sub-agents"
        case .readyToStart: return "A11 Sign In"
        case .notchPermissions: return "B Permissions"
        case .tourInvite: return "D Tour Invite"
        case .micCheck: return "E1 Mic"
        case .speakerCheck: return "E2 Speaker"
        case .voiceHello: return "E3 Hello"
        case .fridayInterview: return "E4 Interview"
        case .drawDemo: return "E5 Draw"
        case .drawHologram: return "E5b Hologram"
        case .drawToAsk: return "E6 Circle"
        case .fridayDrive: return "E7 Drive"
        case .textMode: return "E8 Text Mode"
        case .emailDraft: return "E9 Email"
        case .dictation: return "E10 Dictate"
        case .editText: return "E11 Edit"
        case .finale: return "E12 Finale"
        case .skipWinBack: return "F Win-Back"
        case .completed: return "Done"
        }
    }

    public static var screenshotMatrix: [FridayJumpStep] {
        [
            .whatIsFriday, .whereFridayLives, .fridayGetsLost, .whereHeardAbout,
            .pickLanguage, .pickVoiceLanguage, .openFriday, .hatched,
            .skillSelection, .subagents, .readyToStart, .notchPermissions,
            .tourInvite, .micCheck, .speakerCheck, .voiceHello,
            .fridayInterview, .drawDemo, .drawHologram, .drawToAsk,
            .fridayDrive, .textMode, .emailDraft, .dictation,
            .editText, .finale, .skipWinBack, .completed
        ]
    }
}

public enum FridayDiscoveryChannel: String, CaseIterable, Identifiable, Sendable {
    case instagramAd, instagram, youtubeAd, youtube, tiktok, xAd, x, linkedin, reddit, chatgpt, claude, google, friend, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .instagramAd: return "Instagram Ad"
        case .instagram: return "Instagram"
        case .youtubeAd: return "YouTube Ad"
        case .youtube: return "YouTube"
        case .tiktok: return "TikTok"
        case .xAd: return "X Ad"
        case .x: return "X"
        case .linkedin: return "LinkedIn"
        case .reddit: return "Reddit"
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .google: return "Google"
        case .friend: return "A friend"
        case .other: return "Other"
        }
    }

    public var assetName: String? {
        switch self {
        case .instagramAd, .instagram: return "instagram-logo"
        case .youtubeAd, .youtube: return "youtube-logo"
        case .tiktok: return "tiktok-logo"
        case .xAd, .x: return "x-logo"
        case .linkedin: return "linkedin-logo"
        case .reddit: return "reddit-logo"
        case .chatgpt: return "chatgpt-logo"
        case .claude: return "claude-logo"
        case .google: return "google-logo"
        case .friend, .other: return nil
        }
    }

    public var fallbackSymbol: String {
        switch self {
        case .instagramAd, .instagram: return "camera"
        case .youtubeAd, .youtube: return "play.rectangle.fill"
        case .tiktok: return "music.note"
        case .xAd, .x: return "xmark"
        case .linkedin: return "briefcase.fill"
        case .reddit: return "bubble.left.and.bubble.right.fill"
        case .chatgpt: return "sparkles"
        case .claude: return "sun.max.fill"
        case .google: return "magnifyingglass"
        case .friend: return "person.2.fill"
        case .other: return "ellipsis.circle"
        }
    }
}

public struct FridayAppLanguage: Identifiable, Codable, Equatable, Sendable {
    public let code: String
    public let native: String
    public let english: String
    public let rtl: Bool
    public let voice: String?
    public var id: String { code }
}

public enum FridayVoicePickerVariant: String, CaseIterable, Identifiable, Sendable {
    case slider, checklist
    public var id: String { rawValue }
}

public struct FridayVoiceOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let trait: String
    public let blurb: String

    public var previewURL: URL? {
        Bundle.module.url(forResource: id.lowercased(), withExtension: "m4a", subdirectory: "VoicePreviews")
    }
}

public struct FridayHermesSkill: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let subtitle: String
    public let category: String
    public let assetName: String?
    public let fallbackSymbol: String
    public let preselected: Bool
}

public struct FridayStarterAgent: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let role: String
    public let oneLiner: String
    public let greeting: String
    public let suggestedAsk: String
    public let accent: Color
    public let isPersonalized: Bool
    public let characterIndex: Int
}

public struct FridayInterviewLine: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let fromFriday: Bool
    public var text: String

    public init(id: UUID = UUID(), fromFriday: Bool, text: String) {
        self.id = id
        self.fromFriday = fromFriday
        self.text = text
    }
}

public enum FridayOnboardingCatalog {
    public static let liveLanguageCodes: [String] = [
        "en", "af", "ak", "sq", "am", "ar", "hy", "as", "az", "eu", "be",
        "bn", "bs", "bg", "my", "ca", "ceb", "zh-Hans", "zh-Hant", "hr", "cs", "da",
        "nl", "et", "fo", "fil", "fi", "fr", "gl", "ka", "de", "el", "gu",
        "ha", "he", "hi", "hu", "is", "id", "ga", "it", "ja", "kn", "kk",
        "km", "rw", "ko", "ku", "ky", "lo", "lv", "lt", "mk", "ms", "ml",
        "mt", "mi", "mr", "mn", "ne", "no", "or", "om", "ps", "fa", "pl",
        "pt-BR", "pt-PT", "pa", "qu", "ro", "rm", "ru", "sr", "sd", "si", "sk",
        "sl", "so", "st", "es", "sw", "sv", "tg", "ta", "te", "th", "tn",
        "tr", "tk", "uk", "ur", "uz", "vi", "cy", "fy", "wo", "yo", "zu",
    ]

    public static let languages: [FridayAppLanguage] = liveLanguageCodes.map { code in
        let english = Locale(identifier: "en").localizedString(forIdentifier: code) ?? code
        let native = Locale(identifier: code).localizedString(forIdentifier: code) ?? english
        return FridayAppLanguage(
            code: code,
            native: native.prefix(1).uppercased() + native.dropFirst(),
            english: english,
            rtl: Locale.Language(identifier: code).characterDirection == .rightToLeft,
            voice: code == "en" ? nil : code
        )
    }

    public static let voices: [FridayVoiceOption] = [
        FridayVoiceOption(id: "Aoede", name: "Aoede", trait: "Warm default", blurb: "Warm, clear, and easy to listen to."),
        FridayVoiceOption(id: "Kore", name: "Kore", trait: "Crisp", blurb: "Clean edges, direct pacing, and steady clarity."),
        FridayVoiceOption(id: "Leda", name: "Leda", trait: "Light & bright", blurb: "Light and expressive; keeps things moving."),
        FridayVoiceOption(id: "Puck", name: "Puck", trait: "Lively", blurb: "Upbeat and quick on its feet; great for momentum."),
        FridayVoiceOption(id: "Charon", name: "Charon", trait: "Calm & even", blurb: "Even-keeled and composed; grounded delivery."),
        FridayVoiceOption(id: "Fenrir", name: "Fenrir", trait: "Deep & steady", blurb: "Measured and resonant; clear and unhurried."),
    ]

    public static let skills: [FridayHermesSkill] = [
        FridayHermesSkill(id: "google-workspace", displayName: "Google Workspace", subtitle: "Gmail, Calendar, Drive, Docs & Sheets", category: "Productivity", assetName: "gmail-logo", fallbackSymbol: "envelope.fill", preselected: true),
        FridayHermesSkill(id: "apple-notes", displayName: "Apple Notes", subtitle: "Create, search, and edit Mac notes", category: "Productivity", assetName: "apple-notes-logo", fallbackSymbol: "note.text", preselected: true),
        FridayHermesSkill(id: "apple-reminders", displayName: "Apple Reminders", subtitle: "Add, list, and complete reminders", category: "Productivity", assetName: "apple-reminders-logo", fallbackSymbol: "checklist", preselected: true),
        FridayHermesSkill(id: "notion", displayName: "Notion", subtitle: "Pages, databases, blocks, and search", category: "Productivity", assetName: "notion-logo", fallbackSymbol: "doc.richtext", preselected: true),
        FridayHermesSkill(id: "obsidian", displayName: "Obsidian", subtitle: "Read, search, and edit vault notes", category: "Productivity", assetName: "obsidian-logo", fallbackSymbol: "diamond.fill", preselected: false),
        FridayHermesSkill(id: "airtable", displayName: "Airtable", subtitle: "Records CRUD, filters, and upserts", category: "Productivity", assetName: "airtable-logo", fallbackSymbol: "tablecells", preselected: false),
        FridayHermesSkill(id: "ocr-and-documents", displayName: "OCR & Documents", subtitle: "Extract text from PDFs and scans", category: "Productivity", assetName: nil, fallbackSymbol: "doc.text.viewfinder", preselected: true),
        FridayHermesSkill(id: "powerpoint", displayName: "PowerPoint", subtitle: "Create, read, and edit .pptx decks", category: "Productivity", assetName: "powerpoint-logo", fallbackSymbol: "rectangle.on.rectangle", preselected: false),
        FridayHermesSkill(id: "claude-code", displayName: "Claude Code", subtitle: "Its sessions show up in Friday", category: "Developer", assetName: "claude-logo", fallbackSymbol: "terminal.fill", preselected: true),
        FridayHermesSkill(id: "codex", displayName: "Codex", subtitle: "Delegate coding to Codex CLI", category: "Developer", assetName: "openai-logo", fallbackSymbol: "chevron.left.forwardslash.chevron.right", preselected: false),
        FridayHermesSkill(id: "linear", displayName: "Linear", subtitle: "Manage issues, projects, and teams", category: "Developer", assetName: "linear-logo", fallbackSymbol: "line.3.horizontal.decrease.circle", preselected: true),
        FridayHermesSkill(id: "github-pr-workflow", displayName: "GitHub PR Workflow", subtitle: "Branches, commits, PRs, CI, merges", category: "Developer", assetName: "github-logo", fallbackSymbol: "arrow.triangle.pull", preselected: true),
        FridayHermesSkill(id: "github-code-review", displayName: "GitHub Code Review", subtitle: "Review diffs and inline PR comments", category: "Developer", assetName: "github-logo", fallbackSymbol: "checkmark.seal", preselected: false),
        FridayHermesSkill(id: "github-issues", displayName: "GitHub Issues", subtitle: "Create, triage, label, assign issues", category: "Developer", assetName: "github-logo", fallbackSymbol: "exclamationmark.circle", preselected: false),
        FridayHermesSkill(id: "github-repo-management", displayName: "GitHub Repos", subtitle: "Clone, fork, remotes, and releases", category: "Developer", assetName: "github-logo", fallbackSymbol: "folder.badge.gearshape", preselected: false),
        FridayHermesSkill(id: "github-auth", displayName: "GitHub Auth", subtitle: "HTTPS tokens, SSH keys, gh login", category: "Developer", assetName: "github-logo", fallbackSymbol: "key.fill", preselected: false),
        FridayHermesSkill(id: "claude-design", displayName: "Claude Design", subtitle: "HTML prototypes, decks, and landings", category: "Creative", assetName: "claude-logo", fallbackSymbol: "paintbrush.pointed.fill", preselected: false),
        FridayHermesSkill(id: "excalidraw", displayName: "Excalidraw", subtitle: "Hand-drawn architecture diagrams", category: "Creative", assetName: "excalidraw-logo", fallbackSymbol: "scribble.variable", preselected: true),
        FridayHermesSkill(id: "blender", displayName: "Blender", subtitle: "3D geometry, materials, and rigging", category: "Creative", assetName: nil, fallbackSymbol: "cube.transparent", preselected: false),
        FridayHermesSkill(id: "imessage", displayName: "iMessage", subtitle: "Send and receive Messages on Mac", category: "Communication", assetName: "imessage-logo", fallbackSymbol: "message.fill", preselected: true),
        FridayHermesSkill(id: "findmy", displayName: "Find My", subtitle: "Track Apple devices and AirTags", category: "Communication", assetName: "findmy-logo", fallbackSymbol: "location.circle.fill", preselected: false),
        FridayHermesSkill(id: "maps", displayName: "Maps", subtitle: "Geocode, POIs, routes, and timezones", category: "Communication", assetName: nil, fallbackSymbol: "map.fill", preselected: false),
        FridayHermesSkill(id: "spotify", displayName: "Spotify", subtitle: "Play, search, queue, and playlists", category: "Media", assetName: "spotify-logo", fallbackSymbol: "music.note.list", preselected: true),
        FridayHermesSkill(id: "youtube-content", displayName: "YouTube", subtitle: "Transcripts to summaries and blogs", category: "Media", assetName: "youtube-logo", fallbackSymbol: "play.tv.fill", preselected: false),
        FridayHermesSkill(id: "polymarket", displayName: "Polymarket", subtitle: "Markets, prices, and orderbooks", category: "Media", assetName: "polymarket-logo", fallbackSymbol: "chart.line.uptrend.xyaxis", preselected: false),
    ]

    public static let defaultStarterAgents: [FridayStarterAgent] = [
        FridayStarterAgent(
            id: "research-buddy",
            name: "Research Buddy",
            role: "Researcher",
            oneLiner: "Digs into companies, markets, and competitors and hands you a tidy report.",
            greeting: "Hey! I'm Research Buddy. Point me at a company, a market, or a competitor and I'll come back with a tidy report.",
            suggestedAsk: "Research my top three competitors and what they charge",
            accent: Color(red: 0.145, green: 0.388, blue: 0.922),
            isPersonalized: false,
            characterIndex: 0
        ),
        FridayStarterAgent(
            id: "shippy",
            name: "Shippy",
            role: "Web builder",
            oneLiner: "Builds and ships websites and small web projects right on your Mac.",
            greeting: "Hey! I'm Shippy. Tell me what you want on the web and I'll build it and ship it, right here on your Mac.",
            suggestedAsk: "Build me a simple landing page for my idea",
            accent: Color(red: 0.937, green: 0.267, blue: 0.267),
            isPersonalized: false,
            characterIndex: 1
        ),
    ]

    public static let skipPills: [String] = [
        "Explain what's on my screen",
        "Show me a heart in 3D",
        "Please write a reply to this email",
        "Build me a simple landing page for my idea",
    ]
}

public enum FridaySystemAudio {
    public struct OutputState: Equatable, Sendable {
        public let percent: Int
        public let muted: Bool
        public init(percent: Int, muted: Bool) {
            self.percent = percent
            self.muted = muted
        }
    }

    public static func defaultOutputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    public static func readOutputVolume() -> OutputState? {
        guard let device = defaultOutputDevice() else { return nil }
        let muted = readMute(device: device) ?? false
        if let scalar = readScalar(device: device) {
            return OutputState(percent: Int((max(0, min(1, scalar)) * 100).rounded()), muted: muted)
        }
        return nil
    }

    @discardableResult
    public static func setOutputVolume(percent: Int, unmute: Bool = true) -> Bool {
        guard let device = defaultOutputDevice() else { return false }
        if unmute { _ = setMute(device: device, muted: false) }
        let scalar = Float32(max(0, min(100, percent))) / 100.0
        return setScalar(device: device, scalar: scalar)
    }

    @discardableResult
    public static func restoreOutputVolume(_ state: OutputState) -> Bool {
        guard let device = defaultOutputDevice() else { return false }
        let volOK = setScalar(device: device, scalar: Float32(max(0, min(100, state.percent))) / 100.0)
        _ = setMute(device: device, muted: state.muted)
        return volOK
    }

    private static func readMute(device: AudioDeviceID) -> Bool? {
        for element in [kAudioObjectPropertyElementMain, UInt32(1)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }
        return nil
    }

    private static func setMute(device: AudioDeviceID, muted: Bool) -> Bool {
        var value: UInt32 = muted ? 1 : 0
        var anySet = false
        for element in [kAudioObjectPropertyElementMain, UInt32(1), UInt32(2)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var settable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { continue }
            if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr {
                anySet = true
                if element == kAudioObjectPropertyElementMain { break }
            }
        }
        return anySet
    }

    private static func readScalar(device: AudioDeviceID) -> Float32? {
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &virtualAddress) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &virtualAddress, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }
        for element in [kAudioObjectPropertyElementMain, UInt32(1), UInt32(2)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }
        return nil
    }

    private static func setScalar(device: AudioDeviceID, scalar: Float32) -> Bool {
        var value = scalar
        let size = UInt32(MemoryLayout<Float32>.size)
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &virtualAddress) {
            var settable = DarwinBoolean(false)
            if AudioObjectIsPropertySettable(device, &virtualAddress, &settable) == noErr, settable.boolValue,
               AudioObjectSetPropertyData(device, &virtualAddress, 0, nil, size, &value) == noErr {
                return true
            }
        }
        var anySet = false
        for element in [kAudioObjectPropertyElementMain, UInt32(1), UInt32(2)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var settable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { continue }
            if AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr {
                anySet = true
                if element == kAudioObjectPropertyElementMain { break }
            }
        }
        return anySet
    }
}

@MainActor
public final class FridayOnboardingState: ObservableObject {
    @Published public var stage: FridayOnboardingStage = .preSignIn(.whatIsFriday)

    @Published public var addedToDock = false
    @Published public var pickedDiscoveryChannel: FridayDiscoveryChannel?
    @Published public var otherDiscoveryDetail = ""
    @Published public var pickedAppLanguageCode = UserDefaults.standard.string(forKey: "appLanguage") ?? "en"
    @Published public var pickedVoiceLanguageCode = UserDefaults.standard.string(forKey: "voiceLanguage") ?? "auto"
    @Published public var voiceLanguageSearch = ""
    @Published public var pickedCursorColor = EyeColor.current
    @Published public var hatchCompleted = false
    @Published public var isHatchFlying = false
    @Published public var voicePickerVariant: FridayVoicePickerVariant = .slider
    @Published public var pickedVoiceID = UserDefaults.standard.string(forKey: "voice") ?? "Aoede"
    @Published public var selectedSkillIDs: Set<String> = Set(FridayOnboardingCatalog.skills.filter(\.preselected).map(\.id))
    @Published public var unavailableSkillIDs: Set<String> = []
    @Published public var omoInstalled = false
    @Published public var omoInstalling = false
    @Published public var omoStatus = ""
    @Published public var isSignedIn = false
    @Published public var signedInFirstName = NSFullUserName().split(separator: " ").first.map(String.init) ?? "friend"
    @Published public var signInError: String?
    @Published public var waitingForModel: FridayModelPath?

    @Published public var notchCardPhase: FridayNotchCardPhase = .permissionIntro
    @Published public var activePermissionStep: FridayPermissionStepKind = .microphone
    @Published public var grantedPermissions: Set<FridayPermissionStepKind> = []
    @Published public var screenRecordingNeedsReopen = false
    @Published public var showPermissionGuide = false
    @Published public var guideDragCompleted = false

    @Published public var tourMusicMuted = false
    @Published public var completedTutorialSteps: Set<FridayTutorialStep> = []
    @Published public var furthestTutorialStepIndex = 0
    @Published public var showSkipWinBack = false
    @Published public var skippedTour = false
    @Published public var outOfTurnNotice: String?

    @Published public var isControlPressed = false
    @Published public var isOptionPressed = false
    @Published public var isCommandPressed = false
    @Published public var isShiftPressed = false

    @Published public var micLevel: Float = 0
    @Published public var micLevelsHistory: [Float] = Array(repeating: 0.08, count: 18)
    @Published public var micConfirmed = false
    private var micSpeechRun = 0
    @Published public var selectedMicName = "MacBook Pro Microphone"
    @Published public var availableMicNames = ["MacBook Pro Microphone", "System Default"]

    @Published public var speakerVolumePercent: Int = 0
    @Published public var speakerConfirmed = false

    @Published public var voiceHelloState: String = "waiting"
    @Published public var voiceHelloTyped = ""
    @Published public var voiceHelloUseTyping = false
    @Published public var voiceHelloReply = ""

    @Published public var interviewTranscript: [FridayInterviewLine] = []
    @Published public var interviewInput = ""
    @Published public var interviewUseTyping = true
    @Published public var interviewDone = false
    private var interviewSaved = false
    private var liveInterviewLines: [Bool: UUID] = [:]
    @Published public var starterAgents: [FridayStarterAgent] = FridayOnboardingCatalog.defaultStarterAgents





    @Published public var emailDraftText = ""

    @Published public var dictationText = ""
    @Published public var editText = FridayOnboardingState.editTextSample
    public static let editTextSample = "hey can u send me the goat pics"

    @Published public var finaleDrawingShown = false
    @Published public var homeTourActive = false
    @Published public var homeTourBeatIndex = 0


    @Published public var cleanCaptureMode = false
    @Published public var showStepJumper = true

    public var onPlaySound: ((String) -> Void)?
    public var onToggleTourMusic: ((Bool) -> Void)?
    public var onPreviewVoice: ((FridayVoiceOption) -> Void)?
    public var onStartLiveVoice: ((String?) -> Void)?
    public var onStopLiveVoice: (() -> Void)?
    public var onInterviewSpeak: ((String) -> Void)?
    public var onInterviewFinished: (([(question: String, answer: String)]) -> Void)?
    public var onDiscoveryPicked: ((String, String?) -> Void)?
    public var onSkillsChosen: (([String]) -> Void)?
    public var onInstallOmo: ((@escaping @MainActor (String) -> Void) async -> Bool)?
    public var onSkipOnboarding: (() -> Void)?
    public var onDockChosen: ((Bool) -> Void)?
    public var onModelPath: ((FridayModelPath) -> Void)?
    public var canTalk: (() -> Bool)?
    public var canDrive: (() -> Bool)?

    public var tutorialSteps: [FridayTutorialStep] {
        FridayTutorialStep.allCases.filter { $0 != .fridayDrive || canDrive?() == true }
    }

    public var activeVoiceTutorialStep: FridayTutorialStep? {
        guard case .tutorial(let step) = stage else { return nil }
        switch step {
        case .voiceHello, .fridayInterview, .drawDemo, .drawHologram, .drawToAsk, .fridayDrive, .dictation:
            return step
        default:
            return nil
        }
    }

    public init() {
        refreshSystemAudioDefaults()
    }

    public func refreshSystemAudioDefaults() {
        let micAuth = AVCaptureDevice.authorizationStatus(for: .audio)
        if micAuth == .authorized { grantedPermissions.insert(.microphone) }
        if CGPreflightScreenCaptureAccess() { grantedPermissions.insert(.screenRecording) }
        if AXIsProcessTrusted() { grantedPermissions.insert(.accessibility) }
    }

    public var currentJumpStep: FridayJumpStep {
        if showSkipWinBack { return .skipWinBack }
        switch stage {
        case .preSignIn(let s): return FridayJumpStep(rawValue: s.rawValue) ?? .whatIsFriday
        case .notchPermissions: return .notchPermissions
        case .tourInvite: return .tourInvite
        case .tutorial(let t): return FridayJumpStep(rawValue: t.rawValue) ?? .micCheck
        case .completed: return .completed
        }
    }

    public func jump(to step: FridayJumpStep) {
        showSkipWinBack = false
        showPermissionGuide = false
        homeTourActive = false
        outOfTurnNotice = nil
        switch step {
        case .whatIsFriday: stage = .preSignIn(.whatIsFriday)
        case .whereFridayLives: stage = .preSignIn(.whereFridayLives)
        case .fridayGetsLost: stage = .preSignIn(.fridayGetsLost)
        case .whereHeardAbout: stage = .preSignIn(.whereHeardAbout)
        case .pickLanguage: stage = .preSignIn(.pickLanguage)
        case .pickVoiceLanguage: stage = .preSignIn(.pickVoiceLanguage)
        case .openFriday: stage = .preSignIn(.openFriday)
        case .hatched:
            hatchCompleted = true
            stage = .preSignIn(.hatched)
        case .skillSelection: stage = .preSignIn(.skillSelection)
        case .subagents: stage = .preSignIn(.subagents)
        case .readyToStart: stage = .preSignIn(.readyToStart)
        case .notchPermissions:
            isSignedIn = true
            notchCardPhase = .permissionActive
            grantedPermissions = [.microphone]
            activePermissionStep = .screenRecording
            showPermissionGuide = true
            stage = .notchPermissions
        case .tourInvite:
            stage = .tourInvite
        case .micCheck: enterTutorial(.micCheck)
        case .speakerCheck: enterTutorial(.speakerCheck)
        case .voiceHello: enterTutorial(.voiceHello)
        case .fridayInterview:
            interviewSaved = false
            enterTutorial(.fridayInterview)
        case .drawDemo: enterTutorial(.drawDemo)
        case .drawHologram: enterTutorial(.drawHologram)
        case .drawToAsk: enterTutorial(.drawToAsk)
        case .fridayDrive: enterTutorial(.fridayDrive)
        case .textMode: enterTutorial(.textMode)
        case .emailDraft: enterTutorial(.emailDraft)
        case .dictation: enterTutorial(.dictation)
        case .editText: enterTutorial(.editText)
        case .finale: enterTutorial(.finale)
        case .skipWinBack:
            enterTutorial(.voiceHello)
            showSkipWinBack = true
        case .completed:
            stage = .completed
        }
    }

    public func enterTutorial(_ step: FridayTutorialStep) {
        furthestTutorialStepIndex = max(furthestTutorialStepIndex, step.index)
        stage = .tutorial(step)
    }

    public func advancePreSignIn() {
        guard case .preSignIn(let current) = stage else { return }
        if current == .whereHeardAbout, let channel = pickedDiscoveryChannel {
            let trimmed = otherDiscoveryDetail.trimmingCharacters(in: .whitespacesAndNewlines)
            onDiscoveryPicked?(channel.rawValue, channel == .other && !trimmed.isEmpty ? trimmed : nil)
        } else if current == .skillSelection {
            let chosen = selectedSkillIDs.subtracting(unavailableSkillIDs).sorted()
            onSkillsChosen?(chosen)
        }
        onPlaySound?("button-appear-1.wav")
        let all = FridayPreSignInStep.allCases
        if let idx = all.firstIndex(of: current), idx + 1 < all.count {
            let next = all[idx + 1]
            stage = .preSignIn(next)
            if next == .hatched {
                triggerHatchAnimation()
            }
        } else {
            completeLocalSignIn()
        }
    }

    public func skipOnboarding() {
        onStopLiveVoice?()
        onToggleTourMusic?(false)
        onSkipOnboarding?()
    }

    public func backPreSignIn() {
        guard case .preSignIn(let current) = stage else { return }
        let all = FridayPreSignInStep.allCases
        if let idx = all.firstIndex(of: current), idx > 0 {
            stage = .preSignIn(all[idx - 1])
        }
    }

    public func triggerHatchAnimation() {
        hatchCompleted = false
        isHatchFlying = true
        onPlaySound?("hatching.wav")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
            self?.isHatchFlying = false
            self?.hatchCompleted = true
        }
    }

    public func chooseModelPath(_ path: FridayModelPath) {
        guard let onModelPath else {
            completeLocalSignIn()
            return
        }
        signInError = nil
        waitingForModel = path
        onModelPath(path)
    }

    public func completeLocalSignIn() {
        signInError = nil
        waitingForModel = nil
        isSignedIn = true
        onPlaySound?("ding-1.wav")
        notchCardPhase = .permissionIntro
        activePermissionStep = .microphone
        stage = .notchPermissions
    }

    public func advancePermissionFlow(simulateGrant: Bool = true) {
        switch notchCardPhase {
        case .signedOut:
            isSignedIn = true
            notchCardPhase = .permissionIntro
        case .permissionIntro:
            notchCardPhase = .permissionActive
            activePermissionStep = .microphone
            showPermissionGuide = true
        case .permissionActive:
            if simulateGrant {
                grantedPermissions.insert(activePermissionStep)
                onPlaySound?("ding-1.wav")
            }
            if activePermissionStep == .microphone {
                activePermissionStep = .screenRecording
                showPermissionGuide = true
            } else if activePermissionStep == .screenRecording {
                activePermissionStep = .accessibility
                showPermissionGuide = true
            } else {
                showPermissionGuide = false
                notchCardPhase = .ready
                stage = .tourInvite
            }
        case .ready:
            showPermissionGuide = false
            stage = .tourInvite
        }
    }

    public func startWelcomeTour() {
        skippedTour = false
        showSkipWinBack = false
        onPlaySound?("gel-pop-1.wav")
        if !tourMusicMuted { onToggleTourMusic?(true) }
        enterTutorial(.micCheck)
    }

    public func completeCurrentTutorialStep(andAdvance: Bool = true) {
        guard case .tutorial(let current) = stage else { return }
        completedTutorialSteps.insert(current)
        onPlaySound?("ding-2.wav")
        if andAdvance {
            advanceTutorial()
        }
    }

    public func advanceTutorial() {
        guard case .tutorial(let current) = stage else { return }
        let all = tutorialSteps
        if let idx = all.firstIndex(of: current), idx + 1 < all.count {
            enterTutorial(all[idx + 1])
        } else {
            onToggleTourMusic?(false)
            stage = .completed
        }
    }

    public func backTutorial() {
        guard case .tutorial(let current) = stage else { return }
        let all = tutorialSteps
        if let idx = all.firstIndex(of: current), idx > 0 {
            stage = .tutorial(all[idx - 1])
        }
    }

    public func confirmSkipTour() {
        showSkipWinBack = false
        skippedTour = true
        onToggleTourMusic?(false)
        onPlaySound?("whoosh-2.wav")
        stage = .completed
    }

    public func triggerOutOfTurnShortcutGuard() {
        outOfTurnNotice = "sorry, let me finish the tour first. you can send this right after!"
        onPlaySound?("nope-1.wav")
    }

    public static func micNames(from devices: [String]) -> [String] {
        devices.filter { !$0.isEmpty && !$0.hasPrefix("CADefaultDeviceAggregate") }
    }

    public func noteMicLevel(_ level: Float) {
        var history = micLevelsHistory
        if history.count >= 18 { history.removeFirst() }
        history.append(level)
        micLevel = level
        micLevelsHistory = history
        micSpeechRun = level > 0.24 ? micSpeechRun + 1 : max(0, micSpeechRun - 1)
        if micSpeechRun >= 15 && !micConfirmed {
            micConfirmed = true
            completedTutorialSteps.insert(.micCheck)
        }
    }

    public func awaitVoiceHello(typed: String? = nil) {
        guard canTalk?() != false else {
            voiceHelloReply = "I can't answer yet. Sign in or turn on local models first."
            voiceHelloState = "done"
            completedTutorialSteps.insert(.voiceHello)
            return
        }
        voiceHelloState = "thinking"
        if let typed {
            voiceHelloTyped = typed
            onPlaySound?("friday-text-send.wav")
            onStartLiveVoice?("[App] The user typed this instead of speaking, answer it out loud: \(typed)")
        }
    }

    public func noteVoiceHello(heard: String, reply: String) {
        let reply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { return }
        let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        if !heard.isEmpty { voiceHelloTyped = heard }
        voiceHelloReply = reply
        voiceHelloState = "done"
        completedTutorialSteps.insert(.voiceHello)
    }

    public func answeredInterviewPairs() -> [(question: String, answer: String)] {
        var pairs: [(question: String, answer: String)] = []
        var lastQuestion: String?
        for line in interviewTranscript {
            if line.fromFriday {
                lastQuestion = line.text
            } else {
                pairs.append((question: lastQuestion ?? "", answer: line.text))
            }
        }
        return pairs
    }

    private func notifyInterviewSavedIfNeeded() {
        guard !interviewSaved else { return }
        let pairs = answeredInterviewPairs()
        guard !pairs.isEmpty else { return }
        interviewSaved = true
        onInterviewFinished?(pairs)
    }

    public func submitInterviewAnswer(_ answer: String) {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !interviewDone else { return }
        interviewTranscript.append(FridayInterviewLine(fromFriday: false, text: trimmed))
        interviewInput = ""
        onPlaySound?("friday-text-send.wav")
        onInterviewSpeak?(trimmed)
    }

    public func streamInterview(fromFriday: Bool, text: String) {
        guard stage == .tutorial(.fridayInterview), !interviewDone else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("[App]") else { return }
        if let id = liveInterviewLines[fromFriday], let index = interviewTranscript.firstIndex(where: { $0.id == id }) {
            interviewTranscript[index].text = text
            return
        }
        let line = FridayInterviewLine(fromFriday: fromFriday, text: text)
        liveInterviewLines[fromFriday] = line.id
        interviewTranscript.append(line)
        if fromFriday { onPlaySound?("friday-text-receive.wav") }
    }

    public func noteInterviewExchange(user: String, friday: String) {
        guard !interviewDone else { return }
        let user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        let friday = friday.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.isEmpty, !user.hasPrefix("[App]") {
            settleInterviewLine(fromFriday: false, text: user)
        }
        if !friday.isEmpty {
            settleInterviewLine(fromFriday: true, text: friday)
        }
        liveInterviewLines = [:]
    }

    private func settleInterviewLine(fromFriday: Bool, text: String) {
        if let id = liveInterviewLines[fromFriday], let index = interviewTranscript.firstIndex(where: { $0.id == id }) {
            interviewTranscript[index].text = text
            return
        }
        interviewTranscript.append(FridayInterviewLine(fromFriday: fromFriday, text: text))
        if fromFriday { onPlaySound?("friday-text-receive.wav") }
    }

    public func finishInterview() {
        guard !interviewDone, interviewTranscript.contains(where: { !$0.fromFriday }) else { return }
        interviewDone = true
        completedTutorialSteps.insert(.fridayInterview)
        buildStarterCastFromInterview()
        notifyInterviewSavedIfNeeded()
        onPlaySound?("tada-1.wav")
    }

    public func skipInterview() {
        notifyInterviewSavedIfNeeded()
        interviewDone = true
        onStopLiveVoice?()
        completedTutorialSteps.insert(.fridayInterview)
        enterTutorial(.drawDemo)
    }

    public func buildStarterCastFromInterview() {
        let joined = interviewTranscript.filter { !$0.fromFriday }.map(\.text).joined(separator: " ").lowercased()
        var custom: [FridayStarterAgent] = []
        if joined.contains("code") || joined.contains("app") || joined.contains("dev") || joined.contains("swift") {
            custom.append(FridayStarterAgent(
                id: "dev-copilot",
                name: "Patch",
                role: "Code & PR helper",
                oneLiner: "Reviews diffs, tracks issues, and keeps your local builds moving.",
                greeting: "Hey! I'm Patch. Point me at a repo or bug and I'll dig in.",
                suggestedAsk: "Review my latest branch changes and spot edge cases",
                accent: Color(red: 0.063, green: 0.725, blue: 0.506),
                isPersonalized: true,
                characterIndex: 2
            ))
        } else {
            custom.append(FridayStarterAgent(
                id: "daily-brief",
                name: "Sunny",
                role: "Daily organizer",
                oneLiner: "Turns messy notes, emails, and ideas into a clean plan every morning.",
                greeting: "Hey! I'm Sunny. Tell me what's on your plate and I'll line it up.",
                suggestedAsk: "Draft my morning priorities and clear my inbox noise",
                accent: Color(red: 0.063, green: 0.725, blue: 0.506),
                isPersonalized: true,
                characterIndex: 2
            ))
        }
        custom.append(FridayStarterAgent(
            id: "study-coach",
            name: "Spark",
            role: "Visual tutor",
            oneLiner: "Draws diagrams and step-by-step walkthroughs right over whatever you're learning.",
            greeting: "Hey! I'm Spark. Ask me how anything on your screen works.",
            suggestedAsk: "Walk me through the app I have open right now",
            accent: Color(red: 0.961, green: 0.620, blue: 0.043),
            isPersonalized: true,
            characterIndex: 3
        ))
        starterAgents = FridayOnboardingCatalog.defaultStarterAgents + custom
    }

    public func triggerTextModeDoubleTap() {
        guard stage == .tutorial(.textMode) else { return }
        completedTutorialSteps.insert(.textMode)
        onPlaySound?("friday-text-open.wav")
    }

    public func replayFromBeginning() {
        stage = .preSignIn(.whatIsFriday)
        addedToDock = false
        hatchCompleted = false
        isHatchFlying = false
        isSignedIn = false
        notchCardPhase = .permissionIntro
        activePermissionStep = .microphone
        showPermissionGuide = false
        completedTutorialSteps = []
        furthestTutorialStepIndex = 0
        showSkipWinBack = false
        skippedTour = false
        outOfTurnNotice = nil
        micConfirmed = false
        speakerConfirmed = false
        voiceHelloState = "waiting"
        voiceHelloReply = ""
        interviewTranscript = []
        liveInterviewLines = [:]
        micSpeechRun = 0
        interviewDone = false
        interviewSaved = false
        emailDraftText = ""
        dictationText = ""
        editText = Self.editTextSample
        finaleDrawingShown = false
        homeTourActive = false
        homeTourBeatIndex = 0
        onToggleTourMusic?(false)
    }

    public static func selftest() -> Bool {
        let state = FridayOnboardingState()
        guard case .preSignIn(.whatIsFriday) = state.stage else { return false }
        for expected in FridayPreSignInStep.allCases.dropFirst() {
            state.advancePreSignIn()
            guard case .preSignIn(let actual) = state.stage, actual == expected else { return false }
        }
        state.backPreSignIn()
        guard case .preSignIn(.subagents) = state.stage else { return false }
        state.advancePreSignIn()
        state.advancePreSignIn()
        guard case .notchPermissions = state.stage, state.isSignedIn else { return false }
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        guard case .tourInvite = state.stage,
              state.grantedPermissions.contains(.microphone),
              state.grantedPermissions.contains(.screenRecording),
              state.grantedPermissions.contains(.accessibility) else { return false }
        state.startWelcomeTour()
        guard case .tutorial(.micCheck) = state.stage else { return false }

        state.noteMicLevel(0.9)
        for _ in 0..<40 { state.noteMicLevel(0.08) }
        guard !state.micConfirmed else { return false }
        for _ in 0..<15 { state.noteMicLevel(0.5) }
        guard state.micConfirmed,
              micNames(from: ["CADefaultDeviceAggregate-1234-0", "MacBook Pro Microphone", ""]) == ["MacBook Pro Microphone"] else { return false }

        state.jump(to: .voiceHello)
        state.noteVoiceHello(heard: "hi", reply: "")
        guard state.voiceHelloState != "done" else { return false }
        state.noteVoiceHello(heard: "hi", reply: "Hello there")
        guard state.voiceHelloState == "done", state.voiceHelloReply == "Hello there" else { return false }

        state.jump(to: .micCheck)
        state.triggerOutOfTurnShortcutGuard()
        guard state.outOfTurnNotice?.contains("finish the tour first") == true else { return false }

        state.jump(to: .fridayInterview)
        state.submitInterviewAnswer("Building a macOS Swift code assistant")
        state.submitInterviewAnswer("Writing docs and PR reviews")
        state.submitInterviewAnswer("Xcode, Terminal, and Chrome")
        state.submitInterviewAnswer("Reviewing PRs automatically")
        state.finishInterview()
        guard state.interviewDone, state.starterAgents.count == 4,
              state.starterAgents.contains(where: { $0.name == "Research Buddy" }),
              state.starterAgents.contains(where: { $0.name == "Shippy" }) else { return false }

        state.jump(to: .readyToStart)
        var asked: FridayModelPath?
        state.onModelPath = { asked = $0 }
        state.chooseModelPath(.ownKey)
        guard asked == .ownKey, state.waitingForModel == .ownKey, case .preSignIn(.readyToStart) = state.stage else { return false }
        state.completeLocalSignIn()
        guard state.waitingForModel == nil, case .notchPermissions = state.stage else { return false }

        state.jump(to: .textMode)
        state.triggerTextModeDoubleTap()
        guard state.completedTutorialSteps.contains(.textMode) else { return false }

        state.jump(to: .skipWinBack)
        guard state.showSkipWinBack else { return false }
        state.confirmSkipTour()
        guard case .completed = state.stage, state.skippedTour, !state.showSkipWinBack else { return false }

        for step in FridayJumpStep.screenshotMatrix {
            state.jump(to: step)
            guard state.currentJumpStep == step else { return false }
        }

        let expectedMatrix: [FridayJumpStep] = [
            .whatIsFriday, .whereFridayLives, .fridayGetsLost, .whereHeardAbout,
            .pickLanguage, .pickVoiceLanguage, .openFriday, .hatched,
            .skillSelection, .subagents, .readyToStart, .notchPermissions,
            .tourInvite, .micCheck, .speakerCheck, .voiceHello,
            .fridayInterview, .drawDemo, .drawHologram, .drawToAsk,
            .fridayDrive, .textMode, .emailDraft, .dictation,
            .editText, .finale, .skipWinBack, .completed,
        ]
        guard FridayJumpStep.screenshotMatrix == expectedMatrix,
              FridayPreSignInStep.allCases.count == 11,
              FridayTutorialStep.allCases.count == 13 else { return false }

        let islandRect = CGRect(x: 620, y: 860, width: 200, height: 34)
        let flightEnd = FridayOnboardingCoordinator.flightFrame(
            from: CGPoint(x: 720, y: 420),
            to: islandRect,
            progress: 1.0
        )
        guard islandRect.contains(CGPoint(x: flightEnd.midX, y: flightEnd.midY)) else { return false }

        state.replayFromBeginning()
        guard case .preSignIn(.whatIsFriday) = state.stage, !state.isSignedIn, state.completedTutorialSteps.isEmpty else { return false }
        var skipped = false
        state.onSkipOnboarding = { skipped = true }
        state.skipOnboarding()
        return skipped
    }
}
