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

    public init() {}
}
