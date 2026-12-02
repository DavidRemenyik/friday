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

    struct ControlDoubleTap {
        private var down = false
        private var clean = false
        private var downAt: Double = 0
        private var lastTap: Double?
        static let maxPressDuration: Double = 0.35
        static let maxGap: Double = 0.45

        mutating func flagsChanged(control: Bool, otherModifiers: Bool, time: Double) -> Bool {
            if otherModifiers {
                clean = false
                lastTap = nil
                down = control
                return false
            }
            if control && !down {
                down = true
                downAt = time
                clean = true
                return false
            }
            if !control && down {
                down = false
                let wasClean = clean && (time - downAt) <= Self.maxPressDuration
                clean = false
                guard wasClean else { lastTap = nil; return false }
                if let prev = lastTap, time - prev <= Self.maxGap {
                    lastTap = nil
                    return true
                }
                lastTap = time
                return false
            }
            return false
        }

        mutating func otherKey() {
            clean = false
            lastTap = nil
        }
    }

    static func install(ready: @escaping () -> Bool, active: @escaping () -> Bool, stop: @escaping () -> Void, pressed: @escaping (AXUIElement?) -> Void, released: @escaping (Bool) -> Void, cancelled: @escaping () -> Void, doubleTapControl: @escaping () -> Void = {}) {
        let writer = Writer.shared
        var gesture = Gesture()
        var controlDoubleTap = ControlDoubleTap()
        var timer: DispatchWorkItem?
        func perform(_ actions: [Action]) {
            guard Onboarding.shared.allows(actions) else { return }
            for action in actions {
                switch action {
                case .press:
                    if case .field(let field)? = gesture.down?.route { pressed(field) } else { pressed(nil) }
                case .release(let held):
                    if !held { Onboarding.shared.noteGesture("stop") }
                    released(held)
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
            if event.type == .flagsChanged {
                if [UInt16(kVK_Option), UInt16(kVK_RightOption), UInt16(kVK_Control), UInt16(kVK_RightControl)].contains(event.keyCode) {
                    Onboarding.shared.optionKey(event)
                }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let ctrl = flags.contains(.control)
                let others = !flags.intersection([.option, .command, .shift, .function]).isEmpty
                if controlDoubleTap.flagsChanged(control: ctrl, otherModifiers: others, time: event.timestamp) {
                    doubleTapControl()
                }
            } else if event.type == .keyDown {
                controlDoubleTap.otherKey()
            }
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

enum LaunchAtLogin {
    struct Service {
        var isAppBundle: () -> Bool
        var status: () -> SMAppService.Status
        var register: () throws -> Void
        var unregister: () throws -> Void
        var preference: () -> Bool
        var setPreference: (Bool) -> Void

        static let live = Service(
            isAppBundle: { Bundle.main.bundleURL.pathExtension == "app" },
            status: { SMAppService.mainApp.status },
            register: { try SMAppService.mainApp.register() },
            unregister: { try SMAppService.mainApp.unregister() },
            preference: { Config.launchAtLogin },
            setPreference: { Config.launchAtLogin = $0 }
        )
    }

    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }
    static var requiresApproval: Bool { status == .requiresApproval }

    static func syncOnLaunch(service: Service = .live) {
        guard service.isAppBundle(), service.preference() else { return }
        switch service.status() {
        case .notRegistered, .notFound:
            do {
                try service.register()
                Log.write("startup: launch at login registered")
            } catch {
                Log.write("startup: launch at login failed: \(error.localizedDescription)")
            }
        case .requiresApproval:
            Log.write("startup: launch at login requires approval in System Settings")
        case .enabled:
            break
        @unknown default:
            break
        }
    }

    static func setEnabled(_ enabled: Bool, service: Service = .live) throws {
        let current = service.status()
        if enabled {
            if current != .enabled, current != .requiresApproval { try service.register() }
        } else {
            if current == .enabled || current == .requiresApproval { try service.unregister() }
        }
        service.setPreference(enabled)
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static func selftest() -> Bool {
        var stored: Bool?
        var status: SMAppService.Status = .notFound
        var isBundle = true
        var registers = 0
        var unregisters = 0
        var shouldFailUnregister = false

        let service = Service(
            isAppBundle: { isBundle },
            status: { status },
            register: {
                registers += 1
                status = .enabled
            },
            unregister: {
                unregisters += 1
                if shouldFailUnregister { throw FridayError("unregister failed") }
                status = .notRegistered
            },
            preference: { stored ?? true },
            setPreference: { stored = $0 }
        )

        isBundle = false
        syncOnLaunch(service: service)
        guard registers == 0, status == .notFound else { return false }

        isBundle = true
        syncOnLaunch(service: service)
        guard registers == 1, status == .enabled else { return false }

        syncOnLaunch(service: service)
        guard registers == 1 else { return false }

        status = .notRegistered
        syncOnLaunch(service: service)
        guard registers == 2, status == .enabled else { return false }

        do { try setEnabled(false, service: service) } catch { return false }
        guard unregisters == 1, status == .notRegistered, stored == false else { return false }

        syncOnLaunch(service: service)
        guard registers == 2, status == .notRegistered else { return false }

        do { try setEnabled(false, service: service) } catch { return false }
        guard unregisters == 1, stored == false else { return false }

        do { try setEnabled(true, service: service) } catch { return false }
        guard registers == 3, status == .enabled, stored == true else { return false }

        shouldFailUnregister = true
        do {
            try setEnabled(false, service: service)
            return false
        } catch {
            guard stored == true, status == .enabled else { return false }
        }
        shouldFailUnregister = false

        status = .requiresApproval
        syncOnLaunch(service: service)
        guard registers == 3 else { return false }

        do { try setEnabled(true, service: service) } catch { return false }
        guard registers == 3, status == .requiresApproval, stored == true else { return false }

        do { try setEnabled(false, service: service) } catch { return false }
        guard status == .notRegistered, stored == false else { return false }

        return true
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
            else if url.scheme == "friday", url.host == "updates" {
                agent.state.nudge = ""
                DashboardWindow.shared.show(page: .updates)
            }
            else if Account.shared.handle(url: url) { agent.stopEverything() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.write("app: quitting")
        Chat.shared.consolidateCurrent()
        Memory.shared.flushGit()
        AgentBridge.shared.stop()
        IdleMonitor.shared.stop()
        Connections.shared.shutdown()
        LocalServer.shared.stop()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        IslandController.shared.install(state: agent.state)
        DispatchQueue.main.async { InkOverlay.shared.prewarm() }
        syncLocalState()
        LocalServer.shared.$textUp
            .combineLatest(LocalServer.shared.$visionUp, LocalServer.shared.$loadingSince, LocalServer.shared.$loadingStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in self?.syncLocalState() }
            .store(in: &localWatch)
        LocalServer.shared.$ready
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.syncLocalState() }
            .store(in: &localWatch)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.syncLocalState() }
            .store(in: &localWatch)
        Task {
            if Config.localEnabled { await LocalServer.shared.activateForLocalMode() } else { await LocalServer.shared.refresh() }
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
                        pressed: { [weak self] field in
                            guard let self else { return }
                            if let field, !self.agent.isActive {
                                Writer.shared.dictateDown(field)
                            } else {
                                self.agent.talkKeyDown(field: field)
                            }
                        },
                        released: { [weak self] held in
                            guard let self else { return }
                            if Writer.shared.isDictating {
                                Writer.shared.dictateUp()
                            } else {
                                self.agent.talkKeyUp(held: held)
                            }
                        },
                        cancelled: { [weak self] in
                            guard let self else { return }
                            if Writer.shared.isDictating {
                                Writer.shared.dictateCancel()
                            } else {
                                self.agent.talkKeyCancelled()
                            }
                        },
                        doubleTapControl: { [weak self] in
                            guard let self else { return }
                            if Onboarding.shared.isNeeded {
                                if FridayOnboardingCoordinator.shared.state.stage == .tutorial(.textMode) {
                                    FridayOnboardingCoordinator.shared.state.triggerTextModeDoubleTap()
                                }
                                return
                            }
                            self.agent.state.nudge = ""
                            IslandController.shared.openCompose()
                        })

        do { try MCPRegistration.registerAll() } catch { Log.write("mcp registration: \(error.localizedDescription)") }
        Connections.shared.start()
        AgentBridge.shared.start(state: agent.state)
        var seenSessions: [String: String] = [:]
        AgentBridge.shared.$sessions
            .receive(on: RunLoop.main)
            .sink { sessions in
                var next: [String: String] = [:]
                for session in sessions {
                    let prev = seenSessions[session.sessionID]
                    if prev == nil || (prev != "working" && session.state == "working") {
                        let name = session.title.isEmpty ? session.agent : session.title
                        AgentEyesController.shared.sendOff(id: session.sessionID, name: name)
                    }
                    next[session.sessionID] = session.state
                }
                seenSessions = next
            }
            .store(in: &chatWatch)
        Today.shared.start(state: agent.state)
        Capture.shared.start()
        CloudContext.shared.start()
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            Task {
                await Chronicle.tick()
                _ = await Memory.shared.dream()
            }
        }.fire()
        let state = agent.state
        Proactive.shared.start(deliver: { state.nudge = $0 })
        Updater.shared.start { [weak self] message in
            guard let self, !Onboarding.shared.isNeeded, !self.agent.isActive else { return }
            if state.nudge.isEmpty { state.nudge = message }
        }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchVideo() }
        }
        state.perform = { [weak self] action in self?.perform(action) }
        state.sendChat = { Chat.shared.send($0, fromIsland: true) }
        state.newChat = { Chat.shared.newChat() }
        state.openChatWindow = { ChatWindow.shared.show(fullScreen: true) }
        Relay.shared.$pending.filter { !$0.isEmpty }.receive(on: RunLoop.main)
            .sink { _ in ChatWindow.shared.show(fullScreen: false, activate: false) }.store(in: &chatWatch)
        let engine = Chat.shared.engine
        engine.onQuestionPresented = { pending in
            AgentBridge.shared.mirrorChatQuestion(pending)
        }
        engine.$pendingQuestion
            .receive(on: RunLoop.main)
            .sink { pending in
                if pending == nil {
                    for item in state.prompts where item.kind == .fridayQuestion {
                        AgentBridge.shared.clearChatQuestion(id: item.id)
                    }
                }
            }
            .store(in: &chatWatch)
        engine.objectWillChange.receive(on: RunLoop.main).sink {
            let lines = engine.chat.messages.filter { !$0.text.isEmpty }.compactMap { message in
                UUID(uuidString: message.id).map { ChatLine(id: $0, fromUser: message.role == .user, text: message.text) }
            }
            if state.chat != lines { state.chat = lines }
            let writing = engine.chat.messages.last { $0.id == engine.replyID }?.text.isEmpty == false
            state.chatReplying = engine.replying
            state.chatStreaming = engine.replying && writing && engine.action.isEmpty
            state.chatAction = engine.action
        }.store(in: &chatWatch)
        state.addTodo = { Today.shared.add($0) }
        state.editTodo = { Today.shared.update($0, text: $1) }
        Onboarding.shared.start(
            state: agent.state,
            signIn: { Account.shared.signIn() },
            isSignedIn: { Account.shared.isSignedIn },
            endConversation: { [weak self] in self?.agent.end(because: "the onboarding step finished") },
            startVoice: { [weak self] prompt in self?.agent.startOnboardingVoice(prompt: prompt) },
            speakPrompt: { [weak self] prompt in self?.agent.speakOnboardingPrompt(prompt) }
        )
        #if DEBUG
        if ProcessInfo.processInfo.environment["FRIDAY_ONBOARDING_VOICE_QA"] == "1" {
            agent.startOnboardingVoice(prompt: "[App] Greet the user in one short sentence for the Friday onboarding live voice check.")
        }
        #endif
        LaunchAtLogin.syncOnLaunch()
        Log.write("app: launched\(launchedAtLogin ? " at login" : "")\(Config.ready ? "" : ", not configured")")
        Permissions.shared.changed = { [weak self] in self?.permission($0, $1) }
        Task { await Permissions.shared.refresh() }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                await Permissions.shared.refresh()
            }
        }
    }

    private func watchVideo() {
        let state = agent.state
        let frame = IslandController.shared.currentFrame
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }
        let playing = FaceSettings.hidesDuringVideo && state.phase == .idle && screen.map(Screen.fullScreenVideo) == true
        if state.fullScreenVideo != playing { state.fullScreenVideo = playing }
    }

    private static func eyes(awake: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { rect in
            let eyes = NSBezierPath()
            let eye = [".###.", "##..#", "##..#", "#####", "#####", "#####", ".###."]
            for (left, top) in [(4.3, 11.9), (10.5, 12.8)] {
                for (row, line) in eye.enumerated() {
                    for (col, dot) in line.enumerated() where dot == "#" {
                        eyes.appendOval(in: NSRect(x: left + Double(col) * 1.1, y: top - Double(row) * 1.1, width: 0.95, height: 0.95))
                    }
                }
            }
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
        case .accessibility: lead = "I need Accessibility to tell the Right Option (⌥) key from shortcuts and to use your apps, so the key is off."
        }
        return "\(lead) If Friday is already switched on there, remove her with − and add her again. [Open \(kind.title) settings](\(kind.settings.absoluteString))"
    }

    private static let restartNote = "Screen Recording is on. Restart Friday so she can see your screen. [Restart Friday](friday://restart)"
    private static let autoRestartKey = "friday.lastAutoRestartAt"
    private static let autoRestartCooldown: TimeInterval = 60

    static func shouldAutoRestart(now: Date = Date(), lastRestart: Date?) -> Bool {
        guard let lastRestart else { return true }
        return now.timeIntervalSince(lastRestart) >= autoRestartCooldown
    }

    private func permission(_ kind: Permissions.Kind, _ state: Permissions.State) {
        Log.write("permissions: \(kind.rawValue) \(state.rawValue)")
        switch state {
        case .granted:
            if [Self.warning(kind), Self.restartNote].contains(agent.state.nudge) { agent.state.nudge = "" }
        case .restart:
            guard !Onboarding.shared.isNeeded else { return }
            let last = UserDefaults.standard.object(forKey: Self.autoRestartKey) as? Date
            if !agent.isActive, Self.shouldAutoRestart(lastRestart: last) {
                UserDefaults.standard.set(Date(), forKey: Self.autoRestartKey)
                restart()
            } else {
                agent.state.nudge = Self.restartNote
            }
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
        let wait = "n=0; while kill -0 \(getpid()) 2>/dev/null; do n=$((n+1)); [ $n -gt 25 ] && kill -9 \(getpid()); sleep 0.2; done; sleep 0.3"
        let launch = "open -n \"$0\" || { sleep 1; open -n \"$0\"; }"
        relaunch.arguments = ["-c", "\(wait); \(launch)", Bundle.main.bundlePath]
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
        menu.addItem(item("Chat Window", symbol: "macwindow", #selector(openChatWindow), key: "o", modifiers: [.command]))
        menu.addItem(item("Dashboard", symbol: "square.grid.2x2", #selector(openDashboard), key: ",", modifiers: [.command]))
        let onboardingItem = item("Run Onboarding", symbol: "play.circle", nil)
        let onboardingMenu = NSMenu()
        onboardingMenu.addItem(item("Animation", symbol: "film", #selector(runOnboardingAnimation)))
        onboardingMenu.addItem(item("Hologram", symbol: "cube.transparent", #selector(runOnboardingHologram)))
        onboardingItem.submenu = onboardingMenu
        menu.addItem(onboardingItem)
        menu.addItem(.separator())
        let wakeWord = item("Listen for “\(Config.wakePhrase)”", symbol: "ear", #selector(toggleWakeWord))
        wakeWord.state = Config.wakeWord ? .on : .off
        menu.addItem(wakeWord)
        let incognitoTitle: String
        if Config.localEnabled, LocalServer.shared.loadingSince != nil {
            incognitoTitle = "Incognito Mode (Loading…)"
        } else if Provider.shared.usesLocal {
            incognitoTitle = "Incognito Mode (Local)"
        } else {
            incognitoTitle = "Incognito Mode"
        }
        let incognito = item(incognitoTitle, symbol: "eyeglasses", #selector(toggleLocalMode))
        incognito.state = Config.localEnabled ? .on : .off
        menu.addItem(incognito)
        let video = item("Hide Eyes During Full-Screen Video", symbol: "eye.slash", #selector(toggleHideDuringVideo))
        video.state = FaceSettings.hidesDuringVideo ? .on : .off
        menu.addItem(video)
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
        let updater = Updater.shared
        let updateSymbol = updater.hasActionableUpdate ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath"
        let updateItem = item(updater.menuTitle, symbol: updateSymbol, #selector(openUpdates))
        updateItem.isEnabled = !updater.isBusy
        menu.addItem(updateItem)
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
    @objc private func toggleLocalMode() {
        let on = !Config.localEnabled
        UserDefaults.standard.set(on, forKey: "localMode")
        syncLocalState()
        Log.write("local: mode \(on ? "on" : "off")")
        if on {
            Task {
                await LocalServer.shared.activateForLocalMode()
                if !(LocalServer.shared.textUp && LocalServer.shared.visionUp) {
                    if LocalServer.missingDownloads().isEmpty {
                        LocalServer.shared.start()
                    } else {
                        DashboardWindow.shared.show(page: .local)
                    }
                }
            }
        } else {
            LocalServer.shared.stop()
            syncLocalState()
        }
    }
    @objc private func toggleHideDuringVideo() {
        FaceSettings.hidesDuringVideo.toggle()
        watchVideo()
    }
    @objc private func stopEverything() { agent.stopEverything() }
    @objc private func quit() {
        agent.stopEverything()
        NSApp.terminate(nil)
    }

    @objc private func openChat() { perform(.chat) }
    @objc private func openChatWindow() { ChatWindow.shared.show(fullScreen: false) }
    @objc private func openDashboard() { perform(.dashboard) }
    @objc private func runOnboardingAnimation() { Onboarding.shared.replay(variant: .animation) }
    @objc private func runOnboardingHologram() { Onboarding.shared.replay(variant: .hologram) }
    @objc private func openUpdates() {
        agent.state.nudge = ""
        DashboardWindow.shared.show(page: .updates)
        Task { await Updater.shared.checkNow(userInitiated: true) }
    }

    private func syncLocalState() {
        let state = agent.state
        let localOn = Config.localEnabled
        let loadingSince = localOn ? LocalServer.shared.loadingSince : nil
        let loadingStatus = localOn ? LocalServer.shared.loadingStatus : ""
        if state.localMode != localOn { state.localMode = localOn }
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
        }
    }

    @objc private func allowPermission(_ sender: NSMenuItem) {
        guard let kind = (sender.representedObject as? String).flatMap(Permissions.Kind.init) else { return }
        Permissions.shared.request(kind)
    }
}
