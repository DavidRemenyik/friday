import SwiftUI

public struct ThreadView: View {
    @ObservedObject var engine: ChatEngine
    @State private var scroll = ScrollState()

    public init(engine: ChatEngine) {
        self.engine = engine
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(engine.chat.messages) { message in
                            MessageRow(message: message,
                                       working: message.id == engine.replyID ? engine.action : nil)
                                .equatable()
                        }
                        if let failure = engine.failure {
                            Label(failure, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red)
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
                Image(systemName: "arrow.down").font(.body.weight(.semibold)).padding(10)
                    .background(.regularMaterial, in: Circle())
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

private struct MessageRow: View, Equatable {
    let message: ChatMessage
    let working: String?

    var body: some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(Array(message.images.enumerated()), id: \.offset) { _, image in
                    if let picture = picture(image) {
                        picture.resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                if !message.text.isEmpty {
                    Text(message.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(message.actions, id: \.self) { action in
                    Label(action, systemImage: "sparkle").font(.footnote).foregroundStyle(.secondary)
                }
                if message.text.isEmpty, let working {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(working.isEmpty ? "Thinking" : working).font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    MarkdownView(message.text)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func picture(_ base64: String) -> Image? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        #if canImport(UIKit)
        return UIImage(data: data).map(Image.init(uiImage:))
        #else
        return NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }
}

public struct ComposerView: View {
    @Binding var text: String
    let replying: Bool
    let attachments: Int
    let onAttach: (() -> Void)?
    let onSend: () -> Void
    let onStop: () -> Void
    @FocusState private var focused: Bool

    public init(text: Binding<String>, replying: Bool, attachments: Int = 0, onAttach: (() -> Void)? = nil,
                onSend: @escaping () -> Void, onStop: @escaping () -> Void) {
        _text = text
        self.replying = replying
        self.attachments = attachments
        self.onAttach = onAttach
        self.onSend = onSend
        self.onStop = onStop
    }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments == 0 }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if let onAttach {
                Button(action: onAttach) {
                    Image(systemName: attachments > 0 ? "photo.fill" : "plus").font(.title3).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a photo")
            }
            TextField("Ask Friday", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...8)
                .focused($focused)
                .padding(.vertical, 8)
                .onSubmit { if !replying && !empty { onSend() } }
            Button(action: replying ? onStop : onSend) {
                Image(systemName: replying ? "stop.fill" : "arrow.up").font(.body.weight(.bold)).frame(width: 34, height: 34)
                    .foregroundStyle(.white)
                    .background(replying || !empty ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!replying && empty)
            .accessibilityLabel(replying ? "Stop" : "Send")
        }
        .padding(.leading, onAttach == nil ? 16 : 6)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

public struct ChatListView: View {
    @ObservedObject var engine: ChatEngine
    let onOpen: () -> Void
    @State private var search = ""

    public init(engine: ChatEngine, onOpen: @escaping () -> Void) {
        self.engine = engine
        self.onOpen = onOpen
    }

    private var shown: [ChatSummary] {
        search.isEmpty ? engine.summaries : engine.summaries.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    public var body: some View {
        List {
            ForEach(shown) { summary in
                Button {
                    Task { await engine.open(summary.id) }
                    onOpen()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.title.isEmpty ? "New chat" : summary.title).lineLimit(1)
                        Text(Date(timeIntervalSince1970: summary.updated), format: .relative(presentation: .named))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(summary.id == engine.chat.id ? Color.accentColor.opacity(0.14) : nil)
                .swipeActions {
                    Button("Delete", role: .destructive) { Task { await engine.delete(summary.id) } }
                }
                .contextMenu {
                    Button("Delete", role: .destructive) { Task { await engine.delete(summary.id) } }
                }
            }
        }
        .searchable(text: $search, prompt: "Search chats")
        .overlay {
            if shown.isEmpty {
                Text(search.isEmpty ? "No chats yet" : "No matches").foregroundStyle(.secondary)
            }
        }
        .refreshable { await engine.refresh() }
    }
}
