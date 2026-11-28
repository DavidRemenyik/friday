import AppKit
import FridayUI
import SwiftUI

enum FridayStyle {
    static let accent = Color(red: 0.95, green: 0.46, blue: 0.14)
    static let accentSoft = Color(red: 0.95, green: 0.46, blue: 0.14).opacity(0.14)
    static let cardFill = Color(nsColor: .controlBackgroundColor)
    static let editorFill = Color(nsColor: .textBackgroundColor)
    static let subtleFill = Color.primary.opacity(0.05)
    static let border = Color.primary.opacity(0.10)
    static let statusOK = Color(red: 0.18, green: 0.72, blue: 0.36)
    static let statusWarn = Color(red: 0.95, green: 0.58, blue: 0.12)
    static let statusError = Color(red: 0.90, green: 0.26, blue: 0.26)
    static let statusMuted = Color.secondary.opacity(0.55)

    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 14
    }
}

struct StatusDot: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(color.opacity(0.28), lineWidth: 2).padding(-2))
    }
}

struct DashboardScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FridayStyle.Space.lg) {
                content
            }
            .padding(.horizontal, FridayStyle.Space.xl)
            .padding(.vertical, FridayStyle.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
    }
}

struct DashboardSection<Header: View, Content: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var effectiveStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(effectiveStyle, reduceTransparency: reduceTransparency)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FridayStyle.Radius.lg, style: .continuous)
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            header
                .font(.headline)
                .foregroundStyle(.primary)
                .padding(.horizontal, FridayStyle.Space.xs)

            VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                content
            }
            .padding(FridayStyle.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if #available(macOS 26, *), isGlassActive {
                    let isDark = colorScheme == .dark
                    let c = min(1, max(0, glassClarity))
                    let cardTintAlpha: Double = {
                        switch effectiveStyle {
                        case .tinted:
                            return isDark ? (0.58 - c * 0.24) : (0.76 - c * 0.24)
                        case .clear:
                            return isDark ? (0.42 - c * 0.14) : (0.62 - c * 0.18)
                        case .solid:
                            return 1.0
                        }
                    }()
                    let baseTint = isDark
                        ? Color(red: 0.08, green: 0.08, blue: 0.10)
                        : Color(red: 0.98, green: 0.98, blue: 1.0)
                    ZStack {
                        Color.clear
                            .glassEffect(.clear.tint(baseTint.opacity(cardTintAlpha)), in: shape)
                        shape.fill(baseTint.opacity(cardTintAlpha * 0.72))
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDark ? 0.28 : 0.78),
                                    isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.10)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.85
                        )
                    }
                } else {
                    shape
                        .fill(FridayStyle.cardFill)
                        .overlay(shape.strokeBorder(FridayStyle.border, lineWidth: 1))
                }
            }
        }
    }
}

extension DashboardSection where Header == Text {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.header = Text(title)
        self.content = content()
    }
}

extension DashboardSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.header = EmptyView()
        self.content = content()
    }
}

struct DashboardDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(height: 1)
    }
}

struct DashboardTileBackground: View {
    let selected: Bool

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(
            GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency),
            reduceTransparency: reduceTransparency
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
        let fill: Color = {
            if selected {
                return FridayStyle.accent.opacity(isGlassActive ? 0.22 : 0.14)
            }
            if isGlassActive {
                return colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.42)
            }
            return FridayStyle.subtleFill
        }()
        let stroke: Color = {
            if selected {
                return FridayStyle.accent.opacity(0.55)
            }
            if isGlassActive {
                return colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
            }
            return .clear
        }()
        shape
            .fill(fill)
            .overlay(shape.strokeBorder(stroke, lineWidth: selected ? 1.1 : 0.75))
    }
}

struct KeyCap: View {
    let label: String
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(
            GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency),
            reduceTransparency: reduceTransparency
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
        let base = Text(label)
            .font(.system(.caption, design: .rounded, weight: .semibold))
            .padding(.horizontal, FridayStyle.Space.sm)
            .padding(.vertical, 3)

        if #available(macOS 26, *), isGlassActive {
            base.glassEffect(.regular, in: shape)
        } else {
            base
                .background(shape.fill(FridayStyle.cardFill))
                .overlay(shape.strokeBorder(FridayStyle.border, lineWidth: 1))
        }
    }
}

