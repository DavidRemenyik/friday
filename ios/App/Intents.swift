import AppIntents
import FridayChat
import Foundation

struct AskFridayIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Friday"
    static let description = IntentDescription("Opens Friday and asks her a question in a new chat.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask Friday?")
    var text: String

    @Dependency private var session: Session

    @MainActor
    func perform() async throws -> some IntentResult {
        var link = URLComponents(string: "friday://ask")!
        link.queryItems = [URLQueryItem(name: "text", value: text)]
        session.handle(link.url!)
        return .result()
    }
}

struct TalkToFridayIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Friday"
    static let description = IntentDescription("Opens Friday ready to talk.")
    static let supportedModes: IntentModes = .foreground

    @Dependency private var session: Session

    @MainActor
    func perform() async throws -> some IntentResult {
        session.wantsVoice = true
        return .result()
    }
}

struct RememberIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Friday's memory"
    static let description = IntentDescription("Saves a note to Friday's memory without opening the app.")

    @Parameter(title: "Note", requestValueDialog: "What should Friday remember?")
    var text: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await ContextClient(account: Tokens()).tool("friday_remember", ["text": text])
        return .result(dialog: "Saved. Friday will remember that.")
    }
}

struct FridayShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskFridayIntent(), phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question"],
                    shortTitle: "Ask Friday", systemImageName: "bubble.left")
        AppShortcut(intent: TalkToFridayIntent(), phrases: ["Talk to \(.applicationName)", "Start talking to \(.applicationName)"],
                    shortTitle: "Talk to Friday", systemImageName: "waveform")
        AppShortcut(intent: RememberIntent(), phrases: ["Add to \(.applicationName)'s memory", "Remember this with \(.applicationName)"],
                    shortTitle: "Add to memory", systemImageName: "brain")
    }
}
