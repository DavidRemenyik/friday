import Foundation

public protocol TurnTransport: Sendable {
    func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error>
}

public struct TurnStream: TurnTransport {
    let account: ChatAccount
    let session: URLSession

    public init(account: ChatAccount, session: URLSession? = nil) {
        self.account = account
        self.session = session ?? account.session
    }

    public func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var turn: String?
                var last = 0
                var attempts = 0
                while true {
                    do {
                        let request: URLRequest
                        if let turn {
                            var resume = try await account.request(account.gatewayURL, "turns/\(turn)")
                            resume.url = URL(string: resume.url!.absoluteString + "?after=\(last)")
                            request = resume
                        } else {
                            let start = try JSONSerialization.data(withJSONObject: [
                                "model": model, "body": try JSONSerialization.jsonObject(with: body),
                            ])
                            request = try await account.request(account.gatewayURL, "turns", method: "POST", body: start)
                        }
                        let (bytes, response) = try await session.bytes(for: request)
                        if (response as? HTTPURLResponse)?.statusCode != 200 {
                            var data = Data()
                            for try await byte in bytes { data.append(byte) }
                            throw failure(data, response, "Friday") ?? ChatError("Friday did not answer")
                        }
                        var naming = false
                        for try await line in bytes.lines {
                            if line == "event: turn" {
                                naming = true
                            } else if line.hasPrefix("id: ") {
                                last = Int(line.dropFirst(4)) ?? last
                            } else if line.hasPrefix("data: ") {
                                let data = Data(line.dropFirst(6).utf8)
                                if naming {
                                    naming = false
                                    turn = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String
                                } else {
                                    attempts = 0
                                    continuation.yield(data)
                                }
                            }
                        }
                        continuation.finish()
                        return
                    } catch let error as URLError where error.code != .cancelled && turn != nil && attempts < 5 {
                        attempts += 1
                        try? await Task.sleep(nanoseconds: UInt64(attempts) * 400_000_000)
                        if Task.isCancelled {
                            continuation.finish(throwing: CancellationError())
                            return
                        }
                    } catch {
                        continuation.finish(throwing: error)
                        return
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

public struct ContextClient: Sendable {
    let account: ChatAccount
    let session: URLSession

    public struct Conflict: Error {
        public let stored: Chat
    }

    public init(account: ChatAccount, session: URLSession? = nil) {
        self.account = account
        self.session = session ?? account.session
    }

    private func send(_ path: String, method: String = "GET", body: Data? = nil) async throws -> (Data, URLResponse) {
        try await session.data(for: try await account.request(account.contextURL, "context/" + path, method: method, body: body))
    }

    private func checked(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        let (data, response) = try await send(path, method: method, body: body)
        if let error = failure(data, response, "Friday's context") { throw error }
        return data
    }

    public func chats() async throws -> [ChatSummary] {
        struct Reply: Decodable { let chats: [ChatSummary] }
        return try JSONDecoder().decode(Reply.self, from: try await checked("chats")).chats
    }

    public func chat(_ id: String) async throws -> Chat {
        try Self.decode(try await checked("chats/\(id)"), id: id)
    }

    public func save(_ chat: Chat, base: Double?) async throws {
        var stripped = chat
        for index in stripped.messages.indices {
            stripped.messages[index].images = []
            for file in stripped.messages[index].files.indices { stripped.messages[index].files[file].data = "" }
            for version in stripped.messages[index].versions.indices { stripped.messages[index].versions[version].images = [] }
        }
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(stripped)) as? [String: Any] ?? [:]
        object["id"] = nil
        if let base { object["base"] = base }
        let (data, response) = try await send("chats/\(chat.id)", method: "PUT", body: JSONSerialization.data(withJSONObject: object))
        if (response as? HTTPURLResponse)?.statusCode == 409,
           let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let stored = reply["chat"] {
            throw Conflict(stored: try Self.decode(JSONSerialization.data(withJSONObject: stored), id: chat.id))
        }
        if let error = failure(data, response, "Friday's context") { throw error }
    }

    public func delete(_ id: String) async throws {
        _ = try await checked("chats/\(id)", method: "DELETE")
    }

    public func task(_ text: String) async throws {
        _ = try await checked("task", method: "POST", body: JSONSerialization.data(withJSONObject: ["text": text]))
    }

    public func preferences() async throws -> FacePreferences? {
        let (data, response) = try await send("preferences")
        if (response as? HTTPURLResponse)?.statusCode == 404 { return nil }
        if let error = failure(data, response, "Friday's context") { throw error }
        return try JSONDecoder().decode(FacePreferences.self, from: data)
    }

    public func savePreferences(_ preferences: FacePreferences) async throws -> FacePreferences {
        struct Reply: Decodable { let preferences: FacePreferences }
        let body = try JSONEncoder().encode(preferences)
        let data = try await checked("preferences", method: "PUT", body: body)
        return try JSONDecoder().decode(Reply.self, from: data).preferences
    }

    public func tools() async throws -> [[String: Any]] {
        let reply = try JSONSerialization.jsonObject(with: try await checked("tool")) as? [String: Any]
        return reply?["tools"] as? [[String: Any]] ?? []
    }

    public func tool(_ name: String, _ arguments: [String: String] = [:]) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: ["name": name, "arguments": arguments])
        return try JSONSerialization.jsonObject(with: try await checked("tool", method: "POST", body: body)) as? [String: Any] ?? [:]
    }

