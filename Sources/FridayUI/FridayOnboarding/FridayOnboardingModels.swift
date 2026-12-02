import AppKit
import AudioToolbox
import AVFoundation
import Combine
import CoreAudio
import SwiftUI

public enum FridayOnboardingFilmKind: String, CaseIterable, Identifiable, Sendable {
    case intro
    case paywall
    case drive
    case spatial

    public var id: String { rawValue }

    public var envKey: String {
        "FRIDAY_ONBOARDING_\(rawValue.uppercased())_FILM"
    }
}

public enum FridaySpatialStrokePhase: Equatable, Sendable {
    case none
    case drawing(progress: Double)
    case holding
    case completing(progress: Double)

    public static let loopDuration: Double = 5.0
    public static let drawStart: Double = 1.00
    public static let holdStart: Double = 2.80
    public static let completeStart: Double = 4.13

    public static func phase(at seconds: Double) -> FridaySpatialStrokePhase {
        guard seconds.isFinite else { return .none }
        let mod = seconds.truncatingRemainder(dividingBy: loopDuration)
        let t = mod < 0 ? mod + loopDuration : mod
        if t < drawStart {
            return .none
        } else if t < holdStart {
            return .drawing(progress: (t - drawStart) / (holdStart - drawStart))
        } else if t < completeStart {
            return .holding
        } else {
            return .completing(progress: (t - completeStart) / (loopDuration - completeStart))
        }
    }
}

public enum FridayOnboardingVariant: String, CaseIterable, Identifiable, Sendable {
    case animation
    case hologram

    public static let `default`: FridayOnboardingVariant = .hologram

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .animation: return "Animation"
        case .hologram: return "Hologram"
        }
    }

    public init(parsing raw: String?) {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let matched = FridayOnboardingVariant(rawValue: normalized) else {
            self = .default
            return
        }
        self = matched
    }

    public static func fromArguments(_ arguments: [String] = CommandLine.arguments) -> FridayOnboardingVariant {
        guard let idx = arguments.firstIndex(of: "--friday-variant"),
              idx + 1 < arguments.count else {
            return .default
        }
        return FridayOnboardingVariant(parsing: arguments[idx + 1])
    }

    public func filmURL(
        for kind: FridayOnboardingFilmKind,
        repo: URL = FridayAssetLoader.repositoryRoot(),
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        FridayAssetLoader.resolveOnboardingFilmURL(
            variant: self,
            kind: kind,
            repo: repo,
            bundle: bundle,
            environment: environment
        )
    }

    public var introFilmURL: URL? { filmURL(for: .intro) }
    public var paywallFilmURL: URL? { filmURL(for: .paywall) }
    public var driveFilmURL: URL? { filmURL(for: .drive) }
    public var spatialFilmURL: URL? { filmURL(for: .spatial) }

    public func cuesURL(
        repo: URL = FridayAssetLoader.repositoryRoot(),
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        FridayAssetLoader.resolveOnboardingCuesURL(
            variant: self,
            repo: repo,
            bundle: bundle,
            environment: environment
        )
    }

    public var cuesURL: URL? { cuesURL() }
}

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
    case readyToStart

    public var id: String { rawValue }
    public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

public enum FridayTutorialStep: String, CaseIterable, Identifiable, Sendable {
    case micCheck
    case speakerCheck
    case voiceHello
    case fridayInterview
    case fridayReveal
    case drawDemo
    case drawToAsk
    case fridayDrive
    case textMode
    case emailDraft
    case dictation
    case finale

