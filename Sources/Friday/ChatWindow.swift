import AppKit
import FridayChat
import FridayUI
import SwiftUI

struct ChatPane: View {
    @ObservedObject var engine: ChatEngine
    @ObservedObject private var relay = Relay.shared
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @State private var draft = ""
    @State private var composerFocused = false
    @State private var sendPulse = 0

    var body: some View {
        ZStack {
            if engine.chat.messages.isEmpty {
                FridayLivingBackdrop(active: true, pulse: sendPulse)
            } else {
                ChatTheme.background.ignoresSafeArea()
            }

            VStack(spacing: 0) {
                ForEach(relay.pending, id: \.self) { task in
                    HStack(spacing: FridayStyle.Space.md) {
                        Image(systemName: "iphone")
                            .foregroundStyle(ChatTheme.mint)
                        Text(task)
                            .foregroundStyle(ChatTheme.inkPrimary)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Dismiss") { relay.dismiss(task) }
                        Button("Run") { relay.approve(task) }
                            .buttonStyle(.borderedProminent)
                            .tint(ChatTheme.mint)
                    }
                    .padding(FridayStyle.Space.md)
                    .fridayGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding([.horizontal, .top], FridayStyle.Space.md)
                    .frame(maxWidth: 760)
                }
                if engine.chat.messages.isEmpty {
                    EmptySuggestionsView(draft: draft, composerFocused: composerFocused)
                } else {
                    ThreadView(engine: engine)
                }
                ComposerView(
                    text: $draft,
                    replying: engine.replying,
                    onFocusChange: { composerFocused = $0 },
                    onSend: send,
                    onStop: engine.stop
                )
                .frame(maxWidth: 760)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func send() {
        sendPulse += 1
        Chat.shared.send(draft)
        draft = ""
    }
}

private struct ChatWindowView: View {
    @ObservedObject var engine: ChatEngine
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    FridayEyeBadge(
                        inputs: FaceInputs(phase: engine.replying ? .speaking : .idle, awake: true, startAwake: true, speechBounce: engine.replying),
                        width: 30,
                        height: 18,
                        animated: engine.replying,
                        glow: engine.replying
                    )
                    Text("Friday")
                        .font(ChatTheme.doto(size: 16, weight: 800))
                        .foregroundStyle(ChatTheme.inkPrimary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                ChatListView(engine: engine) {}
            }
            .background(ChatTheme.canvasElevated)
            .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 360)
        } detail: {
            ChatPane(engine: engine)
                .navigationTitle(engine.chat.title.isEmpty ? "Friday" : engine.chat.title)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Picker("Model", selection: $engine.mode) {
                            ForEach(ChatMode.allCases, id: \.self) { Text($0.title).help($0.detail).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("New Chat", systemImage: "square.and.pencil") { Chat.shared.newChat() }
                            .keyboardShortcut("n", modifiers: .command)
                    }
                }
        }
        .tint(ChatTheme.mint)
        .task { await engine.refresh() }
    }
}

struct ChatPage: View {
    @ObservedObject private var engine = Chat.shared.engine

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
            HStack(spacing: FridayStyle.Space.sm) {
                Button("Open Chat") { ChatWindow.shared.show(fullScreen: false) }.buttonStyle(.borderedProminent)
                Button("Full Screen") { ChatWindow.shared.show(fullScreen: true) }
                Button("New Chat") {
                    Chat.shared.newChat()
                    ChatWindow.shared.show(fullScreen: false)
                }
            }
            ChatListView(engine: engine) { ChatWindow.shared.show(fullScreen: false) }
                .scrollContentBackground(.hidden)
        }
        .padding(FridayStyle.Space.md)
        .task { await engine.refresh() }
    }
}

@MainActor
final class ChatWindow {
    static let shared = ChatWindow()
    private(set) var window: NSWindow?

