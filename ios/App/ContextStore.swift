import FridayChat
import SwiftUI

enum ContextTab: String, CaseIterable, Identifiable {
    case today, memory, days

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .memory: "Memory"
        case .days: "Days"
        }
    }

    var symbol: String {
        switch self {
        case .today: "checklist"
        case .memory: "brain"
        case .days: "calendar"
        }
    }

    static var launch: ContextTab? {
        Settings.debug("context").flatMap { ContextTab(rawValue: $0.lowercased()) }
    }
}

enum ContextFailure: Equatable {
    case cloudOff
    case message(String)

    static func from(_ error: Error) -> ContextFailure? {
        if error is CancellationError { return nil }
        if let urlError = error as? URLError, urlError.code == .cancelled { return nil }
        if let chatError = error as? ChatError {
            if chatError.status == 409 { return .cloudOff }
            if chatError.status == 401 { return .message("Your sign-in ended. Sign in again.") }
            return .message(chatError.message)
        }
        return .message(error.localizedDescription)
    }
}

enum MemoryKind: String, CaseIterable, Identifiable {
    case fact, preference, procedure, person

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct MemoryNote: Identifiable, Equatable {
    let id: String
    let kind: String
    let title: String
    let text: String
}

enum ChroniclePeriod: String, CaseIterable, Identifiable {
    case today = "today"
    case yesterday = "yesterday"
    case thisWeek = "this week"
    case lastWeek = "last week"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .thisWeek: "This week"
        case .lastWeek: "Last week"
        }
    }
}

struct ChronicleSummary: Identifiable, Equatable {
    let id: String
    let level: String
    let date: Date?
    let text: String
}

struct ContextService: Sendable {
    private let client: ContextClient

    init(account: ChatAccount) {
        client = ContextClient(account: account)
    }

    func today() async throws -> [TodayItem] {
        let reply = try await client.tool("friday_today")
        let rows = reply["today"] as? [[String: Any]] ?? []
        let items: [TodayItem] = rows.enumerated().compactMap { index, row in
            guard let text = (row["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let id = (row["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(index)-\(text)"
            let done = row["done"] as? Bool ?? false
            return TodayItem(id: id, text: text, done: done)
        }
        return items.filter { !$0.done } + items.filter { $0.done }
    }

    func coreMemory() async throws -> String {
        let reply = try await client.tool("friday_core_memory")
        return (reply["core"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func recall(query: String) async throws -> [MemoryNote] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = try await client.tool("friday_recall", [
            "query": trimmed.isEmpty ? "*" : trimmed,
            "scope": "memory",
        ])
        let rows = reply["memories"] as? [[String: Any]] ?? []
        return rows.enumerated().compactMap { index, row in
            guard let text = (row["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let id: String = if let value = row["id"] as? String, !value.isEmpty {
                value
            } else if let value = row["id"] as? Int {
                String(value)
            } else {
                "\(index)-\(text)"
            }
            let kind = (row["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (row["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return MemoryNote(id: id, kind: (kind?.isEmpty == false ? kind! : "fact"), title: title, text: text)
        }
    }

    func remember(text: String, kind: MemoryKind) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await client.tool("friday_remember", ["text": trimmed, "kind": kind.rawValue])
    }

    func chronicle(period: ChroniclePeriod) async throws -> [ChronicleSummary] {
        let reply = try await client.tool("friday_chronicle", ["period": period.rawValue])
        let rows = reply["summaries"] as? [[String: Any]] ?? []
        return rows.enumerated().compactMap { index, row in
            guard let text = (row["summary_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let level = (row["level"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "day"
            let key = Self.timestamp(row["period_key"])
            return ChronicleSummary(
                id: "\(level)-\(key.map { String(Int($0)) } ?? String(index))-\(index)",
                level: level,
                date: key.map(Date.init(timeIntervalSince1970:)),
                text: text
            )
        }
    }

    private static func timestamp(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        return nil
    }
}

struct ContextErrorView: View {
    let failure: ContextFailure
    let retry: () -> Void

    var body: some View {
        switch failure {
        case .cloudOff:
            ContentUnavailableView {
                Label("Cloud Context Is Off", systemImage: "icloud.slash")
            } description: {
                Text("Turn on Cloud Context in Friday on your Mac to view your memory here.")
            } actions: {
                Button("Try Again", action: retry)
                    .buttonStyle(.bordered)
            }
        case .message(let text):
            ContentUnavailableView {
                Label("Couldn't Load Context", systemImage: "exclamationmark.triangle")
            } description: {
                Text(text)
            } actions: {
                Button("Try Again", action: retry)
                    .buttonStyle(.bordered)
            }
        }
    }
}

struct ContextBadge: View {
    let text: String
    var tint: Color = ChatTheme.mint

    var body: some View {
        Text(text.capitalized)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

extension Color {
    static func contextTag(_ name: String) -> Color {
        switch name.lowercased() {
        case "person": .orange
        case "preference": ChatTheme.mint
        case "fact": .blue
        case "procedure": .purple
        default: .secondary
        }
    }
}