    public var id: String { rawValue }
    public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public var shortLabel: String {
        switch self {
        case .micCheck: return "Mic"
        case .speakerCheck: return "Speaker"
        case .voiceHello: return "Voice"
        case .fridayInterview: return "Interview"
        case .fridayReveal: return "agents"
        case .drawDemo: return "Draw"
        case .drawToAsk: return "Circle"
        case .fridayDrive: return "Drive"
        case .textMode: return "Text"
        case .emailDraft: return "Email"
        case .dictation: return "Dictate"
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

public enum FridayNotchCardPhase: String, Equatable, Sendable {
    case signedOut
    case permissionIntro
    case permissionActive
    case readyForVideo
}

public enum FridayOnboardingStage: Equatable, Sendable {
    case preSignIn(FridayPreSignInStep)
    case notchPermissions
    case introVideo
    case tourInvite
    case tutorial(FridayTutorialStep)
    case paywallVideo
    case paywallPlans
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
    case readyToStart
    case notchPermissions
    case introVideo
    case tourInvite
    case micCheck
    case speakerCheck
    case voiceHello
    case fridayInterview
    case fridayReveal
    case drawDemo
    case drawToAsk
    case fridayDrive
    case textMode
    case emailDraft
    case dictation
    case finale
    case skipWinBack
    case paywallVideo
    case paywallPlans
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
        case .readyToStart: return "A10 Sign In"
        case .notchPermissions: return "B Permissions"
        case .introVideo: return "C Intro Video"
        case .tourInvite: return "D Tour Invite"
        case .micCheck: return "E1 Mic"
        case .speakerCheck: return "E2 Speaker"
        case .voiceHello: return "E3 Hello"
        case .fridayInterview: return "E4 Interview"
        case .fridayReveal: return "E4b Reveal"
        case .drawDemo: return "E5 Draw"
        case .drawToAsk: return "E6 Circle"
        case .fridayDrive: return "E7 Drive"
        case .textMode: return "E8 Text Mode"
        case .emailDraft: return "E9 Email"
        case .dictation: return "E10 Dictate"
        case .finale: return "E11 Finale"
        case .skipWinBack: return "F Win-Back"
        case .paywallVideo: return "G1 Pay Video"
        case .paywallPlans: return "G2 Paywall"
        case .completed: return "Done"
        }
    }

    public static var screenshotMatrix: [FridayJumpStep] {
        [
            .whatIsFriday, .whereFridayLives, .fridayGetsLost, .whereHeardAbout,
            .pickLanguage, .pickVoiceLanguage, .openFriday, .hatched,
            .skillSelection, .readyToStart, .notchPermissions, .introVideo,
            .tourInvite, .micCheck, .speakerCheck, .voiceHello,
            .fridayInterview, .fridayReveal, .drawDemo, .drawToAsk,
            .fridayDrive, .textMode, .emailDraft, .dictation,
            .finale, .skipWinBack, .paywallPlans
        ]
    }
}

public enum FridayCursorColorChoice: String, CaseIterable, Identifiable, Sendable {
    case red, blue, yellow, green

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .red: return "Red"
        case .blue: return "Blue"
        case .yellow: return "Yellow"
        case .green: return "Green"
        }
    }

    public var color: Color {
        switch self {
        case .red: return EyeColor.pink.color
        case .blue: return EyeColor.sky.color
        case .yellow: return EyeColor.amber.color
        case .green: return EyeColor.mint.color
        }
    }

    public var eyeColor: EyeColor {
        switch self {
        case .red: return .pink
        case .blue: return .sky
        case .yellow: return .amber
        case .green: return .mint
        }
    }

    public var softWash: Color {
        color.opacity(0.14)
    }

    public var hex: String {
        eyeColor.hex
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
    public let text: String

    public init(id: UUID = UUID(), fromFriday: Bool, text: String) {
        self.id = id
        self.fromFriday = fromFriday
        self.text = text
    }
}

public struct FridayDriveRow: Identifiable, Equatable, Sendable {
    public let id: String
    public var text: String
    public var done: Bool
}

public enum FridayDriveStatus: Equatable, Sendable {
    case idle
    case takingOver
    case typing(Int)
    case ticking(Int)
    case stoppedByEsc
    case stoppedByMouseMove
    case finished
}

public enum FridayPaywallInterval: String, CaseIterable, Identifiable, Sendable {
    case month, year
    public var id: String { rawValue }
    public var title: String { self == .month ? "Monthly" : "Yearly" }
}

public enum FridayPaywallPlanKey: String, CaseIterable, Identifiable, Sendable {
    case free, mini, pro, max
    public var id: String { rawValue }
}

public struct FridayPaywallPlan: Identifiable, Equatable, Sendable {
    public let key: FridayPaywallPlanKey
    public let name: String
    public let monthlyPrice: String
    public let yearlyPrice: String
    public let yearlyNote: String?
    public let subtitle: String
    public let badge: String?
    public let featuresHeading: String
    public let features: [String]
    public let ctaLabel: String
    public let welcomeReply: String

    public var id: String { key.rawValue }
}

public struct FridayTestimonial: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let handle: String
    public let quote: String
    public let assetName: String
}

