import Foundation

public enum ChatMode: String, Codable, CaseIterable, Sendable {
    case fast, thinking

    public var title: String { self == .fast ? "Auto" : "Thinking" }
    public var detail: String { self == .fast ? "Answers right away, thinks harder when needed" : "Always thinks longer for better answers" }
}

public struct ChatSource: Codable, Equatable, Hashable, Sendable {
    public var url: String
    public var title: String
    public var site: String
    public var image: String?
    public var snippet: String?

    public init(url: String, title: String, site: String, image: String? = nil, snippet: String? = nil) {
        self.url = url
        self.title = title
        self.site = site
        self.image = image
        self.snippet = snippet
    }

    public var normalizedURLKey: String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else {
            return trimmed.lowercased()
        }
        components.scheme = components.scheme?.lowercased()
        let lowerHost = host.lowercased()
        components.host = lowerHost.hasPrefix("www.") ? String(lowerHost.dropFirst(4)) : lowerHost
        components.fragment = nil
        if components.path.count > 1 && components.path.hasSuffix("/") {
            components.path = String(components.path.dropLast())
        }
        if let items = components.queryItems, !items.isEmpty {
            let filtered = items.filter { item in
                let name = item.name.lowercased()
                return !name.hasPrefix("utm_") && name != "fbclid" && name != "gclid"
            }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }
        return components.string ?? trimmed.lowercased()
    }
}

public func deduplicatedSourcesAndCitations(
    sources: [ChatSource],
    citations: [ChatCitation]
) -> (sources: [ChatSource], citations: [ChatCitation]) {
    var deduped: [ChatSource] = []
    var indexByKey: [String: Int] = [:]
    var remap: [Int: Int] = [:]

    for (oldIndex, source) in sources.enumerated() {
        let key = source.normalizedURLKey
        if let existing = indexByKey[key] {
            remap[oldIndex] = existing
            var merged = deduped[existing]
            if (merged.title.isEmpty || merged.title == merged.site), !source.title.isEmpty, source.title != source.site {
                merged.title = source.title
            }
            if merged.site.isEmpty, !source.site.isEmpty { merged.site = source.site }
            if merged.image == nil, let image = source.image, !image.isEmpty { merged.image = image }
            if merged.snippet == nil, let snippet = source.snippet, !snippet.isEmpty { merged.snippet = snippet }
            deduped[existing] = merged
        } else {
            let newIndex = deduped.count
            indexByKey[key] = newIndex
            remap[oldIndex] = newIndex
            deduped.append(source)
        }
    }

    var mergedCitations: [ChatCitation] = []
    var citationIndexByText: [String: Int] = [:]
    for citation in citations {
        let trimmed = citation.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { continue }
        var seen = Set<Int>()
        let mapped = citation.sources.compactMap { remap[$0] }.filter { seen.insert($0).inserted }
        guard !mapped.isEmpty else { continue }
        if let existing = citationIndexByText[trimmed] {
            var current = Set(mergedCitations[existing].sources)
            for idx in mapped where current.insert(idx).inserted {
                mergedCitations[existing].sources.append(idx)
            }
        } else {
            citationIndexByText[trimmed] = mergedCitations.count
            mergedCitations.append(ChatCitation(text: citation.text, sources: mapped))
        }
    }

    return (deduped, mergedCitations)
}

public struct ChatCitation: Codable, Equatable, Sendable {
    public var text: String
    public var sources: [Int]

    public init(text: String, sources: [Int]) {
        self.text = text
        self.sources = sources
    }
}

public struct ChatFile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var mime: String
    public var size: Int
    public var data: String

    public init(name: String, mime: String, data: Data) {
        id = UUID().uuidString.lowercased()
        self.name = name
        self.mime = mime
        size = data.count
        self.data = data.base64EncodedString()
    }
}

public struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case user, friday }

    public var id: String
    public var role: Role
    public var text: String
    public var actions: [String]
    public var images: [String]
    public var at: Double
    public var thought: String
    public var thoughtSeconds: Double?
    public var queries: [String]
    public var sources: [ChatSource]
    public var citations: [ChatCitation]
    public var files: [ChatFile]
    public var feedback: Int
    public var mode: ChatMode?
    public var versions: [ChatMessage]
    public var version: Int

    public init(role: Role, text: String, images: [String] = [], files: [ChatFile] = []) {
        id = UUID().uuidString.lowercased()
        self.role = role
        self.text = text
        actions = []
        self.images = images
        at = Date().timeIntervalSince1970
        thought = ""
        queries = []
        sources = []
        citations = []
        self.files = files
        feedback = 0
        versions = []
        version = 0
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = try c.decode(Role.self, forKey: .role)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        actions = try c.decodeIfPresent([String].self, forKey: .actions) ?? []
        images = try c.decodeIfPresent([String].self, forKey: .images) ?? []
        at = try c.decodeIfPresent(Double.self, forKey: .at) ?? 0
        thought = try c.decodeIfPresent(String.self, forKey: .thought) ?? ""
        thoughtSeconds = try c.decodeIfPresent(Double.self, forKey: .thoughtSeconds)
        queries = try c.decodeIfPresent([String].self, forKey: .queries) ?? []
        sources = try c.decodeIfPresent([ChatSource].self, forKey: .sources) ?? []
        citations = try c.decodeIfPresent([ChatCitation].self, forKey: .citations) ?? []
        files = try c.decodeIfPresent([ChatFile].self, forKey: .files) ?? []
        feedback = try c.decodeIfPresent(Int.self, forKey: .feedback) ?? 0
        mode = try c.decodeIfPresent(ChatMode.self, forKey: .mode)
        versions = try c.decodeIfPresent([ChatMessage].self, forKey: .versions) ?? []
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
    }
}

public struct Chat: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var updated: Double
    public var messages: [ChatMessage]
    public var pinned: Bool
    public var archived: Bool

    public init() {
        id = UUID().uuidString.lowercased()
        title = ""
        updated = 0
        messages = []
        pinned = false
        archived = false
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        updated = try c.decodeIfPresent(Double.self, forKey: .updated) ?? 0
        messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
    }

    var summary: ChatSummary { ChatSummary(id: id, title: title, updated: updated, pinned: pinned, archived: archived) }

    func merged(with other: Chat) -> Chat {
        var result = self
        let known = Set(messages.map(\.id))
        result.messages = (messages + other.messages.filter { !known.contains($0.id) }).sorted { $0.at < $1.at }
        return result
    }

    func keepingImages(of local: Chat?) -> Chat {
        guard let local else { return self }
        let kept = Dictionary(local.messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = self
        for index in result.messages.indices {
            let old = kept[result.messages[index].id]
            result.messages[index].images = old?.images ?? []
            result.messages[index].files = old?.files ?? result.messages[index].files
        }
        return result
    }
}

public struct ChatSummary: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var updated: Double
    public var pinned: Bool
    public var archived: Bool

    public init(id: String, title: String, updated: Double, pinned: Bool = false, archived: Bool = false) {
        self.id = id
        self.title = title
        self.updated = updated
        self.pinned = pinned
        self.archived = archived
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        updated = try c.decodeIfPresent(Double.self, forKey: .updated) ?? 0
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
    }
}

public struct ChatQuestionOption: Identifiable, Codable, Equatable, Sendable {
    public var id: String { label }
    public var label: String
    public var description: String

    public init(label: String, description: String = "") {
        self.label = label
        self.description = description
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    }
}

