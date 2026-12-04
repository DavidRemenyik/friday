import FluidAudio
import Foundation

actor SpeechTTS {
    static let shared = SpeechTTS()
    private static let voice = "af_heart"
    private var manager: KokoroAneManager?
    private var loading: Task<KokoroAneManager, Error>?

    func prepare() async throws {
        _ = try await ready()
    }

    func speak(_ text: String) async throws -> Data {
        let tts = try await ready()
        let result = try await tts.synthesizeDetailed(text: text, voice: Self.voice)
        return SpeechTTS.pcm(result.samples)
    }

    private func ready() async throws -> KokoroAneManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        let voice = Self.voice
        let task = Task {
            Log.write("speech tts: loading Kokoro")
            let tts = KokoroAneManager(version: .v3)
            try await tts.initialize(preloadVoices: [voice])
            Log.write("speech tts: ready")
            return tts
        }
        loading = task
        defer { loading = nil }
        let tts = try await task.value
        manager = tts
        return tts
    }

    static func pcm(_ samples: [Float]) -> Data {
        var data = Data(count: samples.count * 2)
        data.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: Int16.self)
            for (index, sample) in samples.enumerated() {
                out[index] = Int16(max(-1, min(1, sample)) * 32767).littleEndian
            }
        }
        return data
    }
}