public enum FridayOnboardingCatalog {
    public static let fallbackLanguages: [FridayAppLanguage] = [
        FridayAppLanguage(code: "en", native: "English", english: "English", rtl: false, voice: nil),
        FridayAppLanguage(code: "es", native: "Español", english: "Spanish", rtl: false, voice: "es"),
        FridayAppLanguage(code: "ar", native: "العربية", english: "Arabic", rtl: true, voice: "ar"),
        FridayAppLanguage(code: "pt-BR", native: "Português (Brasil)", english: "Portuguese (Brazil)", rtl: false, voice: "pt"),
        FridayAppLanguage(code: "hi", native: "हिन्दी", english: "Hindi", rtl: false, voice: "hi"),
        FridayAppLanguage(code: "fr", native: "Français", english: "French", rtl: false, voice: "fr"),
        FridayAppLanguage(code: "de", native: "Deutsch", english: "German", rtl: false, voice: "de"),
        FridayAppLanguage(code: "ru", native: "Русский", english: "Russian", rtl: false, voice: "ru"),
        FridayAppLanguage(code: "ur", native: "اردو", english: "Urdu", rtl: true, voice: "ur"),
        FridayAppLanguage(code: "it", native: "Italiano", english: "Italian", rtl: false, voice: "it"),
        FridayAppLanguage(code: "zh-Hans", native: "简体中文", english: "Chinese (Simplified)", rtl: false, voice: "zh-Hans"),
        FridayAppLanguage(code: "nl", native: "Nederlands", english: "Dutch", rtl: false, voice: "nl"),
        FridayAppLanguage(code: "tr", native: "Türkçe", english: "Turkish", rtl: false, voice: "tr"),
        FridayAppLanguage(code: "id", native: "Bahasa Indonesia", english: "Indonesian", rtl: false, voice: "id"),
        FridayAppLanguage(code: "ko", native: "한국어", english: "Korean", rtl: false, voice: "ko"),
        FridayAppLanguage(code: "ja", native: "日本語", english: "Japanese", rtl: false, voice: "ja"),
        FridayAppLanguage(code: "pl", native: "Polski", english: "Polish", rtl: false, voice: "pl"),
        FridayAppLanguage(code: "he", native: "עברית", english: "Hebrew", rtl: true, voice: "he"),
    ]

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
        FridayHermesSkill(id: "claude-code", displayName: "Claude Code", subtitle: "Delegate coding, features, and PRs", category: "Developer", assetName: "claude-logo", fallbackSymbol: "terminal.fill", preselected: true),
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

    public static let drawDemoPrompts: [String] = [
        "Explain what's on my screen",
        "Show me a heart in 3D",
        "Open the Bitcoin paper and draw on it",
        "Quiz me on the periodic table",
        "Help me think something through",
        "Test me on what's on my screen",
        "What's happening in the world today?",
    ]

