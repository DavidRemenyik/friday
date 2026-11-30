import AppKit
import Carbon
import Combine
import FridayUI
import ServiceManagement

@MainActor
final class Onboarding {
    static let shared = Onboarding(file: Config.home.appendingPathComponent("onboarding.json"))

    private struct Progress: Codable, Equatable {
        var steps: [String: Bool] = [:]
        var memorySeeded = false
        var activated = false
        var completedAt: Date?
        var autostartSeeded = false
        var splashShown: Bool?
        var learned: [String]?
    }

    static let gestures = ["tap", "twice", "dictate", "hold", "wake", "stop", "circle", "draw", "drive", "appearance"]
    private static let voiceGestures: Set<String> = ["hold", "wake", "stop", "circle", "draw", "drive"]

    private let file: URL
    private let ink: Bool
    private let openAppearance: @MainActor () -> Void
    private var canTalk = true
    private var progress: Progress
    private weak var state: AppState?
    private var signIn: () -> Void = {}
    private var isSignedIn: () -> Bool = { false }
    private var endConversation: () -> Void = {}
    private var phaseWatch: AnyCancellable?
    private var permissionWatch: AnyCancellable?
    private var lastPhase: AgentPhase = .idle
    private var polling: Task<Void, Never>?
    private var seeding: Task<Void, Never>?

    private init(file: URL, ink: Bool = InkEngine.available, openAppearance: @escaping @MainActor () -> Void = { DashboardWindow.shared.show(page: .appearance) }) {
        self.file = file
        self.ink = ink
        self.openAppearance = openAppearance
        progress = (try? JSONDecoder().decode(Progress.self, from: Data(contentsOf: file))) ?? Progress()
    }

    var isNeeded: Bool { progress.completedAt == nil }
    var practicing: Bool { isNeeded && state?.lessonNeedsField == true }
    private var nextGesture: String? {
        Self.gestures.first { gesture in
            !(progress.learned ?? []).contains(gesture)
            && (gesture != "draw" || ink)
            && (canTalk || !Self.voiceGestures.contains(gesture))
        }
    }

    func start(state: AppState, signIn: @escaping () -> Void, isSignedIn: @escaping () -> Bool, endConversation: @escaping () -> Void) {
        bind(state)
        self.signIn = signIn
        self.isSignedIn = isSignedIn
        self.endConversation = endConversation
        LessonWindow.shared.install(state: state)
        if !progress.autostartSeeded {
            if SMAppService.mainApp.status == .notRegistered {
                do { try SMAppService.mainApp.register() }
                catch { Log.write("onboarding: launch at login failed: \(error.localizedDescription)") }
            }
            progress.autostartSeeded = true
            save()
        }
        if !progress.memorySeeded { seedIdentity() }
        if isNeeded { Account.shared.checkAccess() }
        if isNeeded && progress.splashShown != true {
            progress.splashShown = true
            save()
            Splash.show { [weak self] in self?.watch() }
        } else {
            watch()
        }
    }

