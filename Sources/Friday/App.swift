import AppKit
import Carbon
import Combine
import FridayUI
import ServiceManagement

@MainActor enum TalkKey {
    private static var monitors: [Any] = []
    enum Route: Equatable { case voice, conversation, field(AXUIElement), editor }
    enum Action: Equatable { case press, release(Bool), cancel, write(AXUIElement), edit(AXUIElement), record, submit, discard }

    struct Gesture {
        var down: (route: Route, time: Double)?
        var first: (field: AXUIElement, deadline: Double)?
        var second = false, chord = false, started = false
        var deadline: Double? {
            if let down, !started, !chord { return down.time + 0.4 }
            return first?.deadline
        }
        mutating func tick(_ time: Double) -> [Action] {
            guard let deadline, time >= deadline else { return [] }
            if let down, !chord, !started {
                started = true
                return [down.route == .editor ? .record : .press]
            }
            if let first { self.first = nil; return [.write(first.field)] }
            return []
        }
        mutating func press(_ route: Route, _ time: Double) -> [Action] {
            let actions = tick(time)
            second = first.map { route == .field($0.field) } ?? false
            first = nil
            down = (route, time); started = route == .voice; chord = false
            return actions + (started ? [.press] : [])
        }
        mutating func shortcut() -> [Action] {
            first = nil
            guard let down, !chord else { return [] }
            chord = true
            return started ? [down.route == .editor ? .discard : .cancel] : []
        }
        mutating func release(_ time: Double) -> [Action] {
            guard let down else { return [] }
            let actions = tick(time)
            self.down = nil
            guard !chord else { return [] }
            if started {
                if down.route == .voice, time - down.time < 0.4 { return actions + [.cancel] }
                return actions + [down.route == .editor ? .submit : .release(true)]
            }
            switch down.route {
            case .conversation: return [.press, .release(false)]
            case .voice, .editor: return []
            case .field(let field):
                if second { return [.edit(field)] }
                first = (field, time + 0.3)
                return []
            }
        }
    }