    public static let interviewQuestions: [String] = [
        "So, I'm Friday! I'm here to help you make things, learn things, start a business, whatever you're going for. I'm totally just curious, I have four quick questions. What are you working on these days? What's your story?",
        "That's awesome. What's the one part of your week that eats the most time or feels the most annoying right now?",
        "Got it. What apps or tools are you living in most of the day on this Mac?",
        "Last one: if you had a tiny crew of helpers running on your Mac while you work, what's the first thing you'd hand off?",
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

    public static let paywallPlans: [FridayPaywallPlan] = [
        FridayPaywallPlan(
            key: .free,
            name: "Free",
            monthlyPrice: "$0",
            yearlyPrice: "$0",
            yearlyNote: "Always free",
            subtitle: "For getting started",
            badge: nil,
            featuresHeading: "You get",
            features: [
                "Voice answers about your screen",
                "Drawn explanations on your screen",
                "Dictation in any app",
                "Free resets daily, paid plans monthly.",
            ],
            ctaLabel: "Continue on Free",
            welcomeReply: "You're on Free. Hold Right Option anytime to talk to me."
        ),
        FridayPaywallPlan(
            key: .mini,
            name: "Mini",
            monthlyPrice: "$8/mo",
            yearlyPrice: "$8/mo",
            yearlyNote: "Billed monthly.",
            subtitle: "More usage than Free",
            badge: nil,
            featuresHeading: "Everything in Free, plus:",
            features: [
                "Agents for quick research and writing",
                "Drawings when you need one",
                "Every drawing kept in your chat to replay",
                "Voice and agents, one monthly allowance",
            ],
            ctaLabel: "Get Friday Mini",
            welcomeReply: "(＾▽＾) welcome to mini! thank you for making me more powerful."
        ),
        FridayPaywallPlan(
            key: .pro,
            name: "Pro",
            monthlyPrice: "$20/mo",
            yearlyPrice: "$16/mo",
            yearlyNote: "billed annually ($192)",
            subtitle: "2.5x the usage of Mini, every month.",
            badge: "MOST POPULAR",
            featuresHeading: "Everything in Mini, plus:",
            features: [
                "Agents that research, write and build",
                "Drawings whenever you ask",
                "Custom connectors (MCP)",
                "Dictation stays unlimited",
            ],
            ctaLabel: "Get Friday Pro",
            welcomeReply: "(＾▽＾) welcome to pro! thank you for making me more powerful."
        ),
        FridayPaywallPlan(
            key: .max,
            name: "Max",
            monthlyPrice: "$100/mo",
            yearlyPrice: "$80/mo",
            yearlyNote: "billed annually ($960)",
            subtitle: "Big projects, day after day",
            badge: nil,
            featuresHeading: "Everything in Pro, plus:",
            features: [
                "5x the usage of Pro, every month",
                "More of everything in Pro",
                "Priority agent queues & long runs",
                "Unlimited dictation in any app",
            ],
            ctaLabel: "Get Friday Max",
            welcomeReply: "＼(^o^)／ welcome to max! thank you for making me extra powerful."
        ),
    ]

    public static let testimonials: [FridayTestimonial] = [
        FridayTestimonial(id: "note-1", name: "", handle: "", quote: "Having voice and screen context right in the notch makes every workflow faster.", assetName: ""),
        FridayTestimonial(id: "note-2", name: "", handle: "", quote: "Circling something on screen and getting a drawn answer right on top of it just clicks.", assetName: ""),
        FridayTestimonial(id: "note-3", name: "", handle: "", quote: "One tap to draft a reply right inside any text field saves dozens of context switches.", assetName: ""),
        FridayTestimonial(id: "note-4", name: "", handle: "", quote: "Local memory and daily summaries keep track of what I was working on without filing notes.", assetName: ""),
        FridayTestimonial(id: "note-5", name: "", handle: "", quote: "Background helpers that work on the side while I stay in my own windows feel natural.", assetName: ""),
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
    @Published public var variant: FridayOnboardingVariant = .default
    @Published public var stage: FridayOnboardingStage = .preSignIn(.whatIsFriday)

    @Published public var addedToDock = false
    @Published public var hoveredNotchDemo = false
    @Published public var pickedDiscoveryChannel: FridayDiscoveryChannel?
    @Published public var otherDiscoveryDetail = ""
    @Published public var languages: [FridayAppLanguage] = FridayOnboardingCatalog.fallbackLanguages
    @Published public var pickedAppLanguageCode = UserDefaults.standard.string(forKey: "appLanguage") ?? "en"
    @Published public var pickedVoiceLanguageCode = UserDefaults.standard.string(forKey: "voiceLanguage") ?? "auto"
    @Published public var voiceLanguageSearch = ""
    @Published public var pickedCursorColor: FridayCursorColorChoice = .blue
    @Published public var hatchCompleted = false
    @Published public var isHatchFlying = false
    @Published public var voicePickerVariant: FridayVoicePickerVariant = .slider
    @Published public var pickedVoiceID = UserDefaults.standard.string(forKey: "voice") ?? "Aoede"
    @Published public var selectedSkillIDs: Set<String> = Set(FridayOnboardingCatalog.skills.filter(\.preselected).map(\.id))
    @Published public var unavailableSkillIDs: Set<String> = []
    @Published public var isSignedIn = false
    @Published public var signedInFirstName = NSFullUserName().split(separator: " ").first.map(String.init) ?? "friend"
    @Published public var showGoogleWarningHelper = false
    @Published public var showKeychainHelper = false
    @Published public var signInError: String?

    @Published public var notchCardPhase: FridayNotchCardPhase = .permissionIntro
    @Published public var activePermissionStep: FridayPermissionStepKind = .microphone
    @Published public var grantedPermissions: Set<FridayPermissionStepKind> = []
    @Published public var screenRecordingNeedsReopen = false
    @Published public var showPermissionGuide = false
    @Published public var guideDragCompleted = false

    @Published public var videoSkipped = false
    @Published public var videoCueBanner: String?
    @Published public var videoProgress: Double = 0
    @Published public var introVideoTimeSeconds: Double = 0
    @Published public var showVideoSkipHint = true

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
    @Published public var selectedMicName = "MacBook Pro Microphone"
    @Published public var availableMicNames = ["MacBook Pro Microphone", "System Default"]

    @Published public var speakerVolumePercent: Int = 0
    @Published public var speakerConfirmed = false

    @Published public var voiceHelloState: String = "waiting"
    @Published public var voiceHelloTyped = ""
    @Published public var voiceHelloUseTyping = false
    @Published public var voiceHelloReply = ""

    @Published public var interviewQuestionIndex = 0
    @Published public var interviewTranscript: [FridayInterviewLine] = [
        FridayInterviewLine(fromFriday: true, text: FridayOnboardingCatalog.interviewQuestions[0])
    ]
    @Published public var interviewInput = ""
    @Published public var interviewUseTyping = true
    @Published public var interviewDone = false
    private var interviewSaved = false
    @Published public var starterAgents: [FridayStarterAgent] = FridayOnboardingCatalog.defaultStarterAgents

    @Published public var drawDemoRan = false
    @Published public var activeDrawPrompt = "Explain what's on my screen"
    @Published public var drawDemoProgress: Double = 0

    @Published public var lassoPoints: [CGPoint] = []
    @Published public var lassoCompleted = false
    @Published public var lassoAnswer = ""

    @Published public var driveStatus: FridayDriveStatus = .idle
    @Published public var driveRows: [FridayDriveRow] = []
    @Published public var driveCaption = ""
    @Published public var driveCursorPos: CGPoint = CGPoint(x: 420, y: 80)

    @Published public var textModeNotchOpen = false
    @Published public var textModeInput = ""
    @Published public var textModeReply = ""
    @Published public var textModeCompleted = false

    @Published public var emailDraftText = ""
    @Published public var emailDraftRunning = false
    @Published public var emailDraftCompleted = false

    @Published public var dictationText = ""
    @Published public var dictationRunning = false
    @Published public var dictationCompleted = false

    @Published public var finaleDrawingShown = false
    @Published public var homeTourActive = false
    @Published public var homeTourBeatIndex = 0

    @Published public var paywallInterval: FridayPaywallInterval = .year
    @Published public var paywallComparingPlans = false
    @Published public var selectedPlanKey: FridayPaywallPlanKey?
    @Published public var paywallConfirmation: String?

    @Published public var cleanCaptureMode = false
    @Published public var showStepJumper = true

    public var onPlaySound: ((String) -> Void)?
    public var onToggleTourMusic: ((Bool) -> Void)?
    public var onPreviewVoice: ((FridayVoiceOption) -> Void)?
    public var onStartLiveVoice: ((String?) -> Void)?
    public var onStopLiveVoice: (() -> Void)?
    public var onInterviewSpeak: ((String) -> Void)?
    public var onInterviewFinished: (([(question: String, answer: String)]) -> Void)?
    public var onPlanChosen: ((String) -> Void)?
    public var onDiscoveryPicked: ((String, String?) -> Void)?
    public var onSkillsChosen: (([String]) -> Void)?

    public var activeVoiceTutorialStep: FridayTutorialStep? {
        guard case .tutorial(let step) = stage else { return nil }
        switch step {
        case .voiceHello, .fridayInterview, .drawDemo, .drawToAsk, .fridayDrive, .dictation:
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
        case .introVideo: return .introVideo
        case .tourInvite: return .tourInvite
        case .tutorial(let t): return FridayJumpStep(rawValue: t.rawValue) ?? .micCheck
        case .paywallVideo: return .paywallVideo
        case .paywallPlans: return .paywallPlans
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
        case .readyToStart: stage = .preSignIn(.readyToStart)
        case .notchPermissions:
            isSignedIn = true
            notchCardPhase = .permissionActive
            grantedPermissions = [.microphone]
            activePermissionStep = .screenRecording
            showPermissionGuide = true
            stage = .notchPermissions
        case .introVideo:
            videoProgress = 0.18
            videoCueBanner = "Demo cue: Launching “Your Welcome Website”"
            stage = .introVideo
        case .tourInvite:
            stage = .tourInvite
        case .micCheck: enterTutorial(.micCheck)
        case .speakerCheck: enterTutorial(.speakerCheck)
        case .voiceHello: enterTutorial(.voiceHello)
        case .fridayInterview:
            interviewSaved = false
            enterTutorial(.fridayInterview)
        case .fridayReveal:
            buildStarterCastFromInterview()
            enterTutorial(.fridayReveal)
        case .drawDemo: enterTutorial(.drawDemo)
        case .drawToAsk: enterTutorial(.drawToAsk)
        case .fridayDrive: enterTutorial(.fridayDrive)
        case .textMode: enterTutorial(.textMode)
        case .emailDraft: enterTutorial(.emailDraft)
        case .dictation: enterTutorial(.dictation)
        case .finale: enterTutorial(.finale)
        case .skipWinBack:
            enterTutorial(.voiceHello)
            showSkipWinBack = true
        case .paywallVideo:
            stage = .paywallVideo
        case .paywallPlans:
            stage = .paywallPlans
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

    public func completeLocalSignIn() {
        signInError = nil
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
                notchCardPhase = .readyForVideo
                stage = .introVideo
            }
        case .readyForVideo:
            showPermissionGuide = false
            stage = .introVideo
        }
    }

    public func finishIntroVideo(skipped: Bool) {
        videoSkipped = skipped
        if skipped { onPlaySound?("whoosh-1.wav") }
        stage = .tourInvite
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
        let all = FridayTutorialStep.allCases
        if let idx = all.firstIndex(of: current), idx + 1 < all.count {
            let next = all[idx + 1]
            if next == .fridayReveal {
                buildStarterCastFromInterview()
                onPlaySound?("home-reveal.wav")
            }
            enterTutorial(next)
        } else {
            onToggleTourMusic?(false)
            stage = .paywallVideo
        }
    }

    public func backTutorial() {
        guard case .tutorial(let current) = stage else { return }
        let all = FridayTutorialStep.allCases
        if let idx = all.firstIndex(of: current), idx > 0 {
            stage = .tutorial(all[idx - 1])
        }
    }

    public func confirmSkipTour() {
        showSkipWinBack = false
        skippedTour = true
        onToggleTourMusic?(false)
        onPlaySound?("whoosh-2.wav")
        stage = .paywallPlans
    }

    public func triggerOutOfTurnShortcutGuard() {
        outOfTurnNotice = "sorry, let me finish the tour first. you can send this right after!"
        onPlaySound?("nope-1.wav")
    }

    public func submitVoiceHello(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = trimmed.isEmpty ? "Hi, my name is \(signedInFirstName)" : trimmed
        voiceHelloTyped = spoken
        voiceHelloState = "thinking"
        onPlaySound?("friday-text-send.wav")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.voiceHelloState = "speaking"
            self.voiceHelloReply = "Hey \(self.signedInFirstName)! Awesome hearing you — I'm right here whenever you hold the keys."
            self.onPlaySound?("friday-text-receive.wav")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                self?.voiceHelloState = "done"
                self?.completedTutorialSteps.insert(.voiceHello)
            }
        }
    }

