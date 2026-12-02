import AppKit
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
    private var previewSession: LiveSession?
    private var previewTimeout: Task<Void, Never>?
    private var previewPCM = Data()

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

    private var discovery: (channel: String, detail: String?)?

    private func sendDiscovery() {
        guard let discovery, Account.shared.isSignedIn else { return }
        Task { await Account.shared.reportDiscovery(channel: discovery.channel, detail: discovery.detail) }
    }

    func replay() {
        reset()
        FridayOnboardingCoordinator.shared.state.replayFromBeginning()
        if presents {
            FridayOnboardingCoordinator.shared.show(initialStep: .whatIsFriday, clean: false, jumper: false)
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

    static func voicePreviewCacheURL(for voiceID: String, home: URL = Config.home) -> URL {
        home.appendingPathComponent("voice-previews/\(voiceID.lowercased()).wav")
    }

    static func wrapPCMAsWAV(_ pcm: Data, sampleRate: UInt32 = 24000, channels: UInt16 = 1, bitsPerSample: UInt16 = 16) -> Data {
        var wav = Data(capacity: 44 + pcm.count)
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcm.count)
        let chunkSize = 36 + dataSize
        wav.append(contentsOf: "RIFF".utf8)
        withUnsafeBytes(of: chunkSize.littleEndian) { wav.append(contentsOf: $0) }
        wav.append(contentsOf: "WAVEfmt ".utf8)
        withUnsafeBytes(of: UInt32(16).littleEndian) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: channels.littleEndian) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: sampleRate.littleEndian) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: byteRate.littleEndian) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: blockAlign.littleEndian) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: bitsPerSample.littleEndian) { wav.append(contentsOf: $0) }
        wav.append(contentsOf: "data".utf8)
        withUnsafeBytes(of: dataSize.littleEndian) { wav.append(contentsOf: $0) }
        wav.append(pcm)
        return wav
    }

    func previewVoice(_ voice: FridayVoiceOption) {
        guard !FridayOnboardingCoordinator.shared.state.cleanCaptureMode else { return }
        stopVoicePreview()
        let cacheURL = Self.voicePreviewCacheURL(for: voice.id)
        if let size = (try? FileManager.default.attributesOfItem(atPath: cacheURL.path)[.size] as? NSNumber)?.intValue,
           size > 1000 {
            playPreviewFile(cacheURL)
            return
        }
        guard Provider.shared.canTalk, !Provider.shared.usesLocal else {
            Log.write("voice preview: sign in required to generate sample for \(voice.id)")
            return
        }
        let session = LiveSession(
            instruction: "Say this exact short greeting warmly and nothing else: \"Hi, I'm Friday. Nice to meet you.\"",
            declarations: [],
            voice: voice.id
        )
        previewSession = session
        previewPCM = Data()
        let finish: () -> Void = { [weak self] in
            guard let self, self.previewSession === session else { return }
            let pcm = self.previewPCM
            self.stopVoicePreview()
            guard !pcm.isEmpty else { return }
            let wav = Self.wrapPCMAsWAV(pcm)
            do {
                try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try wav.write(to: cacheURL, options: .atomic)
                self.playPreviewFile(cacheURL)
            } catch {
                Log.write("voice preview: failed to cache \(voice.id): \(error.localizedDescription)")
            }
        }
        session.onEvent = { [weak self] event in
            guard let self, self.previewSession === session else { return }
            switch event {
            case .ready:
                session.sendText("Say the greeting now.")
            case .audio(let pcm):
                self.previewPCM.append(pcm)
            case .turnComplete:
                finish()
            case .closed(let reason):
                Log.write("voice preview: \(voice.id) closed: \(reason)")
                if !self.previewPCM.isEmpty { finish() } else { self.stopVoicePreview() }
            default:
                break
            }
        }
        previewTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard let self, !Task.isCancelled, self.previewSession === session else { return }
            finish()
        }
        session.open()
    }

    func stopVoicePreview() {
        previewTimeout?.cancel()
        previewTimeout = nil
        previewSession?.close()
        previewSession = nil
        previewPCM = Data()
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
