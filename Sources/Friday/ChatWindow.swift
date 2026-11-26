import AppKit
import SwiftUI

private final class ChatPanel: NSPanel {
    var onDashboard: () -> Void = {}
    var onNewChat: () -> Void = {}

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 {
            close()
            return true
        }
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case ",":
                onDashboard()
                return true
            case "n":
                onNewChat()
                return true
            case "w":
                close()
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
private final class ChatPreviewModel: ObservableObject {
    @Published var messages: [Chat.Message]?
    @Published var actionText: String?
}

@MainActor
final class ChatWindow: NSObject, NSWindowDelegate {
    static let shared = ChatWindow()

    private let preview = ChatPreviewModel()
    private var panel: ChatPanel?
    private static let defaultSize = NSSize(width: 400, height: 540)

    var window: NSWindow? { panel }

    func toggle(near: NSRect? = nil) {
        if let panel, panel.isVisible {
            panel.close()
        } else {
            show(near: near)
        }
    }

    func show(near: NSRect? = nil) {
        let target = ensurePanel()
        let screen = screenFor(near) ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let current = target.frame.size
            let size = current.width >= 320 && current.height >= 360 ? current : Self.defaultSize
            target.setFrame(Self.anchoredFrame(size: size, near: near, visible: screen.visibleFrame), display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        target.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.close()
    }

    func setPreview(messages: [Chat.Message]?, actionText: String?) {
        preview.messages = messages
        preview.actionText = actionText
    }

    private func ensurePanel() -> ChatPanel {
        if let panel { return panel }
        let hosting = NSHostingController(rootView: ChatWindowView(preview: preview))
        hosting.sizingOptions = []
        let created = ChatPanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        created.title = "Friday Chat"
        created.isFloatingPanel = true
        created.level = .floating
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.minSize = NSSize(width: 340, height: 380)
        created.maxSize = NSSize(width: 680, height: 920)
        created.delegate = self
        created.onDashboard = { DashboardWindow.shared.show(page: .home) }
        created.onNewChat = { Chat.shared.newChat() }
        created.contentViewController = hosting
        created.setContentSize(Self.defaultSize)
        panel = created
        return created
    }

    private func screenFor(_ rect: NSRect?) -> NSScreen? {
        guard let rect else { return nil }
        let center = NSPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens.first { $0.frame.intersects(rect) }
    }

    private static func anchoredFrame(size: NSSize, near: NSRect?, visible: NSRect) -> NSRect {
        let margin: CGFloat = 12
        let bounds = visible.insetBy(dx: margin, dy: margin)
        let width = min(size.width, bounds.width)
        let height = min(size.height, bounds.height)
        var x: CGFloat
        var y: CGFloat

        if let near {
            let gap: CGFloat = 10
            if near.midX > visible.midX {
                x = near.minX - width - gap
            } else {
                x = near.maxX + gap
            }
            y = near.maxY - height
        } else {
            x = visible.midX - width / 2
            y = bounds.maxY - height - 36
        }

        x = min(max(x, bounds.minX), bounds.maxX - width)
        y = min(max(y, bounds.minY), bounds.maxY - height)
        return NSRect(x: round(x), y: round(y), width: width, height: height)
    }
}

private struct ChatWindowView: View {
    @ObservedObject private var chat = Chat.shared
    @ObservedObject var preview: ChatPreviewModel
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    private var displayedMessages: [Chat.Message] { preview.messages ?? chat.messages }
    private var isReplying: Bool { preview.actionText != nil || chat.replying }
    private var workingText: String {
        let text = preview.actionText ?? chat.actionText
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Thinking…" : text
    }

    private let starters = [
        "What apps are open right now?",
        "What’s on my Today list?",
        "Summarize what you remember about me",
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            transcript
            Divider()
            composer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(FridayStyle.accent)
        .onAppear { inputFocused = true }
    }

