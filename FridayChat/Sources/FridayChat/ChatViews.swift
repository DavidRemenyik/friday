import SwiftUI

public struct ThreadView: View {
    @ObservedObject var engine: ChatEngine
    let defaultThoughtExpanded: Bool
    let defaultSourcesOpen: Bool
    @State private var scroll = ScrollState()
    @State private var editingMessage: ChatMessage?

    public init(engine: ChatEngine, defaultThoughtExpanded: Bool = false, defaultSourcesOpen: Bool = false) {
        self.engine = engine
        self.defaultThoughtExpanded = defaultThoughtExpanded
        self.defaultSourcesOpen = defaultSourcesOpen
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(engine.chat.messages) { message in
                            if message.role == .user {
                                UserMessageRow(message: message) {
                                    editingMessage = message
                                }
                            } else {
                                let isLive = message.id == engine.replyID
                                ReplyView(
                                    message: message,
                                    working: isLive ? engine.action : nil,
                                    streaming: isLive && engine.replying,
                                    engine: engine,
                                    defaultThoughtExpanded: defaultThoughtExpanded,
                                    defaultSourcesOpen: defaultSourcesOpen && !message.sources.isEmpty
                                )
                            }
                        }
                        if let failure = engine.failure {
                            Label(failure, systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(.red)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card))
                        }
                    }
                    Color.clear.frame(height: 1).id("end").modifier(BottomTracker(scroll: scroll))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .overlay(alignment: .bottom) {
                JumpButton(scroll: scroll) { withAnimation(.snappy) { proxy.scrollTo("end", anchor: .bottom) } }
            }
            .onChange(of: engine.chat.id) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: engine.chat.messages.last?.text.count) {
                if engine.replying { ChatHaptics.streamTick() }
            }
        }
        .sheet(item: $editingMessage) { message in
            EditMessageSheet(initialText: message.text) { updated in
                engine.edit(message.id, to: updated)
            }
        }
    }
}

private final class ScrollState: ObservableObject {
    @Published var atBottom = true
}

private struct JumpButton: View {
    @ObservedObject var scroll: ScrollState
    let action: () -> Void

    var body: some View {
        if !scroll.atBottom {
            Button(action: action) {
                Image(systemName: "arrow.down")
                    .font(.body.weight(.semibold))
                    .padding(10)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(ChatTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 8)
            .transition(.opacity)
            .accessibilityLabel("Jump to latest")
        }
    }
}

private struct BottomTracker: ViewModifier {
    let scroll: ScrollState

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.onScrollVisibilityChange(threshold: 0.01) { visible in
                if scroll.atBottom != visible { scroll.atBottom = visible }
            }
        } else {
            content
        }
    }
}

private struct UserMessageRow: View {
    let message: ChatMessage
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !message.images.isEmpty {
                ForEach(Array(message.images.enumerated()), id: \.offset) { _, image in
                    if let picture = decodeChatImage(image) {
                        picture.resizable().scaledToFit()
                            .frame(maxWidth: 220, maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: ChatTheme.Radius.card))
                    }
                }
            }
            if !message.files.isEmpty {
                ForEach(message.files) { file in
                    HStack(spacing: 8) {
                        Image(systemName: file.mime == "application/pdf" ? "doc.richtext" : "doc.text")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name).font(.caption.weight(.medium)).lineLimit(1)
                            Text(formatFileSize(file.size)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(ChatTheme.hairline, lineWidth: 0.75))
                }
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(ChatTheme.userBubble, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.bubble))
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") { copyToClipboard(message.text) }
                        Button("Edit", systemImage: "pencil", action: onEdit)
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
    }
}

public struct EditMessageSheet: View {
    @State private var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(initialText: String, onSave: @escaping (String) -> Void) {
        _text = State(initialValue: initialText)
        self.onSave = onSave
    }

    private var canSave: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $text)
                    .font(.body)
                    .padding(10)
                    .scrollContentBackground(.hidden)
                    .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card))
                    .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card).stroke(ChatTheme.hairline, lineWidth: 1))
                    .frame(height: 180)
                Text("Sending edits this message and generates a new response from here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(16)
            .navigationTitle("Edit Message")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .presentationDetents([.medium, .large])
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        onSave(text.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}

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
    @State private var search = ""
    @State private var renaming: ChatSummary?
    @State private var renameText = ""

    public init(engine: ChatEngine, onOpen: @escaping () -> Void) {
        self.engine = engine
        self.onOpen = onOpen
    }

    private var sections: [ChatHistorySection] {
        ChatHistoryGrouping.sections(from: engine.summaries)
    }

    private var searchHits: [ChatSearchHit] {
        engine.search(search)
    }

    public var body: some View {
        List {
            if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ForEach(searchHits) { hit in
                    Button {
                        Task { await engine.open(hit.chat) }
                        onOpen()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.title.isEmpty ? "New chat" : hit.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            if !hit.excerpt.isEmpty {
                                Text(hit.excerpt)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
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
                    Section(section.title) {
                        ForEach(section.items) { summary in
                            row(summary)
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Search chats")
        .overlay {
            if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if sections.isEmpty {
                    VStack(spacing: 12) {
                        Text("No chats yet").foregroundStyle(.secondary)
                        Button("New chat", systemImage: "square.and.pencil") {
                            engine.newChat()
                            onOpen()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else if searchHits.isEmpty {
                Text("No matches").foregroundStyle(.secondary)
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
                        .foregroundStyle(.secondary)
                }
                Text(summary.title.isEmpty ? "New chat" : summary.title)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(summary.id == engine.chat.id ? Color.accentColor.opacity(0.14) : nil)
        .swipeActions {
            Button("Delete", role: .destructive) { Task { await engine.delete(summary.id) } }
            Button(summary.pinned ? "Unpin" : "Pin") { Task { await engine.pin(summary.id, !summary.pinned) } }
                .tint(.orange)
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
