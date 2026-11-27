import AppKit
import AVFoundation
import Carbon
import Combine
import FridayUI
import ServiceManagement

@MainActor enum TalkKey {
    private static var monitors: [Any] = []
    enum Route: Equatable { case voice, field(AXUIElement), editor }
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
            down = (route, time); started = false; chord = false
            return actions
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
                return actions + [down.route == .editor ? .submit : .release(true)]
            }
            switch down.route {
            case .voice: return [.press, .release(false)]
            case .editor: return []
            case .field(let field):
                if second { return [.edit(field)] }
                first = (field, time + 0.3)
                return []
            }
        }
    }

    static func install(ready: @escaping () -> Bool, active: @escaping () -> Bool, stop: @escaping () -> Void, pressed: @escaping () -> Void, released: @escaping (Bool) -> Void, cancelled: @escaping () -> Void) {
        let writer = Writer.shared
        var gesture = Gesture()
        var timer: DispatchWorkItem?
        func perform(_ actions: [Action]) {
            for action in actions {
                switch action {
                case .press: pressed()
                case .release(let held): released(held)
                case .cancel: cancelled()
                case .write(let field): writer.tap(field)
                case .edit(let field): writer.edit(field)
                case .record: writer.overlay.dictateDown()
                case .submit: writer.overlay.dictateUp()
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
                let route: Route = writer.overlay.editing ? .editor : active() ? .voice : writer.focused().map(Route.field) ?? .voice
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
    private var launchedAtLogin = false
    private var screenTimer: Timer?
    private var screenNoteShown = false, screenNoteDismissed = false
    private var chronicleTimer: Timer?
    private let menuIcons = MenuAnimator()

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
        Connections.shared.shutdown()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        IslandController.shared.install(state: agent.state)

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        phaseWatch = agent.state.$phase.sink { [weak self] phase in
            let symbol = phase == .idle ? "waveform.circle" : "waveform.circle.fill"
            self?.statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Friday")
        }

        TalkKey.install(ready: { [weak self] in self?.checkAccessibility() ?? false },
                        active: { [weak self] in self?.agent.isActive ?? false },
                        stop: { [weak self] in self?.agent.stopEverything() },
                        pressed: { [weak self] in self?.agent.talkKeyDown() },
                        released: { [weak self] held in self?.agent.talkKeyUp(held: held) },
                        cancelled: { [weak self] in self?.agent.talkKeyCancelled() })

        do { try MCPRegistration.registerAll() } catch { Log.write("mcp registration: \(error.localizedDescription)") }
        Connections.shared.start()
        Today.shared.start(state: agent.state)
        Capture.shared.start()
        Extensive.shared.start()
        chronicleTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in Task { await Chronicle.tick(); await Personal.tick() } }
        Task { await Chronicle.tick(); await Personal.tick() }
        let state = agent.state
        Proactive.shared.start(deliver: { state.nudge = $0 })
        state.perform = { [weak self] action in self?.perform(action) }
        state.sendChat = { Chat.shared.send($0) }
        state.newChat = { Chat.shared.newChat() }
        Chat.shared.$messages.sink { state.chat = $0.map { ChatLine(id: $0.id, fromUser: $0.fromUser, text: $0.text) } }.store(in: &chatWatch)
        Chat.shared.$replying.sink { state.chatReplying = $0 }.store(in: &chatWatch)
        Chat.shared.$actionText.sink { state.chatAction = $0 }.store(in: &chatWatch)
        state.addTodo = { Today.shared.add($0) }
        state.editTodo = { Today.shared.update($0, text: $1) }
        Onboarding.shared.start(state: agent.state, signIn: { Account.shared.signIn() },
                                isSignedIn: { Account.shared.isSignedIn }, beginLesson: {})
        Log.write("app: launched\(launchedAtLogin ? " at login" : ""), project \(Config.project)")
        if !checkAccessibility() { Log.write("app: Accessibility is not granted; the talk key is off") }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { _ = self?.checkAccessibility() }
        }
        if !Onboarding.screenGranted {
            Log.write("app: Screen Recording is not granted; Friday cannot see the screen")
            screenTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkScreen() }
            }
            checkScreen()
        }
    }

    private static let screenWarning = "I can't see your screen: Screen Recording is off for Friday. If she is already switched on there, remove her with − and add her again. [Open Screen Recording settings](x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture)"
    private static let screenRestart = "Screen Recording is on. Restart Friday so she can see your screen. [Restart Friday](friday://restart)"

    private func checkScreen() {
        let state = agent.state
        if screenNoteShown, state.nudge != Self.screenWarning {
            screenNoteShown = false
            if state.nudge.isEmpty { screenNoteDismissed = true }
        }
        if Onboarding.screenGranted {
            screenTimer?.invalidate()
            screenTimer = nil
            Log.write("app: Screen Recording was granted; Friday needs a restart to use it")
            state.nudge = Self.screenRestart
            return
        }
        guard !screenNoteDismissed, !screenNoteShown, !Onboarding.shared.isNeeded, state.nudge.isEmpty else { return }
        state.nudge = Self.screenWarning
        screenNoteShown = true
    }

    private func restart() {
        Log.write("app: restarting")
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; open \"$0\"", Bundle.main.bundlePath]
        do { try relaunch.run() } catch { Log.write("app: restart failed: \(error.localizedDescription)"); return }
        NSApp.terminate(nil)
    }

    private static let accessibilityWarning = "I need Accessibility to tell the right ⌥ key from shortcuts and to use your apps, so the key is off. If Friday is already switched on there, remove her with − and add her again. [Open Accessibility settings](x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility)"

    private func checkAccessibility() -> Bool {
        let trusted = Computer.isTrusted
        if trusted, agent.state.nudge == Self.accessibilityWarning { agent.state.nudge = "" }
        if !trusted, !Onboarding.shared.isNeeded { agent.state.nudge = Self.accessibilityWarning }
        return trusted
    }

    func menuWillOpen(_ menu: NSMenu) { menuIcons.start() }
    func menuDidClose(_ menu: NSMenu) { menuIcons.stop() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menuIcons.reset()
        let state = agent.state
        let status = state.phase == .error ? "Error: \(state.errorText)" : "Friday is \(state.phase.rawValue)"
        let header = disabled(state.runningTasks > 0 ? "\(status) · \(state.runningTasks) task(s) running" : status)
        menuIcons.attach(.face(state.phase), to: header)
        menu.addItem(header)
        menu.addItem(.separator())
        let talk = item(agent.isActive ? "End Conversation" : "Start Conversation", #selector(toggleConversation))
        menuIcons.attach(.talk(live: agent.isActive), to: talk)
        menu.addItem(talk)
        menu.addItem(disabled("Tap right ⌥ to open or close · hold it to talk"))
        let wakeWord = item("Listen for “\(Config.wakePhrase)”", #selector(toggleWakeWord))
        wakeWord.state = Config.wakeWord ? .on : .off
        menuIcons.attach(.wake, to: wakeWord)
        menu.addItem(wakeWord)
        let stop = item("Stop Everything", #selector(stopEverything), key: "\u{1b}", modifiers: [.control, .option])
        menuIcons.attach(.stop, to: stop)
        menu.addItem(stop)
        let chat = item("Open Chat", #selector(openChat))
        menuIcons.attach(.chat, to: chat)
        menu.addItem(chat)
        let dashboard = item("Open Dashboard…", #selector(openDashboard), key: ",", modifiers: [.command])
        menuIcons.attach(.dashboard, to: dashboard)
        menu.addItem(dashboard)
        menu.addItem(.separator())

        let microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        menu.addItem(permission("Microphone", glyph: .microphone(microphone), granted: microphone, pane: "Privacy_Microphone"))
        menu.addItem(permission("Screen Recording", glyph: .screen(Onboarding.screenGranted), granted: Onboarding.screenGranted, pane: "Privacy_ScreenCapture"))
        menu.addItem(permission("Accessibility", glyph: .accessibility(Computer.isTrusted), granted: Computer.isTrusted, pane: "Privacy_Accessibility"))
        menu.addItem(.separator())

        let voices = NSMenuItem(title: "Voice", action: nil, keyEquivalent: "")
        menuIcons.attach(.voice, to: voices)
        voices.submenu = NSMenu()
        for voice in Config.voices {
            let choice = item(voice, #selector(chooseVoice(_:)))
            choice.state = voice == Config.voice ? .on : .off
            voices.submenu?.addItem(choice)
        }
        menu.addItem(voices)
        let login = item("Launch at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menuIcons.attach(.login, to: login)
        menu.addItem(login)
        let memory = item("Open Memory Folder", #selector(openMemory))
        menuIcons.attach(.memory, to: memory)
        menu.addItem(memory)
        let replay = item("Replay Onboarding", #selector(replayOnboarding))
        menuIcons.attach(.replay, to: replay)
        menu.addItem(replay)
        let account = Account.shared
        menu.addItem(disabled(account.usageText))
        if account.isSignedIn {
            let signOut = item("Sign Out", #selector(signOut))
            menuIcons.attach(.signOut, to: signOut)
            menu.addItem(signOut)
        } else if Config.gatewayURL != nil {
            let signIn = item("Sign In to Friday", #selector(signIn))
            menuIcons.attach(.signIn, to: signIn)
            menu.addItem(signIn)
        }
        menu.addItem(disabled("Google Cloud project: \(Config.project.isEmpty ? "not set" : Config.project)"))
        menu.addItem(.separator())
        let quit = item("Quit Friday", #selector(quit), key: "q", modifiers: [.command])
        menuIcons.attach(.quit, to: quit)
        menu.addItem(quit)
    }

    private func item(_ title: String, _ action: Selector, key: String = "", modifiers: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func permission(_ name: String, glyph: MenuGlyph, granted: Bool, pane: String) -> NSMenuItem {
        let item = item(granted ? name : "\(name) — click to allow", #selector(openPrivacyPane(_:)))
        item.representedObject = pane
        menuIcons.attach(glyph, to: item)
        return item
    }

    @objc private func toggleConversation() { agent.toggle() }
    @objc private func toggleWakeWord() { Config.wakeWord.toggle() }
    @objc private func stopEverything() { agent.stopEverything() }
    @objc private func quit() {
        agent.stopEverything()
        NSApp.terminate(nil)
    }

    @objc private func chooseVoice(_ sender: NSMenuItem) { Config.voice = sender.title }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            Log.write("app: launch at login failed: \(error.localizedDescription)")
        }
    }

    @objc private func openMemory() { NSWorkspace.shared.open(Config.home) }
    @objc private func replayOnboarding() { Onboarding.shared.replay() }
    @objc private func openChat() { perform(.chat) }
    @objc private func openDashboard() { perform(.dashboard) }

    private func perform(_ action: DropAction) {
        let state = agent.state
        switch action {
        case .talk: if !Onboarding.shared.isNeeded { agent.toggle() }
        case .chat:
            state.nudge = ""
            ChatWindow.shared.toggle(near: IslandController.shared.currentFrame)
        case .dashboard: DashboardWindow.shared.show(page: .home)
        case .today:
            Today.shared.clearNudge()
            TodayPanelController.shared.toggle(state: state)
        }
    }
    @objc private func signIn() { Account.shared.signIn() }
    @objc private func signOut() {
        agent.stopEverything()
        Account.shared.signOut()
    }

    @objc private func openPrivacyPane(_ sender: NSMenuItem) {
        guard let pane = sender.representedObject as? String,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}
