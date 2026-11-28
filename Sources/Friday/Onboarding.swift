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
    private var screenAtLaunch: Bool

    private init(file: URL) {
        self.file = file
        progress = (try? JSONDecoder().decode(Progress.self, from: Data(contentsOf: file))) ?? Progress()
        screenAtLaunch = Self.screenGranted
    }

    var isNeeded: Bool { progress.completedAt == nil }
    var practicing: Bool { isNeeded && state?.onboardingLesson.contains("tap") == true }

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
        guard isNeeded, let state, state.onboardingLesson.contains(id) else { return }
        progress.learned = (progress.learned ?? []) + [id]
        state.onboardingLesson.removeAll { $0 == id }
        if state.onboardingLesson.isEmpty {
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
        state?.onboardingLesson = []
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
        let waiting = signedIn && project.isEmpty && Account.shared.waitlisted
        let account = (signedIn && !waiting) || !project.isEmpty
        let restart = screen && !screenAtLaunch
        let ready = mic == .authorized && screen && !restart && accessibility && account
        let rows = [
            OnboardingItem(id: "microphone", title: "Microphone", detail: "", done: mic == .authorized,
                           actionTitle: mic == .authorized ? nil : mic == .notDetermined ? "Allow" : "Open Settings"),
            restart ? OnboardingItem(id: "screen", title: "Screen Recording", detail: "", actionTitle: "Restart")
                : permission("screen", "Screen Recording", screen),
            permission("accessibility", "Accessibility", accessibility),
            OnboardingItem(id: "account", title: waiting ? "On the Friday Cloud list" : "Account", detail: "",
                           done: account, actionTitle: account ? nil : waiting ? "Check again" : "Sign in")
        ]
        let steps = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.done) })
        let requested = progress.requested.union(["screen", "accessibility"].filter { steps[$0] == true })
        if progress.steps != steps || progress.requested != requested {
            progress.steps = steps
            progress.requested = requested
            save()
        }
        let shown = ready ? [] : rows.filter { !$0.done }
        let lesson = ready ? Self.gestures.filter { !(progress.learned ?? []).contains($0) } : []
        if state.onboarding != shown { state.onboarding = shown }
        if state.onboardingLesson != lesson { state.onboardingLesson = lesson }
    }

    private func permission(_ id: String, _ title: String, _ granted: Bool) -> OnboardingItem {
        OnboardingItem(id: id, title: title, detail: "", done: granted,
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
            guard !Self.screenGranted else {
                if !screenAtLaunch, let url = URL(string: "friday://restart") { NSWorkspace.shared.open(url) }
                return
            }
            if markRequested(id) { CGRequestScreenCaptureAccess() }
            else { openSettings("Privacy_ScreenCapture") }
        case "accessibility":
            guard !AXIsProcessTrusted() else { return }
            if markRequested(id) {
                AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            } else { openSettings("Privacy_Accessibility") }
        case "account":
            if Config.project.isEmpty { isSignedIn() ? Account.shared.checkAccess() : signIn() }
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
        onboarding.screenAtLaunch = false
        onboarding.refresh(mic: .denied, screen: false, accessibility: false, project: "")
        onboarding.noteGesture("tap")
        guard onboarding.isNeeded, state.onboarding.map(\.id) == ["microphone", "screen", "accessibility", "account"],
              state.onboardingLesson.isEmpty, onboarding.progress.learned == nil, !onboarding.practicing else { return false }
        onboarding.refresh(mic: .authorized, screen: true, accessibility: true, project: "test-project")
        guard state.onboarding.map(\.id) == ["screen"], state.onboarding.first?.actionTitle == "Restart",
              state.onboardingLesson.isEmpty else { return false }
        onboarding.screenAtLaunch = true
        onboarding.refresh(mic: .authorized, screen: true, accessibility: true, project: "test-project")
        guard state.onboarding.isEmpty, state.onboardingLesson == gestures, onboarding.practicing else { return false }
        onboarding.noteGesture("tap")
        onboarding.act("lesson-twice")
        onboarding.refresh(mic: .authorized, screen: true, accessibility: true, project: "test-project")
        guard state.onboardingLesson == ["hold"], onboarding.isNeeded, !onboarding.practicing else { return false }
        onboarding.noteGesture("hold")
        let reloaded = Onboarding(file: file)
        guard !reloaded.isNeeded, reloaded.progress.activated, state.onboarding.isEmpty,
              state.onboardingLesson.isEmpty, state.onboardingCheer, state.showsOnboarding else { return false }
        reloaded.reset()
        let replayed = AppState()
        reloaded.state = replayed
        reloaded.screenAtLaunch = true
        reloaded.refresh(mic: .authorized, screen: true, accessibility: true, project: "test-project")
        return reloaded.isNeeded && !reloaded.progress.activated
            && replayed.onboarding.isEmpty && replayed.onboardingLesson == gestures
    }
}
