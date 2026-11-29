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
        for index in stripped.messages.indices { stripped.messages[index].images = [] }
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
