import Combine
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

    static var script: URL? {
        if let path = ProcessInfo.processInfo.environment["FRIDAY_LOCAL_SCRIPT"] { return URL(fileURLWithPath: path) }
        return Bundle.main.url(forResource: "local-server", withExtension: "sh")
    }

    static let log = Config.home.appendingPathComponent("local-server.log")

    static var runtime: URL {
        if let path = ProcessInfo.processInfo.environment["FRIDAY_LOCAL_RUNTIME"] { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".friday-local")
    }

    static func missingDownloads() -> [String] {
        let python = runtime.appendingPathComponent(".venv/bin/python")
        var missing = FileManager.default.isExecutableFile(atPath: python.path) ? [] : ["the MLX runtime in \(runtime.path)"]
        let downloaded = downloadedModels()
        for model in Set([Config.localModel, Config.localVisionModel]).sorted() where !downloaded.contains(model) {
            missing.append(model)
        }
        return missing
    }

    var owned: Bool { process?.isRunning == true }

    private static let hub = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface/hub")

    static func cachedBytes(of models: [String]) -> Int64 {
        models.reduce(0) { sum, model in
            let blobs = hub.appendingPathComponent("models--" + model.replacingOccurrences(of: "/", with: "--")).appendingPathComponent("blobs")
            let files = (try? FileManager.default.contentsOfDirectory(at: blobs, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            return sum + files.reduce(0) { $0 + Int64((try? $1.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        }
    }

    static func remoteBytes(of models: [String]) async -> Int64 {
        var total: Int64 = 0
        for model in models {
            guard let url = URL(string: "https://huggingface.co/api/models/\(model)/tree/main"),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let files = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { continue }
            total += files.reduce(0) { $0 + ((($1["size"] as? NSNumber)?.int64Value) ?? 0) }
        }
        return total
    }

    static func downloadedModels() -> [String] {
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
        await refresh()
        if textUp && visionUp, !ready, !warming { await warm() }
    }

    func clearLoadingState() {
        loadingSince = nil
        loadingStatus = ""
        warming = false
    }

    func start(confirmed: Bool = false) {
        guard !owned else { return }
        guard confirmed || Self.missingDownloads().isEmpty else {
            lastError = "Confirm the download on the Local Models page first."
            return
        }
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

    func restart(confirmed: Bool = false) {
        guard let running = process else { return start(confirmed: confirmed) }
        running.terminationHandler = nil
        running.terminate()
        Task {
            while running.isRunning { try? await Task.sleep(for: .milliseconds(200)) }
            process = nil
            starting = false
            start(confirmed: confirmed)
        }
    }

    static func selftest() async -> Bool {
        guard ProcessInfo.processInfo.environment["FRIDAY_LOCAL_RUNTIME"] != nil, Self.script != nil, Config.mode != .local else {
            print("Needs FRIDAY_LOCAL_RUNTIME (a stand-in runtime), FRIDAY_LOCAL_SCRIPT, and local mode off")
            return false
        }
        let server = LocalServer.shared
        let missing = missingDownloads()
        server.start()
        let refused = !missing.isEmpty && !server.owned && server.lastError != nil
        print("unconfirmed start with \(missing): \(refused ? "refused" : "NOT refused")")
        guard refused else { return false }
        server.start(confirmed: true)
        let up = await server.until(up: true, seconds: 30)
        server.stop()
        let down = await server.until(up: false, seconds: 15)
        print("confirmed start: servers \(up ? "up" : "NOT up"), after stop \(down && !server.owned ? "down" : "NOT down"), error \(server.lastError ?? "none")")
        return up && down && !server.owned && server.lastError == nil
    }

    private func until(up wanted: Bool, seconds: Double) async -> Bool {
        await withCheckedContinuation { continuation in
            var watch: AnyCancellable?
            watch = $textUp.combineLatest($visionUp)
                .first { $0 == wanted && $1 == wanted }
                .map { _ in true }
                .timeout(.seconds(seconds), scheduler: DispatchQueue.main)
                .replaceEmpty(with: false)
                .sink { reached in
                    continuation.resume(returning: reached)
                    watch?.cancel()
                }
        }
    }

    private func waitUntilUp(_ task: Process) async {
        // The first start downloads the runtime and the model, which can take many minutes.
        let deadline = Date().addingTimeInterval(30 * 60)
        let models = Set([Config.localModel, Config.localVisionModel]).sorted()
        let downloading = { !Set(models).isSubset(of: Self.downloadedModels()) }
        let total = downloading() ? await Self.remoteBytes(of: models) : 0
        let size = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        while process === task, Date() < deadline {
            await refresh()
            if textUp && visionUp {
                starting = false
                Log.write("local server: listening")
                await warm()
                return
            } else if downloading() {
                let done = Self.cachedBytes(of: models)
                loadingStatus = total > 0 ? "Downloading models \(size(min(done, total))) / \(size(total))" : "Downloading models \(size(done))"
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
        loadingStatus = "Loading the model into memory…"
        let deadline = Date().addingTimeInterval(10 * 60)
        var primed = false
        var attempts = 0
        while !primed, Config.mode == .local {
            do {
                try await LocalSession.prime()
                primed = true
            } catch {
                if attempts == 0 { Log.write("local server: text model not answering yet, retrying: \(error.localizedDescription)") }
                attempts += 1
                guard Date() < deadline else {
                    Log.write("local server: text model never answered: \(error.localizedDescription)")
                    break
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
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
        ready = Config.mode == .local && primed && textUp && visionUp
        Log.write("local server: \(ready ? "ready" : "not ready")")
        loadingSince = nil
        loadingStatus = ""
    }
}
