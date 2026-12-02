import AVFoundation
import FluidAudio
import Foundation

actor LocalTTS {
    static let shared = LocalTTS()
    private var manager: KokoroAneManager?
    private var loading: Task<KokoroAneManager, Error>?

    nonisolated static var installed: Bool {
        FileManager.default.fileExists(atPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/fluidaudio/Models/kokoro-82m-coreml").path)
    }

    func prepare() async throws {
        _ = try await ready()
    }

    func speak(_ text: String) async throws -> Data {
        let tts = try await ready()
        let result = try await tts.synthesizeDetailed(text: text, voice: Config.localVoice)
        return LocalTTS.pcm(result.samples)
    }

    private func ready() async throws -> KokoroAneManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        let voice = Config.localVoice
        let task = Task {
            Log.write("local tts: loading Kokoro")
            let tts = KokoroAneManager(version: .v3)
            try await tts.initialize(preloadVoices: [voice])
            Log.write("local tts: ready")
            return tts
        }
        loading = task
        defer { loading = nil }
        let tts = try await task.value
        manager = tts
        return tts
    }

    @MainActor
    static func system(_ text: String) async -> Data {
        final class Render {
            let synthesizer = AVSpeechSynthesizer()
            let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: true)!
            var converter: AVAudioConverter?
            var pcm = Data()
            var done = false
        }
        let render = Render()
        return await withCheckedContinuation { continuation in
            render.synthesizer.write(AVSpeechUtterance(string: text)) { buffer in
                guard !render.done else { return }
                guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else {
                    render.done = true
                    continuation.resume(returning: render.pcm)
                    return
                }
                if render.converter == nil { render.converter = AVAudioConverter(from: buffer.format, to: render.target) }
                let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 24000 / buffer.format.sampleRate) + 64
                guard let converter = render.converter, let out = AVAudioPCMBuffer(pcmFormat: render.target, frameCapacity: capacity) else { return }
                var fed = false
                converter.convert(to: out, error: nil) { _, status in
                    status.pointee = fed ? .noDataNow : .haveData
                    defer { fed = true }
                    return fed ? nil : buffer
                }
                if let channel = out.int16ChannelData { render.pcm.append(Data(bytes: channel[0], count: Int(out.frameLength) * 2)) }
            }
        }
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