    private var header: some View {
        HStack(spacing: FridayStyle.Space.sm) {
            Circle()
                .fill(FridayStyle.accent)
                .frame(width: 8, height: 8)
            Text("Friday")
                .font(.headline)
            Spacer()
            Button {
                chat.newChat()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("New Chat (⌘N)")

            Button {
                DashboardWindow.shared.show(page: .home)
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open Dashboard (⌘,)")
        }
        .padding(.horizontal, FridayStyle.Space.md)
        .padding(.vertical, FridayStyle.Space.sm)
        .background(.bar)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                    if displayedMessages.isEmpty && !isReplying {
                        emptyState
                    } else {
                        ForEach(displayedMessages) { message in
                            MessageBubble(message: message)
                                .id(message.id)
                        }
                        if isReplying {
                            workingRow
                                .id("working-indicator")
                        }
                    }
                }
                .padding(FridayStyle.Space.md)
            }
            .onChange(of: displayedMessages.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: isReplying) { _, _ in scrollToBottom(proxy) }
            .onAppear { scrollToBottom(proxy) }
        }
    }

    private var emptyState: some View {
        VStack(spacing: FridayStyle.Space.md) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 36))
                .foregroundStyle(FridayStyle.accent)
            VStack(spacing: 4) {
                Text("Ask Friday anything")
                    .font(.headline)
                Text("Text chat uses the same desktop tools and memory as voice.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: FridayStyle.Space.xs) {
                ForEach(starters, id: \.self) { prompt in
                    Button {
                        chat.send(prompt)
                    } label: {
                        Text(prompt)
                            .font(.caption)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, FridayStyle.Space.md)
                            .padding(.vertical, FridayStyle.Space.sm)
                            .background(
                                RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
                                    .fill(FridayStyle.subtleFill)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, FridayStyle.Space.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, FridayStyle.Space.xl)
        .padding(.horizontal, FridayStyle.Space.md)
    }

    private var workingRow: some View {
        HStack(spacing: FridayStyle.Space.sm) {
            ProgressView()
                .controlSize(.small)
            Text(workingText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, FridayStyle.Space.md)
        .padding(.vertical, FridayStyle.Space.sm)
        .background(
            RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
                .fill(FridayStyle.subtleFill)
        )
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
            HStack(spacing: FridayStyle.Space.sm) {
                TextField("Message Friday…", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($inputFocused)
                    .onSubmit(sendDraft)
                    .padding(.horizontal, FridayStyle.Space.md)
                    .padding(.vertical, FridayStyle.Space.sm)
                    .background(
                        RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
                            .fill(FridayStyle.cardFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
                            .strokeBorder(FridayStyle.border, lineWidth: 1)
                    )

                Button(action: sendDraft) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(canSend ? FridayStyle.accent : FridayStyle.statusMuted)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help("Send")
            }

            if isReplying {
                Text("Replying — messages you send now are queued.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
            }
        }
        .padding(FridayStyle.Space.md)
        .background(.bar)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        chat.send(text)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        if isReplying {
            proxy.scrollTo("working-indicator", anchor: .bottom)
        } else if let last = displayedMessages.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

private struct MessageBubble: View {
    let message: Chat.Message

    var body: some View {
        HStack {
            if message.fromUser { Spacer(minLength: 48) }

            renderedText
                .font(.callout)
                .textSelection(.enabled)
                .foregroundStyle(message.fromUser ? Color.white : Color.primary)
                .padding(.horizontal, FridayStyle.Space.md)
                .padding(.vertical, FridayStyle.Space.sm + 1)
                .background(bubbleBackground)
                .overlay(bubbleBorder)

            if !message.fromUser { Spacer(minLength: 48) }
        }
    }

    private var renderedText: Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: message.text, options: options) {
            return Text(attributed)
        }
        return Text(message.text)
    }

    private var bubbleShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: FridayStyle.Radius.lg,
            bottomLeadingRadius: message.fromUser ? FridayStyle.Radius.lg : FridayStyle.Radius.sm,
            bottomTrailingRadius: message.fromUser ? FridayStyle.Radius.sm : FridayStyle.Radius.lg,
            topTrailingRadius: FridayStyle.Radius.lg,
            style: .continuous
        )
    }

    private var bubbleBackground: some View {
        bubbleShape.fill(message.fromUser ? FridayStyle.accent : FridayStyle.cardFill)
    }

    @ViewBuilder
    private var bubbleBorder: some View {
        if !message.fromUser {
            bubbleShape.strokeBorder(FridayStyle.border, lineWidth: 1)
        }
    }
}
