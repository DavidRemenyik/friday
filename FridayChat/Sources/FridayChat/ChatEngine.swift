import Foundation

@MainActor
public protocol ChatTools {
    func declarations() async -> [[String: Any]]
    func label(_ name: String, _ arguments: [String: Any]) -> String
    func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any]
}

@MainActor
public final class ContextTools: ChatTools {
    private let context: ContextClient
    private var cached: [[String: Any]] = []

    public init(context: ContextClient) {
        self.context = context
    }

    public func declarations() async -> [[String: Any]] {
        if !cached.isEmpty { return cached }
        cached = ((try? await context.tools()) ?? []).map { tool in
            var result: [String: Any] = ["name": tool["name"] ?? "", "description": tool["description"] ?? ""]
            let schema = tool["inputSchema"] as? [String: Any]
            let fields = schema?["properties"] as? [String: [String: Any]] ?? [:]
            if !fields.isEmpty {
                result["parameters"] = [
                    "type": "OBJECT",
                    "properties": fields.mapValues { ["type": "STRING", "description": $0["description"] ?? ""] },
                    "required": schema?["required"] ?? [String](),
                ]
            }
            return result
        }
        return cached
    }

    public func label(_ name: String, _ arguments: [String: Any]) -> String {
        switch name {
        case "friday_recall", "friday_core_memory": "Checking memory"
        case "friday_remember": "Saving to memory"
        case "friday_today": "Reading Today"
        case "friday_recent_activity", "friday_search_activity", "friday_snapshots": "Looking at what you did on the Mac"
        case "friday_chronicle": "Reading your days"
        case "friday_time_report": "Adding up your time"
        case "friday_wiki": "Opening the wiki"
        case "friday_about_me": "Reading your profile"
        default: "Working"
        }
    }

    public func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] {
        do {
            return try await context.tool(name, arguments.mapValues { "\($0)" })
        } catch {
            return ["status": "error", "message": error.localizedDescription]
        }
    }
}

@MainActor
public final class ChatEngine: ObservableObject {
    @Published public private(set) var summaries: [ChatSummary]
    @Published public private(set) var chat = Chat()
    @Published public private(set) var replying = false
    @Published public private(set) var action = ""
    @Published public var failure: String?

    private let turns: TurnTransport
    private let remote: () -> ContextClient?
    private let tools: ChatTools
    private let persona: () -> String
    private let model: String
    private var store: ChatStore
    private var work: Task<Void, Never>?
    public private(set) var replyID: String?
    private var pending = ""
    private var flushing: Task<Void, Never>?
    private var queued = false
    private var context: ContextClient? { remote() }

    public init(folder: URL, turns: TurnTransport, tools: ChatTools, model: String = "gemini-4-hydrogen",
                context: @escaping () -> ContextClient?, persona: @escaping () -> String) {
        self.turns = turns
        remote = context
        self.tools = tools
        self.persona = persona
        self.model = model
        store = ChatStore(folder: folder)
        summaries = store.summaries
    }

    public convenience init(account: ChatAccount, folder: URL, persona: @escaping () -> String) {
        let context = ContextClient(account: account)
        self.init(folder: folder, turns: TurnStream(account: account), tools: ContextTools(context: context), context: { context },
                  persona: persona)
    }

