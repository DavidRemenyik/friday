import SwiftUI

/// What the agent is doing right now. The island overlay renders one look per phase.
public enum AgentPhase: String, CaseIterable, Sendable {
    case idle        // no conversation open
    case connecting  // opening the Live session
    case listening   // session open, waiting for or hearing the user
    case thinking    // user finished, model has not started speaking
    case speaking    // model audio is playing
    case acting      // a tool or background task is running
    case error       // something failed; `errorText` says what
}

/// What the drop's hover buttons do.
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

/// One row of the first-run checklist. Ids: microphone, screen, accessibility, account, memory, lesson.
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
    /// Short description of the action in progress, e.g. "Opening Safari".
    @Published public var actionText: String = ""
    /// Number of background tasks still running.
    @Published public var runningTasks: Int = 0
    /// Human-readable error for the `error` phase.
    @Published public var errorText: String = ""
    /// True in hold-to-talk mode while the talk key is up: the conversation is open but Friday is not hearing the user.
    @Published public var micClosed: Bool = false
    /// First-run checklist; the island shows it while non-empty.
    @Published public var onboarding: [OnboardingItem] = []
    /// The checklist only takes over the drop while Friday is idle, so conversations stay visible.
    public var showsOnboarding: Bool { (!onboarding.isEmpty || !onboardingLesson.isEmpty) && phase == .idle }
    /// Lesson line under the checklist, e.g. "Hold the right ⌥ key and ask me anything".
    /// Right Option gestures still to try ("tap", "twice", "hold") once setup is done.
    @Published public var onboardingLesson: [String] = []
    @Published public var today: [TodoItem] = []
    /// A message Friday sent on her own; the drop shows a dot until it is opened.
    @Published public var nudge: String = ""

    /// The text chat, mirrored from the app so the drop can show it.
    @Published public var chat: [ChatLine] = []
    @Published public var chatReplying: Bool = false
    /// What the chat is doing while it replies, e.g. "Reading Safari".
    @Published public var chatAction: String = ""

    public var perform: (DropAction) -> Void = { _ in }
    public var sendChat: (String) -> Void = { _ in }
    public var newChat: () -> Void = {}
    /// Called with an OnboardingItem id when its button is pressed.
    public var onboardingAction: (String) -> Void = { _ in }
    /// Called with a TodoItem id when it is ticked or unticked.
    public var toggleTodo: (String) -> Void = { _ in }
    public var addTodo: (String) -> Void = { _ in }
    public var editTodo: (String, String) -> Void = { _, _ in }

    public init() {}
}
