import AppKit
import FridayUI
import SwiftUI

enum FridayStyle {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.18, green: 0.65, blue: 0.49, alpha: 1)
            : NSColor(srgbRed: 0.03, green: 0.50, blue: 0.35, alpha: 1)
    })
    static let accentSoft = accent.opacity(0.14)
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
    let collapseKey: String?
    let header: Header
    let content: Content
    @State private var collapsed: Bool

    init(collapseKey: String? = nil, @ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.collapseKey = collapseKey
        self.header = header()
        self.content = content()
        _collapsed = State(initialValue: collapseKey.map { UserDefaults.standard.bool(forKey: $0) } ?? false)
    }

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
            HStack(spacing: FridayStyle.Space.sm) {
                if let collapseKey {
                    Button {
                        collapsed.toggle()
                        UserDefaults.standard.set(collapsed, forKey: collapseKey)
                    } label: {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                    }
                    .buttonStyle(.plain)
                }
                header
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, FridayStyle.Space.xs)

            if !collapsed {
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
}

extension DashboardSection where Header == Text {
    init(_ title: String, collapseKey: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(collapseKey: collapseKey, header: { Text(title) }, content: content)
    }
}

extension DashboardSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(header: { EmptyView() }, content: content)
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
    case reminders
    case connections
    case store
    case local
    case agents
    case animations
    case privacy
    case account
    case updates
    case help

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .voice: return "Voice & Keys"
        case .appearance: return "Appearance"
        case .memory: return "Memory"
        case .timeline: return "Timeline"
        case .reminders: return "Reminders"
        case .connections: return "Connections"
        case .store: return "Extensions"
        case .local: return "Local Models"
        case .agents: return "Agent Sessions"
        case .animations: return "Animations"
        case .privacy: return "Privacy & Permissions"
        case .account: return "Account"
        case .updates: return "Updates"
        case .help: return "Help"
        }
    }

    var subtitle: String {
        switch self {
        case .home: return "Status, permissions, and cloud context."
        case .voice: return "Pick how Friday sounds and review the global talk shortcuts."
        case .appearance: return "Friday's face, eye color and Liquid Glass style."
        case .memory: return "Git-backed Markdown memory: standing notes in core.md, notes, and people."
        case .timeline: return "Daily summaries and recent window activity."
        case .reminders: return "Upcoming reminders, daily briefs, nudges, and recent messages."
        case .connections: return "Connect Google Calendar and external MCP servers to Friday, and expose Friday to other apps."
        case .store: return "Add built-in features, apps and reviewed community extensions to Friday."
        case .local: return "Run Friday on models on this Mac instead of the cloud, step by step."
        case .agents: return "Your open coding agents, hand-off settings and when their questions go to your iPhone."
        case .animations: return "The Manim engine behind Friday's animated explanations."
        case .privacy: return "macOS permissions, memory capture, and login startup."
        case .account: return "Sign in to Friday Cloud, connect a custom gateway, or bring your own API key."
        case .updates: return "App updates, local checkout sync, pull requests, and contributor CLA."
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
        case .reminders: return "bell.badge"
        case .connections: return "point.3.connected.trianglepath.dotted"
        case .store: return "puzzlepiece.extension"
        case .local: return "cpu"
        case .agents: return "terminal"
        case .animations: return "function"
        case .privacy: return "hand.raised"
        case .account: return "person.crop.circle"
        case .updates: return "arrow.triangle.2.circlepath"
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
        model.page = page
        let target = ensureWindow()
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }), target.screen != screen || !target.isVisible {
            let area = screen.visibleFrame
            let size = NSSize(width: min(target.frame.width, area.width), height: min(target.frame.height, area.height))
            target.setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), display: false)
        }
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
        created.title = "Friday Dashboard"
        created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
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
        FridayWindows.include(created)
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
    @ObservedObject private var updater = Updater.shared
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

    @AppStorage(Addon.animations.key) private var animationsAdded = Addon.animations.defaultAdded
    @AppStorage(Addon.agents.key) private var agentsAdded = Addon.agents.defaultAdded
    @AppStorage(Addon.local.key) private var localAdded = Addon.local.defaultAdded
    @AppStorage("localMode") private var localMode = false

    private var sidebarPane: some View {
        let sidebarShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let listContent = ScrollView {
            VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                sidebarButton(.home)

                sidebarTitle("Memory")
                sidebarButton(.memory)
                sidebarButton(.timeline)
                sidebarButton(.reminders)

                sidebarTitle("Friday")
                sidebarButton(.voice)
                sidebarButton(.appearance)

                sidebarTitle("Extensions")
                sidebarButton(.store)
                sidebarButton(.connections)
                if localAdded || localMode { sidebarButton(.local) }
                if agentsAdded { sidebarButton(.agents) }
                if animationsAdded { sidebarButton(.animations) }

                sidebarTitle("System")
                sidebarButton(.privacy)
                sidebarButton(.account)
                sidebarButton(.updates)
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

    private func sidebarTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, FridayStyle.Space.md)
            .padding(.bottom, 2)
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
                if page == .updates, updater.hasActionableUpdate {
                    StatusDot(color: FridayStyle.statusWarn)
                }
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
        case .reminders:
            RemindersPage()
        case .connections:
            ConnectionsPage(preview: model.previewConnections)
        case .store:
            StorePage()
        case .local:
            LocalPage()
        case .agents:
            AgentSessionsPage()
        case .animations:
            AnimationsPage()
        case .privacy:
            PrivacyPage()
        case .account:
            AccountPage()
        case .updates:
            UpdatesPage()
        case .help:
            HelpPage()
        }
    }
}