    public func answeredInterviewPairs() -> [(question: String, answer: String)] {
        var pairs: [(question: String, answer: String)] = []
        var lastQuestion: String?
        for line in interviewTranscript {
            if line.fromFriday {
                lastQuestion = line.text
            } else if let q = lastQuestion {
                pairs.append((question: q, answer: line.text))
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
        interviewQuestionIndex += 1
        if interviewQuestionIndex < FridayOnboardingCatalog.interviewQuestions.count {
            let nextQ = FridayOnboardingCatalog.interviewQuestions[interviewQuestionIndex]
            interviewTranscript.append(FridayInterviewLine(fromFriday: true, text: nextQ))
            onPlaySound?("friday-text-receive.wav")
            onInterviewSpeak?(nextQ)
        } else {
            let firstUserTopic = interviewTranscript.first(where: { !$0.fromFriday })?.text ?? "what you're building"
            let shortTopic = String(firstUserTopic.prefix(48))
            interviewTranscript.append(FridayInterviewLine(
                fromFriday: true,
                text: "Nice, love that. Thanks for telling me about yourself, \(signedInFirstName), I really appreciate it. \(shortTopic) gives me a great starting point."
            ))
            interviewDone = true
            completedTutorialSteps.insert(.fridayInterview)
            buildStarterCastFromInterview()
            notifyInterviewSavedIfNeeded()
            onStopLiveVoice?()
            onPlaySound?("tada-1.wav")
        }
    }

    public func skipInterview() {
        notifyInterviewSavedIfNeeded()
        onStopLiveVoice?()
        interviewDone = true
        completedTutorialSteps.insert(.fridayInterview)
        buildStarterCastFromInterview()
        enterTutorial(.fridayReveal)
        onPlaySound?("home-reveal.wav")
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
        guard !textModeNotchOpen else { return }
        textModeNotchOpen = true
        onPlaySound?("friday-text-open.wav")
    }

    public func stopDriveDemo(reason: String) {
        if reason == "esc" {
            driveStatus = .stoppedByEsc
            driveCaption = "Okay, it's all yours. (Stopped by Esc)"
        } else {
            driveStatus = .stoppedByMouseMove
            driveCaption = "You moved the mouse — it's yours again."
        }
        completedTutorialSteps.insert(.fridayDrive)
        onPlaySound?("whoosh-1.wav")
    }

    public func choosePlan(_ key: FridayPaywallPlanKey) {
        selectedPlanKey = key
        if let plan = FridayOnboardingCatalog.paywallPlans.first(where: { $0.key == key }) {
            paywallConfirmation = plan.welcomeReply
        }
        onPlanChosen?(key.rawValue)
        onPlaySound?("tada-2.wav")
    }

    public func replayFromBeginning() {
        stage = .preSignIn(.whatIsFriday)
        addedToDock = false
        hoveredNotchDemo = false
        hatchCompleted = false
        isHatchFlying = false
        isSignedIn = false
        notchCardPhase = .permissionIntro
        activePermissionStep = .microphone
        showPermissionGuide = false
        videoSkipped = false
        introVideoTimeSeconds = 0
        videoProgress = 0
        completedTutorialSteps = []
        furthestTutorialStepIndex = 0
        showSkipWinBack = false
        skippedTour = false
        outOfTurnNotice = nil
        micConfirmed = false
        speakerConfirmed = false
        voiceHelloState = "waiting"
        voiceHelloReply = ""
        interviewQuestionIndex = 0
        interviewTranscript = [FridayInterviewLine(fromFriday: true, text: FridayOnboardingCatalog.interviewQuestions[0])]
        interviewDone = false
        interviewSaved = false
        drawDemoRan = false
        lassoPoints = []
        lassoCompleted = false
        driveStatus = .idle
        driveRows = []
        textModeNotchOpen = false
        textModeInput = ""
        textModeReply = ""
        textModeCompleted = false
        emailDraftText = ""
        emailDraftCompleted = false
        dictationText = ""
        dictationCompleted = false
        finaleDrawingShown = false
        homeTourActive = false
        homeTourBeatIndex = 0
        paywallConfirmation = nil
        selectedPlanKey = nil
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
        guard case .preSignIn(.skillSelection) = state.stage else { return false }
        state.advancePreSignIn()
        state.advancePreSignIn()
        guard case .notchPermissions = state.stage, state.isSignedIn else { return false }
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        guard case .introVideo = state.stage,
              state.grantedPermissions.contains(.microphone),
              state.grantedPermissions.contains(.screenRecording),
              state.grantedPermissions.contains(.accessibility) else { return false }
        state.finishIntroVideo(skipped: true)
        guard case .tourInvite = state.stage, state.videoSkipped else { return false }
        state.startWelcomeTour()
        guard case .tutorial(.micCheck) = state.stage else { return false }

        state.triggerOutOfTurnShortcutGuard()
        guard state.outOfTurnNotice?.contains("finish the tour first") == true else { return false }

        state.jump(to: .fridayInterview)
        state.submitInterviewAnswer("Building a macOS Swift code assistant")
        state.submitInterviewAnswer("Writing docs and PR reviews")
        state.submitInterviewAnswer("Xcode, Terminal, and Chrome")
        state.submitInterviewAnswer("Reviewing PRs automatically")
        guard state.interviewDone, state.starterAgents.count == 4,
              state.starterAgents.contains(where: { $0.name == "Research Buddy" }),
              state.starterAgents.contains(where: { $0.name == "Shippy" }) else { return false }

        state.jump(to: .fridayDrive)
        state.stopDriveDemo(reason: "esc")
        guard state.driveStatus == .stoppedByEsc else { return false }
        state.stopDriveDemo(reason: "mouse")
        guard state.driveStatus == .stoppedByMouseMove else { return false }

        state.jump(to: .skipWinBack)
        guard state.showSkipWinBack else { return false }
        state.confirmSkipTour()
        guard case .paywallPlans = state.stage, state.skippedTour, !state.showSkipWinBack else { return false }

        state.paywallInterval = .month
        state.paywallComparingPlans = true
        state.choosePlan(.pro)
        guard state.selectedPlanKey == .pro,
              state.paywallConfirmation?.contains("welcome to pro") == true else { return false }

        for step in FridayJumpStep.screenshotMatrix {
            state.jump(to: step)
            guard state.currentJumpStep == step else { return false }
        }

        let expectedMatrix: [FridayJumpStep] = [
            .whatIsFriday, .whereFridayLives, .fridayGetsLost, .whereHeardAbout,
            .pickLanguage, .pickVoiceLanguage, .openFriday, .hatched,
            .skillSelection, .readyToStart, .notchPermissions, .introVideo,
            .tourInvite, .micCheck, .speakerCheck, .voiceHello,
            .fridayInterview, .fridayReveal, .drawDemo, .drawToAsk,
            .fridayDrive, .textMode, .emailDraft, .dictation,
            .finale, .skipWinBack, .paywallPlans,
        ]
        guard FridayJumpStep.screenshotMatrix == expectedMatrix,
              FridayPreSignInStep.allCases.count == 10,
              FridayTutorialStep.allCases.count == 12 else { return false }

        let filmTestDir = FileManager.default.temporaryDirectory.appendingPathComponent("friday-film-resolve-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: filmTestDir) }
        let repoDir = filmTestDir.appendingPathComponent("repo", isDirectory: true)
        let bundleRoot = filmTestDir.appendingPathComponent("Fake.bundle", isDirectory: true)
        let bundleRes = bundleRoot.appendingPathComponent("Contents/Resources", isDirectory: true)
        try? FileManager.default.createDirectory(at: bundleRes, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>CFBundleIdentifier</key><string>com.friday.selftest.bundle</string>
            <key>CFBundleName</key><string>Fake</string>
            <key>CFBundlePackageType</key><string>BNDL</string>
        </dict></plist>
        """
        try? Data(plist.utf8).write(to: bundleRoot.appendingPathComponent("Contents/Info.plist"))
        guard let fakeBundle = Bundle(url: bundleRoot) else { return false }

        for variant in FridayOnboardingVariant.allCases {
            for kind in FridayOnboardingFilmKind.allCases {
                let envFilm = filmTestDir.appendingPathComponent("env-\(variant.rawValue)-\(kind.rawValue).mp4")
                let repoFilm = repoDir.appendingPathComponent("films-onboarding/renders/\(variant.rawValue)/\(kind.rawValue).mp4")
                let bundleFilm = bundleRes.appendingPathComponent("onboarding/\(variant.rawValue)/\(kind.rawValue).mp4")
                try? FileManager.default.createDirectory(at: repoFilm.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.createDirectory(at: bundleFilm.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data("env".utf8).write(to: envFilm)
                try? Data("repo".utf8).write(to: repoFilm)
                try? Data("bundle".utf8).write(to: bundleFilm)

                guard variant.filmURL(for: kind, repo: repoDir, bundle: fakeBundle, environment: [kind.envKey: envFilm.path]) == envFilm else { return false }
                guard variant.filmURL(for: kind, repo: repoDir, bundle: fakeBundle, environment: [:]) == repoFilm else { return false }
                try? FileManager.default.removeItem(at: repoFilm)
                guard variant.filmURL(for: kind, repo: repoDir, bundle: fakeBundle, environment: [:])?.standardizedFileURL == bundleFilm.standardizedFileURL else { return false }
            }
        }

        let sampleCursor = CGPoint(x: 240, y: 310)
        let sampleFilmOrigin = FridayIntroVideoSchedule.filmOrigin(forCursor: sampleCursor)
        guard sampleFilmOrigin.x == sampleCursor.x + 10,
              sampleFilmOrigin.y == sampleCursor.y + 18,
              FridayIntroVideoSchedule.floatingFilmSize == CGSize(width: 316, height: 180) else { return false }

        let islandRect = CGRect(x: 620, y: 860, width: 200, height: 34)
        let flightEnd = FridayOnboardingCoordinator.flightFrame(
            from: CGPoint(x: 720, y: 420),
            to: islandRect,
            progress: 1.0
        )
        guard islandRect.contains(CGPoint(x: flightEnd.midX, y: flightEnd.midY)) else { return false }

        let expectedTimes = [5.0, 36.0, 60.0, 67.0, 72.0, 85.0, 104.0, 110.0]
        guard FridayIntroVideoSchedule.cues.map(\.triggerTimeSeconds) == expectedTimes else { return false }
        guard FridayIntroVideoSchedule.pose(forTime: 0) == .heroCenter,
              FridayIntroVideoSchedule.pose(forTime: 36) == .bottomRight,
              FridayIntroVideoSchedule.pose(forTime: 60) == .bottomLeft,
              FridayIntroVideoSchedule.pose(forTime: 72) == .topLeft,
              FridayIntroVideoSchedule.pose(forTime: 104) == .bottomRight else { return false }

        let screenRect = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pipSize = NSSize(width: 330, height: 214)
        let origins = FridayVideoCornerPose.allCases.map { $0.panelOrigin(in: screenRect, panelSize: pipSize) }
        guard Set(origins.map { "\(Int($0.x)),\(Int($0.y))" }).count == FridayVideoCornerPose.allCases.count else { return false }
        for pt in origins {
            guard pt.x >= 0, pt.y >= 0, pt.x + pipSize.width <= screenRect.maxX, pt.y + pipSize.height <= screenRect.maxY else { return false }
        }

        state.cleanCaptureMode = true
        let director = FridayLiveDesktopDirector.shared
        director.reset(tearDownPanels: true)
        var launchedAgents: [String] = []
        let launchObs = NotificationCenter.default.addObserver(
            forName: .fridayAgentLaunch,
            object: nil,
            queue: nil
        ) { note in
            if let id = note.userInfo?["id"] as? String {
                launchedAgents.append(id)
            }
        }
        defer { NotificationCenter.default.removeObserver(launchObs) }
        director.syncToPlaybackTime(66.0, state: state, liveDesktopPanels: false)
        guard launchedAgents.isEmpty else { return false }
        director.syncToPlaybackTime(67.0, state: state, liveDesktopPanels: false)
        guard launchedAgents.count == 1 else { return false }
        director.syncToPlaybackTime(85.0, state: state, liveDesktopPanels: false)
        guard launchedAgents.count == 2 else { return false }
        director.syncToPlaybackTime(115.0, state: state, liveDesktopPanels: false)
        guard director.firedCueIDs.count == FridayIntroVideoSchedule.cues.count,
              director.activePose == .bottomRight,
              director.isShowingNotchDock,
              director.liveJobs.count == 2,
              director.liveJobs.contains(where: { $0.agentName == "Research Buddy" && $0.jobTitle == "SpaceX Competitor Report" }),
              director.liveJobs.contains(where: { $0.agentName == "Shippy" && $0.jobTitle == "Your Welcome Website" }),
              director.lastOpenedURL == FridayIntroVideoSchedule.gmailComposeURL else { return false }
        director.syncToPlaybackTime(116.0, state: state, liveDesktopPanels: false)
        guard director.firedCueIDs.count == FridayIntroVideoSchedule.cues.count else { return false }

        let scratchDir = FileManager.default.temporaryDirectory.appendingPathComponent("friday-welcome-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratchDir) }
        guard let htmlURL = FridayWelcomeSiteBuilder.buildWelcomePage(firstName: "Kristian", outputDirectory: scratchDir),
              let html = try? String(contentsOf: htmlURL, encoding: .utf8),
              html.contains("hello Kristian"),
              html.contains("100vh"),
              html.contains("you can use Friday with any app") else { return false }
        director.reset(tearDownPanels: true)

        state.replayFromBeginning()
        guard case .preSignIn(.whatIsFriday) = state.stage, !state.isSignedIn, state.completedTutorialSteps.isEmpty else { return false }
        return true
    }
}