public struct ChatQuestion: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var header: String
    public var question: String
    public var options: [ChatQuestionOption]
    public var multiSelect: Bool

    public init(
        id: String,
        header: String = "",
        question: String,
        options: [ChatQuestionOption] = [],
        multiSelect: Bool = false
    ) {
        self.id = id
        self.header = header
        self.question = question
        self.options = options
        self.multiSelect = multiSelect
    }

    private enum CodingKeys: String, CodingKey {
        case id, header, question, options, multiSelect
        case multiSelectSnake = "multi_select"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased()
        header = try c.decodeIfPresent(String.self, forKey: .header) ?? ""
        question = try c.decode(String.self, forKey: .question)
        options = try c.decodeIfPresent([ChatQuestionOption].self, forKey: .options) ?? []
        multiSelect = try c.decodeIfPresent(Bool.self, forKey: .multiSelect)
            ?? c.decodeIfPresent(Bool.self, forKey: .multiSelectSnake)
            ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(header, forKey: .header)
        try c.encode(question, forKey: .question)
        try c.encode(options, forKey: .options)
        try c.encode(multiSelect, forKey: .multiSelect)
    }
}

public struct ChatQuestionAnswer: Codable, Equatable, Sendable {
    public var selected: [String]
    public var text: String

    public init(selected: [String] = [], text: String = "") {
        self.selected = selected
        self.text = text
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selected = try c.decodeIfPresent([String].self, forKey: .selected) ?? []
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
    }
}

public struct PendingChatQuestion: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var questions: [ChatQuestion]

    public init(id: String = UUID().uuidString.lowercased(), title: String = "", questions: [ChatQuestion]) {
        self.id = id
        self.title = title
        self.questions = questions
    }
}

public struct AgentEventItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var kind: String
    public var agent: String
    public var sessionId: String
    public var sessionTitle: String
    public var cwd: String
    public var surface: String
    public var preview: String
    public var summary: String
    public var questions: [ChatQuestion]
    public var createdAt: Double

    public init(
        id: String = UUID().uuidString.lowercased(),
        kind: String,
        agent: String,
        sessionId: String = "",
        sessionTitle: String = "",
        cwd: String = "",
        surface: String = "",
        preview: String = "",
        summary: String = "",
        questions: [ChatQuestion] = [],
        createdAt: Double = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.kind = kind
        self.agent = agent
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.cwd = cwd
        self.surface = surface
        self.preview = preview
        self.summary = summary
        self.questions = questions
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, agent, sessionId, sessionTitle, cwd, surface, preview, summary, questions, createdAt
        case sessionIdSnake = "session_id"
        case sessionTitleSnake = "session_title"
        case createdAtSnake = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(String.self, forKey: .kind)
        agent = try c.decodeIfPresent(String.self, forKey: .agent) ?? ""
        sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
            ?? c.decodeIfPresent(String.self, forKey: .sessionIdSnake) ?? ""
        sessionTitle = try c.decodeIfPresent(String.self, forKey: .sessionTitle)
            ?? c.decodeIfPresent(String.self, forKey: .sessionTitleSnake) ?? ""
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd) ?? ""
        surface = try c.decodeIfPresent(String.self, forKey: .surface) ?? ""
        preview = try c.decodeIfPresent(String.self, forKey: .preview) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        questions = try c.decodeIfPresent([ChatQuestion].self, forKey: .questions) ?? []
        createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt)
            ?? c.decodeIfPresent(Double.self, forKey: .createdAtSnake) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(agent, forKey: .agent)
        try c.encode(sessionId, forKey: .sessionId)
        try c.encode(sessionTitle, forKey: .sessionTitle)
        try c.encode(cwd, forKey: .cwd)
        try c.encode(surface, forKey: .surface)
        try c.encode(preview, forKey: .preview)
        try c.encode(summary, forKey: .summary)
        try c.encode(questions, forKey: .questions)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

public struct ChatSearchHit: Identifiable, Equatable, Sendable {
    public var id: String { chat + ":" + message }
    public var chat: String
    public var message: String
    public var title: String
    public var excerpt: String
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
    var session: URLSession { get }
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
