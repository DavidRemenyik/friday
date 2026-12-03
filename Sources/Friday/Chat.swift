import Combine
import Foundation
import FridayChat
import FridayUI

struct MacAccount: ChatAccount {
    let gatewayURL: URL
    let contextURL: URL

    @MainActor static var current: MacAccount? {
        guard let gateway = Config.gatewayURL, let context = Config.contextURL, Account.shared.isSignedIn else { return nil }
        return MacAccount(gatewayURL: gateway, contextURL: context)
    }

    func idToken() async throws -> String {
        try await Account.shared.idToken()
    }
}

struct MacTurns: TurnTransport {
    func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let snapshot = await Provider.shared.snapshot()
                    if snapshot.backend == .cloud && !snapshot.isLocal {
                        guard await Config.signedIn, let account = await MacAccount.current else {
                            throw FridayError("Sign in to Friday or add your own API key in Account.")
                        }
                        for try await event in TurnStream(account: account).events(model: model, body: body) { continuation.yield(event) }
                    } else {
                        guard let parsed = decodeJSON(body) else { throw FridayError("Invalid chat request") }
                        for try await event in Provider.streamEvents(snapshot: snapshot, model: model, body: parsed) {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

@MainActor
final class MacTools: ChatTools {
    func declarations() async -> [[String: Any]] {
        Tools.declarations(live: false)
    }

    func label(_ name: String, _ arguments: [String: Any]) -> String {
        Tools.describe(name, arguments)
    }

    func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] {
        Log.write("chat tool: \(name) \(String(data: encodeJSON(arguments), encoding: .utf8) ?? "")")
        return await Tools.run(name, arguments)
    }
}

@MainActor
final class Chat {
    static let shared = Chat()

    let engine: ChatEngine
    private var lastUsed = Date.distantPast
    private var learned: String?
    private var consolidatedChatID: String?
    private var recalledByChat: [String: Set<String>] = [:]
    private var preferComplexNextTurn = false
    private var watch: AnyCancellable?
    private static let freshAfter: TimeInterval = 30 * 60

    private init(folder: URL = Config.home.appendingPathComponent("chats")) {
        weak var box: Chat?
        engine = ChatEngine(folder: folder, turns: MacTurns(), tools: MacTools(), previews: MacAccount.current.map { PreviewClient(account: $0) },
                            context: { CloudContext.shared.enabled && !Provider.shared.usesLocal ? MacAccount.current.map { ContextClient(account: $0) } : nil },
                            persona: { box?.instructionWithRecall() ?? Persona.instruction(chat: true) })
        box = self
        watch = engine.$replying.removeDuplicates().dropFirst().filter { !$0 }.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.learn() }
    }

    private func instructionWithRecall() -> String {
        var base = Persona.instruction(chat: true)
        if preferComplexNextTurn {
            preferComplexNextTurn = false
            base += "\n\nThe user selected Complex mode in the mini chat for this message. Hand this task off to Friday Complex using hand_off_task with kind \"complex\" in the appropriate project folder unless they are only asking a quick question."
        }
        let chatID = engine.chat.id
        guard let latest = engine.chat.messages.last(where: { $0.role == .user })?.text, !latest.isEmpty else { return base }
        var seen = recalledByChat[chatID] ?? []
        let recalled = Memory.shared.passiveRecall(for: latest, excluding: &seen, limit: 3)
        recalledByChat[chatID] = seen
        return recalled.isEmpty ? base : base + "\n\n" + recalled
    }

    func send(_ text: String, fromIsland: Bool = false, preferComplex: Bool = false) {
        if fromIsland, !engine.replying, Date().timeIntervalSince(lastUsed) > Chat.freshAfter {
            consolidateCurrent()
            engine.newChat()
        }
        lastUsed = Date()
        preferComplexNextTurn = preferComplex
        engine.send(text)
    }

    func newChat() {
        Relay.shared.clearUnattended()
        consolidateCurrent()
        engine.newChat()
    }

    func consolidateCurrent() {
        let current = engine.chat
        guard current.id != consolidatedChatID, current.messages.contains(where: { $0.role == .friday && !$0.text.isEmpty }) else { return }
        consolidatedChatID = current.id
        recalledByChat[current.id] = nil
        let transcript = current.messages.map { msg in
            let who = msg.role == .user ? "User" : "Friday"
            return "\(who): \(msg.text)"
        }.joined(separator: "\n")
        Task { await Memory.shared.consolidate(transcript: transcript) }
    }

    private func learn() {
        lastUsed = Date()
        let messages = engine.chat.messages
        guard let reply = messages.last(where: { $0.role == .friday }), reply.id != learned,
              let asked = messages.last(where: { $0.role == .user && $0.at <= reply.at }) else { return }
        learned = reply.id
        Log.write("chat: user=\(asked.text) | friday=\(reply.text.prefix(300))")
        Task {
            await Memory.shared.learn(user: asked.text, assistant: reply.text, actions: reply.actions)
        }
    }

    static func selftest() async -> Bool {
        let chat = Chat(folder: Config.home.appendingPathComponent("chats-selftest"))
        chat.send("What is seven times six? Then tell me which apps are open right now, in one short sentence.")
        for await replying in chat.engine.$replying.values where !replying { break }
        let answer = chat.engine.chat.messages.last { $0.role == .friday }?.text ?? ""
        print("chat answer: \(answer)")
        if let failure = chat.engine.failure { print("chat failure: \(failure)") }
        let saved = chat.engine.summaries.contains { $0.id == chat.engine.chat.id }
        return answer.contains("42") && chat.engine.failure == nil && saved
    }
}

@MainActor
final class Relay: ObservableObject {
    static let shared = Relay()

