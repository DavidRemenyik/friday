import AppKit
import FridayUI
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
    private var defaultsObserver: NSObjectProtocol?
    private var outsideClicks: Any?
    private static let defaultSize = NSSize(width: 400, height: 540)

    var window: NSWindow? { panel }

    func toggle(near: NSRect? = nil) {
        if let panel, panel.isVisible {
            panel.close()
        } else {
            show(near: near)
        }
    }

    func show(near: NSRect? = nil, activate: Bool = true) {
        let target = ensurePanel()
        let screen = screenFor(near) ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let current = target.frame.size
            let size = current.width >= 320 && current.height >= 360 ? current : Self.defaultSize
            target.setFrame(Self.anchoredFrame(size: size, near: near, visible: screen.visibleFrame), display: true)
        }
        guard activate else { target.orderFrontRegardless(); return }
        NSApp.activate(ignoringOtherApps: true)
        target.makeKeyAndOrderFront(nil)
        if outsideClicks == nil {
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.close() }
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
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
        var styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable, .utilityWindow]
        if #available(macOS 26, *) {
            styleMask.insert(.fullSizeContentView)
        }
        let created = ChatPanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        created.title = "Friday Chat"
        if #available(macOS 26, *) {
            created.titlebarAppearsTransparent = true
            created.titleVisibility = .hidden
            created.isOpaque = false
            created.backgroundColor = .clear
        }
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
        if #available(macOS 26, *) {
            let host = GlassWindowHostView(rootView: ChatWindowView(preview: preview), cornerRadius: 16)
            host.frame = NSRect(origin: .zero, size: Self.defaultSize)
            created.contentView = host
        } else {
            let hosting = NSHostingController(rootView: ChatWindowView(preview: preview))
            hosting.sizingOptions = []
            created.contentViewController = hosting
        }
        created.setContentSize(Self.defaultSize)
        panel = created
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.panel?.invalidateShadow()
                }
            }
        }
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
        let x: CGFloat
        let y: CGFloat

        if let near {
            let gap: CGFloat = 10
            x = near.midX > visible.midX ? near.minX - width - gap : near.maxX + gap
            y = near.maxY - height
        } else {
            x = visible.midX - width / 2
            y = bounds.maxY - height - 36
        }

        let clampedX = min(max(x, bounds.minX), bounds.maxX - width)
        let clampedY = min(max(y, bounds.minY), bounds.maxY - height)
        return NSRect(x: round(clampedX), y: round(clampedY), width: width, height: height)
    }
}

private enum ChatWindowPalette {
    static let bubbleRadius: CGFloat = 17
    static let tailRadius: CGFloat = 5
    static let bubbleGap: CGFloat = 5
    static let inputRadius: CGFloat = 18
    static let headerButtonSize: CGFloat = 24
    static let headerButtonRadius: CGFloat = 7
    static let sendButtonSize: CGFloat = 24

    static func assistantBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x3a / 255.0, green: 0x3a / 255.0, blue: 0x3e / 255.0).opacity(0.85)
            : Color.white.opacity(0.88)
    }

    static func assistantFg(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.95)
            : Color(red: 0x0a / 255.0, green: 0x0a / 255.0, blue: 0x0a / 255.0)
    }

    static func inputBg(_ scheme: ColorScheme, focused: Bool) -> Color {
        if scheme == .dark {
            return focused
                ? Color(red: 0x3a / 255.0, green: 0x3a / 255.0, blue: 0x3e / 255.0).opacity(0.90)
                : Color(red: 0x34 / 255.0, green: 0x34 / 255.0, blue: 0x38 / 255.0).opacity(0.82)
        }
        return focused ? Color.white.opacity(0.93) : Color.white.opacity(0.84)
    }

    static func inputBorder(_ scheme: ColorScheme, focused: Bool) -> Color {
        if scheme == .dark {
            return Color.white.opacity(focused ? 0.30 : 0.16)
        }
        return Color.black.opacity(focused ? 0.36 : 0.18)
    }

    static func inputPlaceholder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.35) : Color.black.opacity(0.42)
    }

    static func headerBtnBg(_ scheme: ColorScheme, hovered: Bool) -> Color {
        if scheme == .dark {
            return Color.white.opacity(hovered ? 0.20 : 0.12)
        }
        return Color.white.opacity(hovered ? 0.92 : 0.60)
    }

    static func headerBtnFg(_ scheme: ColorScheme, hovered: Bool) -> Color {
        if scheme == .dark {
            return Color.white.opacity(hovered ? 0.95 : 0.70)
        }
        return Color.black.opacity(hovered ? 1.0 : 0.55)
    }

    static func chipBg(_ scheme: ColorScheme, hovered: Bool) -> Color {
        if scheme == .dark {
            return Color.white.opacity(hovered ? 0.14 : 0.07)
        }
        return Color.black.opacity(hovered ? 0.10 : 0.05)
    }

    static func chipBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.14)
    }

    static func chipFg(_ scheme: ColorScheme, hovered: Bool) -> Color {
        if scheme == .dark {
            return Color.white.opacity(hovered ? 0.95 : 0.70)
        }
        return Color.black.opacity(hovered ? 1.0 : 0.86)
    }
}