    public func send(_ text: String, images: [Data] = []) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !images.isEmpty else { return }
        chat.messages.append(ChatMessage(role: .user, text: text, images: images.map { $0.base64EncodedString() }))
        if chat.title.isEmpty { chat.title = String((text.isEmpty ? "Photo" : text).prefix(60)) }
        if replying {
            queued = true
            return
        }
        answer()
    }

    private func answer() {
        failure = nil
        let contents = contents()
        let reply = ChatMessage(role: .friday, text: "")
        chat.messages.append(reply)
        replyID = reply.id
        replying = true
        work = Task { await self.reply(contents) }
    }

    public func stop() {
        queued = false
        work?.cancel()
    }

    public func newChat() {
        guard !replying else { return }
        chat = Chat()
        failure = nil
    }

    public func open(_ id: String) async {
        guard !replying, id != chat.id else { return }
        failure = nil
        let local = store.chat(id)
        var opened = local ?? Chat()
        opened.id = id
        if local == nil, let summary = store.entries[id]?.summary {
            opened.title = summary.title
            opened.updated = summary.updated
        }
        chat = opened
        guard let remote = try? await context?.chat(id), chat.id == id, !replying else { return }
        let entry = store.entries[id]
        if entry?.dirty == true, let local {
            let merged = local.merged(with: remote)
            store.put(merged, base: remote.updated, dirty: true)
            chat = merged
            await push(merged)
        } else if local == nil || remote.updated != entry?.base {
            let adopted = remote.keepingImages(of: local)
            store.put(adopted, base: remote.updated, dirty: false)
            chat = adopted
            summaries = store.summaries
        }
    }

    public func record(_ messages: [ChatMessage], title: String) async {
        guard !messages.isEmpty else { return }
        var recorded = Chat()
        recorded.title = String(title.prefix(60))
        recorded.messages = messages
        recorded.updated = Date().timeIntervalSince1970
        store.put(recorded, base: nil, dirty: true)
        summaries = store.summaries
        if !replying { chat = recorded }
        await push(recorded)
    }

    public func delete(_ id: String) async {
        store.delete(id)
        summaries = store.summaries
        if chat.id == id { newChat() }
        try? await context?.delete(id)
    }

    public func refresh() async {
        guard let remote = try? await context?.chats() else { return }
        let listed = Set(remote.map(\.id))
        for summary in remote {
            let entry = store.entries[summary.id]
            if entry == nil || (entry?.dirty == false && entry?.summary != summary) { store.list(summary) }
        }
        for (id, entry) in store.entries where !listed.contains(id) {
            if entry.dirty, let unsent = store.chat(id) {
                await push(unsent)
            } else if id != chat.id {
                store.delete(id)
            }
        }
        for (id, entry) in store.entries where entry.dirty && listed.contains(id) {
            if let unsent = store.chat(id) { await push(unsent) }
        }
        summaries = store.summaries
    }

    private func content(_ message: ChatMessage) -> [String: Any] {
        var parts: [[String: Any]] = message.images.map { ["inlineData": ["mimeType": "image/jpeg", "data": $0]] }
        if !message.text.isEmpty { parts.append(["text": message.text]) }
        return ["role": message.role == .user ? "user" : "model", "parts": parts]
    }

    private func contents() -> [[String: Any]] {
        chat.messages.filter { !$0.text.isEmpty || !$0.images.isEmpty }.map(content)
    }

    private func write(_ piece: String) {
        pending += piece
        guard flushing == nil else { return }
        flushing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            self?.flush()
        }
    }

    private func flush() {
        flushing?.cancel()
        flushing = nil
        if !pending.isEmpty, let index = chat.messages.lastIndex(where: { $0.id == replyID }) {
            chat.messages[index].text += pending
        }
        pending = ""
    }

    private func reply(_ history: [[String: Any]]) async {
        var contents = history
        do {
            let declarations = await tools.declarations()
            for _ in 0..<8 {
                var request: [String: Any] = [
                    "systemInstruction": ["parts": [["text": persona()]]],
                    "contents": contents,
                    "generationConfig": ["thinkingConfig": ["thinkingLevel": "medium"]],
                ]
                if !declarations.isEmpty { request["tools"] = [["functionDeclarations": declarations]] }
                var parts: [[String: Any]] = []
                for try await event in turns.events(model: model, body: try JSONSerialization.data(withJSONObject: request)) {
                    guard let chunk = try JSONSerialization.jsonObject(with: event) as? [String: Any] else { continue }
                    if let error = chunk["error"] as? [String: Any] {
                        throw ChatError(error["message"] as? String ?? "The reply failed")
                    }
                    let candidate = (chunk["candidates"] as? [[String: Any]])?.first
                    let new = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
                    parts += new
                    for part in new where part["thought"] as? Bool != true {
                        if let piece = part["text"] as? String { write(piece) }
                    }
                }
                flush()
                guard !parts.isEmpty else { throw ChatError("Friday returned no answer") }
                contents.append(["role": "model", "parts": parts])
                let calls = parts.compactMap { $0["functionCall"] as? [String: Any] }
                if calls.isEmpty { break }
                var responses: [[String: Any]] = []
                for call in calls {
                    try Task.checkCancellation()
                    let name = call["name"] as? String ?? ""
                    action = tools.label(name, call["args"] as? [String: Any] ?? [:])
                    if let index = chat.messages.lastIndex(where: { $0.id == replyID }), chat.messages[index].actions.last != action {
                        chat.messages[index].actions.append(action)
                    }
                    var response: [String: Any] = ["name": name, "response": await tools.run(name, call["args"] as? [String: Any] ?? [:])]
                    if let id = call["id"] { response["id"] = id }
                    responses.append(["functionResponse": response])
                }
                contents.append(["role": "user", "parts": responses])
                action = ""
                if chat.messages.last(where: { $0.id == replyID })?.text.isEmpty == false { write("\n\n") }
            }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            failure = error.localizedDescription
        }
        flush()
        if let index = chat.messages.lastIndex(where: { $0.id == replyID }), chat.messages[index].text.isEmpty {
            chat.messages.remove(at: index)
        }
        replyID = nil
        action = ""
        replying = false
        chat.updated = Date().timeIntervalSince1970
        store.put(chat, base: store.entries[chat.id]?.base, dirty: true)
        summaries = store.summaries
        if queued {
            queued = false
            answer()
        } else {
            await push(chat)
        }
    }

    private func push(_ unsent: Chat) async {
        guard let context else { return }
        var unsent = unsent
        for _ in 0..<2 {
            do {
                try await context.save(unsent, base: store.entries[unsent.id]?.base)
                if store.chat(unsent.id) == unsent { store.put(unsent, base: unsent.updated, dirty: false) }
                break
            } catch let conflict as ContextClient.Conflict {
                unsent = unsent.merged(with: conflict.stored)
                unsent.updated = Date().timeIntervalSince1970
                store.put(unsent, base: conflict.stored.updated, dirty: true)
                if chat.id == unsent.id, !replying { chat = unsent }
            } catch {
                break
            }
        }
        summaries = store.summaries
    }
}