    public func events() async throws -> [AgentEventItem] {
        let data = try await checked("events")
        struct Reply: Decodable { let events: [AgentEventItem] }
        if let wrapped = try? JSONDecoder().decode(Reply.self, from: data) {
            return wrapped.events
        }
        return try JSONDecoder().decode([AgentEventItem].self, from: data)
    }

    public func postEvent(_ event: AgentEventItem) async throws {
        _ = try await checked("events", method: "POST", body: try JSONEncoder().encode(event))
    }

    public func deleteEvent(_ id: String) async throws {
        _ = try await checked("events/\(id)", method: "DELETE")
    }

    public func replyToEvent(_ id: String, mode: String, answers: [String: ChatQuestionAnswer], text: String) async throws {
        struct Payload: Encodable {
            let mode: String
            let answers: [String: ChatQuestionAnswer]
            let text: String
        }
        let body = try JSONEncoder().encode(Payload(mode: mode, answers: answers, text: text))
        _ = try await checked("events/\(id)/reply", method: "POST", body: body)
    }

    public func registerPush(token: String, environment: String, deviceID: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "token": token,
            "environment": environment,
            "deviceId": deviceID,
        ])
        let request = try await account.request(account.gatewayURL, "push/register", method: "POST", body: body)
        let (data, response) = try await session.data(for: request)
        if let error = failure(data, response, "Friday") { throw error }
    }

    public func sendPush(
        title: String,
        body: String,
        eventID: String?,
        kind: String?,
        agent: String?,
        sessionID: String?
    ) async throws {
        var payload: [String: Any] = ["title": title, "body": body]
        if let eventID { payload["eventId"] = eventID }
        if let kind { payload["kind"] = kind }
        if let agent { payload["agent"] = agent }
        if let sessionID { payload["sessionId"] = sessionID }
        let dataBody = try JSONSerialization.data(withJSONObject: payload)
        let request = try await account.request(account.gatewayURL, "push/send", method: "POST", body: dataBody)
        let (data, response) = try await session.data(for: request)
        if let error = failure(data, response, "Friday") { throw error }
    }

    public func cloudStart(goal: String, repo: String?, branch: String?) async throws -> [String: Any] {
        var payload: [String: Any] = ["action": "start", "goal": goal]
        if let repo, !repo.isEmpty {
            var source: [String: Any] = ["url": repo]
            if let branch, !branch.isEmpty { source["branch"] = branch }
            payload["repo"] = source
        }
        return try await cloudPost(payload)
    }

    public func cloudReply(sessionId: String, text: String?, requestId: String?, answersJson: String?) async throws -> [String: Any] {
        var payload: [String: Any]
        if let requestId, !requestId.isEmpty {
            payload = ["action": "answer", "sessionId": sessionId, "requestId": requestId]
            if let answersJson, !answersJson.isEmpty, let data = answersJson.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) {
                payload["answers"] = parsed
            }
        } else {
            payload = ["action": "send", "sessionId": sessionId, "message": text ?? ""]
        }
        return try await cloudPost(payload)
    }

    private func cloudPost(_ payload: [String: Any]) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: payload)
        let request = try await account.request(account.gatewayURL, "cloud", method: "POST", body: body)
        let (data, response) = try await session.data(for: request)
        if let error = failure(data, response, "Friday") { throw error }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private static func decode(_ data: Data, id: String) throws -> Chat {
        var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        object["id"] = id
        return try JSONDecoder().decode(Chat.self, from: JSONSerialization.data(withJSONObject: object))
    }
}