enum DashboardPage: String, CaseIterable, Identifiable {
    case home
    case voice
    case appearance
    case memory
    case timeline
    case wiki
    case aboutYou
    case reminders
    case connections
    case privacy
    case account
    case help

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .voice: return "Voice & Keys"
        case .appearance: return "Appearance"
        case .memory: return "Memory"
        case .timeline: return "Timeline"
        case .wiki: return "Wiki"
        case .aboutYou: return "About you"
        case .reminders: return "Reminders"
        case .connections: return "Connections"
        case .privacy: return "Privacy & Permissions"
        case .account: return "Account"
        case .help: return "Help"
        }
    }

    var subtitle: String {
        switch self {
        case .home: return "Status, Today’s to-dos, and quick voice ideas."
        case .voice: return "Pick how Friday sounds and review the global talk shortcuts."
        case .appearance: return "Friday's face, eye color and Liquid Glass style."
        case .memory: return "Standing notes in core.md and facts Friday learned from conversations."
        case .timeline: return "Today’s summary, recent window activity, and foreground time."
        case .wiki: return "People, projects, organizations, tools, and topics Friday learned."
        case .aboutYou: return "Your editable profile refreshed weekly from your activity."
        case .reminders: return "Upcoming reminders, daily briefs, nudges, and recent messages."
        case .connections: return "Connect external MCP servers to Friday and expose Friday to other apps."
        case .privacy: return "macOS permissions, memory capture, and login startup."
        case .account: return "Manage your Friday free-tier sign-in or Google Cloud developer project."
        case .help: return "The basics. Ask Friday for anything else."
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .voice: return "waveform"
        case .appearance: return "paintbrush"
        case .memory: return "brain.head.profile"
        case .timeline: return "clock.arrow.circlepath"
        case .wiki: return "books.vertical"
        case .aboutYou: return "person.text.rectangle"
        case .reminders: return "bell.badge"
        case .connections: return "point.3.connected.trianglepath.dotted"
        case .privacy: return "hand.raised"
        case .account: return "person.crop.circle"
        case .help: return "questionmark.circle"
        }
    }
}

@MainActor
final class DashboardModel: ObservableObject {
    @Published var page: DashboardPage = .home
    @Published var previewConnections: (servers: [Connections.Server], statuses: [String: Connections.Status])?
}

@MainActor
final class DashboardWindow: NSObject, NSWindowDelegate {
    static let shared = DashboardWindow()

    let model = DashboardModel()
    private(set) var window: NSWindow?
    private var defaultsObserver: NSObjectProtocol?
    private var deactivateObserver: NSObjectProtocol?

    func show(page: DashboardPage = .home, activate: Bool = true) {
        Today.shared.attach(state: AppState.shared)
        model.page = page
        let target = ensureWindow()
        guard activate else { target.orderFrontRegardless(); return }
        NSApp.activate(ignoringOtherApps: true)
        target.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let frame = NSRect(x: 0, y: 0, width: 920, height: 700)
        let created = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.title = "Friday"
        if #available(macOS 26, *) {
            created.titlebarAppearsTransparent = true
            created.titleVisibility = .hidden
            created.isOpaque = false
            created.backgroundColor = .clear
            let host = GlassWindowHostView(rootView: DashboardRootView(model: model), cornerRadius: 16)
            host.frame = frame
            created.contentView = host
        } else {
            let hosting = NSHostingController(rootView: DashboardRootView(model: model))
            hosting.sizingOptions = []
            created.contentViewController = hosting
        }
        created.minSize = NSSize(width: 760, height: 520)
        created.isReleasedWhenClosed = false
        created.delegate = self
        created.center()
        window = created
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.window?.invalidateShadow()
                }
            }
        }
        if deactivateObserver == nil {
            deactivateObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.close()
                }
            }
        }
        return created
    }
}

private struct DashboardRootView: View {
    @ObservedObject var model: DashboardModel
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var effectiveStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(effectiveStyle, reduceTransparency: reduceTransparency)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarPane
                .frame(width: 234)

