import AppKit
import SwiftUI

@MainActor
public enum FridayWindows {
    private static let windows = NSHashTable<NSWindow>.weakObjects()

    public static func include(_ window: NSWindow) {
        windows.add(window)
    }

    public static var visibleIDs: Set<CGWindowID> {
        Set(windows.allObjects.compactMap { window in
            window.isVisible && window.windowNumber > 0 ? CGWindowID(window.windowNumber) : nil
        })
    }
}

public enum AgentPhase: String, CaseIterable, Sendable {
    case idle        // no conversation open
    case connecting
    case listening   // session open, waiting for or hearing the user
    case thinking    // user finished, model has not started speaking
    case speaking
    case acting      // a tool or background task is running
    case error
}

public enum DropAction: String, CaseIterable, Sendable {
    case talk, chat, dashboard, today
}

public struct TodoItem: Identifiable, Equatable, Sendable {
    public let id: String
    public var text: String
    /// Where it came from, e.g. "Mail: Sara Berg" or "Conversation".
    public var source: String
    public var done: Bool

    public init(id: String, text: String, source: String, done: Bool = false) {
        self.id = id
        self.text = text
        self.source = source
        self.done = done
    }
}

public struct ChatLine: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var fromUser: Bool
    public var text: String

    public init(id: UUID = UUID(), fromUser: Bool, text: String) {
        self.id = id
        self.fromUser = fromUser
        self.text = text
    }
}

public struct OnboardingItem: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var detail: String
    public var done: Bool
    /// Button label, or nil when the row needs no button.
    public var actionTitle: String?

    public init(id: String, title: String, detail: String, done: Bool = false, actionTitle: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.done = done
        self.actionTitle = actionTitle
    }
}

public enum PromptKind: String, Codable, Equatable, Sendable {
    case agentQuestion
    case agentFinished
    case fridayQuestion
}

public enum PromptReplyMode: String, Codable, Equatable, Sendable {
    case direct
    case askFriday
}

public struct PromptOption: Identifiable, Codable, Equatable, Sendable {
    public var id: String { label }
    public let label: String
    public let description: String

    public init(label: String, description: String = "") {
        self.label = label
        self.description = description
    }
}

public struct PromptQuestion: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let header: String
    public let question: String
    public let options: [PromptOption]
    public let multiSelect: Bool

    public init(id: String, header: String, question: String, options: [PromptOption], multiSelect: Bool = false) {
        self.id = id
        self.header = header
        self.question = question
        self.options = options
        self.multiSelect = multiSelect
    }
}

public struct PromptAnswer: Codable, Equatable, Sendable {
    public var selected: [String]
    public var text: String

    public init(selected: [String] = [], text: String = "") {
        self.selected = selected
        self.text = text
    }
}

public struct IslandPromptItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: PromptKind
    public let agent: String
    public let sessionID: String
    public let sessionTitle: String
    public let cwd: String
    public let surface: String
    public let preview: String
    public let summary: String
    public let questions: [PromptQuestion]
    public let createdAt: Date

    public init(
        id: String,
        kind: PromptKind,
        agent: String,
        sessionID: String = "",
        sessionTitle: String = "",
        cwd: String = "",
        surface: String = "",
        preview: String,
        summary: String,
        questions: [PromptQuestion] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.agent = agent
        self.sessionID = sessionID
        self.sessionTitle = sessionTitle
        self.cwd = cwd
        self.surface = surface
        self.preview = preview
        self.summary = summary
        self.questions = questions
        self.createdAt = createdAt
    }

    public var isQuestion: Bool {
        kind == .agentQuestion || kind == .fridayQuestion
    }

    public var allowsAskFridayToggle: Bool {
        kind == .agentQuestion || kind == .agentFinished
    }

    public var sourceLabel: String {
        if kind == .fridayQuestion { return "Friday" }
        let trimmedTitle = sessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty { return "\(agent) · \(trimmedTitle)" }
        let project = cwd.isEmpty ? "" : URL(fileURLWithPath: cwd).lastPathComponent
        if !project.isEmpty { return "\(agent) · \(project)" }
        return agent
    }
}

public struct PromptSubmission: Equatable, Sendable {
    public let itemID: String
    public let mode: PromptReplyMode
    public let answers: [String: PromptAnswer]
    public let text: String

    public init(itemID: String, mode: PromptReplyMode, answers: [String: PromptAnswer] = [:], text: String = "") {
        self.itemID = itemID
        self.mode = mode
        self.answers = answers
        self.text = text
    }
}

