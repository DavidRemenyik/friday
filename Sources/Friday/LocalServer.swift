import Foundation

@MainActor
final class LocalServer: ObservableObject {
    static let shared = LocalServer()

    @Published private(set) var textUp = false
    @Published private(set) var visionUp = false
    @Published private(set) var starting = false
    @Published private(set) var warming = false
    @Published private(set) var ready = false
    @Published private(set) var loadingSince: Date?
    @Published private(set) var loadingStatus: String = ""
    @Published private(set) var lastError: String?
    private var process: Process?

    static var autoStart: Bool {
        get { UserDefaults.standard.object(forKey: "localAutoStart") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "localAutoStart") }
    }

    static var script: URL? {
        if let path = ProcessInfo.processInfo.environment["FRIDAY_LOCAL_SCRIPT"] { return URL(fileURLWithPath: path) }
        return Bundle.main.url(forResource: "local-server", withExtension: "sh")
    }

    static let log = Config.home.appendingPathComponent("local-server.log")

    var owned: Bool { process?.isRunning == true }

    static func downloadedModels() -> [String] {
        let hub = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface/hub")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: hub.path)) ?? []
        return names.filter { $0.hasPrefix("models--") }.compactMap { name in
            let snapshots = hub.appendingPathComponent(name).appendingPathComponent("snapshots")
            let complete = ((try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)) ?? []).contains { snapshot in
                let files = (try? FileManager.default.contentsOfDirectory(atPath: snapshots.appendingPathComponent(snapshot).path)) ?? []
                return files.contains("config.json") && files.contains { $0.hasSuffix(".safetensors") }
            }
            guard complete else { return nil }
            return name.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
        }.sorted()
    }

    func refresh() async {
        async let text = LocalLLM.isUp()
        async let vision = LocalLLM.isUp(vision: true)
        (textUp, visionUp) = await (text, vision)
    }

    func activateForLocalMode() async {
        if ready && textUp && visionUp {
            await refresh()
            if textUp && visionUp { return }
        }
        ready = false
        if loadingSince == nil { loadingSince = Date() }
        loadingStatus = "Starting local models…"
        if Self.autoStart {
            await startIfNeeded()
        } else {
            await refresh()
            if textUp && visionUp {
                await warm()
            } else {
                loadingSince = nil
                loadingStatus = ""
            }
        }
    }

    func clearLoadingState() {
        loadingSince = nil
        loadingStatus = ""
        warming = false
    }

    func startIfNeeded() async {
        if loadingSince == nil, Config.mode == .local {
            loadingSince = Date()
            loadingStatus = "Starting local models…"
        }
        await refresh()
        if !(textUp && visionUp) {
            start()
        } else {
            await warm()
        }
    }

    func start() {
        guard !owned else { return }
        guard let script = Self.script, FileManager.default.fileExists(atPath: script.path) else {
            lastError = "local-server.sh is missing from this build of Friday."
            return
        }
        let local = ["127.0.0.1", "localhost"]
        guard local.contains(Config.localURL.host ?? ""), local.contains(Config.localVisionURL.host ?? "") else {
            lastError = "Friday only starts servers on this Mac. Start the server at the address you set yourself."
            return
        }
        FileManager.default.createFile(atPath: Self.log.path, contents: nil)
        let output: FileHandle
        do { output = try FileHandle(forWritingTo: Self.log) } catch {
            lastError = error.localizedDescription
            return
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [script.path]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        environment["FRIDAY_LOCAL_MODEL"] = Config.localModel
        environment["FRIDAY_LOCAL_VISION_MODEL"] = Config.localVisionModel
        environment["FRIDAY_LOCAL_PORT"] = String(Config.localURL.port ?? 8080)
        environment["FRIDAY_LOCAL_VISION_PORT"] = String(Config.localVisionURL.port ?? 8081)
        task.environment = environment
        task.standardOutput = output
        task.standardError = output
        task.terminationHandler = { [weak self] ended in
            let status = ended.terminationStatus, reason = ended.terminationReason
            Task { @MainActor in
                guard let self, self.process === ended else { return }
                self.process = nil
                self.starting = false
                self.warming = false
                self.ready = false
                self.loadingSince = nil
                self.loadingStatus = ""
                if reason == .exit, status != 0 {
                    self.lastError = "The model server stopped (exit \(status)). Details are in \(Self.log.path)."
                }
                Log.write("local server: stopped (\(status))")
                await self.refresh()
            }
        }
        do {
            try task.run()
        } catch {
            lastError = error.localizedDescription
            return
        }
        process = task
        starting = true
        ready = false
        if loadingSince == nil { loadingSince = Date() }
        loadingStatus = "Starting local models…"
        lastError = nil
        Log.write("local server: starting text=\(Config.localModel) vision=\(Config.localVisionModel)")
        Task { await waitUntilUp(task) }
    }

    func stop() {
        ready = false
        warming = false
        loadingSince = nil
        loadingStatus = ""
        process?.terminate()
    }

    func restart() {
        guard let running = process else { return start() }
        running.terminationHandler = nil
        running.terminate()
        Task {
            while running.isRunning { try? await Task.sleep(for: .milliseconds(200)) }
            process = nil
            starting = false
            start()
        }
    }

    private func waitUntilUp(_ task: Process) async {
        // The first start downloads the runtime and the model, which can take many minutes.
        let deadline = Date().addingTimeInterval(30 * 60)
        while process === task, Date() < deadline {
            await refresh()
            if textUp && visionUp {
                starting = false
                Log.write("local server: ready")
                await warm()
                return
            } else if textUp && !visionUp {
                loadingStatus = "Loading vision model…"
            } else if !textUp && visionUp {
                loadingStatus = "Loading text model…"
            }
            try? await Task.sleep(for: .seconds(2))
        }
        if process === task {
            starting = false
            loadingSince = nil
            loadingStatus = ""
        }
    }

    private func warm() async {
        guard Config.mode == .local else {
            clearLoadingState()
            return
        }
        warming = true
        if loadingSince == nil { loadingSince = Date() }
        loadingStatus = "Priming local model…"
        await LocalSession.prime()
        guard Config.mode == .local else {
            clearLoadingState()
            return
        }
        loadingStatus = "Loading speech models…"
        do {
            _ = try await Parakeet.shared.prepare()
            try await LocalTTS.shared.prepare()
        } catch {
            Log.write("local server: speech models did not load: \(error.localizedDescription)")
        }
        warming = false
        ready = Config.mode == .local && textUp && visionUp
        loadingSince = nil
        loadingStatus = ""
    }
}
