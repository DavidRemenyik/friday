import FluidAudio
import Foundation

actor Parakeet {
    static let shared = Parakeet()
    private var manager: AsrManager?
    private var loading: Task<AsrManager, Error>?

    func prepare() async throws -> AsrManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        let task = Task {
            Log.write("parakeet: loading the on-device speech model")
            let models = try await AsrModels.downloadAndLoad(version: .v3)
            let manager = AsrManager()
            try await manager.loadModels(models)
            Log.write("parakeet: ready")
            return manager
        }
        loading = task
        defer { loading = nil }
        let ready = try await task.value
        manager = ready
        return ready
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        let manager = try await prepare()
        var state = try TdtDecoderState()
        return try await manager.transcribe(samples, decoderState: &state).text
    }

    func transcribe(_ file: URL) async throws -> String {
        let manager = try await prepare()
        var state = try TdtDecoderState()
        return try await manager.transcribe(file, decoderState: &state).text
    }

    static func samples(_ pcm: Data) -> [Float] {
        pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
    }
}