private enum ChatWindowIconKind {
    case newChat, dashboard, sendArrow
}

private struct ChatWindowIcon: Shape {
    let kind: ChatWindowIconKind

    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 16
        let sy = rect.height / 16
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var path = Path()
        switch kind {
        case .newChat:
            path.move(to: p(8, 3))
            path.addLine(to: p(8, 13))
            path.move(to: p(3, 8))
            path.addLine(to: p(13, 8))
        case .dashboard:
            let r = CGSize(width: 1.0 * sx, height: 1.0 * sy)
            for (x, y) in [(2.5, 2.5), (9.0, 2.5), (2.5, 9.0), (9.0, 9.0)] {
                path.addRoundedRect(
                    in: CGRect(x: rect.minX + x * sx, y: rect.minY + y * sy, width: 4.5 * sx, height: 4.5 * sy),
                    cornerSize: r
                )
            }
        case .sendArrow:
            path.move(to: p(8, 12.2))
            path.addLine(to: p(8, 3.8))
            path.move(to: p(4.5, 7.2))
            path.addLine(to: p(8, 3.6))
            path.addLine(to: p(11.5, 7.2))
        }
        return path
    }
}

private struct ChatWindowView: View {
    @ObservedObject private var chat = Chat.shared
    @ObservedObject var preview: ChatPreviewModel
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var draft = ""
    @State private var hoveredHeaderButton: String?
    @State private var hoveredChip: String?
    @State private var sendHovered = false
    @FocusState private var inputFocused: Bool