    private func bind(_ state: AppState) {
        self.state = state
        state.onboardingAction = { [weak self] in self?.act($0) }
        phaseWatch = state.$phase.sink { [weak self] in self?.phaseChanged($0) }
        permissionWatch = Permissions.shared.$states.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.refresh()
        }
    }

    func allows(_ actions: [TalkKey.Action]) -> Bool {
        guard isNeeded, let state else { return true }
        let lesson = state.onboardingLesson
        let allowed = actions.allSatisfy { action in
            switch action {
            case .release, .cancel, .submit, .discard: return true
            case .press: return lesson == "hold" || lesson == "stop" || lesson == "circle" || lesson == "draw" || lesson == "drive"
            case .write: return lesson == "tap"
            case .edit: return lesson == "twice" || lesson == "dictate"
            case .record: return lesson == "dictate"
            }
        }
        if !allowed && lesson != nil { state.lessonMisses += 1 }
        return allowed
    }

    func optionKey(_ event: NSEvent) {
        guard isNeeded, let state, state.onboardingLesson != nil else { return }
        let flags = event.modifierFlags.rawValue
        state.leftOptionDown = flags & UInt(NX_DEVICELALTKEYMASK) != 0
        state.rightOptionDown = flags & UInt(NX_DEVICERALTKEYMASK) != 0
    }

    private func phaseChanged(_ phase: AgentPhase) {
        defer { lastPhase = phase }
        guard isNeeded, let lesson = state?.onboardingLesson else { return }
        switch lesson {
        case "hold", "wake":
            guard lastPhase == .speaking, phase == .listening else { return }
            noteGesture(lesson)
            if lesson == "hold" { Task { [weak self] in self?.endConversation() } }
        case "stop" where phase == .idle:
            show("wake")
        default: break
        }
    }

    private func show(_ lesson: String?) {
        guard let state, state.onboardingLesson != lesson else { return }
        if lesson == "wake" {
            state.wakePhrase = Config.wakePhrase
            if !Config.wakeWord { Config.wakeWord = true }
        }
        state.onboardingLesson = lesson
    }

    func noteGesture(_ id: String) {
        guard isNeeded, let state, state.onboardingLesson == id else { return }
        progress.learned = (progress.learned ?? []) + [id]
        show(nextGesture)
        if state.onboardingLesson == nil {
            progress.activated = true
            progress.completedAt = Date()
            dismiss()
            state.onboardingCheer = true
            Task { [weak state] in
                try? await Task.sleep(for: .seconds(1.6))
                state?.onboardingCheer = false
            }
        }
        save()
    }

    func replay() {
        reset()
        dismiss()
        Splash.show { [weak self] in self?.watch() }
    }

    private func skip() {
        progress.activated = true
        progress.completedAt = Date()
        dismiss()
        save()
    }

    private func reset() {
        progress.activated = false
        progress.completedAt = nil
        progress.learned = []
        save()
    }

    private func watch() {
        polling?.cancel()
        guard isNeeded, state != nil else { dismiss(); return }
        Permissions.shared.keepPolling = true
        Task { await Permissions.shared.refresh() }
        refresh()
        guard isNeeded else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.state != nil else { return }
                await Permissions.shared.refresh()
                self.refresh()
            }
        }
    }

    private func dismiss() {
        Permissions.shared.keepPolling = false
        polling?.cancel()
        polling = nil
        state?.onboarding = []
        state?.onboardingLesson = nil
    }

    private func refresh() {
        let permissions = Permissions.shared
        refresh(mic: permissions[.microphone], screen: permissions[.screen],
                accessibility: permissions[.accessibility],
                signedIn: isSignedIn(), waitlisted: Account.shared.waitlisted,
                ownKey: Provider.shared.usesOwnKeyReady, local: Provider.shared.usesLocal, canTalk: Provider.shared.canTalk)
    }

    private func refresh(mic: Permissions.State, screen: Permissions.State, accessibility: Permissions.State,
                         signedIn: Bool, waitlisted: Bool = false, ownKey: Bool = false, local: Bool = false, canTalk: Bool = true) {
        guard let state, isNeeded else { return }
        self.canTalk = canTalk
        let waiting = signedIn && waitlisted && !ownKey && !local
        let account = (signedIn && !waitlisted) || ownKey || local
        let ready = mic == .granted && screen == .granted && accessibility == .granted && account
        var rows = [
            permission(.microphone, mic),
            permission(.screen, screen),
            permission(.accessibility, accessibility),
            OnboardingItem(id: "account", title: waiting ? "On the Friday Cloud list" : "Account", detail: "",
                           done: account, actionTitle: account ? nil : waiting ? "Check again" : "Sign in"),
        ]
        if !account {
            rows.append(OnboardingItem(id: "own-key", title: "Use your own key", detail: "",
                                       done: false, actionTitle: "Set up"))
        }
        let steps = Dictionary(uniqueKeysWithValues: rows.filter { $0.id != "own-key" }.map { ($0.id, $0.done) })
        if progress.steps != steps {
            progress.steps = steps
            save()
        }
        let shown = ready ? [] : rows.filter { !$0.done }
        let lesson = ready ? nextGesture : nil
        if state.onboarding != shown { state.onboarding = shown }
        show(lesson)
    }

    private func permission(_ kind: Permissions.Kind, _ state: Permissions.State) -> OnboardingItem {
        OnboardingItem(id: kind.rawValue, title: kind.title,
                       detail: state == .restart ? "Allowed — restart Friday to apply" : "",
                       done: state == .granted,
                       actionTitle: state == .granted ? nil : state == .restart ? "Restart Friday" : "Allow")
    }

    private func act(_ id: String) {
        guard isNeeded else { return }
        switch id {
        case "microphone", "screen", "accessibility":
            guard let kind = Permissions.Kind(rawValue: id) else { return }
            switch Permissions.shared[kind] {
            case .granted: break
            case .restart: if let url = URL(string: "friday://restart") { NSWorkspace.shared.open(url) }
            case .missing: Permissions.shared.request(kind)
            }
            Task { await Permissions.shared.refresh() }
        case "account":
            if !Provider.shared.usesLocal { isSignedIn() ? Account.shared.checkAccess() : signIn() }
        case "own-key":
            DashboardWindow.shared.show(page: .account)
            return
        case "open-appearance":
            openAppearance()
            noteGesture("appearance")
            return
        case "skip-onboarding":
            skip()
            return
        case _ where id.hasPrefix("lesson-"):
            noteGesture(String(id.dropFirst("lesson-".count)))
            return
        default: return
        }
        refresh()
    }

    private func seedIdentity() {
        guard seeding == nil else { return }
        seeding = Task { [weak self] in
            await Task.detached(priority: .utility) { Self.seedMemory() }.value
            guard let self else { return }
            self.seeding = nil
            self.progress.memorySeeded = true
            self.save()
        }
    }

    private func save() {
        do { try JSONEncoder().encode(progress).write(to: file, options: .atomic) }
        catch { Log.write("onboarding: save failed: \(error.localizedDescription)") }
    }

    private nonisolated static func seedMemory() {
        func git(_ key: String) -> String {
            let command = Process()
            let output = Pipe()
            command.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            command.arguments = ["config", "--global", "--get", key]
            command.standardOutput = output
            command.standardError = FileHandle.nullDevice
            guard (try? command.run()) != nil else { return "" }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let ghDir = ProcessInfo.processInfo.environment["GH_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/gh")
        let gh = (try? String(contentsOf: ghDir.appendingPathComponent("hosts.yml"), encoding: .utf8)) ?? ""
        let ghUser = gh.split(separator: "\n").first { $0.hasPrefix("    user: ") }
            .map { String($0.dropFirst(10)).trimmingCharacters(in: .whitespaces) } ?? ""
        let signals = [("Mac account name", NSFullUserName()), ("Git name", git("user.name")),
                       ("Git email", git("user.email")), ("GitHub user", ghUser)]
        let core = Memory.shared.core
        let lines = signals.filter { !$0.1.isEmpty }.map { "- \($0.0): \(String($0.1.prefix(200)))" }.filter { !core.contains($0) }
        guard !lines.isEmpty else { return }
        Memory.shared.core = (core.isEmpty ? "" : core.trimmingCharacters(in: .whitespacesAndNewlines) + "\n") + lines.joined(separator: "\n")
    }

    static func selftest() -> Bool {
        let file = Config.home.appendingPathComponent("onboarding-selftest-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let state = AppState()
        var openedAppearance = false
        let onboarding = Onboarding(file: file, ink: true, openAppearance: { openedAppearance = true })
        onboarding.bind(state)
        let field = AXUIElementCreateSystemWide()
        func talk() { for phase in [AgentPhase.listening, .speaking, .listening] { state.phase = phase } }
        onboarding.refresh(mic: .missing, screen: .missing, accessibility: .missing, signedIn: false)
        onboarding.noteGesture("tap")
        guard onboarding.isNeeded, state.onboarding.map(\.id) == ["microphone", "screen", "accessibility", "account", "own-key"],
              state.onboardingLesson == nil, onboarding.progress.learned == nil, !onboarding.practicing,
              !onboarding.allows([.press]), state.lessonMisses == 0 else { return false }
        onboarding.refresh(mic: .granted, screen: .granted, accessibility: .granted, signedIn: true, waitlisted: true)
        guard state.onboarding.map(\.id) == ["account", "own-key"],
              state.onboarding.first?.actionTitle == "Check again",
              state.onboardingLesson == nil else { return false }
        let byokFile = Config.home.appendingPathComponent("onboarding-byok-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: byokFile) }
        let byok = Onboarding(file: byokFile, ink: true)
        let byokState = AppState()
        byok.bind(byokState)
        byok.refresh(mic: .granted, screen: .granted, accessibility: .granted, signedIn: false, ownKey: true, canTalk: false)
        guard byokState.onboarding.isEmpty, byokState.onboardingLesson == "tap" else { return false }
        byok.noteGesture("tap")
        byok.noteGesture("twice")
        byok.noteGesture("dictate")
        guard byokState.onboardingLesson == "appearance" else { return false }
        let localFile = Config.home.appendingPathComponent("onboarding-local-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: localFile) }
        let localOnboarding = Onboarding(file: localFile, ink: true)
        let localState = AppState()
        localOnboarding.bind(localState)
        localOnboarding.refresh(mic: .granted, screen: .granted, accessibility: .granted, signedIn: false, local: true, canTalk: true)
        guard localState.onboarding.isEmpty, localState.onboardingLesson == "tap" else { return false }
        onboarding.refresh(mic: .granted, screen: .restart, accessibility: .granted, signedIn: true)
        guard state.onboarding.map(\.id) == ["screen"], state.onboarding.first?.actionTitle == "Restart Friday",
              state.onboarding.first?.detail == "Allowed — restart Friday to apply",
              state.onboardingLesson == nil else { return false }
        onboarding.refresh(mic: .granted, screen: .granted, accessibility: .granted, signedIn: true)
        guard state.onboarding.isEmpty, state.onboardingLesson == "tap", onboarding.practicing,
              !onboarding.allows([.press]), state.lessonMisses == 1, !onboarding.allows([.edit(field)]),
              onboarding.allows([.write(field)]), onboarding.allows([.release(true)]) else { return false }
        onboarding.noteGesture("hold")
        guard state.onboardingLesson == "tap" else { return false }
        onboarding.noteGesture("tap")
        guard state.onboardingLesson == "twice", onboarding.practicing, !onboarding.allows([.write(field)]),
              onboarding.allows([.edit(field)]) else { return false }
        onboarding.act("lesson-twice")
        guard state.onboardingLesson == "dictate", onboarding.allows([.record]), onboarding.allows([.edit(field)]) else { return false }
        onboarding.noteGesture("dictate")
        guard state.onboardingLesson == "hold", !onboarding.practicing, onboarding.allows([.press]),
              !onboarding.allows([.record]) else { return false }
        state.phase = .listening
        state.phase = .idle
        guard state.onboardingLesson == "hold" else { return false }
        talk()
        guard state.onboardingLesson == "wake", !onboarding.allows([.press]) else { return false }
        state.phase = .idle
        talk()
        guard state.onboardingLesson == "stop", onboarding.allows([.press, .release(false)]) else { return false }
        state.phase = .idle
        guard state.onboardingLesson == "wake" else { return false }
        talk()
        onboarding.noteGesture("stop")
        state.phase = .idle
        guard state.onboardingLesson == "circle", onboarding.allows([.press]) else { return false }
        onboarding.noteGesture("circle")
        guard state.onboardingLesson == "draw", onboarding.allows([.press]), !onboarding.allows([.record]) else { return false }
        onboarding.noteGesture("draw")
        guard state.onboardingLesson == "drive", onboarding.allows([.press]) else { return false }
        onboarding.noteGesture("drive")
        guard state.onboardingLesson == "appearance", !onboarding.allows([.press]) else { return false }
        onboarding.act("open-appearance")
        guard openedAppearance else { return false }
        let plainFile = Config.home.appendingPathComponent("onboarding-selftest-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: plainFile) }
        let plain = Onboarding(file: plainFile, ink: false)
        let plainState = AppState()
        plain.bind(plainState)
        plain.progress.learned = ["tap", "twice", "dictate", "hold", "wake", "stop", "circle"]
        plain.refresh(mic: .granted, screen: .granted, accessibility: .granted, signedIn: true)
        guard plainState.onboardingLesson == "drive" else { return false }
        let reloaded = Onboarding(file: file, ink: true)
        guard !reloaded.isNeeded, reloaded.progress.activated, state.onboarding.isEmpty, onboarding.allows([.press]),
              state.onboardingLesson == nil, state.onboardingCheer, state.showsOnboarding else { return false }
        reloaded.reset()
        let replayed = AppState()
        reloaded.bind(replayed)
        reloaded.refresh(mic: .granted, screen: .granted, accessibility: .granted, signedIn: true)
        guard reloaded.isNeeded && !reloaded.progress.activated
            && replayed.onboarding.isEmpty && replayed.onboardingLesson == "tap" else { return false }
        reloaded.act("skip-onboarding")
        let skipped = Onboarding(file: file, ink: true)
        return !reloaded.isNeeded && !skipped.isNeeded && replayed.onboarding.isEmpty
            && replayed.onboardingLesson == nil && reloaded.allows([.press])
    }
}
