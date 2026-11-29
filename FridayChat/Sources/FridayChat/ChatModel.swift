import Foundation

public struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case user, friday }

    public var id: String
    public var role: Role
    public var text: String
    public var actions: [String]
    public var images: [String]
    public var at: Double

    public init(role: Role, text: String, images: [String] = []) {
        id = UUID().uuidString.lowercased()
        self.role = role
        self.text = text
        actions = []
        self.images = images
        at = Date().timeIntervalSince1970
    }
}

public struct Chat: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var updated: Double
    public var messages: [ChatMessage]

    public init() {
        id = UUID().uuidString.lowercased()
        title = ""
        updated = 0
        messages = []
    }

    var summary: ChatSummary { ChatSummary(id: id, title: title, updated: updated) }

    func merged(with other: Chat) -> Chat {
        var result = self
        let known = Set(messages.map(\.id))
        result.messages = (messages + other.messages.filter { !known.contains($0.id) }).sorted { $0.at < $1.at }
        return result
    }

    func keepingImages(of local: Chat?) -> Chat {
        guard let local else { return self }
        let images = Dictionary(local.messages.map { ($0.id, $0.images) }, uniquingKeysWith: { first, _ in first })
        var result = self
        for index in result.messages.indices { result.messages[index].images = images[result.messages[index].id] ?? [] }
        return result
    }
}

public struct ChatSummary: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var updated: Double
}

public struct ChatError: LocalizedError {
    public let message: String
    public let status: Int?
    public var errorDescription: String? { message }

    public init(_ message: String, status: Int? = nil) {
        self.message = message
        self.status = status
    }
}

public protocol ChatAccount: Sendable {
    var gatewayURL: URL { get }
    var contextURL: URL { get }
    func idToken() async throws -> String
}

extension ChatAccount {
    func request(_ base: URL, _ path: String, method: String = "GET", body: Data? = nil) async throws -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent("v1/" + path))
        request.httpMethod = method
        request.timeoutInterval = 120
        request.setValue("Bearer \(try await idToken())", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }
}

func failure(_ data: Data, _ response: URLResponse, _ service: String) -> ChatError? {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard !(200..<300).contains(status) else { return nil }
    let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    let message = (reply?["error"] as? [String: Any])?["message"] as? String
    return ChatError(message ?? "\(service) request failed (\(status))", status: status)
}
