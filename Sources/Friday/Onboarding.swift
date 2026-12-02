import AppKit
import Combine
import FridayUI

@MainActor
final class Onboarding {
    static let shared = Onboarding(file: Config.home.appendingPathComponent("onboarding.json"))

    private struct Progress: Codable, Equatable {
        var memorySeeded = false
        var completedAt: Date?
    }

    private let file: URL
    private let presents: Bool
    private var progress: Progress
    private var permissionWatch: AnyCancellable?
    private var seeding: Task<Void, Never>?

    init(file: URL, presents: Bool = true) {
        self.file = file
        self.presents = presents
        progress = (try? JSONDecoder().decode(Progress.self, from: Data(contentsOf: file))) ?? Progress()
    }

    var isNeeded: Bool { progress.completedAt == nil }
    var practicing: Bool { false }

    func allows(_ actions: [TalkKey.Action]) -> Bool {
        guard isNeeded else { return true }
        return FridayOnboardingCoordinator.shared.state.activeVoiceTutorialStep != nil
    }

    func optionKey(_ event: NSEvent) {
        guard isNeeded else { return }
        let flags = event.modifierFlags
        let state = FridayOnboardingCoordinator.shared.state
        state.isControlPressed = flags.contains(.control)
        state.isOptionPressed = flags.contains(.option)
        state.isCommandPressed = flags.contains(.command)
        state.isShiftPressed = flags.contains(.shift)
    }

    func noteGesture(_ id: String) {
        _ = id
    }

    func start(
        state: AppState,
        signIn: @escaping () -> Void,
        isSignedIn: @escaping () -> Bool,
        endConversation: @escaping () -> Void,
        startVoice: @escaping (String?) -> Void = { _ in }
    ) {
        _ = (state, signIn)
        if !progress.memorySeeded { seedIdentity() }
        bindPermissions()
        let coordinator = FridayOnboardingCoordinator.shared
        coordinator.state.isSignedIn = isSignedIn()
        coordinator.state.onStartLiveVoice = { prompt in
            startVoice(prompt)
        }
        coordinator.state.onStopLiveVoice = {
            endConversation()
        }
        coordinator.onComplete = { [weak self] in
            self?.markCompleted()
        }
        FridayLiveDesktopDirector.shared.onGlidePointer = { point in
            CursorHalo.show(at: point)
        }

        let args = CommandLine.arguments
        let forced = args.contains("--friday-onboarding")
        if forced && !isNeeded { reset() }
        guard isNeeded else { return }
        Account.shared.checkAccess()
        if presents {
            let stepArg = args.firstIndex(of: "--friday-step").flatMap { idx in
                idx + 1 < args.count ? FridayJumpStep(rawValue: args[idx + 1]) : nil
            }
            if let timeIdx = args.firstIndex(of: "--friday-video-time"),
               timeIdx + 1 < args.count,
               let secs = Double(args[timeIdx + 1]) {
                coordinator.state.introVideoTimeSeconds = secs
            }
            coordinator.show(initialStep: stepArg, clean: forced && args.contains("--friday-clean"), jumper: forced)
        }
    }

    func replay() {
        reset()
        FridayOnboardingCoordinator.shared.state.replayFromBeginning()
        if presents {
            FridayOnboardingCoordinator.shared.show(initialStep: .whatIsFriday, clean: false, jumper: false)
        }
    }

    func markCompleted() {
        progress.completedAt = Date()
        save()
        Permissions.shared.keepPolling = false
    }

    private func reset() {
        progress.completedAt = nil
        save()
    }

    private func bindPermissions() {
        permissionWatch?.cancel()
        syncPermissionsFromSystem()
        permissionWatch = Permissions.shared.$states
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncPermissionsFromSystem()
            }
    }

    func syncPermissionsFromSystem() {
        let p = Permissions.shared
        var granted: Set<FridayPermissionStepKind> = []
        if p[.microphone] == .granted { granted.insert(.microphone) }
        if p[.screen] == .granted { granted.insert(.screenRecording) }
        if p[.accessibility] == .granted { granted.insert(.accessibility) }
        FridayOnboardingCoordinator.shared.state.grantedPermissions = granted
        FridayOnboardingCoordinator.shared.state.screenRecordingNeedsReopen = (p[.screen] == .restart)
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
        let onboarding = Onboarding(file: file, presents: false)
        guard onboarding.isNeeded else { return false }
        onboarding.markCompleted()
        guard !onboarding.isNeeded else { return false }
        let reloaded = Onboarding(file: file, presents: false)
        guard !reloaded.isNeeded else { return false }
        reloaded.replay()
        guard reloaded.isNeeded else { return false }
        return true
    }
}
