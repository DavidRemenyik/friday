import SwiftUI

public struct ChatHistorySection: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let items: [ChatSummary]

    public init(title: String, items: [ChatSummary]) {
        id = title
        self.title = title
        self.items = items
    }
}

public enum ChatHistoryGrouping {
    public static func sections(from summaries: [ChatSummary], now: Date = Date()) -> [ChatHistorySection] {
        let active = summaries.filter { !$0.archived }
        let pinned = active.filter(\.pinned).sorted { $0.updated > $1.updated }
        let unpinned = active.filter { !$0.pinned }.sorted { $0.updated > $1.updated }

        var result: [ChatHistorySection] = []
        if !pinned.isEmpty { result.append(ChatHistorySection(title: "Pinned", items: pinned)) }

        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        let startOfYesterday = cal.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let startOf7Days = cal.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday
        let startOf30Days = cal.date(byAdding: .day, value: -30, to: startOfToday) ?? startOfToday

        var today: [ChatSummary] = []
        var yesterday: [ChatSummary] = []
        var prev7: [ChatSummary] = []
        var prev30: [ChatSummary] = []
        var monthOrder: [String] = []
        var byMonth: [String: [ChatSummary]] = [:]

        let monthFmt = DateFormatter()
        monthFmt.dateFormat = "MMMM yyyy"

        for item in unpinned {
            let date = Date(timeIntervalSince1970: item.updated)
            if date >= startOfToday {
                today.append(item)
            } else if date >= startOfYesterday {
                yesterday.append(item)
            } else if date >= startOf7Days {
                prev7.append(item)
            } else if date >= startOf30Days {
                prev30.append(item)
            } else {
                let key = monthFmt.string(from: date)
                if byMonth[key] == nil { monthOrder.append(key) }
                byMonth[key, default: []].append(item)
            }
        }

        if !today.isEmpty { result.append(ChatHistorySection(title: "Today", items: today)) }
        if !yesterday.isEmpty { result.append(ChatHistorySection(title: "Yesterday", items: yesterday)) }
        if !prev7.isEmpty { result.append(ChatHistorySection(title: "Previous 7 Days", items: prev7)) }
        if !prev30.isEmpty { result.append(ChatHistorySection(title: "Previous 30 Days", items: prev30)) }
        for month in monthOrder {
            if let items = byMonth[month], !items.isEmpty {
                result.append(ChatHistorySection(title: month, items: items))
            }
        }
        return result
    }
}

public struct ChatListView: View {
    @ObservedObject var engine: ChatEngine
    let onOpen: () -> Void
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @State private var search = ""
    @State private var renaming: ChatSummary?
    @State private var renameText = ""

    public init(engine: ChatEngine, onOpen: @escaping () -> Void) {
        self.engine = engine
        self.onOpen = onOpen
    }

    public var body: some View {
        let isSearching = !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hits = isSearching ? engine.search(search) : []
        let sections = isSearching ? [] : ChatHistoryGrouping.sections(from: engine.summaries)

        List {
            if isSearching {
                ForEach(hits) { hit in
                    Button {
                        Task { await engine.open(hit.chat) }
                        onOpen()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.title.isEmpty ? "New chat" : hit.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(ChatTheme.inkPrimary)
                                .lineLimit(1)
                            if !hit.excerpt.isEmpty {
                                Text(hit.excerpt)
                                    .font(.caption)
                                    .foregroundStyle(ChatTheme.inkSecondary)
                                    .lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.items) { summary in
                            row(summary)
                        }
                    } header: {
                        Text(section.title)
                            .font(ChatTheme.doto(size: 11.5, weight: 700))
                            .foregroundStyle(ChatTheme.inkMuted)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ChatTheme.canvasElevated)
        .searchable(text: $search, prompt: "Search chats")
        .overlay {
            if !isSearching {
                if sections.isEmpty {
                    VStack(spacing: 12) {
                        Text("No chats yet").foregroundStyle(ChatTheme.inkSecondary)
                        Button("New chat", systemImage: "square.and.pencil") {
                            engine.newChat()
                            onOpen()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ChatTheme.mint)
                    }
                }
            } else if hits.isEmpty {
                Text("No matches").foregroundStyle(ChatTheme.inkSecondary)
            }
        }
        .refreshable { await engine.refresh() }
        .alert("Rename Chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let target = renaming {
                    let next = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !next.isEmpty { Task { await engine.rename(target.id, next) } }
                }
                renaming = nil
            }
        }
    }

    private func row(_ summary: ChatSummary) -> some View {
        Button {
            Task { await engine.open(summary.id) }
            onOpen()
        } label: {
            HStack(spacing: 8) {
                if summary.pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(ChatTheme.mint)
                }
                Text(summary.title.isEmpty ? "New chat" : summary.title)
                    .foregroundStyle(ChatTheme.inkPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(summary.id == engine.chat.id ? ChatTheme.mintSoft : Color.clear)
        .swipeActions {
            Button("Delete", role: .destructive) { Task { await engine.delete(summary.id) } }
            Button(summary.pinned ? "Unpin" : "Pin") { Task { await engine.pin(summary.id, !summary.pinned) } }
                .tint(ChatTheme.mint)
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") {
                renameText = summary.title
                renaming = summary
            }
            Button(summary.pinned ? "Unpin" : "Pin", systemImage: summary.pinned ? "pin.slash" : "pin") {
                Task { await engine.pin(summary.id, !summary.pinned) }
            }
            Button("Archive", systemImage: "archivebox") {
                Task { await engine.archive(summary.id, true) }
            }
            ShareLink(item: summary.title.isEmpty ? "Friday chat" : summary.title) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) {
                Task { await engine.delete(summary.id) }
            }
        }
    }
}