    @Published private(set) var pending: [String] = []
    private(set) var unattendedChatID: String?
    private var relayWatch: AnyCancellable?

    var allowsUnattendedTakeOver: Bool {
        Config.relayAutomatic && unattendedChatID != nil && Chat.shared.engine.chat.id == unattendedChatID
    }

    func clearUnattended() {
        unattendedChatID = nil
    }

    func receive(_ text: String) {
        if Config.relayAutomatic {
            Log.write("relay: running a task from the phone")
            run(text, unattended: true)
        } else {
            Log.write("relay: a task from the phone waits for approval")
            pending.append(text)
            AppState.shared.nudge = "Your iPhone asks: \(text)"
        }
    }

    func approve(_ text: String) {
        dismiss(text)
        run(text, unattended: false)
    }

    func dismiss(_ text: String) {
        if let index = pending.firstIndex(of: text) { pending.remove(at: index) }
        if pending.isEmpty, AppState.shared.nudge.hasPrefix("Your iPhone asks:") { AppState.shared.nudge = "" }
    }

    private func run(_ text: String, unattended: Bool) {
        Chat.shared.newChat()
        let chatID = Chat.shared.engine.chat.id
        unattendedChatID = unattended ? chatID : nil
        let taskID = "relay-\(chatID)"
        AppState.shared.launchAgentEyes(id: taskID, name: "iPhone task")
        var sawReplying = false
        relayWatch?.cancel()
        relayWatch = Chat.shared.engine.$replying
            .receive(on: RunLoop.main)
            .sink { [weak self] replying in
                if replying {
                    sawReplying = true
                    return
                }
                guard sawReplying, Chat.shared.engine.chat.id == chatID else { return }
                self?.relayWatch?.cancel()
                self?.relayWatch = nil
                let reply = Chat.shared.engine.chat.messages.last(where: { $0.role != .user })?.text
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let summary = reply.isEmpty ? "Finished: \(text)" : reply
                let item = IslandPromptItem(
                    id: taskID,
                    kind: .agentFinished,
                    agent: "Relay",
                    sessionID: taskID,
                    sessionTitle: String(text.prefix(36)),
                    preview: String(summary.prefix(100)),
                    summary: summary
                )
                AppState.shared.upsertLocalAgentPrompt(item)
            }
        Chat.shared.send(text)
    }

    static func selftest() async -> Bool {
        let wasAuto = Config.relayAutomatic
        let prevDesk = TakeOver.shared.desk
        defer {
            Config.relayAutomatic = wasAuto
            TakeOver.shared.desk = prevDesk
            Relay.shared.clearUnattended()
        }
        Config.relayAutomatic = false
        Relay.shared.receive("Check Safari")
        guard Relay.shared.pending.contains("Check Safari"), !Relay.shared.allowsUnattendedTakeOver else { return false }
        Relay.shared.dismiss("Check Safari")
        Chat.shared.newChat()
        Config.relayAutomatic = true
        Relay.shared.unattendedChatID = Chat.shared.engine.chat.id
        guard Relay.shared.allowsUnattendedTakeOver else { return false }
        TakeOver.shared.desk = TakeOver.Desk(capture: { _, _ in nil }, act: { _, _ in [:] }, settle: {}, real: false)
        let result = await Tools.run("take_over", ["goal": "Check Safari"])
        guard (result["message"] as? String) == "I can't see the screen right now." else { return false }
        Config.relayAutomatic = false
        guard !Relay.shared.allowsUnattendedTakeOver else { return false }
        Config.relayAutomatic = true
        Chat.shared.newChat()
        return !Relay.shared.allowsUnattendedTakeOver
    }
}
