import Foundation
import SwiftUI

@MainActor
final class LatencyTracker: ObservableObject {
    static let shared = LatencyTracker()

    enum PhaseKind: String, Codable, CaseIterable {
        case stt
        case prime
        case llm
        case tools
        case vision
        case tts
        case cloud

        var label: String {
            switch self {
            case .stt: return "STT"
            case .prime: return "Cache"
            case .llm: return "LLM"
            case .tools: return "Tools"
            case .vision: return "Vision"
            case .tts: return "TTS"
            case .cloud: return "Cloud"
            }
        }

        var color: Color {
            switch self {
            case .stt: return Color(red: 0.25, green: 0.62, blue: 0.98)
            case .prime: return Color.gray
            case .llm: return Color(red: 1.0, green: 0.55, blue: 0.14)
            case .tools: return Color(red: 0.66, green: 0.44, blue: 0.96)
            case .vision: return Color(red: 0.95, green: 0.36, blue: 0.60)
            case .tts: return Color(red: 0.22, green: 0.80, blue: 0.48)
            case .cloud: return Color(red: 0.16, green: 0.76, blue: 0.72)
            }
        }
    }

    struct Phase: Codable, Identifiable {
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

    struct Turn: Codable, Identifiable {
        let id: UUID
        let timestamp: Date
        let mode: String
        let model: String
        let prompt: String
        let totalMs: Int
        let phases: [Phase]

        init(mode: String, model: String, prompt: String, totalMs: Int, phases: [Phase]) {
            self.id = UUID()
            self.timestamp = Date()
            self.mode = mode
            self.model = model
            self.prompt = String(prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            self.totalMs = max(1, totalMs)
            self.phases = phases
        }

        var shortModel: String {
            model.split(separator: "/").last.map(String.init) ?? model
        }
    }

    @Published private(set) var turns: [Turn] = []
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

    func clear() {
        turns.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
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
