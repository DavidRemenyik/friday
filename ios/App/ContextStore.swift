import FridayChat
import SwiftUI

enum ContextTab: String, CaseIterable, Identifiable {
    case today, memory, wiki, profile, days

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .memory: "Memory"
        case .wiki: "Wiki"
        case .profile: "Profile"
        case .days: "Days"
        }
    }

    var symbol: String {
        switch self {
        case .today: "checklist"
        case .memory: "brain"
        case .wiki: "book.closed"
        case .profile: "person.text.rectangle"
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

struct TodayEntry: Identifiable, Equatable {
    let id: String
    let text: String
    let done: Bool
}

enum MemoryKind: String, CaseIterable, Identifiable {
    case fact, preference, procedure

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct MemoryNote: Identifiable, Equatable {
    let id: String
    let kind: String
    let text: String
}

enum WikiType: String, CaseIterable, Identifiable {
    case all = ""
    case person, project, org, tool, topic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .org: "Org"
        default: rawValue.capitalized
        }
    }
}

struct WikiSummary: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let type: String
    let summary: String
    let updated: Date?
}

struct WikiFact: Identifiable, Equatable {
    let id: String
    let dateLabel: String?
    let text: String
}

struct WikiDetail: Equatable {
    let name: String
    let type: String
    let summary: String
    let facts: [WikiFact]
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

struct TimeBarItem: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let seconds: Double
}

struct ContextService: Sendable {
    private let client: ContextClient

    init(account: ChatAccount) {
        client = ContextClient(account: account)
    }

    func today() async throws -> [TodayEntry] {
        let reply = try await client.tool("friday_today")
        let rows = reply["today"] as? [[String: Any]] ?? []
        let items: [TodayEntry] = rows.enumerated().compactMap { index, row in
            guard let text = (row["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let id = (row["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(index)-\(text)"
            let done = row["done"] as? Bool ?? false
            return TodayEntry(id: id, text: text, done: done)
        }
        return items.filter { !$0.done } + items.filter { $0.done }
    }

    func coreMemory() async throws -> String {
        let reply = try await client.tool("friday_core_memory")
        return (reply["core"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func recall(query: String) async throws -> [MemoryNote] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = try await client.tool("friday_recall", ["query": trimmed.isEmpty ? "*" : trimmed])
        let rows = reply["memories"] as? [[String: Any]] ?? []
        return rows.enumerated().compactMap { index, row in
            guard let text = (row["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let id: String = if let value = row["id"] as? Int {
                String(value)
            } else if let value = row["id"] as? String, !value.isEmpty {
                value
            } else {
                "\(index)-\(text)"
            }
            let kind = (row["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return MemoryNote(id: id, kind: (kind?.isEmpty == false ? kind! : "fact"), text: text)
        }
    }

    func remember(text: String, kind: MemoryKind) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await client.tool("friday_remember", ["text": trimmed, "kind": kind.rawValue])
    }

    func wikiPages(query: String, type: WikiType) async throws -> [WikiSummary] {
        var args = ["query": query.trimmingCharacters(in: .whitespacesAndNewlines)]
        if type != .all { args["type"] = type.rawValue }
        let reply = try await client.tool("friday_wiki", args)
        let rows = reply["pages"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                return nil
            }
            let kind = (row["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "topic"
            let summary = (row["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let updated = Self.timestamp(row["updated"]).map(Date.init(timeIntervalSince1970:))
            return WikiSummary(name: name, type: kind.isEmpty ? "topic" : kind, summary: summary, updated: updated)
        }
    }

    func wikiPage(name: String) async throws -> WikiDetail {
        let reply = try await client.tool("friday_wiki", ["name": name])
        let page = reply["page"] as? [String: Any] ?? [:]
        let resolvedName = (page["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = (page["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "topic"
        let summary = (page["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawFacts = page["facts"] as? [[String: Any]] ?? []
        let facts: [WikiFact] = rawFacts.enumerated().compactMap { index, fact in
            guard let text = (fact["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let dateLabel: String? = if let rawDate = (fact["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !rawDate.isEmpty {
                Self.formatDayString(rawDate)
            } else if let at = Self.timestamp(fact["at"]) {
                Date(timeIntervalSince1970: at).formatted(date: .abbreviated, time: .omitted)
            } else {
                nil
            }
            return WikiFact(id: "\(index)-\(text)", dateLabel: dateLabel, text: text)
        }
        return WikiDetail(
            name: (resolvedName?.isEmpty == false ? resolvedName! : name),
            type: type.isEmpty ? "topic" : type,
            summary: summary,
            facts: facts
        )
    }

    func profile() async throws -> String {
        let reply = try await client.tool("friday_about_me")
        return (reply["profile"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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

    func timeReport(range: ChroniclePeriod) async throws -> [TimeBarItem] {
        let reply = try await client.tool("friday_time_report", ["range": range.rawValue])
        let rows = reply["time"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  let seconds = Self.timestamp(row["seconds"]), seconds > 0 else {
                return nil
            }
            return TimeBarItem(name: name, seconds: seconds)
        }
        .sorted { $0.seconds > $1.seconds }
    }

    private static func timestamp(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        return nil
    }

    private static func formatDayString(_ value: String) -> String {
        let parts = value.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: day)) else {
            return value
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = Int(round(seconds))
        if total < 60 { return "< 1m" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours == 0 { return "\(minutes)m" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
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
    var tint: Color = .accentColor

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
        case "person", "preference": .accentColor
        case "project", "fact": .blue
        case "org", "procedure": .purple
        case "tool": .orange
        default: .secondary
        }
    }
}
