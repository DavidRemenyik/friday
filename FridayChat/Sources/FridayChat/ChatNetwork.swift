import Foundation

public protocol TurnTransport: Sendable {
    func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error>
}

public struct TurnStream: TurnTransport {
    let account: ChatAccount
    let session: URLSession

    public init(account: ChatAccount, session: URLSession = .shared) {
        self.account = account
        self.session = session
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

    public init(account: ChatAccount, session: URLSession = .shared) {
        self.account = account
        self.session = session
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

    public func tools() async throws -> [[String: Any]] {
        let reply = try JSONSerialization.jsonObject(with: try await checked("tool")) as? [String: Any]
        return reply?["tools"] as? [[String: Any]] ?? []
    }

    public func tool(_ name: String, _ arguments: [String: String] = [:]) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: ["name": name, "arguments": arguments])
        return try JSONSerialization.jsonObject(with: try await checked("tool", method: "POST", body: body)) as? [String: Any] ?? [:]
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

    public init(account: ChatAccount, session: URLSession = .shared) {
        self.account = account
        self.session = session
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
        case "friday_mac_task": "Sending to your Mac"
        default: "Working"
        }
    }

    public func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] {
        do {
            if name == "friday_mac_task" {
                try await context.task(arguments["text"] as? String ?? "")
                return ["status": "ok", "message": "Sent to the Mac. It runs once the user approves it there, unless they allowed automatic runs."]
            }
            return try await context.tool(name, arguments.mapValues { "\($0)" })
        } catch {
            return ["status": "error", "message": error.localizedDescription]
        }
    }
}
