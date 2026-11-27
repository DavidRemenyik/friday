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
                case .write(let field):
                    writer.tap(field)
                    Onboarding.shared.noteGesture("tap")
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
        Chat.shared.$actionText.sink { state.chatAction = $0 }.store(in: &chatWatch)
        state.addTodo = { Today.shared.add($0) }
        state.editTodo = { Today.shared.update($0, text: $1) }
        Onboarding.shared.start(state: agent.state, signIn: { Account.shared.signIn() },
                                isSignedIn: { Account.shared.isSignedIn })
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

        let missing = [("Microphone", AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, "Privacy_Microphone"),
                       ("Screen Recording", Onboarding.screenGranted, "Privacy_ScreenCapture"),
                       ("Accessibility", Computer.isTrusted, "Privacy_Accessibility")].filter { !$0.1 }
        if !missing.isEmpty { menu.addItem(.separator()) }
        for (name, _, pane) in missing {
            let allow = item("Allow \(name)…", symbol: "exclamationmark.circle", #selector(openPrivacyPane(_:)))
            allow.representedObject = pane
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

    @objc private func openPrivacyPane(_ sender: NSMenuItem) {
        guard let pane = sender.representedObject as? String,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}