    func show(fullScreen: Bool, activate: Bool = true) {
        let target = window ?? make()
        window = target
        guard activate else {
            target.orderFrontRegardless()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        target.makeKeyAndOrderFront(nil)
        if fullScreen, !target.styleMask.contains(.fullScreen) { target.toggleFullScreen(nil) }
    }

    private func make() -> NSWindow {
        let created = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
        created.title = "Friday"
        created.isReleasedWhenClosed = false
        created.collectionBehavior = [.fullScreenPrimary]
        created.setFrameAutosaveName("FridayChat")
        created.contentView = NSHostingView(rootView: ChatWindowView(engine: Chat.shared.engine))
        if created.frame.origin == .zero { created.center() }
        FridayWindows.include(created)
        return created
    }

    static func shots(_ arguments: [String]) async -> Bool {
        let folder = URL(fileURLWithPath: arguments.first ?? NSTemporaryDirectory() + "friday-chat-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let engine = Chat.shared.engine
        func capture(_ name: String) async -> Bool {
            guard let window = shared.window else { return false }
            window.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(600))
            let ok = await DashboardSelftest.captureWindow(window, to: folder.appendingPathComponent(name + ".png"))
            print("\(ok ? "shot" : "failed shot"): \(folder.appendingPathComponent(name + ".png").path)")
            return ok
        }
        func settled(_ name: Notification.Name) async {
            guard let window = shared.window else { return }
            await withTaskGroup(of: Void.self) { group in
                group.addTask { for await _ in NotificationCenter.default.notifications(named: name, object: window) { return } }
                group.addTask { try? await Task.sleep(for: .seconds(6)) }
                await group.next()
                group.cancelAll()
            }
        }

        let long = (1...80).map { index in
            ChatMessage(role: index % 2 == 1 ? .user : .friday,
                        text: index % 2 == 1 ? "Question \(index / 2 + 1) about the long thread"
                            : "## Answer \(index / 2)\n\nA paragraph with **bold** text and `code`, so the thread has real markdown to lay out.\n\n- one\n- two\n\n```swift\nlet row = \(index)\n```")
        }
        await engine.record(long, title: "Long thread")
        let longID = engine.chat.id
        Config.relayAutomatic = false
        let task = "Say hello from the Mac in five words."
        Relay.shared.receive(task)
        shared.show(fullScreen: false, activate: false)
        guard Relay.shared.pending == [task], await capture("chat-long-with-task") else { return false }

        if let scroll = shared.window?.contentView?.descendants(NSScrollView.self).max(by: {
            ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
        }) {
            let started = Date()
            scroll.documentView?.scroll(.zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            shared.window?.displayIfNeeded()
            print("chat-shots: long thread of \(long.count) messages, document \(Int(scroll.documentView?.frame.height ?? 0)) pt, scroll to top drew in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        }
        guard await capture("chat-long-top") else { return false }

        Relay.shared.approve(task)
        for await chat in engine.$chat.values where chat.messages.last(where: { $0.role == .friday })?.text.isEmpty == false { break }
        let streamed = engine.replying
        guard await capture("chat-streaming") else { return false }
        for await replying in engine.$replying.values where !replying { break }
        let answer = engine.chat.messages.last { $0.role == .friday }?.text ?? ""
        print("chat-shots: the approved task ran, reply while still streaming: \(streamed), answer: \(answer)")
        guard engine.failure == nil, !answer.isEmpty, Relay.shared.pending.isEmpty, await capture("chat-reply") else { return false }

        await engine.open(longID)
        guard engine.chat.messages.count == long.count, engine.summaries.count >= 2 else { return false }
        shared.show(fullScreen: true)
        await settled(NSWindow.didEnterFullScreenNotification)
        let full = shared.window?.styleMask.contains(.fullScreen) == true
        let shot = await capture("chat-fullscreen")
        shared.window?.toggleFullScreen(nil)
        await settled(NSWindow.didExitFullScreenNotification)
        shared.window?.close()
        print("chat-shots: full screen entered: \(full)")
        return full && shot
    }
}

private extension NSView {
    func descendants<T: NSView>(_ type: T.Type) -> [T] {
        subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + $0.descendants(type) }
    }
}
