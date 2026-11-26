import AppKit
import ApplicationServices
import AVFoundation
import FridayUI
import ServiceManagement

@MainActor
final class Onboarding {
    static let shared = Onboarding(file: Config.home.appendingPathComponent("onboarding.json"))

    private struct Progress: Codable, Equatable {
        var steps: [String: Bool] = [:]
        var requested: Set<String> = []
        var memoryAllowed = false
        var memorySeeded = false
        var activated = false
        var completedAt: Date?
        var autostartSeeded = false
    }

    private let file: URL
    private var progress: Progress
    private weak var state: AppState?
    private var signIn: () -> Void = {}
    private var isSignedIn: () -> Bool = { false }
    private var beginLesson: () -> Void = {}
    private var polling: Task<Void, Never>?
    private var seeding: Task<Void, Never>?
    private var lessonReady = false
    private var essentialsReady = false

    private init(file: URL) {
        self.file = file
        progress = (try? JSONDecoder().decode(Progress.self, from: Data(contentsOf: file))) ?? Progress()
    }

    var isNeeded: Bool { progress.completedAt == nil }

    func start(state: AppState, signIn: @escaping () -> Void, isSignedIn: @escaping () -> Bool, beginLesson: @escaping () -> Void) {
        self.state = state
        self.signIn = signIn
        self.isSignedIn = isSignedIn
        self.beginLesson = beginLesson
        state.onboardingAction = { [weak self] in self?.act($0) }
        if !progress.autostartSeeded {
            if SMAppService.mainApp.status == .notRegistered {
                do { try SMAppService.mainApp.register() }
                catch { Log.write("onboarding: launch at login failed: \(error.localizedDescription)") }
            }
            progress.autostartSeeded = true
            save()
        }
        if progress.memoryAllowed && !progress.memorySeeded { seedAfterConsent() }
        watch()
    }

    func noteExchange() {
        guard isNeeded, essentialsReady else { return }
        progress.steps["memory"] = true
        progress.activated = true
        progress.steps["lesson"] = true
        progress.completedAt = Date()
        save()
        dismiss()
        Proactive.shared.nudge("Friday now remembers what you work on locally. Try asking “what was I doing this morning?” — and you can turn on Extensive capture in Dashboard > Privacy.")
    }

    func replay() {
        progress.activated = false
        progress.completedAt = nil
        progress.steps["lesson"] = false
        save()
        watch()
    }

    private func watch() {
        polling?.cancel()
        polling = nil
        lessonReady = false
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
        lessonReady = false
        state?.onboarding = []
        state?.onboardingHint = ""
    }

    private func refresh() {
        refresh(
            mic: AVCaptureDevice.authorizationStatus(for: .audio),
            screen: Self.screenGranted,
            accessibility: AXIsProcessTrusted(),
            project: Config.project
        )
    }