    private var effectiveGlassStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(effectiveGlassStyle, reduceTransparency: reduceTransparency)
    }

    private var displayedMessages: [Chat.Message] { preview.messages ?? chat.messages }
    private var isPreview: Bool { preview.messages != nil || preview.actionText != nil }
    private var isReplying: Bool { preview.actionText != nil || chat.replying }
    private var activeToolText: String {
        (preview.actionText ?? chat.actionText).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private let starters = [
        "What apps are open?",
        "What’s on my Today list?",
        "Summarize what you remember",
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            transcript
            if displayedMessages.isEmpty && !isReplying {
                suggestionChips
            }
            composer
        }
        .background(isGlassActive ? Color.clear : Color(nsColor: .windowBackgroundColor))
        .tint(FridayChatColors.accent(colorScheme))
        .onAppear { inputFocused = true }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Spacer()
            headerButton(id: "new", icon: .newChat, help: "New Chat (⌘N)") {
                chat.newChat()
            }
            headerButton(id: "dashboard", icon: .dashboard, help: "Open Dashboard (⌘,)") {
                DashboardWindow.shared.show(page: .home)
            }
        }
        .padding(.top, 13)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }

    private func headerButton(id: String, icon: ChatWindowIconKind, help: String, action: @escaping () -> Void) -> some View {
        let hovered = hoveredHeaderButton == id
        return Button(action: action) {
            RoundedRectangle(cornerRadius: ChatWindowPalette.headerButtonRadius, style: .continuous)
                .fill(ChatWindowPalette.headerBtnBg(colorScheme, hovered: hovered))
                .overlay(
                    RoundedRectangle(cornerRadius: ChatWindowPalette.headerButtonRadius, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08),
                            lineWidth: 0.5
                        )
                )
                .frame(width: ChatWindowPalette.headerButtonSize, height: ChatWindowPalette.headerButtonSize)
                .overlay(
                    ChatWindowIcon(kind: icon)
                        .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 13, height: 13)
                        .foregroundStyle(ChatWindowPalette.headerBtnFg(colorScheme, hovered: hovered))
                )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                if inside {
                    hoveredHeaderButton = id
                } else if hoveredHeaderButton == id {
                    hoveredHeaderButton = nil
                }
            }
        }
        .help(help)
    }

    private var transcript: some View {
        GeometryReader { geo in
            let maxBubbleW = max(160, (geo.size.width - 36) * 0.80)
            ScrollViewReader { proxy in
                ZStack {
                    if displayedMessages.isEmpty && !isReplying {
                        Text("Ask Friday anything.")
                            .font(.system(size: 12))
                            .foregroundStyle(colorScheme == .dark ? Color.white : Color(red: 0x0a / 255.0, green: 0x0a / 255.0, blue: 0x0a / 255.0))
                            .opacity(0.50)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: ChatWindowPalette.bubbleGap) {
                                ForEach(displayedMessages) { message in
                                    MessageBubble(
                                        message: message,
                                        maxWidth: maxBubbleW,
                                        animateIn: !isPreview && !reduceMotion
                                    )
                                    .id(message.id)
                                }

                                if isReplying {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if !activeToolText.isEmpty {
                                            ToolActivityLine(
                                                text: activeToolText,
                                                reduceMotion: reduceMotion
                                            )
                                        }
                                        ThinkingBubble(reduceMotion: reduceMotion)
                                    }
                                    .padding(.top, 2)
                                    .id("working-indicator")
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                            .padding(.bottom, 16)
                        }
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.hidden)
                        .onChange(of: displayedMessages.count) { _, _ in scrollToBottom(proxy) }
                        .onChange(of: isReplying) { _, _ in scrollToBottom(proxy) }
                        .onAppear { scrollToBottom(proxy) }
                    }
                }
            }
        }
    }

    private var suggestionChips: some View {
        ChipFlowLayout(spacing: 5) {
            ForEach(starters, id: \.self) { prompt in
                let hovered = hoveredChip == prompt
                Button {
                    chat.send(prompt)
                } label: {
                    Text(prompt)
                        .font(.system(size: 11))
                        .foregroundStyle(ChatWindowPalette.chipFg(colorScheme, hovered: hovered))
                        .padding(.vertical, 4)
                        .padding(.horizontal, 10)
                        .background(
                            Capsule(style: .continuous)
                                .fill(ChatWindowPalette.chipBg(colorScheme, hovered: hovered))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(ChatWindowPalette.chipBorder(colorScheme), lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.12)) {
                        if inside {
                            hoveredChip = prompt
                        } else if hoveredChip == prompt {
                            hoveredChip = nil
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                ZStack(alignment: .leading) {
                    if draft.isEmpty {
                        Text("Message Friday…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(ChatWindowPalette.inputPlaceholder(colorScheme))
                            .padding(.top, 9)
                            .padding(.bottom, 9)
                            .padding(.leading, 14)
                            .allowsHitTesting(false)
                    }

                    TextField("", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .lineSpacing(3)
                        .lineLimit(1...5)
                        .foregroundStyle(colorScheme == .dark ? Color.white : Color(red: 0x0a / 255.0, green: 0x0a / 255.0, blue: 0x0a / 255.0))
                        .focused($inputFocused)
                        .padding(.top, 9)
                        .padding(.trailing, 46)
                        .padding(.bottom, 9)
                        .padding(.leading, 14)
                        .onKeyPress(.return) {
                            if NSEvent.modifierFlags.contains(.shift) {
                                return .ignored
                            }
                            sendDraft()
                            return .handled
                        }
                }
                .frame(minHeight: 44, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ChatWindowPalette.inputRadius, style: .continuous)
                        .fill(ChatWindowPalette.inputBg(colorScheme, focused: inputFocused))
                        .shadow(
                            color: Color.black.opacity(colorScheme == .dark ? 0.14 : 0.07),
                            radius: inputFocused ? 8 : 5,
                            x: 0,
                            y: 2
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ChatWindowPalette.inputRadius, style: .continuous)
                        .strokeBorder(ChatWindowPalette.inputBorder(colorScheme, focused: inputFocused), lineWidth: 1)
                )
                .animation(.easeOut(duration: 0.15), value: inputFocused)

                Button(action: sendDraft) {
                    Circle()
                        .fill(FridayChatColors.accent(colorScheme).opacity(sendHovered && canSend ? 1 : 0.9))
                        .frame(width: ChatWindowPalette.sendButtonSize, height: ChatWindowPalette.sendButtonSize)
                        .overlay(
                            ChatWindowIcon(kind: .sendArrow)
                                .stroke(style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
                                .frame(width: 12, height: 12)
                                .foregroundStyle(FridayChatColors.userInk(colorScheme))
                        )
                }
                .buttonStyle(.plain)
                .opacity(canSend ? 1.0 : 0.25)
                .disabled(!canSend)
                .onHover { sendHovered = $0 }
                .animation(.easeOut(duration: 0.12), value: canSend)
                .padding(.trailing, 8)
                .padding(.bottom, 10)
                .help("Send")
            }

            if isReplying && !isPreview {
                Text("Replying — messages you send now are queued.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.top, 4)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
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
    let maxWidth: CGFloat
    let animateIn: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false

    var body: some View {
        HStack {
            if message.fromUser { Spacer(minLength: 0) }

            renderedText
                .font(.system(size: 12))
                .lineSpacing(4.2)
                .textSelection(.enabled)
                .foregroundStyle(message.fromUser ? FridayChatColors.userInk(colorScheme) : ChatWindowPalette.assistantFg(colorScheme))
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .background(bubbleBackground)
                .overlay(bubbleBorder)
                .frame(maxWidth: maxWidth, alignment: message.fromUser ? .trailing : .leading)
                .opacity(message.fromUser || !animateIn || appeared ? 1 : 0)
                .onAppear {
                    guard !message.fromUser && animateIn && !appeared else { return }
                    withAnimation(.easeOut(duration: 0.24)) {
                        appeared = true
                    }
                }

            if !message.fromUser { Spacer(minLength: 0) }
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
            topLeadingRadius: ChatWindowPalette.bubbleRadius,
            bottomLeadingRadius: message.fromUser ? ChatWindowPalette.bubbleRadius : ChatWindowPalette.tailRadius,
            bottomTrailingRadius: message.fromUser ? ChatWindowPalette.tailRadius : ChatWindowPalette.bubbleRadius,
            topTrailingRadius: ChatWindowPalette.bubbleRadius,
            style: .continuous
        )
    }

    private var bubbleBackground: some View {
        bubbleShape.fill(message.fromUser ? FridayChatColors.accent(colorScheme) : ChatWindowPalette.assistantBg(colorScheme))
    }

    @ViewBuilder
    private var bubbleBorder: some View {
        if !message.fromUser && colorScheme == .light {
            bubbleShape.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
        }
    }
}

private struct ToolActivityLine: View {
    let text: String
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let phase = (t.truncatingRemainder(dividingBy: 1.1) + 1.1).truncatingRemainder(dividingBy: 1.1) / 1.1
            let pulse = reduceMotion ? 0.75 : (0.5 - 0.5 * cos(phase * 2 * .pi))

            HStack(spacing: 7) {
                Circle()
                    .fill(FridayChatColors.accent(colorScheme).opacity(0.85))
                    .frame(width: 6, height: 6)
                    .opacity(0.32 + 0.68 * pulse)
                    .scaleEffect(0.82 + 0.18 * pulse)

                Text(text)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.60) : Color(white: 0.12))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
        }
    }
}

private struct ThinkingBubble: View {
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: ChatWindowPalette.bubbleRadius,
            bottomLeadingRadius: ChatWindowPalette.tailRadius,
            bottomTrailingRadius: ChatWindowPalette.bubbleRadius,
            topTrailingRadius: ChatWindowPalette.bubbleRadius,
            style: .continuous
        )
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    let raw = (t - Double(index) * 0.2).truncatingRemainder(dividingBy: 1.2)
                    let phase = (raw < 0 ? raw + 1.2 : raw) / 1.2
                    let lift = reduceMotion ? 0.5 : (phase < 0.6 ? sin(phase / 0.6 * .pi) : 0)
                    Circle()
                        .fill(FridayChatColors.accent(colorScheme).opacity(0.70))
                        .frame(width: 5, height: 5)
                        .opacity(0.35 + 0.55 * lift)
                        .offset(y: reduceMotion ? 0 : -3 * lift)
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 11)
            .background(shape.fill(ChatWindowPalette.assistantBg(colorScheme)))
            .overlay {
                if colorScheme == .light {
                    shape.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                }
            }
        }
    }
}

private struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 360
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0

        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxW {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0

        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}
