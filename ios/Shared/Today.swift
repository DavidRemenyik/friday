import FridayChat
import SwiftUI
import WidgetKit

struct TodayEntry: TimelineEntry {
    enum State: Equatable {
        case items([TodayItem])
        case signedOut
        case unavailable
    }

    let date: Date
    let state: State

    static func load() async -> TodayEntry {
        guard Tokens.signedIn else { return TodayEntry(date: .now, state: .signedOut) }
        do {
            let reply = try await ContextClient(account: Tokens()).tool("friday_today")
            let rows = reply["today"] as? [[String: Any]] ?? []
            let items = rows.compactMap { row -> TodayItem? in
                guard let text = row["text"] as? String else { return nil }
                return TodayItem(id: row["id"] as? String ?? text, text: text, done: row["done"] as? Bool ?? false)
            }
            return TodayEntry(date: .now, state: .items(items.filter { !$0.done } + items.filter(\.done)))
        } catch {
            return TodayEntry(date: .now, state: .unavailable)
        }
    }
}

struct TodayItem: Identifiable, Equatable {
    let id: String
    let text: String
    let done: Bool
}

struct TodayWidgetView: View {
    let entry: TodayEntry
    let family: WidgetFamily

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Today").font(.headline).foregroundStyle(.tint)
                content
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if family == .systemMedium {
                Link(destination: URL(string: "friday://ask")!) {
                    Label("Ask Friday", systemImage: "bubble.left.fill")
                        .font(.subheadline.weight(.semibold))
                        .labelStyle(.iconOnly)
                        .frame(width: 52, height: 52)
                        .background(.tint.opacity(0.18), in: Circle())
                }
                .accessibilityLabel("Ask Friday")
            }
        }
        .widgetURL(URL(string: "friday://"))
    }

    @ViewBuilder private var content: some View {
        switch entry.state {
        case .signedOut:
            Text("Sign in to Friday on this iPhone to see your Today list.").font(.footnote).foregroundStyle(.secondary)
        case .unavailable:
            Text("Friday could not load your Today list. It will try again soon.").font(.footnote).foregroundStyle(.secondary)
        case .items(let items) where items.isEmpty:
            Text("Nothing on Today.").font(.footnote).foregroundStyle(.secondary)
        case .items(let items):
            ForEach(items.prefix(family == .systemSmall ? 4 : 3)) { item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                        .font(.caption).foregroundStyle(item.done ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    Text(item.text).font(.footnote).lineLimit(family == .systemSmall ? 2 : 1)
                        .strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                }
            }
        }
    }
}