public struct PreviewClient: Sendable {
    let account: ChatAccount
    let session: URLSession

    struct Page: Decodable {
        let url: String?
        let title: String?
        let site: String?
        let description: String?
        let image: String?
    }

    public init(account: ChatAccount, session: URLSession? = nil) {
        self.account = account
        self.session = session ?? account.session
    }

    public func resolve(_ sources: [ChatSource]) async -> [ChatSource] {
        var result = sources
        await withTaskGroup(of: (Int, ChatSource?).self) { group in
            for index in sources.indices {
                if index >= 8, let (done, source) = await group.next(), let source { result[done] = source }
                group.addTask { (index, try? await preview(sources[index])) }
            }
            for await (done, source) in group {
                if let source { result[done] = source }
            }
        }
        return result
    }

    public func preview(_ source: ChatSource) async throws -> ChatSource {
        var request = try await account.request(account.gatewayURL, "preview")
        var address = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        address?.percentEncodedQuery = "url=" + (source.url.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        request.url = address?.url
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        if let error = failure(data, response, "Friday") { throw error }
        let page = try JSONDecoder().decode(Page.self, from: data)
        func filled(_ value: String?) -> String? { value?.isEmpty == false ? value : nil }
        return ChatSource(url: filled(page.url) ?? source.url, title: filled(page.title) ?? source.title,
                          site: filled(page.site) ?? source.site, image: filled(page.image) ?? source.image,
                          snippet: filled(page.description) ?? source.snippet)
    }
}

@MainActor
public final class ContextTools: ChatTools {
    private let context: ContextClient
    private var cached: [[String: Any]] = []
    static let cloudHandoff = false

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
        if !cached.isEmpty {
            cached.append([
                "name": "friday_mac_task",
                "description": "Hand Friday on the user's Mac something to do there: open, find, type or run something. The Mac asks the user to approve it unless they allowed automatic runs, and the result shows up as a chat. Use it only when the user wants something done on the Mac.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": ["text": ["type": "STRING", "description": "What the Mac should do, as one complete instruction"]],
                    "required": ["text"],
                ],
            ])
            cached.append([
                "name": "friday_agent_reply",
                "description": "Send the user's answer or follow-up instruction back to a waiting coding agent session on the Mac.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "event_id": ["type": "STRING", "description": "The agent event id to reply to"],
                        "text": ["type": "STRING", "description": "Free-text answer or follow-up instruction"],
                        "answers_json": ["type": "STRING", "description": "Optional JSON object mapping question id to {selected: string[], text: string}"],
                    ],
                    "required": ["event_id"],
                ],
            ])
            if ContextTools.cloudHandoff {
            cached.append([
                "name": "hand_off_task_cloud",
                "description": "Run a long task in a cloud sandbox instead of on the Mac, so it keeps going when the Mac is off. Give the goal and, for a code task, the git repo URL. Use only when the user asks to run it in the cloud.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "goal": ["type": "STRING", "description": "The whole task in the user's words, with every detail and constraint"],
                        "repo": ["type": "STRING", "description": "Git repo URL for a code task; omit for a non-code errand"],
                        "branch": ["type": "STRING", "description": "Optional git branch"],
                    ],
                    "required": ["goal"],
                ],
            ])
            cached.append([
                "name": "cloud_task_reply",
                "description": "Send a follow-up instruction or an answer to a running cloud hand-off session. Use the session id from hand_off_task_cloud.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "session_id": ["type": "STRING", "description": "The cloud session id"],
                        "text": ["type": "STRING", "description": "A follow-up instruction, or the free-text answer to a question"],
                        "request_id": ["type": "STRING", "description": "The pending request id, when answering a question"],
                        "answers_json": ["type": "STRING", "description": "Optional JSON object mapping question id to the answer"],
                    ],
                    "required": ["session_id"],
                ],
            ])
            }
        }
        return cached
    }

    public func label(_ name: String, _ arguments: [String: Any]) -> String {
        switch name {
        case "friday_core_memory": "Checking memory"
        case "friday_recall":
            (arguments["scope"] as? String) == "activity" ? "Looking at what you did on the Mac" : "Searching memory"
        case "friday_remember": "Saving to memory"
        case "friday_today": "Reading Today"
        case "friday_snapshots": "Looking at what you did on the Mac"
        case "friday_chronicle": "Reading your days"
        case "friday_mac_task": "Sending to your Mac"
        case "friday_agent_reply": "Replying to agent on your Mac"
        case "hand_off_task_cloud": "Running it in the cloud"
        case "cloud_task_reply": "Steering the cloud task"
        default: "Working"
        }
    }

    public func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] {
        do {
            if name == "friday_mac_task" {
                try await context.task(arguments["text"] as? String ?? "")
                return ["status": "ok", "message": "Sent to the Mac. It runs once the user approves it there, unless they allowed automatic runs."]
            }
            if name == "friday_agent_reply" {
                let eventID = (arguments["event_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !eventID.isEmpty else { return ["status": "error", "message": "Missing event_id"] }
                let text = arguments["text"] as? String ?? ""
                var answers: [String: ChatQuestionAnswer] = [:]
                if let raw = arguments["answers_json"] as? String, !raw.isEmpty, let data = raw.data(using: .utf8) {
                    answers = (try? JSONDecoder().decode([String: ChatQuestionAnswer].self, from: data)) ?? [:]
                }
                try await context.replyToEvent(eventID, mode: "ask_friday", answers: answers, text: text)
                return ["status": "ok", "message": "Sent your reply to the agent session on your Mac."]
            }
            if name == "hand_off_task_cloud" {
                let reply = try await context.cloudStart(goal: arguments["goal"] as? String ?? "", repo: arguments["repo"] as? String, branch: arguments["branch"] as? String)
                if let error = reply["error"] as? String { return ["status": "error", "message": error] }
                let turn = reply["turn"] as? [String: Any] ?? [:]
                let question = (turn["pendingRequests"] as? [[String: Any]])?.first?["summary"] as? String
                let text = (turn["reply"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? question ?? "Running in the cloud."
                return ["status": "ok", "message": text, "session_id": reply["sessionId"] ?? ""]
            }
            if name == "cloud_task_reply" {
                let sessionID = (arguments["session_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sessionID.isEmpty else { return ["status": "error", "message": "Missing session_id"] }
                let reply = try await context.cloudReply(sessionId: sessionID, text: arguments["text"] as? String, requestId: arguments["request_id"] as? String, answersJson: arguments["answers_json"] as? String)
                if let error = reply["error"] as? String { return ["status": "error", "message": error] }
                let turn = reply["turn"] as? [String: Any] ?? [:]
                let question = (turn["pendingRequests"] as? [[String: Any]])?.first?["summary"] as? String
                let text = (turn["reply"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? question ?? "Working in the cloud."
                return ["status": "ok", "message": text, "session_id": sessionID]
            }
            return try await context.tool(name, arguments.mapValues { "\($0)" })
        } catch {
            return ["status": "error", "message": error.localizedDescription]
        }
    }
}
