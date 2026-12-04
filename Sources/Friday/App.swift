import AppKit
import Carbon
import Combine
import FridayUI
import ServiceManagement

@MainActor enum TalkKey {
    private static var monitors: [Any] = []
    enum Route: Equatable { case voice, conversation, field(AXUIElement), editor }
    enum Action: Equatable { case press, release(Bool), cancel, toggle, edit(AXUIElement), record, submit, send, discard }

    struct Gesture {
        var down: (route: Route, time: Double)?
        var first: (route: Route, deadline: Double)?
        static let doubleTapGap = 0.45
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
            if first != nil { self.first = nil; return [.toggle] }
            return []
        }
        mutating func press(_ route: Route, _ time: Double) -> [Action] {
            let actions = tick(time)
            second = first?.route == route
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
            if started { return actions + [down.route == .editor ? .submit : .release(true)] }
            switch down.route {
            case .conversation: return [.press, .release(false)]
            case .editor: return [.send]
            case .voice, .field:
                if second, case .field(let field) = down.route { return [.edit(field)] }
                if !second { first = (down.route, time + Self.doubleTapGap) }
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

    static func install(ready: @escaping () -> Bool, active: @escaping () -> Bool, stop: @escaping () -> Void, pressed: @escaping () -> Void, released: @escaping (Bool) -> Void, cancelled: @escaping () -> Void, toggled: @escaping () -> Void, doubleTapControl: @escaping () -> Void) {
        let writer = Writer.shared
        var gesture = Gesture()
        var controlDoubleTap = ControlDoubleTap()
        var timer: DispatchWorkItem?
        func perform(_ actions: [Action]) {
            guard Onboarding.shared.allows(actions) else { return }
            for action in actions {
                switch action {
                case .press:
                    pressed()
                case .release(let held):
                    if !held { Onboarding.shared.noteGesture("stop") }
                    released(held)
                case .cancel: cancelled()
                case .toggle: toggled()
                case .edit(let field): writer.edit(field)
                case .record: writer.overlay.dictateDown()
                case .submit: writer.overlay.dictateUp()
                case .send: writer.overlay.send()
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
                let actions = gesture.shortcut()
                Log.write("talk key: other key \(event.keyCode) t=\(event.timestamp) -> \(actions)")
                perform(actions)
                if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape), gesture.down != nil { stop() }
            } else if event.modifierFlags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0 {
                guard gesture.down == nil, ready() else { Log.write("talk key: down ignored t=\(event.timestamp)"); return }
                let route: Route = writer.overlay.editing ? .editor : active() ? .conversation : writer.focused().map(Route.field) ?? .voice
                let actions = gesture.press(route, event.timestamp)
                Log.write("talk key: down t=\(event.timestamp) route=\(route) second=\(gesture.second) -> \(actions)")
                perform(actions)
                if !event.modifierFlags.intersection([.shift, .control, .command, .function]).isEmpty { perform(gesture.shortcut()) }
            } else {
                let actions = gesture.release(event.timestamp)
                Log.write("talk key: up t=\(event.timestamp) -> \(actions)")
                perform(actions)
            }
            timer?.cancel()
            if let deadline = gesture.deadline {
                let work = DispatchWorkItem {
                    let actions = gesture.tick(deadline)
                    Log.write("talk key: wait ended deadline=\(deadline) -> \(actions)")
                    perform(actions)
                }
                timer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - event.timestamp), execute: work)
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
    private var watches: Set<AnyCancellable> = []
    private var videoWatch: [NSObjectProtocol] = []
    private var videoRetry: Timer?
    private var launchedAtLogin = false
    private var registered: Set<Permissions.Kind> = []
    private var quitConfirmed = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        let launch = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = launch?.eventID == AEEventID(kAEOpenApplication)
            && launch?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !Onboarding.shared.isNeeded { FridayAgents.openApp() }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "friday", url.host == "restart" { restart() }
            else if url.scheme == "friday", url.host == "updates" || url.host == "update" { openUpdates() }
            else if Account.shared.handle(url: url) { agent.stopEverything() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitConfirmed, FridayAgents.runningApp != nil else { return .terminateNow }
        Task { @MainActor in
            let running = await Subagents.shared.runningAgentThreads()
            NSApp.reply(toApplicationShouldTerminate: running == 0 || confirmStopping(running, action: "Quit"))
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.write("app: quitting")
        FridayAgents.runningApp?.terminate()
        Chat.shared.consolidateCurrent()
        Memory.shared.flushGit()
        AgentBridge.shared.stop()
        IdleMonitor.shared.stop()
        Connections.shared.shutdown()
        Plugins.shared.shutdown()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        IslandController.shared.install(state: agent.state)
        AgentZooController.shared.install(state: agent.state)
        agent.state.steerRunningAgent = { id, text in Subagents.shared.steer(id, text: text) }
        DispatchQueue.main.async { InkOverlay.shared.prewarm() }
        Provider.shared.$endpoint.map { $0?.owner }.removeDuplicates().dropFirst().sink { [weak self] _ in
            if self?.agent.isActive == true { self?.agent.stopEverything() }
        }.store(in: &watches)

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        agent.state.$phase.sink { [weak self] phase in
            self?.statusItem.button?.image = Self.eyes(awake: phase != .idle)
        }.store(in: &watches)

        TalkKey.install(ready: {
                            if !Computer.isTrusted { Task { await Permissions.shared.failed(.accessibility) } }
                            return Computer.isTrusted
                        },
                        active: { [weak self] in self?.agent.isActive ?? false },
                        stop: { [weak self] in self?.agent.stopEverything() },
                        pressed: { [weak self] in self?.agent.talkKeyDown() },
                        released: { [weak self] held in self?.agent.talkKeyUp(held: held) },
                        cancelled: { [weak self] in self?.agent.talkKeyCancelled() },
                        toggled: { [weak self] in self?.agent.toggle() },
                        doubleTapControl: { [weak self] in
                            guard let self else { return }
                            if Onboarding.shared.isNeeded {
                                if FridayOnboardingCoordinator.shared.state.stage == .tutorial(.textMode) {
                                    FridayOnboardingCoordinator.shared.state.triggerTextModeDoubleTap()
                                }
                                return
                            }
                            self.perform(.chat)
                        })

        do { try MCPRegistration.registerAll() } catch { Log.write("mcp registration: \(error.localizedDescription)") }
        Skills.shared.$enabledIDs
            .map { $0.contains("claude-code") }
            .removeDuplicates()
            .sink { MCPRegistration.syncClaudeConnector(enabled: $0) }
            .store(in: &watches)
        Connections.shared.start()
        AgentBridge.shared.mirror = { Subagents.shared.mirror($0) }
        AgentBridge.shared.start(state: agent.state)
        onDefault({ Config.agentBridgeEnabled }) { AgentBridge.shared.listen($0) }
        AgentBridge.shared.$sessions
            .receive(on: RunLoop.main)
            .sink { Subagents.shared.syncWorkingSessions($0) }
            .store(in: &watches)
        Subagents.shared.onProblem = { [agent] in agent.notify($0) }
        FridayAgents.moveOldHome()
        Subagents.shared.start()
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
        Plugins.shared.start(deliver: { state.nudge = $0 })
        Updater.shared.start { [weak self] message in
            guard let self, !Onboarding.shared.isNeeded, !self.agent.isActive else { return }
            if state.nudge.isEmpty { state.nudge = message }
        }
        onDefault({ FaceSettings.hidesDuringVideo }) { [weak self] in self?.watchVideo($0) }
        state.perform = { [weak self] action in self?.perform(action) }
        state.sendChat = { [weak state] text in
            if let kind = state?.dropChatKind {
                Subagents.shared.direct(text, casual: kind == .casual, folder: state?.dropProjectPath)
            } else {
                Chat.shared.send(text, fromIsland: true)
            }
        }
        state.refreshProjects = { [weak state] in
            Task { @MainActor in state?.projects = (try? await Subagents.shared.projects().get()) ?? [] }
        }
        state.refreshProjects()
        state.createProject = { [weak state] name in
            Task { @MainActor in
                switch await Subagents.shared.createProject(named: name) {
                case .success(let folder):
                    state?.projects = (try? await Subagents.shared.projects().get()) ?? []
                    state?.pickProject(folder)
                case .failure(let error):
                    state?.nudge = error.message
                }
            }
        }
        state.newChat = { Chat.shared.newChat() }
        state.openChatWindow = { FridayAgents.openApp() }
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
            .store(in: &watches)
        engine.objectWillChange.receive(on: RunLoop.main).sink {
            let lines: [ChatLine] = engine.chat.messages.compactMap { message in
                guard !message.text.isEmpty, let id = UUID(uuidString: message.id) else { return nil }
                return ChatLine(id: id, fromUser: message.role == .user, text: message.text)
            }
            if state.chat != lines { state.chat = lines }
            let writing = engine.chat.messages.last { $0.id == engine.replyID }?.text.isEmpty == false
            state.chatReplying = engine.replying
            state.chatStreaming = engine.replying && writing && engine.action.isEmpty
            state.chatAction = engine.action
        }.store(in: &watches)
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

    private func onDefault<Value: Equatable>(_ read: @escaping () -> Value, _ apply: @escaping @MainActor (Value) -> Void) {
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in read() }
            .prepend(read())
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { value in MainActor.assumeIsolated { apply(value) } }
            .store(in: &watches)
    }

    private func watchVideo(_ on: Bool) {
        let center = NSWorkspace.shared.notificationCenter
        videoWatch.forEach(center.removeObserver)
        videoWatch = []
        videoRetry?.invalidate()
        guard on else {
            showVideo(false)
            return
        }
        videoWatch = [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification].map {
            center.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.checkVideo()
                    self?.videoRetry?.invalidate()
                    self?.videoRetry = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { _ in
                        MainActor.assumeIsolated { self?.checkVideo() }
                    }
                }
            }
        }
        checkVideo()
    }

    private func checkVideo() {
        let frame = IslandController.shared.currentFrame
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }
        showVideo(screen.map(Screen.fullScreenVideo) == true)
    }

    private func showVideo(_ playing: Bool) {
        if agent.state.fullScreenVideo != playing { agent.state.fullScreenVideo = playing }
        Subagents.shared.fullScreenVideo = playing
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
                restart(unattended: true)
            } else {
                agent.state.nudge = Self.restartNote
            }
        case .missing:
            guard !Onboarding.shared.isNeeded else { return }
            if registered.insert(kind).inserted { Permissions.shared.register(kind) }
            agent.state.nudge = Self.warning(kind)
        }
    }

    private func restart(unattended: Bool = false) {
        Task { @MainActor in
            let running = await Subagents.shared.runningAgentThreads()
            if running > 0 {
                if unattended { agent.state.nudge = Self.restartNote; return }
                guard confirmStopping(running, action: "Restart") else { return }
            }
            Log.write("app: restarting")
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.environment = FridayAgents.environment
            let wait = "n=0; while kill -0 \(getpid()) 2>/dev/null; do n=$((n+1)); [ $n -gt 25 ] && kill -9 \(getpid()); sleep 0.2; done; sleep 0.3"
            var script = wait
            // Friday's launch reads the project list, which takes the chat's data lock while no chat server runs, so the chat comes back first.
            if let chat = FridayAgents.runningApp {
                script += "; n=0; while kill -0 \(chat.processIdentifier) 2>/dev/null && [ $n -lt 50 ]; do n=$((n+1)); sleep 0.2; done; open -g -a \"$1\"; n=0; until [ -f \"$2\" ] || [ $n -ge 100 ]; do n=$((n+1)); sleep 0.2; done"
            }
            script += "; open -n \"$0\" || { sleep 1; open -n \"$0\"; }"
            let serverRecord = (Config.agentsHome as NSString).expandingTildeInPath + "/userdata/server-runtime.json"
            relaunch.arguments = ["-c", script, Bundle.main.bundlePath, FridayAgents.app, serverRecord]
            do { try relaunch.run() } catch { Log.write("app: restart failed: \(error.localizedDescription)"); return }
            quitConfirmed = true
            NSApp.terminate(nil)
        }
    }

    private func confirmStopping(_ running: Int, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = running == 1 ? "An agent is still working" : "\(running) agents are still working"
        alert.informativeText = "Friday Agents Chat quits with Friday, which stops them. Their threads are kept."
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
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
        menu.addItem(item("Run Onboarding", symbol: "play.circle", #selector(runOnboarding)))
        menu.addItem(.separator())
        let wakeWord = item("Listen for “\(Config.wakePhrase)”", symbol: "ear", #selector(toggleWakeWord))
        wakeWord.state = Config.wakeWord ? .on : .off
        menu.addItem(wakeWord)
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
        menu.addItem(item("Restart Friday", symbol: "arrow.clockwise", #selector(restartFromMenu)))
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
    @objc private func toggleHideDuringVideo() {
        FaceSettings.hidesDuringVideo.toggle()
    }
    @objc private func stopEverything() { agent.stopEverything() }
    @objc private func restartFromMenu() { restart() }
    @objc private func quit() {
        agent.stopEverything()
        NSApp.terminate(nil)
    }

    @objc private func openChat() { perform(.chat) }
    @objc private func openDashboard() { perform(.dashboard) }
    @objc private func runOnboarding() { Onboarding.shared.replay() }
    @objc private func openUpdates() {
        agent.state.nudge = ""
        DashboardWindow.shared.show(page: .updates)
        Task { await Updater.shared.checkNow(userInitiated: true) }
    }

    private func perform(_ action: DropAction) {
        let state = agent.state
        switch action {
        case .chat:
            state.nudge = ""
            IslandController.shared.openCompose()
        case .dashboard: DashboardWindow.shared.show(page: .home)
        }
    }

    @objc private func allowPermission(_ sender: NSMenuItem) {
        guard let kind = (sender.representedObject as? String).flatMap(Permissions.Kind.init) else { return }
        Permissions.shared.request(kind)
    }
}