@MainActor
enum DashboardSelftest {
    static func selftest() async -> Bool {
        guard ProcessInfo.processInfo.environment["FRIDAY_HOME"]?.isEmpty == false else {
            print("dashboard selftest requires scratch FRIDAY_HOME")
            return false
        }

        await seedScratchState()

        let defaults = UserDefaults.standard
        let savedStyle = defaults.object(forKey: GlassSettings.styleKey)
        let savedClarity = defaults.object(forKey: GlassSettings.clarityKey)
        let savedHideVideo = defaults.object(forKey: FaceSettings.hideDuringVideoKey)
        let savedIgnore = Capture.shared.ignoreList
        defer {
            if let savedStyle { defaults.set(savedStyle, forKey: GlassSettings.styleKey) }
            else { defaults.removeObject(forKey: GlassSettings.styleKey) }
            if let savedClarity { defaults.set(savedClarity, forKey: GlassSettings.clarityKey) }
            else { defaults.removeObject(forKey: GlassSettings.clarityKey) }
            if let savedHideVideo { defaults.set(savedHideVideo, forKey: FaceSettings.hideDuringVideoKey) }
            else { defaults.removeObject(forKey: FaceSettings.hideDuringVideoKey) }
            Capture.shared.ignoreList = savedIgnore
            DashboardWindow.shared.model.previewConnections = nil
        }

        let model = DashboardModel()
        model.previewConnections = DashboardWindow.shared.model.previewConnections
        let host = NSHostingView(rootView: DashboardRootView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 920, height: 700)

        for page in DashboardPage.allCases {
            guard !page.title.isEmpty, !page.subtitle.isEmpty, !page.symbol.isEmpty else {
                print("dashboard: missing metadata for page \(page.rawValue)")
                return false
            }
            model.page = page
            host.layoutSubtreeIfNeeded()
            guard model.page == page, host.frame.width > 0, host.frame.height > 0 else {
                print("dashboard: failed to layout page \(page.rawValue)")
                return false
            }
        }
        model.page = .home
        host.layoutSubtreeIfNeeded()

        GlassSettings.style = .clear
        GlassSettings.clarity = 1.5
        guard GlassSettings.style == .clear, abs(GlassSettings.clarity - 1.0) < 0.001 else {
            print("dashboard: glass settings persistence/clamping failed")
            return false
        }
        GlassSettings.style = .solid
        GlassSettings.clarity = -0.2
        guard GlassSettings.style == .solid, abs(GlassSettings.clarity - 0.0) < 0.001 else {
            print("dashboard: glass settings lower clamp failed")
            return false
        }

        let beforeHide = FaceSettings.hidesDuringVideo
        FaceSettings.hidesDuringVideo = !beforeHide
        guard FaceSettings.hidesDuringVideo == !beforeHide else {
            print("dashboard: hide-during-video setting toggle failed")
            return false
        }

        Capture.shared.ignoreList = ["Slack", "1Password"]
        guard Capture.shared.ignoreList == ["Slack", "1Password"] else {
            print("dashboard: ignoreList update failed")
            return false
        }

        print("dashboard: verified \(DashboardPage.allCases.count) pages off-screen + settings state")
        return true
    }

    static func shot(_ args: [String]) async -> Bool {
        guard ProcessInfo.processInfo.environment["FRIDAY_HOME"]?.isEmpty == false else {
            print("dashboard-shot requires scratch FRIDAY_HOME")
            return false
        }

        var page: DashboardPage = .home
        var outputURL: URL?
        var appearanceName: NSAppearance.Name?
        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--appearance", i + 1 < args.count {
                let raw = args[i + 1].lowercased()
                appearanceName = raw == "light" ? .aqua : (raw == "dark" ? .darkAqua : nil)
                i += 2
            } else if i == 0, let parsed = DashboardPage(rawValue: arg.lowercased()) {
                page = parsed
                i += 1
            } else if i == 0, !arg.hasPrefix("-"), !arg.contains("/"), !arg.hasSuffix(".png") {
                let valid = DashboardPage.allCases.map(\.rawValue).joined(separator: ", ")
                print("dashboard-shot: unknown page '\(arg)'. Valid pages: \(valid)")
                return false
            } else if outputURL == nil {
                outputURL = URL(fileURLWithPath: arg)
                i += 1
            } else {
                i += 1
            }
        }

        let targetURL = outputURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("friday-dashboard-\(page.rawValue).png")
        do {
            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            print("dashboard-shot: failed to create parent directory: \(error.localizedDescription)")
            return false
        }

        await seedScratchState()
        let previousAppearance = NSApp.appearance
        defer {
            NSApp.appearance = previousAppearance
            DashboardWindow.shared.model.previewConnections = nil
            DashboardWindow.shared.close()
        }

        if let appearanceName {
            NSApp.appearance = NSAppearance(named: appearanceName)
        }
        DashboardWindow.shared.show(page: page, activate: false)
        guard let window = DashboardWindow.shared.window else { return false }
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(appearanceName != nil ? 700 : 350))
        try? FileManager.default.removeItem(at: targetURL)
        let ok = await captureWindow(window, to: targetURL)
        print(ok ? "shot: \(targetURL.path)" : "failed shot: \(targetURL.path)")
        return ok
    }

    private static func seedScratchState() async {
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
            _ = store.write(
                "INSERT OR REPLACE INTO chronicle(level,period_key,summary_text,snapshot_ids,is_dirty) VALUES('day',?,?,?,0)",
                [dayStart.timeIntervalSince1970,
                 "Built the new Memory dashboard views in Zed, reviewed Friday PR #14 on GitHub, and updated the launch checklist in Notes.",
                 "1,2,3"]
            )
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

    static func captureWindow(_ window: NSWindow, to url: URL) async -> Bool {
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
