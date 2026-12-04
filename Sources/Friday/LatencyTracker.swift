import Foundation

@MainActor
final class LatencyTracker {
    static let shared = LatencyTracker()

    enum PhaseKind: String, Codable {
        case stt
        case prime
        case llm
        case tools
        case vision
        case tts
        case cloud
    }

    struct Phase: Codable {
        let id: UUID
        let kind: PhaseKind
        let startMs: Int
        let durationMs: Int

        init(kind: PhaseKind, startMs: Int, durationMs: Int) {
            self.id = UUID()
            self.kind = kind
            self.startMs = max(0, startMs)
            self.durationMs = max(1, durationMs)
        }
    }

    struct Turn: Codable {
        let id: UUID
        let timestamp: Date
        let mode: String
        let model: String
        let totalMs: Int
        let phases: [Phase]

        init(mode: String, model: String, totalMs: Int, phases: [Phase]) {
            self.id = UUID()
            self.timestamp = Date()
            self.mode = mode
            self.model = model
            self.totalMs = max(1, totalMs)
            self.phases = phases
        }
    }

    private var turns: [Turn] = []
    private static let limit = 20

    private var fileURL: URL {
        Config.home.appendingPathComponent("latency.json")
    }

    private init() {
        load()
    }

    func record(_ turn: Turn) {
        turns.insert(turn, at: 0)
        if turns.count > Self.limit { turns.removeLast(turns.count - Self.limit) }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Turn].self, from: data) else { return }
        turns = Array(decoded.prefix(Self.limit))
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(turns) else { return }
        try? FileManager.default.createDirectory(at: Config.home, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
