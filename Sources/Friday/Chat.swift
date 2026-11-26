import Foundation

@MainActor
final class Chat: ObservableObject {
    struct Message: Identifiable, Equatable {
        let id = UUID()
        let fromUser: Bool
        var text: String
    }

    static let shared = Chat()

    @Published private(set) var messages: [Message] = []
    @Published private(set) var replying = false
    @Published private(set) var actionText = ""

    private var contents: [JSON] = []
    private var queued: [String] = []
    private var lastUsed = Date.distantPast
    private var work: Task<Void, Never>?
    private static let freshAfter: TimeInterval = 30 * 60

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !replying && Date().timeIntervalSince(lastUsed) > Chat.freshAfter { newChat() }
        lastUsed = Date()
        messages.append(Message(fromUser: true, text: text))
        if replying { queued.append(text) } else { reply(to: text) }
    }

    func newChat() {
        work?.cancel()
        work = nil
        messages = []
        contents = []
        queued = []
        replying = false
        actionText = ""
    }

    private func reply(to text: String) {
        replying = true
        contents.append(["role": "user", "parts": [["text": text]]])
        let started = Date()
        work = Task { [weak self] in
            guard let self else { return }
            var actions: [String] = []
            var answer: String
            do {
                answer = try await self.run(actions: &actions)
            } catch is CancellationError {
                return
            } catch {
                answer = "Something went wrong: \(error.localizedDescription)"
                self.contents.removeLast()
            }
            Log.write("chat (\(Int(Date().timeIntervalSince(started) * 1000)) ms): user=\(text) | friday=\(answer.prefix(300))")
            self.messages.append(Message(fromUser: false, text: answer))
            self.replying = false
            self.actionText = ""
            self.lastUsed = Date()
            Task { await Memory.shared.learn(user: text, assistant: answer, actions: actions) }
            if !self.queued.isEmpty { self.reply(to: self.queued.removeFirst()) }
        }
    }

    static func selftest() async -> Bool {
        let chat = Chat()
        chat.send("What is seven times six? Then tell me which apps are open right now, in one short sentence.")
        await chat.work?.value
        let answer = chat.messages.last { !$0.fromUser }?.text ?? ""
        print("chat answer: \(answer)")
        return answer.contains("42") && !answer.hasPrefix("Something went wrong")
    }

    private func run(actions: inout [String]) async throws -> String {
        for _ in 1...16 {
            try Task.checkCancellation()
            let reply = try await Vertex.generate(model: Config.workerModel, body: [
                "systemInstruction": ["parts": [["text": Persona.instruction(chat: true)]]],
                "contents": contents,
                "tools": [["functionDeclarations": Tools.declarations(live: false)]],
            ])
            try Task.checkCancellation()
            guard let content = Vertex.content(of: reply), let parts = content["parts"] as? [JSON] else {
                throw FridayError("The chat model returned no content")
            }
            contents.append(content)
            let calls = parts.compactMap { $0["functionCall"] as? JSON }
            if calls.isEmpty { return Vertex.text(of: content) }
            var responses: [JSON] = []
            for call in calls {
                let name = (call["name"] as? String) ?? ""
                let arguments = (call["args"] as? JSON) ?? [:]
                let description = Tools.describe(name, arguments)
                actionText = description
                actions.append(description)
                Log.write("chat tool: \(name) \(String(data: encodeJSON(arguments), encoding: .utf8) ?? "")")
                var response: JSON = ["name": name, "response": await Tools.run(name, arguments)]
                if let id = call["id"] { response["id"] = id }
                responses.append(["functionResponse": response])
            }
            contents.append(["role": "user", "parts": responses])
        }
        throw FridayError("Stopped after 16 steps without an answer")
    }
}
