import AppKit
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

    static let gestures = ["tap", "twice", "hold"]

    private let file: URL
    private var progress: Progress
    private weak var state: AppState?
    private var signIn: () -> Void = {}
    private var isSignedIn: () -> Bool = { false }
    private var polling: Task<Void, Never>?
    private var seeding: Task<Void, Never>?

    private init(file: URL) {
        self.file = file
        progress = (try? JSONDecoder().decode(Progress.self, from: Data(contentsOf: file))) ?? Progress()
    }

    var isNeeded: Bool { progress.completedAt == nil }
    var practicing: Bool { isNeeded && state?.lessonNeedsField == true }
    private var nextGesture: String? { Self.gestures.first { !(progress.learned ?? []).contains($0) } }

    func start(state: AppState, signIn: @escaping () -> Void, isSignedIn: @escaping () -> Bool) {
        self.state = state
        self.signIn = signIn
        self.isSignedIn = isSignedIn
        state.onboardingAction = { [weak self] in self?.act($0) }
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

    func noteGesture(_ id: String) {
        guard isNeeded, let state, state.onboardingLesson == id else { return }
        progress.learned = (progress.learned ?? []) + [id]
        state.onboardingLesson = nextGesture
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

    private func reset() {
        progress.activated = false
        progress.completedAt = nil
        progress.learned = []
        save()
    }

    private func watch() {
        polling?.cancel()
        guard isNeeded, state != nil else { dismiss(); return }
        refresh()
        guard isNeeded else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.state != nil else { return }
                self.refresh()
            }
        }
    }

    private func dismiss() {
        polling?.cancel()
        polling = nil
        state?.onboarding = []
        state?.onboardingLesson = nil
    }

    private func refresh() {
        let permissions = Permissions.shared
        refresh(mic: permissions[.microphone], screen: permissions[.screen],
                accessibility: permissions[.accessibility], project: Config.project)
    }

    private func refresh(mic: Permissions.State, screen: Permissions.State, accessibility: Permissions.State, project: String) {
        guard let state, isNeeded else { return }
        let signedIn = isSignedIn()
        let waiting = signedIn && project.isEmpty && Account.shared.waitlisted
        let account = (signedIn && !waiting) || !project.isEmpty || Config.mode == .local
        let ready = mic == .granted && screen == .granted && accessibility == .granted && account
        let rows = [
            permission(.microphone, mic),
            permission(.screen, screen),
            permission(.accessibility, accessibility),
            OnboardingItem(id: "account", title: waiting ? "On the Friday Cloud list" : "Account", detail: "",
                           done: account, actionTitle: account ? nil : waiting ? "Check again" : "Sign in")
        ]
        let steps = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.done) })
        if progress.steps != steps {
            progress.steps = steps
            save()
        }
        let shown = ready ? [] : rows.filter { !$0.done }
        let lesson = ready ? nextGesture : nil
        if state.onboarding != shown { state.onboarding = shown }
        if state.onboardingLesson != lesson { state.onboardingLesson = lesson }
    }

    private func permission(_ kind: Permissions.Kind, _ state: Permissions.State) -> OnboardingItem {
        OnboardingItem(id: kind.rawValue, title: kind.title, detail: "", done: state == .granted,
                       actionTitle: state == .granted ? nil : state == .restart ? "Restart" : "Allow")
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
        case "account":
            if Config.project.isEmpty, Config.mode != .local {
                isSignedIn() ? Account.shared.checkAccess() : signIn()
            }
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
        let onboarding = Onboarding(file: file)
        onboarding.state = state
        onboarding.refresh(mic: .missing, screen: .missing, accessibility: .missing, project: "")
        onboarding.noteGesture("tap")
        let expected = Config.mode == .local
            ? ["microphone", "screen", "accessibility"]
            : ["microphone", "screen", "accessibility", "account"]
        guard onboarding.isNeeded, state.onboarding.map(\.id) == expected,
              state.onboardingLesson == nil, onboarding.progress.learned == nil, !onboarding.practicing else { return false }
        onboarding.refresh(mic: .granted, screen: .restart, accessibility: .granted, project: "test-project")
        guard state.onboarding.map(\.id) == ["screen"], state.onboarding.first?.actionTitle == "Restart",
              state.onboardingLesson == nil else { return false }
        onboarding.refresh(mic: .granted, screen: .granted, accessibility: .granted, project: "test-project")
        guard state.onboarding.isEmpty, state.onboardingLesson == "tap", onboarding.practicing else { return false }
        onboarding.noteGesture("hold")
        guard state.onboardingLesson == "tap" else { return false }
        onboarding.noteGesture("tap")
        guard state.onboardingLesson == "twice", onboarding.practicing else { return false }
        onboarding.act("lesson-twice")
        onboarding.refresh(mic: .granted, screen: .granted, accessibility: .granted, project: "test-project")
        guard state.onboardingLesson == "hold", onboarding.isNeeded, !onboarding.practicing else { return false }
        onboarding.noteGesture("hold")
        let reloaded = Onboarding(file: file)
        guard !reloaded.isNeeded, reloaded.progress.activated, state.onboarding.isEmpty,
              state.onboardingLesson == nil, state.onboardingCheer, state.showsOnboarding else { return false }
        reloaded.reset()
        let replayed = AppState()
        reloaded.state = replayed
        reloaded.refresh(mic: .granted, screen: .granted, accessibility: .granted, project: "test-project")
        return reloaded.isNeeded && !reloaded.progress.activated
            && replayed.onboarding.isEmpty && replayed.onboardingLesson == "tap"
    }
}
