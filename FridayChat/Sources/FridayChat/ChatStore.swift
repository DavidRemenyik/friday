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
        entries.values.map(\.summary).sorted { $0.updated > $1.updated }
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
