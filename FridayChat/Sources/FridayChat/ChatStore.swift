import Foundation

struct ChatStore {
    struct Entry: Codable {
        var summary: ChatSummary
        var base: Double?
        var dirty: Bool
    }

    let folder: URL
    private(set) var entries: [String: Entry] = [:]

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")),
           let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        }
    }

    var summaries: [ChatSummary] {
        entries.values.map(\.summary).filter { !$0.archived }.sorted { $0.updated > $1.updated }
    }

    var archived: [ChatSummary] {
        entries.values.map(\.summary).filter(\.archived).sorted { $0.updated > $1.updated }
    }

    func search(_ query: String) -> [ChatSearchHit] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return summaries.compactMap { summary in
            let messages = chat(summary.id)?.messages ?? []
            for message in messages {
                if let range = message.text.range(of: query, options: options) {
                    return hit(summary, message.id, Self.excerpt(message.text, around: range))
                }
            }
            guard let range = summary.title.range(of: query, options: options) else { return nil }
            let first = messages.first { !$0.text.isEmpty }
            return hit(summary, first?.id ?? "", first.map { Self.excerpt($0.text, around: nil) } ?? Self.excerpt(summary.title, around: range))
        }
    }

    private func hit(_ summary: ChatSummary, _ message: String, _ excerpt: String) -> ChatSearchHit {
        ChatSearchHit(chat: summary.id, message: message, title: summary.title, excerpt: excerpt, updated: summary.updated)
    }

    static func excerpt(_ text: String, around range: Range<String.Index>?) -> String {
        let start = range.map { text.index($0.lowerBound, offsetBy: -30, limitedBy: text.startIndex) ?? text.startIndex } ?? text.startIndex
        let end = max(text.index(start, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex, range?.upperBound ?? start)
        let piece = text[start..<end].replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return (start > text.startIndex ? "..." : "") + piece + (end < text.endIndex ? "..." : "")
    }

    func chat(_ id: String) -> Chat? {
        (try? Data(contentsOf: file(id))).flatMap { try? JSONDecoder().decode(Chat.self, from: $0) }
    }

    mutating func put(_ chat: Chat, base: Double?, dirty: Bool) {
        try? JSONEncoder().encode(chat).write(to: file(chat.id), options: .atomic)
        entries[chat.id] = Entry(summary: chat.summary, base: base, dirty: dirty)
        writeIndex()
    }

    mutating func list(_ summary: ChatSummary) {
        entries[summary.id] = Entry(summary: summary, base: entries[summary.id]?.base, dirty: false)
        writeIndex()
    }

    mutating func delete(_ id: String) {
        try? FileManager.default.removeItem(at: file(id))
        entries[id] = nil
        writeIndex()
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent("\(id).json") }

    private func writeIndex() {
        try? JSONEncoder().encode(entries).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
    }
}