    private func refresh(mic: AVAuthorizationStatus, screen: Bool, accessibility: Bool, project: String) {
        guard let state, isNeeded else { return }
        let signedIn = isSignedIn()
        let account = signedIn || !project.isEmpty
        let memory = progress.steps["memory"] == true
        essentialsReady = mic == .authorized && screen && accessibility && account
        let ready = essentialsReady && memory
        let memoryDetail = progress.memorySeeded ? "Saved. Friday remembers notes, conversations, and active windows locally." :
            memory ? "Skipped identity seed. Friday still remembers conversations and active windows locally." :
            progress.memoryAllowed ? "Saving your identity…" :
            "Friday remembers conversations and active windows locally. Also seed your name from git and this Mac?"
        let rows = [
            OnboardingItem(id: "microphone", title: "Microphone", detail: "Lets Friday hear you.", done: mic == .authorized,
                           actionTitle: mic == .authorized ? nil : mic == .notDetermined ? "Allow" : "Open Settings"),
            permission("screen", "Screen Recording", "Lets Friday see your screen.", screen),
            permission("accessibility", "Accessibility", "Lets Friday control apps when you ask.", accessibility),
            OnboardingItem(id: "account", title: "Account", detail: signedIn ? "Signed in" : project.isEmpty ? "Sign in for free" : "Google Cloud project: \(project)",
                           done: account, actionTitle: account ? nil : "Sign in for free"),
            OnboardingItem(id: "memory", title: "Memory", detail: memoryDetail, done: memory,
                           actionTitle: memory || progress.memoryAllowed ? nil : "Yes"),
            OnboardingItem(id: "lesson", title: "Try Friday", detail: ready ? "Your turn." : "Finish the checklist to try it live.")
        ]
        let steps = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.done) })
        let requested = progress.requested.union(["screen", "accessibility"].filter { steps[$0] == true })
        if progress.steps != steps || progress.requested != requested {
            progress.steps = steps
            progress.requested = requested
            save()
        }
        if state.onboarding != rows { state.onboarding = rows }
        let hint = ready ? "Hold the right ⌥ key and ask me anything, for example “What can you do?” Then release to hear my answer." : ""
        if state.onboardingHint != hint { state.onboardingHint = hint }
        let justReady = ready && !lessonReady
        lessonReady = ready
        if justReady { beginLesson() }
    }

    private func permission(_ id: String, _ title: String, _ detail: String, _ granted: Bool) -> OnboardingItem {
        OnboardingItem(id: id, title: title, detail: detail, done: granted,
                       actionTitle: granted ? nil : progress.requested.contains(id) ? "Open Settings" : "Allow")
    }

    static var screenGranted: Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // Preflight can lag after a grant; check whether WindowServer exposes foreign window titles.
        let windows = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return windows?.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? Int32, owner != getpid(),
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let name = window[kCGWindowName as String] as? String else { return false }
            return !name.isEmpty
        } ?? false
    }

    private func act(_ id: String) {
        guard isNeeded else { return }
        switch id {
        case "microphone":
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { _ in }
            case .authorized: break
            default: openSettings("Privacy_Microphone")
            }
        case "screen":
            guard !Self.screenGranted else { return }
            if markRequested(id) { CGRequestScreenCaptureAccess() }
            else { openSettings("Privacy_ScreenCapture") }
        case "accessibility":
            guard !AXIsProcessTrusted() else { return }
            if markRequested(id) {
                AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            } else { openSettings("Privacy_Accessibility") }
        case "account":
            if !isSignedIn(), Config.project.isEmpty { signIn() }
        case "memory", "memory-skip":
            chooseMemory(allow: id == "memory")
        default: return
        }
        refresh()
    }

    private func chooseMemory(allow: Bool) {
        guard progress.steps["memory"] != true, !progress.memoryAllowed else { return }
        progress.memoryAllowed = allow
        if !allow { progress.steps["memory"] = true }
        save()
        if allow { seedAfterConsent() }
    }

    private func seedAfterConsent() {
        guard seeding == nil else { return }
        seeding = Task { [weak self] in
            await Task.detached(priority: .utility) { Self.seedMemory() }.value
            guard let self else { return }
            self.seeding = nil
            self.progress.memorySeeded = true
            self.progress.steps["memory"] = true
            self.save()
            self.refresh()
        }
    }

    private func markRequested(_ id: String) -> Bool {
        let inserted = progress.requested.insert(id).inserted
        if inserted { save() }
        return inserted
    }

    private func save() {
        do { try JSONEncoder().encode(progress).write(to: file, options: .atomic) }
        catch { Log.write("onboarding: save failed: \(error.localizedDescription)") }
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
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
        var lessons = 0
        onboarding.beginLesson = { lessons += 1 }
        onboarding.refresh(mic: .denied, screen: false, accessibility: false, project: "")
        onboarding.noteExchange()
        guard onboarding.isNeeded, state.onboarding.allSatisfy({ !$0.done }), lessons == 0 else { return false }
        onboarding.isSignedIn = { true }
        onboarding.refresh(mic: .authorized, screen: true, accessibility: true, project: "")
        guard state.onboarding.first(where: { $0.id == "account" })?.detail == "Signed in",
              state.onboardingHint.isEmpty, lessons == 0 else { return false }
        onboarding.isSignedIn = { false }
        onboarding.chooseMemory(allow: false)
        onboarding.refresh(mic: .authorized, screen: true, accessibility: true, project: "test-project")
        onboarding.refresh(mic: .authorized, screen: true, accessibility: true, project: "test-project")
        guard lessons == 1, !state.onboardingHint.isEmpty, state.onboarding.filter(\.done).count == 5 else { return false }
        onboarding.noteExchange()
        let reloaded = Onboarding(file: file)
        guard !reloaded.isNeeded, reloaded.progress.activated, !reloaded.progress.memorySeeded,
              state.onboarding.isEmpty, state.onboardingHint.isEmpty else { return false }
        reloaded.replay()
        guard reloaded.isNeeded, !reloaded.progress.activated, reloaded.progress.steps["memory"] == true else { return false }

        let undecidedFile = Config.home.appendingPathComponent("onboarding-selftest-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: undecidedFile) }
        let undecided = Onboarding(file: undecidedFile)
        let undecidedState = AppState()
        undecided.state = undecidedState
        undecided.refresh(mic: .authorized, screen: true, accessibility: true, project: "test-project")
        undecided.noteExchange()
        let undecidedReloaded = Onboarding(file: undecidedFile)
        return !undecidedReloaded.isNeeded && undecidedReloaded.progress.activated
            && !undecidedReloaded.progress.memorySeeded && undecidedState.onboarding.isEmpty
    }
}