    static func install(ready: @escaping () -> Bool, active: @escaping () -> Bool, stop: @escaping () -> Void, pressed: @escaping (AXUIElement?) -> Void, released: @escaping (Bool) -> Void, cancelled: @escaping () -> Void) {
        let writer = Writer.shared
        var gesture = Gesture()
        var timer: DispatchWorkItem?
        func perform(_ actions: [Action]) {
            for action in actions {
                switch action {
                case .press:
                    if case .field(let field)? = gesture.down?.route { pressed(field) } else { pressed(nil) }
                case .release(let held):
                    released(held)
                    if held { Onboarding.shared.noteGesture("hold") }
                case .cancel: cancelled()
                case .write(let field): writer.tap(field)
                case .edit(let field):
                    writer.edit(field)
                    Onboarding.shared.noteGesture("twice")
                case .record: writer.overlay.dictateDown()
                case .submit:
                    writer.overlay.dictateUp()
                    Onboarding.shared.noteGesture("hold")
                case .discard: writer.overlay.dictateCancel()
                }
            }
        }
        let handle: (NSEvent) -> Void = { event in
            if event.type != .flagsChanged || event.keyCode != UInt16(kVK_RightOption) {
                guard gesture.down != nil || gesture.first != nil else { return }
                perform(gesture.shortcut())
                if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape), gesture.down != nil { stop() }
            } else if event.modifierFlags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0 {
                guard gesture.down == nil, ready() else { return }
                let route: Route = writer.overlay.editing ? .editor : active() ? .conversation : writer.focused().map(Route.field) ?? .voice
                perform(gesture.press(route, event.timestamp))
                if !event.modifierFlags.intersection([.shift, .control, .command, .function]).isEmpty { perform(gesture.shortcut()) }
            } else {
                perform(gesture.release(event.timestamp))
            }
            timer?.cancel()
            if let deadline = gesture.deadline {
                let work = DispatchWorkItem { perform(gesture.tick(deadline)) }
                timer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - ProcessInfo.processInfo.systemUptime), execute: work)
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handle) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { handle($0); return $0 }) { monitors.append(local) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let agent = Agent(headless: false)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var phaseWatch: AnyCancellable?
    private var chatWatch: Set<AnyCancellable> = []
    private var localWatch: Set<AnyCancellable> = []
    private var launchedAtLogin = false
    private var registered: Set<Permissions.Kind> = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        let launch = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = launch?.eventID == AEEventID(kAEOpenApplication)
            && launch?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !Onboarding.shared.isNeeded { agent.toggle() }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "friday", url.host == "restart" { restart() }
            else if Account.shared.handle(url: url) { agent.stopEverything() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.write("app: quitting")
        Connections.shared.shutdown()
        LocalServer.shared.stop()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        IslandController.shared.install(state: agent.state)
        syncLocalState()
        LocalServer.shared.$textUp.combineLatest(LocalServer.shared.$visionUp, LocalServer.shared.$loadingSince, LocalServer.shared.$loadingStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in self?.syncLocalState() }
            .store(in: &localWatch)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.syncLocalState() }
            .store(in: &localWatch)
        Task {
            if Config.mode == .local { await LocalServer.shared.activateForLocalMode() } else { await LocalServer.shared.refresh() }
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        phaseWatch = agent.state.$phase.sink { [weak self] phase in
            self?.statusItem.button?.image = Self.eyes(awake: phase != .idle)
        }

        TalkKey.install(ready: {
                            if !Computer.isTrusted { Task { await Permissions.shared.failed(.accessibility) } }
                            return Computer.isTrusted
                        },
                        active: { [weak self] in self?.agent.isActive ?? false },
                        stop: { [weak self] in self?.agent.stopEverything() },
                        pressed: { [weak self] field in self?.agent.talkKeyDown(field: field) },
                        released: { [weak self] held in self?.agent.talkKeyUp(held: held) },
                        cancelled: { [weak self] in self?.agent.talkKeyCancelled() })

        do { try MCPRegistration.registerAll() } catch { Log.write("mcp registration: \(error.localizedDescription)") }
        Connections.shared.start()
        Today.shared.start(state: agent.state)
        Capture.shared.start()
        Extensive.shared.start()
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in Task { await Chronicle.tick(); await Personal.tick() } }.fire()
        let state = agent.state
        Proactive.shared.start(deliver: { state.nudge = $0 })
        state.perform = { [weak self] action in self?.perform(action) }
        state.sendChat = { Chat.shared.send($0) }
        state.newChat = { Chat.shared.newChat() }
        Chat.shared.$messages.sink { state.chat = $0.map { ChatLine(id: $0.id, fromUser: $0.fromUser, text: $0.text) } }.store(in: &chatWatch)
        Chat.shared.$replying.sink { state.chatReplying = $0 }.store(in: &chatWatch)
        Chat.shared.$streaming.sink { state.chatStreaming = $0 }.store(in: &chatWatch)
        Chat.shared.$actionText.sink { state.chatAction = $0 }.store(in: &chatWatch)
        state.addTodo = { Today.shared.add($0) }
        state.editTodo = { Today.shared.update($0, text: $1) }
        Onboarding.shared.start(state: agent.state, signIn: { Account.shared.signIn() },
                                isSignedIn: { Account.shared.isSignedIn })
        Log.write("app: launched\(launchedAtLogin ? " at login" : ""), project \(Config.project)")
        Permissions.shared.changed = { [weak self] in self?.permission($0, $1) }
        Task { await Permissions.shared.refresh() }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                await Permissions.shared.refresh()
            }
        }
    }

    private static func eyes(awake: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { rect in
            let eyes = NSBezierPath()
            for x in [5.4, 11.2] { eyes.appendOval(in: NSRect(x: x, y: 4.5, width: 3.4, height: 7)) }
            let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1.5), xRadius: 6.5, yRadius: 6.5)
            if awake {
                pill.append(eyes)
                pill.windingRule = .evenOdd
                pill.fill()
            } else {
                pill.lineWidth = 1.2
                pill.stroke()
                eyes.fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Friday"
        return image
    }

    private static func warning(_ kind: Permissions.Kind) -> String {
        let lead: String
        switch kind {
        case .microphone: lead = "I can't hear you: Microphone is off for Friday."
        case .screen: lead = "I can't see your screen: Screen Recording is off for Friday."
        case .accessibility: lead = "I need Accessibility to tell the right ⌥ key from shortcuts and to use your apps, so the key is off."
        }
        return "\(lead) If Friday is already switched on there, remove her with − and add her again. [Open \(kind.title) settings](\(kind.settings.absoluteString))"
    }

    private static let restartNote = "Screen Recording is on. Restart Friday so she can see your screen. [Restart Friday](friday://restart)"

    private func permission(_ kind: Permissions.Kind, _ state: Permissions.State) {
        Log.write("permissions: \(kind.rawValue) \(state.rawValue)")
        switch state {
        case .granted:
            if [Self.warning(kind), Self.restartNote].contains(agent.state.nudge) { agent.state.nudge = "" }
        case .restart:
            if agent.isActive { agent.state.nudge = Self.restartNote } else { restart() }
        case .missing:
            guard !Onboarding.shared.isNeeded else { return }
            if registered.insert(kind).inserted { Permissions.shared.register(kind) }
            agent.state.nudge = Self.warning(kind)
        }
    }

    private func restart() {
        Log.write("app: restarting")
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        let wait = "n=0; while kill -0 \(getpid()) 2>/dev/null; do n=$((n+1)); [ $n -gt 25 ] && kill -9 \(getpid()); sleep 0.2; done"
        relaunch.arguments = ["-c", "\(wait); open \"$0\"", Bundle.main.bundlePath]
        do { try relaunch.run() } catch { Log.write("app: restart failed: \(error.localizedDescription)"); return }
        NSApp.terminate(nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if agent.state.phase == .error {
            let error = item(agent.state.errorText, symbol: "exclamationmark.triangle", nil)
            error.isEnabled = false
            menu.addItem(error)
            menu.addItem(.separator())
        }
        menu.addItem(item(agent.isActive ? "End Conversation" : "Talk to Friday", symbol: "waveform", #selector(toggleConversation)))
        menu.addItem(item("Chat", symbol: "bubble.left", #selector(openChat)))
        menu.addItem(item("Dashboard", symbol: "square.grid.2x2", #selector(openDashboard), key: ",", modifiers: [.command]))
        menu.addItem(.separator())
        let wakeWord = item("Listen for “\(Config.wakePhrase)”", symbol: "ear", #selector(toggleWakeWord))
        wakeWord.state = Config.wakeWord ? .on : .off
        menu.addItem(wakeWord)
        menu.addItem(item("Stop Everything", symbol: "stop.circle", #selector(stopEverything), key: "\u{1b}", modifiers: [.control, .option]))

        let missing = Permissions.shared.missing
        Task { await Permissions.shared.refresh() }
        if !missing.isEmpty { menu.addItem(.separator()) }
        for kind in missing {
            let allow = item("Allow \(kind.title)…", symbol: "exclamationmark.circle", #selector(allowPermission(_:)))
            allow.representedObject = kind.rawValue
            menu.addItem(allow)
        }
        menu.addItem(.separator())
        menu.addItem(item("Quit", symbol: "power", #selector(quit), key: "q", modifiers: [.command]))
    }

    private func item(_ title: String, symbol: String, _ action: Selector?, key: String = "", modifiers: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
        return item
    }

    @objc private func toggleConversation() { agent.toggle() }
    @objc private func toggleWakeWord() { Config.wakeWord.toggle() }
    @objc private func stopEverything() { agent.stopEverything() }
    @objc private func quit() {
        agent.stopEverything()
        NSApp.terminate(nil)
    }

    @objc private func openChat() { perform(.chat) }
    @objc private func openDashboard() { perform(.dashboard) }

    private func syncLocalState() {
        let state = agent.state
        let localOn = Config.localEnabled
        let available = Config.hasLocalModelsConfigured
        let loadingSince = localOn ? LocalServer.shared.loadingSince : nil
        let loadingStatus = localOn ? LocalServer.shared.loadingStatus : ""
        if state.localMode != localOn { state.localMode = localOn }
        if state.localModelsAvailable != available { state.localModelsAvailable = available }
        if state.localLoadingSince != loadingSince { state.localLoadingSince = loadingSince }
        if state.localLoadingStatus != loadingStatus { state.localLoadingStatus = loadingStatus }
    }

    private func perform(_ action: DropAction) {
        let state = agent.state
        switch action {
        case .talk: if !Onboarding.shared.isNeeded { agent.toggle() }
        case .chat:
            state.nudge = ""
            IslandController.shared.openCompose()
        case .dashboard: DashboardWindow.shared.show(page: .home)
        case .today:
            Today.shared.clearNudge()
            TodayPanelController.shared.toggle(state: state)
        case .local:
            let on = !Config.localEnabled
            UserDefaults.standard.set(on, forKey: "localMode")
            state.localMode = on
            state.localModelsAvailable = Config.hasLocalModelsConfigured
            Log.write("local: mode \(on ? "on" : "off") from the hover menu")
            if on {
                Task {
                    await LocalServer.shared.activateForLocalMode()
                    if !(LocalServer.shared.textUp && LocalServer.shared.visionUp) { DashboardWindow.shared.show(page: .local) }
                }
            } else {
                LocalServer.shared.stop()
                syncLocalState()
            }
        }
    }

    @objc private func allowPermission(_ sender: NSMenuItem) {
        guard let kind = (sender.representedObject as? String).flatMap(Permissions.Kind.init) else { return }
        Permissions.shared.request(kind)
    }
}
