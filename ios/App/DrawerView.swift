import FridayChat
import SwiftUI

struct DrawerContainer<Main: View, Drawer: View>: View {
    @Binding var isOpen: Bool
    @ViewBuilder let main: () -> Main
    @ViewBuilder let drawer: () -> Drawer

    @State private var dragTranslation: CGFloat = 0
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.84, 330)
            let base: CGFloat = isOpen ? width : 0
            let current = min(max(base + dragTranslation, 0), width)
            let progress = width > 0 ? current / width : 0

            ZStack(alignment: .leading) {
                main()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .offset(x: current)
                    .overlay {
                        if progress > 0.01 {
                            Color.black.opacity(0.32 * progress)
                                .ignoresSafeArea()
                                .offset(x: current)
                                .onTapGesture {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                        isOpen = false
                                    }
                                }
                        }
                    }

                drawer()
                    .frame(width: width, height: geo.size.height)
                    .background(Color(.systemBackground))
                    .overlay(alignment: .trailing) {
                        Rectangle()
                            .fill(ChatTheme.hairline)
                            .frame(width: 0.5)
                            .ignoresSafeArea()
                    }
                    .offset(x: current - width)
                    .shadow(color: .black.opacity(0.14 * progress), radius: 16, x: 4, y: 0)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 16, coordinateSpace: .global)
                    .onChanged { value in
                        let horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.2
                        if !dragging {
                            guard horizontal else { return }
                            if !isOpen && value.translation.width > 0 && !startsOnSideScroller(value.startLocation) {
                                dragging = true
                            } else if isOpen && value.translation.width < 0 {
                                dragging = true
                            } else {
                                return
                            }
                        }
                        dragTranslation = value.translation.width
                    }
                    .onEnded { value in
                        guard dragging else { return }
                        dragging = false
                        let projected = base + value.predictedEndTranslation.width
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            isOpen = projected > width * 0.45
                            dragTranslation = 0
                        }
                    }
            )
            .animation(dragging ? nil : .spring(response: 0.28, dampingFraction: 0.88), value: isOpen)
        }
    }

    private func startsOnSideScroller(_ point: CGPoint) -> Bool {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        var view = window?.hitTest(point, with: nil)
        while let current = view {
            if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 { return true }
            view = current.superview
        }
        return false
    }
}

struct HistoryDrawerView: View {
    @ObservedObject var engine: ChatEngine
    @ObservedObject var session: Session
    @Binding var isOpen: Bool
    @State var search: String
    let onOpenContext: () -> Void
    let onOpenSettings: () -> Void

    @State private var renaming: ChatSummary?
    @State private var renameText = ""

    init(engine: ChatEngine, session: Session, isOpen: Binding<Bool>, initialSearch: String = "",
         onOpenContext: @escaping () -> Void, onOpenSettings: @escaping () -> Void) {
        self.engine = engine
        self.session = session
        _isOpen = isOpen
        _search = State(initialValue: initialSearch)
        self.onOpenContext = onOpenContext
        self.onOpenSettings = onOpenSettings
    }

    private var trimmedSearch: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var sections: [ChatHistorySection] { ChatHistoryGrouping.sections(from: engine.summaries) }
    private var searchHits: [ChatSearchHit] { engine.search(trimmedSearch) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("Search", text: $search)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .autocorrectionDisabled()
                    if !search.isEmpty {
                        Button {
                            search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))

                Button {
                    ChatHaptics.tap()
                    engine.newChat()
                    search = ""
                    isOpen = false
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New chat")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if !trimmedSearch.isEmpty {
                        if searchHits.isEmpty {
                            Text("No matches for \"\(trimmedSearch)\"")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 48)
                        } else {
                            ForEach(searchHits) { hit in
                                Button {
                                    isOpen = false
                                    Task { await engine.open(hit.chat) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(hit.title.isEmpty ? "New chat" : hit.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if !hit.excerpt.isEmpty {
                                            Text(hit.excerpt)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(hit.chat == engine.chat.id ? ChatTheme.surfaceSubtle : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        Button {
                            ChatHaptics.tap()
                            engine.newChat()
                            isOpen = false
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "square.and.pencil")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 22)
                                Text("New chat")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(engine.chat.messages.isEmpty ? ChatTheme.surfaceSubtle : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if sections.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.title2)
                                    .foregroundStyle(.tertiary)
                                Text("No chats yet")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text("Start a new conversation with Friday.")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .multilineTextAlignment(.center)
                                Button {
                                    ChatHaptics.tap()
                                    engine.newChat()
                                    isOpen = false
                                } label: {
                                    Label("New chat", systemImage: "square.and.pencil")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.borderedProminent)
                                .padding(.top, 4)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                            .padding(.horizontal, 16)
                        } else {
                            ForEach(sections) { section in
                                Text(section.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.top, 14)
                                    .padding(.bottom, 4)

                                ForEach(section.items) { summary in
                                    historyRow(summary)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .refreshable { await engine.refresh() }

            Divider()

            VStack(spacing: 2) {
                Button {
                    ChatHaptics.tap()
                    isOpen = false
                    onOpenContext()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "brain")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(Color.accentColor.opacity(0.12), in: Circle())
                        Text("Context")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    ChatHaptics.tap()
                    isOpen = false
                    onOpenSettings()
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().fill(Color.accentColor.opacity(0.16))
                            Text(accountInitial)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(displayEmail)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("Settings")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "gearshape")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 6)
        }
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

    private var displayEmail: String {
        if let email = session.email, !email.isEmpty { return email }
        #if DEBUG
        if SampleScreen.enabled { return "kristian@friday.dev" }
        #endif
        return "Friday Account"
    }

    private var accountInitial: String {
        String(displayEmail.prefix(1)).uppercased()
    }

    private func historyRow(_ summary: ChatSummary) -> some View {
        let selected = summary.id == engine.chat.id && !engine.chat.messages.isEmpty
        return Button {
            ChatHaptics.tap()
            isOpen = false
            Task { await engine.open(summary.id) }
        } label: {
            HStack(spacing: 8) {
                if summary.pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(summary.title.isEmpty ? "New chat" : summary.title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(selected ? ChatTheme.surfaceSubtle : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