public enum SubagentState: String, Codable, Equatable, Sendable {
    case working, question, result, problem
}

/// One handed-off task as its own face on the screen edge.
public struct SubagentCard: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var agent: String
    public var state: SubagentState
    public var summary: String
    public var questions: [PromptQuestion]

    public init(id: String, title: String, agent: String, state: SubagentState, summary: String, questions: [PromptQuestion] = []) {
        self.id = id
        self.title = title
        self.agent = agent
        self.state = state
        self.summary = summary
        self.questions = questions
    }
}

/// Single source of truth shared by the agent core (writer) and the UI (reader).
@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    @Published public var phase: AgentPhase = .idle
    /// Microphone level, 0...1, updated about 20 times per second while a session is open.
    @Published public var micLevel: Float = 0
    /// Level of the audio FRIDAY is playing, 0...1.
    @Published public var outLevel: Float = 0
    /// Latest line of transcript (what the user said or what FRIDAY is saying).
    @Published public var caption: String = ""
    @Published public var actionText: String = ""
    @Published public var errorText: String = ""
    /// True in hold-to-talk mode while the talk key is up: the conversation is open but Friday is not hearing the user.
    @Published public var micClosed: Bool = false
    /// First-run checklist; the island shows it while non-empty.
    @Published public var onboarding: [OnboardingItem] = []
    /// The checklist only takes over the drop while Friday is idle, so conversations stay visible.
    public var showsOnboarding: Bool { (!onboarding.isEmpty || onboardingCheer) && phase == .idle }
    /// The lesson shown in the lesson window once setup is done: tap, twice, dictate, hold, wake, stop, appearance.
    @Published public var onboardingLesson: String?
    /// The writing lessons are practised in the lesson window's message field.
    public var lessonNeedsField: Bool { ["tap", "twice", "dictate"].contains(onboardingLesson ?? "") }
    /// Counts gestures that do not belong to the current lesson, so the lesson can shake its instruction.
    @Published public var lessonMisses = 0
    @Published public var leftOptionDown = false
    @Published public var rightOptionDown = false
    public var wakePhrase = "Hey Friday"
    /// Brief happy eyes after the last gesture.
    @Published public var onboardingCheer = false
    @Published public var today: [TodoItem] = []
    /// A message Friday sent on her own; the drop shows a dot until it is opened.
    @Published public var nudge: String = ""
    /// Interactive agent notifications/questions and Friday ask_question cards shown by the eyes.
    @Published public var prompts: [IslandPromptItem] = []
    /// Tasks handed off to sub-agents; each shows as a second face away from the drop.
    @Published public var subagents: [SubagentCard] = []
    /// A full-screen video is playing on the drop's screen and the user chose to hide the idle eyes then.
    @Published public var fullScreenVideo = false

    /// The text chat, mirrored from the app so the drop can show it.
    @Published public var chat: [ChatLine] = []
    @Published public var chatReplying: Bool = false
    /// Reply text is arriving, so the drop hides its working pill.
    @Published public var chatStreaming: Bool = false
    @Published public var chatAction: String = ""
    /// True when "Use local models" (incognito/local mode) is currently active.
    @Published public var localMode: Bool = false
    /// Non-nil while local servers or models are starting/warming into memory.
    @Published public var localLoadingSince: Date? = nil
    /// Short status label shown while local models are loading.
    @Published public var localLoadingStatus: String = ""

    public var isLocalLoading: Bool {
        localMode && localLoadingSince != nil
    }

    public var perform: (DropAction) -> Void = { _ in }
    public var sendChat: (String) -> Void = { _ in }
    public var newChat: () -> Void = {}
    public var openChatWindow: () -> Void = {}
    /// Called with an OnboardingItem id when its button is pressed.
    public var onboardingAction: (String) -> Void = { _ in }
    /// Called with a TodoItem id when it is ticked or unticked.
    public var toggleTodo: (String) -> Void = { _ in }
    public var addTodo: (String) -> Void = { _ in }
    public var editTodo: (String, String) -> Void = { _, _ in }
    public var submitPrompt: (PromptSubmission) -> Void = { _ in }
    public var dismissPrompt: (String) -> Void = { _ in }
    public var markPromptInteracted: (String) -> Void = { _ in }
    /// Card id, answers per question id, free text: an answer to a question or the next instruction.
    public var replySubagent: (String, [String: PromptAnswer], String) -> Void = { _, _, _ in }
    public var dismissSubagent: (String) -> Void = { _ in }
    public var openSubagent: (String) -> Void = { _ in }

    public init() {}
}