            if !isGlassActive {
                Divider()
            }

            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.page.title)
                            .font(.title2.weight(.semibold))
                        Text(model.page.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, FridayStyle.Space.xl)
                .padding(.top, FridayStyle.Space.md)
                .padding(.bottom, FridayStyle.Space.md)

                DashboardDivider()

                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(isGlassActive ? Color.clear : Color(nsColor: .windowBackgroundColor))
        .tint(FridayStyle.accent)
    }

    private var sidebarPane: some View {
        let sidebarShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let listContent = ScrollView {
            VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                sidebarButton(.home)

                Button {
                    ChatWindow.shared.show()
                } label: {
                    HStack(spacing: FridayStyle.Space.sm) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .frame(width: 18)
                            .foregroundStyle(FridayStyle.accent)
                        Text("Chat")
                            .font(.body)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Text("Memory")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, FridayStyle.Space.md)
                    .padding(.bottom, 2)

                sidebarButton(.memory)
                sidebarButton(.timeline)
                sidebarButton(.wiki)
                sidebarButton(.aboutYou)
                sidebarButton(.reminders)

                Text("Settings")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, FridayStyle.Space.md)
                    .padding(.bottom, 2)

                sidebarButton(.voice)
                sidebarButton(.appearance)
                sidebarButton(.connections)
                sidebarButton(.privacy)
                sidebarButton(.account)
                sidebarButton(.help)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, FridayStyle.Space.md)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        return Group {
            if #available(macOS 26, *), isGlassActive {
                let isDark = colorScheme == .dark
                let c = min(1, max(0, glassClarity))
                let tintAlpha: Double = {
                    switch effectiveStyle {
                    case .tinted:
                        return isDark ? (0.50 - c * 0.22) : (0.64 - c * 0.24)
                    case .clear:
                        return isDark ? (0.28 - c * 0.14) : (0.44 - c * 0.18)
                    case .solid:
                        return 1.0
                    }
                }()
                let baseTint = isDark
                    ? Color(red: 0.08, green: 0.08, blue: 0.10)
                    : Color(red: 0.98, green: 0.98, blue: 1.0)
                listContent
                    .background {
                        ZStack {
                            Color.clear
                                .glassEffect(.clear.tint(baseTint.opacity(tintAlpha)), in: sidebarShape)
                            sidebarShape.fill(baseTint.opacity(tintAlpha * 0.55))
                            sidebarShape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDark ? 0.26 : 0.72),
                                        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.10)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
            } else {
                listContent
                    .background(Color(nsColor: .underPageBackgroundColor))
            }
        }
    }

    private func sidebarButton(_ page: DashboardPage) -> some View {
        let selected = model.page == page
        let pillShape = RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
        return Button {
            model.page = page
        } label: {
            HStack(spacing: FridayStyle.Space.sm) {
                Image(systemName: page.symbol)
                    .frame(width: 18)
                    .foregroundStyle(FridayStyle.accent)
                Text(page.title)
                    .font(.body.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if selected {
                    if isGlassActive {
                        pillShape
                            .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10))
                            .overlay(pillShape.strokeBorder(colorScheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.08), lineWidth: 0.75))
                    } else {
                        pillShape.fill(Color.primary.opacity(0.10))
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detail: some View {
        switch model.page {
        case .home:
            HomePage(navigate: { model.page = $0 })
        case .voice:
            VoicePage()
        case .appearance:
            AppearancePage()
        case .memory:
            MemoryPage()
        case .timeline:
            TimelinePage()
        case .wiki:
            WikiPage()
        case .aboutYou:
            AboutYouPage()
        case .reminders:
            RemindersPage()
        case .connections:
            ConnectionsPage(preview: model.previewConnections)
        case .privacy:
            PrivacyPage()
        case .account:
            AccountPage()
        case .help:
            HelpPage()
        }
    }
}

@MainActor
enum DashboardSelftest {
    static func run(_ args: [String]) async -> Bool {
        guard ProcessInfo.processInfo.environment["FRIDAY_HOME"]?.isEmpty == false else {
            print("dashboard-shots requires scratch FRIDAY_HOME")
            return false
        }

        let directory = args.first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("friday-dashboard-shots", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            print("failed to create screenshot directory: \(error.localizedDescription)")
            return false
        }

        await seedScratchState()

        let previousAppearance = NSApp.appearance
        let previousGlassStyle = UserDefaults.standard.object(forKey: GlassSettings.styleKey)
        let previousGlassClarity = UserDefaults.standard.object(forKey: GlassSettings.clarityKey)
        defer {
            NSApp.appearance = previousAppearance
            if let previousGlassStyle {
                UserDefaults.standard.set(previousGlassStyle, forKey: GlassSettings.styleKey)
            } else {
                UserDefaults.standard.removeObject(forKey: GlassSettings.styleKey)
            }
            if let previousGlassClarity {
                UserDefaults.standard.set(previousGlassClarity, forKey: GlassSettings.clarityKey)
            } else {
                UserDefaults.standard.removeObject(forKey: GlassSettings.clarityKey)
            }
            DashboardWindow.shared.model.previewConnections = nil
            ChatWindow.shared.setPreview(messages: nil, actionText: nil)
            ChatWindow.shared.close()
            DashboardWindow.shared.close()
        }

        GlassSettings.style = .tinted
        GlassSettings.clarity = GlassSettings.defaultClarity

        var shots: [(name: String, path: String)] = []
        var lastAppearanceName: NSAppearance.Name? = NSApp.appearance?.name

        func capture(window: NSWindow?, filename: String) async -> Bool {
            guard let window else { return false }
            let currentAppearanceName = NSApp.appearance?.name
            let appearanceChanged = currentAppearanceName != lastAppearanceName
            lastAppearanceName = currentAppearanceName
            window.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(appearanceChanged ? 900 : 450))
            let url = directory.appendingPathComponent(filename)
            try? FileManager.default.removeItem(at: url)
            let ok = await captureWindow(window, to: url)
            if ok {
                shots.append((filename, url.path))
                print("shot: \(url.path)")
            } else {
                print("failed shot: \(filename)")
            }
            return ok
        }

        NSApp.appearance = NSAppearance(named: .aqua)
        DashboardWindow.shared.show(page: .home, activate: false)
        guard await capture(window: DashboardWindow.shared.window, filename: "dashboard-home-light.png") else { return false }

        NSApp.appearance = NSAppearance(named: .darkAqua)
        DashboardWindow.shared.show(page: .home, activate: false)
        guard await capture(window: DashboardWindow.shared.window, filename: "dashboard-home-dark.png") else { return false }

        GlassSettings.style = .tinted
        GlassSettings.clarity = 0.2
        NSApp.appearance = NSAppearance(named: .aqua)
        DashboardWindow.shared.show(page: .home, activate: false)
        guard await capture(window: DashboardWindow.shared.window, filename: "dashboard-home-clarity-02-light.png") else { return false }

        GlassSettings.style = .tinted
        GlassSettings.clarity = 0.9
        NSApp.appearance = NSAppearance(named: .aqua)
        DashboardWindow.shared.show(page: .home, activate: false)
        guard await capture(window: DashboardWindow.shared.window, filename: "dashboard-home-clarity-09-light.png") else { return false }

        GlassSettings.style = .clear
        GlassSettings.clarity = 0.9
        NSApp.appearance = NSAppearance(named: .darkAqua)
        DashboardWindow.shared.show(page: .home, activate: false)
        guard await capture(window: DashboardWindow.shared.window, filename: "dashboard-home-clear-dark.png") else { return false }

        GlassSettings.style = .tinted
        GlassSettings.clarity = GlassSettings.defaultClarity

        NSApp.appearance = NSAppearance(named: .aqua)
        DashboardWindow.shared.show(page: .appearance, activate: false)
        guard await capture(window: DashboardWindow.shared.window, filename: "dashboard-appearance-light.png") else { return false }

        NSApp.appearance = NSAppearance(named: .darkAqua)
        DashboardWindow.shared.show(page: .appearance, activate: false)
        guard await capture(window: DashboardWindow.shared.window, filename: "dashboard-appearance-dark.png") else { return false }

        NSApp.appearance = NSAppearance(named: .aqua)
        let otherPages: [(DashboardPage, String)] = [
            (.voice, "dashboard-voice.png"),
            (.memory, "dashboard-memory.png"),
            (.timeline, "dashboard-timeline.png"),
            (.wiki, "dashboard-wiki.png"),
            (.aboutYou, "dashboard-about-you.png"),
            (.reminders, "dashboard-reminders.png"),
            (.connections, "dashboard-connections.png"),
            (.privacy, "dashboard-privacy.png"),
            (.account, "dashboard-account.png"),
            (.help, "dashboard-help.png"),
        ]
        for (page, file) in otherPages {
            DashboardWindow.shared.show(page: page, activate: false)
            guard await capture(window: DashboardWindow.shared.window, filename: file) else { return false }
        }
        DashboardWindow.shared.close()

        ChatWindow.shared.setPreview(
            messages: [
                Chat.Message(fromUser: true, text: "What's on my Today list and which Chrome tabs do I have open?"),
                Chat.Message(
                    fromUser: false,
                    text: "You have **3 items** in Today — *Send the signed lease* is still open, and two others are waiting.\n\nIn Chrome you have:\n- `GitHub — Friday PR #14`\n- `Google Calendar`\n\nWant me to switch to GitHub?"
                ),
            ],
            actionText: "Checking open windows…"
        )

        NSApp.appearance = NSAppearance(named: .aqua)
        ChatWindow.shared.show(near: nil, activate: false)
        guard await capture(window: ChatWindow.shared.window, filename: "chat-light.png") else { return false }

        NSApp.appearance = NSAppearance(named: .darkAqua)
        ChatWindow.shared.show(near: nil, activate: false)
        guard await capture(window: ChatWindow.shared.window, filename: "chat-dark.png") else { return false }

        ChatWindow.shared.close()
        return shots.count == 19
    }

    private static func seedScratchState() async {
        Today.shared.attach(state: AppState.shared)
        if AppState.shared.today.isEmpty {
            _ = Today.shared.add("Send the signed lease", source: "Conversation")
            _ = Today.shared.add("Pay the water bill before Friday", source: "Mail: Sara Berg")
            if let done = Today.shared.add("Book dentist appointment", source: "Manual") {
                Today.shared.toggle(done.id)
            }
        }

        if Memory.shared.core.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Memory.shared.core = """
            - Based in Bergen, Norway.
            - Prefers concise answers without filler.
            - Uses Zed for Swift and TypeScript work.
            """
        }
        if Memory.shared.recent(limit: 5).isEmpty {
            Memory.shared.add(kind: "preference", text: "Prefers hold-to-talk when other people are nearby.")
            Memory.shared.add(kind: "fact", text: "Uses Google Chrome as the main browser with vertical tabs.")
            Memory.shared.add(kind: "procedure", text: "Run swift build --product Friday before bundling Friday.app.")
        }

        let store = ActivityStore.shared
        if (store.rows("SELECT count(*) AS count FROM snapshots").first?["count"] as? Int ?? 0) == 0 {
            let now = Date()
            let calendar = Calendar.current
            let dayStart = calendar.startOfDay(for: now)
            let samples: [(offset: TimeInterval, duration: TimeInterval, app: String, title: String, url: String, domain: String, content: String)] = [
                (-4200, 1800, "Zed", "DashboardMemoryPages.swift — friday", "", "", "struct TimelinePage: View { // wiring today's summary and recent activity }"),
                (-1900, 1200, "Google Chrome", "GitHub — Friday PR #14", "https://github.com/friday/pull/14", "github.com", "Reviewing memory dashboard layout and MCP server tool names."),
                (-360, 300, "Notes", "Launch checklist", "", "", "Confirm selftests pass and check every dashboard screenshot."),
            ]
            for (idx, sample) in samples.enumerated() {
                let end = max(dayStart.addingTimeInterval(60), now.addingTimeInterval(sample.offset))
                let start = max(dayStart, end.addingTimeInterval(-sample.duration))
                store.record(
                    app: sample.app, title: sample.title, url: sample.url, domain: sample.domain,
                    content: sample.content, focusRole: "", focusName: "",
                    fingerprint: "seed-\(idx)", at: end, since: start, sameContent: false
                )
            }
            let hourStart = calendar.dateInterval(of: .hour, for: now)?.start ?? dayStart
            let summaryHour = hourStart > dayStart ? hourStart.addingTimeInterval(-3600) : hourStart
            _ = store.write(
                "INSERT OR REPLACE INTO chronicle(level,period_key,summary_text,snapshot_ids,is_dirty) VALUES('hour',?,?,?,0)",
                [summaryHour.timeIntervalSince1970,
                 "Built the new Memory dashboard views in Zed, reviewed Friday PR #14 on GitHub, and updated the launch checklist in Notes.",
                 "1,2,3"]
            )
        }

        if Personal.pages(limit: 1).isEmpty {
            let now = Date().timeIntervalSince1970
            let earlier = now - 86_400 * 3
            let pages: [(String, String, String, String, [JSON], Double)] = [
                ("sara-berg", "Sara Berg", "person", "Collaborator on the Bergen studio lease and Northwind survey.",
                 [["text": "Sent the water bill reminder and confirmed the Friday deadline.", "at": earlier],
                  ["text": "Reviewed the studio lease draft together before signing.", "at": now - 7200]], now),
                ("friday", "Friday", "project", "Native macOS menu bar voice assistant with local memory and MCP support.",
                 [["text": "Added Timeline, Wiki, About you, and Reminders pages to the Liquid Glass Dashboard.", "at": now - 3600]], now - 600),
                ("zed", "Zed", "tool", "Primary code editor for Swift and TypeScript development.",
                 [["text": "Used daily for editing Friday SwiftPM sources.", "at": earlier]], now - 1200),
            ]
            for (slug, name, type, summary, facts, updated) in pages {
                let factsJSON = String(decoding: encodeJSON(facts), as: UTF8.self)
                _ = store.write(
                    "INSERT OR REPLACE INTO wiki_pages(slug,name,type,summary,facts,snapshot_ids,updated_at) VALUES(?,?,?,?,?,?,?)",
                    [slug, name, type, summary, factsJSON, "[1,2]", updated]
                )
            }
        }

        if Personal.profile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Personal.profile = """
            - Based in Bergen, Norway; builds native macOS tools in Swift and TypeScript.
            - Works mainly in Zed, Google Chrome, and Terminal.
            - Prefers concise, direct answers without filler.
            - Keeps work notes and launch checklists in Apple Notes.
            """
        }

        Proactive.shared.start(deliver: { _ in })
        if Proactive.shared.reminders.isEmpty {
            Proactive.shared.morningBrief = true
            _ = await Proactive.runTool("set_reminder", ["text": "Send the signed lease to Sara", "in_minutes": 90])
            _ = await Proactive.runTool("set_reminder", ["text": "Review weekly priorities", "in_minutes": 1440, "repeat": "daily"])
            _ = Proactive.shared.nudge("Friday now remembers what you work on locally. Try asking “what was I doing this morning?”")
        }

        if Capture.shared.ignoreList.isEmpty {
            Capture.shared.ignoreList = ["Slack", "mail.google.com"]
        }

        let servers = [
            Connections.Server(name: "filesystem", command: "npx", args: ["-y", "@modelcontextprotocol/server-filesystem", "~/Documents"], enabled: true),
            Connections.Server(name: "github", command: "npx", args: ["-y", "@modelcontextprotocol/server-github"], env: ["GITHUB_TOKEN": "ghp_•••"], enabled: true),
            Connections.Server(name: "postgres", command: "/opt/homebrew/bin/mcp-postgres", args: ["--read-only"], enabled: false),
        ]
        let statuses: [String: Connections.Status] = [
            "filesystem": Connections.Status(phase: .ready, toolCount: 11),
            "github": Connections.Status(phase: .connecting),
            "postgres": Connections.Status(phase: .disabled),
        ]
        DashboardWindow.shared.model.previewConnections = (servers, statuses)

        let regURL = Config.home.appendingPathComponent("mcp-registration.json")
        if !FileManager.default.fileExists(atPath: regURL.path) {
            let home = MCPRegistration.userHome.path
            let sample: JSON = [
                home: [
                    "Claude Code (user)": ["path": "\(home)/.claude.json", "command": "/Applications/Friday.app/Contents/MacOS/Friday"],
                    "Codex": ["path": "\(home)/.codex/config.toml", "command": "/Applications/Friday.app/Contents/MacOS/Friday"],
                    "Cursor": ["path": "\(home)/.cursor/mcp.json", "command": "/Applications/Friday.app/Contents/MacOS/Friday"],
                    ".agents/skills/friday/SKILL.md": ["path": "\(home)/.agents/skills/friday/SKILL.md", "command": "/Applications/Friday.app/Contents/MacOS/Friday"],
                ]
            ]
            try? encodeJSON(sample).write(to: regURL, options: .atomic)
        }
    }

    private static func captureWindow(_ window: NSWindow, to url: URL) async -> Bool {
        let windowID = String(window.windowNumber)
        return await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-l", windowID, url.path]
            process.standardError = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0,
                      let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
                      size > 1000 else { return false }
                return true
            } catch {
                return false
            }
        }.value
    }
}
