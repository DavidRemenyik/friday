import AppKit
import ApplicationServices
import AVFoundation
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
    private var previewPlayer: AVAudioPlayer?

    init(file: URL, presents: Bool = true) {
        self.file = file
        self.presents = presents
        progress = (try? JSONDecoder().decode(Progress.self, from: Data(contentsOf: file))) ?? Progress()
    }

    var isNeeded: Bool { progress.completedAt == nil }
    var practicing: Bool { isNeeded && FridayOnboardingCoordinator.shared.state.stage == .tutorial(.dictation) }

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
        startVoice: @escaping (String?) -> Void = { _ in },
        speakPrompt: @escaping (String) -> Void = { _ in }
    ) {
        _ = (state, signIn)
        if !progress.memorySeeded { seedIdentity() }
        bindPermissions()
        let coordinator = FridayOnboardingCoordinator.shared
        coordinator.state.isSignedIn = isSignedIn()
        coordinator.state.onPreviewVoice = { [weak self] voice in
            self?.previewVoice(voice)
        }
        coordinator.state.onStartLiveVoice = { prompt in
            startVoice(prompt)
        }
        coordinator.state.onStopLiveVoice = {
            endConversation()
        }
        coordinator.state.onInterviewSpeak = { nextQuestion in
            speakPrompt("[App] Briefly acknowledge their answer in a few words and ask this next onboarding question out loud: \"\(nextQuestion)\"")
        }
        coordinator.state.onInterviewFinished = { pairs in
            Self.saveInterviewToMemory(pairs)
        }
        coordinator.state.unavailableSkillIDs = Skills.shared.unavailableIDs
        coordinator.state.onSkillsChosen = { ids in
            Skills.shared.setEnabled(ids)
        }
        coordinator.state.onPlanChosen = { key in
            if key != "free" {
                let name = key.capitalized
                coordinator.state.paywallConfirmation = "\(name) is coming soon. You're on Free for now, and I've noted that you want \(name)."
            }
            Task { _ = await Account.shared.choosePlan(key) }
        }
        coordinator.state.onDiscoveryPicked = { [weak self] channel, detail in
            self?.discovery = (channel, detail)
            self?.sendDiscovery()
        }
        coordinator.onComplete = { [weak self] in
            self?.sendDiscovery()
            self?.stopVoicePreview()
            self?.markCompleted()
        }
        FridayLiveDesktopDirector.shared.onGlidePointer = { point in
            CursorHalo.show(at: point)
        }
        FridayLiveDesktopDirector.shared.onWriterType = { text, _ in
            if let focused = Writer.shared.focused() {
                AXUIElementSetAttributeValue(focused, kAXSelectedTextAttribute as CFString, text as CFString)
            }
            coordinator.state.dictationText = text
        }
        FridayLiveDesktopDirector.shared.onTodayAction = { action in
            switch action {
            case "close", "hide":
                TodayPanelController.shared.hide()
            case "toggle":
                TodayPanelController.shared.toggle(state: state)
            default:
                TodayPanelController.shared.show(state: state)
            }
        }

        let args = CommandLine.arguments
        let variant = FridayOnboardingVariant.fromArguments(args)
        coordinator.state.variant = variant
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
            coordinator.show(initialStep: stepArg, variant: variant, clean: forced && args.contains("--friday-clean"), jumper: forced)
        }
    }

    private var discovery: (channel: String, detail: String?)?

    private func sendDiscovery() {
        guard let discovery, Account.shared.isSignedIn else { return }
        Task { await Account.shared.reportDiscovery(channel: discovery.channel, detail: discovery.detail) }
    }

    func replay(variant: FridayOnboardingVariant? = nil) {
        reset()
        let coordinator = FridayOnboardingCoordinator.shared
        if let variant {
            coordinator.state.variant = variant
        }
        coordinator.state.replayFromBeginning()
        if presents {
            coordinator.show(initialStep: .whatIsFriday, variant: coordinator.state.variant, clean: false, jumper: false)
        }
    }

    static func saveInterviewToMemory(_ pairs: [(question: String, answer: String)], memory: Memory = .shared) {
        guard !pairs.isEmpty else { return }
        let labels = ["Current work", "Biggest time sink", "Daily Mac apps", "First handoff"]
        for (idx, pair) in pairs.enumerated() {
            let answer = pair.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { continue }
            let label = idx < labels.count ? labels[idx] : "Interview \(idx + 1)"
            memory.add(
                kind: "fact",
                text: "Onboarding question: \(pair.question)\nAnswer: \(answer)",
                title: "Onboarding: \(label)"
            )
        }
    }

    func markCompleted() {
        stopVoicePreview()
        progress.completedAt = Date()
        save()
        Permissions.shared.keepPolling = false
    }

    func previewVoice(_ voice: FridayVoiceOption) {
        guard !FridayOnboardingCoordinator.shared.state.cleanCaptureMode else { return }
        stopVoicePreview()
        guard let url = voice.previewURL else {
            Log.write("voice preview: no sample for \(voice.id)")
            return
        }
        playPreviewFile(url)
    }

    static func previewSelftest() -> Bool {
        var ok = true
        for voice in FridayOnboardingCatalog.voices {
            shared.previewVoice(voice)
            let seconds = shared.previewPlayer?.duration ?? 0
            let playing = shared.previewPlayer?.isPlaying == true
            print("voice preview: \(voice.id) \(String(format: "%.1f", seconds)) s, playing \(playing)")
            ok = ok && seconds > 1 && playing
        }
        shared.stopVoicePreview()
        return ok
    }

    func stopVoicePreview() {
        previewPlayer?.stop()
        previewPlayer = nil
    }

    private func playPreviewFile(_ url: URL) {
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = 0.85
            player.prepareToPlay()
            player.play()
            previewPlayer = player
        } catch {
            Log.write("voice preview: playback failed: \(error.localizedDescription)")
        }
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
